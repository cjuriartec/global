<#
.SYNOPSIS
    Detiene el contenedor del Gateway VPN y Proxy RDP de la Empresa 2.
#>

[CmdletBinding()]
param()

$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Deteniendo Gateway GlobalProtect y Proxy RDP              " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

docker compose down

Write-Host "[OK] Contenedor detenido y puerto liberado correctamente." -ForegroundColor Green
