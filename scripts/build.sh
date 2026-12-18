#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Build PARI/GP 2.19.1 (pthread engine) with the ECPP memory patch.
#
# Result: $BUILD_DIR/pari/bin/gp   (default BUILD_DIR: <repo>/build)
#
# Environment variables (all optional):
#   BUILD_DIR     where to unpack, build and install (default: <repo>/build)
#   JOBS          parallel compile jobs (default: all CPUs)
#   PARI_TARBALL  path of an already downloaded pari-2.19.1.tar.gz; it is
#                 still checked against the SHA-256 below
#   --force       rebuild even if gp already exists
#
# Needs: gcc, make, patch, tar, curl (or wget), sha256sum, GMP headers.
# Debian/Ubuntu:  sudo apt-get install build-essential libgmp-dev curl patch

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
JOBS="${JOBS:-$(nproc)}"
VERSION=2.19.1
URL="https://pari.math.u-bordeaux.fr/pub/pari/unix/pari-$VERSION.tar.gz"
SIZE=5513213
SHA256=419553b11ff8c3ecb8e9031b7d91d7cee003a5d721e685fcb499565c96fe2943
PATCH="$ROOT/patches/pari-$VERSION-ecpp-memory.patch"
PREFIX="$BUILD_DIR/pari"

if [ "${1:-}" != "--force" ] && [ -x "$PREFIX/bin/gp" ]; then
  echo "Already built: $PREFIX/bin/gp  (use --force to rebuild)"
  exit 0
fi

missing=""
for tool in gcc make patch tar sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || missing="$missing curl"
if [ -n "$missing" ]; then
  echo "Missing tools:$missing"
  echo "Debian/Ubuntu: sudo apt-get install build-essential libgmp-dev curl patch"
  exit 1
fi
gmp_probe="$(mktemp)"
if ! printf '#include <gmp.h>\nint main(void){return 0;}\n' | gcc -x c - -o "$gmp_probe" -lgmp 2>/dev/null; then
  rm -f "$gmp_probe"
  echo "GMP development files not found (gmp.h / libgmp)."
  echo "Debian/Ubuntu: sudo apt-get install libgmp-dev"
  exit 1
fi
rm -f "$gmp_probe"

mkdir -p "$BUILD_DIR"
TARBALL="${PARI_TARBALL:-$BUILD_DIR/pari-$VERSION.tar.gz}"
if [ ! -f "$TARBALL" ]; then
  echo "Downloading $URL ($SIZE bytes)"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 -o "$TARBALL.part" "$URL"
  else
    wget -O "$TARBALL.part" "$URL"
  fi
  mv "$TARBALL.part" "$TARBALL"
fi
echo "$SHA256  $TARBALL" | sha256sum -c - || {
  echo "SHA-256 mismatch: do not use this file."
  exit 1
}

SRC="$BUILD_DIR/src"
rm -rf "$SRC"
mkdir -p "$SRC"
tar -xzf "$TARBALL" -C "$SRC"
cd "$SRC/pari-$VERSION"
patch -p1 --dry-run -s < "$PATCH"
patch -p1 -s < "$PATCH"

echo "Configure ($(date +%T))"
./Configure --prefix="$PREFIX" --mt=pthread > ../configure.log 2>&1 || {
  tail -20 ../configure.log
  exit 1
}
grep -E "Using mt engine|Building for" ../configure.log
echo "Compile with $JOBS jobs ($(date +%T))"
make -j"$JOBS" gp > ../make.log 2>&1 || {
  tail -30 ../make.log
  exit 1
}
echo "Install ($(date +%T))"
make install > ../install.log 2>&1 || {
  tail -20 ../install.log
  exit 1
}
sha256sum "$PATCH" | cut -d' ' -f1 > "$PREFIX/PATCH_SHA256"

echo
echo "Built: $PREFIX/bin/gp"
echo "Patch: $(basename "$PATCH") (SHA-256 $(cat "$PREFIX/PATCH_SHA256"))"
echo "Check: scripts/selftest.sh"
