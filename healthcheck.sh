#!/usr/bin/env bash
set -e

TUNNEL_MODE="${TUNNEL_MODE:-builtin}"

# ------------------------------------------------------------------------------
# 1. En modo builtin, el túnel tiene que existir y estar arriba.
#    En modo external el túnel lo gestiona el host: aquí no hay nada que mirar.
# ------------------------------------------------------------------------------
if [ "$TUNNEL_MODE" = "builtin" ]; then
    if ! pgrep -x openconnect >/dev/null 2>&1; then
        echo "[HEALTHCHECK FAIL] Proceso openconnect inactivo"
        exit 1
    fi

    if ! ip link show tun0 >/dev/null 2>&1; then
        echo "[HEALTHCHECK FAIL] Interfaz tun0 ausente"
        exit 1
    fi

    TUN_IP=$(ip -4 addr show dev tun0 2>/dev/null | awk '/inet / {print $2}')
    if [ -z "$TUN_IP" ]; then
        echo "[HEALTHCHECK FAIL] tun0 sin IP asignada"
        exit 1
    fi
fi

# ------------------------------------------------------------------------------
# 2. Servicios de acceso configurados
# ------------------------------------------------------------------------------
if [ "${ENABLE_SOCKS:-false}" = "true" ] && ! pgrep -x microsocks >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Proxy SOCKS (microsocks) inactivo"
    exit 1
fi

if [ -n "${PORT_FORWARDS:-}" ] && ! pgrep -x socat >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Reenvíos (socat) inactivos"
    exit 1
fi

# Modo clásico sin SOCKS ni reenvíos: el proxy RDP de socat
if [ "${ENABLE_SOCKS:-false}" != "true" ] && [ -z "${PORT_FORWARDS:-}" ] && ! pgrep -x socat >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Proceso socat inactivo"
    exit 1
fi

# ------------------------------------------------------------------------------
# 3. En modo external, comprobar que el host realmente enruta hacia ON.
#    UPSTREAM_CHECK=host:puerto  (ej. 10.1.4.40:1433)
# ------------------------------------------------------------------------------
if [ "$TUNNEL_MODE" = "external" ] && [ -n "${UPSTREAM_CHECK:-}" ]; then
    UPHOST="${UPSTREAM_CHECK%%:*}"
    UPPORT="${UPSTREAM_CHECK##*:}"
    if ! timeout 5 bash -c "exec 3<>/dev/tcp/${UPHOST}/${UPPORT}" 2>/dev/null; then
        echo "[HEALTHCHECK FAIL] ${UPHOST}:${UPPORT} no responde (¿VPN del host conectada?)"
        exit 1
    fi
    echo "[HEALTHCHECK OK] Proxy activo; upstream ${UPHOST}:${UPPORT} alcanzable"
    exit 0
fi

if [ "$TUNNEL_MODE" = "external" ]; then
    echo "[HEALTHCHECK OK] Proxy activo (túnel externo, sin verificación de upstream)"
else
    echo "[HEALTHCHECK OK] Gateway VPN y servicios de acceso activos ($TUN_IP)"
fi
exit 0
