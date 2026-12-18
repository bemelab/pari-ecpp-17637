\\ Batch driver, loaded after ecpp.gp by "scripts/run.sh auto".
\\ Runs the stages one after the other and saves a checkpoint after each.
\\
\\ Environment variables:
\\   ECPP_RESUME  bits B of the checkpoint to reload first (set by run.sh from
\\                the smallest checkpoint_B.gp in the work folder)
\\   ECPP_STAGES  comma separated stage targets, e.g. "58000,57500,0"
\\                (default: 500-bit steps from 58000 down to 30000, then 1000-bit
\\                steps down to 1000, then 0 = finish the proof)
{
  my(R = getenv("ECPP_RESUME"), S = getenv("ECPP_STAGES"), L);
  if(type(R) == "t_STR" && R != "", resume(eval(R)));
  L = if(type(S) == "t_STR" && S != "",
        eval(Str("[", S, "]")),
        concat([vector(57, i, 58500 - 500*i), vector(29, i, 30000 - 1000*i), [0]]));
  foreach(L, b,
    if(b > 0 && b >= lastbits(), next);
    stage(b));
  print("auto: all stages done");
}
\q
