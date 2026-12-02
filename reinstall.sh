#!/bin/bash
# Reinstal·la la versió del repositori: proves, compilació i instal·lació.
# És el que faig servir jo; demana la contrasenya un sol cop.
set -euo pipefail
cd "$(dirname "$0")"

echo "==> 1/3 Proves"
if OUT=$(swift test --scratch-path .build 2>&1); then
    echo "$OUT" | grep -E "Test run" || echo "    totes passen"
elif echo "$OUT" | grep -q "TestingMacros"; then
    # Amb les Command Line Tools, SwiftPM no passa el -plugin-path de les
    # macros de swift-testing i `swift test` no pot ni compilar. No es un
    # problema del codi: compilam i executam a ma (mateix toolchain).
    echo "    swift test no troba el plugin de Testing; vaig per la via directa"
    if ! ./scripts/test-offline.sh; then
        echo "ERROR: hi ha proves que fallen. No instal·lo res."
        exit 1
    fi
else
    echo "$OUT" | grep -E "error:|failed|✘" | head -20
    echo "ERROR: hi ha proves que fallen. No instal·lo res."
    echo "       Per veure-les senceres:  swift test --scratch-path .build"
    exit 1
fi

echo "==> 2/3 Compilació"
./build.sh

echo "==> 3/3 Instal·lació"
sudo ./install.sh
