# Canvis

Format basat en [Keep a Changelog](https://keepachangelog.com/ca/1.1.0/).
Versionat semàntic.

## [No publicat]

### Afegit
- **Mode monitor (`mode`)**: `enforcing` bloqueja com sempre; `monitor` ho apunta tot
  com a `would_block` i deixa passar. És la manera de provar una llista o un canvi
  d'upstream sense trencar-se la feina (el mode passiu de LuLu, aplicat al DNS).
  Casella _Només observar_ al panell i `--set mode=monitor`.
- **Regles amb procedència (`rules`)**: cada decisió sobre un domini queda escrita amb
  data i motiu, i `action: block` bloqueja encara que el domini no sigui a cap llista.
  `/api/rules`, `/api/rules/remove` i els botons **Permetre** / **Bloquejar** a cada
  fila del registre. Els `allowlist` vells s'importen com a regles amb data
  desconeguda.
- **Domini nou**: el registre marca amb una etiqueta la primera vegada que veu un
  domini des que el motor va arrencar.
- **Icones de les apps** a la pestanya de Connexions, en lloc d'un quadre genèric.
- **`docs/07-funcions.md`: cada funció, amb criteri.** Setze fitxes (proxy DoH,
  filtre, memòria cau, excepcions, DoT, rdr, reserva del DNS, mode estricte, tall
  d'endpoints, tancar apps, perfils, auditoria de navegadors, activitat, API,
  ordres d'instal·lació i proves) amb què fa, per a què serveix, quan usar-la i quan
  no, i una taula d'avantatges i inconvenients. A més, una taula resum (clau, per
  defecte, qui la pot canviar, cost), receptes per combinació, l'ordre de risc "què
  et pot deixar sense xarxa i com sortir-ne", i què **no** fa el projecte.
- **`sudo ./install.sh --set clau=valor`** per canviar la configuració sense editar
  JSON a mà (i sense els `heredoc` que el terminal trenca per la meitat). Valida el
  valor, el desa i reinicia el servei, i et torna a ensenyar el DNS de cada servei.
  Claus: `dnsFallback`, `blockDoT`, `killSwitch`, `enabled`, `mode`, `stealDNS`,
  `redirectDNS`, `upstream`, `customDoH` i `killSwitchAllow`.
- **Llegenda dels tipus de registre.** Un botó _?_ al costat de l'activitat DNS
  explica què és cada tipus (`A`, `AAAA`, `HTTPS`, `SVCB`, `CAA`...) i per què
  importa, i cada fila del registre ho recorda en passar-hi el ratolí. Surt d'una
  sola taula a `FavaritxCore` (`RecordType.all`), la mateixa que fa servir el motor
  per escriure el nom del tipus, així que no poden divergir. També és a
  `docs/06-glossari.md`, amb el raonament de per què es bloqueja per nom i no per
  tipus.
- **El mode actiu queda al registre a cada arrencada.** Abans només s'hi escrivia
  quan canviava per l'API o per `--set`: si el dimoni arrencava amb `monitor`
  desat, al `favaritx.log` no n'hi havia ni rastre i calia preguntar-ho a
  `/api/status` per saber què estava fent. Ara surt una línia darrere de les
  llistes, i diu també si la protecció està en pausa.

### Seguretat
- `POST /api/kill` només pot matar processos de l'usuari de la sessió gràfica.
  El dimoni corre com a root i el token de l'API és llegible pel grup `staff` —
  o sigui, per qualsevol usuari del Mac: era un `kill` d'arrel a l'abast de tothom.
  Ara la comprovació és per uid del procés (`KillPolicy`) i respon `403` si no
  coincideix.
- `POST /api/block` i la taula `favaritx_blocked` validen les adreces amb
  `inet_pton` abans d'escriure-les. Abans, una cadena qualsevol acabava dins el
  fitxer que llegeix `pfctl`.

### Corregit
- **`--set` ensenyava una foto del DNS que encara no era certa.** Després de
  reiniciar el servei esperava un `sleep 3` fix, però el dimoni triga uns 5 s a
  repuntar cada servei (arrenca, restaura la reserva i torna a 127.0.0.1): la wifi
  sortia amb el DNS vell (`8.8.8.8`) i semblava que no hagués funcionat. Ara
  espera que `/api/status` confirmi `dnsLocal: true`, amb 15 s de marge i mirant
  el port de `apiPort`.
- **La llista de claus de `--set` no esmentava `mode`.** El dimoni ja el validava
  i el codi el desava, però l'ajuda de `install.sh` no el llistava. Ara hi és, i el
  `settings.json` d'exemple i la taula de claus de `docs/02-configuracio.md` també
  porten `mode` i `rules`.
- **iCloud Private Relay comptava com a VPN.** El mode estricte deduïa que hi havia
  VPN de si hi havia algun túnel aixecat amb adreça global, i Private Relay crea un
  `utun` de debò: amb Private Relay actiu el kill switch no es desarmava mai sol i el
  que quedava permès era el túnel d'Apple. Ara "hi ha VPN" es pregunta a
  `scutil --nc list` (serveis connectats) i els túnels només decideixen quines
  interfícies poden passar. `/api/status` hi afegeix `vpnServices`.
- **Un perfil de xarxa es quedava aplicat per sempre.** Quan l'SSID no coincidia
  amb cap perfil, el vigilant feia `return` i deixava el perfil anterior posat:
  canviar d'una wifi amb kill switch a una altra d'on no en tocava deixava el mode
  estricte engegat. Ara es desa la configuració prèvia (`profileBase`) i es recupera
  quan la xarxa no té perfil.
- L'SSID es busca a totes les interfícies `en*`, no només a `en0` (hi ha Macs amb
  el wifi a `en1`, i amb cable i wifi alhora `en0` pot ser el cable).
- El vigilant ja no recarrega els anchors de pf cada 60 segons: només quan canvien
  les interfícies físiques o els túnels. Eren 1.440 càrregues al dia per res.
- `DoHClient.lastError` s'escriu sota el mateix `lock` que la resta. S'escrivia des
  de consultes concurrents i es llegia des del vigilant de salut.
- `dnsLocal` de l'API (`DNSConfig.isPointingToLocal`) deia `false` amb la reserva
  encesa. Ara vol dir el que ha de vol dir: que `127.0.0.1` és el primer servidor.
- Amb `dnsFallback` la reserva no existia de debò: si una instal·lació anterior
  havia tret els servidors originals, no es tornaven a posar mai. Ara es recuperen
  de la còpia i el comentari de `DNSConfig` diu la veritat del que fa.
- **El bloqueig total en instal·lar no era el kill switch: era un bucle de DNS.**
  Amb el resolutor del sistema apuntant només a `127.0.0.1`, el client DoH havia de
  resoldre `dns.quad9.net`… preguntant-nos-ho a nosaltres mateixos, que per contestar
  necessitava el DoH. Resultat: tota resolució acabava en SERVFAIL i el Mac quedava
  sense xarxa. Ara el motor resol els hosts dels seus endpoints **abans** d'apuntar-hi
  el sistema i els contesta ell mateix (taula d'adreces conegudes com a reserva), i
  aquests noms no es reenvien mai més aigües amunt.
- `install.sh` comprova el resolutor **del sistema** (no només el proxy) i, si no
  resol, restaura els servidors originals i atura el servei en lloc de deixar-te
  sense xarxa.
- Supervisió del DoH: si falla tres comprovacions seguides i no hi ha reserva, els
  servidors originals es posen de reserva automàticament (i es treuen quan torna).
- `dnsFallback` passa a `true` per defecte: el proxy al davant, però amb els
  originals darrere si el DoH no respon.
- **Mode estricte (kill switch): ja no deixa el Mac sense xarxa.** Bloquejava
  `{ en0 en1 … }` i prou, cosa que incloïa l'encapsulament de la pròpia VPN (que
  surt per la interfície física): el túnel no es podia ni aixecar, i no hi havia
  manera de recuperar la xarxa sense desinstal·lar. Ara la lògica és a l'inrevés,
  `block drop out quick all` amb passades explícites per als túnels (`utun*`,
  `ipsec*`, `ppp*`), DHCP, ND/RA d'IPv6, IPsec (ESP + IKE) i els servidors de VPN
  declarats. També tapa les fuites per `bridge0`/`awdl0`, que abans no es tocaven.
- **Xarxes de seguretat del mode estricte**: es desarma en arrencar si no hi ha cap
  VPN, es desarma sol als 5 minuts sense túnel, i `disable-killswitch` a
  `/usr/local/etc/favaritx/` el desarma al moment.
- **Les regles de pf es validen amb `pfctl -n` abans d'aplicar-les**, sobre fitxers
  temporals: un error de sintaxi ja no pot deixar l'anchor en marxa en un estat que
  l'usuari no pot desfer.
- `PF.run` descartava **tota** la sortida quan `pfctl` hi escrivia el seu avís de
  sempre (`Use of -f option`), i s'empassava també els errors de debò. Ara només
  treu l'avís.
- La prova `dotBlockCoversIPv6` fallava des de feia temps: comprovava `" inet "` a
  tot el ruleset, no només a les regles del 853.

### Afegit
- `killSwitchAllow` a `settings.json`: adreces (o CIDR, amb port opcional) del
  servidor de la VPN que poden sortir per la interfície física, necessari per a
  WireGuard/OpenVPN per UDP. Només s'edita com a root.
- `/api/status` i `/api/killswitch` informen de les interfícies de túnel aixecades
  (`vpn`) i de les excepcions actives (`allow`).
- L'app demana confirmació abans d'activar el mode estricte, diu l'estat de la VPN i
  recorda el fitxer d'emergència.
- Proves noves: forma de les regles del mode estricte, ordre dels `pass`/`block`,
  validació de les excepcions i validació real del ruleset generat amb `pfctl -n`.

## [0.2.0] — 2026-12-01

### Afegit
- Connexions per aplicació: llista de connexions TCP amb el procés que les obre
  (`lsof` + `proc_pidpath`) i accions per bloquejar l'adreça remota o tancar el procés.
- Taula `favaritx_blocked` a pf per als endpoints tallats des del panell.
- Mode estricte (kill switch) que bloqueja la sortida per interfícies físiques.
- Perfils de xarxa amb upstream, llistes i estrictesa propis, i autoselecció per SSID.
- Auditoria de DNS-over-HTTPS propi dels navegadors (Firefox, Chrome, Brave, Edge).
- API: `/api/connections`, `/api/block`, `/api/unblock`, `/api/kill`,
  `/api/profiles`, `/api/profiles/apply`, `/api/killswitch`, `/api/browsers`.
- Panell amb pestanyes: Activitat DNS, Connexions, Navegadors.
- Descodificació tolerant de `settings.json` (les claus noves tenen valor per defecte).

### Corregit
- L'app consulta el motor des de l'arrencada (`applicationDidFinishLaunching`)
  en lloc de només en obrir la finestra; `start()` és idempotent.
- El commutador de pausa deixava el DNS apuntant al proxy sense filtre; ara
  l'estat es reflecteix a la icona i al panell.

## [0.1.1] — 2026-12-01

### Corregit
- La instal·lació fallava amb `pfctl: Rules must be in order` perquè els anchors
  anaven al final de `/etc/pf.conf`. Ara són dos anchors (`rdr` i `filter`)
  inserits just després dels d'Apple.
- `block drop quick out` tenia l'ordre de paraules invàlid.
- `launchctl bootstrap` fallava amb *Input/output error* perquè el plist apuntava
  a un camí antic; l'instal·lador valida, reintenta i n'informa.

### Afegit
- El DNS del sistema s'apunta a `127.0.0.1` amb els originals com a reserva
  (`networksetup`), perquè les regles `rdr` no intercepten el trànsit local.
- `--restore-dns` i còpia `dns-backup.json`.

## [0.1.0] — 2026-12-01

### Afegit
- Primera versió: proxy DNS local amb DoH (RFC 8484), llistes de bloqueig amb
  coincidència per sufix, memòria cau amb TTL, excepcions i API de control.
- Dimoni `favaritx-dnsd` amb `LaunchDaemon` i anchors de pf per al DNS i DoT.
- App de barra de menú amb estat, registre i interruptor.
- `build.sh`, `install.sh`, `uninstall.sh` i icona generada des de l'SVG del far.
