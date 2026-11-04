# Manual de Operación y Uso (USAGE) - Contenedor Único Docker

Este manual documenta el uso diario del Gateway GlobalProtect y Proxy RDP en un contenedor único Docker, los escenarios de autenticación corporativa y la resolución de incidentes.

---

## 1. Operación Rápida con Docker

### Iniciar el Gateway en segundo plano
```powershell
.\scripts\start.ps1
```
O directamente con Docker Compose:
```powershell
docker compose up -d
```
O con `docker run`:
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

### Detener el Gateway
```powershell
.\scripts\stop.ps1
```
O con comandos estándar de Docker:
```powershell
docker compose down
# o si usaste docker run:
docker stop gp_gateway_empresa2 && docker rm gp_gateway_empresa2
```

### Ver logs en tiempo real
Para auditar la salida de OpenConnect y Socat en una sola consola:
```powershell
docker compose logs -f gateway
# o:
docker logs -f gp_gateway_empresa2
```

### Ejecutar diagnóstico de conectividad
```powershell
.\scripts\test-connection.ps1
```

---

## 2. Escenarios de Autenticación Corporativa

El sistema soporta los siguientes cuatro mecanismos de autenticación:

### Escenario A: Usuario y Contraseña estándar (Directo)
Validación directa contra Active Directory o RADIUS.

1. En tu archivo `.env`:
   ```ini
   VPN_AUTH_TYPE=password
   VPN_USER=tu_usuario
   VPN_PASSWORD=tu_contraseña_secreta
   ```
2. Ejecuta:
   ```powershell
   .\scripts\start.ps1
   ```

---

### Escenario B: Autenticación Interactiva con MFA / Push / TOTP
Si tu empresa solicita un segundo factor (SMS, código Authenticator, token RSA o aprobación Push):

1. En tu archivo `.env`:
   ```ini
   VPN_AUTH_TYPE=interactive
   VPN_USER=tu_usuario
   VPN_PASSWORD=
   ```
2. Ejecuta:
   ```powershell
   .\scripts\start.ps1 -Interactive
   ```
3. OpenConnect se ejecutará con entrada estándar interactiva en tu terminal. Ingresa tu contraseña y el código MFA cuando el prompt te lo solicite.

---

### Escenario C: Autenticación Federada SAML 2.0 / SSO (Azure AD, Okta, Ping)
Si el portal GlobalProtect de la Empresa 2 redirige a un inicio de sesión web:

1. Ejecuta el asistente interactivo:
   ```powershell
   .\scripts\get-saml-cookie.ps1
   ```
2. El script te ofrecerá abrir el portal `https://<VPN_SERVER>/global-protect/prelogin.esp` en tu navegador.
3. Completa el inicio de sesión web y aprueba el MFA.
4. Al terminar, copia la cookie `prelogin-cookie` o `portal-userauthcookie` y pégala en la terminal. Se guardará en `config/cookie.txt`.
5. En tu archivo `.env`, asegúrate de tener:
   ```ini
   VPN_AUTH_TYPE=saml_cookie
   VPN_CLIENTOS=Windows
   VPN_USERGROUP=gateway:prelogin-cookie
   ```
6. Inicia el contenedor:
   ```powershell
   .\scripts\start.ps1
   ```

---

### Escenario D: Certificados Digitales de Cliente (mTLS)
Si tu empresa exige un certificado de usuario `.pem` o `.crt` para autorizar la conexión:

1. Coloca tu certificado y clave privada en el directorio `config/`:
   - `config/client_cert.pem`
   - `config/client_key.pem`
2. En tu archivo `.env`, descomenta y configura las rutas correspondientes:
   ```ini
   VPN_CERT=/config/client_cert.pem
   VPN_KEY=/config/client_key.pem
   ```
3. Inicia normalmente con `.\scripts\start.ps1`.

---

## 3. Conexión de Escritorio Remoto (RDP)

### Conexión directa
Abre **mstsc.exe** en Windows:
```powershell
mstsc.exe /v:127.0.0.1:13389
```

### Crear un archivo de conexión rápida `.rdp`
Puedes crear un archivo en tu escritorio llamado `Empresa2_RDP.rdp` con el siguiente contenido:

```text
full address:s:127.0.0.1:13389
prompt for credentials:i:1
screen mode id:i:2
use multimon:i:1
desktopwidth:i:1920
desktopheight:i:1080
redirectclipboard:i:1
redirectprinters:i:0
audiomode:i:0
```
Haz doble clic sobre el archivo para abrir la sesión inmediatamente.

---

## 4. Comportamiento del Killswitch

El contenedor cuenta con reglas `iptables` activas:
- Si el túnel `tun0` sufre una caída imprevista o se interrumpe la conexión, cualquier paquete originado en el proxy dirigido a `172.22.48.52` es descartado (`DROP`).
- Esto garantiza que **en ningún caso** el tráfico de la Empresa 2 se desvíe por la interfaz física de Windows, por tu conexión de internet doméstica o por el túnel de la Empresa 1.
- Socat se reconectará automáticamente en cuanto `tun0` vuelva a activarse.

---

## 5. Matriz de Resolución de Problemas (Troubleshooting)

| Síntoma / Error | Causa Probable | Solución |
| :--- | :--- | :--- |
| **`bind: address already in use`** | El puerto local `13389` ya está ocupado en Windows. | Cambia en `.env` la variable `LOCAL_RDP_PORT` a otro puerto disponible (ej: `13390`) y reconecta a ese puerto. |
| **`Failed to connect to gateway`** | El nombre de servidor o la IP en `VPN_SERVER` es incorrecta o inaccesible desde Windows. | Comprueba con `nslookup <VPN_SERVER>` o `curl -k https://<VPN_SERVER>` que el servidor responda. |
| **`Login failed / Authentication error`** | Credenciales incorrectas, o la empresa rechaza clientes Linux. | Asegúrate de tener `VPN_CLIENTOS=Windows` en `.env`. Si usan SAML/SSO, usa el modo `saml_cookie`. |
| **`tun0: Device not found`** | Docker no tiene permisos para crear interfaces de red virtuales. | Verifica que `cap_add: [NET_ADMIN]` y `devices: [/dev/net/tun:/dev/net/tun]` estén presentes en `docker-compose.yml` o en el comando `docker run`. |
| **RDP se queda en "Iniciando conexión..." y da timeout** | El servidor `172.22.48.52` no tiene el servicio RDP activo o hay un firewall interno en Empresa 2. | Ejecuta `.\scripts\test-connection.ps1` para verificar si el puerto TCP 3389 responde desde el túnel. |
| **Docker no inicia o marca error de demonio** | El servicio de Docker está detenido. | Inicia Docker Desktop o el servicio de Docker en Windows y verifica que `docker ps` funcione. |
