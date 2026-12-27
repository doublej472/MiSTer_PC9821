# MPU response queue: a request byte or a 0xFC can merge into one already owed.

- Status: **WORK**
- Theme: audio

`rqd_pend` and `fc_pend` in `pc9821_mpu.sv` each hold one event. Two traces lose one (`docs/dev/testing.md`,
`check_event_inv`):

- a host request command (0xA0-0xAF) in the cycle after a conductor request command overwrites `rqd_byte`;
- a track's data end, or a conductor 0xFC, is merged into a 0xFC still waiting behind an ACK and a request
  byte.

NP2kai queues each at once (`cbus/mpu98ii.c`, `setrecvdata`). The proofs `mpu_req` and `mpu_fc` fail by
induction. Neither trace has been reached from reset; the setup is deeper than the bounded run.

**Done when:** a fail-first bench drives one of them and the owed event is queued, so that both proofs lose
their xfail marks; or a deeper bounded run shows they cannot be reached, and that is recorded.
