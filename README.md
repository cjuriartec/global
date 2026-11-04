# Gateway VPN GlobalProtect Independiente en Docker (Contenedor Único)

Este proyecto permite conectarse de forma simultánea a dos VPNs Palo Alto GlobalProtect de empresas diferentes en un mismo equipo Windows, manteniendo ambas redes **completamente aisladas e independientes** mediante **un único contenedor Docker**.

---

## 🚀 Arquitectura del Sistema

```text
WINDOWS HOST
│
├── GlobalProtect Oficial (Cliente Windows)
│   └── VPN Empresa 1 (conexión corporativa habitual en el host)
│
├── Docker
│   └── Contenedor Único: gp_gateway_empresa2
│       ├── OpenConnect (Túnel VPN Empresa 2 en interfaz tun0)
│       ├── Routing Policy (preserva socket eth0 hacia el host Windows)
│       ├── Iptables Killswitch (bloquea fugas fuera de tun0)
│       └── Socat Proxy (reenvía 0.0.0.0:3389 -> 172.22.48.52:3389)
│
└── Cliente Windows Remote Desktop (mstsc.exe)
    └── Conexión a 127.0.0.1:13389
        └── Contenedor Docker
            └── 172.22.48.52:3389
```

---

## ✨ Características Principales

- **Un Solo Contenedor Docker:** Todo el gateway (VPN + Proxy RDP) corre dentro de un único contenedor Docker autónomo.
- **100% Contenedores Docker:** Se gestiona íntegramente mediante comandos estándar de Docker (`docker run` o `docker compose`) desde PowerShell o CMD.
- **Aislamiento Total:** Windows no añade rutas de la Empresa 2 ni modifica su servidor DNS. La VPN de Empresa 1 se ejecuta de forma nativa sin ninguna interferencia.
- **Seguridad y Killswitch:** Si el túnel de la Empresa 2 se interrumpe, el tráfico hacia `172.22.48.52` se bloquea automáticamente por cortafuegos (`iptables`), impidiendo cualquier fuga hacia la red física o hacia la Empresa 1.
- **Acceso Exclusivo en Localhost:** El puerto `13389` se expone **únicamente** en `127.0.0.1`, evitando accesos no deseados desde la LAN o Wi-Fi.
- **Multi-Autenticación:** Soporte para:
  - Credenciales directas (Usuario y Contraseña en `.env`).
  - Segundo factor interactivo (Push MFA, Microsoft Authenticator, TOTP, SMS).
  - Autenticación federada SAML 2.0 / SSO (Azure AD / Entra ID, Okta).
  - Certificados digitales de cliente (mTLS).

---

## 📂 Estructura del Repositorio

| Archivo / Carpeta | Descripción |
| :--- | :--- |
| `docker-compose.yml` | Orquestación del servicio único `gateway`. |
| `Dockerfile` | Imagen Debian con OpenConnect, Socat, iptables y utilidades. |
| `entrypoint.sh` | Script de inicialización, enrutamiento, killswitch y ejecución coordinada. |
| `healthcheck.sh` | Comprobación de salud del túnel tun0, OpenConnect y Socat. |
| `.env.example` | Plantilla documentada de variables de configuración. |
| `INSTALL.md` | [Guía de instalación paso a paso](file:///c:/User/global/INSTALL.md). |
| `USAGE.md` | [Manual de uso, autenticación y troubleshooting](file:///c:/User/global/USAGE.md). |
| `config/` | Directorio local para certificados y cookies SAML (ignorado por Git). |
| `scripts/start.ps1` | Script para iniciar el contenedor en Windows. |
| `scripts/stop.ps1` | Script para detener y liberar recursos. |
| `scripts/test-connection.ps1` | Script de diagnóstico y validación de sockets. |
| `scripts/get-saml-cookie.ps1` | Asistente para obtención de cookies SAML/SSO. |

---

## ⚡ Inicio Rápido

### Opción A: Con Docker Compose (Recomendado)

1. **Configurar variables:**
   ```powershell
   Copy-Item .env.example .env
   ```
   Edita `.env` con los datos del servidor VPN y usuario de la **Empresa 2**.

2. **Iniciar el contenedor:**
   ```powershell
   docker compose up -d --build
   ```
   *(O usa el script automatizado: `.\scripts\start.ps1`)*

### Opción B: Directamente con `docker run` (Sin Compose)

1. **Compilar la imagen:**
   ```powershell
   docker build -t global-gateway .
   ```

2. **Ejecutar el contenedor:**
   ```powershell
   docker run -d `
     --name gp_gateway_empresa2 `
     --cap-add=NET_ADMIN `
     --device=/dev/net/tun `
     -p 127.0.0.1:13389:3389 `
     -v ${PWD}/config:/config:ro `
     --env-file .env `
     --restart unless-stopped `
     global-gateway
   ```

---

## 🖥️ Conexión de Escritorio Remoto (RDP)

Una vez que el contenedor esté corriendo y la VPN conectada:
```powershell
mstsc.exe /v:127.0.0.1:13389
```

---

## 📖 Documentación Adicional

- Consulta [INSTALL.md](file:///c:/User/global/INSTALL.md) para detalles de instalación y verificación de aislamiento de red.
- Consulta [USAGE.md](file:///c:/User/global/USAGE.md) para opciones de autenticación (SAML, MFA interactivo, certificados) y resolución de problemas.
