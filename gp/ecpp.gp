\\ ECPP driver for a 17,637-digit probable prime (PARI/GP 2.17+, tested with the
\\ patched 2.19.1 pthread build). Loading this file starts no long computation.
\\
\\ Environment variables (all optional, set by scripts/run.sh):
\\   ECPP_ROOT    repository root (default: current directory)
\\   ECPP_WORK    directory for checkpoints and logs (default: $ECPP_ROOT/work)
\\   ECPP_N_FILE  file with the number to prove (default: data/N_17637.txt; any
\\                other file is accepted without the 17,637-digit check, which
\\                is how scripts/selftest.sh tests the workflow on small numbers)
\\
\\ Memory: parisizemax must NOT be set in this file (inside read() it silently
\\ aborts the rest of the file). scripts/run.sh passes it with -D; if you start
\\ gp by hand, type  default(parisizemax, 64000000000)  as a separate command.
\\
\\ Commands:  stage(B)    prove down to B bits, then save checkpoint_B.gp
\\            stage(0)    finish the proof, then save ECPP_full.gp
\\            resume(B)   reload checkpoint_B.gp after a restart
\\            verify_full()  reload ECPP_full.gp and run primecertisvalid

ROOT = getenv("ECPP_ROOT");
if(type(ROOT) != "t_STR", ROOT = ".");
{
  my(v = Vecsmall(ROOT));
  if(v[#v] != 47, ROOT = Str(ROOT, "/"));
}
WORK = getenv("ECPP_WORK");
if(type(WORK) != "t_STR", WORK = Str(ROOT, "work"));
{
  my(v = Vecsmall(WORK));
  if(v[#v] != 47, WORK = Str(WORK, "/"));
}

default(logfile, Str(WORK, "ecpp_log.txt"));
default(log, 1);
default(output, 0);
\\ Progress: one "[ step | bits ]" line per ECPP step, also written to the log.
setdebug("isprime", 2);

NFILE = getenv("ECPP_N_FILE");
EXPECT_DIGITS = 0;
if(type(NFILE) != "t_STR", NFILE = Str(ROOT, "data/N_17637.txt"); EXPECT_DIGITS = 17637);
N = read(NFILE);
if(type(N) != "t_INT" || N < 3, error("Cannot read an integer from ", NFILE));
if(EXPECT_DIGITS && #digits(N) != EXPECT_DIGITS, error("Wrong digit count in ", NFILE));
C = N;

print("PARI version: ", version(), " | threads: ", default(nbthreads), " | PARI_ECPP_BATCH: ", getenv("PARI_ECPP_BATCH"));
print("Number file: ", NFILE);
print("Work folder: ", WORK);
print("Decimal digits: ", #digits(N));
print("Bits: ", logint(N, 2) + 1);
if(default(parisizemax) < 10^9, print("WARNING: memory limit not set. Type default(parisizemax, 64000000000) before stage()."));
print("Start: stage(58000). Resume after a restart: resume(B), then stage(smaller B).");

\\ Stop with an error unless C is the input integer or a certificate for it.
checkC() = {
  if(type(C) == "t_INT",
    if(C != N, error("C is not the input integer")),
    if(type(C) != "t_VEC" || C[1][1] != N, error("Certificate does not belong to the input integer")));
};

\\ Bit size of the number the current chain C still has to prove.
lastbits() = {
  my(L);
  if(type(C) == "t_INT", return(logint(C, 2) + 1));
  L = C[#C];
  logint((L[1] + 1 - L[2]) / L[3], 2) + 1;
};

\\ Each completed stage writes its own reloadable GP file into WORK.
stage(b) = {
  my(t0, D, f, filename, cur);
  if(default(parisizemax) < 10^9, error("Memory limit not set: type default(parisizemax, 64000000000) first"));
  checkC();
  cur = lastbits();
  if(b > 0 && b >= cur, error(Str("Target ", b, " bits is not below the remaining size ", cur, " bits; choose a smaller target")));
  t0 = getwalltime();
  print("Starting ECPP target bits: ", b, " | remaining: ", cur, " bits | UNIX time ms: ", t0);
  D = if(b == 0, primecert(C), primecert(C, 0, b));
  if(D == 0, error("primecert returned 0; no certificate saved for this stage"));
  if(type(D) != "t_VEC" || D[1][1] != N, error("Unexpected certificate or wrong starting integer"));
  filename = if(b == 0, "ECPP_full.gp", Str("checkpoint_", b, ".gp"));
  f = fileopen(Str(WORK, filename), "w");
  filewrite(f, Str("C = ", D, ";"));
  fileclose(f);
  C = D;
  print("Saved ", filename, " | steps: ", #C, " | remaining: ", lastbits(), " bits | wall ms: ", getwalltime() - t0);
  if(b == 0, print("primecertisvalid: ", primecertisvalid(C)));
};

\\ Reload a completed stage: resume(58000) reads checkpoint_58000.gp,
\\ resume(0) reads ECPP_full.gp.
resume(b) = {
  my(filename = if(b == 0, "ECPP_full.gp", Str("checkpoint_", b, ".gp")));
  read(Str(WORK, filename));
  checkC();
  print("Loaded ", filename, " | steps: ", #C, " | remaining: ", lastbits(), " bits");
};

\\ Final check; reload and verify the full proof.
verify_full() = {
  my(t0 = getwalltime());
  read(Str(WORK, "ECPP_full.gp"));
  checkC();
  print("primecertisvalid: ", primecertisvalid(C));
  print("Verification wall ms: ", getwalltime() - t0);
};
