FROM debian:bookworm-slim

LABEL maintainer="Docker GlobalProtect Gateway"
LABEL description="Gateway Todo-en-Uno: OpenConnect VPN + Socat RDP Proxy aislado en un solo contenedor"

ENV DEBIAN_FRONTEND=noninteractive

# Instalar OpenConnect, Socat, vpnc-scripts, iptables y utilidades de red
RUN apt-get update && apt-get install -y --no-install-recommends \
    openconnect \
    socat \
    microsocks \
    vpnc-scripts \
    iptables \
    iproute2 \
    curl \
    ca-certificates \
    procps \
    net-tools \
    dnsutils \
    bash \
    && rm -rf /var/lib/apt/lists/*

# Asegurar existencia del directorio de tun
RUN mkdir -p /dev/net && \
    mknod /dev/net/tun c 10 200 || true

WORKDIR /app

COPY entrypoint.sh /app/entrypoint.sh
COPY healthcheck.sh /app/healthcheck.sh

RUN chmod +x /app/entrypoint.sh /app/healthcheck.sh

ENTRYPOINT ["/app/entrypoint.sh"]
