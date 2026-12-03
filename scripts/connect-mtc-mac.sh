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

# ------------------------------------------------------------------------------
# Limpieza robusta al salir (trap)
#
# openconnect reescribe la tabla de rutas y el DNS al conectar, y SOLO los
# restaura si recibe un cierre limpio (SIGINT, p.ej. Ctrl+C). Si el proceso muere
# de golpe —al cerrar VSCode, que manda SIGHUP/SIGKILL a la terminal, o al matar
# el shell— ese teardown NO corre: la ruta por defecto queda apuntando a un túnel
# muerto y el DNS a los resolvers de la VPN. Resultado: sin internet aunque
# cambies de WiFi, hasta reiniciar la Mac.
#
# Este trap lo evita: fuerza el cierre limpio de openconnect (SIGINT vía sudo) y,
# si la red quedó rota igual, la restaura reiniciando el WiFi y limpiando la caché
# DNS. 'sudo -n' reusa el timestamp aún caliente del sudo del túnel; si ya expiró,
# la parte con privilegios se omite en silencio (pero openconnect ya habrá
# recibido la señal por la terminal en el caso normal de Ctrl+C).
#
# NOTA: lo más seguro sigue siendo correr la VPN en una terminal propia (no la
# integrada de VSCode) y desconectar con Ctrl+C. Esto es defensa en profundidad.
# ------------------------------------------------------------------------------
cleanup() {
    trap - INT TERM HUP EXIT          # desarma para no re-entrar
    set +e

    # 1) Cierre limpio de gpclient/openconnect (corren como root -> sudo -n).
    #    SIGINT dispara el teardown propio de openconnect (restaura ruta y DNS).
    sudo -n pkill -INT  -f 'gpclient|openconnect' 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -f 'gpclient|openconnect' >/dev/null 2>&1 || break
        sleep 0.3
    done
    sudo -n pkill -TERM -f 'gpclient|openconnect' 2>/dev/null || true

    # 2) ¿La ruta por defecto quedó colgando de un túnel muerto (o no hay ruta)?
    local defif
    defif="$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"
    if [ -z "$defif" ] || [ "${defif#utun}" != "$defif" ]; then
        warn "La red quedó rota (ruta por defecto -> '${defif:-ninguna}'). Restaurando..."
        local wifi_dev
        wifi_dev="$(networksetup -listallhardwareports 2>/dev/null \
            | awk '/Hardware Port: Wi-Fi/{getline; print $2; exit}')"
        if [ -n "$wifi_dev" ]; then
            networksetup -setairportpower "$wifi_dev" off 2>/dev/null || true
            sleep 1
            networksetup -setairportpower "$wifi_dev" on  2>/dev/null || true
            warn "WiFi ($wifi_dev) reiniciado; la red debería volver por DHCP."
        else
            warn "No pude hallar el WiFi; si no hay internet, reinícialo a mano."
        fi
        # 3) Limpia caché/resolvers DNS (pudieron quedar en los de la VPN).
        sudo -n killall -HUP mDNSResponder 2>/dev/null || true
        sudo -n dscacheutil -flushcache    2>/dev/null || true
    fi

    log "Limpieza completa."
}
on_signal() { echo >&2; warn "Señal recibida, desconectando limpiamente..."; cleanup; exit 130; }
trap on_signal INT TERM HUP
trap cleanup   EXIT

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
