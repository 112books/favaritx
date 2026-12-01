# Favàritx

Tallafoc i capa de privacitat de xarxa per a macOS. Una icona de far a la barra de menú, un interruptor, i prou.

Fet per no haver de triar entre *de pagament* i *interfície impossible*.

## Què fa

- **DNS xifrat (DNS-over-HTTPS).** Totes les consultes del sistema (port 53, UDP i TCP) es redirigeixen amb `pf` a un proxy local que les xifra cap a Quad9 / Cloudflare / Mullvad / AdGuard. El wifi d'un bar o hotel ja no veu quins dominis visites.
- **Bloqueig de DNS-over-TLS (port 853)**, perquè cap app no es pugui saltar el filtre.
- **Llista negra de dominis** (~80.000 amb StevenBlack), amb coincidència per sufix: si `doubleclick.net` hi és, `ads.doubleclick.net` també cau.
- **Memòria cau** amb TTL respectat.
- **Excepcions** d'un clic des del panell quan alguna cosa necessària queda bloquejada.
- **Interruptor** per pausar-ho tot sense tocar res.

## Requisits

- macOS 14 o superior (provat a macOS 27, arm64).
- Command Line Tools de Xcode (`xcode-select --install`). **No cal Xcode complet.**
- Cap dependència externa: tot és Swift + Foundation + Network.framework.

## Instal·lació

```bash
git clone git@github.com:112books/favaritx.git
cd favaritx
./build.sh          # compila i empaqueta Favàritx.app
sudo ./install.sh   # dimoni + regles pf + app a /Applications
```

Desinstal·lar: `sudo ./uninstall.sh` (o `--purge` per esborrar també la configuració).

## Arquitectura

```
   app qualsevol
        │  DNS a 8.8.8.8:53
        ▼
   ┌─────────────┐   rdr de pf          ┌──────────────────┐
   │   pf (nucli)│ ───────────────────► │ favaritx-dnsd    │
   │   anchors   │  127.0.0.1:53        │ (root, launchd)  │
   │ com.favaritx│                      │  1. llista       │
   └─────────────┘                      │  2. memòria cau  │
                                        │  3. DoH xifrat   │
                                        └────────┬─────────┘
                                                 ▼
                                          Quad9 / Cloudflare

   Favàritx.app ──HTTP 127.0.0.1:8471 + token──► control
```

**Per què no amb Network Extension:** les apps que volen interceptar per aplicació necessiten un permís especial d'Apple que no s'atorga a projectes personals. Amb `pf` + `launchd` s'aconsegueix el mateix efecte a nivell de DNS sense dependre de ningú.

### Detall: dos anchors

macOS `pf` exigeix que les regles de traducció (`rdr`) es declarin **abans** que les de filtratge. Per això hi ha dos punts d'ancoratge, inserits just després dels d'Apple:

```
rdr-anchor "com.apple/*"
rdr-anchor "com.favaritx/rdr"          ← nou
anchor   "com.apple/*"
anchor   "com.favaritx/filter"         ← nou
```

## Què toca del sistema

| Element | Ubicació |
|---|---|
| Binaris | `/usr/local/libexec/favaritx/favaritx-dnsd` |
| Configuració | `/usr/local/etc/favaritx/` |
| Servei | `/Library/LaunchDaemons/com.favaritx.dnsd.plist` |
| Regles | anchors `com.favaritx/rdr` i `com.favaritx/filter` a `/etc/pf.conf` (còpia: `/etc/pf.conf.favaritx.bak`) |
| App | `/Applications/Favàritx.app` |
| Registre | `/var/log/com.favaritx.dnsd.log` |

## Si et quedes sense internet

Gairebé sempre serà que el dimoni no corre: tot el DNS passa per ell. Sortida d'emergència:

```bash
sudo pfctl -a com.favaritx/rdr -F rules
sudo pfctl -a com.favaritx/filter -F rules
```

Llavors mira `/var/log/com.favaritx.dnsd.log`.

## Què guanyes i què no

**Sí:** el proveïdor de xarxa no veu els dominis que visites; publicitat i telemetria per domini bloquejades abans de sortir.

**No:** no és una VPN (la teva IP segueix sent la de casa); el servidor DoH veu quins dominis preguntes; **Firefox i Chrome amb DoH propi activat se salten el filtre** (desactiva *secure DNS* al navegador); no bloqueja per aplicació.

## Desenvolupament

```bash
swift build --disable-sandbox          # compilar
./dist/favaritx-dnsd --dev             # motor sense root, port 5399 (5353 és mDNS)
./dist/favaritx-dnsd --dump-rdr        # veure les regles de traducció
./dist/favaritx-dnsd --dump-rules      # veure les regles de filtratge
dig +short @127.0.0.1 -p 5399 example.com
```

API local (només `127.0.0.1`, amb token de `api-token`):

```
GET  /api/status      GET /api/log        GET /api/settings
POST /api/enabled     POST /api/allow     POST /api/lists/update
POST /api/lists/reload POST /api/cache/flush POST /api/pf/apply
```

## Pendent

- Bloqueig per aplicació (`connexió → PID → app` amb `libproc`, traduït a regles `pf`).
- Kill switch de VPN.
- Perfils (casa / wifi públic / viatge).
- Actualització automàtica de llistes.
