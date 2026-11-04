<#
.SYNOPSIS
    Inicia el contenedor unico del Gateway VPN de Empresa 2 y Proxy RDP.
.DESCRIPTION
    Verifica los requisitos, comprueba el archivo .env, compila la imagen
    y levanta el contenedor unico en segundo plano o modo interactivo.
#>

[CmdletBinding()]
param(
    [switch]$Interactive,
    [switch]$Build
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot

Set-Location $ProjectRoot

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   Iniciando Gateway GlobalProtect Unico (Empresa 2)       " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Comprobar existencia del archivo .env
$EnvFile = Join-Path $ProjectRoot ".env"
$EnvExample = Join-Path $ProjectRoot ".env.example"

if (-not (Test-Path $EnvFile)) {
    Write-Host "[AVISO] No se encontro el archivo .env. Copiando desde .env.example..." -ForegroundColor Yellow
    Copy-Item $EnvExample $EnvFile
    Write-Host "[!] Por favor edita el archivo '$EnvFile' con los datos de la Empresa 2 antes de continuar." -ForegroundColor Red
    exit 1
}

# 2. Comprobar que Docker Desktop este en ejecucion
try {
    $dockerInfo = docker info 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Docker no responde."
    }
} catch {
    Write-Host "[ERROR] Docker Desktop no parece estar iniciado o el socket no responde." -ForegroundColor Red
    Write-Host "Inicia Docker Desktop e intentalo de nuevo." -ForegroundColor Yellow
    exit 1
}

# 3. Leer variables clave de .env
$envLines = Get-Content $EnvFile | Where-Object { $_ -match '^([^#=]+)=(.*)$' }
$config = @{}
foreach ($line in $envLines) {
    if ($line -match '^([^#=]+)=(.*)$') {
        $config[$matches[1].Trim()] = $matches[2].Trim()
    }
}

$authType = if ($config.ContainsKey("VPN_AUTH_TYPE")) { $config["VPN_AUTH_TYPE"] } else { "password" }
$localPort = if ($config.ContainsKey("LOCAL_RDP_PORT")) { $config["LOCAL_RDP_PORT"] } else { "13389" }
$targetHost = if ($config.ContainsKey("RDP_TARGET_HOST")) { $config["RDP_TARGET_HOST"] } else { "172.22.48.52" }

if ($Interactive) {
    $authType = "interactive"
}

Write-Host "[*] Servidor VPN Destino : $($config['VPN_SERVER'])" -ForegroundColor Gray
Write-Host "[*] Modo Autenticacion   : $authType" -ForegroundColor Gray
Write-Host "[*] Host Remoto RDP      : $targetHost" -ForegroundColor Gray
Write-Host "[*] Puerto Local Windows : 127.0.0.1:$localPort" -ForegroundColor Gray
Write-Host ""

# 4. Iniciar el contenedor unico
if ($authType -eq "interactive") {
    Write-Host "[*] Iniciando en modo interactivo para ingreso manual de credenciales/OTP/MFA..." -ForegroundColor Yellow
    docker compose build
    docker compose run --rm --service-ports gateway
} else {
    Write-Host "[*] Levantando contenedor unico con Docker Compose..." -ForegroundColor Green
    $composeArgs = @("up", "-d")
    if ($Build) {
        $composeArgs += "--build"
    }
    docker compose @composeArgs

    Write-Host "[*] Esperando a que el tunel VPN se establezca y pase el HealthCheck..." -ForegroundColor Cyan
    
    $maxWaitSeconds = 60
    $waited = 0
    $healthy = $false

    while ($waited -lt $maxWaitSeconds) {
        Start-Sleep -Seconds 3
        $waited += 3
        $status = (docker inspect --format='{{json .State.Health.Status}}' gp_gateway_empresa2 2>$null) -replace '"', ''
        
        if ($status -eq "healthy") {
            $healthy = $true
            break
        }
        Write-Host "    Estado actual del Gateway: $status ($waited seg)..." -ForegroundColor Gray
    }

    if ($healthy) {
        Write-Host ""
        Write-Host "============================================================" -ForegroundColor Green
        Write-Host "  GATEWAY CONECTADO Y PROXY ACTIVO                         " -ForegroundColor Green
        Write-Host "============================================================" -ForegroundColor Green
        Write-Host "  1. Abre el cliente de Escritorio Remoto de Windows:" -ForegroundColor White
        Write-Host "     mstsc.exe /v:127.0.0.1:$localPort" -ForegroundColor Yellow
        Write-Host "  2. Todo el trafico hacia $targetHost viaja por el contenedor." -ForegroundColor White
        Write-Host "  3. La conexion de la Empresa 1 en Windows no ha sido afectada." -ForegroundColor White
        Write-Host "============================================================" -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "[ADVERTENCIA] El contenedor aun no reporta 'healthy'. Revisa los logs con:" -ForegroundColor Yellow
        Write-Host "docker compose logs -f gateway" -ForegroundColor White
    }
}
