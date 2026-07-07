# configure.ps1 — Interactive setup for watchmen bridge on Windows
#
# Run as Administrator. Prompts for MQTT broker, UPS name, client/site
# labels. Writes bridge-config.env, registers the Windows Service via
# nssm, and starts it. Re-runnable — detects existing config and offers
# to update.
#
# Requires: apcupsd already installed and running, Python 3 on PATH,
# paho-mqtt installed via pip, nssm on PATH.

#Requires -RunAsAdministrator

$ErrorActionPreference = "Stop"

# -----------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------
$WATCHMEN_ROOT    = "C:\watchmen"
$BRIDGE_DIR       = Join-Path $WATCHMEN_ROOT "bridge"
$CONFIG_FILE      = Join-Path $BRIDGE_DIR "bridge-config.env"
$LOG_FILE         = Join-Path $BRIDGE_DIR "bridge.log"
$ERR_LOG_FILE     = Join-Path $BRIDGE_DIR "bridge.err.log"
$RUN_SCRIPT       = Join-Path $PSScriptRoot "run-bridge.ps1"
$SERVICE_NAME     = "watchmen-bridge"

# -----------------------------------------------------------------------
# Preflight checks
# -----------------------------------------------------------------------
Write-Host "==> watchmen-bridge configure" -ForegroundColor Cyan
Write-Host ""

# Check apcupsd is running
$apcupsdSvc = Get-Service -Name apcupsd -ErrorAction SilentlyContinue
if (-not $apcupsdSvc) {
    Write-Host "ERROR: apcupsd service is not installed." -ForegroundColor Red
    Write-Host "       Install apcupsd for Windows first — see INSTALL-WINDOWS.md" -ForegroundColor Red
    exit 1
}
if ($apcupsdSvc.Status -ne "Running") {
    Write-Host "WARN:  apcupsd service exists but is not running. Starting..." -ForegroundColor Yellow
    Start-Service apcupsd
    Start-Sleep -Seconds 2
}
Write-Host "    apcupsd: running" -ForegroundColor Green

# Check apcaccess can read the UPS
$apcaccess = "C:\apcupsd\bin\apcaccess.exe"
if (-not (Test-Path $apcaccess)) {
    Write-Host "ERROR: apcaccess.exe not found at $apcaccess" -ForegroundColor Red
    Write-Host "       apcupsd install may be incomplete." -ForegroundColor Red
    exit 1
}
try {
    $upsData = & $apcaccess -h 127.0.0.1:3551 2>$null
    $upsModel = ($upsData | Select-String "^MODEL").ToString() -replace ".*MODEL\s*:\s*",""
    Write-Host "    UPS reading: $upsModel" -ForegroundColor Green
} catch {
    Write-Host "WARN:  apcupsd is running but can't read UPS. Check USB connection." -ForegroundColor Yellow
    Write-Host "       Continuing anyway — you can debug UPS reading separately." -ForegroundColor Yellow
}

# Check Python
try {
    $pyVersion = & python --version 2>&1
    Write-Host "    Python: $pyVersion" -ForegroundColor Green
} catch {
    Write-Host "ERROR: python is not on PATH. Install Python 3.11+ with 'Add to PATH' checked." -ForegroundColor Red
    exit 1
}

# Check paho-mqtt
$pahoInstalled = & python -c "import paho.mqtt.client" 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "    Installing paho-mqtt..." -ForegroundColor Yellow
    & pip install paho-mqtt
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: pip install paho-mqtt failed." -ForegroundColor Red
        exit 1
    }
}
Write-Host "    paho-mqtt: installed" -ForegroundColor Green

# Check nssm
try {
    $nssmVer = & nssm version 2>&1 | Select-Object -First 1
    Write-Host "    nssm: $nssmVer" -ForegroundColor Green
} catch {
    Write-Host "ERROR: nssm is not on PATH. Download from https://nssm.cc/download" -ForegroundColor Red
    Write-Host "       and copy nssm.exe to C:\Windows\System32\" -ForegroundColor Red
    exit 1
}

# Check bridge script exists
$bridgeScript = Join-Path $BRIDGE_DIR "apc-mqtt-bridge.py"
if (-not (Test-Path $bridgeScript)) {
    Write-Host "ERROR: bridge script not found at $bridgeScript" -ForegroundColor Red
    Write-Host "       Make sure watchmen repo is at C:\watchmen\" -ForegroundColor Red
    exit 1
}
Write-Host "    bridge script: found" -ForegroundColor Green

Write-Host ""
Write-Host "==> Preflight checks passed." -ForegroundColor Cyan
Write-Host ""

# -----------------------------------------------------------------------
# Load existing config if present
# -----------------------------------------------------------------------
$existing = @{}
if (Test-Path $CONFIG_FILE) {
    Write-Host "==> Existing config found at $CONFIG_FILE" -ForegroundColor Yellow
    Write-Host ""
    Get-Content $CONFIG_FILE | ForEach-Object {
        if ($_ -match "^([A-Z_]+)=(.*)$") {
            $existing[$Matches[1]] = $Matches[2]
        }
    }
    foreach ($k in $existing.Keys) {
        Write-Host "    $k = $($existing[$k])" -ForegroundColor Gray
    }
    Write-Host ""
    $resp = Read-Host "Update this config? [y/N]"
    if ($resp -ne "y" -and $resp -ne "Y") {
        Write-Host "Aborted — no changes made." -ForegroundColor Yellow
        exit 0
    }
}

# -----------------------------------------------------------------------
# Prompts
# -----------------------------------------------------------------------
function Prompt-WithDefault {
    param (
        [string]$Question,
        [string]$Default,
        [string]$ExampleHint = ""
    )
    $hint = if ($Default) { " [$Default]" } elseif ($ExampleHint) { " (e.g. $ExampleHint)" } else { "" }
    $answer = Read-Host "    $Question$hint"
    if ([string]::IsNullOrWhiteSpace($answer)) {
        return $Default
    }
    return $answer.Trim()
}

Write-Host "==> Configuration" -ForegroundColor Cyan
Write-Host ""

$mqttHost   = Prompt-WithDefault "MQTT broker host" $existing["MQTT_HOST"]   "10.0.1.167"
$mqttPort   = Prompt-WithDefault "MQTT broker port" $(if ($existing["MQTT_PORT"]) { $existing["MQTT_PORT"] } else { "1883" })
$topicPref  = Prompt-WithDefault "MQTT topic prefix" $(if ($existing["MQTT_TOPIC_PREFIX"]) { $existing["MQTT_TOPIC_PREFIX"] } else { "ups" })
$upsName    = Prompt-WithDefault "UPS instance name (used in topic)" $(if ($existing["UPS_NAME"]) { $existing["UPS_NAME"] } else { "lab1" })
$clientName = Prompt-WithDefault "Client name" $existing["WATCHMEN_CLIENT"] "Acme Corp"
$siteName   = Prompt-WithDefault "Site / location" $existing["WATCHMEN_SITE"] "Fort Lauderdale"

Write-Host ""
Write-Host "==> Optional: MQTT authentication" -ForegroundColor Cyan
Write-Host "    Leave blank if your broker allows anonymous connections."
$mqttUser = Prompt-WithDefault "MQTT username" $existing["MQTT_USER"]
$mqttPass = ""
if ($mqttUser) {
    $secure = Read-Host "    MQTT password" -AsSecureString
    $mqttPass = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

# -----------------------------------------------------------------------
# Write config file
# -----------------------------------------------------------------------
Write-Host ""
Write-Host "==> Writing config to $CONFIG_FILE" -ForegroundColor Cyan

if (-not (Test-Path $BRIDGE_DIR)) {
    New-Item -ItemType Directory -Path $BRIDGE_DIR -Force | Out-Null
}

$configLines = @(
    "# watchmen bridge config — generated by configure.ps1",
    "# Regenerate by re-running configure.ps1 (safe, prompts for updates).",
    "",
    "MQTT_HOST=$mqttHost",
    "MQTT_PORT=$mqttPort",
    "MQTT_TOPIC_PREFIX=$topicPref",
    "UPS_HOSTS=$upsName@127.0.0.1:3551",
    "POLL_INTERVAL=30",
    "UPS_NAME=$upsName",
    "WATCHMEN_CLIENT=$clientName",
    "WATCHMEN_SITE=$siteName"
)
if ($mqttUser) {
    $configLines += "MQTT_USER=$mqttUser"
    $configLines += "MQTT_PASS=$mqttPass"
}

Set-Content -Path $CONFIG_FILE -Value $configLines -Encoding ASCII

# -----------------------------------------------------------------------
# Install or update Windows Service via nssm
# -----------------------------------------------------------------------
Write-Host ""
Write-Host "==> Registering Windows Service ($SERVICE_NAME)" -ForegroundColor Cyan

$existingSvc = Get-Service -Name $SERVICE_NAME -ErrorAction SilentlyContinue
if ($existingSvc) {
    Write-Host "    Service exists — stopping and reconfiguring..." -ForegroundColor Yellow
    & nssm stop $SERVICE_NAME 2>&1 | Out-Null
    Start-Sleep -Seconds 1
} else {
    # Install
    $pwshPath = (Get-Command powershell).Source
    & nssm install $SERVICE_NAME $pwshPath "-ExecutionPolicy Bypass -File `"$RUN_SCRIPT`""
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: nssm install failed" -ForegroundColor Red
        exit 1
    }
}

# Configure (idempotent — safe to run on existing service)
& nssm set $SERVICE_NAME AppDirectory $BRIDGE_DIR 2>&1 | Out-Null
& nssm set $SERVICE_NAME AppStdout $LOG_FILE 2>&1 | Out-Null
& nssm set $SERVICE_NAME AppStderr $ERR_LOG_FILE 2>&1 | Out-Null
& nssm set $SERVICE_NAME AppRotateFiles 1 2>&1 | Out-Null
& nssm set $SERVICE_NAME AppRotateBytes 10485760 2>&1 | Out-Null  # 10MB
& nssm set $SERVICE_NAME AppThrottle 5000 2>&1 | Out-Null           # 5s min between restarts
& nssm set $SERVICE_NAME Start SERVICE_AUTO_START 2>&1 | Out-Null
& nssm set $SERVICE_NAME Description "watchmen MQTT bridge - relays apcupsd UPS data to MQTT broker" 2>&1 | Out-Null

Write-Host "    Service configured." -ForegroundColor Green

# Start
Write-Host "    Starting..." -ForegroundColor Cyan
& nssm start $SERVICE_NAME 2>&1 | Out-Null
Start-Sleep -Seconds 3

$svc = Get-Service $SERVICE_NAME
if ($svc.Status -eq "Running") {
    Write-Host "    Service running." -ForegroundColor Green
} else {
    Write-Host "WARN:  Service status is $($svc.Status). Check logs:" -ForegroundColor Yellow
    Write-Host "       Get-Content $LOG_FILE -Tail 20" -ForegroundColor Yellow
    Write-Host "       Get-Content $ERR_LOG_FILE -Tail 20" -ForegroundColor Yellow
    exit 1
}

# -----------------------------------------------------------------------
# Summary
# -----------------------------------------------------------------------
Write-Host ""
Write-Host "==============================================================" -ForegroundColor Cyan
Write-Host "watchmen bridge is running." -ForegroundColor Green
Write-Host ""
Write-Host "  Broker:    $mqttHost`:$mqttPort" -ForegroundColor White
Write-Host "  UPS:       $upsName ($upsModel)" -ForegroundColor White
Write-Host "  Client:    $clientName" -ForegroundColor White
Write-Host "  Site:      $siteName" -ForegroundColor White
Write-Host ""
Write-Host "  Logs:      $LOG_FILE" -ForegroundColor Gray
Write-Host "  Config:    $CONFIG_FILE" -ForegroundColor Gray
Write-Host "  Service:   $SERVICE_NAME (nssm)" -ForegroundColor Gray
Write-Host ""
Write-Host "  Restart:   Restart-Service $SERVICE_NAME" -ForegroundColor Gray
Write-Host "  Uninstall: .\uninstall-service.ps1" -ForegroundColor Gray
Write-Host ""
Write-Host "Check the dashboard within 30 seconds — a panel labeled '$upsName' should appear." -ForegroundColor Cyan
Write-Host "==============================================================" -ForegroundColor Cyan
