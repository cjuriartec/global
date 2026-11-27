#!/usr/bin/env bash
set -e

echo "============================================================"
echo "    Gateway GlobalProtect / Acceso a red ON                "
echo "============================================================"

# ------------------------------------------------------------------------------
# TUNNEL_MODE
#   builtin  -> el contenedor levanta OpenConnect y crea tun0 (comportamiento
#               clásico; requiere cookie SAML o credenciales).
#   external -> el host ya tiene GlobalProtect conectado (HIP real) y este
#               contenedor solo expone SOCKS/reenvíos. No toca tun0, ni
#               iptables, ni credenciales.
# ------------------------------------------------------------------------------
TUNNEL_MODE="${TUNNEL_MODE:-builtin}"

VPN_PID=""
SOCKS_PID=""
declare -A FWD_PIDS

cleanup() {
    echo ""
    echo "[GATEWAY] Señal de terminación recibida. Cerrando servicios..."
    pkill -x microsocks 2>/dev/null || true
    pkill -x socat 2>/dev/null || true
    if [ -n "$VPN_PID" ] && kill -0 "$VPN_PID" 2>/dev/null; then
        echo "[GATEWAY] Deteniendo OpenConnect..."
        kill -SIGINT "$VPN_PID" 2>/dev/null || true
        wait "$VPN_PID" 2>/dev/null || true
    fi
    echo "[GATEWAY] Servicios finalizados limpiamente."
    exit 0
}

trap cleanup SIGTERM SIGINT SIGHUP

PROXY_PORT="${CONTAINER_PROXY_PORT:-3389}"
TARGET_HOST="${RDP_TARGET_HOST:-172.22.48.52}"
TARGET_PORT="${RDP_TARGET_PORT:-3389}"
KS_DEST="${KILLSWITCH_DEST:-$TARGET_HOST}"

# ------------------------------------------------------------------------------
# 1. Túnel propio (solo en modo builtin)
# ------------------------------------------------------------------------------
if [ "$TUNNEL_MODE" = "builtin" ]; then

    if [ ! -c /dev/net/tun ]; then
        echo "[GATEWAY] Inicializando /dev/net/tun..."
        mkdir -p /dev/net
        mknod /dev/net/tun c 10 200 || true
        chmod 600 /dev/net/tun || true
    fi

    # Preservar enrutamiento de retorno para Docker en Windows
    ETH_DEV=$(ip route show default | awk '{print $5; exit}')
    ETH_GW=$(ip route show default | awk '{print $3; exit}')
    ETH_IP=$(ip -4 addr show dev "$ETH_DEV" 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1)

    if [ -n "$ETH_IP" ] && [ -n "$ETH_GW" ]; then
        echo "[GATEWAY NET] Preservando ruta eth0 (IP: $ETH_IP, GW: $ETH_GW)..."
        ip rule add from "$ETH_IP" table 100 2>/dev/null || true
        ip route add default via "$ETH_GW" dev "$ETH_DEV" table 100 2>/dev/null || true
    fi

    # Killswitch: solo tiene sentido si el tráfico debe salir por tun0
    if [ "${ENABLE_KILLSWITCH:-true}" = "true" ] && [ -n "$KS_DEST" ]; then
        echo "[GATEWAY SEC] Activando Killswitch para destino $KS_DEST..."
        iptables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -i lo -j ACCEPT 2>/dev/null || true
        iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -i "$ETH_DEV" -p tcp --dport "$PROXY_PORT" -j ACCEPT 2>/dev/null || true
        iptables -A OUTPUT -o "$ETH_DEV" -d "$KS_DEST" -j DROP 2>/dev/null || true
        echo "[GATEWAY SEC] Killswitch activo: Tráfico hacia $KS_DEST bloqueado fuera de tun0."
    fi

    if [ -z "$VPN_SERVER" ]; then
        echo "[GATEWAY ERROR] Variable VPN_SERVER no definida en .env"
        exit 1
    fi

    # Informe HIP: si hay uno personalizado en /config, se usa ese (copiado a una
    # ruta con permiso de ejecucion, porque /config va montado de solo lectura).
    HIP_SCRIPT="/usr/libexec/openconnect/hipreport.sh"
    if [ -f "/config/hipreport.sh" ]; then
        cp /config/hipreport.sh /tmp/hipreport.sh
        chmod +x /tmp/hipreport.sh
        HIP_SCRIPT="/tmp/hipreport.sh"
        echo "[GATEWAY HIP] Usando informe HIP personalizado (/config/hipreport.sh)."
    fi

    # User-Agent identico al cliente oficial de Windows. El MTC bloquea por
    # tipo de cliente/OS (Linux y Android caen; Windows y Mac pasan), y el UA
    # es una de las senales. Se usa un arreglo para respetar los espacios.
    DEFAULT_UA="PAN GlobalProtect/6.2.8-263 (Microsoft Windows 11 Pro , 64-bit)"
    OC=(openconnect --protocol=gp \
        --script=/usr/share/vpnc-scripts/vpnc-script \
        --csd-wrapper="$HIP_SCRIPT" \
        --os="${VPN_CLIENTOS:-win}" \
        --useragent="${VPN_USER_AGENT:-$DEFAULT_UA}")

    if [ -n "$VPN_CERT" ] && [ -f "$VPN_CERT" ]; then
        OC+=(--certificate="$VPN_CERT")
    fi

    if [ -n "$VPN_KEY" ] && [ -f "$VPN_KEY" ]; then
        OC+=(--sslkey="$VPN_KEY")
    fi

    if [ -n "$VPN_EXTRA_ARGS" ]; then
        # Division intencional en palabras (varios flags en una sola variable).
        OC+=($VPN_EXTRA_ARGS)
    fi

    AUTH_TYPE="${VPN_AUTH_TYPE:-password}"
    echo "[GATEWAY AUTH] Modo de autenticación: $AUTH_TYPE"

    case "$AUTH_TYPE" in
        "saml_cookie")
            COOKIE=""
            if [ -f "/config/cookie.txt" ]; then
                COOKIE=$(tr -d '\r\n' < /config/cookie.txt)
            elif [ -n "$VPN_SAML_COOKIE" ]; then
                COOKIE="$VPN_SAML_COOKIE"
            fi

            if [ -z "$COOKIE" ]; then
                echo "[GATEWAY ERROR] No se encontró cookie SAML en /config/cookie.txt ni en VPN_SAML_COOKIE."
                exit 1
            fi

            USER_FLAG=""
            if [ -n "$VPN_USER" ]; then
                USER_FLAG="-u $VPN_USER"
            fi

            echo "[GATEWAY AUTH] Conectando con Cookie SAML (usuario: ${VPN_USER:-?})..."
            printf "%s" "$COOKIE" | "${OC[@]}" $USER_FLAG --usergroup="${VPN_USERGROUP:-gateway:prelogin-cookie}" --passwd-on-stdin "$VPN_SERVER" &
            VPN_PID=$!
            ;;

        "interactive")
            echo "[GATEWAY AUTH] Modo interactivo activo..."
            USER_FLAG=""
            if [ -n "$VPN_USER" ]; then
                USER_FLAG="-u $VPN_USER"
            fi
            "${OC[@]}" $USER_FLAG "$VPN_SERVER" &
            VPN_PID=$!
            ;;

        "password"|*)
            if [ -z "$VPN_USER" ]; then
                echo "[GATEWAY ERROR] Variable VPN_USER no definida."
                exit 1
            fi

            echo "[GATEWAY AUTH] Conectando usuario: $VPN_USER..."
            if [ -n "$VPN_PASSWORD" ]; then
                printf "%s" "$VPN_PASSWORD" | "${OC[@]}" -u "$VPN_USER" --passwd-on-stdin "$VPN_SERVER" &
                VPN_PID=$!
            else
                echo "[GATEWAY WARN] VPN_PASSWORD vacía. Ejecutando interactivo..."
                "${OC[@]}" -u "$VPN_USER" "$VPN_SERVER" &
                VPN_PID=$!
            fi
            ;;
    esac

    echo "[GATEWAY] Esperando a que el túnel VPN tun0 esté conectado..."
    MAX_WAIT=60
    WAITED=0

    while [ "$WAITED" -lt "$MAX_WAIT" ]; do
        if ! kill -0 "$VPN_PID" 2>/dev/null; then
            echo "[GATEWAY ERROR] OpenConnect finalizó inesperadamente. Revisa credenciales o servidor."
            exit 1
        fi

        if ip link show dev tun0 >/dev/null 2>&1; then
            TUN_IP=$(ip -4 addr show dev tun0 2>/dev/null | awk '/inet / {print $2}')
            if [ -n "$TUN_IP" ]; then
                echo "[GATEWAY] Túnel VPN establecido en tun0 ($TUN_IP)"
                break
            fi
        fi
        sleep 1
        WAITED=$((WAITED + 1))
    done

    if [ "$WAITED" -ge "$MAX_WAIT" ]; then
        echo "[GATEWAY ERROR] Timeout esperando la interfaz tun0 tras $MAX_WAIT segundos."
        kill -SIGINT "$VPN_PID" 2>/dev/null || true
        exit 1
    fi

else
    echo "[GATEWAY MODE] Túnel externo: sin OpenConnect, sin tun0, sin iptables."
    echo "[GATEWAY MODE] El túnel y el HIP los aporta GlobalProtect en el host."
    echo "[GATEWAY NET] Rutas vistas desde el contenedor:"
    ip -4 route show 2>/dev/null | sed 's/^/    /' || true
fi

# ------------------------------------------------------------------------------
# 2. Servicios de acceso
# ------------------------------------------------------------------------------
FORWARDS="${PORT_FORWARDS:-}"
if [ -z "$FORWARDS" ] && [ "${ENABLE_SOCKS:-false}" != "true" ]; then
    FORWARDS="${PROXY_PORT}:${TARGET_HOST}:${TARGET_PORT}"
fi

start_forward() {
    local spec="$1" lport rhost rport
    IFS=':' read -r lport rhost rport <<< "$spec"
    echo "[GATEWAY] Reenvío TCP (socat): 0.0.0.0:$lport -> $rhost:$rport"
    socat -d TCP-LISTEN:${lport},fork,reuseaddr TCP:${rhost}:${rport} &
    FWD_PIDS["$spec"]=$!
}

IFS=',' read -ra FWD_LIST <<< "$FORWARDS"
for spec in "${FWD_LIST[@]}"; do
    spec="$(echo "$spec" | tr -d ' ')"
    if [ -n "$spec" ]; then
        start_forward "$spec"
    fi
done

start_socks() {
    echo "[GATEWAY] Proxy SOCKS5 (microsocks) en 0.0.0.0:${SOCKS_PORT:-1080}"
    microsocks -i 0.0.0.0 -p "${SOCKS_PORT:-1080}" &
    SOCKS_PID=$!
}
if [ "${ENABLE_SOCKS:-false}" = "true" ]; then
    start_socks
fi

if [ "$TUNNEL_MODE" = "external" ]; then
    echo "[GATEWAY OK] Proxy activo. Corriendo sobre la VPN del host."
else
    echo "[GATEWAY OK] Gateway VPN y servicios de acceso operativos."
fi

# ------------------------------------------------------------------------------
# 3. Monitoreo
# ------------------------------------------------------------------------------
while true; do
    if [ -n "$VPN_PID" ] && ! kill -0 "$VPN_PID" 2>/dev/null; then
        echo "[GATEWAY ERROR] OpenConnect se ha detenido."
        cleanup
    fi

    for spec in "${!FWD_PIDS[@]}"; do
        if ! kill -0 "${FWD_PIDS[$spec]}" 2>/dev/null; then
            echo "[GATEWAY WARN] Reenvío $spec caído. Reiniciando..."
            start_forward "$spec"
        fi
    done

    if [ -n "$SOCKS_PID" ] && ! kill -0 "$SOCKS_PID" 2>/dev/null; then
        echo "[GATEWAY WARN] microsocks caído. Reiniciando..."
        start_socks
    fi

    sleep 3
done
