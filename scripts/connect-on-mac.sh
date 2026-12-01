#!/usr/bin/env bash
# ==============================================================================
# connect-on-mac.sh  —  VPN GlobalProtect (ON) en macOS con HIP personalizado
#
# Usa `gpclient` (yuezk/GlobalProtect-openconnect), que por dentro ES openconnect
# pero añade el login SSO de Microsoft (Outlook) en el navegador — la pieza que
# openconnect solo no logra en macOS (captura del `globalprotectcallback:`).
#
# Mantiene TU HIP: `--hip <ejecutable>` recibe nuestro config/hipreport.sh, que
# reproduce la postura real de la máquina Windows 9CURIACH01 (Sophos, Trellix,
# BitLocker, etc.) que el gateway de ON exige. `--os Windows` cuadra con ese HIP.
#
# Modo PRUEBA: valores hardcodeados abajo (no lee .env).
#
# Uso:
#   ./scripts/connect-on-mac.sh
#   (se abre el navegador para el login de Outlook; luego pide sudo para el túnel)
#   Ctrl+C para desconectar.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

log()  { printf '\033[1;34m[connect-on-mac]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[connect-on-mac]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[connect-on-mac]\033[0m %s\n' "$*" >&2; exit 1; }

# ==============================================================================
# CONFIGURACIÓN HARDCODEADA (modo prueba)
# ==============================================================================
VPN_SERVER='conecta.on.pe'                        # portal de ON
VPN_USER='curiarte-ext@on.pe'                      # cuenta Outlook (SSO en el navegador)
VPN_OS='Windows'                                   # coherente con el HIP (Windows 11)
CLIENT_VERSION='6.2.8-263'                         # misma versión que el HIP
HIP_SCRIPT="$REPO_DIR/config/hipreport.sh"         # informe HIP personalizado de ON
# ==============================================================================

command -v gpclient >/dev/null 2>&1 || \
    die "No encuentro 'gpclient'. Instálalo:  brew install --cask yuezk/gp-connect/gp-connect"
[ -f "$HIP_SCRIPT" ] || die "No encuentro el informe HIP: $HIP_SCRIPT"
chmod +x "$HIP_SCRIPT" 2>/dev/null || true

# Cierra los clientes GUI que compiten por el túnel.
osascript -e 'quit app "GlobalProtect"' 2>/dev/null || true
osascript -e 'quit app "GP Connect"' 2>/dev/null || true

# El daemon oficial PanGPS no se cierra con "Quit"; avisa (pararlo necesita sudo).
if pgrep -x PanGPS >/dev/null 2>&1; then
    warn "El daemon oficial 'PanGPS' sigue activo y puede chocar por el túnel."
    warn "Si falla, páralo con:  sudo launchctl bootout system/com.paloaltonetworks.gp.pangps 2>/dev/null; sudo pkill -x PanGPS"
fi

# Auto-limpia intentos previos trabados: al morir gpauth (de usuario), cae la
# cadena gpclient. Evita el error "external-browser authentication already in
# progress" cuando un intento anterior quedó colgado en el login del gateway.
pkill -9 -f gpauth 2>/dev/null || true

LOGF="/tmp/connect-on-mac.log"
VERBOSE=()
[ "${DEBUG:-0}" = "1" ] && VERBOSE=(-vv)   # DEBUG=1 ./scripts/connect-on-mac.sh

log "Conectando a ${VPN_SERVER} como ${VPN_USER}... (log: $LOGF)"
log "Pasos: (1) escribe tu clave de macOS (sudo)."
log "(2) Por cada URL que imprima gpclient (portal y gateway): cópiala, ábrela en"
log "    Edge, completa el login; en 'Authentication Complete' haz CLIC DERECHO en"
log "    'click here to launch GlobalProtect' -> Copiar enlace, y PÉGALO aquí."
log "Ctrl+C para desconectar.   HIP: $HIP_SCRIPT"

# --browser manual: TÚ controlas el navegador y pegas el callback. Imprescindible
# aquí: el modo automático se cuelga en el 2º SAML (gateway) porque el "Always
# allow" desvía el globalprotectcallback a la app GP Connect en vez de a gpclient.
# --clean evita reusar cookies viejas. --os Windows cuadra con el HIP.
# tee deja todo en $LOGF para diagnóstico; PIPESTATUS preserva el código de gpclient.
set +e
sudo -E gpclient connect "$VPN_SERVER" \
    --user "$VPN_USER" \
    --os "$VPN_OS" \
    --client-version "$CLIENT_VERSION" \
    --hip "$HIP_SCRIPT" \
    --clean \
    --browser manual ${VERBOSE[@]+"${VERBOSE[@]}"} 2>&1 | tee "$LOGF"
exit "${PIPESTATUS[0]}"
