# Configuració

Tot viu a `/usr/local/etc/favaritx/`:

| Fitxer | Contingut |
|---|---|
| `settings.json` | configuració principal (mutable per l'API i l'app) |
| `lists/*.txt` | llistes de dominis, una per llista |
| `anchor-rdr.conf` | regles de traducció generades |
| `anchor-filter.conf` | regles de filtratge generades |
| `blocked.txt` | adreces de la taula `favaritx_blocked` |
| `dns-backup.json` | servidors DNS originals de cada servei |
| `api-token` | token de l'API (0640 root:staff) |
| `favaritx.log` | registre (rotació als 5 MB) |

> Per saber **quan** val la pena cada clau, amb els seus avantatges i
> inconvenients, vegeu [07-funcions.md](07-funcions.md). Aquí només hi ha què fa
> cadascuna.

## Canviar paràmetres sense editar JSON

Editar `settings.json` a mà és fàcil de fer malbé: un `heredoc` engantxat al
terminal es trenca per la meitat i el JSON queda a mitges. Per això hi ha una
ordre curta, que a més reinicia el servei i et deixa veure el DNS de cada servei:

```bash
sudo ./install.sh --set dnsFallback=false
sudo ./install.sh --set upstream=mullvad killSwitch=true
sudo ./install.sh --set killSwitchAllow=203.0.113.5:51820,2001:db8::1
```

Claus acceptades: `dnsFallback`, `blockDoT`, `killSwitch`, `enabled`, `mode`,
`stealDNS`, `redirectDNS`, `upstream`, `customDoH` i `killSwitchAllow`. Els valors es validen
abans de desar: `customDoH` ha de ser `https`, `upstream` ha d'existir, i cada
excepció del mode estricte ha de ser una adreça de veritat. Si alguna cosa no
valida, respon amb un codi de sortida 2 i no desa res.

## settings.json

```json
{
  "enabled": true,
  "mode": "enforcing",
  "upstream": "quad9",
  "customDoH": null,
  "rules": [],
  "allowlist": ["example.com"],
  "enabledLists": ["1hosts-lite", "stevenblack"],
  "port": 53,
  "apiPort": 8471,
  "blockDoT": true,
  "redirectDNS": false,
  "stealDNS": true,
  "killSwitch": false,
  "killSwitchAllow": [],
  "blockedEndpoints": ["203.0.113.10"],
  "profiles": [],
  "activeProfile": null,
  "autoProfiles": false
}
```

| Clau | Per a què |
|---|---|
| `enabled` | interruptor general. **En pausa no es bloqueja res**, però el DNS segueix passant pel proxy |
| `mode` | `enforcing` bloqueja; `monitor` ho apunta com a `would_block` i deixa passar |
| `rules` | decisions per domini amb data i motiu (`allow`/`block`); `allowlist` vell s'importa aquí |
| `upstream` | `quad9`, `cloudflare`, `mullvad`, `adguard` o `custom` |
| `customDoH` | URL DoH pròpia (només https) quan `upstream` és `custom` |
| `allowlist` | dominis que mai no es bloquegen (guanyen a la llista negra) |
| `enabledLists` | llistes actives de `lists/` |
| `blockDoT` | bloqueja el port 853 a pf |
| `redirectDNS` | regles `rdr` per a trànsit que travessa la interfície |
| `stealDNS` | apunta el resolutor del sistema a 127.0.0.1 |
| `dnsFallback` | (per defecte `true`) deixa els servidors originals darrere de 127.0.0.1; amb `false` el proxy és l'únic resolutor |
| `killSwitch` | mode estricte: només surt trànsit pels túnels de VPN (vegeu més avall) |
| `killSwitchAllow` | adreces del servidor de la VPN que sí que poden sortir per la interfície física; només s'edita a mà com a root |
| `blockedEndpoints` | adreces tallades des del panell |
| `profiles`, `activeProfile`, `autoProfiles` | perfils de xarxa |

La descodificació és **tolerant** (`decodeIfPresent`): un `settings.json` antic no
fa perdre la configuració sencera perquè li falti una clau nova.

### El proxy no es pot resoldre a si mateix

Si el DNS del sistema només apunta a `127.0.0.1`, el client DoH necessita resoldre
`dns.quad9.net` — i l'única via seria preguntar-nos-ho a nosaltres, que per contestar
necessita el DoH. És un bucle que deixa el Mac sense resoldre res.

Per això, **abans** d'apuntar-hi el sistema, el motor fa un `getaddrinfo` dels hosts
del DoH i se'ls guarda; després els contesta ell mateix (`Resolver` + taula
`DoHClient.knownIPs` com a reserva) i no els reenvia mai. Si mai falla, hi ha
`dnsFallback` i, en últim terme, la supervisió posa els servidors originals de
reserva quan el DoH falla tres comprovacions seguides.

## Llistes

```bash
# afegir una llista de confiança a Settings.builtinLists i definir-la al codi
# després, des del motor:
curl -X POST -H "Authorization: Bearer $T" http://127.0.0.1:8471/api/lists/update
```

Formats acceptats pels fitxers de `lists/`:

- `0.0.0.0 ads.example.com` (format *hosts*)
- `ads.example.com` (domini sol)
- `||example.com^` (estil AdBlock)
- `*.example.com`

Es normalitzen a domini en minúscules i es comparen **per sufix**: si `example.com`
és a la llista, `a.b.example.com` també cau.

## Perfils de xarxa

```json
{
  "autoProfiles": true,
  "profiles": [
    { "name": "casa",   "ssid": "CasaMeva",  "upstream": "quad9",
      "enabledLists": ["stevenblack"], "killSwitch": false, "blockDoT": true },
    { "name": "public", "ssid": "FreeWifi",  "upstream": "mullvad",
      "enabledLists": ["stevenblack", "1hosts-lite"], "killSwitch": true, "blockDoT": true }
  ]
}
```

Amb `autoProfiles`, el vigilant llegeix l'SSID cada 60 s (`ipconfig getsummary en0`)
i aplica el perfil que coincideixi. També es pot forçar des del menú de l'app.

## Mode estricte (kill switch)

```bash
curl -X POST -H "Authorization: Bearer $T" -H "Content-Type: application/json" \
     -d '{"value":true}' http://127.0.0.1:8471/api/killswitch
```

Genera una **llista blanca invertida**: es bloqueja tota la sortida i s'obre només
el que cal perquè la VPN pugui funcionar i el Mac no perdi la xarxa.

```
pass out quick on lo0 all
pass out quick on { utun* ipsec* ppp* } all                    # els túnels sempre surten
pass out quick on { en0 en1 } proto udp from any port 68 to any port 67   # DHCP
pass out quick on { en0 en1 } inet6 proto icmp6 all            # ND/RA d'IPv6
pass out quick on { en0 en1 } proto esp all                    # IPsec
pass out quick on { en0 en1 } proto udp from any to any port { 500, 4500 } # IKE/NAT-T
block drop out quick all
```

Per què així i no bloquejant `{ en0 en1 }` i prou: l'encapsulament de la pròpia VPN
surt per la interfície física, de manera que un bloqueig total impedia que el túnel
es tornés a aixecar (el kill switch es tancava la porta a si mateix) i deixava el Mac
sense xarxa fins a desinstal·lar. A més, tallar DHCP i IPv6 feia perdre l'adreça.

Amb el mode estricte actiu no hi ha LAN ni mDNS: AirDrop, impressores de xarxa i
altres serveis Bonjour deixen de funcionar fins que el desarmes. És el preu de no
deixar escapar res per la interfície física.

Els comodins (`utun*`) es desen a pf com a patró, no com una foto de les interfícies
d'ara: un túnel que s'aixequi després també hi entra.

### Excepcions per al servidor de la VPN

El trànsit d'alguns clients (WireGuard, OpenVPN per UDP) va a un port arbitrari del
servidor, que les regles de dalt no cobreixen. S'hi afegeixen amb `killSwitchAllow`
a `settings.json` (root, i cal reiniciar el servei):

```json
{ "killSwitch": true,
  "killSwitchAllow": ["203.0.113.5:51820", "198.51.100.0/24", "2001:db8::1"] }
```

Formats: IPv4 o CIDR, `adreca:port` (IPv4 o CIDR IPv4), i IPv6 o CIDR IPv6 sense
port. Qualsevol altra cosa es descarta sense tocar les regles. L'API no pot canviar
aquesta clau: una excepció mal posada és un forat al kill switch.

### Xarxes de seguretat

Tres mecanismes eviten que el mode estricte es converteixi en un bloqueig permanent:

1. **En arrencar**, si `killSwitch` és cert i no hi ha cap VPN aixecada, es desarma
   (una VPN es reconeix per un `utun`/`ipsec`/`ppp` amb adreça; els túnels que crea
   macOS per als seus serveis només porten enllaç local i no compten).
2. **Mentre corre**, si passen 5 minuts sense cap VPN, es desarma sol i ho deixa
   escrit al registre i a `settings.json`.
3. **Fitxer d'emergència**, útil si no hi ha accés al panell:

   ```bash
   sudo touch /usr/local/etc/favaritx/disable-killswitch
   ```

Entre bloqueig i desarmat, `curl` a la UI no és la via per arreglar-ho: el que
passa de debò és que les regles noves deixen entrar el túnel i, per tant, la VPN pot
tornar a aixecar-se sola.
