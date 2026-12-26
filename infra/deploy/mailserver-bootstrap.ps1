#!/usr/bin/env pwsh
# Prepare the production host for the Mailu mail server (idempotent).
# Usage from repo root:
#   pwsh -File infra/deploy/mailserver-bootstrap.ps1
#
# Steps: data dirs -> check Docker -> firewall (ufw) -> rsync for backups

$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$REMOTE_HOST = "137.22.146.47"
$USER = "root"
$REMOTE_DIR = "/opt/mailserver"

if (-not (Test-Path $KEY)) {
    Write-Host "SSH key not found: $KEY" -ForegroundColor Red
    Write-Host "Generate one with: ssh-keygen -t ed25519 -f `"$KEY`" -N ''" -ForegroundColor Yellow
    exit 1
}

$SSH_OPTS = @("-i", $KEY, "-o", "StrictHostKeyChecking=no", "-o", "ConnectTimeout=10", "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes")
$TARGET = "${USER}@${REMOTE_HOST}"

function Invoke-Remote([string]$Script) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("mailserver-" + [guid]::NewGuid().ToString("N") + ".sh")
    [System.IO.File]::WriteAllText($tmp, $Script.Replace([string][char]13, ""), (New-Object System.Text.UTF8Encoding($false)))
    $remoteTmp = "/tmp/" + [System.IO.Path]::GetFileName($tmp)
    scp @SSH_OPTS $tmp "${TARGET}:$remoteTmp" | Out-Null
    if ($LASTEXITCODE -ne 0) { Remove-Item $tmp -Force; throw "scp remote script failed" }
    ssh @SSH_OPTS $TARGET "bash $remoteTmp"
    $code = $LASTEXITCODE
    ssh @SSH_OPTS $TARGET "rm -f $remoteTmp" | Out-Null
    Remove-Item $tmp -Force
    if ($code -ne 0) { throw "Remote command failed with exit code $code" }
}

Write-Host "=== 1. Create Mailu data directories ===" -ForegroundColor Cyan
Invoke-Remote "set -e; mkdir -p $REMOTE_DIR/mail $REMOTE_DIR/mailqueue $REMOTE_DIR/data $REMOTE_DIR/dkim $REMOTE_DIR/filter $REMOTE_DIR/redis $REMOTE_DIR/webmail"

Write-Host "=== 2. Check Docker and compose ===" -ForegroundColor Cyan
Invoke-Remote @'
set -e
if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: docker is not installed. Run infra/deploy/bootstrap.ps1 to prepare the host first."
    exit 1
fi
docker --version
docker compose version
'@

Write-Host "=== 3. Firewall: open mail ports (25, 143, 587, 993; 80/443 already open) ===" -ForegroundColor Cyan
Invoke-Remote @'
set -e
ufw allow 25/tcp
ufw allow 143/tcp
ufw allow 587/tcp
ufw allow 993/tcp
ufw status
'@

Write-Host "=== 4. Install rsync (for volume backups) ===" -ForegroundColor Cyan
Invoke-Remote @'
set -e
command -v rsync >/dev/null 2>&1 || { export DEBIAN_FRONTEND=noninteractive; apt-get update -y; apt-get install -y rsync; }
rsync --version | head -n 1
'@

Write-Host "=== Done. Host ready for Mailu. Run mailserver-deploy.ps1 next. ===" -ForegroundColor Green