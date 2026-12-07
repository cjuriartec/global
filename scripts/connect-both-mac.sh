#!/usr/bin/env bash
# ==============================================================================
# connect-both-mac.sh  —  VPN GlobalProtect ON + MTC a la vez, en una sola ventana
#
# Levanta los DOS túneles (ON y MTC) desde una misma terminal:
#
#   - MTC  -> en BACKGROUND. Su única interacción es la contraseña, que se pide
#             al inicio; luego corre solo y su salida va a /tmp/connect-mtc-mac.log.
#   - ON   -> en PRIMER PLANO. Su login es `--browser manual`: hay que pegar los
#             callbacks del navegador en vivo, así que NO se puede backgroundear.
#             Ocupa esta ventana hasta que lo cortes.
#
# Un solo Ctrl+C desconecta AMBOS limpiamente. Aquí el teardown por patrón
# (pkill -f 'gpclient|openconnect') es correcto A PROPÓSITO: este wrapper gestiona
# exactamente esos dos túneles, y matarlos a los dos es justo lo que se busca.
# (En los scripts individuales ese mismo patrón sería un bug si quisieras dos
#  túneles independientes; aquí no, porque el objetivo es cerrarlos juntos.)
#
# AVISO sobre rutas: cada túnel es openconnect y reescribe la ruta por defecto.
# Si AMBOS gateways son full-tunnel (empujan 0.0.0.0/0) pelearán: el último en
# conectar gana la ruta por defecto y el otro puede quedar sin salida. Conviven
# bien solo si al menos uno es split-tunnel. Como no lo sabemos, al final se
# imprime un diagnóstico de la tabla de rutas para que lo verifiques en vivo.
#
# Uso:
#   ./scripts/connect-both-mac.sh
#   (1) clave de macOS (sudo)   (2) contraseña del MTC
#   (3) completa el login de ON en el navegador y pega los callbacks aquí.
#   Ctrl+C para desconectar ambos.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

log()  { printf '\033[1;34m[connect-both]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[connect-both]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[connect-both]\033[0m %s\n' "$*" >&2; exit 1; }

# ==============================================================================
# CONFIGURACIÓN HARDCODEADA (modo prueba)
# Refleja los valores de connect-on-mac.sh y connect-mtc-mac.sh. Si cambias uno
# allí, cámbialo también aquí (este wrapper no lee esos scripts).
# ==============================================================================
# --- ON (SSO Microsoft, browser manual) ---
ON_SERVER='conecta.on.pe'
ON_USER='curiarte-ext@on.pe'
# --- MTC (usuario/contraseña) ---
MTC_SERVER='vpn.mtc.gob.pe'
MTC_USER='mtc\ogaspar-prov'
# --- DNS con alcance de dominio para ON ---
# ON es split-tunnel y NO configura search/split-DNS, así que al conectar MTC
# (DNS principal del sistema) los *.on.pe dejan de resolverse. Este resolver
# fuerza a macOS a mandar SOLO los *.on.pe a los DNS internos de ON, sin tocar
# el resto (que sigue por MTC/en0). Se crea al conectar y se borra en cleanup.
ON_DNS_DOMAIN='on.pe'
ON_DNS_SERVERS=('10.1.2.156' '10.1.2.175')         # DNS internos que reporta ON
ON_RESOLVER_FILE="/etc/resolver/${ON_DNS_DOMAIN}"
# --- comunes ---
VPN_OS='Windows'                                   # coherente con el HIP (Windows 11)
CLIENT_VERSION='6.2.8-263'                          # misma versión que el HIP
HIP_SCRIPT="$REPO_DIR/config/hipreport.sh"          # informe HIP personalizado
ON_LOG='/tmp/connect-on-mac.log'
MTC_LOG='/tmp/connect-mtc-mac.log'
# ==============================================================================

command -v gpclient >/dev/null 2>&1 || \
    die "No encuentro 'gpclient'. Instálalo:  brew install --cask yuezk/gp-connect/gp-connect"
[ -f "$HIP_SCRIPT" ] || die "No encuentro el informe HIP: $HIP_SCRIPT"
chmod +x "$HIP_SCRIPT" 2>/dev/null || true

VERBOSE=()
[ "${DEBUG:-0}" = "1" ] && VERBOSE=(-vv)   # DEBUG=1 ./scripts/connect-both-mac.sh

# Cierra clientes GUI que compiten por el túnel; avisa del daemon oficial.
osascript -e 'quit app "GlobalProtect"' 2>/dev/null || true
osascript -e 'quit app "GP Connect"' 2>/dev/null || true
if pgrep -x PanGPS >/dev/null 2>&1; then
    warn "El daemon oficial 'PanGPS' sigue activo y puede chocar. Páralo:  sudo pkill -x PanGPS"
fi
# Limpia logins de ON trabados (evita 'external-browser authentication already in progress').
pkill -9 -f gpauth 2>/dev/null || true

# --- sudo una sola vez + keep-alive -------------------------------------------
# Ambos gpclient necesitan root. Cacheamos el timestamp ahora y lo refrescamos en
# background para que el MTC (que corre en background) no se quede pidiendo clave.
log "Necesito tu clave de macOS (sudo) para los túneles."
sudo -v || die "sudo falló."
( while true; do sudo -n true 2>/dev/null || exit; sleep 50; done ) &
SUDO_KEEP=$!

# --- Contraseña del MTC (no se ve, no queda en archivo ni historial) ----------
MTC_PASSWORD=''
read -r -s -p "[connect-both] Contraseña del MTC (${MTC_USER}): " MTC_PASSWORD; echo >&2
[ -n "$MTC_PASSWORD" ] || die "Contraseña del MTC vacía."

# ------------------------------------------------------------------------------
# Limpieza robusta al salir (trap) — cierra AMBOS túneles.
# Mismo mecanismo que los scripts individuales; aquí el patrón mata los dos
# gpclient/openconnect a propósito (es el objetivo del wrapper).
# ------------------------------------------------------------------------------
cleanup() {
    trap - INT TERM HUP EXIT          # desarma para no re-entrar
    set +e

    kill "$SUDO_KEEP" 2>/dev/null || true         # para el keep-alive de sudo
    kill "${DIAG_PID:-}" 2>/dev/null || true       # para el diagnóstico si sigue vivo
    kill "${RESOLVER_PID:-}" 2>/dev/null || true   # para el vigilante del resolver

    # 0) Borra el resolver de ON (si lo creamos) y refresca la caché DNS.
    if [ -f "$ON_RESOLVER_FILE" ]; then
        sudo -n rm -f "$ON_RESOLVER_FILE" 2>/dev/null || true
        sudo -n killall -HUP mDNSResponder 2>/dev/null || true
    fi

    # 1) Cierre limpio de AMBOS gpclient/openconnect (root -> sudo -n). SIGINT
    #    dispara el teardown de openconnect (restaura ruta y DNS de cada túnel).
    sudo -n pkill -INT  -f 'gpclient|openconnect' 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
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
        sudo -n killall -HUP mDNSResponder 2>/dev/null || true
        sudo -n dscacheutil -flushcache    2>/dev/null || true
    fi

    log "Limpieza completa (ambos túneles)."
}
on_signal() { echo >&2; warn "Señal recibida, desconectando AMBOS túneles..."; cleanup; exit 130; }
trap on_signal INT TERM HUP
trap cleanup   EXIT

# ------------------------------------------------------------------------------
# 1) MTC en BACKGROUND (no interactivo: la clave entra por stdin).
# ------------------------------------------------------------------------------
log "Levantando MTC ${MTC_SERVER} en background... (log: $MTC_LOG)"
printf '%s' "$MTC_PASSWORD" | sudo -E gpclient connect "$MTC_SERVER" \
    --user "$MTC_USER" \
    --os "$VPN_OS" \
    --client-version "$CLIENT_VERSION" \
    --hip "$HIP_SCRIPT" \
    --passwd-on-stdin ${VERBOSE[@]+"${VERBOSE[@]}"} >"$MTC_LOG" 2>&1 &
MTC_PID=$!
unset MTC_PASSWORD
log "MTC lanzado (pid $MTC_PID). Sigue su progreso con:  tail -f $MTC_LOG"

# ------------------------------------------------------------------------------
# Diagnóstico de rutas: tras ~25s vuelca el estado para ver si conviven o pelean.
# ------------------------------------------------------------------------------
(
    sleep 25
    {
        echo "===== DIAGNÓSTICO DE RUTAS ($(date '+%H:%M:%S')) ====="
        echo "-- Interfaces utun activas --"
        ifconfig 2>/dev/null | awk '/^utun[0-9]/{print $1}' | sed 's/:$//'
        echo "-- Ruta por defecto --"
        route -n get default 2>/dev/null | awk '/interface:/{print "  default -> "$2}'
        echo "   (si ves una sola utun aquí y ambos túneles están arriba, uno"
        echo "    probablemente perdió su ruta por defecto: revisa split vs full-tunnel)"
        echo "======================================================"
    } >&2
) &
DIAG_PID=$!

# ------------------------------------------------------------------------------
# Resolver con alcance de dominio para ON — se crea SOLO cuando ON ya conectó.
#
# OJO al huevo-y-gallina: el portal 'conecta.on.pe' TAMBIÉN es *.on.pe. Si el
# resolver existiera antes de conectar, 'conecta.on.pe' se resolvería por los DNS
# internos de ON (10.1.2.x), que NO son alcanzables hasta estar dentro del túnel
# -> ON nunca conecta (dns error). Por eso este vigilante espera a que el log de
# ON muestre 'Connected to VPN' y RECIÉN ahí crea el resolver.
# ------------------------------------------------------------------------------
: >"$ON_LOG"   # arranca limpio para que el grep del vigilante no vea runs viejos
log "Resolver *.${ON_DNS_DOMAIN} -> ${ON_DNS_SERVERS[*]} se creará cuando ON conecte."
(
    for _ in $(seq 1 240); do          # ~120s máx esperando a ON
        if grep -q 'Connected to VPN' "$ON_LOG" 2>/dev/null; then
            sudo -n mkdir -p /etc/resolver 2>/dev/null || true
            if printf 'nameserver %s\n' "${ON_DNS_SERVERS[@]}" \
                 | sudo -n tee "$ON_RESOLVER_FILE" >/dev/null 2>&1; then
                sudo -n killall -HUP mDNSResponder 2>/dev/null || true
                printf '\033[1;34m[connect-both]\033[0m %s\n' \
                    "ON conectado: resolver *.${ON_DNS_DOMAIN} creado." >&2
            else
                printf '\033[1;33m[connect-both]\033[0m %s\n' \
                    "ON conectado pero no pude crear $ON_RESOLVER_FILE (¿sudo expiró?)." >&2
            fi
            exit 0
        fi
        sleep 0.5
    done
    printf '\033[1;33m[connect-both]\033[0m %s\n' \
        "ON no conectó a tiempo; no creé el resolver de ${ON_DNS_DOMAIN}." >&2
) &
RESOLVER_PID=$!

# ------------------------------------------------------------------------------
# 2) ON en PRIMER PLANO (login manual por navegador). Bloquea esta ventana.
# ------------------------------------------------------------------------------
log "Ahora conecto ON ${ON_SERVER} como ${ON_USER} en PRIMER PLANO."
log "Por cada URL que imprima gpclient: ábrela en Edge, completa el login y, en"
log "'Authentication Complete', clic derecho en 'click here to launch GlobalProtect'"
log "-> Copiar enlace, y PÉGALO aquí.   (log: $ON_LOG)"
log "Ctrl+C desconecta AMBOS túneles."

set +e
sudo -E gpclient connect "$ON_SERVER" \
    --user "$ON_USER" \
    --os "$VPN_OS" \
    --client-version "$CLIENT_VERSION" \
    --hip "$HIP_SCRIPT" \
    --clean \
    --browser manual ${VERBOSE[@]+"${VERBOSE[@]}"} 2>&1 | tee "$ON_LOG"
rc=${PIPESTATUS[0]}
exit "$rc"
