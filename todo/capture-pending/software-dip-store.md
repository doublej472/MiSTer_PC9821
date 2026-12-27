# The software-DIP store after POST, with a working battery.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Both configuration stores are re-seeded from the power-up image at every reset, unlike the machine's
battery-backed ones. The captures were made with the backup battery dead (`docs/probes/README.md`), so they
cannot show what a good battery keeps.

- **(a) The record at CG code 0x2056.** All reads are 00, cold, after three RESETs and after software reboots
  (`docs/probes/KIT1-XE10-CG0-USERCG.TXT` to `docs/probes/KIT1-XE10-CGCHK-USERCG.TXT`;
  `docs/probes/XAUTO-XE10-CG0-USERCG.TXT:64`). Either the ITF's CG RAM test wipes it or the battery lost it.
  The core holds its default record there.
- **(b) The saved port table.** The ITF saves one from code 0x5610 line 0x20 up (BANK4@0x2136-0x2192) and
  skips work at the next POST while its length word is non-zero (BANK4@0x1D34-0x1D64). Its own CG RAM test
  then zeroes part of it, and the next POST installs the factory settings. The core clears the length at every
  reset (T82), so it always takes the full POST. On the Xe10 no RESET was faster (12.6-13.1 s against 13.0 s
  after a reboot; `docs/probes/KIT1-XE10-BOOTLOG.TXT`).
- **(c) 0x851E bits 7:5 and 3:0.** The round trip changed only bit 4, so whether the others are stored or go
  to port 0x31 is inferred. `/WR` now writes 5A, A5 and E3.

Visible effect of (b): SET THE SOFTWARE DIP-SWITCH, and a factory install (1M floppy, port 0x31 = 73, 0x881E =
DC) on every second reset.

**Xe10 test** (core first):

1. Prove the battery: set a valid date, power off for a minute, read it back. Fit a battery if it restarts
   from zero.
2. From a cold power-on run `XE10CFG /CG` and `XE10CFG`; then three RESETs, each followed by `/CG`; then a
   software reboot and `/CG`; with `stamp` on every boot.
3. Change one SETUP item, press RESET and repeat.
4. `XE10CFG /WR`.

Log the 0x2056 rows, the length word, the table, the boot time, and ports 0x31, 0x881E and 0x8B1E.

- The record is valid: the core's default is right. It is 00 with a good battery: that is the machine's state,
  and the core's record goes.
- The length is kept and the boot is faster: remove the clear (`CG_RESTORE_LEN` 40 -> 38) and T82. Otherwise
  retire T82's "revisit".
- A SETUP change survives RESET: the store must persist across the reset.

**Done when:** the run is committed and the core follows it with fail-first rows in
`tb_pc9821_cg_gaiji_record`, `tb_pc9821_pram` and `tb_pc9821_msw_hold`.
