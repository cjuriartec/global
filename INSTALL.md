# Guía de Instalación y Puesta en Marcha (Solo Docker)

Esta guía detalla los pasos para instalar, configurar y desplegar el Gateway VPN GlobalProtect de la **Empresa 2** junto con el Proxy RDP aislado mediante **un único contenedor Docker** en Windows, garantizando que no exista ninguna interferencia con la VPN de la **Empresa 1** que se ejecuta en el host.

---

## 1. Requisitos Previos del Sistema

Asegúrate de contar con el siguiente entorno en Windows:

1. **Sistema Operativo:** Windows 10 o Windows 11 (64-bit).
2. **Docker:**
   - Docker Desktop o Docker Engine instalado y en ejecución en Windows.
   - Comprueba que el comando `docker` funcione abriendo PowerShell y ejecutando:
     ```powershell
     docker --version
     ```
3. **Permisos de Red:** Capacidad para abrir el puerto local `127.0.0.1:13389`.

---

## 2. Estructura del Proyecto

El repositorio cuenta con una estructura directa y compacta con un solo contenedor:

```text
c:\User\global\
├── Dockerfile                  # Imagen única Debian con OpenConnect + Socat
├── entrypoint.sh               # Coordinador de inicio: VPN + Proxy + Killswitch
├── healthcheck.sh              # Diagnóstico de salud de tun0 y servicios
├── docker-compose.yml          # Definición del servicio único 'gateway'
├── .env.example                # Plantilla de variables de configuración
├── .env                        # Tus credenciales y datos privados (copiado de .env.example)
├── .gitignore                  # Evita versionar contraseñas, certificados o cookies
├── INSTALL.md                  # Este documento
├── USAGE.md                    # Manual de operación y resolución de problemas
├── README.md                   # Resumen general del proyecto
├── config/                     # Almacenamiento seguro de cookies y certificados
│   └── .gitkeep
└── scripts/
    ├── start.ps1               # Script PowerShell para iniciar la solución
    ├── stop.ps1                # Script PowerShell para detener la solución
    ├── test-connection.ps1     # Script de diagnóstico de salud y sockets
    └── get-saml-cookie.ps1     # Asistente para captura de cookies SAML/SSO
```

---

## 3. Configuración Paso a Paso

### Paso 1: Generar el archivo `.env`

Copia la plantilla `.env.example` para crear tu archivo `.env`:

```powershell
Copy-Item .env.example .env
```

Abre `.env` con tu editor preferido (Notepad, VS Code) y completa los parámetros obligatorios:

```ini
# Gateway o portal de la Empresa 2 (FQDN o IP)
VPN_SERVER=vpn.empresa2.com

# Tu usuario corporativo en la Empresa 2
VPN_USER=tu_usuario

# Contraseña corporativa (opcional si usas interactive o SAML)
VPN_PASSWORD=tu_contraseña

# Tipo de autenticación: 'password', 'interactive' o 'saml_cookie'
VPN_AUTH_TYPE=password

# Host RDP remoto de Empresa 2 al que deseas conectarte
RDP_TARGET_HOST=172.22.48.52
RDP_TARGET_PORT=3389

# Puerto local en Windows que apuntará al servidor RDP
LOCAL_RDP_PORT=13389

# Mantener killswitch activo (evita fugas si la VPN cae)
ENABLE_KILLSWITCH=true
```

> [!IMPORTANT]
> El archivo `.env` está explícitamente añadido a `.gitignore` para proteger tus credenciales personales y secretos corporativos.

---

### Paso 2: Compilación y Levantamiento

Tienes dos formas de ejecutar el contenedor, ambas 100% basadas en Docker:

#### Con Docker Compose:
```powershell
.\scripts\start.ps1 -Build
```
O directamente:
```powershell
docker compose up -d --build
```

#### O con `docker run` directo:
```powershell
docker build -t global-gateway .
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

## 4. Verificación de Aislamiento e Integridad

### A. Verificar que Windows no tiene rutas contaminadas
Ejecuta en PowerShell:
```powershell
route print 172.22.*
```
**Resultado esperado:** Windows indicará que no existe ninguna ruta para `172.22.0.0` en su tabla nativa. Todo el tráfico hacia la Empresa 2 existe únicamente dentro del contenedor Docker. La conexión de la **Empresa 1** en el cliente oficial de Windows sigue funcionando con normalidad.

### B. Verificar que el puerto solo escucha en `127.0.0.1`
Ejecuta:
```powershell
netstat -ano | findstr 13389
```
**Resultado esperado:** Verás una línea con `127.0.0.1:13389  LISTENING`. Jamás debe aparecer `0.0.0.0:13389`. Esto garantiza que nadie en tu red local WiFi/Ethernet ni en la red de la Empresa 1 pueda acceder a tu proxy RDP.

### C. Ejecutar el script de diagnóstico
Ejecuta:
```powershell
.\scripts\test-connection.ps1
```
El script evaluará los 4 niveles de la solución:
- [x] Contenedor `gp_gateway_empresa2` corriendo y *healthy*.
- [x] Interfaz `tun0` activa con IP interna asignada.
- [x] Ping / TCP probe hacia `172.22.48.52:3389` dentro del túnel.
- [x] Socket local de Windows `127.0.0.1:13389` listo para recibir conexiones.

---

## 5. Conexión de Escritorio Remoto (RDP)

Una vez que el diagnóstico sea exitoso, abre el cliente nativo de Windows:

```powershell
mstsc.exe /v:127.0.0.1:13389
```

Introduce las credenciales del equipo remoto de la Empresa 2 cuando el cuadro de diálogo te las solicite.
