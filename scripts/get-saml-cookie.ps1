<#
.SYNOPSIS
    Asistente interactivo para obtener o configurar la Cookie SAML/SSO de GlobalProtect.
.DESCRIPTION
    Cuando una empresa utiliza autenticacion federada SAML (Microsoft Entra ID/Azure AD, Okta, Ping),
    OpenConnect necesita la cookie de autenticacion pre-login o portal obtenida tras resolver el flujo web.
    Este script facilita la captura y almacenamiento en config/cookie.txt.
#>

[CmdletBinding()]
param(
    [string]$CookieValue
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $ProjectRoot

$ConfigDir = Join-Path $ProjectRoot "config"
$CookieFile = Join-Path $ConfigDir "cookie.txt"
$EnvFile = Join-Path $ProjectRoot ".env"

if (-not (Test-Path $ConfigDir)) {
    New-Item -ItemType Directory -Path $ConfigDir -Force | Out-Null
}

# Obtener VPN_SERVER de .env si existe
$vpnServer = "vpn.empresa2.com"
if (Test-Path $EnvFile) {
    $line = Get-Content $EnvFile | Where-Object { $_ -match '^VPN_SERVER=(.*)$' } | Select-Object -First 1
    if ($line -match '^VPN_SERVER=(.*)$') {
        $vpnServer = $matches[1].Trim()
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "   ASISTENTE DE AUTENTICACION SAML / SSO (GLOBALPROTECT)    " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Muchas organizaciones configuran GlobalProtect para autenticar via Azure AD / Okta." -ForegroundColor Gray
Write-Host "En estos casos, el navegador resuelve el login y genera un token/cookie llamado" -ForegroundColor Gray
Write-Host "'prelogin-cookie' o 'portal-userauthcookie'." -ForegroundColor Gray
Write-Host ""

if ([string]::IsNullOrWhiteSpace($CookieValue)) {
    Write-Host "Como deseas proceder?" -ForegroundColor Yellow
    Write-Host "  1: Abrir el portal en el navegador para iniciar sesion" -ForegroundColor White
    Write-Host "  2: Pegar una cookie que ya tengo copiada" -ForegroundColor White
    Write-Host "  3: Salir" -ForegroundColor White
    Write-Host ""
    $opcion = Read-Host "Selecciona una opcion (1-3)"

    switch ($opcion) {
        "1" {
            $portalUrl = "https://$vpnServer/global-protect/prelogin.esp"
            Write-Host "[*] Abriendo portal en navegador: $portalUrl" -ForegroundColor Cyan
            Start-Process $portalUrl
            Write-Host ""
            Write-Host "Instrucciones en el navegador:" -ForegroundColor Yellow
            Write-Host "1. Inicia sesion con tus credenciales corporativas y completa el MFA/Authenticator." -ForegroundColor Gray
            Write-Host "2. Al finalizar, la pagina o la herramienta de red (F12) mostrara el token o la respuesta SAML." -ForegroundColor Gray
            Write-Host "   (En DevTools -> Application/Storage -> Cookies busca 'portal-userauthcookie' o 'prelogin-cookie')." -ForegroundColor Gray
            Write-Host ""
            $CookieValue = Read-Host "Pega el valor de la cookie aqui"
        }
        "2" {
            $CookieValue = Read-Host "Pega el valor de la cookie aqui"
        }
        Default {
            Write-Host "Operacion cancelada." -ForegroundColor Gray
            exit 0
        }
    }
}

$CookieValue = $CookieValue.Trim()

if ([string]::IsNullOrWhiteSpace($CookieValue)) {
    Write-Host "[ERROR] No se proporciono ninguna cookie." -ForegroundColor Red
    exit 1
}

# Guardar cookie limpia en config/cookie.txt
[System.IO.File]::WriteAllText($CookieFile, $CookieValue, [System.Text.Encoding]::UTF8)

Write-Host ""
Write-Host "[OK] Cookie guardada exitosamente en:" -ForegroundColor Green
Write-Host "     $CookieFile" -ForegroundColor White
Write-Host ""
Write-Host "IMPORTANTE:" -ForegroundColor Yellow
Write-Host "Asegurate de que en tu archivo .env tengas configurado:" -ForegroundColor White
Write-Host "VPN_AUTH_TYPE=saml_cookie" -ForegroundColor Cyan
Write-Host ""
Write-Host "Ahora puedes iniciar el contenedor con:" -ForegroundColor White
Write-Host ".\scripts\start.ps1" -ForegroundColor Yellow
