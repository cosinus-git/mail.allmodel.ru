#!/usr/bin/env pwsh
# Deploy Mailu mail server (infra/mailserver) to the production host.
# Usage from repo root:
#   pwsh -File infra/deploy/mailserver-deploy.ps1
#
# Prerequisites:
#   - mailserver-bootstrap.ps1 has been run (dirs, Docker, firewall) OR host prepared by bootstrap.ps1
#   - DNS A record mail.allmodel.ru -> 137.22.146.47 exists (required for the web certificate)
#
# Steps: sync compose files -> ensure Let's Encrypt cert -> install host nginx config
#        -> docker compose up -d

$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$REMOTE_HOST = "137.22.146.47"
$USER = "root"
$REMOTE_DIR = "/opt/mailserver"
$LOCAL_DIR = Join-Path $PSScriptRoot "..\mailserver"
$NGINX_CONF = Join-Path (Split-Path $PSScriptRoot -Parent) "nginx-allmodel.conf"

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

Write-Host "=== 1. Sync Mailu config -> $REMOTE_DIR ===" -ForegroundColor Cyan
Invoke-Remote "set -e; mkdir -p $REMOTE_DIR"
foreach ($f in (Get-ChildItem -Path $LOCAL_DIR -File)) {
    if ($f.Name -eq "mailu.env") {
        # Copy mailu.env only on first deploy; afterwards keep the server copy
        # (it holds SECRET_KEY and other secrets, per infra/deploy/SSH.md).
        ssh @SSH_OPTS $TARGET "test -f $REMOTE_DIR/mailu.env"
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  mailu.env: exists on server - keeping server copy"
            continue
        }
        Write-Host "  mailu.env: absent - uploading initial copy"
        scp @SSH_OPTS $f.FullName "${TARGET}:${REMOTE_DIR}/"
        if ($LASTEXITCODE -ne 0) { throw "scp $($f.Name) failed" }
        continue
    }
    Write-Host "  -> $($f.Name)"
    scp @SSH_OPTS $f.FullName "${TARGET}:${REMOTE_DIR}/"
    if ($LASTEXITCODE -ne 0) { throw "scp $($f.Name) failed" }
}

Write-Host "=== 2. Ensure Let's Encrypt cert for mail.allmodel.ru ===" -ForegroundColor Cyan
Invoke-Remote @"
set -e
if [ ! -f /etc/letsencrypt/live/mail.allmodel.ru/fullchain.pem ]; then
    # Remove the stock default site (catches unknown hosts and 404s the ACME webroot).
    rm -f /etc/nginx/sites-enabled/default
    # Temporary HTTP vhost just for the ACME webroot challenge. The ACME validation
    # resolves mail.allmodel.ru from the public internet; local DNS state does not matter.
    cat > /etc/nginx/sites-available/mail-acme <<'EOF'
server {
    listen 80;
    server_name mail.allmodel.ru;
    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }
}
EOF
    ln -sf /etc/nginx/sites-available/mail-acme /etc/nginx/sites-enabled/mail-acme
    nginx -t && systemctl reload nginx
    certbot certonly --webroot -w /var/www/certbot --cert-name mail.allmodel.ru -d mail.allmodel.ru \
        -n --agree-tos -m noreply@allmodel.ru --deploy-hook 'systemctl reload nginx'
    # Remove the temporary vhost; the full site config (with the 443 listener)
    # is installed in step 3.
    rm -f /etc/nginx/sites-enabled/mail-acme /etc/nginx/sites-available/mail-acme
    nginx -t && systemctl reload nginx
fi
certbot certificates -d mail.allmodel.ru 2>/dev/null | grep -E 'Domains|Expiry Date' || true
"@

Write-Host "=== 3. Install host nginx config (mail.allmodel.ru) ===" -ForegroundColor Cyan
$tmp = "/tmp/nginx-allmodel.conf"
scp @SSH_OPTS $NGINX_CONF "${TARGET}:$tmp"
if ($LASTEXITCODE -ne 0) { throw "scp nginx config failed" }
Invoke-Remote @"
set -e
cp -- $tmp /etc/nginx/sites-available/allmodel
ln -sf /etc/nginx/sites-available/allmodel /etc/nginx/sites-enabled/allmodel
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx
"@

Write-Host "=== 4. docker compose up -d ===" -ForegroundColor Cyan
Invoke-Remote @"
set -e
cd $REMOTE_DIR && docker compose up -d
"@

Write-Host "=== Done. Mailu deployed to $REMOTE_HOST. Check status: ssh root@$REMOTE_HOST 'cd $REMOTE_DIR && docker compose ps' ===" -ForegroundColor Green