# Les funcions, una per una

Aquest document explica **què fa cada peça de Favàritx, per a què serveix, quan
val la pena tenir-la engegada i què et costa**. No és un manual d'instal·lació
(això és [00-installacio.md](00-installacio.md)) ni la referència de claus
([02-configuracio.md](02-configuracio.md)): és el document per decidir.

Cada funció segueix la mateixa fitxa:

> **Què fa** · **Per a què serveix** · **Quan usar-la** · **Quan no** ·
> **Avantatges** · **Inconvenients** · **Com es toca** · **Com es comprova**

Regla general que val per a tot el document: **Favàritx només pot filtrar el DNS**.
El trànsit va xifrat i no el veu; el que fa és decidir a què es pot connectar el
Mac preguntant-li-ho abans. Totes les limitacions de sota surten d'aquí.

---

## 1. Proxy DNS xifrat (DoH)

**Claus:** `stealDNS` (per defecte `true`), `upstream` (`quad9`),
`customDoH`, `port` (53).

**Què fa.** El dimoni escolta a `127.0.0.1:53` i reenvia cada consulta al
servidor DoH triat xifrada per HTTPS (RFC 8484). Li diu al sistema que el seu
resolutor és `127.0.0.1` amb `networksetup`, perquè les apps no poden fer res
per evitar-ho.

**Per a què serveix.** Que el wifi d'un bar, l'hotel o el proveïdor no vegi quins
dominis demanes. És la peça que fa que la resta tingui sentit: si les consultes
seguissin sortint en clar, filtrar seria cosmètic.

**Quan usar-la.** Sempre. És el motiu pel qual existeix el projecte: si la
desactives (`stealDNS: false`) et quedes amb pf i llistes, que són un filtre
parcial.

**Quan no.** Si necessites el DNS del router per resoldre noms interns d'una
xarxa local (`.local`, `.lan`, dominis d'empresa) i no vols tocar el servidor
DoH. Llavors posa `customDoH` amb un resolutor que conegui aquella zona.

| Avantatges | Inconvenients |
|---|---|
| El proveïdor de xarxa no veu els dominis | El servidor DoH **sí** que els veu (has de triar de qui et fies) |
| Funciona amb qualsevol app, sense configurar-ne cap | Si el dimoni cau, el DNS depèn de la reserva o s'atura |
| El xifrat el fa una llibreria del sistema (URLSession) | Uns mil·lisegons més per consulta en memòria cau; desenes quan cal sortir a internet |
| ~15 MB de memòria, CPU irrellevant en repòs | Una consulta per paquet: si l'app fa moltes consultes, es nota el primer cop |

**Com es toca.** `sudo ./install.sh --set upstream=cloudflare` (o
`customDoH=https://dns.exemple/dns-query`, que ja posa `upstream=custom`).

**Com es comprova.** `dig +short example.com` ha de respondre, i
`/api/status` ha de dir `dnsLocal: true` i `dohError: null`.

---

## 2. Filtre per nom amb llistes

**Claus:** `enabled` (`true`), `enabledLists` (StevenBlack + 1Hosts Lite,
~270.400 dominis).

**Què fa.** Abans de reenviar una consulta mira si el nom, o qualsevol domini
pare, és a la llista. Si hi és, respon **NXDOMAIN** (com si el domini no
existís). Val per a **tots** els tipus de registre: no hi ha camí alternatiu
demanant `HTTPS` en lloc de `A`. Vegeu [06-glossari.md](06-glossari.md).

**Per a què serveix.** Publicitat, telemetria i rastrejadors que no arriben ni a
demanar l'adreça. És el que fa que la navegació sigui menys xafardera.

**Quan usar-la.** Sempre que vulguis el filtre. En pausa (`enabled: false`) el
DNS segueix passant pel proxy **sense filtrar**: sembla que tot funcioni i no es
bloqueja res, que és el parany més fàcil de no veure.

**Quan no.** Quan estiguis depurant una app que es trenca: primer descarta que
sigui la llista abans de culpar el codi.

| Avantatges | Inconvenients |
|---|---|
| Gratis, ràpid (un `Set` en memòria) i sense manteniment | Falsos positius: algun domini legítim cau i cal afegir excepcions |
| Cobreix totes les apps, també les que no miren el navegador | Només DNS: una app que connecta per IP directa se salta el filtre |
| La llista es refresca sola (es torna a baixar si té més de 7 dies) | 270.000 dominis per defecte són agressius per a un despatx o una web concreta |

**Com es toca.** `sudo ./install.sh --set enabled=true` (pausa/activa) o el
botó de la barra de menú. Les llistes: `POST /api/lists/update`.

**Com es comprova.** `dig +short doubleclick.net` ha de donar NXDOMAIN, i
`/api/status` ha de comptar-ho a `counters.blocked`.

---

## 3. Memòria cau

**Què fa.** Guarda la resposta de cada consulta amb el TTL del registre
(retallat a 30–3600 s) en un diccionari de fins a 8.000 entrades.

**Per a què serveix.** No preguntar 40 vegades el mateix: la pàgina que obre vint
connexions al mateix domini en fa una consulta i prou.

**Quan usar-la.** Sempre; no té contrapartida. L'única cosa a saber és que un
canvi de DNS es nota quan caduca el TTL, i que `POST /api/cache/flush` és
l'equivalent a "oblida-ho tot ara".

| Avantatges | Inconvenients |
|---|---|
| Menys consultes (menys latència i menys petjada al servidor DoH) | Si un domini s'afegeix a la llista, no cau fins que caduqui el TTL (o buides) |
| Fa que el panell ensenyi `cached` i es vegi que treballa | Res rellevant |

**Com es comprova.** `curl -X POST .../api/cache/flush` i mira
`counters.cached` abans i després.

---

## 4. Excepcions (llista blanca)

**Clau:** `allowlist`. **API:** `POST /api/allow`, botó **Permetre**.

**Què fa.** Un nom de la llista blanca **guanya** a la llista negra, i ho fa per
a ell i per als seus subdominis.

**Per a què serveix.** Arreglar els falsos positius sense editar llistes de
270.000 línies que es tornen a baixar.

**Quan usar-la.** Quan una web o una app legítima deixa de funcionar i al
registre veus que cau. **Quan no:** per "fer passar" un domini de publicitat
(això és una decisió teva, però és el forat pel qual es cola tot).

| Avantatges | Inconvenients |
|---|---|
| Un clic, i sobreviu a les actualitzacions de les llistes | És un forat permanent: val la pena netejar-la de tant en tant |
| Es pot fer des del panell, sense root | Cobreix el nom i els seus subdominis, i res més: si el que cau és un altre domini, no ajuda |

**Com es comprova.** `GET /api/allow` i torna a resoldre el nom.

---

## 5. Bloqueig de DNS-over-TLS (port 853)

**Clau:** `blockDoT` (`true`). **Regla de pf:** `block drop out quick proto
tcp/udp from any to any port 853`.

**Què fa.** Talla la sortida cap al port 853, en TCP i UDP, IPv4 i IPv6.

**Per a què serveix.** Impedir que una app se salti el proxy parlant DNS sobre
TLS amb el seu propi servidor. Sense això, qualsevol app amb DoT integrat
esquivaria el filtre sense demanar permís.

**Quan usar-la.** Sempre que tinguis el proxy en marxa. **Quan no:** si tu
mateix fas servir un resolutor DoT local i el necessites (posa'l a la llista
d'excepcions del firewall o desactiva-ho).

| Avantatges | Inconvenients |
|---|---|
| Tanca la via d'escapament més fàcil | Trenca apps que només saben fer DoT (algunes de feina) |
| És una sola regla de pf, no consumeix res | No impedeix DoH per HTTPS: això es mira amb l'auditoria de navegadors |

**Com es comprova.** `dig +tcp +time=3 @1.1.1.1 -p 853 example.com` ha de
penjar-se o fallar.

---

## 6. Redirecció de trànsit DNS amb pf (rdr)

**Clau:** `redirectDNS` (`false`). **Regla de pf:** `rdr pass on enX inet
proto udp/tcp from any to any port 53 -> 127.0.0.1:53`.

**Què fa.** Redirigeix cap al proxy les consultes que **travessen** una
interfície (per exemple, d'un equip de la xarxa local o d'una màquina virtual).

**Per a què serveix.** Cobrir el cas que el DNS del sistema no n'arribi: equips
virtualitzats, contenidors o un altre Mac que et faci servir de resolutor.

**Quan usar-la.** Si fas de resolutor per a altres equips. **Quan no:** en un Mac
normal és **inútil**, perquè macOS no fa passar pel firewall el trànsit que genera
ell mateix (documentat a l'apartat 1 de [01-arquitectura.md](01-arquitectura.md)).
Per això ve desactivada: el mecanisme principal és `stealDNS`.

| Avantatges | Inconvenients |
|---|---|
| Única manera de filtrar el DNS d'altres màquines sense configurar-les | Si l'actives sense voler, pots sorprendre altres equips de la xarxa |
| No cal tocar res als clients | En un sol Mac no fa res: soroll a `/etc/pf.conf` |

**Com es comprova.** Des d'un altre equip: `dig @<ip-del-mac> example.com`.

---

## 7. Reserva de servidors i supervisió del DoH

**Clau:** `dnsFallback` (`true`).

**Què fa.** Amb la reserva encesa, el resolutor de cada servei queda
`127.0.0.1 8.8.8.8 ...`: el proxy primer, els originals darrere. Amb la reserva
apagada, `127.0.0.1` és l'únic. A sobre hi ha una supervisió: si el DoH falla
tres comprovacions seguides (cada 60 s) i no hi ha reserva, la posa; quan el DoH
torna, la treu.

**Per a què serveix.** Que un proxy caigut no et deixi sense internet, i que un
DoH bloquejat no et deixi sense xarxa. És la diferència entre "no filtra" i "no
navega".

**Quan usar-la.** Amb reserva: el dia a dia, i sempre en un portàtil que canvia de
xarxa. Sense reserva: quan el que et preocupa és que **alguna** consulta surti en
clar, i acceptes que hi hagi un camí automàtic de tornada si el DoH peta.

**Quan no.** Sense reserva en un equip on la xarxa va malament: el vigilant acabarà
posant-la ell mateix als 3 minuts.

| Avantatges | Inconvenients |
|---|---|
| Mai no et quedes sense resoldre res per culpa del proxy | Amb reserva, el sistema pot consultar en clar (pitjor privacitat) |
| La decisió es pren sola, sense intervenir | Sense reserva, un DoH inaccessible dona fins a 3 minuts sense DNS |
| És reversible des del vigilant, sense reiniciar | El que et diu l'API (`dnsLocal`) depèn de si el proxy és el primer, no de si és l'únic |

**Com es comprova.** `networksetup -getdnsservers Wi-Fi` (han de sortir els dos)
i al registre `"DoH recuperat: trec la reserva"`.

---

## 8. Mode estricte (kill switch)

**Claus:** `killSwitch` (`false`), `killSwitchAllow` (`[]`). **API:**
`POST /api/killswitch`. **Regla de pf:** `block drop out quick all` precedit
de les excepcions.

**Què fa.** Bloqueja **tota** la sortida i obre només: els túnels
(`utun* ipsec* ppp*`), DHCP (port 68→67), IPv6 (ND/RA), IPsec (ESP i
IKE/NAT-T, ports 500/4500) i les adreces de `killSwitchAllow`. Tot el que no
sigui per un túnel, no surt.

**Per a què serveix.** Si fas servir una VPN: si el túnel cau, no s'escola res per
la xarxa de debò (ni DNS ni HTTP), i el que queda permès és només el que cal per
tornar a aixecar-lo.

**Quan usar-la.** Amb una VPN de confiança connectada, en una wifi pública, o com
a política permanent si vius dins la VPN. **Quan no:** si no tens VPN — llavors et
talla la xarxa a tu, i el sistema la desarmarà sol als 5 minuts.

| Avantatges | Inconvenients |
|---|---|
| Si la VPN cau, no hi ha fuita de trànsit ni de DNS | Sense VPN connectada, **no hi ha xarxa** (ni LAN, ni AirDrop, ni impressores) |
| Es desarma sol: a l'arrencar sense VPN, als 5 min, o amb el fitxer d'emergència | Cal saber on tenir el túnel: WireGuard/OpenVPN per UDP necessiten `killSwitchAllow` |
| No es confon amb iCloud Private Relay (que és un `utun` però no una VPN) | Com que bloqueja DHCP, una renovació fallida de lloguer es nota poques hores després |

**Quan no (cas concret).** Amb Private Relay actiu i sense VPN: abans el mode
estricte no es desarmava mai perquè comptava el túnel d'Apple. Ara "hi ha VPN" es
pregunta a `scutil --nc list` i els túnels només decideixen quines interfícies
passen.

**Com es toca.**

```bash
sudo ./install.sh --set killSwitch=true
# adreces del servidor de la VPN, separades per comes
#   IPv4 o CIDR amb port opcional, i IPv6 sense port
sudo ./install.sh --set killSwitchAllow=203.0.113.5:51820,198.51.100.0/24
```

**Com es comprova.** `curl -s .../api/status` → `killSwitch` i `vpn` /
`vpnServices`; i `dig +short example.com` ha de funcionar si la VPN està
aixecada.

**Si et tanques fora.** En aquest ordre:

```bash
sudo touch /usr/local/etc/favaritx/disable-killswitch   # es desarma al minut següent
sudo ./install.sh --set killSwitch=false
sudo pfctl -a com.favaritx/filter -F rules
```

---

## 9. Tall d'endpoints (adreces concretes)

**Clau:** `blockedEndpoints`. **API:** `POST /api/block`, `/api/unblock`,
botó **Talla la connexió** del panell.

**Què fa.** Escriu l'adreça (validada amb `inet_pton`) a la taula de pf
`favaritx_blocked`, i una regla bloqueja la **sortida** cap a aquelles adreces.

**Per a què serveix.** Quan el DNS ja no serveix: una app que parla directament
amb una IP, un servidor de telemetria amb adreça fixa, una connexió que veus al
panell i vols tallar **ara**.

**Quan usar-la.** Com a pedaç immediat des del panell de connexions. **Quan no:**
com a substitut d'una llista: les IPs canvien, i bloquejar una IP pot tallar un
servei sencer allotjat al mateix lloc (mitjans compartits, CDNs).

| Avantatges | Inconvenients |
|---|---|
| Tall immediat, sense esperar TTL ni llistes | Només **sortida** i només IPv4: una connexió entrant des d'aquella IP no es toca |
| Es veu i es desfà des del panell, un clic | La taula viu a pf: si pf es reinicia sense el dimoni, la llista queda buida |
| Valida l'adreça: no es pot injectar res al fitxer de regles | Bloqueja tota la IP, no un servei: pot trencar coses que no volies |

**Com es toca.** Panell → Connexions → selecciona → **Talla**, o
`curl -X POST -d '{"ip":"203.0.113.10"}' .../api/block`.

**Com es comprova.** `sudo pfctl -a com.favaritx/filter -t favaritx_blocked -T show`.

---

## 10. Tancament d'aplicacions

**API:** `POST /api/kill` amb `{"pid":N}`. **Política:** `KillPolicy`.

**Què fa.** Envia `SIGTERM` a un procés. **Només** si és de l'usuari de la
sessió gràfica, mai de root, mai de cap altre usuari; si no, respon `403`.

**Per a què serveix.** Tancar l'app que està fent la connexió que no vols, quan
tallar la IP no n'hi ha prou (perquè l'app reintenta).

**Quan usar-la.** Des del panell, amb el procés identificat. **Quan no:** per
"netejar" el sistema: és una acció destructiva i sense desfer.

| Avantatges | Inconvenients |
|---|---|
| Atura el comportament a l'origen, no només la connexió | Pots perdre feina no desada de l'app |
| Amb la política per uid, l'API no és un `kill` d'arrel obert a qualsevol usuari del Mac | `SIGTERM` educat: una app que l'ignori no es tancarà |
| Es pot desfer (tornes a obrir l'app) | Si t'equivoques de procés, tanques una altra cosa |

**Com es comprova.** Al panell, la fila ha de desaparèixer; al registre,
`"tancament del proces N: fet"`.

---

## 11. Perfils de xarxa

**Claus:** `profiles`, `autoProfiles`, `activeProfile`, `profileBase`.
**API:** `/api/profiles`, `/api/profiles/apply`.

**Què fa.** Un perfil defineix `upstream`, `enabledLists`, `killSwitch` i
`blockDoT` per a un SSID. Amb `autoProfiles`, cada 60 s es mira el SSID de les
interfícies `en*` i s'aplica el perfil que toqui. Abans d'aplicar el primer
perfil es desa la configuració de l'usuari (`profileBase`); quan la xarxa no
té cap perfil, es recupera.

**Per a què serveix.** "A casa filtra fort, a la feina no, a la wifi del bar
kill switch": la política on tu vols, sense pensar-hi.

**Quan usar-la.** Si et mous entre xarxes amb necessitats diferents. **Quan no:**
si sempre ets a la mateixa — un perfil és una capa més per entendre per què ahir
anava i avui no.

| Avantatges | Inconvenients |
|---|---|
| La política es decideix sola segons on ets | macOS amaga l'SSID sense permís de localització: si surt `<redacted>`, cap perfil no s'aplica |
| Si la xarxa no té perfil, es torna a la teva configuració (no es queda enganxada) | Un SSID fals (wifi amb el mateix nom) et posa el perfil que no toca |
| Es pot forçar un perfil a mà des del menú | Dues fonts de veritat: el que diu `settings.json` i el que ha aplicat el vigilant |

**Com es comprova.** `GET /api/profiles` (`active`), i el registre
`"xarxa <ssid>: aplico el perfil <nom>"` / `"perfil retirat"`.

---

## 12. Auditoria de navegadors

**API:** `GET /api/browsers`. **Panell:** pestanya **Navegadors**.

**Què fa.** Mira si Firefox/Chrome/Brave/Edge porten activat el seu propi DoH.
Si en porten, la consulta se'ls escapa del filtre.

**Per a què serveix.** Explicar-te per què "el filtre no bloqueja res" quan en
realitat el navegador està fent la feina pel seu compte.

**Quan usar-la.** Sempre que revisis la configuració, i quan un bloqueig esperat
no passa. **Quan no:** si no tens cap navegador d'aquests, no diu res de ningú.

| Avantatges | Inconvenients |
|---|---|
| Detecta el forat més comú sense dependre del navegador | Necessita **Accés Total al Disc** per al dimoni; sense això només diu "no ho puc llegir" |
| Diu el nom del navegador i què fer-hi | No el desactiva: t'ho diu i prou (no canviem configuracions d'altri) |

**Com es comprova.** `curl -H "Authorization: Bearer ..." .../api/browsers`;
`note` t'explica si falta el permís.

---

## 13. Activitat DNS i llegenda de tipus

**Què fa.** El panell ensenya les últimes consultes (nom, tipus, hora, resultat:
bloquejat / resolt / memòria cau / error) amb un filtre de només bloquejats, el
botó **Permetre** a cada fila, i un botó `?_` que explica què és cada tipus de
registre. La llegenda surt de `RecordType.all`, la mateixa taula que fa servir
el motor per escriure el nom del tipus.

**Per a què serveix.** Convertir "no em funciona la web" en "aquesta consulta ha
caigut i per això". I no haver d'endevinar què vol dir `SVCB`.

**Quan usar-la.** Davant de qualsevol sospita. **Quan no:** no és un registre
d'auditoria: viu en memòria (les últimes 3.000 entrades) i es perd en reiniciar.

| Avantatges | Inconvenients |
|---|---|
| El tipus sempre amb el seu nom, mai un número solt | En memòria: no hi ha historial persistent |
| El filtre de bloquejats fa trobar el problema en un cop d'ull | El client és l'"endpoint" de la xarxa (`127.0.0.1:port`), no el nom de l'app |
| `Permetre` des de la mateixa fila | Es mostra el nom consultat; amb DoH no veus la resposta |

---

## 14. API local

**Què fa.** HTTP a `127.0.0.1:8471`, token Bearer a
`/usr/local/etc/favaritx/api-token` (`0640 root:staff`).

**Per a què serveix.** Que l'app de barra de menú (i qualsevol script teu) pugui
llegir l'estat i canviar el que es pot canviar.

**Quan usar-la.** Automatització, diagnòstic, integracions. **Quan no:** per fer
canvis "a mà" que ja tenen ordre pròpia (`install.sh --set`).

| Avantatges | Inconvenients |
|---|---|
| Tot el que fa el panell passa per aquí: no hi ha funcions amagades | El token és llegible per qualsevol usuari de `staff`: qui hi arriba pot aturar el filtre |
| Es pot provar amb `curl`, sense UI | Per això `customDoH`, `stealDNS`, `redirectDNS` i `killSwitchAllow` **no** es poden canviar per l'API: només amb root |
| Respon a loopback: no escolta a la xarxa | Un script dolent pot fer `POST /api/kill`; l'única protecció és `KillPolicy` |

**Com es comprova.** `curl -s -H "Authorization: Bearer $T" .../api/status | python3 -m json.tool`.

Referència completa: [03-api.md](03-api.md).

---

## 15. Instal·lar, actualitzar i configurar per ordres

| Ordre | Què fa | Quan |
|---|---|---|
| `sudo ./install.sh` | Instal·la o actualitza (binaris, anchors, LaunchDaemon, app) i valida el DNS del sistema | Primera vegada i cada actualització |
| `./install.sh --status` | Compara instal·lat amb repositori, sense tocar res ni demanar contrasenya | Per saber si estàs al dia |
| `sudo ./install.sh --set clau=valor` | Valida, desa i reinicia el servei; torna a ensenyar el DNS de cada servei. Booleans: `true/1/si/on` i `false/0/no/off`; `killSwitchAllow` va separada per comes | Canviar configuració sense editar JSON |
| `./reinstall.sh` | Proves + compilació + `sudo ./install.sh` (una sola contrasenya) | El flux normal de la feina |
| `sudo ./uninstall.sh [--purge]` | Restaura DNS i pf segons l'estat anotat, treu binaris i app | Desinstal·lar |

**Per a què serveixen.** Que els canvis de configuració no passin per un
`heredoc` que el terminal trenca per la meitat, i que la instal·lació no et
deixi sense xarxa: comprova el resolutor **del sistema**, no només el proxy, i si
falla restaura els servidors originals i atura el servei.

| Avantatges | Inconvenients |
|---|---|
| Una ordre per fer cada cosa, amb validació | `install.sh` i `reinstall.sh` necessiten contrasenya d'administrador |
| `--set` rebutja claus i valors que no toquen | No hi ha encara una ordre per a `profiles` (es fa per l'API o editant JSON) |
| `uninstall.sh` deixa el Mac com el va trobar | Depèn de `pf-was-enabled`: si aquell fitxer menteix, pf quedarà com no toca |

---

## 16. Proves

| Ordre | Què fa |
|---|---|
| `swift test --disable-sandbox` | Totes les proves (33 en 11 grups) |
| `./scripts/test-offline.sh` | El mateix, sense SwiftPM: amb les Command Line Tools el plugin de `swift-testing` no es troba i `swift test` no compila |

**Què cobreixen.** Normalització de llistes, memòria cau, fil DNS, excepcions,
validació de DoH, regles del mode estricte (ordre dels `pass`/`block`),
validació **real** del ruleset amb `pfctl -n`, i el bootstrap del DoH (que el
motor contesti ell mateix el nom del seu servidor).

**Què no cobreixen.** El comportament amb una VPN de debò, ni l'arrencada en
fred amb el DNS ja apuntant a `127.0.0.1`. Això es prova a mà (vegeu
[04-operacio.md](04-operacio.md)).

---

## 17. Mode monitor (observar sense bloquejar)

**Claus:** `mode` (`enforcing` | `monitor`).

**Què fa.** Amb `monitor`, el motor fa tota la feina igual —mira les llistes, decideix—
però en lloc de respondre NXDOMAIN apunta la consulta com a `would_block` i la deixa
passar. El comptador surt a `/api/status` (`counters.would_block`) i les files surten
taronges al panell.

**Per a què serveix.** Provar una llista nova, canviar d'upstream o afegir dominis a la
llista blanc, sense el risc de trencar-te la feina. És el que fa LuLu amb el seu mode
passiu i és, probablement, la manera més barata de tenir confiança en un filtre.

**Quan usar-la.** Els primers dies d'una llista nova, o quan sospites que un blocatge
trenca alguna app.

**Quan no.** Com a estat permanent: si no bloqueja, no protegeix. La protecció
desactivada (`enabled: false`) tampoc bloqueja, però ni tan sols apunta res; `monitor`
és per aprendre, no per viure-hi.

**Com es toca.** `sudo ./install.sh --set mode=monitor`, o la casella _Només observar_
del panell.

**Cost.** Unes quantes consultes més al registre i la sensació enganyosa de protecció.

---

## 18. Regles amb procedència (permetre i blocar a mà)

**Claus:** `rules` (llista de `{domain, action, at, note}`). `allowlist` es manté per
compatibilitat i es deriva de les regles.

**Què fa.** Cada decisió teva sobre un domini queda escrita amb la data i el motiu, i
`action: block` funciona encara que el domini no sigui a cap llista. El panell ho
ensenya a cada fila del registre: **Permetre** o **Bloquejar** amb un clic.

**Per a què serveix.** Que d'aquí a tres mesos sàpigues per què `doubleclick.net` és a
la llista blanca. Un `[String]` pelat no ho diu, i en un projecte que es menja dominis
a milers això és deute garantit.

**Quan usar-la.** Sempre; és el mecanisme normal d'excepció i de bloqueig manual.

**Quan no.** Per fer llistes senceres: per això hi ha `lists/*.txt`.

**Com es toca.** `POST /api/rules` `{domain, action, note}`, `POST /api/rules/remove`, o
els botons del panell. Les regles antigues d'un `settings.json` vell s'importen amb data
desconeguda.

**Cost.** Més coses a `settings.json` (petit) i una mica més de codi a la interficie.

---

## 19. Marca de domini nou i icones de les apps

**Què fa.** El registre marca amb una etiqueta **nou** el primer cop que es veu un
domini des que el motor va arrencar, i la pestanya de Connexions ensenya la icona real
de l'executable.

**Per a què serveix.** El valor d'un tallafoc no és bloquejar, és que et facis preguntes:
un domini que no havies vist mai i que apareix sol val una mirada. La icona fa la llista
de connexions llegible d'un cop d'ull, que és el que permet detectar l'app que no hi ha
de ser.

**Quan no.** El "nou" és per arrencada: si reinicies el motor sovint, tot tornarà a ser
nou. No ho fem persistent a posta, per no haver d'escriure al disc a cada consulta.

**Cost.** Res: són dades que ja teníem.

---

## Taula resum

| # | Funció | Clau | Per defecte | Qui ho pot canviar | Cost / inconvenient principal |
|---|---|---|---|---|---|
| 1 | Proxy DoH | `stealDNS` | `true` | root (JSON) | El servidor DoH veu els dominis |
| 2 | Filtre per nom | `enabled`, `enabledLists` | `true` | API/panell | Falsos positius |
| 3 | Memòria cau | — | 8.000 entrades | — | Un canvi triga el TTL a notar-se |
| 4 | Excepcions | `allowlist` | `[]` | API/panell | Forat permanent si no es neteja |
| 5 | Bloqueig DoT | `blockDoT` | `true` | API/panell | Trenca apps que només fan DoT |
| 6 | Redirecció rdr | `redirectDNS` | `false` | root (JSON) | Inútil en un sol Mac |
| 7 | Reserva + supervisió | `dnsFallback` | `true` | root (JSON) | Amb reserva, consultes en clar |
| 8 | Mode estricte | `killSwitch`, `killSwitchAllow` | `false` | API/panell (+ root per excepcions) | Sense VPN no hi ha res |
| 9 | Tall d'endpoints | `blockedEndpoints` | `[]` | API/panell | Només sortida, només IPv4 |
| 10 | Tancar apps | — | — | API/panell | Es perd feina no desada |
| 11 | Perfils | `profiles`, `autoProfiles` | `[]` / `false` | API | SSID amagat = no s'apliquen |
| 12 | Auditoria navegadors | — | — | — | Cal Accés Total al Disc |
| 13 | Activitat DNS | — | 3.000 entrades | — | Només en memòria |
| 14 | API local | `apiPort` | 8471 | root (JSON) | Token a l'abast de `staff` |
| 15 | Ordres d'instal·lació | — | — | root | Necessiten contrasenya |
| 16 | Proves | — | — | — | No cobreixen VPN ni arrencada en fred |
| 17 | Mode monitor | `mode` | `enforcing` | API/panell | No bloqueja: només aprèn |
| 18 | Regles amb procedència | `rules` | `[]` | API/panell | Cal netejar-les |
| 19 | Domini nou i icones | — | — | — | El "nou" és per arrencada |

## Receptes

| Vull… | Què encenc | Què deixo estar |
|---|---|---|
| Navegar amb privacitat bàsica | 1 + 2 + 3 + 5 (per defecte) | 6, 8, 11 |
| Portàtil en wifis públiques amb VPN | tot l'anterior + 8 + 7 sense reserva | 6 |
| Diagnosticar "no em va aquesta web" | mira 13 i 12 | no canviïs res encara |
| Tallar una app que truca a casa | 9 (la IP) i, si reintenta, 10 | no toquis les llistes |
| Filtre només per DoH, sense llistes | 1 + 5 | 2, 9, 10 |
| Fer de resolutor per a altres equips | 1 + 2 + 6 | 8 (tallaries el trànsit dels altres) |

## Què et pot deixar sense xarxa (i com sortir-ne)

Per ordre de probabilitat:

1. **Mode estricte sense VPN.** Es desarma sol (arrencada, 5 min) o amb
   `sudo touch /usr/local/etc/favaritx/disable-killswitch`.
2. **DoH inaccessible amb `dnsFallback: false`.** Als 3 minuts el vigilant posa
   la reserva; immediat: `sudo /usr/local/libexec/favaritx/favaritx-dnsd --restore-dns`.
3. **Dimoni aturat amb el DNS robat.** El mateix `--restore-dns`, o
   `sudo launchctl kickstart -k system/com.favaritx.dnsd`.
4. **pf carregat amb regles antigues.** `sudo pfctl -a com.favaritx/filter -F rules`.

## Què no fa (i per què)

- **No veu ni filtra el trànsit xifrat.** Bloqueja noms, no contingut: una app que
  connecta per IP no la veu.
- **No bloqueja per aplicació.** Això necessita el permís Network Extension, que
  Apple no dona a projectes personals (vegeu [01-arquitectura.md](01-arquitectura.md)).
- **No és una VPN.** La teva IP segueix sent la de casa.
- **No arregla el DoH propi d'un navegador.** Te'l detecta i t'ho diu.

## On llegir més

| Document | Per a què |
|---|---|
| [02-configuracio.md](02-configuracio.md) | cada clau de `settings.json`, amb exemples |
| [03-api.md](03-api.md) | rutes, cossos i respostes |
| [04-operacio.md](04-operacio.md) | diagnòstic per símptoma i comandes del dia a dia |
| [06-glossari.md](06-glossari.md) | tipus de registre i per què es bloqueja per nom |
| [01-arquitectura.md](01-arquitectura.md) | les quatre decisions de disseny |
