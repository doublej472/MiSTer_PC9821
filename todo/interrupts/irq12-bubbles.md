# IRQ12: back-to-back bubbles against WD_FILTER.

- Status: **WORK**
- Theme: interrupts

The slave's
`WD_FILTER` (`pc9821_interrupts.sv:78`, `.WD_FILTER(8'h10)`) withdraws a latched IRQ12 once the
line has been low for two cycles
(`pc9821_pic.sv:83` `ir_fall_held = ~ir_in & ~ir_prev & ir_prev2`), and the line is IRQ12 =
`pc9821_irq_share`'s `irq = (irq_a | irq_b) & ~bubble` (OPNA on `irq_a`, pcm86 on `irq_b`;
`pc9821_system.sv:1036` `pc9821_irq_share int5_share (`). A share bubble is one cycle
(`bubble <= hidden`), so one bubble never withdraws (`tb_pc9821_irq_share_race` BOUNDARY d=1
passes, d=2 withdraws). Two bubbles in consecutive cycles do. Reachable: pcm86 drops its own
`irq` for one cycle when a new event meets a held line
(`pc9821_pcm86.sv:275` `irq_bubble <= irq_set && irq_line_q`). If the OPNA line rises in exactly
that cycle t (pcm86 high at t-1, low at t, high at t+1; OPNA high from t): `a_event(t)` with
`b_q(t)=1` gives `hidden(t)` and `bubble(t+1)`; at t+1 pcm86's rise is `b_event` with `a_q=1`,
so `hidden(t+1)` and `bubble(t+2)`. The line is low in t+1 and t+2, the filter withdraws the
pending IRQ12 and the next rise re-sets it, so an INTA in the gap reads the slave's spurious
0x17 (master 0x0F), the window `tb_pc9821_irq_share_race` closed for one bubble. Any other
adjacency needs a producer low for one cycle with no bubble of its own; the OPNA line is
`~op_irq_n` (`pc9821_opna.sv:1355` `assign irq = ~op_irq_n;`), a level with no deliberate dip,
and its flag-clear/re-set spacing is not shown to be at least two cycles (open). The reference
has no such gap: a second event only sets the IRR bit (NP2kai
`io/pic.c:262` `pi[1].irr |= bit;`; events come from `sound/opntimer.c:99,138` and
`sound/pcm86c.c:157` `pic_setirq`). Affected: any title that runs 86-PCM buffer interrupts
(IRQ12 paced) with an OPNA timer interrupt while a pcm86 request is unserved; none known by
title, and the coincidence is a single-cycle window, so rare. No hardware capture bears on this
(a cycle-level artefact of our bubble scheme, not a measured behaviour), so no Xe10 test. **Done
when:** `tb_pc9821_irq_share_race` gains a case: ub high and the request latched and acked as in
the existing loop, then `ub` low for one cycle with `ua` rising in that same cycle (also the two
neighbouring offsets), then the INTA at every offset 0..23: it fails first (vector 0x17 or 0x0F,
or `dbg_irr[7]` dropping) and passes with the share changed so a hidden event while `bubble` is
already set adds no second low cycle (`bubble <= hidden & ~bubble`: the single low's rise serves
both events; re-run `check_seq_equiv`/lint, and the existing d=1/d=2 boundary and withdraw cases
stay). Expected values: every INTA answers 0x14, a lasting fall still withdraws (the same
sources as the existing bench: NP2kai `io/pic.c:262`, `docs/probes/XE10T-XE10-AUDIT.TXT`
CASC_DEV). A guard assertion in the share's `translate_off` block may state that the shared line
is never low for two cycles in a row unless both inputs fell. The root is in the share itself:
`src/pc9821/interrupts/pc9821_irq_share.sv` computes `hidden` from the raw source registers,
ungated by `bubble`, so a source's return from its own one-cycle re-poke dip counts as a second
hidden event (the line reads 1, 0, 0, 1); a bubble must never follow a bubble.
