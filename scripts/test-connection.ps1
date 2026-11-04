<#
.SYNOPSIS
    Diagnostico y verificacion de conectividad para el Gateway VPN y el Proxy RDP.
.DESCRIPTION
    Realiza pruebas de:
    1. Estado del contenedor unico 'gp_gateway_empresa2'.
    2. Existencia de la interfaz VPN tun0 e IP asignada.
    3. Conectividad ICMP/TCP hacia el host remoto (172.22.48.52) desde el contenedor.
    4. Disponibilidad del puerto local 127.0.0.1:13389 en Windows.
#>

[CmdletBinding()]
param()

$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

# Cargar variables de .env.mtc
$EnvFile = Join-Path $ProjectRoot ".env.mtc"
$localPort = 13389
$targetHost = "172.22.48.52"
$targetPort = 3389

if (Test-Path $EnvFile) {
    Get-Content $EnvFile | Where-Object { $_ -match '^([^#=]+)=(.*)$' } | ForEach-Object {
        if ($_ -match '^LOCAL_RDP_PORT=(.*)$') { $localPort = [int]$matches[1].Trim() }
        if ($_ -match '^RDP_TARGET_HOST=(.*)$') { $targetHost = $matches[1].Trim() }
        if ($_ -match '^RDP_TARGET_PORT=(.*)$') { $targetPort = [int]$matches[1].Trim() }
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  DIAGNOSTICO: GATEWAY GLOBALPROTECT Y PROXY RDP (UNICO)   " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Puerto Local : 127.0.0.1:$localPort" -ForegroundColor Gray
Write-Host "Destino RDP  : ${targetHost}:${targetPort}" -ForegroundColor Gray
Write-Host ""

# Test 1: Contenedor unico
Write-Host "[1/4] Verificando contenedor unico 'gp_gateway_empresa2'..." -ForegroundColor Yellow
$state = docker inspect --format='{{.State.Status}}' gp_gateway_empresa2 2>$null
$health = docker inspect --format='{{.State.Health.Status}}' gp_gateway_empresa2 2>$null

if ($state -eq "running") {
    Write-Host "  [OK] Contenedor en ejecucion (Estado de salud: $health)" -ForegroundColor Green
} else {
    Write-Host "  [FAIL] El contenedor no esta corriendo (Estado: $state)" -ForegroundColor Red
    Write-Host "  Ejecuta '.\scripts\start.ps1' para iniciarlo." -ForegroundColor Gray
    exit 1
}

# Test 2: Interfaz tun0
Write-Host "[2/4] Verificando interfaz VPN 'tun0' dentro del contenedor..." -ForegroundColor Yellow
$tunInfo = docker exec gp_gateway_empresa2 ip -4 addr show dev tun0 2>$null
if ($LASTEXITCODE -eq 0 -and $tunInfo -match 'inet\s+([0-9\.]+)') {
    $tunIp = $matches[1]
    Write-Host "  [OK] Interfaz tun0 activa con IP interna: $tunIp" -ForegroundColor Green
} else {
    Write-Host "  [FAIL] La interfaz tun0 no esta presente o no tiene IP asignada." -ForegroundColor Red
    Write-Host "  Revisa los logs con: docker compose logs gateway" -ForegroundColor Gray
}

# Test 3: Conectividad hacia el host remoto desde el contenedor
Write-Host "[3/4] Probando conectividad hacia $targetHost desde el tunel VPN..." -ForegroundColor Yellow
$pingResult = docker exec gp_gateway_empresa2 ping -c 2 -W 3 "$targetHost" 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "  [OK] Ping exitoso hacia $targetHost a traves de tun0" -ForegroundColor Green
} else {
    Write-Host "  [INFO] El servidor no respondio a ICMP Ping (puede estar bloqueado por firewall interno)." -ForegroundColor Gray
    Write-Host "  Probando puerto TCP $targetPort mediante nc/socat..." -ForegroundColor Yellow
    $tcpTest = docker exec gp_gateway_empresa2 nc -z -w 3 "$targetHost" "$targetPort" 2>&1
    if ($LASTEXITCODE -eq 0) {
        Write-Host "  [OK] Puerto TCP $targetPort accesible en $targetHost" -ForegroundColor Green
    } else {
        Write-Host "  [AVISO] No se pudo conectar directamente al puerto TCP $targetPort en $targetHost." -ForegroundColor DarkYellow
    }
}

# Test 4: Disponibilidad del socket local en Windows
Write-Host "[4/4] Probando puerto local Windows 127.0.0.1:$localPort..." -ForegroundColor Yellow
try {
    $tcpClient = New-Object System.Net.Sockets.TcpClient
    $connect = $tcpClient.BeginConnect("127.0.0.1", $localPort, $null, $null)
    $success = $connect.AsyncWaitHandle.WaitOne(3000, $false)
    if ($success -and $tcpClient.Connected) {
        $tcpClient.EndConnect($connect)
        $tcpClient.Close()
        Write-Host "  [OK] El puerto 127.0.0.1:$localPort esta abierto y respondiendo en Windows!" -ForegroundColor Green
    } else {
        $tcpClient.Close()
        Write-Host "  [FAIL] No se pudo establecer conexion TCP con 127.0.0.1:$localPort." -ForegroundColor Red
    }
} catch {
    Write-Host "  [FAIL] Error probando socket local: $_" -ForegroundColor Red
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "Diagnostico finalizado." -ForegroundColor Cyan
Write-Host "Para conectar Escritorio Remoto ejecuta:" -ForegroundColor White
Write-Host "mstsc.exe /v:127.0.0.1:$localPort" -ForegroundColor Yellow
