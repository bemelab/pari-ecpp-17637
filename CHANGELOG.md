# Changelog

## [Unreleased]

## [0.1.1] - 2026-12-18

- `CLAUDE.md`: project context and a setup procedure for Claude Code on a new
  machine.

## [0.1.0] - 2026-12-18

Initial version.

- Patch for PARI/GP 2.19.1: cap on the candidate batch size and garbage
  collection in the ECPP down-run.
- `scripts/build.sh`, `scripts/run.sh`, `scripts/selftest.sh`.
- `gp/ecpp.gp` (staged proof with checkpoints) and `gp/auto.gp` (unattended
  driver that resumes from the last checkpoint).
- `tools/ecpp_verify.py`: independent certificate verifier.
