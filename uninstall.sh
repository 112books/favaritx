#!/bin/bash
# Desinstal·la Favàritx. Cal root: sudo ./uninstall.sh [--purge]
set -euo pipefail
cd "$(dirname "$0")"

CONF=/usr/local/etc/favaritx
if [[ $EUID -ne 0 ]]; then echo "Cal root: sudo ./uninstall.sh"; exit 1; fi

echo "==> Restaurant el DNS del sistema"
if [[ -x /usr/local/libexec/favaritx/favaritx-dnsd ]]; then
    /usr/local/libexec/favaritx/favaritx-dnsd --restore-dns || true
else
    echo "    (binari no trobat; revisa la configuració de xarxa a mà)"
fi
dscacheutil -flushcache >/dev/null 2>&1 || true

echo "==> Aturant el servei"
launchctl bootout system/com.favaritx.dnsd 2>/dev/null || true
rm -f /Library/LaunchDaemons/com.favaritx.dnsd.plist

echo "==> Traient regles de pf"
pfctl -a com.favaritx/rdr -F rules >/dev/null 2>&1 || true
pfctl -a com.favaritx/filter -F rules >/dev/null 2>&1 || true
python3 - <<'PY'
p = "/etc/pf.conf"
lines = [l for l in open(p).read().splitlines() if "com.favaritx" not in l]
open(p, "w").write("\n".join(lines) + "\n")
PY
pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
if ! pfctl -n -f /etc/pf.conf >/dev/null 2>&1; then
    echo "    AVÍS: /etc/pf.conf ja no valida després de treure els anchors."
    echo "    La còpia original és a /etc/pf.conf.favaritx.bak; per restaurar-la:"
    echo "        sudo cp /etc/pf.conf.favaritx.bak /etc/pf.conf && sudo pfctl -f /etc/pf.conf"
fi
pfstate="$(cat "$CONF/pf-was-enabled" 2>/dev/null || true)"
if [[ "$pfstate" == "no" ]]; then
    pfctl -d >/dev/null 2>&1 || true
    echo "    pf desactivat (estava així abans d'instal·lar)"
elif [[ -z "$pfstate" ]]; then
    # sense registre no sabem com estava el sistema: no toquem res, però ho diem
    echo "    AVÍS: no hi havia registre de l'estat original de pf."
    echo "    macOS el porta desactivat; si abans de Favàritx no l'havies activat tu, atura'l:"
    echo "        sudo pfctl -d"
    echo "    (comprova-ho amb: sudo pfctl -s info | grep Status)"
fi
rm -f "$CONF/pf-was-enabled"
rm -f "$CONF/disable-killswitch"

echo "==> Tancant l'app"
APP_USER="${SUDO_USER:-$(id -un)}"
if pgrep -f "MacOS/Favaritx" >/dev/null 2>&1; then
    sudo -u "$APP_USER" osascript -e 'tell application "Favàritx" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do
        pgrep -f "MacOS/Favaritx" >/dev/null 2>&1 || break
        sleep 1
    done
    pkill -u "$APP_USER" -f "MacOS/Favaritx" 2>/dev/null || true
fi

echo "==> Esborrant binaris i app"
rm -rf /usr/local/libexec/favaritx
rm -rf "/Applications/Favàritx.app"

if [[ "${1:-}" == "--purge" ]]; then
    rm -rf "$CONF"
    echo "    configuració esborrada"
else
    echo "    configuració conservada a $CONF (--purge per esborrar-la)"
fi
echo "Fet."
