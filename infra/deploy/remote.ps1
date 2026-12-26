#!/usr/bin/env pwsh
param(
    [Parameter(Mandatory=$true)][string]$Command
)

$ErrorActionPreference = "Stop"

$KEY = Join-Path $env:USERPROFILE ".ssh\allmodel_deploy"
$HOST_ = "137.22.146.47"
$USER = "root"

if (-not (Test-Path $KEY)) {
    Write-Host "SSH key not found: $KEY"
    exit 1
}

ssh -i "$KEY" `
    -o StrictHostKeyChecking=no `
    -o ConnectTimeout=10 `
    -o IdentitiesOnly=yes `
    -o BatchMode=yes `
    ${USER}@${HOST_} "$Command"
