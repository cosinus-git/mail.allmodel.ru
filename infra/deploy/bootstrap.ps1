#!/usr/bin/env pwsh
$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$REMOTE_HOST = "137.22.146.47"
$USER = "root"
$REMOTE_REPO = "/allmodel"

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

Write-Host "=== 1. Prepare directories ===" -ForegroundColor Cyan
Invoke-Remote @"
mkdir -p $REMOTE_REPO /tmp/mintsifry
"@

Write-Host "=== 2. Upload Mintsifry certificates ===" -ForegroundColor Cyan
$CERTS_DIR = Join-Path $PSScriptRoot "..\..\certs"
$CERTS = Get-ChildItem $CERTS_DIR -File | Select-Object -ExpandProperty FullName
if ($CERTS.Count -eq 0) { throw "No certificates found in $CERTS_DIR" }
scp @SSH_OPTS -r $CERTS "${TARGET}:/tmp/mintsifry/"
if ($LASTEXITCODE -ne 0) { throw "scp certificates failed" }

Write-Host "=== 3. Install Docker, firewall, nginx, certbot, CA certificates ===" -ForegroundColor Cyan
Invoke-Remote @'
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ca-certificates curl gnupg openssl git ufw nginx certbot python3-certbot-nginx

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
. /etc/os-release
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu %s stable\n' "$(dpkg --print-architecture)" "$VERSION_CODENAME" > /etc/apt/sources.list.d/docker.list
apt-get update -y
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker

if [ ! -f /swapfile ] || [ "$(stat -c %s /swapfile)" -lt 4294967296 ]; then
    swapoff /swapfile 2>/dev/null || true
    rm -f /swapfile
    fallocate -l 4G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
fi
grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
swapon /swapfile 2>/dev/null || true

ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 5432/tcp
ufw --force enable

systemctl enable --now nginx

mkdir -p /usr/local/share/ca-certificates/mintsifry
for f in /tmp/mintsifry/*.crt; do
    [ -e "$f" ] || continue
    base=$(basename "$f" | sed 's/_pem\.crt$//; s/\.crt$//')
    if head -c 64 "$f" | grep -q "BEGIN CERTIFICATE"; then
        cp "$f" "/usr/local/share/ca-certificates/mintsifry/${base}.crt"
    else
        openssl x509 -inform DER -in "$f" -out "/usr/local/share/ca-certificates/mintsifry/${base}.crt"
    fi
done
update-ca-certificates >/dev/null

if [ ! -f /root/.ssh/github_deploy ]; then
    ssh-keygen -t ed25519 -f /root/.ssh/github_deploy -N "" -C "allmodel-prod-137.22.146.47" >/dev/null
fi
chmod 600 /root/.ssh/github_deploy
if [ ! -f /root/.ssh/config ]; then
    printf 'Host github.com\n  IdentityFile /root/.ssh/github_deploy\n  IdentitiesOnly yes\n  StrictHostKeyChecking accept-new\n' > /root/.ssh/config
    chmod 600 /root/.ssh/config
fi

echo "---DOCKER---"
docker --version
docker compose version
echo "---SWAP---"
free -h | grep -i swap
echo "---UFW---"
ufw status
echo "---NGINX---"
nginx -t
echo "---CA---"
ls /usr/local/share/ca-certificates/mintsifry
echo "---GITHUB_KEY---"
cat /root/.ssh/github_deploy.pub
'@

Write-Host "=== Done. Host is prepared. ===" -ForegroundColor Green
Write-Host "Add the GitHub public key printed above to https://github.com/settings/keys (or as a repository deploy key), then run deploy.ps1" -ForegroundColor Yellow
