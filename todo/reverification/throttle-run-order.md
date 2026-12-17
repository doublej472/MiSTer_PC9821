# The throttle tier's loop count depends on what ran before it.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Started from a state saved after the pack load, the DEC/JNZ loop of
`tests/pc9821/throttle_guest.s` takes 16426-16451 CPU edges at speeds 1-13. In the sequential
gate (`tests/pc9821/run_throttle.sh`, one speed after another) it measures 8206 from speed 4 on,
and speeds 1-3 differ slightly from the snapshot runs. The suspect, not confirmed, is the z486
branch predictor (BTB and PHT) keeping its state across the per-run reset, so a later run starts
with the loop's branch already learned. **Done when:** the cause is shown (the predictor's state
at each run's start, or another carried state), and the gate either measures a machine just
after reset at every speed or states that it measures a warmed one, with its expected values
following that choice.
