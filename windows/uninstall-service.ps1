# uninstall-service.ps1 — Removes the watchmen-bridge Windows Service.
#
# Does NOT uninstall apcupsd, Python, nssm, or the watchmen files. Those
# stay in place for manual cleanup or re-registration later.
#
# Offers to preserve or delete the config file. Log files always retained
# for troubleshooting.

#Requires -RunAsAdministrator

$ErrorActionPreference = "Continue"

$SERVICE_NAME = "watchmen-bridge"
$CONFIG_FILE  = "C:\watchmen\bridge\bridge-config.env"

Write-Host "==> Uninstalling $SERVICE_NAME" -ForegroundColor Cyan
Write-Host ""

$svc = Get-Service -Name $SERVICE_NAME -ErrorAction SilentlyContinue
if (-not $svc) {
    Write-Host "    Service not installed. Nothing to do." -ForegroundColor Yellow
    exit 0
}

if ($svc.Status -eq "Running") {
    Write-Host "    Stopping service..." -ForegroundColor Cyan
    & nssm stop $SERVICE_NAME 2>&1 | Out-Null
    Start-Sleep -Seconds 2
}

Write-Host "    Removing service..." -ForegroundColor Cyan
& nssm remove $SERVICE_NAME confirm 2>&1 | Out-Null

if ($LASTEXITCODE -ne 0) {
    Write-Host "WARN: nssm remove returned non-zero. Service may still be present." -ForegroundColor Yellow
    Write-Host "      Try: sc.exe delete $SERVICE_NAME" -ForegroundColor Yellow
    exit 1
}

Write-Host "    Service removed." -ForegroundColor Green
Write-Host ""

if (Test-Path $CONFIG_FILE) {
    $resp = Read-Host "Delete config file $CONFIG_FILE ? [y/N]"
    if ($resp -eq "y" -or $resp -eq "Y") {
        Remove-Item $CONFIG_FILE
        Write-Host "    Config deleted." -ForegroundColor Green
    } else {
        Write-Host "    Config preserved for future re-install." -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "==> Done." -ForegroundColor Cyan
Write-Host ""
Write-Host "The following are NOT removed and remain installed:" -ForegroundColor Gray
Write-Host "  - apcupsd Windows Service (still monitoring UPS locally)" -ForegroundColor Gray
Write-Host "  - Python and paho-mqtt" -ForegroundColor Gray
Write-Host "  - nssm" -ForegroundColor Gray
Write-Host "  - watchmen repo files in C:\watchmen\" -ForegroundColor Gray
Write-Host "  - Log files (bridge.log, bridge.err.log)" -ForegroundColor Gray
Write-Host ""
Write-Host "To reinstall: run configure.ps1 again." -ForegroundColor Gray
