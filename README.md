# rke2

Builds a 3-node HA RKE2 Kubernetes cluster, replacing a single-node K3s
homelab cluster. Everything is rebuildable from code: this repo bootstraps
the cluster (VMs, OS, RKE2, kube-vip, Cilium, and Argo CD itself); from
there, [rke2-gitops](https://github.com/RyanMillerC/rke2-gitops) owns
everything Argo CD deploys on top (platform config and apps).

## Environments

| | Sandbox (now) | Lab (later) |
|---|---|---|
| **Cluster nickname** | `pico` | `guac` |
| **Hosts** | 3x Hyper-V VMs | 3x Beelink EQR5 |

Only `pico` (sandbox) is built today. `guac` (the real Beelink hardware) has an
inventory for kickstarts only (`make render-kickstarts ENV=guac`); the rest is
unstarted. Both come from the same roles with per-environment inventory and
`group_vars`.

## Prerequisites

- Ansible core 2.21+ with the `community.general` and
  `ansible.posix` collections
- An Ansible Vault password at `~/ansible/rke2-cluster-vault.pw` (or pass
  `VAULT_PASS_FILE=<path>` to `make`)
- A vault at `~/ansible/rke2-cluster-vault.yml` (or pass `VAULT_FILE=<path>`),
  encrypted with that password. It is not in git; create it with
  `ansible-vault create` (or `make vault-init` for a placeholder one) and
  define:
  `rhsm_org_id`, `rhsm_activation_key`, `rke2_token`,
  `vault_aws_kms_access_key_id`, `vault_aws_kms_secret_access_key`,
  `synology_csi_username`, `synology_csi_password`,
  `cert_manager_dns_aws_access_key_id`,
  `cert_manager_dns_aws_secret_access_key`
- SSH access to `beef.taco.moe`, the Hyper-V host (sandbox VM lifecycle only)

## Usage

```
make help            # show all targets
make sandbox-create  # create and boot the pico-1/2/3 VMs, wait for SSH
make configure       # Host Prep + RKE2 + Argo CD bootstrap, wait for Ready
make kubeconfig      # fetch KUBECONFIG, pointed at the API VIP
```

Add `ENV=guac` to act on the lab instead of the sandbox. To install a lab node,
run `make kickstart-serve ENV=guac NODE=guac-3.taco.moe` on a RHEL host on the
LAN, boot the node from the RHEL Boot ISO, and add the `inst.ks=` option it
prints to the installer's kernel line.

`sandbox-create` is **not** idempotent - it errors if the VMs already exist
(run `make sandbox-delete` first for a clean rebuild). `configure` **is**
idempotent - safe to rerun against a live cluster. A `config.yaml` change
restarts `rke2-server`, one node at a time.

`rke2_version` applies at install only; changing it does not upgrade a running
cluster. Upgrades will go through `system-upgrade-controller` (not set up yet).

## Layout

- `hyperv/` - PowerShell scripts run on `beef.taco.moe` to create/delete the
  sandbox VMs
- `kickstart/` - RHEL kickstart template and per-node rendered output,
  delivered on an OEMDRV disk (sandbox) or over HTTP (lab)
- `inventory/sandbox/`, `inventory/guac/` - Ansible inventory and group/host
  vars for the `pico` and `guac` environments
- `roles/`, `playbooks/` - Ansible: Host Prep, RKE2 Config, RKE2 Start, Argo
  CD bootstrap
- `Makefile` - the only interface meant for day-to-day use; wraps the above
