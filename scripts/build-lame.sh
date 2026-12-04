#!/bin/bash
# Builds the MP3 encoder library that ships inside the app: a universal (arm64 + x86_64)
# libmp3lame.dylib (the app itself is arm64-only now; the Intel slice is simply unused) for macOS 14.4+, from the official LAME 3.100 sources.
# Output: Vendor/lame/{lib/libmp3lame.dylib, include/lame.h, COPYING}. Run once; the result is
# kept in the repository, so normal builds need neither this script nor the network.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=3.100
SHA256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
URL="https://downloads.sourceforge.net/project/lame/lame/$VERSION/lame-$VERSION.tar.gz"
MIN_MACOS=14.4

WORK="$ROOT/build/lame"
OUT="$ROOT/Vendor/lame"
TARBALL="$WORK/lame-$VERSION.tar.gz"
mkdir -p "$WORK"

[ -f "$TARBALL" ] || curl --fail --location --silent --show-error -o "$TARBALL" "$URL"
echo "$SHA256  $TARBALL" | shasum -a 256 -c -

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

for ARCH in arm64 x86_64; do
    SRC="$WORK/src-$ARCH"
    rm -rf "$SRC" "$WORK/install-$ARCH"
    mkdir -p "$SRC"
    tar -xzf "$TARBALL" -C "$SRC" --strip-components 1
    # This symbol is listed for export but no longer defined; the link fails with it.
    sed -i '' '/lame_init_old/d' "$SRC/include/libmp3lame.sym"
    (
        cd "$SRC"
        FLAGS="-arch $ARCH -isysroot $SDK -mmacosx-version-min=$MIN_MACOS -O2"
        ./configure --quiet \
            --host="$([ "$ARCH" = arm64 ] && echo aarch64 || echo x86_64)-apple-darwin" \
            --prefix="$WORK/install-$ARCH" \
            --disable-frontend --disable-static --enable-shared --disable-dependency-tracking \
            CC="$(xcrun -f clang)" CPP="$(xcrun -f clang) -E" CPPFLAGS="-isysroot $SDK" \
            CFLAGS="$FLAGS" LDFLAGS="$FLAGS" >/dev/null
        make -s -j"$(sysctl -n hw.ncpu)" install >"$WORK/make-$ARCH.log" 2>&1 \
            || { grep -B2 -A4 "error" "$WORK/make-$ARCH.log" | head -40; exit 1; }
    )
done

rm -rf "$OUT"
mkdir -p "$OUT/lib" "$OUT/include"
lipo -create "$WORK/install-arm64/lib/libmp3lame.0.dylib" "$WORK/install-x86_64/lib/libmp3lame.0.dylib" \
    -output "$OUT/lib/libmp3lame.dylib"
install_name_tool -id @rpath/libmp3lame.dylib "$OUT/lib/libmp3lame.dylib" 2>/dev/null
codesign --force --sign - "$OUT/lib/libmp3lame.dylib"
cp "$WORK/install-arm64/include/lame/lame.h" "$OUT/include/lame.h"
cp "$WORK/src-arm64/COPYING" "$OUT/COPYING"
# LGPL: the licence text travels inside the app bundle.
mkdir -p "$ROOT/RecordMeet/Resources"
cp "$WORK/src-arm64/COPYING" "$ROOT/RecordMeet/Resources/LAME-LICENSE.txt"
cat > "$OUT/include/module.modulemap" <<'EOF'
module CLame {
    header "lame.h"
    export *
}
EOF

lipo -archs "$OUT/lib/libmp3lame.dylib"
otool -l "$OUT/lib/libmp3lame.dylib" | grep -A3 LC_BUILD_VERSION | grep minos
otool -L "$OUT/lib/libmp3lame.dylib"
