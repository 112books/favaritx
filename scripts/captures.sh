#!/bin/bash
# Fa una captura de la finestra de Favàritx per publicar-la.
#
#   ./scripts/captures.sh panell        -> docs/img/panell.png
#   ./scripts/captures.sh connexions    -> docs/img/connexions.png
#
# Cal que la finestra estigui oberta (icona de la barra de menú -> Obre el panell)
# i, si vols una pestanya concreta, canvia-la abans de cridar-ho.
# La captura inclou només la finestra de l'app, no l'escriptori.
set -euo pipefail
cd "$(dirname "$0")/.."

name="${1:-panell}"
mkdir -p .build docs/img

# Igual que build.sh: amb el cau de moduls de sistema, en entorns restringits el
# compilador no el pot escriure i l'error que dona no diu res d'util.
export TMPDIR="$PWD/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modulecache"
export SWIFT_MODULE_CACHE_PATH="$PWD/.build/modulecache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"

if [[ ! -x .build/winid ]]; then
    echo "==> Compilant l'ajudant de finestres"
    xcrun swiftc -O -o .build/winid scripts/winid.swift
fi

id=$(.build/winid favaritx | head -1 | cut -f1)
if [[ -z "$id" ]]; then
    echo "No trobo cap finestra de Favàritx oberta."
    echo "Obre-la des de la icona de la barra de menú (Obre el panell) i torna-ho a provar."
    exit 1
fi

out="docs/img/${name}.png"
screencapture -x -o -l "$id" "$out"
echo "    $out"
echo "Revisa-la abans de publicar: open '$out'"