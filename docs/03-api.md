# API de control

Escolta només a `127.0.0.1:8471` i exigeix el token de `/usr/local/etc/favaritx/api-token`:

```bash
T=$(sudo cat /usr/local/etc/favaritx/api-token)
curl -H "Authorization: Bearer $T" http://127.0.0.1:8471/api/status
```

Sense token la resposta és `401`.

## Estat i registre

### `GET /api/status`
```json
{ "enabled": true, "port": 53, "apiPort": 8471, "upstream": "quad9",
  "dohHost": "dns.quad9.net", "rules": 270400, "cacheEntries": 41,
  "counters": {"blocked": 312, "forwarded": 1180, "cached": 640, "errors": 0},
  "pfHooked": true, "dnsLocal": true, "pfRoot": true,
  "killSwitch": false, "vpn": ["utun4"], "killSwitchAllow": [],
  "activeProfile": null, "blockedEndpoints": 0,
  "interfaces": ["en0","en1"], "lastError": null,
  "lists": [{"name":"stevenblack","count":80618}], "version": "1.0" }
```

### `GET /api/log?limit=100&outcome=blocked`
`outcome` admet `blocked`, `forwarded`, `cached`, `error`.

## Interruptor i excepcions

| Ruta | Cos | Efecte |
|---|---|---|
| `POST /api/enabled` | `{"value": true}` | activa o pausa el filtre |
| `POST /api/mode` | `{"mode": "monitor"}` | `enforcing` (bloqueja) o `monitor` (només apunta) |
| `POST /api/rules` | `{"domain": "x.com", "action": "block", "note": "…"}` | regla amb data i motiu |
| `GET /api/rules` | – | regles, `allowlist` i dominis bloquejats a mà |
| `POST /api/rules/remove` | `{"domain": "x.com", "action": "allow"}` | treu una regla |
| `POST /api/allow` | `{"domain": "x.com"}` | drecera de `action: allow` |
| `GET /api/allow` | – | llista d'excepcions |
| `POST /api/cache/flush` | – | buida la memòria cau |

Els resultats del registre (`GET /api/log`) porten `outcome`, que pot ser `blocked`,
`would_block` (mode monitor), `forwarded`, `cached` o `error`, i `new: true` el primer
cop que es veu aquell domini des de l'arrencada del motor.

## Llistes

| Ruta | Efecte |
|---|---|
| `POST /api/lists/reload` | rellegeix els fitxers de disc |
| `POST /api/lists/update` | baixa les llistes de la xarxa (asíncron) |

## Connexions i tall

| Ruta | Cos | Efecte |
|---|---|---|
| `GET /api/connections?all=1&force=1` | – | connexions TCP amb procés i IP remota |
| `POST /api/block` | `{"ip": "203.0.113.10"}` | afegeix a `favaritx_blocked`; una adreça (o CIDR) no vàlida respon `400` |
| `POST /api/unblock` | `{"ip": "203.0.113.10"}` | la treu |
| `POST /api/kill` | `{"pid": 1234}` | `SIGTERM` al procés |

`all=0` (per defecte) amaga les connexions a loopback.

`/api/kill` només accepta processos de l'**usuari de la sessió gràfica**: el dimoni
corre com a root i el token és llegible pel grup `staff`, així que qualsevol altra
cosa seria un `kill` d'arrel a l'abast de tothom. Un objectiu de root, d'un altre
usuari o inexistent respon `403`.

## Perfils

| Ruta | Cos |
|---|---|
| `GET /api/profiles` | – |
| `POST /api/profiles` | `{"auto": true, "profiles": [ { "name": "casa", "ssid": "…", "upstream": "quad9", "enabledLists": ["stevenblack"], "killSwitch": false } ]}` |
| `POST /api/profiles/apply` | `{"name": "casa"}` |

## Mode estricte i navegadors

| Ruta | Cos | Efecte |
|---|---|---|
| `POST /api/killswitch` | `{"value": true}` | activa el kill switch; respon `vpn` i `allow` (les excepcions actives) |
| `GET /api/browsers` | – | DoH propi detectat; `note` explica si cal Accés Total al Disc |

## pf i configuració

| Ruta | Efecte |
|---|---|
| `GET /api/pf` | regles carregades i regles generades |
| `POST /api/pf/apply` | reaplica els anchors |
| `GET /api/settings` | configuració efectiva |
| `POST /api/settings` | canvia `upstream`, `customDoH`, `blockDoT`, `redirectDNS`, `stealDNS`, `enabledLists` |
| `POST /api/quit` | atura el dimoni |

## Exemple complet

```bash
T=$(sudo cat /usr/local/etc/favaritx/api-token)
A="Authorization: Bearer $T"

curl -s -H "$A" http://127.0.0.1:8471/api/connections \
  | python3 -c "import json,sys;[print(c['process'], c['remote']) for c in json.load(sys.stdin)['connections'][:10]]"

curl -s -X POST -H "$A" -H "Content-Type: application/json" \
     -d '{"ip":"203.0.113.10"}' http://127.0.0.1:8471/api/block
```
