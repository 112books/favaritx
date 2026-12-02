#!/bin/bash
# Passa les proves sense passar per SwiftPM.
#
# Amb les Command Line Tools, `swift test` falla amb
#   external macro implementation type 'TestingMacros.TestDeclarationMacro'
#   could not be found
# perque SwiftPM no passa el -plugin-path de les macros de swift-testing. Aqui
# compilam el modul i el binari de proves a ma amb el mateix toolchain, que es
# el que fa servir aquest repositori per compilar (build.sh tampoc necessita
# Xcode).
set -euo pipefail
cd "$(dirname "$0")/.."

SWIFTC=$(xcrun --find swiftc)
TOOLCHAIN=$(cd "$(dirname "$SWIFTC")/.." && pwd)
PLUG="$TOOLCHAIN/lib/swift/host/plugins/testing"
OUT="$PWD/.build/offline"
mkdir -p "$OUT"

FW=""
for cand in "$TOOLCHAIN/../Library/Developer/Frameworks" "$TOOLCHAIN/lib/swift/macosx"; do
    if [[ -d "$cand/Testing.framework" ]]; then FW="$cand"; break; fi
done
if [[ -z "$FW" ]]; then
    echo "No trobo Testing.framework. Calen les Command Line Tools o Xcode."
    exit 1
fi
if [[ ! -d "$PLUG" ]]; then
    echo "No trobo el plugin de macros de Testing a $PLUG"
    exit 1
fi
INTEROP=""
for cand in "$TOOLCHAIN/../Library/Developer/usr/lib" "$TOOLCHAIN/lib/swift/macosx"; do
    if [[ -f "$cand/lib_TestingInterop.dylib" ]]; then INTEROP="$cand"; break; fi
done

# El cau de moduls ha d'anar explicitament dins del projecte: amb el de per
# defecte hi ha entorns on el compilador no el pot escriure i et surt un
# "unable to load standard library" que no diu res d'util.
export TMPDIR="$OUT"
export CLANG_MODULE_CACHE_PATH="$OUT/modulecache"
export SWIFT_MODULE_CACHE_PATH="$OUT/modulecache"
COMMON=(-swift-version 5 -module-cache-path "$OUT/modulecache")

# Sempre per xcrun: cridar swiftc pel cami absolut no troba la standard
# library d'aquest SDK ("unable to load standard library for target"), que es
# el mateix error que fa perdre mitja tarda.
echo "==> Compilant FavaritxCore"
xcrun swiftc -emit-library -emit-module -enable-testing -module-name FavaritxCore \
    -emit-module-path "$OUT/FavaritxCore.swiftmodule" -o "$OUT/libFavaritxCore.dylib" \
    "${COMMON[@]}" Sources/FavaritxCore/*.swift

cat > "$OUT/runner.swift" <<'SWIFT'
import Testing

@main struct Runner {
    static func main() async { await Testing.__swiftPMEntryPoint() as Never }
}
SWIFT

echo "==> Compilant les proves"
xcrun swiftc -o "$OUT/tests" -parse-as-library "${COMMON[@]}" \
    -I "$OUT" -L "$OUT" -lFavaritxCore -F "$FW" -framework Testing \
    -plugin-path "$PLUG" -Xlinker -rpath -Xlinker "$OUT" \
    Tests/FavaritxCoreTests/FavaritxCoreTests.swift "$OUT/runner.swift"

export DYLD_FRAMEWORK_PATH="$FW"
export DYLD_LIBRARY_PATH="$OUT${INTEROP:+:$INTEROP}"
"$OUT/tests" "$@"
