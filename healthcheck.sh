#!/usr/bin/env bash
set -e

# 1. Comprobar que openconnect esté corriendo
if ! pgrep -x openconnect >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Proceso openconnect inactivo"
    exit 1
fi

# 2. Comprobar que tun0 exista y tenga IP
if ! ip link show tun0 >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Interfaz tun0 ausente"
    exit 1
fi

TUN_IP=$(ip -4 addr show dev tun0 2>/dev/null | awk '/inet / {print $2}')
if [ -z "$TUN_IP" ]; then
    echo "[HEALTHCHECK FAIL] tun0 sin IP asignada"
    exit 1
fi

# 3. Comprobar que el proxy socat esté activo
if ! pgrep -x socat >/dev/null 2>&1; then
    echo "[HEALTHCHECK FAIL] Proceso socat inactivo"
    exit 1
fi

echo "[HEALTHCHECK OK] Gateway VPN y Proxy Socat activos ($TUN_IP)"
exit 0

