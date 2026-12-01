# Canvis

Format basat en [Keep a Changelog](https://keepachangelog.com/ca/1.1.0/).
Versionat semàntic.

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
