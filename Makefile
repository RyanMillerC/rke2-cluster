HOST := beef.taco.moe
SSH := ssh -o RemoteCommand=none ${HOST}
REMOTE_TMP := C:\Users\Ryan\AppData\Local\Temp\rke2-sandbox
VAULT_PASS_FILE := ${HOME}/ansible/rke2-cluster-vault.pw
VAULT_FILE := ${HOME}/ansible/rke2-cluster-vault.yml
ENV := sandbox

.PHONY: help
help:
	@echo "=== VARIABLES ==========================================================================="
	@echo
	@echo "   HOST:            ${HOST}"
	@echo "   VAULT_PASS_FILE: ${VAULT_PASS_FILE}"
	@echo "   VAULT_FILE:      ${VAULT_FILE}"
	@echo "   ENV:             ${ENV} (sandbox or guac; sandbox-* targets always use sandbox)"
	@echo
	@echo "========================================================================================="
	@echo
	@echo "=== COMMANDS ============================================================================"
	@echo
	@echo "make help              - Show this message"
	@echo "make render-kickstarts - Render per-node kickstart files from inventory/ENV and the vault"
	@echo "make kickstart-serve   - Render, then serve NODE its kickstart over HTTP for 2 hours (needs ENV and NODE)"
	@echo "make sandbox-create    - Create and start the pico-1/2/3 sandbox VMs on HOST"
	@echo "make sandbox-delete    - Tear down the pico-1/2/3 sandbox VMs and their VHDs"
	@echo "make ssh-wait          - Block until all 3 nodes answer SSH"
	@echo "make configure         - Configure the OS, RKE2, and Argo CD end-to-end on the ENV nodes (idempotent)"
	@echo "make cluster-wait      - Block until all RKE2 nodes report Ready"
	@echo "make kubeconfig        - Fetch KUBECONFIG, pointed at the API VIP"
	@echo "make vault-init        - Create a placeholder vault if none exists (swap in real values with vault-edit)"
	@echo "make vault-edit        - Edit the encrypted Ansible Vault file"
	@echo
	@echo "========================================================================================="

# Render per-node kickstart files from inventory/ENV, with secrets from the
# vault. Output is gitignored: it holds the activation key.
.PHONY: render-kickstarts
render-kickstarts:
	ansible-playbook -i inventory/${ENV}/hosts.yml kickstart/render_kickstarts.yml -e @${VAULT_FILE} --vault-password-file ${VAULT_PASS_FILE}

# Render fresh, then serve the kickstarts to NODE alone. They hold the
# activation key, so the port opens only to that node and closes after 2 hours.
.PHONY: kickstart-serve
kickstart-serve: render-kickstarts
	@test -f kickstart/rendered/${NODE}.ks || { echo "usage: make kickstart-serve ENV=guac NODE=guac-3.taco.moe"; exit 1; }
	sudo firewall-cmd --timeout=2h --add-rich-rule="rule family=ipv4 source address=$$(getent ahostsv4 ${NODE} | awk 'NR==1{print $$1}') port port=8080 protocol=tcp accept"
	@echo "Boot the installer with: inst.ks=http://$$(hostname -I | cut -d' ' -f1):8080/${NODE}.ks"
	timeout 2h python3 -m http.server 8080 --directory kickstart/rendered

# The sandbox VM targets only ever act on pico, whatever ENV says.
sandbox-create sandbox-delete: override ENV := sandbox

# Create and start the pico-1/2/3 sandbox VMs on HOST, then block until
# they answer SSH - a VM existing isn't the same as Ansible being able to
# reach it yet (kickstart install + reboot takes a few minutes).
.PHONY: sandbox-create
sandbox-create: render-kickstarts
	${SSH} "powershell -NoProfile -Command \"New-Item -ItemType Directory -Force -Path '${REMOTE_TMP}' | Out-Null\""
	scp -o RemoteCommand=none hyperv/Create-SandboxVMs.ps1 kickstart/rendered/*.ks "${HOST}:${REMOTE_TMP}/"
	${SSH} "powershell -NoProfile -Command \"& '${REMOTE_TMP}\\Create-SandboxVMs.ps1'\""
	${SSH} "powershell -NoProfile -Command \"Remove-Item -Recurse -Force '${REMOTE_TMP}' -ErrorAction SilentlyContinue\""
	${MAKE} ssh-wait ENV=sandbox

# Tear down the pico-1/2/3 sandbox VMs and their VHDs
.PHONY: sandbox-delete
sandbox-delete:
	${SSH} "powershell -NoProfile -Command \"New-Item -ItemType Directory -Force -Path '${REMOTE_TMP}' | Out-Null\""
	scp -o RemoteCommand=none hyperv/Delete-SandboxVMs.ps1 "${HOST}:${REMOTE_TMP}/"
	${SSH} "powershell -NoProfile -Command \"& '${REMOTE_TMP}\\Delete-SandboxVMs.ps1'\""
	${SSH} "powershell -NoProfile -Command \"Remove-Item -Recurse -Force '${REMOTE_TMP}' -ErrorAction SilentlyContinue\""

# Block until all 3 nodes answer SSH - poll instead of guessing how
# long kickstart install + reboot takes. wait_for_connection retries on its
# own, so this is a single ansible call, not a shell loop. (Host key checking
# for the fresh-every-rebuild sandbox nodes is disabled in group_vars, not
# here, so every ansible/ansible-playbook call against them is covered.)
.PHONY: ssh-wait
ssh-wait:
	ansible -i inventory/${ENV}/hosts.yml rke2_cluster -m wait_for_connection -a "timeout=600"

# Configure the OS, RKE2, and Argo CD end-to-end on the ENV nodes: Host
# Prep, RKE2 Config, RKE2 Start, and the Argo CD bootstrap in sequence
# in one run, then block until all nodes report
# Ready. Idempotent - safe to rerun against nodes fresh out of
# `sandbox-create` or against an already-configured cluster. Depends on
# `ssh-wait` since nodes fresh out of `sandbox-create` aren't reachable
# yet. Loads secrets from VAULT_FILE, decrypted with the password in
# VAULT_PASS_FILE.
.PHONY: configure
configure: ssh-wait
	ansible-playbook -i inventory/${ENV}/hosts.yml playbooks/cluster.yml -e @${VAULT_FILE} --vault-password-file ${VAULT_PASS_FILE}
	${MAKE} cluster-wait

# Block until all RKE2 nodes report Ready - confirms the cluster actually
# converged, not just that `configure` ran without error. Useful standalone
# after a node reboot too.
.PHONY: cluster-wait
cluster-wait:
	ansible-playbook -i inventory/${ENV}/hosts.yml playbooks/cluster_wait.yml

# Fetch the admin kubeconfig from the first server and write it to
# KUBECONFIG at the repo root (gitignored), with the server URL rewritten
# from the node's loopback address to the API VIP FQDN.
.PHONY: kubeconfig
kubeconfig:
	ansible-playbook -i inventory/${ENV}/hosts.yml playbooks/kubeconfig.yml

# Decrypt the Ansible Vault file into $EDITOR and re-encrypt it on save
.PHONY: vault-edit
vault-edit:
	ansible-vault edit ${VAULT_FILE} --vault-password-file ${VAULT_PASS_FILE}

# Create a vault full of placeholder values (not secrets) so rendering and
# dry runs work before the real one exists. Refuses to touch an existing vault.
.PHONY: vault-init
vault-init:
	@test ! -e ${VAULT_FILE} || { echo "${VAULT_FILE} exists; use make vault-edit"; exit 1; }
	@mkdir -p $(dir ${VAULT_FILE})
	@test -e ${VAULT_PASS_FILE} || { umask 077; python3 -c 'import secrets;print(secrets.token_urlsafe(32))' > ${VAULT_PASS_FILE}; }
	@printf '%s\n' $(foreach name,rhsm_org_id rhsm_activation_key rke2_token vault_aws_kms_access_key_id vault_aws_kms_secret_access_key synology_csi_username synology_csi_password cert_manager_dns_aws_access_key_id cert_manager_dns_aws_secret_access_key,'${name}: REPLACED_BY_ANSIBLE_VAULT') > ${VAULT_FILE}
	ansible-vault encrypt ${VAULT_FILE} --vault-password-file ${VAULT_PASS_FILE}
