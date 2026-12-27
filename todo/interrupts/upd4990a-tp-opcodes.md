# uPD4990A serial opcodes 4-E: IRQ15 follows the chip's TP output.

- Status: **VERIFIED (HW)**
- Theme: interrupts

Kit 14's OP rows (`docs/probes/KIT14-XE10-CALS2.TXT:214-242`) send each serial opcode after a set, with
0x128 = 80 and IR7 masked, and count the sampled falls of IRQ15 in 100 ms. Opcode 4 gives 6 (64 Hz),
5 gives 26 (256 Hz), 6 gives 197 and 7 gives 396 (2048 and 4096 Hz, undersampled), 8-B give none (the 1, 10,
30 and 60 s interval modes), C-E give 6 or 7. The uPD4990A data sheet names these TP settings; NP2kai and MAME
model no TP line. The core runs IRQ15 from its own 64 Hz divider whatever the opcode (`pc9821_calendar.sv`):
falls 5-7 for every row (`docs/probes/core/KIT14-CORE-beca58581-s1-CALS2.TXT`).

**Kit 15 step 7** (`docs/probes/KIT15-XE10-CALS3.TXT:40-60`; the core counts 64 Hz in every row):

- **TP with 0x128 rates** (`:40-46`, falls in 100 ms at 80/81/83): opcode 4 6/3/2, 5 23/12/6, 6 199/98/50,
  7 396/198/98. Rates 81 and 83 divide the selected TP by 2 and 4.
- **Intervals** (`:48-54`): opcode 8 gives a short pulse every second (about 307270 ticks); 9-B no pulse in 2.5 s.
- **Interval reset and run** (`:56-60`): C gives one pulse at about 2.2 s, D keeps the 1 s pulses, E none.

So the rule is: IRQ15's divider input is the TP opcodes 4-7 select (64, 256, 2048, 4096 Hz), divided by the 0x128
rate. The intervals are measured for opcode 8 only.

Affected: a program that sets TP for its own timing; none known.

**Done when:** the TP select (opcodes 4-7 at least) drives the IRQ15 divider with a fail-first row in
`tb_pc9821_calendar_xe10`, or the item is closed as not worth the logic.
