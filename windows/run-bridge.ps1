# run-bridge.ps1 — Loads env vars from bridge-config.env and launches
# the Python bridge. Invoked by nssm as the "AppExe" for the watchmen-bridge
# service.
#
# Do not run manually — nssm handles service lifecycle. If you need to
# test the bridge interactively, load the env file yourself and just run
#   python C:\watchmen\bridge\apc-mqtt-bridge.py

$ErrorActionPreference = "Stop"

$BRIDGE_DIR   = "C:\watchmen\bridge"
$CONFIG_FILE  = Join-Path $BRIDGE_DIR "bridge-config.env"
$BRIDGE_PY    = Join-Path $BRIDGE_DIR "apc-mqtt-bridge.py"

if (-not (Test-Path $CONFIG_FILE)) {
    Write-Error "Config file not found: $CONFIG_FILE. Run configure.ps1 first."
    exit 1
}

if (-not (Test-Path $BRIDGE_PY)) {
    Write-Error "Bridge script not found: $BRIDGE_PY. Check watchmen install path."
    exit 1
}

# Load env vars from config file into current process
Get-Content $CONFIG_FILE | ForEach-Object {
    $line = $_.Trim()
    # Skip blank lines and comments
    if ($line -eq "" -or $line.StartsWith("#")) { return }
    if ($line -match "^([A-Z_]+)=(.*)$") {
        $name = $Matches[1]
        $value = $Matches[2]
        # Preserve empty strings but strip quotes if any
        $value = $value -replace '^"(.*)"$','$1'
        [System.Environment]::SetEnvironmentVariable($name, $value, "Process")
    }
}

# Hand off to Python bridge. Its stdout/stderr end up in nssm's rotated
# log files (configured via nssm set watchmen-bridge AppStdout/AppStderr).
python $BRIDGE_PY
