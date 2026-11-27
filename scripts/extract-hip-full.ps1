# ==============================================================================
# extract-hip-full.ps1  —  SOLO LECTURA, NO requiere administrador
#
# Objetivo: capturar el INFORME HIP REAL y COMPLETO que genera el GlobalProtect
# oficial, para incrustarlo en el contenedor (OpenConnect) y que el MTC lo acepte.
#
# Hace, en orden:
#   1. Busca el bloque XML <hip-report>...</hip-report> completo en TODOS los
#      logs de GlobalProtect (todas las ubicaciones y rotaciones .old),
#      leyendo incluso archivos que el servicio GP tiene abiertos (bloqueados).
#   2. Si existe un ZIP de "Collect Logs" del agente, lo abre y lo busca dentro.
#   3. Si no hay XML, vuelca la POSTURA COMPLETA (JSON) de PanGpHip.log para
#      reconstruir el informe.
#   4. Recoge identidad (host-id, SO, cliente, MAC) y el nivel de log actual.
#
# Resultado: carpeta  hip-real\  en el Escritorio, con los archivos capturados.
#
# Uso (PowerShell normal, NO hace falta Administrador):
#   powershell -ExecutionPolicy Bypass -File .\extract-hip-full.ps1
#
# >>> PARA MAXIMIZAR EL EXITO (muy recomendado) <<<
#   Antes de correrlo, pon GlobalProtect en modo de log detallado:
#     1. Clic en el icono de GlobalProtect (bandeja) > menu (3 barras) > Settings.
#     2. Pestana "Troubleshooting" > "Logging Level" = Dump  > Apply/OK.
#        (Normalmente NO pide administrador.)
#     3. Desconecta y reconecta GlobalProtect al MTC.
#     4. Ahora si, corre este script.
#   Con nivel Dump, el <hip-report> completo queda escrito en los logs.
# ==============================================================================

$ErrorActionPreference = 'SilentlyContinue'

$desktop = [Environment]::GetFolderPath('Desktop')
$outDir  = Join-Path $desktop 'hip-real'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$report = [System.Collections.Generic.List[string]]::new()
function Log($t) { $report.Add($t); Write-Host $t }

Log "===== CAPTURA HIP REAL (solo lectura) ====="
Log ("Fecha: " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Log ("Salida: " + $outDir)
Log ""

# ------------------------------------------------------------------------------
# Lector capaz de abrir archivos bloqueados por el servicio GlobalProtect
# ------------------------------------------------------------------------------
function Read-LockedText([string]$path) {
    try {
        $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs)
        $txt = $sr.ReadToEnd()
        $sr.Close(); $fs.Close()
        return $txt
    } catch {
        return ""
    }
}

# ------------------------------------------------------------------------------
# 1. Reunir TODOS los archivos de log candidatos
# ------------------------------------------------------------------------------
$roots = @(
    "$env:ProgramFiles\Palo Alto Networks\GlobalProtect",
    "${env:ProgramFiles(x86)}\Palo Alto Networks\GlobalProtect",
    "$env:LOCALAPPDATA\Palo Alto Networks\GlobalProtect",
    "$env:APPDATA\Palo Alto Networks\GlobalProtect",
    "$env:ProgramData\Palo Alto Networks\GlobalProtect",
    "$env:USERPROFILE\AppData\Local\Palo Alto Networks\GlobalProtect"
)

$files = [System.Collections.Generic.List[string]]::new()
foreach ($r in $roots) {
    if (Test-Path $r) {
        Get-ChildItem -Path $r -Recurse -File -Include *.log,*.log.old,*.txt,*.xml,*.dat -ErrorAction SilentlyContinue |
            ForEach-Object { $files.Add($_.FullName) }
    }
}

# Incluir ZIPs de "Collect Logs" (GlobalProtectLogs*.zip) y expandirlos
foreach ($dir in @($desktop, "$env:USERPROFILE\Downloads", $env:TEMP)) {
    Get-ChildItem -Path $dir -Filter 'GlobalProtectLogs*.zip' -ErrorAction SilentlyContinue | ForEach-Object {
        $ex = Join-Path $env:TEMP ("gplogs_" + $_.BaseName)
        try {
            if (Test-Path $ex) { Remove-Item $ex -Recurse -Force }
            Expand-Archive -Path $_.FullName -DestinationPath $ex -Force
            Log ("ZIP de logs expandido: " + $_.FullName)
            Get-ChildItem -Path $ex -Recurse -File -ErrorAction SilentlyContinue |
                ForEach-Object { $files.Add($_.FullName) }
        } catch {}
    }
}

Log ("Archivos de log encontrados: " + $files.Count)
Log ""

# ------------------------------------------------------------------------------
# 2. Buscar el bloque XML <hip-report> ... </hip-report> completo
# ------------------------------------------------------------------------------
$rxReport = [regex]::new('<hip-report.*?</hip-report>', ([System.Text.RegularExpressions.RegexOptions]::Singleline))
$found = [System.Collections.Generic.List[object]]::new()

foreach ($f in ($files | Select-Object -Unique)) {
    $txt = Read-LockedText $f
    if ([string]::IsNullOrEmpty($txt)) { continue }
    if ($txt.IndexOf('hip-report', [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
    $m = $rxReport.Matches($txt)
    foreach ($mm in $m) {
        $found.Add([pscustomobject]@{ File = $f; Length = $mm.Value.Length; Xml = $mm.Value })
    }
}

if ($found.Count -gt 0) {
    Log "***** INFORME HIP XML ENCONTRADO *****"
    $i = 0
    foreach ($fd in ($found | Sort-Object Length -Descending)) {
        $i++
        $dest = Join-Path $outDir ("hip-report-{0}.xml" -f $i)
        $fd.Xml | Out-File -FilePath $dest -Encoding utf8
        Log ("  [$i] " + $fd.Length + " bytes  <- " + $fd.File)
        Log ("       guardado en: " + $dest)
    }
    Log ""
    Log ">>> Este es el dato clave. Pasale a Claude el XML mas grande (hip-report-1.xml)."
} else {
    Log "***** NO se encontro el XML <hip-report> completo en los logs. *****"
    Log "    Probablemente el nivel de log no esta en Dump."
    Log "    Sube el nivel a Dump (ver cabecera del script), reconecta y vuelve a correrlo."
    Log ""
}

# ------------------------------------------------------------------------------
# 3. Respaldo: volcar POSTURA COMPLETA y contexto 'hip-report' de los logs clave
# ------------------------------------------------------------------------------
$keyLogs = @(
    "$env:ProgramFiles\Palo Alto Networks\GlobalProtect\PanGpHip.log",
    "$env:ProgramFiles\Palo Alto Networks\GlobalProtect\PanGpHipMp.log",
    "$env:ProgramFiles\Palo Alto Networks\GlobalProtect\PanGPS.log",
    "${env:ProgramFiles(x86)}\Palo Alto Networks\GlobalProtect\PanGpHip.log",
    "${env:ProgramFiles(x86)}\Palo Alto Networks\GlobalProtect\PanGPS.log"
)
foreach ($kl in $keyLogs) {
    if (Test-Path $kl) {
        $txt = Read-LockedText $kl
        if ([string]::IsNullOrEmpty($txt)) { continue }
        $base = Split-Path $kl -Leaf
        # a) ultimas 1500 lineas crudas (postura reciente)
        $lines = $txt -split "`r?`n"
        $tail = $lines | Select-Object -Last 1500
        $tail | Out-File -FilePath (Join-Path $outDir ("tail-" + $base + ".txt")) -Encoding utf8
        # b) solo lineas con posible contenido de informe/categorias
        $ctx = $lines | Where-Object { $_ -match 'hip-report|hipreport|host-id|category|categories|"name"|"vendor"|"version"|"engine|"signature"|real.?time|encrypt|firewall|patch|Prod name' }
        if ($ctx) { $ctx | Out-File -FilePath (Join-Path $outDir ("contexto-" + $base + ".txt")) -Encoding utf8 }
        Log ("Volcado: " + $base + "  (tail-" + $base + ".txt" + ($(if ($ctx) { ", contexto-" + $base + ".txt" } else { "" })) + ")")
    }
}
Log ""

# ------------------------------------------------------------------------------
# 4. Identidad, cliente y nivel de log actual
# ------------------------------------------------------------------------------
Log "----- IDENTIDAD / CLIENTE -----"
Log ("ComputerName : " + $env:COMPUTERNAME)
Log ("UserDomain   : " + $env:USERDOMAIN)
Log ("MachineGuid  : " + (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography').MachineGuid)
$os = Get-CimInstance Win32_OperatingSystem
Log ("OS           : " + $os.Caption + " " + $os.Version + " " + $os.OSArchitecture)
$gpexe = "$env:ProgramFiles\Palo Alto Networks\GlobalProtect\PanGPA.exe"
if (-not (Test-Path $gpexe)) { $gpexe = "${env:ProgramFiles(x86)}\Palo Alto Networks\GlobalProtect\PanGPA.exe" }
if (Test-Path $gpexe) { Log ("GP ClientVer : " + (Get-Item $gpexe).VersionInfo.ProductVersion) }
$nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'PANGP|Virtual|Hyper-V|WSL|Loopback|VPN' } | Select-Object -First 1
if ($nic) { Log ("MAC activa   : " + $nic.MacAddress + "  (" + $nic.InterfaceDescription + ")") }

# nivel de log actual (si es legible)
foreach ($rk in @('HKCU:\Software\Palo Alto Networks\GlobalProtect\Settings',
                  'HKLM:\SOFTWARE\Palo Alto Networks\GlobalProtect\Settings',
                  'HKLM:\SOFTWARE\WOW6432Node\Palo Alto Networks\GlobalProtect\Settings')) {
    $k = Get-ItemProperty $rk
    if ($k) {
        foreach ($n in $k.PSObject.Properties.Name) {
            if ($n -match 'log|level|debug') { Log ("LogSetting   : [$rk] $n = " + $k.$n) }
        }
    }
}
Log ""

# ------------------------------------------------------------------------------
# Guardar informe y cerrar
# ------------------------------------------------------------------------------
$report -join "`r`n" | Out-File -FilePath (Join-Path $outDir 'RESUMEN.txt') -Encoding utf8
Log "==================================================================="
Log " Listo. Comprime la carpeta y pasasela a Claude:"
Log ("   " + $outDir)
Log " Lo mas importante, si aparecio: hip-report-1.xml"
Log " Si no aparecio el XML: sube el log a Dump, reconecta y repite."
Log "==================================================================="
