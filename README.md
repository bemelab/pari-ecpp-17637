# pari-ecpp-17637

Tools to prove with PARI/GP's ECPP that a 17,637-digit probable prime is prime,
on a many-core machine, in checkpointed stages.

The number is in [`data/N_17637.txt`](data/N_17637.txt): 17,637 decimal digits
(58,587 bits), a probable prime (Fermat base 3 and PARI `ispseudoprime`), with no
prime factor below 10^5. SHA-256 of the decimal digits alone (no line ending):
`ab73967b30757b9af1159be5ca08948b4e8b15ec78cacc2e2d36e5465836651c`.

This repository contains:

- a small **patch for PARI 2.19.1** (`patches/`) that keeps `primecert` from
  running out of stack on numbers of this size,
- scripts that **build** the patched PARI, **run** the proof in resumable
  stages and **self-test** the build,
- an **independent verifier** (`tools/ecpp_verify.py`, plain Python, no PARI) for
  the certificates PARI produces.

![Workflow: build the patched PARI, run the proof in checkpointed stages, verify the certificate in two independent ways](docs/images/proof-workflow.svg)

## Status

- **Unpatched PARI 2.19.1 does not finish on this number.** With a 12 GB stack
  limit, `primecert(N, 0, 58000)` ran out of stack ("the PARI stack overflows")
  inside the first ECPP step, after about 70 minutes.
- **The patched build keeps its memory flat.** In the first stage on this
  number the main stack stayed at its initial 8.2 GB for the whole run (16 hours
  at the time of writing, 2026-12-18) and the chain advanced from 58,587 to
  58,228 bits. That stage had not finished when this was written, so the patch
  has **not yet been run to the end** on the full number.
- **No proof exists yet.** Nothing here claims that N is prime. A certificate
  counts only after `primecertisvalid` returns 1 **and** `tools/ecpp_verify.py`
  prints `RESULT: VALID`.

## Requirements

- Linux (or Windows with WSL 2, see below), x86-64, many cores, RAM: the main
  stack of a stage peaked at about 8 GB in our runs; 32 GB or more is comfortable.
- `gcc`, `make`, `patch`, `tar`, `curl` and the GMP headers. Debian/Ubuntu:
  `sudo apt-get install build-essential libgmp-dev curl patch`
- Python 3.8+ for the verifier; `pip install gmpy2` makes it much faster
  (optional).
- GPUs are not used: PARI's ECPP runs on the CPU only.

## Quick start

```sh
git clone <this repository> pari-ecpp-17637
cd pari-ecpp-17637
scripts/build.sh          # downloads PARI 2.19.1, checks its SHA-256, patches, builds (minutes; about a minute with many cores)
scripts/selftest.sh       # proves a 2000-bit prime, checks it twice
scripts/run.sh auto       # unattended: all stages, resumes after an interruption
```

`run.sh auto` writes `work/checkpoint_<bits>.gp` after each stage and
`work/ECPP_full.gp` at the end. Run inside `tmux`/`screen`, or

```sh
nohup scripts/run.sh auto > /dev/null 2>&1 &
```

Progress: `tail -f work/ecpp_log.txt` (one `[ step | bits ]` line per ECPP step,
dots are probable-prime tests of candidate `q`). If the run is interrupted,
start `scripts/run.sh auto` again: it reloads the smallest checkpoint in `work/`
and continues. Work done after the last checkpoint is lost; a stage target of
500 bits (the default near the top of the chain) bounds the loss.

To continue a run started elsewhere, copy its `checkpoint_<bits>.gp` file into
`work/`: the format is the same.

### Interactive use

```sh
scripts/run.sh            # loads gp/ecpp.gp and gives a gp prompt
? stage(58000)            # prove down to 58,000 bits, save checkpoint_58000.gp
? stage(57500)
? resume(57500)           # after a restart: reload a checkpoint ...
? stage(57000)            # ... and continue with a smaller target
? stage(0)                # last stage: finish the proof, save ECPP_full.gp
? verify_full()
```

A stage target must be below the size the chain has reached, otherwise `stage()`
stops with an error that says so. After `resume()`, do not read `ecpp.gp` again:
that resets the chain.

## Verifying a certificate

```sh
python3 tools/ecpp_verify.py work/ECPP_full.gp                 # complete proof
python3 tools/ecpp_verify.py work/checkpoint_58000.gp --jobs 4 # partial chain
```

The verifier checks every link with its own integer arithmetic: `t^2 < 4N`,
`s | N+1-t`, `q > (N^(1/4)+1)^2`, `q * (s * P) = O` and `s * P != O` on the curve,
the chain `q_i = N_{i+1}`, that the first number is `data/N_17637.txt` and that
the last number is a prime below 2^64. Results: `RESULT: VALID`,
`RESULT: PARTIAL CHAIN VALID` (a checkpoint: not a proof) or `RESULT: INVALID`.
The same text is written to `<certificate>_verification.txt`.

It was tested on valid and partial certificates and on 16 deliberately damaged
copies (changed `t`, `s`, `a`, `x`, `y`; swapped or deleted links; broken chain;
wrong N; truncated or garbled file). All were classified correctly. Without
gmpy2 a link of the full 58,587-bit size takes roughly an hour (estimated from
timings at 16,000 bits), and a full certificate holds on the order of 2,000
links: use many `--jobs`, and install gmpy2.

## Tuning for many cores

PARI parallelizes only some parts of ECPP (square roots, probable-prime tests,
the final curve computations); the search through discriminants is sequential.
More threads therefore help less than linearly, and clock speed matters as
much as core count. On a 6-core/12-thread machine, 6 and 12 threads were within
7% of each other on a 4000-bit proof. We have not measured a many-core machine.
Find the best setting with the self-test:

```sh
for t in 6 12 24 48; do ECPP_THREADS=$t scripts/selftest.sh 3000; done
```

| Variable | Default | Meaning |
|---|---|---|
| `ECPP_THREADS` | all CPUs | PARI threads (`nbthreads`) |
| `ECPP_MEM_GB` | 80% of RAM | main stack limit (`parisizemax`), reserved, not used up front |
| `ECPP_THREAD_MEM` | `1G` | stack limit per thread (`threadsizemax`) |
| `PARI_ECPP_BATCH` | `4096` | candidate cards per ECPP round (the patch); `0` = original PARI rule |
| `ECPP_STAGES` | built in | auto mode: comma separated stage targets |
| `BUILD_DIR`, `GP` | `build/`, `build/pari/bin/gp` | where the patched PARI lives |
| `ECPP_WORK` | `work/` | checkpoints and logs |

## The patch

`patches/pari-2.19.1-ecpp-memory.patch` changes only `src/basemath/ecpp.c`:

- Above 10,000 bits PARI collects as many candidate group orders per round as
  the number has bits (58,586 here) before it factors any of them. The patch
  caps this at `PARI_ECPP_BATCH` (default 4096; the environment variable is read
  by PARI itself).
- `N_downrun` never freed its temporary results until the whole recursion
  returned. The patch collects garbage every 256 MB in the candidate loop, at
  the start of each round and before descending to the next step, keeping only
  the square roots, the candidates found so far and the candidate list.

The patch does not change which curves PARI tries in a correct run; it changes
how many candidates are collected per round and when memory is freed, so the
chain PARI finds can differ from an unpatched run on numbers where the cap
matters. Every certificate is checked afterwards, so a wrong patch can only
make a run fail, not produce a false proof.

## Measurements

| Test | Result |
|---|---|
| 2000-bit and 4000-bit prime, patched vs unpatched | identical certificates (90 and 143 steps) |
| 16,000-bit number, stage to 15,800 bits, 12 threads | 6 steps, 231 bits; 987 s with cap 4096, 1046 s with the original rule; identical certificates; main stack at most 4 GB |
| same 16,000-bit certificate | `ecpp_verify.py`: 6 of 6 links valid; `RESULT: PARTIAL CHAIN VALID` |
| 58,587-bit N, first stage | see Status |

Total run time for the whole proof is unknown. A rough extrapolation from the
first stage points to a few weeks on a 6-core/12-thread workstation. It is not a
measurement.

## Windows

Native Windows PARI builds do not include the patch. Use WSL 2: install it
(`wsl --install`), clone the repository inside the Linux file system (not under
`/mnt/c`, which is slow), and run the same scripts. WSL 2 limits the VM to half
the RAM by default; raise `memory=` in `%UserProfile%\.wslconfig` for long runs.
WSL 2 was not tested for this repository (the development machine used WSL 1,
which also works).

## Layout

```
CLAUDE.md          context and setup procedure for Claude Code
data/N_17637.txt   the number (LF line ending)
patches/           the PARI patch
gp/ecpp.gp         stage(), resume(), verify_full() ; gp/auto.gp  batch driver
scripts/           build.sh, run.sh, selftest.sh
tools/             ecpp_verify.py
work/              checkpoints, certificate, logs (created at run time, not in git)
build/             patched PARI (created by build.sh, not in git)
```

## License

GPL-2.0-or-later, see [LICENSE](LICENSE). The patch is a derivative of PARI/GP,
which is distributed under the GNU General Public License version 2 or later;
the other files in this repository use the same license.
