#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Start the patched PARI/GP on the 17,637-digit number.
#
#   scripts/run.sh          interactive: loads gp/ecpp.gp, then type stage(58000)
#   scripts/run.sh auto     unattended: runs every stage in turn, resumes from the
#                           smallest checkpoint in work/, writes work/run_*.out.
#                           Start it inside tmux/screen or with nohup:
#                             nohup scripts/run.sh auto > /dev/null 2>&1 &
#
# Environment variables (all optional):
#   BUILD_DIR         where build.sh installed PARI (default: <repo>/build)
#   GP                path of the gp binary (default: $BUILD_DIR/pari/bin/gp)
#   ECPP_THREADS      PARI threads (default: all CPUs; see README for tuning)
#   ECPP_MEM_GB       main stack limit in GB (default: 80% of RAM, at least 8)
#   ECPP_THREAD_MEM   stack limit per thread (default: 1G)
#   PARI_ECPP_BATCH   candidate cards per ECPP round, patch default 4096
#   ECPP_STAGES       auto mode: comma separated stage targets
#   ECPP_N_FILE, ECPP_WORK   see gp/ecpp.gp

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
GP="${GP:-$BUILD_DIR/pari/bin/gp}"
MODE="${1:-interactive}"

if [ ! -x "$GP" ]; then
  echo "gp not found: $GP"
  echo "Run scripts/build.sh first (or set GP=/path/to/gp)."
  exit 1
fi

THREADS="${ECPP_THREADS:-$(nproc)}"
if [ -z "${ECPP_MEM_GB:-}" ]; then
  mem_kb="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
  ECPP_MEM_GB=$(( mem_kb * 8 / 10 / 1024 / 1024 ))
  [ "$ECPP_MEM_GB" -ge 8 ] || ECPP_MEM_GB=8
fi
THREAD_MEM="${ECPP_THREAD_MEM:-1G}"

export ECPP_ROOT="$ROOT"
export ECPP_WORK="${ECPP_WORK:-$ROOT/work}"
export PARI_ECPP_BATCH="${PARI_ECPP_BATCH:-4096}"
mkdir -p "$ECPP_WORK"

GP_OPTS=(-D "parisizemax=${ECPP_MEM_GB}G" -D "threadsizemax=$THREAD_MEM" -D "nbthreads=$THREADS")

case "$MODE" in
  interactive)
    echo "threads: $THREADS | main stack limit: ${ECPP_MEM_GB} GB | per-thread limit: $THREAD_MEM"
    exec "$GP" "${GP_OPTS[@]}" "$ROOT/gp/ecpp.gp"
    ;;
  auto)
    if [ -f "$ECPP_WORK/ECPP_full.gp" ]; then
      echo "work/ECPP_full.gp exists: the proof is complete. Verify it with"
      echo "  python3 tools/ecpp_verify.py work/ECPP_full.gp"
      exit 0
    fi
    resume=""
    for f in "$ECPP_WORK"/checkpoint_*.gp; do
      [ -e "$f" ] || continue
      b="${f##*/checkpoint_}"
      b="${b%.gp}"
      case "$b" in ''|*[!0-9]*) continue ;; esac
      if [ -z "$resume" ] || [ "$b" -lt "$resume" ]; then resume="$b"; fi
    done
    export ECPP_RESUME="$resume"
    out="$ECPP_WORK/run_$(date +%Y%m%d_%H%M%S).out"
    {
      echo "start: $(date '+%F %T') | threads: $THREADS | main stack limit: ${ECPP_MEM_GB} GB | resume from: ${resume:-none}"
    } | tee -a "$out"
    "$GP" -q "${GP_OPTS[@]}" "$ROOT/gp/ecpp.gp" "$ROOT/gp/auto.gp" < /dev/null >> "$out" 2>&1 || true
    echo "end:   $(date '+%F %T')" | tee -a "$out"
    if [ -f "$ECPP_WORK/ECPP_full.gp" ]; then
      echo "Proof complete. Verify it independently with"
      echo "  python3 tools/ecpp_verify.py work/ECPP_full.gp"
    elif grep -q "auto: all stages done" "$out"; then
      echo "The stage list is finished; the proof is not complete yet."
      echo "Run scripts/run.sh auto again (without ECPP_STAGES) to continue from the last checkpoint."
    else
      echo "Stopped early. Check $out and $ECPP_WORK/ecpp_log.txt, then run again to resume."
    fi
    ;;
  *)
    echo "usage: scripts/run.sh [interactive|auto]"
    exit 2
    ;;
esac
