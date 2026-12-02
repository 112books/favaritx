#!/bin/bash
# Instal·la Favàritx al sistema. Cal root: sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"

PREFIX=/usr/local/libexec/favaritx
CONF=/usr/local/etc/favaritx
LA=/Library/LaunchDaemons/com.favaritx.dnsd.plist
PF_CONF=/etc/pf.conf
APP_DST="/Applications/Favàritx.app"

if [[ $EUID -ne 0 ]]; then
    echo "Cal root. Torna-ho a executar així:  sudo ./install.sh"
    exit 1
fi
if [[ ! -d "dist/Favàritx.app" || ! -x "dist/favaritx-dnsd" ]]; then
    echo "Primer cal compilar:  ./build.sh"
    exit 1
fi

TMPD=$(mktemp -d)
trap 'rm -rf "$TMPD"' EXIT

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
sleep 1
BOOTED=1
for i in 1 2 3; do
    if launchctl bootstrap system "$LA" 2>"$TMPD/boot.err"; then BOOTED=0; break; fi
    echo "    intent $i de càrrega ha fallat: $(cat "$TMPD/boot.err")"
    sleep 2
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
# recordem si pf ja estava actiu, perquè uninstall.sh el deixi com l'ha trobat
if [[ ! -f "$CONF/pf-was-enabled" ]]; then
    if pfctl -s info 2>/dev/null | grep -q "Status: Enabled"; then echo yes; else echo no; fi > "$CONF/pf-was-enabled"
    # si veníem d'una instal·lació anterior que no ho anotava, ara mateix
    # quedaria registrat "yes" i uninstall no el desactivaria mai
    echo "    estat original de pf anotat: $(cat "$CONF/pf-was-enabled")"
    if [[ "$(cat "$CONF/pf-was-enabled")" == "yes" ]] && [[ -f "$CONF/dns-backup.json" ]]; then
        echo "    AVÍS: pf ja constava actiu. Si el vas activar tu abans de Favàritx, fes-ho saber a uninstall;"
        echo "          si no, atura'l a mà en desinstal·lar:  sudo pfctl -d"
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
