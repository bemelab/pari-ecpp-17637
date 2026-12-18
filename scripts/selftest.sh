#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Quick check of the build and a thread-count benchmark.
#
#   scripts/selftest.sh [BITS]      default 2000: proves nextprime(2^BITS)
#
# Runs PARI's primecert on a prime of the given size, checks the result with
# primecertisvalid and, if python3 is available, with tools/ecpp_verify.py.
# To compare thread counts:  for t in 6 12 24; do ECPP_THREADS=$t scripts/selftest.sh 3000; done
# Uses work/selftest_*.gp; it never touches the real checkpoints.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
GP="${GP:-$BUILD_DIR/pari/bin/gp}"
BITS="${1:-2000}"
THREADS="${ECPP_THREADS:-$(nproc)}"

[ -x "$GP" ] || { echo "gp not found: $GP (run scripts/build.sh first)"; exit 1; }
WORK="${ECPP_WORK:-$ROOT/work}"
mkdir -p "$WORK"
export SELFTEST_BITS="$BITS" SELFTEST_OUT="$WORK/selftest"

if [ -f "$BUILD_DIR/pari/PATCH_SHA256" ]; then
  echo "patch in this build: $(cat "$BUILD_DIR/pari/PATCH_SHA256")"
  echo "patch in repo:       $(sha256sum "$ROOT/patches/pari-2.19.1-ecpp-memory.patch" | cut -d' ' -f1)"
else
  echo "WARNING: $BUILD_DIR/pari/PATCH_SHA256 missing: this gp was not built by scripts/build.sh"
fi

cat > "$WORK/selftest.gp" <<'EOF'
bits = eval(getenv("SELFTEST_BITS"));
out = getenv("SELFTEST_OUT");
N = nextprime(2^bits);
t = getwalltime();
C = primecert(N);
ms = getwalltime() - t;
print("bits=", bits, " threads=", default(nbthreads), " steps=", #C, " wall_ms=", ms, " primecertisvalid=", primecertisvalid(C));
write(Str(out, "_cert.gp"), Str("C = ", C, ";"));
write(Str(out, "_N.txt"), N);
\q
EOF
rm -f "$WORK/selftest_cert.gp" "$WORK/selftest_N.txt"
"$GP" -q -D "parisizemax=8G" -D "threadsizemax=1G" -D "nbthreads=$THREADS" "$WORK/selftest.gp" 2>&1 | grep -v "increasing stack size"

if command -v python3 >/dev/null 2>&1; then
  python3 "$ROOT/tools/ecpp_verify.py" "$WORK/selftest_cert.gp" --n "$WORK/selftest_N.txt" --jobs 2 | grep -E "RESULT|Total time"
else
  echo "python3 not found: skipped the independent check"
fi
