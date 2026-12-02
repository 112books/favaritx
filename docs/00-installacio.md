# Instal·lació

## Requisits

| | |
|---|---|
| Sistema | macOS 14 o superior (provat a macOS 27, arm64) |
| Eines | Command Line Tools: `xcode-select --install` (**no** cal Xcode complet) |
| Privilegis | contrasenya d'administrador per instal·lar el dimoni |
| Xarxa | connexió a internet per baixar les llistes la primera vegada |

No hi ha cap dependència externa: tot és Swift, Foundation i Network.framework.

## Compilar

```bash
git clone https://github.com/112books/favaritx.git
cd favaritx
./build.sh
```

`build.sh` fa tres coses:

1. `swift build -c release` amb el caché de mòduls dins del projecte.
2. Genera `dist/icon/Favaritx.icns` a partir de `assets/favaritx-logo.svg` (CoreGraphics + `iconutil`).
3. Empaqueta `dist/Favàritx.app` amb l'`Info.plist` i el commit incrustat, i el signa en ad-hoc.

## Instal·lar

```bash
sudo ./install.sh
```

Per canviar un paràmetre: `sudo ./install.sh --set dnsFallback=false` (valida el
valor, el desa i reinicia el servei; vegeu [02-configuracio](02-configuracio.md)).

Per actualitzar a la versió del repositori: `./reinstall.sh` (proves → compilació →
instal·lació, amb una sola contrasenya). Per veure què hi ha instal·lat sense tocar
res: `./install.sh --status`, que compara el commit instal·lat amb el del repositori
i et diu com està `pf` i com el deixarà `uninstall.sh`.

L'instal·lador fa sis passos i és idempotent (es pot tornar a executar per actualitzar):

| Pas | Què fa |
|---|---|
| 1/6 | Copia el dimoni a `/usr/local/libexec/favaritx/favaritx-dnsd` |
| 2/6 | Crea `/usr/local/etc/favaritx/` i el token de l'API (0640 root:staff) |
| 3/6 | Insereix els anchors de Favàritx a `/etc/pf.conf`, **validant amb `pfctl -n` abans d'aplicar res** (si falla, restaura la còpia) |
| 4/6 | Instal·la el `LaunchDaemon` `com.favaritx.dnsd`, amb fins a tres intents de càrrega |
| 5/6 | Activa `pf`, i anota abans com estava perquè `uninstall.sh` el deixi igual |
| 6/6 | Tanca l'app si corria, copia el paquet nou a `/Applications` i l'obre |

Al final comprova dues coses: que l'API respon i que el DNS local resol.

## Verificar

```bash
# el motor respon?
curl -s -H "Authorization: Bearer $(sudo cat /usr/local/etc/favaritx/api-token)" \
     http://127.0.0.1:8471/api/status | python3 -m json.tool | head

# el nom es resol pel proxy local?
dig +short @127.0.0.1 example.com

# un domini de rastreig ha de donar NXDOMAIN
dig google-analytics.com | grep status:

# quines regles hi ha carregades
sudo pfctl -a com.favaritx/filter -s rules
sudo pfctl -a com.favaritx/rdr -s nat
```

## Desinstal·lar

```bash
sudo ./uninstall.sh           # restaura el DNS i treu regles, binaris i app
sudo ./uninstall.sh --purge   # a més, esborra la configuració i les llistes
```

L'ordre importa i l'script el respecta: primer restaura els servidors DNS originals
(`--restore-dns`), després atura el servei, després buida els anchors. Si ho fessis
al revés, el sistema quedaria apuntant a un proxy aturat.

## Problemes coneguts

| Símptoma | Causa | Solució |
|---|---|---|
| `Bootstrap failed: 5: Input/output error` | el `ProgramArguments` del plist apunta a un camí inexistent, o estat transitori de `launchd` | comprova el plist amb `plutil -p`; l'instal·lador ja reintenta |
| `Rules must be in order: … translation, filtering` | anchors afegits al final de `pf.conf` en lloc de després dels d'Apple | torna a executar `install.sh` |
| L'app diu "no respon" en arrencar | el dimoni triga ~2 s a carregar 270.000 dominis | espera i refresca |
| Sense DNS de cap mena | el dimoni no corre i el DNS apunta a `127.0.0.1` | `sudo launchctl kickstart -k system/com.favaritx.dnsd` |
