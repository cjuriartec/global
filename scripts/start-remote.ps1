<#
.SYNOPSIS
    Levanta el SUBNET ROUTER de Tailscale para exponer la red de ON a una PC remota.
.DESCRIPTION
    El tunel y el HIP los aporta GlobalProtect en este Windows (equipo gestionado).
    Este contenedor solo une este equipo a tu malla de Tailscale y anuncia las
    subredes de ON (TS_ROUTES). Una PC remota, con Tailscale instalado y "usar
    rutas de subred" activado, alcanza gitlab.on.pe, 10.1.3.52, 10.1.4.40:1433, etc.

    Antes de usar:  copia tu auth key de Tailscale en .env (TS_AUTHKEY=...).
#>
[CmdletBinding()]
param(
    [switch]$Build
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# 1. GlobalProtect tiene que estar arriba: sin el no hay ruta hacia ON.
$gp = Get-Process -Name PanGPA -ErrorAction SilentlyContinue
if (-not $gp) {
    Write-Host "[AVISO] No detecto GlobalProtect (PanGPA). Conectalo a conecta.on.pe antes de seguir." -ForegroundColor Yellow
}

# 2. La auth key tiene que estar puesta.
$envFile = Join-Path $ProjectRoot ".env"
if (-not (Test-Path $envFile)) {
    Write-Host "[ERROR] Falta .env. Copia .env.example a .env y pon TS_AUTHKEY." -ForegroundColor Red
    exit 1
}
$hasKey = Select-String -Path $envFile -Pattern '^\s*TS_AUTHKEY\s*=\s*\S' -Quiet
if (-not $hasKey) {
    Write-Host "[ERROR] TS_AUTHKEY vacio en .env." -ForegroundColor Red
    Write-Host "        Genera una en https://login.tailscale.com/admin/settings/keys y pegala." -ForegroundColor Yellow
    exit 1
}

# 3. Arrancar el subnet router.
docker compose --profile remote rm -sf tailscale_on 2>$null | Out-Null
$upArgs = @("--profile", "remote", "up", "-d")
if ($Build) { $upArgs += "--build" }
docker compose @upArgs | Out-Null

Start-Sleep 4
Write-Host ""
Write-Host "[*] Estado del nodo Tailscale:" -ForegroundColor Cyan
docker exec gp_tailscale_on tailscale status 2>$null
Write-Host ""
docker exec gp_tailscale_on tailscale ip -4 2>$null | ForEach-Object {
    Write-Host " IP del subnet router en la malla: $_" -ForegroundColor White
}

Write-Host ""
Write-Host "============== SUBNET ROUTER ON ACTIVO ==============" -ForegroundColor Green
Write-Host " Falta UNA vez en la consola de Tailscale:" -ForegroundColor White
Write-Host "   1. Machines -> on-subnet-router -> Edit route settings" -ForegroundColor Gray
Write-Host "      -> Aprueba ON: 10.1.2.0/24, 10.1.3.0/24, 10.1.4.0/24" -ForegroundColor Gray
Write-Host "      -> Aprueba MTC: 172.22.48.0/24  (RDP 172.22.48.52) si usas MTC_ROUTES" -ForegroundColor Gray
Write-Host "   2. (DNS) DNS -> Nameservers -> Add -> 10.1.2.156" -ForegroundColor Gray
Write-Host "      -> Restrict to domain:  on.pe   (repite: onempresas.pe)" -ForegroundColor Gray
Write-Host "   NOTA MTC: requiere el stack base (gateway) conectado con su HIP." -ForegroundColor Gray
Write-Host ""
Write-Host " En la PC REMOTA (una sola vez):" -ForegroundColor White
Write-Host "   - Instala Tailscale y entra a la MISMA tailnet." -ForegroundColor Gray
Write-Host "   - Windows:  tailscale up --accept-routes --accept-dns" -ForegroundColor Gray
Write-Host "   - Ya resuelve y conecta: gitlab.on.pe, testhub-qa.onempresas.pe," -ForegroundColor Gray
Write-Host "     10.1.3.52:9001, 10.1.4.40:1433, etc." -ForegroundColor Gray
Write-Host "   - MOVIL Android:  app Tailscale (misma tailnet) + 'Use subnet routes'," -ForegroundColor Gray
Write-Host "     luego RD Client -> 172.22.48.52:3389 (MTC)." -ForegroundColor Gray
Write-Host "====================================================" -ForegroundColor Green
Write-Host ""
Write-Host " IMPORTANTE: este equipo (el router) debe quedar encendido, con" -ForegroundColor Yellow
Write-Host " GlobalProtect conectado y el contenedor corriendo, para que la PC" -ForegroundColor Yellow
Write-Host " remota tenga acceso." -ForegroundColor Yellow
