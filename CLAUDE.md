# Project context for Claude Code

This repository proves, with PARI/GP's ECPP, that the 17,637-digit probable
prime in `data/N_17637.txt` is prime. Read `README.md` first: it has the
requirements, the commands, the tuning variables and the status of the run.

## What the project is

- `patches/pari-2.19.1-ecpp-memory.patch` makes PARI 2.19.1's `primecert` usable
  on this 58,587-bit number (unpatched, it overflows the stack in the first
  ECPP step). Only `src/basemath/ecpp.c` changes.
- `scripts/build.sh` builds the patched PARI into `build/`, `scripts/run.sh`
  runs the proof in stages, `scripts/selftest.sh` checks a build,
  `tools/ecpp_verify.py` checks certificates without PARI.
- The proof is a chain of about 2,000 ECPP links. Stages write
  `work/checkpoint_<bits>.gp`; the last stage writes `work/ECPP_full.gp`.
  `work/` and `build/` are not in git.

## Setting up a machine (when the user asks you to set it up or run it)

Go step by step and report each result briefly.

1. Identify the machine: OS, physical cores and logical processors, RAM, free
   disk. On Windows the scripts need WSL 2 (not tested here); if it is missing,
   stop and tell the user.
2. Check `gcc make patch curl python3` and the GMP headers. If something is
   missing, say what you would install and wait for the user's approval.
3. Run `scripts/build.sh`. A SHA-256 mismatch means: stop.
4. Find the best thread count. Run `ECPP_THREADS=<n> scripts/selftest.sh 3000`
   for about half the logical processors, all of them and twice as many, and
   show the wall times as a table. PARI parallelizes only part of ECPP, so more
   threads are not always faster.
5. Show the user the settings you chose (`ECPP_THREADS`, `ECPP_MEM_GB`), then
   start `scripts/run.sh auto` inside `tmux`/`screen` or with `nohup`, so it
   survives a closed terminal.
6. Watch `work/ecpp_log.txt` (a `[ step | bits ]` line per ECPP step). On an
   error or a stack overflow, stop and report it; do not restart in a loop.

To continue a run from another machine, the user copies its
`checkpoint_<bits>.gp` into `work/`; `run.sh auto` resumes from the smallest
checkpoint it finds.

## Rules

- Never delete files in `work/`: they hold days of computation.
- A certificate proves nothing by itself. N counts as proven only when
  `primecertisvalid` returns 1 **and** `python3 tools/ecpp_verify.py
  work/ECPP_full.gp` prints `RESULT: VALID`. A checkpoint is a partial chain.
  Report results in exactly those terms.
- Do not edit the patch, `gp/` or `scripts/` to make a failing run pass. If
  something fails, report the error text first.
- Do not commit or push unless the user asks. Do not install packages or
  download anything other than what `scripts/build.sh` fetches without the
  user's approval.
- GPUs are not used by PARI; do not spend time on them.
- Everything in this repository is in English: code, comments, documents and
  commit messages. Keep it free of local paths, host names and personal names.
