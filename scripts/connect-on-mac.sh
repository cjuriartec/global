#!/usr/bin/env bash
# ==============================================================================
# connect-on-mac.sh  —  VPN GlobalProtect (ON) en macOS con HIP personalizado
#
# Usa `gpclient` (yuezk/GlobalProtect-openconnect), que por dentro ES openconnect
# pero añade el login SSO de Microsoft (Outlook) en el navegador — la pieza que
# openconnect solo no logra en macOS (captura del `globalprotectcallback:`).
#
# Mantiene TU HIP: `--hip <ejecutable>` recibe nuestro config/hipreport.sh, que
# reproduce la postura real de la máquina Windows 9PROVCH01 (Sophos, Trellix,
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
