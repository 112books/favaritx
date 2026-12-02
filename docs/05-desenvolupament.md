# Desenvolupament

## Estructura

```
Package.swift
Sources/
├── FavaritxCore/        llibreria: DNS, llistes, DoH, pf, DNS del sistema
├── favaritx-dnsd/       dimoni (executable)
└── FavaritxApp/         app de barra de menú (executable SwiftUI)
Tests/FavaritxCoreTests/
assets/favaritx-logo.svg
scripts/                 plist del LaunchDaemon, generador d'icones
build.sh  install.sh  uninstall.sh
```

## Cicle de treball

```bash
export TMPDIR=$PWD/.build/tmp
export CLANG_MODULE_CACHE_PATH=$PWD/.build/modulecache
swift build --disable-sandbox              # o ./.build/out/Products/Debug/…
swift test --disable-sandbox               # XCTest, sense dependències
```

A Windows... no: a macOS sense Xcode, `swift build` no sap escriure el caché de
clangs a `/var/folders` si el terminal està en un entorn restringit; per això
`build.sh` exporta aquestes variables.

### Mode desenvolupament

```bash
./dist/favaritx-dnsd --dev --port 5399 --api-port 8473 --home /tmp/fav-dev
```

- `--dev` no toca `pf` ni el DNS del sistema i canvia el port per defecte a 5399
  (el 5353 és mDNS i xoca).
- Amb `FAVARITX_HOME` es pot fer servir un directori de configuració a part.

```bash
dig +short @127.0.0.1 -p 5399 example.com
curl -H "Authorization: Bearer devtoken123" http://127.0.0.1:8473/api/status
```

### Utilitats del binari

| Opció | Fa |
|---|---|
| `--dump-rdr` | imprimeix les regles de traducció |
| `--dump-rules` | imprimeix les regles de filtratge |
| `--restore-dns` | restaura els servidors DNS originals |

## Regles d'or

1. **Mai carregar regles de prova a l'anchor real.** Fes-ho amb un anchor propi
   (`pfctl -a com.favaritx/prova -f fitxer`) o amb `--dev`.
2. **Validar sempre abans d'aplicar**: `pfctl -n -f` sobre el fitxer generat.
3. **No tocar `/etc/pf.conf` sense còpia de seguretat i sense poder desfer-ho.**
4. Els anchors s'insereixen després dels d'Apple, no al final.

## Tests

```bash
swift test --disable-sandbox
```

Si això falla amb `external macro implementation type 'TestingMacros.…' could
not be found`, no és el codi: amb les Command Line Tools, SwiftPM no passa el
`-plugin-path` de les macros de swift-testing i no pot ni compilar les proves.
En aquest cas fem servir la via directa, que compila el mòdul i el binari de
proves a mà amb el mateix toolchain:

```bash
./scripts/test-offline.sh            # totes les proves
./scripts/test-offline.sh --filter RecordTypeTests   # només algunes
```

`reinstall.sh` ja ho prova sol: intenta `swift test` i, si topa amb aquest error,
passa a la via directa.

Cobreixen: parseig del fil DNS (incloent-hi bucles de compressió), normalització i
coincidència de la llista, validació d'URLs DoH, generació de regles de pf i
descodificació tolerant de `settings.json`.

Pendent: tests d'integració del dimoni (arrancar-lo en un port alt i fer consultes
reals) i `GitHub Actions` per executar-ho a cada push.

## Convencions

- Català sense accents als identificadors i missatges de codi; amb accents a la
  documentació i la interfície.
- Res de dependències externes: només Foundation / Network / AppKit / SwiftUI.
- Els fitxers generats (`anchor-*.conf`) no s'editen a mà.
- Versions: `0.x` mentre no hi hagi API estable; `CFBundleShortVersionString` i el
  commit s'incrusten a `build.sh`.
