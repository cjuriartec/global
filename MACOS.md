# VPN GlobalProtect (ON) en macOS — gpclient + HIP personalizado

Cómo conectarse al GlobalProtect de **ON** (`conecta.on.pe`) desde **esta Mac**,
con login por **Outlook (SSO de Microsoft)** y entregando el **HIP** que exige el
gateway.

> **TL;DR:** `./scripts/connect-on-mac.sh` → pon tu clave de macOS → por cada URL que
> imprima, ábrela en Edge, y pega de vuelta el enlace de "click here". Conecta.

---

## 1. Por qué NO funciona openconnect "a secas" aquí

Dos muros, confirmados en pruebas:

1. **Login SSO de Microsoft:** openconnect por sí solo no completa el flujo SAML
   de GlobalProtect en macOS (el portal usa `saml-default-browser=yes` y devuelve
   la cookie por el esquema `globalprotectcallback:`). Falla con *"Failed to parse
   XML server response"*.
2. **El HIP tiene que ser el de Windows:** el gateway de ON exige una postura con
   productos concretos (Sophos, Trellix, BitLocker…) que **tu Mac no tiene**. Por
   eso hay que **enviar el HIP capturado de la máquina Windows** (`9CURIACH01`),
   no el real del Mac. Un cliente que genere su propio HIP (la app oficial) sería
   rechazado.

La solución que cumple ambas cosas: **`gpclient`** (de
[yuezk/GlobalProtect-openconnect](https://github.com/yuezk/GlobalProtect-openconnect)),
que **por dentro ES openconnect** pero añade el login SSO en el navegador, y
**permite inyectar un HIP personalizado** con `--hip <ejecutable>`.

---

## 2. Requisitos (una sola vez)

```bash
brew install --cask yuezk/gp-connect/gp-connect
```

Instala la app `GP Connect` y el CLI `gpclient` en `/opt/homebrew/bin/gpclient`.
Requiere Apple Silicon y macOS 13+.

> **No instales ni dejes corriendo la app oficial de GlobalProtect**: su servicio
> `PanGPS` y su túnel chocan con gpclient. Si la tienes, ciérrala/desinstálala.

---

## 3. Conectar

```bash
./scripts/connect-on-mac.sh
```

El script ([scripts/connect-on-mac.sh](scripts/connect-on-mac.sh)) hace, con valores
**hardcodeados** (modo prueba, no lee `.env`):

```sh
sudo -E gpclient connect conecta.on.pe \
  --user curiarte-ext@on.pe \
  --os Windows \
  --client-version 6.2.8-263 \
  --hip /Users/cesarujos/Software/global/config/hipreport.sh \
  --clean \
  --browser manual
```

### Qué hace cada opción clave

| Opción | Para qué |
| :--- | :--- |
| `--hip <script>` | **Aquí va TU HIP**: gpclient ejecuta [config/hipreport.sh](config/hipreport.sh) como `--csd-wrapper` y envía ese informe (postura Windows real de `9CURIACH01`). |
| `--os Windows` | Te declara Windows, coherente con el HIP. |
| `--client-version 6.2.8-263` | Misma versión de cliente que el HIP. |
| `--clean` | No reusar cookies viejas (causaban cancelaciones instantáneas). |
| `--browser manual` | **Imprescindible** (ver §5). Tú controlas el navegador y pegas el callback. |

### Pasos interactivos (solo tú puedes hacerlos)

1. Escribe tu **clave de macOS** (es `sudo`, para crear el túnel). No se ve al teclear.
2. gpclient **imprime una URL** → cópiala, ábrela en **Edge** (ya logueado → rápido).
3. Al terminar el login sale **"Authentication Complete"**. **NO** abras la app GP
   Connect. Haz **clic derecho** en el enlace **"click here to launch
   GlobalProtect"** → **Copiar dirección del enlace** (`globalprotectcallback:...`).
4. **Pega** esa URL en la terminal y Enter.
5. GlobalProtect pide **DOS** logins SAML (portal **y** gateway): si imprime una
   **segunda** URL, repite 2-4.
6. Tras la segunda cookie, gpclient levanta el túnel y **envía el HIP**.

La terminal se queda corriendo en primer plano = conectado. **Ctrl+C** desconecta.

---

## 4. Verificar que conectó

En **otra** terminal:

```bash
# Túnel con IP de la VPN (algo tipo 10.216.x)
ifconfig | grep -A4 utun | grep 'inet 10\.'
# Alcanzas la red de ON (SQL Server del repo)
nc -z -G 4 10.1.4.40 1433 && echo "ON OK"
# HIP aceptado (en el log)
grep -i 'HIP report submitted' /tmp/connect-on-mac.log
```

Señales de éxito (vistas en una conexión real):
- `utun` con IP `10.216.136.x`.
- `10.1.4.40:1433` responde.
- En el log: `HIP report submitted successfully.` + `ESP tunnel connected.`

---

## 5. Por qué `--browser manual` y no automático

Con `--browser` (automático), el **portal** autentica bien, pero el **segundo
SAML (gateway)** se cuelga: como la app `GP Connect` registra el esquema
`globalprotectcallback:` y Edge tiene el *"Always allow"* puesto, el callback del
gateway se lo lleva la **app GP Connect** en vez de volver al servidor local de
`gpauth` → la cookie del gateway nunca llega → cuelgue.

En **modo manual** tú pegas el callback a mano, sin ese auto-ruteo. Es el que
funciona de forma fiable.

Debug: `DEBUG=1 ./scripts/connect-on-mac.sh` añade `-vv`. Todo queda en
`/tmp/connect-on-mac.log`.

---

## 6. Problemas comunes

- **`Another external-browser authentication is already in progress`**: quedó un
  intento colgado. El script ya auto-limpia (`pkill -9 -f gpauth` al inicio). Si
  persiste, mátalo a mano: `pkill -9 -f gpauth`.
- **Se cuelga en el login del gateway**: estás en modo automático; usa el manual
  (el script ya lo hace por defecto).
- **Rechazo del HIP**: recaptura la postura desde la Windows con
  [scripts/extract-hip-full.ps1](scripts/extract-hip-full.ps1) y regenera
  [config/hipreport.sh](config/hipreport.sh) (ver commit `feat(hip): recapturar
  postura HIP real`).
- **Choque con la app oficial**: no dejes `PanGPS` corriendo. Pararlo:
  `sudo pkill -x PanGPS`.

---

## 7. Relación con el resto del repo

- Esta es la vía **nativa en macOS**, equivalente al modo `saml_cookie` del stack
  Docker ([entrypoint.sh](entrypoint.sh)), pero resolviendo el SSO con `gpclient`.
- El **HIP es el mismo** que usa Docker: [config/hipreport.sh](config/hipreport.sh)
  (postura real en [config/hip-report.captured.xml](config/hip-report.captured.xml)).
- Diferencia: aquí no hay contenedor; `gpclient` abre el túnel en la propia Mac.

---

## Fuentes

- [yuezk/GlobalProtect-openconnect (gpclient)](https://github.com/yuezk/GlobalProtect-openconnect)
- [OpenConnect — manual (--external-browser, --os, --csd-wrapper)](https://www.infradead.org/openconnect/manual.html)
