# Gateways de acceso en Docker (Windows)

Dos accesos **independientes**, cada uno en su propio stack de Docker Compose:

| Stack | Qué hace | Perfil | Script |
| :--- | :--- | :--- | :--- |
| **MTC** | Abre una VPN GlobalProtect propia (OpenConnect/`tun0`) dentro del contenedor y publica un **RDP** en `127.0.0.1:13389`. | base | `scripts\start.ps1` |
| **ON** | Sobre la GlobalProtect que ya corre en Windows, expone un **proxy local** (SOCKS5 + reenvíos TCP) hacia la red de ON. | `on` | `scripts\start-on.ps1` |
| **ON remoto** | **Subnet router Tailscale**: da acceso a la red de ON a **otra PC** por una malla cifrada. | `remote` | `scripts\start-remote.ps1` |

MTC y ON no se mezclan: son empresas y redes distintas.

---

## Estructura

| Archivo | Descripción |
| :--- | :--- |
| `docker-compose.yml` | Define los 3 servicios: `gateway` (MTC), `gateway_on`, `tailscale_on`. |
| `Dockerfile` | Imagen Debian con openconnect, socat, microsocks y utilidades. |
| `entrypoint.sh` | Arranque: modo `builtin` (MTC, abre túnel) o `external` (ON, usa el del host). |
| `healthcheck.sh` | Salud de cada modo. |
| `.env.mtc` | Config de MTC (VPN + RDP). *Ignorado por Git.* |
| `.env.on` | Config de ON (proxy + Tailscale). *Ignorado por Git.* |
| `config/` | Certificados opcionales de MTC (mTLS). *Ignorado por Git.* |
| `scripts/start.ps1`, `stop.ps1`, `test-connection.ps1` | Operación de MTC. |
| `scripts/start-on.ps1`, `start-remote.ps1` | Operación de ON. |
| `REMOTE.md` | Guía del acceso remoto a ON (Tailscale). |

---

## MTC — VPN + RDP

```powershell
# Edita .env.mtc con el servidor, usuario y contraseña, luego:
.\scripts\start.ps1
mstsc.exe /v:127.0.0.1:13389
```

Detener: `.\scripts\stop.ps1`

---

## ON — proxy local

Requiere GlobalProtect conectado en Windows.

```powershell
.\scripts\start-on.ps1
```

- SOCKS5: `socks5h://127.0.0.1:1080` (gitlab.on.pe, navegador, git)
- SQL Server: `127.0.0.1,11433` → `10.1.4.40:1433`

Agregar destinos: edita `PORT_FORWARDS` en `.env.on` y publica el puerto en `gateway_on.ports`.

---

## ON — acceso desde otra PC

Subnet router Tailscale. Ver **[REMOTE.md](REMOTE.md)** para el detalle.

```powershell
# TS_AUTHKEY en .env.on, luego:
.\scripts\start-remote.ps1
```
