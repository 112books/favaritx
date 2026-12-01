# Contribuir a Favàritx

Gràcies per mirar-t'ho. Aquest projecte és petit i vol seguir sent-ho: poques
peces, sense dependències externes i amb la documentació al costat del codi.

## Abans d'obrir una *issue*

Comprova el document [04-operacio.md](docs/04-operacio.md): la majoria
d'incidències són el dimoni aturat, el DNS canviat a mà o `enabled: false`.

Si obris una incidència, inclou:

- versió de macOS i arquitectura (`sw_vers`, `uname -m`),
- sortida de `launchctl print system/com.favaritx.dnsd | head -20`,
- les últimes 30 línies de `/usr/local/etc/favaritx/favaritx.log`,
- `sudo pfctl -a com.favaritx/filter -s rules`,
- i si és del panell, quina pestanya i què esperaves veure.

## Enviar canvis

1. Crea una branca: `feat/…`, `fix/…` o `docs/…`.
2. `swift test --disable-sandbox` ha de passar.
3. Si toques pf, afegeix un test de generació de regles i valida amb `pfctl -n`.
4. Commits en català, en imperatiu i explicant el *per què*.
5. Obre una *pull request* explicant el problema, no només la solució.

## Convencions de codi

- Català sense accents a identificadors i missatges; amb accents a la documentació.
- `Foundation`, `Network`, `AppKit` i `SwiftUI`; res més.
- `swiftLanguageMode(.v5)` per mantenir-ho simple.
- **Mai** carregar regles de prova a l'anchor de producció.

## Llicència

En enviar un canvi acceptes publicar-lo sota GPL-3.0.
