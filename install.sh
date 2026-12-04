#!/bin/bash
# Instal·la Favàritx al sistema. Cal root: sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"

PREFIX=/usr/local/libexec/favaritx
CONF=/usr/local/etc/favaritx
LA=/Library/LaunchDaemons/com.favaritx.dnsd.plist
PF_CONF=/etc/pf.conf
APP_DST="/Applications/Favàritx.app"

# ./install.sh --status: compara el que hi ha instal·lat amb el repositori,
# sense tocar res ni demanar contrasenya.
if [[ "${1:-}" == "--status" ]]; then
    REPO_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "?")
    REPO_NOTE=""
    [[ -n "$(git status --porcelain 2>/dev/null)" ]] && REPO_NOTE=" + canvis sense cometre"
    if [[ -f "$CONF/installed" ]]; then
        echo "Instal·lat:  $(cat "$CONF/installed")"
    else
        echo "Instal·lat:  desconegut (anterior a aquesta versió de l'instal·lador)"
    fi
    echo "Repositori:  ${REPO_COMMIT}${REPO_NOTE}"
    if launchctl print system/com.favaritx.dnsd >/dev/null 2>&1; then
        echo "Servei:      carregat"
    else
        echo "Servei:      aturat"
    fi
    PFINFO=$(pfctl -s info 2>&1 || true)
    if echo "$PFINFO" | grep -q "Status: Enabled"; then
        echo "pf:          actiu"
    elif echo "$PFINFO" | grep -q "Status: Disabled"; then
        echo "pf:          aturat"
    else
        echo "pf:          desconegut (cal root per consultar-ho)"
    fi
    echo "pf anotat:   $(cat "$CONF/pf-was-enabled" 2>/dev/null || echo '(sense registre)')  # el que uninstall.sh restaurarà"
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    echo "Cal root. Torna-ho a executar així:  sudo ./install.sh"
    exit 1
fi

# ./install.sh --set clau=valor ...  desa la configuració i reinicia el servei.
# Existeix perquè editar settings.json a mà amb un heredoc acaba en desastre:
# el terminal en trenca les línies i el JSON queda a mitges.
if [[ "${1:-}" == "--set" ]]; then
    shift
    if [[ $# -eq 0 ]]; then
        echo "Ús: sudo ./install.sh --set clau=valor [clau=valor...]"
        echo "    Claus: dnsFallback blockDoT killSwitch enabled mode stealDNS"
        echo "           redirectDNS upstream customDoH killSwitchAllow"
        exit 2
    fi
    for kv in "$@"; do
        "$PREFIX/favaritx-dnsd" --home "$CONF" --set "$kv" || {
            echo "ERROR: no he pogut aplicar $kv"
            exit 1
        }
    done
    OLD_PID=$(launchctl print system/com.favaritx.dnsd 2>/dev/null \
        | sed -n 's/^[[:space:]]*pid = \([0-9][0-9]*\).*/\1/p' | head -1)
    launchctl kickstart -k system/com.favaritx.dnsd 2>/dev/null || true
    # El dimoni no repunta el DNS a l'instant: arrenca, restaura la reserva i
    # despres apunta cada servei a 127.0.0.1 (uns 5 s). Amb un `sleep` fix la
    # foto sortia abans d'hora i es veia el DNS vell (la wifi a 8.8.8.8), com si
    # no hagues funcionat. Esperem dues coses: que el proces sigui de debò el nou
    # (si el vell encara respon, la seva foto val tant com res) i que
    # /api/status confirmi que el DNS local ja respon. Amb marge: 10 s esperant el
    # proces nou i 15 s esperant el DNS; si no arriba, imprimim el que hi hagi.
    for _ in $(seq 1 20); do
        [[ -z "$OLD_PID" ]] && break
        NEW_PID=$(launchctl print system/com.favaritx.dnsd 2>/dev/null \
            | sed -n 's/^[[:space:]]*pid = \([0-9][0-9]*\).*/\1/p' | head -1)
        [[ -n "$NEW_PID" && "$NEW_PID" != "$OLD_PID" ]] && break
        sleep 0.5
    done
    API_PORT=$(sed -n 's/.*"apiPort"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' \
        "$CONF/settings.json" 2>/dev/null | head -1)
    API_PORT=${API_PORT:-8471}
    TOKEN=$(cat "$CONF/api-token" 2>/dev/null || true)
    for _ in $(seq 1 30); do
        # Capturem la resposta en una variable en lloc de fer `curl | grep -q`:
        # amb `pipefail`, si grep tanca la canonada abans d'hora curl queda amb
        # senyal i la condicio es fa falsa tot i que el DNS ja hi era.
        STATUS=$(/usr/bin/curl -s -m 2 -H "Authorization: Bearer $TOKEN" \
            "http://127.0.0.1:${API_PORT}/api/status" 2>/dev/null || true)
        [[ "$STATUS" == *'"dnsLocal":true'* ]] && break
        sleep 0.5
    done
    echo "==> Aplicat i servei reiniciat. DNS per servei:"
    networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | while IFS= read -r s; do
        [[ -z "$s" ]] && continue
        echo "    $s -> $(networksetup -getdnsservers "$s" 2>/dev/null | tr '\n' ' ')"
    done
    exit 0
fi
if [[ ! -d "dist/Favàritx.app" || ! -x "dist/favaritx-dnsd" ]]; then
    echo "Primer cal compilar:  ./build.sh"
    exit 1
fi

TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT

# Hi havia ja un Favàritx instal·lat? S'ha de mirar ARA, abans de tocar res:
# els fitxers de sota es tornen a generar i llavors no distingiríem una
# actualització d'una instal·lació nova.
PREVIOUS_INSTALL=0
if [[ -f "$CONF/dns-backup.json" || -f "$CONF/pf-was-enabled" || -f "$LA" || -x "$PREFIX/favaritx-dnsd" ]]; then
    PREVIOUS_INSTALL=1
fi

echo "==> 1/6 Binaris"
mkdir -p "$PREFIX" "$CONF/lists"
install -m 755 dist/favaritx-dnsd "$PREFIX/favaritx-dnsd"

echo "==> 2/6 Configuració"
if [[ ! -f "$CONF/api-token" ]]; then
    head -c 24 /dev/urandom | xxd -p | tr -d '\n' > "$CONF/api-token"
    echo "    token d'API creat"
fi
chown root:staff "$CONF/api-token" 2>/dev/null || chown root:wheel "$CONF/api-token"
chmod 640 "$CONF/api-token"

# macOS pf ordena els blocs: traducció (rdr) abans de filtratge -> dos anchors
FAVARITX_HOME="$CONF" "$PREFIX/favaritx-dnsd" --dump-rdr   > "$CONF/anchor-rdr.conf"
FAVARITX_HOME="$CONF" "$PREFIX/favaritx-dnsd" --dump-rules > "$CONF/anchor-filter.conf"
chown root:wheel "$CONF"/anchor-*.conf
chmod 644 "$CONF"/anchor-*.conf

echo "==> 3/6 Enganxant els anchors a $PF_CONF"
if [[ ! -f "$PF_CONF.favaritx.bak" ]]; then
    cp "$PF_CONF" "$PF_CONF.favaritx.bak"
fi
python3 - "$CONF" <<'PY'
import sys
conf = sys.argv[1]
path = "/etc/pf.conf"
lines = [l for l in open(path).read().splitlines() if "com.favaritx" not in l]
rdr = ['rdr-anchor "com.favaritx/rdr"',
       'load anchor "com.favaritx/rdr" from "%s/anchor-rdr.conf"' % conf]
flt = ['anchor "com.favaritx/filter"',
       'load anchor "com.favaritx/filter" from "%s/anchor-filter.conf"' % conf]
out, did_rdr, did_flt = [], False, False
for l in lines:
    out.append(l)
    if l.strip() == 'rdr-anchor "com.apple/*"':
        out.extend(rdr); did_rdr = True
    if l.strip() == 'anchor "com.apple/*"':
        out.extend(flt); did_flt = True
if not (did_rdr and did_flt):
    sys.stderr.write("    AVIS: no he trobat els punts d'ancoratge d'Apple; afegeixo al final\n")
    out.extend(rdr); out.extend(flt)
open(path, "w").write("\n".join(out) + "\n")
PY

echo -n "    validant sintaxi"
if pfctl -n -f "$PF_CONF" >"$TMPD/pfcheck" 2>&1; then
    echo " -> OK"
else
    echo " -> ERROR"
    grep -vi "use of -f option\|see /etc\|present in the main" "$TMPD/pfcheck" || true
    cp "$PF_CONF.favaritx.bak" "$PF_CONF"
    echo "    pf.conf restaurat; no s'ha canviat res del sistema."
    exit 1
fi

echo "==> 4/6 Servei (LaunchDaemon)"
install -m 644 scripts/com.favaritx.dnsd.plist "$LA"
chown root:wheel "$LA"; chmod 644 "$LA"
xattr -c "$LA" 2>/dev/null || true
xattr -c "$PREFIX/favaritx-dnsd" 2>/dev/null || true
launchctl bootout system/com.favaritx.dnsd 2>/dev/null || true
# launchd triga a deixar anar el servei. Si el tornem a carregar massa aviat,
# respon "Bootstrap failed: 5: Input/output error" i l'usuari s'emporta un
# ensurt que no vol dir res. Esperem que desaparegui de debò.
for _ in 1 2 3 4 5 6 7 8 9 10; do
    launchctl print system/com.favaritx.dnsd >/dev/null 2>&1 || break
    sleep 0.5
done
BOOTED=1
for i in 1 2 3; do
    if launchctl bootstrap system "$LA" 2>"$TMPD/boot.err"; then BOOTED=0; break; fi
    # només ho diem si encara queden intents: si al final entra, no cal espantar
    if [[ $i -lt 3 ]]; then
        echo "    l'intent $i no ha entrat ($(cat "$TMPD/boot.err")); reintento"
        sleep 2
    fi
done
if [[ $BOOTED -ne 0 ]]; then
    echo "    ERROR: launchd no ha pogut carregar el servei."
    echo "    Comprova que ProgramArguments del plist apunta a $PREFIX/favaritx-dnsd"
    exit 1
fi
launchctl kickstart -k system/com.favaritx.dnsd 2>/dev/null || true
# carregar 270.000 dominis triga uns quants segons
sleep 10

echo "==> 5/6 Activant pf"
# Anotem com estava pf ABANS de Favàritx, perquè uninstall.sh el deixi com el
# va trobar. Només s'escriu un cop: una reinstal·lació no ha de sobreescriure
# l'estat original amb el que hi ha ara (que ja és nostre).
if [[ ! -f "$CONF/pf-was-enabled" ]]; then
    if ! pfctl -s info 2>/dev/null | grep -q "Status: Enabled"; then
        echo no > "$CONF/pf-was-enabled"
        echo "    pf estava desactivat: l'activo jo i uninstall.sh el tornarà a aturar"
    elif [[ $PREVIOUS_INSTALL -eq 1 ]]; then
        # pf actiu i sense registre vol dir que l'ha encès una instal·lació
        # anterior de Favàritx que encara no ho anotava: el Mac no ve amb pf
        # activat de fàbrica. Anotar "yes" aquí deixaria pf encès per sempre
        # després de desinstal·lar.
        echo no > "$CONF/pf-was-enabled"
        echo "    pf ja era actiu, però hi ha una instal·lació anterior de Favàritx:"
        echo "    l'anoto com a DESACTIVAT, que és l'estat de fàbrica de macOS."
        echo "    Si el tenies encès tu abans de Favàritx, canvia-ho ara amb:"
        echo "        echo yes | sudo tee $CONF/pf-was-enabled"
    else
        echo yes > "$CONF/pf-was-enabled"
        echo "    pf ja estava actiu abans d'instal·lar: el deixo com estava"
    fi
fi
pfctl -f "$PF_CONF" >/dev/null 2>&1 || true
pfctl -e >/dev/null 2>&1 || true

echo "==> 6/6 Aplicació"
# Tanquem la instància en marxa: si no, seguiria corrent amb el binari vell.
# Substituir el paquet a /Applications no reinicia el procés.
APP_USER="${SUDO_USER:-$(id -un)}"
if pgrep -f "MacOS/Favaritx" >/dev/null 2>&1; then
    echo "    tancant l'app en marxa"
    sudo -u "$APP_USER" osascript -e 'tell application "Favàritx" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do
        pgrep -f "MacOS/Favaritx" >/dev/null 2>&1 || break
        sleep 1
    done
    if pgrep -f "MacOS/Favaritx" >/dev/null 2>&1; then
        echo "    no s'ha tancat sola; la forço"
        pkill -u "$APP_USER" -f "MacOS/Favaritx" 2>/dev/null || true
        sleep 1
    fi
fi
rm -rf "$APP_DST"
cp -R "dist/Favàritx.app" "$APP_DST"
xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true

# Rastre del que hi ha instal·lat, per poder-ho comparar amb el repositori
# sense endevinar-ho:  ./install.sh --status
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Contents/Info.plist" 2>/dev/null || echo "?")
APP_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :FavaritxBuild' "$APP_DST/Contents/Info.plist" 2>/dev/null || echo "?")
printf '%s (%s) el %s\n' "$APP_VERSION" "$APP_BUILD" "$(date '+%Y-%m-%d %H:%M')" > "$CONF/installed"
chmod 644 "$CONF/installed"

sleep 1
echo
echo "=============================================="
TOKEN=$(cat "$CONF/api-token" 2>/dev/null || echo "")
if curl -s -m 2 -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8471/api/status >/dev/null 2>&1; then
    echo " Motor actiu a 127.0.0.1:8471"
else
    echo " AVIS: el motor no respon. Mira: tail -50 /var/log/com.favaritx.dnsd.log"
fi
if dig +short +time=3 +tries=1 @127.0.0.1 example.com >/dev/null 2>&1; then
    echo " DNS local responent"
else
    echo " AVIS: el DNS local no respon"
fi

# La prova que importa de debò: el resolutor DEL SISTEMA, que ara apunta al
# proxy. Si això falla, el Mac es queda sense xarxa i no es pot arreglar des
# del panell (que va per loopback però no resol noms).
echo -n "    DNS del sistema a través del proxy"
dscacheutil -flushcache >/dev/null 2>&1 || true
OK=0
for name in example.com www.apple.com github.com; do
    if dig +short +time=3 +tries=1 "$name" >/dev/null 2>&1; then OK=1; break; fi
    sleep 2
done
if [[ $OK -eq 1 ]]; then
    echo " -> OK"
else
    echo " -> FALLA"
    echo "    El sistema no resol res amb el DNS apuntant al proxy. Restauro els"
    echo "    servidors originals i aturo el servei perquè no torni a passar."
    "$PREFIX/favaritx-dnsd" --restore-dns || true
    dscacheutil -flushcache >/dev/null 2>&1 || true
    launchctl bootout system/com.favaritx.dnsd 2>/dev/null || true
    echo "    Revisa què ha passat: tail -50 /var/log/com.favaritx.dnsd.log"
    echo "    Per treure-ho del tot: sudo ./uninstall.sh"
    exit 1
fi
echo " Regles:      sudo pfctl -a com.favaritx/rdr -s rules"
echo " Desinstal·lar: sudo ./uninstall.sh"
echo "=============================================="
echo
sudo -u "${SUDO_USER:-$USER}" open "$APP_DST" 2>/dev/null || true
