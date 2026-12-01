#!/bin/bash
# Construeix el dimoni i el paquet Favàritx.app (signatura ad-hoc, sense Xcode).
set -euo pipefail
cd "$(dirname "$0")"

export TMPDIR="$PWD/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modulecache"
export SWIFT_MODULE_CACHE_PATH="$PWD/.build/modulecache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" dist dist/icon

FILTER='not accessible|not writable|not found|^warning:|note:|^$|^\s*\||^\s*\^|^\[|^ *[0-9]+ *\|'

echo "==> Compilant (release)…"
set +o pipefail
swift build -c release --disable-sandbox --scratch-path .build 2>&1 | grep -vE "$FILTER"
STATUS=${PIPESTATUS[0]}
set -o pipefail
if [[ $STATUS -ne 0 ]]; then
    echo "ERROR: la compilació ha fallat (codi $STATUS). Torna-ho a provar amb: swift build -c release"
    exit 1
fi

BIN="$(swift build -c release --disable-sandbox --scratch-path .build --show-bin-path 2>/dev/null | tail -1)"
echo "    binaris a ${BIN}"

APP="dist/Favàritx.app"
VERSION="1.0"
BUILD="$(git rev-parse --short HEAD 2>/dev/null || echo local)"
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then BUILD="$BUILD+brut"; fi

echo "==> Icona"
SVG="${1:-$PWD/assets/favaritx-logo.svg}"
if [[ -f "$SVG" ]]; then
    # rasteritzem el SVG a 1024 d'alçada via sips (vector → imatge gran)
    sed -e 's/width="[0-9.]*pt" height="[0-9.]*pt"/width="502" height="1024"/' "$SVG" > dist/icon/logo-1024.svg
    sips -s format png dist/icon/logo-1024.svg --out dist/icon/logo-1024.png >/dev/null 2>&1
    xcrun swiftc -O -o .build/make-icon scripts/make-icon.swift \
        -module-cache-path "$SWIFT_MODULE_CACHE_PATH" 2>/dev/null
    ./.build/make-icon dist/icon/logo-1024.png dist/icon/Favaritx.icns
else
    echo "    avís: no trobo el logotip SVG; faig servir la icona anterior si n'hi ha"
fi

echo "==> Empaquetant ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN/Favaritx" "$APP/Contents/MacOS/Favaritx"
cp "$BIN/favaritx-dnsd" "dist/favaritx-dnsd"

if [[ -f dist/icon/Favaritx.icns ]]; then
    cp dist/icon/Favaritx.icns "$APP/Contents/Resources/Favaritx.icns"
fi
if [[ -f dist/icon/logo-1024.png ]]; then
    cp dist/icon/logo-1024.png "$APP/Contents/Resources/logo.png"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Favaritx</string>
    <key>CFBundleDisplayName</key><string>Favàritx Tallafoc</string>
    <key>CFBundleIdentifier</key><string>com.joan.favaritx</string>
    <key>CFBundleExecutable</key><string>Favaritx</string>
    <key>CFBundleIconFile</key><string>Favaritx</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>FavaritxBuild</key><string>$BUILD</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

if ! codesign --force --deep --sign - "$APP" >/dev/null 2>&1; then
    echo "    avís: la signatura ad-hoc ha fallat (l'app pot no arrencar)"
fi

echo "==> Fet:"
echo "    ${APP}        (app de barra de menú)"
echo "    dist/favaritx-dnsd   (dimoni)"
echo
echo "Per instal·lar-ho al sistema:   sudo ./install.sh"
