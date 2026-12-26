#!/usr/bin/env pwsh
# Деплой backend + frontend на прод
# Использование из корня проекта:
#   pwsh -File infra/deploy/deploy.ps1

$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$REMOTE_HOST = "137.22.146.47"
$USER = "root"
$REMOTE_REPO = "/allmodel"
$GIT_REPO = "git@github.com:cosinus-git/allmodel.ru.git"

if (-not (Test-Path $KEY)) {
    Write-Host "SSH key not found: $KEY" -ForegroundColor Red
    Write-Host "Generate one with: ssh-keygen -t ed25519 -f `"$KEY`" -N ''" -ForegroundColor Yellow
    exit 1
}

$SSH_OPTS = @("-i", $KEY, "-o", "StrictHostKeyChecking=no", "-o", "ConnectTimeout=10", "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes")
$TARGET = "${USER}@${REMOTE_HOST}"

function Invoke-Remote([string]$Script) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("allmodel-" + [guid]::NewGuid().ToString("N") + ".sh")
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

Write-Host "=== 1. Sync repository on server ===" -ForegroundColor Cyan
Invoke-Remote @"
set -e
if [ -d $REMOTE_REPO/.git ]; then
    cd $REMOTE_REPO && git pull --ff-only origin master
else
    git clone $GIT_REPO $REMOTE_REPO
fi
"@

Write-Host "=== 2. Sync infra/deploy/.env -> /allmodel/infra/.env ===" -ForegroundColor Cyan
$LOCAL_ENV = Join-Path $PSScriptRoot ".env"
if (Test-Path $LOCAL_ENV) {
    scp @SSH_OPTS $LOCAL_ENV "${TARGET}:${REMOTE_REPO}/infra/.env"
    if ($LASTEXITCODE -ne 0) { throw "scp .env failed" }
} else {
    Write-Host "WARNING: $LOCAL_ENV not found, skipping env sync" -ForegroundColor Yellow
}

Write-Host "=== 3. docker compose up -d --build ===" -ForegroundColor Cyan
Invoke-Remote @"
set -e
cd $REMOTE_REPO/infra && docker compose up -d --build
"@

Write-Host "=== Done. Backend + Frontend обновлены. ===" -ForegroundColor Green
