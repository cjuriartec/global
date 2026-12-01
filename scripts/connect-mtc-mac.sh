#!/usr/bin/env bash
# ==============================================================================
# connect-mtc-mac.sh  —  VPN GlobalProtect (MTC) en macOS, usuario/contraseña + HIP
#
# Igual que connect-on-mac.sh pero SIN SSO de Microsoft: este portal usa
# autenticación clásica de usuario + contraseña. La contraseña se pide de forma
# INTERACTIVA (no se ve al teclear, no queda en el archivo ni en el historial).
#
# Mismo HIP que ON: config/hipreport.sh (de hecho se capturó para el MTC, que fue
# el que empezó a exigir la postura Windows). --os Windows cuadra con el HIP.
#
# Usa gpclient (que por dentro es openconnect). Modo prueba: server/user
# hardcodeados abajo; la contraseña se pide al correr.
#
# Uso:
#   1) Rellena VPN_SERVER y VPN_USER abajo.
#   2) ./scripts/connect-mtc-mac.sh
#   Ctrl+C para desconectar.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

log()  { printf '\033[1;34m[connect-mtc]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[connect-mtc]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[connect-mtc]\033[0m %s\n' "$*" >&2; exit 1; }

# ==============================================================================
# CONFIGURACIÓN HARDCODEADA (modo prueba)  ←  RELLENA VPN_SERVER y VPN_USER
# ==============================================================================
VPN_SERVER='vpn.mtc.gob.pe'          # <-- portal/gateway real del MTC
VPN_USER='mtc\ogaspar-prov'                  # <-- tu usuario (p.ej. dominio\usuario)
VPN_OS='Windows'                                   # coherente con el HIP (Windows 11)
CLIENT_VERSION='6.2.8-263'                          # misma versión que el HIP
HIP_SCRIPT="$REPO_DIR/config/hipreport.sh"          # mismo informe HIP que ON
# ==============================================================================

command -v gpclient >/dev/null 2>&1 || \
    die "No encuentro 'gpclient'. Instálalo:  brew install --cask yuezk/gp-connect/gp-connect"
[ -f "$HIP_SCRIPT" ] || die "No encuentro el informe HIP: $HIP_SCRIPT"
chmod +x "$HIP_SCRIPT" 2>/dev/null || true

case "$VPN_SERVER" in CAMBIA-*) die "Edita VPN_SERVER en el script (sigue con el valor de ejemplo).";; esac
case "$VPN_USER"   in CAMBIA-*) die "Edita VPN_USER en el script (sigue con el valor de ejemplo).";; esac

# Cierra clientes GUI que compiten por el túnel; avisa del daemon oficial.
osascript -e 'quit app "GlobalProtect"' 2>/dev/null || true
osascript -e 'quit app "GP Connect"' 2>/dev/null || true
if pgrep -x PanGPS >/dev/null 2>&1; then
    warn "El daemon oficial 'PanGPS' sigue activo y puede chocar. Páralo:  sudo pkill -x PanGPS"
fi

# --- Contraseña interactiva (no se ve, no queda en archivo ni historial) ------
VPN_PASSWORD=''
read -r -s -p "[connect-mtc] Contraseña de ${VPN_USER}: " VPN_PASSWORD; echo >&2
[ -n "$VPN_PASSWORD" ] || die "Contraseña vacía."

LOGF="/tmp/connect-mtc-mac.log"
VERBOSE=()
[ "${DEBUG:-0}" = "1" ] && VERBOSE=(-vv)   # DEBUG=1 ./scripts/connect-mtc-mac.sh

log "Conectando al MTC ${VPN_SERVER} como ${VPN_USER}... (log: $LOGF)"
log "Pedirá tu clave de macOS (sudo) para el túnel. Ctrl+C para desconectar."
log "HIP: $HIP_SCRIPT"

# La contraseña entra por stdin (--passwd-on-stdin). sudo pide SU clave por la
# terminal (tty), aparte del pipe. PIPESTATUS[1] = código de gpclient (el 2º del
# pipe: printf | gpclient | tee). tee deja todo en $LOGF.
set +e
printf '%s' "$VPN_PASSWORD" | sudo -E gpclient connect "$VPN_SERVER" \
    --user "$VPN_USER" \
    --os "$VPN_OS" \
    --client-version "$CLIENT_VERSION" \
    --hip "$HIP_SCRIPT" \
    --passwd-on-stdin ${VERBOSE[@]+"${VERBOSE[@]}"} 2>&1 | tee "$LOGF"
rc=${PIPESTATUS[1]}
unset VPN_PASSWORD
exit "$rc"
