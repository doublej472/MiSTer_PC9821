# FDC VFO timer: the held masked expiry on a card.

- Status: **NEEDS RE-VERIFICATION**
- Theme: storage

The core's timer holds an expiry that happens while 0x94 bit 2 (TMSK) is clear and shows it when the bit is
set; only a trigger (bit 0) clears it (`tb_pc9821_fdc_vfo` V5). The machine: 0x94 <- 09, 08, 200 ms, 0C gives
`irr200ms/irr0C/irrdrain 90 98 98 rise=00000003 sis=80` (`docs/probes/KIT2-XE10-FD0.TXT:4`, FDVFO). Two other
models give the same samples: TTRG ignored while TMSK is clear, with an expiry left by the BIOS; or an output
that idles high. The probe's new `FDVFOC` rows separate them (08 then 0C; 09, 08, then 0C after about 10 ms;
0C, 09, 0C).

Only software that sets TMSK without a fresh trigger can tell. Windows 95's HSFLOP.PDR does, but always within
1 ms of a trigger in two logs (236 and 5441 writes). Star Cruiser is stopped by the held line
(`todo/capture-pending/fdc-vfo-held-line.md`). The only core capture
(`docs/probes/core/KIT2-CORE-KIT-FD0.TXT`, `rise=00FFFFFF`) is older than the hold.

**Steps:**

1. On the core: `XE10CFG /FD` from a cold boot with both drives empty. Pass: 90, 98, 98 and `rise`
   00000001-00000003. Commit it as `docs/probes/core/KIT2-CORE-KIT-FD0-<build>.TXT`.
2. On the same build, Windows 95's B: drive with a 720 KB disk and a DOS floppy boot
   (`docs/dev/game-sample.md`). If they fail and step 1 passes, log HSFLOP's 0x94 writes with `--dbg-fdc`.
3. The same `/FD` with FDVFOC on the Xe10.

**Kit 13 (step 24, drives empty):** the model holds: FDVFOC 1 is immediate and rows 2 and 3 wait for the timer
on both sides, so a trigger with TMSK clear is honoured (`docs/probes/KIT13-XE10-FD.TXT`). The period is open:
83.3 ms here against 90.0-91.2 ms in earlier Xe10 captures; the core's is 90.6 ms (`VFO_CYCLES`).
**Kit 14 or the FD session:** 16 trigger-to-rise times at random delays.

**Done when:** all three are recorded and the FDVFOC rows confirm the model or change it with a fail-first
bench.
