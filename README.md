# Favàritx

Tallafoc i capa de privacitat de xarxa per a macOS. Una icona de far a la barra de menú, un interruptor, i prou.

Fet per no haver de triar entre *de pagament* i *interfície impossible*.

## Què fa

- **DNS xifrat (DNS-over-HTTPS).** Totes les consultes del Mac passen per un proxy local que les xifra cap a Quad9 / Cloudflare / Mullvad / AdGuard. El wifi d'un bar o d'un hotel ja no veu quins dominis visites.
- **Bloqueig de DNS-over-TLS (port 853)**, IPv4 i IPv6, perquè cap app no es pugui saltar el filtre.
- **Llista negra de dominis** (270.000 per defecte: StevenBlack + 1Hosts Lite), amb coincidència per sufix: si `doubleclick.net` hi és, `ads.doubleclick.net` també cau.
- **Memòria cau** amb TTL respectat i **excepcions** d'un clic des del panell.
- **Llistes al dia**: es tornen a baixar soles quan tenen més d'una setmana.
- **Interruptor** per pausar-ho tot sense tocar res.


## Fase 2: el que ja hi és

### Connexions per aplicació (panell → Connexions)
Mostra quina app té oberta cada connexió TCP (procés, camí i IP remota) i permet
actuar-hi: **Talla** bloqueja aquella adreça a pf (taula favaritx_blocked) i
**Tanca** envia SIGTERM al procés.

> macOS no permet bloquejar per aplicació de veritat sense el permís Network
> Extension d'Apple. Això és el que sí que es pot fer sense dependre de ningú:
> veure-ho i tallar-ho.

### Mode estricte (kill switch)
Pensat per quan fas servir una VPN: si el túnel cau, no s'escola res. Bloqueja
tota la sortida i obre només els túnels (`utun*`, `ipsec*`, `ppp*`), DHCP, IPv6,
IPsec i les adreces del servidor de la VPN que hagis declarat a `killSwitchAllow`.
Els túnels hi entren encara que s'aixequin després de carregar les regles.

Tres xarxes de seguretat perquè no t'hi quedis tancat: en arrencar sense cap VPN
es desarma, si passen 5 minuts sense VPN es desarma sol, i
`sudo touch /usr/local/etc/favaritx/disable-killswitch` el desarma al moment.

> La versió 0.2.0 bloquejava `{ en0 en1 }` i prou. Allò també bloquejava
> l'encapsulament de la pròpia VPN (que surt per la interfície física), així que el
> túnel no es podia ni aixecar: el kill switch es tancava la porta a si mateix i
> deixava el Mac sense xarxa fins a desinstal·lar. Vegeu
> [ANALISIS_BLOQUEIG_TOTAL.md](../ANALISIS_BLOQUEIG_TOTAL.md).

### Perfils per xarxa
Perfils amb upstream, llistes i estrictesa propis, associats a un SSID. Amb
auto activat, el motor mira l'SSID cada minut i aplica el perfil que toqui.

### Auditoria de navegadors
Detecta si Firefox/Chrome/Brave/Edge porten el seu propi DNS-over-HTTPS (que es
saltaria el filtre). Requereix que el dimoni tingui **Accés Total al Disc**:
Ajustos del Sistema → Privadesa i seguretat → Accés Total al Disc → afegir-hi
/usr/local/libexec/favaritx/favaritx-dnsd. Sense aquest permís, el panell t'ho diu.

### API nova

    GET  /api/connections      POST /api/block      POST /api/unblock
    POST /api/kill             GET  /api/profiles   POST /api/profiles
    POST /api/profiles/apply   POST /api/killswitch GET  /api/browsers

## Requisits

- macOS 14 o superior (provat a macOS 27, arm64).
- Command Line Tools (`xcode-select --install`). **No cal Xcode complet.**
- Cap dependència externa: Swift + Foundation + Network.framework.

## Instal·lació

```bash
git clone git@github.com:112books/favaritx.git
cd favaritx
./build.sh          # compila i empaqueta Favàritx.app
sudo ./install.sh   # dimoni + regles pf + app a /Applications
```

Per actualitzar a la versió del repositori hi ha `./reinstall.sh`: passa les proves,
compila i instal·la (una sola contrasenya). Per saber què hi ha instal·lat i si
coincideix amb el repositori, `./install.sh --status` (no cal root).

Desinstal·lar: `sudo ./uninstall.sh` (restaura el DNS del sistema; `--purge` esborra també la configuració).

## Com funciona

```
   qualsevol app del Mac
        │
        ▼
   resolutor del sistema (servidors: 127.0.0.1 + els originals de reserva)
        │
        ▼
   ┌────────────────────┐        ┌──────────────────────┐
   │ favaritx-dnsd      │        │ pf                   │
   │ root · launchd     │        │ com.favaritx/rdr     │
   │ 1. llista          │        │ com.favaritx/filter  │
   │ 2. memòria cau     │        └──────────────────────┘
   │ 3. DoH xifrat      │
   └─────────┬──────────┘
             ▼
        Quad9 (HTTPS)

   Favàritx.app ── HTTP 127.0.0.1:8471 + token ──► control
```

### Tres decisions de disseny

**1. El DNS del sistema s'apunta a `127.0.0.1`.** Les regles `rdr` de `pf` a macOS **no intercepten el trànsit generat pel mateix equip**, només el que travessa una interfície. Per això el dimoni fa servir `networksetup` per posar `127.0.0.1` al davant dels servidors de cada servei de xarxa i deixa els originals darrere (si n'hi havia de manuals). La primera vegada es desa una còpia a `dns-backup.json`; en aturar el dimoni o amb `--restore-dns` es restaura, i qualsevol `127.0.0.1` que hi quedi es treu perquè el Mac mai no apunti a un proxy aturat.

El proxy només escolta a `127.0.0.1`, i les regles `rdr` venen desactivades (`redirectDNS: false`): no aportaven res per al trànsit propi i convertien el Mac en resolutor per a la xarxa local.

**2. Dos anchors, no un.** `pf` exigeix les regles de traducció (`rdr`) **abans** de les de filtratge, i un anchor no pot tenir les dues coses. A més, s'han d'inserir just després dels d'Apple:

```
rdr-anchor "com.apple/*"
rdr-anchor "com.favaritx/rdr"          ← nou
dummynet-anchor "com.apple/*"
anchor "com.apple/*"
anchor "com.favaritx/filter"           ← nou
```

Si les poses al final del fitxer, `pfctl -n -f` falla amb *"Rules must be in order: options, normalization, queueing, translation, filtering"*.

**3. Sense Network Extension.** Les apps que volen interceptar per aplicació necessiten un permís especial d'Apple que no s'atorga a projectes personals. Amb `pf` + `launchd` s'aconsegueix el mateix efecte a nivell de DNS sense dependre de ningú.

## Què toca del sistema

| Element | Ubicació |
|---|---|
| Binari | `/usr/local/libexec/favaritx/favaritx-dnsd` |
| Configuració | `/usr/local/etc/favaritx/` |
| Servei | `/Library/LaunchDaemons/com.favaritx.dnsd.plist` |
| Regles | `/etc/pf.conf` (còpia: `/etc/pf.conf.favaritx.bak`) |
| App | `/Applications/Favàritx.app` |
| Registre | `/usr/local/etc/favaritx/favaritx.log` (rotació als 5 MB) |

## Problemes coneguts

| Símptoma | Causa | Solució |
|---|---|---|
| L'app diu "el motor no respon" en arrencar | el dimoni encara arrenca | espera uns segons i refresca |
| Sense internet | el dimoni no corre i el DNS apunta al proxy | `sudo launchctl kickstart -k system/com.favaritx.dnsd` |
| `launchctl bootstrap`: *Input/output error* | `ProgramArguments` apunta a un camí inexistent | revisa el plist amb `plutil -p` |
| `Rules must be in order` a `pfctl -n` | anchors al final de `pf.conf` | torna a executar `install.sh` |
| Sense xarxa amb el mode estricte activat | no hi ha cap VPN aixecada | es desarma sol als 5 minuts; si no, `sudo touch /usr/local/etc/favaritx/disable-killswitch` |

Emergència:

```bash
sudo touch /usr/local/etc/favaritx/disable-killswitch   # desarma el mode estricte
sudo /usr/local/libexec/favaritx/favaritx-dnsd --restore-dns
sudo pfctl -a com.favaritx/rdr -F rules
sudo pfctl -a com.favaritx/filter -F rules
```

Les regles del mode estricte es reapliquen cada minut mentre és actiu: esborrar-les
a mà no serveix de res, cal desarmar-lo (fitxer d'emergència, API o panell).

## Configuració

`/usr/local/etc/favaritx/settings.json` (es crea el primer cop que canvies alguna cosa des de l'app). Per seguretat, l'API —que pot fer servir qualsevol usuari del grup `staff`— **no** pot canviar `customDoH`, `stealDNS`, `redirectDNS` ni `killSwitchAllow`: s'editen com a root i es reinicia el servei (`sudo launchctl kickstart -k system/com.favaritx.dnsd`). Un `customDoH` ha de ser `https://`.

Registre: `/usr/local/etc/favaritx/favaritx.log`, rotat a `favaritx.log.1` quan passa de 5 MB. A `/var/log/com.favaritx.dnsd.log` només hi van les fallades.

## Limitacions honestes

- No és una VPN: la teva IP segueix sent la de casa.
- El servidor DoH veu quins dominis preguntes (no la resta del tràfic).
- **Firefox i Chrome amb DoH propi activat se salten el filtre** (desactiva *secure DNS* al navegador).
- No bloqueja per aplicació, ni connexions directes per IP.
- Amb el mode estricte actiu no hi ha LAN ni mDNS (AirDrop, impressores…), i el DNS
  del proxy no pot arribar al seu servidor DoH fins que la VPN torni a aixecar-se.
- Amb `dnsFallback: true` (per defecte) els servidors DNS originals queden de reserva darrere de `127.0.0.1`: si el proxy no respon, macOS els pot consultar en clar. Amb `false` el proxy és l'únic resolutor (més privat) i el sistema posa la reserva tot sol si el DoH falla tres minuts seguits.

## Desenvolupament

```bash
swift build --disable-sandbox       # compilar
swift test --disable-sandbox        # proves (swift-testing)
./dist/favaritx-dnsd --dev          # motor sense root, port 5399 (5353 és mDNS)
./dist/favaritx-dnsd --dump-rdr     # regles de traducció
./dist/favaritx-dnsd --dump-rules   # regles de filtratge
./dist/favaritx-dnsd --restore-dns  # desfer el canvi de DNS
dig +short @127.0.0.1 -p 5399 example.com
```

API local (només `127.0.0.1:8471`, token a `api-token`):

```
GET  /api/status        GET /api/log          GET /api/settings
POST /api/enabled       POST /api/allow       POST /api/lists/update
POST /api/lists/reload  POST /api/cache/flush POST /api/pf/apply
POST /api/settings      (només upstream predefinit, blockDoT, enabledLists)
```


## Documentació

| Document | Contingut |
|---|---|
| [docs/00-installacio.md](docs/00-installacio.md) | requisits, compilació, instal·lació, verificació i desinstal·lació |
| [docs/01-arquitectura.md](docs/01-arquitectura.md) | components i les quatre decisions de disseny que expliquen la resta |
| [docs/02-configuracio.md](docs/02-configuracio.md) | settings.json, llistes, perfils i mode estricte |
| [docs/03-api.md](docs/03-api.md) | referència de l'API local amb exemples |
| [docs/04-operacio.md](docs/04-operacio.md) | diagnòstic, salut, còpies i rotació de registre |
| [docs/05-desenvolupament.md](docs/05-desenvolupament.md) | compilar, mode dev, tests i regles d'or |
| [docs/06-glossari.md](docs/06-glossari.md) | què és cada tipus de registre (A, AAAA, HTTPS, SVCB…) i com es decideix què es bloqueja |
| [docs/07-funcions.md](docs/07-funcions.md) | cada funció: què fa, per a què serveix, quan usar-la, avantatges i inconvenients |
| [CHANGELOG.md](CHANGELOG.md) | historial de versions |
| [CONTRIBUTING.md](CONTRIBUTING.md) | com enviar canvis |

## Llicència

GPL-3.0. Vegeu [LICENSE](LICENSE).

Favàritx és un projecte de [linuxbcn](https://linuxbcn.com).

## Pendent

- Bloqueig per aplicació (`connexió → PID → app` amb `libproc`).
- Kill switch de VPN.
- Perfils per xarxa.
