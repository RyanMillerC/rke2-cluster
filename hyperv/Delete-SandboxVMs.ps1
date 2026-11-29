#Requires -RunAsAdministrator
#Requires -Modules Hyper-V

<#
Tears down the 3 sandbox VMs (pico-1/2/3): stops each if running, removes
the VM, then deletes its OS and OEMDRV VHDs. VHDs are deleted even if the
VM doesn't exist, so it's safe to run if creation only got partway through.

Edit the variable below, then run: .\Delete-SandboxVMs.ps1
#>

$ErrorActionPreference = "Stop"

$VhdRoot = 'V:\Hyper-V'

$Nodes = @("pico-1.taco.moe", "pico-2.taco.moe", "pico-3.taco.moe")

foreach ($name in $Nodes) {
    $vm = Get-VM -Name $name -ErrorAction SilentlyContinue
    if ($vm) {
        if ($vm.State -ne 'Off') {
            Write-Host "[$name] stopping" -ForegroundColor Cyan
            Stop-VM -Name $name -TurnOff -Force
        }

        Write-Host "[$name] removing VM" -ForegroundColor Cyan
        Remove-VM -Name $name -Force
    } else {
        Write-Host "[$name] VM does not exist, checking for leftover disks" -ForegroundColor Yellow
    }

    foreach ($suffix in @("", "-oemdrv")) {
        $vhd = Join-Path $VhdRoot "$name$suffix.vhdx"
        if (Test-Path $vhd) {
            Remove-Item -Path $vhd -Force
        }
    }

    Write-Host "[$name] deleted" -ForegroundColor Green
}

Write-Host "`nDone." -ForegroundColor Cyan
