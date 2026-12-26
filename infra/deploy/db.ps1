#!/usr/bin/env pwsh
param(
    [Parameter(Mandatory=$true)][ValidateSet("backup", "restore")][string]$Action,
    [string]$File,
    [string]$TargetDatabase = "allmodel",
    [int]$Keep = 7
)

$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$REMOTE_HOST = "137.22.146.47"
$USER = "root"
$BACKUP_DIR = "/var/backups/allmodel"
$CONTAINER = "allmodel_postgres"
$DB_USER = "allmodel"
$DB_NAME = "allmodel"

if (-not (Test-Path $KEY)) {
    Write-Host "SSH key not found: $KEY" -ForegroundColor Red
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

switch ($Action) {
    "backup" {
        $TS = Get-Date -Format "yyyyMMdd-HHmmss"
        $DUMP = "$BACKUP_DIR/allmodel_$TS.dump"
        Write-Host "=== Backup $DB_NAME -> $DUMP ===" -ForegroundColor Cyan
        Invoke-Remote @"
set -e
mkdir -p $BACKUP_DIR
docker exec $CONTAINER pg_dump -U $DB_USER -d $DB_NAME -Fc > $DUMP
ls -1t $BACKUP_DIR/*.dump | tail -n +$($Keep + 1) | xargs -r rm -f
ls -lh $DUMP
"@
    }
    "restore" {
        if (-not $File) { throw "Укажите -File с путём к дампу на сервере, например $BACKUP_DIR/allmodel_20260101-000000.dump" }
        if (-not $File.StartsWith("/")) { $File = "$BACKUP_DIR/$File" }
        Write-Host "=== Restore $File -> $TargetDatabase ===" -ForegroundColor Cyan
        Invoke-Remote @"
set -e
docker exec -i $CONTAINER psql -U $DB_USER -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$TargetDatabase'" | grep -q 1 || docker exec $CONTAINER psql -U $DB_USER -d postgres -c "CREATE DATABASE $TargetDatabase"
docker exec -i $CONTAINER pg_restore -U $DB_USER -d $TargetDatabase --no-owner --no-privileges < $File
docker exec $CONTAINER psql -U $DB_USER -d $TargetDatabase -c "SELECT count(*) AS tables FROM information_schema.tables WHERE table_schema='allmodel'"
"@
    }
}
