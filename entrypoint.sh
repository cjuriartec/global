#!/usr/bin/env bash
set -e

echo "============================================================"
echo "    Gateway VPN GlobalProtect + Proxy RDP (Todo-en-Uno)    "
echo "============================================================"

VPN_PID=""
SOCAT_PID=""

# Limpieza limpia al recibir señales de detención
cleanup() {
    echo ""
    echo "[GATEWAY] Señal de terminación recibida. Cerrando servicios..."
    if [ -n "$SOCAT_PID" ] && kill -0 "$SOCAT_PID" 2>/dev/null; then
        echo "[GATEWAY] Deteniendo Proxy Socat..."
        kill -SIGTERM "$SOCAT_PID" 2>/dev/null || true
    fi
    if [ -n "$VPN_PID" ] && kill -0 "$VPN_PID" 2>/dev/null; then
        echo "[GATEWAY] Deteniendo OpenConnect..."
        kill -SIGINT "$VPN_PID" 2>/dev/null || true
        wait "$VPN_PID" 2>/dev/null || true
    fi
    echo "[GATEWAY] Servicios finalizados limpiamente."
    exit 0
}

trap cleanup SIGTERM SIGINT SIGHUP

# 1. Validar dispositivo tun
if [ ! -c /dev/net/tun ]; then
    echo "[GATEWAY] Inicializando /dev/net/tun..."
    mkdir -p /dev/net
    mknod /dev/net/tun c 10 200 || true
    chmod 600 /dev/net/tun || true
fi

# 2. Preservar enrutamiento de retorno para Docker en Windows
ETH_DEV=$(ip route show default | awk '{print $5; exit}')
ETH_GW=$(ip route show default | awk '{print $3; exit}')
ETH_IP=$(ip -4 addr show dev "$ETH_DEV" 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1)

if [ -n "$ETH_IP" ] && [ -n "$ETH_GW" ]; then
    echo "[GATEWAY NET] Preservando ruta eth0 para Windows localhost (IP: $ETH_IP, GW: $ETH_GW)..."
    ip rule add from "$ETH_IP" table 100 2>/dev/null || true
    ip route add default via "$ETH_GW" dev "$ETH_DEV" table 100 2>/dev/null || true
fi

# 3. Configuración del Killswitch con iptables
PROXY_PORT="${CONTAINER_PROXY_PORT:-3389}"
TARGET_HOST="${RDP_TARGET_HOST:-172.22.48.52}"
TARGET_PORT="${RDP_TARGET_PORT:-3389}"

if [ "${ENABLE_KILLSWITCH:-true}" = "true" ] && [ -n "$TARGET_HOST" ]; then
    echo "[GATEWAY SEC] Activando Killswitch para destino $TARGET_HOST..."
    iptables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -i lo -j ACCEPT 2>/dev/null || true
    iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -i "$ETH_DEV" -p tcp --dport "$PROXY_PORT" -j ACCEPT 2>/dev/null || true

    # Bloquear salida hacia el host RDP a través de eth0 (solo permitido por tun0)
    iptables -A OUTPUT -o "$ETH_DEV" -d "$TARGET_HOST" -j DROP 2>/dev/null || true
    echo "[GATEWAY SEC] Killswitch activo: Tráfico hacia $TARGET_HOST bloqueado fuera de tun0."
fi

# 4. Comprobación de variables obligatorias
if [ -z "$VPN_SERVER" ]; then
    echo "[GATEWAY ERROR] Variable VPN_SERVER no definida en .env"
    exit 1
fi

OPENCONNECT_CMD="openconnect --protocol=gp --script=/usr/share/vpnc-scripts/vpnc-script --csd-wrapper=/usr/libexec/openconnect/hipreport.sh --os=${VPN_CLIENTOS:-win}"

if [ -n "$VPN_CERT" ] && [ -f "$VPN_CERT" ]; then
    OPENCONNECT_CMD="$OPENCONNECT_CMD --certificate=$VPN_CERT"
fi

if [ -n "$VPN_KEY" ] && [ -f "$VPN_KEY" ]; then
    OPENCONNECT_CMD="$OPENCONNECT_CMD --sslkey=$VPN_KEY"
fi

if [ -n "$VPN_EXTRA_ARGS" ]; then
    OPENCONNECT_CMD="$OPENCONNECT_CMD $VPN_EXTRA_ARGS"
fi

# 5. Iniciar túnel OpenConnect según el modo de autenticación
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
            echo "[GATEWAY AYUDA] Ejecuta en Windows: .\\scripts\\get-saml-cookie.ps1"
            exit 1
        fi

        USER_FLAG=""
        if [ -n "$VPN_USER" ]; then
            USER_FLAG="-u $VPN_USER"
        fi

        echo "[GATEWAY AUTH] Conectando con Cookie SAML..."
        printf "%s" "$COOKIE" | $OPENCONNECT_CMD $USER_FLAG --usergroup="${VPN_USERGROUP:-gateway:prelogin-cookie}" --passwd-on-stdin "$VPN_SERVER" &
        VPN_PID=$!
        ;;

    "interactive")
        echo "[GATEWAY AUTH] Modo interactivo activo..."
        USER_FLAG=""
        if [ -n "$VPN_USER" ]; then
            USER_FLAG="-u $VPN_USER"
        fi
        $OPENCONNECT_CMD $USER_FLAG "$VPN_SERVER" &
        VPN_PID=$!
        ;;

    "password"|*)
        if [ -z "$VPN_USER" ]; then
            echo "[GATEWAY ERROR] Variable VPN_USER no definida."
            exit 1
        fi

        echo "[GATEWAY AUTH] Conectando usuario: $VPN_USER..."
        if [ -n "$VPN_PASSWORD" ]; then
            printf "%s" "$VPN_PASSWORD" | $OPENCONNECT_CMD -u "$VPN_USER" --passwd-on-stdin "$VPN_SERVER" &
            VPN_PID=$!
        else
            echo "[GATEWAY WARN] VPN_PASSWORD vacía. Ejecutando interactivo..."
            $OPENCONNECT_CMD -u "$VPN_USER" "$VPN_SERVER" &
            VPN_PID=$!
        fi
        ;;
esac

# 6. Esperar a que la interfaz tun0 esté activa y tenga IP asignada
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
            echo "[GATEWAY] Túnel VPN establecido exitosamente en tun0 ($TUN_IP)"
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

# 7. Iniciar el Proxy Socat para RDP
echo "[GATEWAY] Iniciando Proxy RDP (Socat): 0.0.0.0:$PROXY_PORT -> $TARGET_HOST:$TARGET_PORT..."
socat -d -d \
    TCP-LISTEN:${PROXY_PORT},fork,reuseaddr \
    TCP:${TARGET_HOST}:${TARGET_PORT} &
SOCAT_PID=$!

echo "[GATEWAY OK] Gateway VPN y Proxy RDP operativos en un único contenedor."

# Monitorear procesos en ejecución
while true; do
    if ! kill -0 "$VPN_PID" 2>/dev/null; then
        echo "[GATEWAY ERROR] OpenConnect se ha detenido."
        cleanup
    fi
    if ! kill -0 "$SOCAT_PID" 2>/dev/null; then
        echo "[GATEWAY WARN] Socat se detuvo. Reiniciando socat..."
        socat -d -d TCP-LISTEN:${PROXY_PORT},fork,reuseaddr TCP:${TARGET_HOST}:${TARGET_PORT} &
        SOCAT_PID=$!
    fi
    sleep 3
done

