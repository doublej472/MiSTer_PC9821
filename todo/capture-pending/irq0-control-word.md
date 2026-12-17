# IRQ0 and a channel-0 control word with the request pending.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The
master PIC is built with `.WD_UNMASKED(8'hC3)` (`src/pc9821/interrupts/pc9821_interrupts.sv`,
the `master` instance); `pc9821_pic.sv` computes
`ir_wd_eff = ir_wd_fall & ((WD_MASK & imr) | WD_UNMASKED)` and ORs it into `ir_clr_all`, so a
latched IRQ0 is withdrawn on every falling edge of PIT OUT0, masked or not. The fall-driven
loss is measured both ways: masked in `docs/probes/IRQWD.TXT` (2826 falls, 2826 rises, mode 3)
and unmasked with IF = 0 in `docs/probes/XE10T-XE10-AUDIT.TXT:147`
`IRQ0WD_U first=1 samples=98048 ones=49125 rises=30 falls=30`, with the IRQ0SLOW rows (`:152-153`
`n=76` of 150 periods at 1.6P and 1.8P) showing the request lost at the fall;
`tb_pc9821_pit_irq_reprogram` asserts both. Open: what a channel-0 control word does to a
pending request. Section PITCH0 (`tools/hwprobe/irqwd/irqwd.s`, `sec_pitch0`) sends only the
LATCH command (`mov al, 0x00 / out dx, 0x77`), so its row
`PITCH0 IRR before ch0-write after = 01 01` shows only that a latch command does not clear the
IRR, against NP2kai, which clears IRR0 on any channel-0 write to 0x77 including a latch
(`io/pit.c:470-471`, `pit_o77`) and on a completed count load (`io/pit.c:378`, `pit_o71`).
`tb_pc9821_pit_irq_reprogram` pins a mode-0 control word clearing an unmasked request (a
fail-first bench; the masked-only withdraw left a phantom IRQ0 that looped Might and Magic
III's timer tick, BIOS INT 1Ch AH=03h then `out 77h,20h` / `out 71h,80h`, commit `cb736fd7e`);
the core clears it through the mode-0 OUT fall, NP2kai through the write. Affected: any timer
handler that re-arms the PIT inside its tick (Might and Magic III). **Xe10 test:** extend
`tools/hwprobe/irqwd/irqwd.s` with a section `IRQ0U` (same binary on the Xe10 and the core, after
PITCH0; a VERDICT row and a decoder case in `irqwd_decode.py`, new capture
`docs/probes/IRQWD2.TXT`, the core's run under `docs/probes/core/`). Run with IF = 0 and the
master IMR bit 0 CLEAR (read the IRR with `pic_irr_m`, OCW3 0x0A). Always restore the saved IMR (bit 0 set as found, 7D) and channel 0 BEFORE `sti`: the as-found mode
with the BIOS's reload value, not the latched current count `sec_irq0` writes back (the 8253 cannot
read the reload value back; `irqwd.s`, SAFETY). (A-C) Mode-0 control word with the request pending: in mode 3
(`out 77h,36h`, `out 71h,00h`, `out 71h,10h`) poll until IRR bit 0 = 1, then `out 77h,30h`
(ch0, LSB+MSB, mode 0; OUT goes low) and read the IRR at once (A), then `out 71h,00h`,
`out 71h,10h` (count load) and read it (B), then poll to the terminal count (about 1.7 ms at
divisor 0x1000) and read it (C). (D) Mode-3 control word while OUT is high and IRR bit 0 = 1:
`out 77h,36h` (no fall) and read the IRR. Meaning: A = 0 is consistent with pin-following (the
measured fall rule); A = 1 means the control word's OUT fall does not clear it and
`tb_pc9821_pit_irq_reprogram`'s mode-0 row has no hardware basis (its expectation must be
re-derived). B and C show whether IRR rises again at the terminal count. D = 1 = a write alone
does not clear (pin-following); D = 0 = a control word clears the IRR whether or not OUT falls
(NP2kai's rule), so the withdraw gains a write-caused clear. 
**Done when:** IRQ0U is captured on
the Xe10 and the core with the same binary, committed under `docs/probes/`, the A-D rows are
asserted in `tb_pc9821_pit_irq_reprogram` from the capture, `WD_UNMASKED` bit 0 and any
write-caused clear follow them, and `docs/dev/interrupts.md`'s IRQ0 row cites the rows. Open
beside it: whether the master's ICW1 selects edge or level trigger is not captured (a
pin-following IRR is what a level-triggered 8259 shows); no register read-back exposes LTIM.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The databook timer chapter gives the interval-timer constants and the 8253 port map but no description of the IR0 latch or of what a channel-0 control word does to a pending request.
