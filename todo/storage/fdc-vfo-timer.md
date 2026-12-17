# FDC VFO timer: the held masked expiry on a card.

- Status: **NEEDS RE-VERIFICATION**
- Theme: storage

The VFO
one-shot holds an expiry that happens while 0x94 TMSK (bit 2) is clear and shows it when TMSK is
set again, as the machine does; only a trigger (0x94 bit 0 written 1) clears it. In
`src/pc9821/storage/pc9821_fdc.sv`: `vfo_trig = dor_wr && din[0]` clears `vfo_out`/`vfo_q` and
reloads `vfo_cnt`; `vfo_out <= vfo_out || (vfo_run && (vfo_cnt == 0))` latches the expiry; the
line is `vfo_q <= (...) && (dor_wr ? din[2] : ctrlreg[2])`, so TMSK only gates `vfo_out` onto
`irq`. The machine: `docs/probes/KIT2-XE10-FD0.TXT:4` (`XE10CFG /FD`, row FDVFO: 0x94 <- 09, 08,
200 ms, 0C with IR11 masked: `irr200ms/irr0C/irrdrain 90 98 98 rise=00000003 sis=80`, so IRR bit
3 is clear through the 200 ms, rises within 3 ARTIC ticks of the 0C, and SENSE INTERRUPT STATUS
(80) does not drop it). That row fits more than the held-expiry model (plausible): 0x94 cannot
be read back and the BIOS's own triggers run before the probe, so "TTRG ignored while TMSK is
clear, and 0C shows an expiry left from a BIOS trigger" and "the output idles high once not
running" give the same three samples; the `FDVFOC` control rows `fd_mode` now has
(08 alone, then 0C; 09, 08, then 0C after about 10 ms; 0C, 09, 0C), run on the core and then the
Xe10, separate them. Bench: `tb_pc9821_fdc_vfo` V5 (fails without the hold). Only software
that writes TMSK without a fresh trigger can see the difference. Windows 95's HSFLOP.PDR writes
0x1C (TMSK set, no trigger bit); in two
recorded `--dbg-fdc` runs (236 and 5441 writes to 0x94) every write that sets
TMSK without a trigger comes within 1 ms of a trigger write, so no held expiry is shown. The
BIOS (0x94 <- 0D, 0C) always re-triggers. Star Cruiser stops on its logo behind a request line the
timer holds
high (`todo/capture-pending/fdc-vfo-held-line.md`); no other affected software is known. The only core
capture of FDVFO, `docs/probes/core/KIT2-CORE-KIT-FD0.TXT`, is of a build before the change
(`rise=00FFFFFF`, never rose), so it is no evidence for the current core. **Done when:**
(1) on a core with the hold, run the kit-2 step `XE10CFG /FD`
(`tools/hwprobe/xe10cfg`, section `fd_mode`, row FDVFO; `tools/hwprobe/xe10kit2/mkkit2.py` runs
it as `FD0.TXT`) from a cold boot with both drives empty, decode with `xe10cfg_decode.py`, and
commit the capture as `docs/probes/core/KIT2-CORE-KIT-FD0-<build>.TXT` (core README row). Pass:
`irr200ms=90`, `irr0C=98`, `irrdrain=98`, `rise` from 00000001 to 00000003 (the decoder prints
"`todo/storage/fdc-vfo-timer.md` corner"). Fail: `rise=00FFFFFF` or `irr0C=90` means the hold is not
in the bitstream
or the fit; the bench is then wrong about the RTL that ran and the bench and RTL need
re-checking. (The Xe10's `sis=EE` after the drain on a second read is not a core requirement.)
(2) Windows 95's B: drive (a 720 KB floppy read and a directory listing in Explorer) and a DOS
floppy boot (the `change`/`floppy` rows of `docs/dev/game-sample.md`) pass on the same build, by eye
from screenshots (`docs/dev/mister-testing.md`). If (2) fails and (1) passes, capture HSFLOP.PDR's
0x94 writes with `--dbg-fdc` and look for a TMSK-only write after an expiry; that is a new fact
about the driver, so raise it rather than reverting. (3) The KIT2 `/FD`
step, now with FDVFOC 1-3, is re-captured on the Xe10.
