# Arquitectura

## Vista general

```
   qualsevol app del Mac
        │  consulta DNS
        ▼
   mDNSResponder  (servidors: 127.0.0.1 + els originals de reserva)
        │
        ▼
   ┌──────────────────────┐         ┌───────────────────────────┐
   │ favaritx-dnsd        │         │ pf (nucli)                │
   │ root · launchd       │         │ com.favaritx/rdr          │
   │  1. llista de domini │         │ com.favaritx/filter       │
   │  2. memòria cau      │         │ taula favaritx_blocked    │
   │  3. client DoH       │         └───────────────────────────┘
   └──────────┬───────────┘
              ▼
        Quad9 / Cloudflare / Mullvad / AdGuard   (HTTPS, RFC 8484)

   Favàritx.app  ── HTTP 127.0.0.1:8471 + token Bearer ──► control
```

## Decisions de disseny

### 1. El DNS del sistema s'apunta a 127.0.0.1

A macOS, les regles `rdr` de `pf` **no intercepten el trànsit que genera el mateix
equip**: només el que travessa una interfície. Ho vam comprovar amb `tcpdump`
(les consultes a `8.8.8.8` seguien sortint per `en0` amb la regla carregada).

Per tant el mecanisme principal és `networksetup`: el dimoni posa `127.0.0.1` al
**davant** dels servidors de cada servei de xarxa i deixa els originals darrere.

```
Wi-Fi: 127.0.0.1 8.8.8.8 8.8.0.0 ...
```

Això dona una propietat important: **si el dimoni cau, el sistema encara té un
resolutor de reserva** i no et quedes sense internet. Els originals es desen a
`dns-backup.json` i es restauren amb `--restore-dns`.

Un vigilant torna a aplicar-ho cada 60 s, perquè canviar de xarxa (o connectar un
cable) no es mengen la configuració.

Les regles `rdr` es mantenen igualment: no fan mal, i cobreixen el cas que algun
dia es vulgui fer de proxy per a altres equips de la xarxa local.

### 2. Dos anchors de pf, no un

`pf` exigeix que les regles de **traducció** es declarin abans que les de
**filtratge**. Un sol anchor no pot contenir les dues coses, i a més l'anchor
s'ha d'inserir just després dels d'Apple:

```
scrub-anchor "com.apple/*"
nat-anchor "com.apple/*"
rdr-anchor "com.apple/*"
rdr-anchor "com.favaritx/rdr"          ← inserit aquí
dummynet-anchor "com.apple/*"
anchor "com.apple/*"
anchor "com.favaritx/filter"           ← i aquí
```

Posar-ho al final del fitxer dona:
*"Rules must be in order: options, normalization, queueing, translation, filtering"*.

### 3. Sense Network Extension

El bloqueig per aplicació de veritat (estil Little Snitch) necessita
`com.apple.developer.network-extension.filter-data`, un permís que Apple no dona a
projectes personals. El que sí que es pot fer, i és el que fa Favàritx:

- veure quina app obre cada connexió (`lsof` + `proc_pidpath`),
- bloquejar l'adreça remota a la taula `favaritx_blocked`,
- matar el procés.

És menys potent que una content filter i ho diem clar als documents.

## Components

| Fitxer | Responsabilitat |
|---|---|
| `TalaiaCore/DNSWire.swift` | parseig del fil DNS: preguntes, respostes d'error, TTL mínim |
| `Blocklist.swift` | càrrega de llistes, normalització i coincidència per sufix |
| `Cache.swift` | memòria cau amb TTL i desallotjament |
| `DoHClient.swift` | client RFC 8484 (POST `application/dns-message`) |
| `Resolver.swift` | decideix: bloquejat / caché / DoH / error |
| `PF.swift` | generació i aplicació de regles, taula d'endpoints, kill switch |
| `DNSConfig.swift` | `networksetup`: apuntar, desar còpia, restaurar |
| `Connections.swift` | connexions TCP establertes → procés |
| `BrowserAudit.swift` | DoH propi de Firefox/Chrome/Brave/Edge |
| `favaritx-dnsd` | dimoni: DNS UDP/TCP, API, controlador, vigilança |
| `FavaritxApp` | app de barra de menú i panell |
