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

## settings.json

```json
{
  "enabled": true,
  "upstream": "quad9",
  "customDoH": null,
  "allowlist": ["example.com"],
  "enabledLists": ["1hosts-lite", "stevenblack"],
  "port": 53,
  "apiPort": 8471,
  "blockDoT": true,
  "redirectDNS": false,
  "stealDNS": true,
  "killSwitch": false,
  "blockedEndpoints": ["203.0.113.10"],
  "profiles": [],
  "activeProfile": null,
  "autoProfiles": false
}
```

| Clau | Per a què |
|---|---|
| `enabled` | interruptor general. **En pausa no es bloqueja res**, però el DNS segueix passant pel proxy |
| `upstream` | `quad9`, `cloudflare`, `mullvad`, `adguard` o `custom` |
| `customDoH` | URL DoH pròpia (només https) quan `upstream` és `custom` |
| `allowlist` | dominis que mai no es bloquegen (guanyen a la llista negra) |
| `enabledLists` | llistes actives de `lists/` |
| `blockDoT` | bloqueja el port 853 a pf |
| `redirectDNS` | regles `rdr` per a trànsit que travessa la interfície |
| `stealDNS` | apunta el resolutor del sistema a 127.0.0.1 |
| `killSwitch` | mode estricte: res no surt per la interfície física |
| `blockedEndpoints` | adreces tallades des del panell |
| `profiles`, `activeProfile`, `autoProfiles` | perfils de xarxa |

La descodificació és **tolerant** (`decodeIfPresent`): un `settings.json` antic no
fa perdre la configuració sencera perquè li falti una clau nova.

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

Genera:

```
pass out quick on lo0 all
block drop out quick on { en0 en1 } all
```

**Avís seriós:** si no tens cap VPN activa, això et deixa sense xarxa. Es desactiva
des del mateix menú de l'app perquè el control va per loopback i no es talla mai.
