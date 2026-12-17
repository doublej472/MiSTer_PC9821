# MPU response queue: a request byte or a 0xFC merged into one already owed.

- Status: **WORK**
- Theme: audio

`tools/formal/check_event_inv.py --proof mpu_req` and `--proof mpu_fc` fail by induction (traces in
`docs/dev/testing.md`, the `check_event_inv` entry). `rqd_pend` and `fc_pend` each hold one event.
A host request command (0xA0-0xAF, ACKed) in the cycle after a conductor request command
overwrites `rqd_byte`. A track data end or a conductor 0xFC while an earlier 0xFC waits
behind an ACK and a request byte is merged into it. NP2kai queues each through `setrecvdata`
at once (cbus/mpu98ii.c `reqmpucmdgroupd`, `tr_nextsearch`, `sendmpucond`). Neither trace has
been reached from the reset yet: the setup (play, a conductor request, held data bytes) is
deeper than the bounded run. **Done when:** a fail-first bench drives one of the two
coincidences, or a deeper bounded run shows it cannot be reached; then either the owed event
is queued (a count or a second flag) and the two proofs lose their xfail marks, or the
merge is recorded as unreachable.
