# Bus mouse: the counter read rules rest on NP2kai and MAME.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Kit 15's attended `/MOUSEK` is the first capture with the mouse moved; before it the captured 0x7FD9 reads are idle and the as-found 0x7FDD
(18) matches the core. With port C selecting the live X count's low nibble, the idle reads drift between boots:
E0, E1, EE and EF (`docs/probes/XAUTO-XE10-CFG0.TXT:21`, `docs/probes/KIT13-XE10-CFG0.TXT:21`,
`docs/probes/XE10CFG-XE10-CFG0.TXT:21`, `docs/probes/KIT1-XE10-CFG0.TXT:21`), so kit 13's E1 -> EF between CFG0
and CFG1 is a count of +1 then -1, not a failed restore. `pc9821_mouse.sv` follows NP2kai's `io/mouseif.c`:

- the latch clamps to +127/-128;
- for four reads after a latch the count is clamped, which NP2kai itself calls a guard;
- with port C bit 7 clear, a read returns the low byte of the live count, which wraps;
- a latch clears the count but keeps the newest packet.

The middle button on port A bit 6 is MAME's; NP2kai holds the bit high. The NEC Technical Data Book (1993)
says only that bit 7 rising copies the count to the read buffer, clears it and restarts counting. Affected:
every mouse title; a fast flick, or a read without the latch, may explain the "pointer jumps" entries of the
compatibility list.

**Xe10 test** (attended): a section `/MOUSEK` in XE10M, IRQ13 masked, 0x7FDF and 0xBFDB restored; on the core
driven by `tools/mister/zclick.py --move-only`, which needs a middle-button option and one large move.

- IDLE: latch, read the X and Y nibbles, 20 times 50 ms apart.
- NOLATCH: bit 7 clear, the four nibbles 64 times 1 ms apart during a slow move right.
- SAT: latches 500 ms apart during a fast flick.
- GUARD: one latch in motion, then the same axis read 8 times.
- CLEAR: two latches 1 ms apart with the mouse still.
- BTN: port A's high nibble with each button held 2 s.
- STRAP: 0x7FDD under mode words 93 and 92.

**Kit 15** (`docs/probes/KIT15-XE10-ATT-MOUSEK.TXT`; each sample is XL XH YL YH). The windows were short:
IDLE 1 s, NOLATCH 64 ms after a 300 ms wait, SAT 4 s, GUARD 300 ms, each started by the key with no countdown.

- IDLE (`:27`) is usable: the first latch returns the count since boot, X CB and Y 97, in range; the next 19
  latches 50 ms apart read 0 but one X FF. A latch clears the count, as in the core.
- NOLATCH (`:29`) is usable: with bit 7 clear X climbs 59 -> 75 and Y 01 -> 02 over 64 reads. A read returns
  the live count and does not clear it, as in the core. It never passed 7F, so the wrap is not tested.
- SAT (`:31`) is not conclusive: X 72 57 56 5E 40 8D 5E 92 and Y 07 CB 63 B2 DC 01 F3 17, no 7F or 80
  among 16 latches of fast flicks. That leans to a latch that wraps, not one that clamps, but the motion in each
  500 ms is unknown, so the clamp stays NP2kai's.
- GUARD (`:33`) is usable but cannot test the guard: the latch reads X 44, then X reads 0 eight times with bit
  7 clear, as the core gives; the four-read clamp only shows with a live count past 8 bits.

The re-run (`tools/hwprobe/xe10kit15`, `RUNMOUSE`): a 3 s countdown and `MOVE NOW` per state, windows of 1.5 to
4 s, and a state that saw no count runs again. SATR and SATL add the clamp test: a latch, one long fast stroke
with the live X byte summed every 1 ms, then a latch. A sum past 127 with a latch of 7F (or 80) is the clamp;
the sum's low byte is a wrap. BTN, CLEAR and STRAP are still not in any kit.

**Done when:** both captures are committed and the core follows them with fail-first `tb_pc9821_mouse` rows.
