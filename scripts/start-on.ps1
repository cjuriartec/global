<#
.SYNOPSIS
    Levanta el proxy de ON sobre la VPN de GlobalProtect que ya corre en Windows.
.DESCRIPTION
    El túnel y el reporte HIP los aporta la app oficial (equipo gestionado).
    Este contenedor solo expone SOCKS5 (127.0.0.1:1080) y el reenvío TCP
    11433 -> 10.1.4.40:1433. No hay cookie SAML ni OpenConnect.
#>
[CmdletBinding()]
param(
    [switch]$Build
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# 1. Aviso temprano si GlobalProtect no está arriba: sin él no hay ruta.
$gp = Get-Process -Name PanGPA -ErrorAction SilentlyContinue
if (-not $gp) {
    Write-Host "[AVISO] No detecto GlobalProtect en ejecución (PanGPA)." -ForegroundColor Yellow
    Write-Host "        Conéctalo a conecta.on.pe antes de continuar." -ForegroundColor Yellow
}

# 2. Arrancar el contenedor proxy
docker compose --profile on rm -sf gateway_on 2>$null | Out-Null
$upArgs = @("--profile", "on", "up", "-d")
if ($Build) { $upArgs += "--build" }
docker compose @upArgs | Out-Null

# 3. Esperar a que el healthcheck confirme que se alcanza el upstream
Write-Host "[*] Comprobando acceso a 10.1.4.40:1433 a través de la VPN..." -ForegroundColor Cyan
$status = ""
for ($i = 0; $i -lt 12; $i++) {
    Start-Sleep 2
    $status = (docker inspect --format='{{.State.Health.Status}}' gp_gateway_on 2>$null)
    if ($status -eq "healthy") { break }
}

if ($status -ne "healthy") {
    Write-Host "[ERROR] El proxy no alcanza la red de ON." -ForegroundColor Red
    Write-Host "        Verifica en este orden:" -ForegroundColor Yellow
    Write-Host "        1. GlobalProtect conectado y con tráfico." -ForegroundColor Yellow
    Write-Host "        2. Desde Windows:  Test-NetConnection 10.1.4.40 -Port 1433" -ForegroundColor Yellow
    Write-Host "        3. Desde Docker:   docker run --rm nicolaka/netshoot nc -vz 10.1.4.40 1433" -ForegroundColor Yellow
    Write-Host ""
    docker logs --tail 25 gp_gateway_on
    exit 1
}

Write-Host ""
Write-Host "================ PROXY ON ACTIVO ================" -ForegroundColor Green
Write-Host " SOCKS5 (DNS remoto): socks5h://127.0.0.1:1080" -ForegroundColor White
Write-Host "   git : git config --global http.https://gitlab.on.pe.proxy socks5h://127.0.0.1:1080" -ForegroundColor Gray
Write-Host "   web : navegador con proxy SOCKS5 127.0.0.1:1080" -ForegroundColor Gray
Write-Host " SQL Server: 127.0.0.1,11433  (-> 10.1.4.40:1433)" -ForegroundColor White
Write-Host "=================================================" -ForegroundColor Green
