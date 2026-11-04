# Acceso remoto a la red de ON (subnet router Tailscale)

Permite que **otra PC fuera de la oficina** llegue a la red interna de ON
(gitlab.on.pe, testhub-qa.onempresas.pe, 10.1.3.52:9001, 10.1.4.40:1433, …)
sin instalar nada en este Windows salvo Docker, y sin abrir un túnel propio.

## Cómo funciona

```
PC remota (casa)          Esta PC (router, en la oficina)              Red ON
┌────────────┐  malla   ┌────────────────────────────────┐  GlobalProtect  ┌──────────┐
│ Tailscale  │◄────────►│ contenedor tailscale_on         │◄──tun host────►│ 10.1.x.x │
│ (cliente)  │ cifrada  │  anuncia 10.1.2/3/4.0/24         │                │ gitlab…  │
└────────────┘          │  → NAT Docker → host → VPN ON    │                └──────────┘
                        └────────────────────────────────┘
```

El contenedor no hace VPN: reenvía las subredes anunciadas por el mismo camino
que ya usa `gateway_on` (Docker NATea al host y el host enruta por GlobalProtect).

## Puesta en marcha (una sola vez)

1. **Auth key**: genera una en <https://login.tailscale.com/admin/settings/keys>
   y pégala en `.env.on` → `TS_AUTHKEY=`.
2. **Arranca el router** (con GlobalProtect ya conectado):
   ```powershell
   .\scripts\start-remote.ps1
   ```
3. **Aprueba rutas** en la consola de Tailscale → *Machines* →
   `on-subnet-router` → *Edit route settings* → aprueba `10.1.2.0/24`,
   `10.1.3.0/24`, `10.1.4.0/24`.
4. **DNS interno** (para resolver `*.on.pe` / `*.onempresas.pe`) → consola
   Tailscale → *DNS* → *Nameservers* → añade `10.1.2.156`, *Restrict to domain*
   `on.pe` (repite con `onempresas.pe`).
5. **En la PC remota**: instala Tailscale, entra a la **misma tailnet** y:
   ```powershell
   tailscale up --accept-routes --accept-dns
   ```

Listo: desde la PC remota ya alcanzas gitlab, testhub, SQL (`10.1.4.40,1433`), etc.

## Requisitos permanentes

- Esta PC (el router) **encendida**, con **GlobalProtect conectado** y el
  contenedor `gp_tailscale_on` corriendo.
- Añadir más subredes: edita `TS_ROUTES` en `.env.on`, reinicia el script
  y aprueba las nuevas rutas en la consola.

## Nota de seguridad

Esto extiende la red de ON a un equipo que **no** pasa el control HIP de
GlobalProtect. Confírmalo con seguridad/TI de ON antes de dejarlo permanente.
