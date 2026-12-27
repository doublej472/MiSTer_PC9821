# INTR falls late after a mask or a master withdraw: own vector, spurious 0x0F, or a held reply?

- Status: **WORK**
- Theme: interrupts

Two registers stand between the PIC and the CPU: the PIC's `int_out` and the INTA bridge's `cpu_intr`. The CPU
samples INTR at the instruction boundary (`src/z486/z486.sv`, `boundary_irq`), while the I/O bus readies the
CPU two cycles after the device strobe. So INTR can still be high at the boundary after the access that drops
the request:

- **Withdraw by a poll.** `late_oh` in `pc9821_pic.sv` answers such an INTA with the withdrawn line's own
  vector (`tb_pc9821_irq_poll_race`). The 8259A data sheet answers level 7 with no ISR bit; the Xe10 answers the
  own vector for a slave line (kit 13, below), running the handler for a request the poll already took.
- **Mask.** With IF = 1, an `OUT 02h` that masks a pending request can reach the next boundary with INTR still
  high; the INTA then finds nothing and the master answers 0x0F with no ISR bit. A slave mask adds two more
  registers. Measured on an earlier CPU with a z486 + PIC harness: 672 spurious 0x0F in 5081 deliveries on a
  tight `out 02h,F7 / out 02h,FF` loop; none with the reply held one cycle longer (master) or three (slave).

**References:** NP2kai applies the IMR at once (`io/pic.c`, `pic_o02`, `pic_irq`); MAME updates INT from the
IMR write. On the Xe10 a slave mask clears master IRR7 at once and STI delivers nothing
(`docs/probes/XE10T-XE10-AUDIT.TXT`, CASC, `n0f=0`). Every Xe10 row was taken with IF = 0. No title is known
to show either race.

**Capture:** `XE10R /IRACE` (`tools/hwprobe/xe10t/sec_irace.inc`; kit `mkauto.py --irace`, run sheet in
`tools/hwprobe/xe10t/README.md` "IRACE"). With IF = 1 it counts, per loop shape, events ended by the poll,
the own vector with the request still there or already gone, and 0x0F / 0x17 with no ISR bit: IDE IRQ9 and
keyboard IR1 withdrawn by their poll (`WDS`, `WDM`), the same lines masked by `OUT 0Ah` / `OUT 02h` (`MKS`,
`MKM`), never-withdrawn and nothing-raised controls.

**Decision by `IRACE.verdict`:** `OWN-VECTOR` keeps `late_oh`; `SPURIOUS` replaces it with level 7 and no ISR
bit; `NO-RACE` (neither answer) means INTR must fall with the request, by holding the I/O reply until INTR has
settled, which adds guest-visible I/O time and goes to `docs/dev/trade-candidates.md`. The MKS/MKM verdicts
decide the mask case the same way.

**Kit 13 (steps 5, 6; `docs/probes/KIT13-XE10-IRACE1.TXT`, `IRACE2.TXT`):** settles the slave withdraw only.

- **WDS, slave IRQ9 withdrawn by the 0x064E poll:** of 4096 events per boot, the own vector after the poll took
  the request (`late`) 676 and 619 times, the master's 0x0F with no ISR bit 7 and 2 times, the own vector with
  the request still there 8 and 5. The late entries land mostly at the boundary right after the `in` (`ipl=1:`),
  some up to nine one-byte instructions later (offsets 4, 7, 10). CTS control: every event at its own vector.
  So the answer is the own vector, as `late_oh` gives; `tb_pc9821_irq_poll_race` now asserts a late own vector
  on the slave lines. The rare 0x0F (9 in 2590 race events) is not modelled.
- **MKS, WDM, CTM, MKM, NIL did not run:** the section's 20 s watchdog (`WD_20S`) ran out at `ROW IRACE MKS_K`
  (`WATCHDOG IRACE elapsed=6171907`), since each IDENTIFY trial takes about 2.4 ms on the Xe10. The decoder
  says `CONTROL-FAILED` only because the NIL rows are missing.
- **The core run** (`docs/probes/core/KIT13-CORE-9511e55a0-s3-IRACE1.TXT`) races nothing: every IDENTIFY
  ends within 64 alternate-status reads (`early=512`), and the keyboard families time out (`kdead=1`).

**Kit 14:** `/IRACE` with the WDS and CTS families left out (or a budget that fits them), so MKS, WDM, CTM, MKM
and NIL run on the Xe10; the core needs an IDENTIFY that stays busy and a keyboard that answers in `ir_kprime`.

**Kit 14 step 4** (`docs/probes/KIT14-XE10-IRACE5.TXT`; core `docs/probes/core/KIT14-CORE-beca58581-s1-IRACE5.TXT`):

- **MKS, slave IRQ9 masked by `OUT 0Ah`** (`:27-41`): all 64 events per spacing K0-K64 at the own vector,
  s0f = s17 = 0, `late=0`: no entry after the masking OUT, so the slave mask race gives no spurious vector and no
  late entry on the Xe10. The requests land about five instructions after the unmask (K0-K2 only in the settle,
  K4 at offset 9, K8 mostly at 8). The core reads `early=64`: every entry one instruction after the unmask
  (offsets 4 and 5), and no spurious vector either. The verdict for the slave mask: no race on either side.
- **WDM, CTM, MKM** (`:47-85`): `to=160` on both machines (the keyboard did not answer `ir_kprime`), so the
  master withdraw and master mask are still unmeasured. NIL ran (`:43`, `:45`).

**Kit 15 step 3, measured** (`docs/probes/KIT15-XE10-IRACE6.TXT:27-73`; core
`docs/probes/core/KIT15-CORE-ef429141d-s10-IRACE6.TXT`), VSYNC IR2 on the master:

- **WDV, withdrawn by a 0x64 write:** `late=0 s0f=0` on both machines at every K; the CTV control enters 64 of 64.
  The master withdraw gives no late or spurious entry.
- **MKV, masked by `OUT 02h`:** all 64 at the own vector, `late=0 s0f=0` on both. No master mask race.
- Entry offsets differ: the Xe10 takes an unmasked request about two instructions after the unmasking `out`
  (offset 5), the core at once (offset 3); after a WDV withdraw the Xe10 mostly enters at offset 0, the core
  often at 2. Following it adds interrupt latency, so it is not modelled.

So every row is measured: slave withdraw gives the own vector (`late_oh`), master withdraw and both masks give no
race. The slave window's length is `todo/reverification/pic-late-ack-window.md`.

**Done when:** `tb_pc9821_irq_poll_race` has a master mask loop and a master withdraw loop asserting no late
and no spurious entry (the core already matches, so the rows pin it).
