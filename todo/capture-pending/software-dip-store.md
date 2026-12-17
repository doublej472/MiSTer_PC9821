# Software-DIP store: the machine's post-POST state.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Both configuration
stores are re-seeded from the power-up image on every reset (`tb_pc9821_pram`; the divergence
from the machine's battery-backed store is recorded there); bank A's `0x851E` stores only bit 4
and puts the write's other bits on port 0x31 (`docs/probes/XE10CFG-XE10-CFGWR.TXT`,
`tb_pc9821_msw_hold`). Open: whether the ITF's KANJI CG RAM test leaves code `0x2056` wiped or
intact. Kit 1 read code 0x2056 rows 0..0xF through the `0xA4000` window (the ITF's own path,
`BANK4@0x4677`) after a cold power-on, after three RESETs and after software reboots
(`docs/probes/KIT1-XE10-CG0-USERCG.TXT`, `-CGR1-`, `-CGR2-`, `-CGR3-`, `-CGSW-`,
`-CGCHK-USERCG.TXT`; both XAUTO runs read the same zeros at their first boot,
`docs/probes/XAUTO-XE10-CG0-USERCG.TXT:64` and `XAUTO2-XE10-CG0-USERCG.TXT:64-65`
`CGS 2056 00 00000000000000000000000000000000`, also with the battery dead,
`docs/probes/README.md:87` "battery was dead in both runs"). Every read was `00`, with no `AA 55`, and identical in every state, while
codes 0x0156-0x1F56 hold fixed non-zero bytes that do not mirror the software DIPs. The core
holds its default record there (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CG0.TXT`). The
machine's backup battery was dead for that run (its calendar counted up from zero after
power-on), so a record lost with the battery may explain the zeros. Kit Z (`XE10Z-XE10.TXT`)
read DATE and TIME correct, but the later `XE10M /CALSET` refused the as-found
clock as invalid in both runs (`todo/capture-pending/upd4990a-time-set.md`), so no power cycle has yet shown the battery holding.

The same battery-gated run answers the ITF's saved port table across a reset. At the end of a
POST the ITF saves a port table into CG RAM from code 0x5610 line 0x20 up (BANK4@0x2136-0x2192)
and keeps it while its length word (store 0x400/0x401) is non-zero (BANK4@0x1D34-0x1D64); every
POST's KANJI CG-RAM test (BANK4@0x0076-0x00F4) zeroes codes 0x5620-0x567F, which the table
crosses, so a core boot after a kept table fails its check (BANK4@0x4741-0x47AD) and installs
the factory DIP image (BANK4@0x47B2). The core clears the length at every machine reset and
0x534 reboot (`pc9821_cg.sv` `CG_RESTORE_LEN = 6'd40`, the walk `cg_restore_addr`, driven by
`cg_record_restore(sdip_seed_pulse)` in `pc9821_system.sv`; trade T82), so the ITF's fast path
(BANK4@0x1D64 `jmp 0x2329`) is not taken. Kit 1's three RESETs
(`docs/probes/KIT1-XE10-BOOTLOG.TXT`, `stamp_decode.py`) restart the ARTIC and read 12.6-13.1 s
at the first AUTOEXEC command, against 13.0 s after each software reboot, so no RESET took a
fast path, and code 0x1056 line 0x20 held the same fixed bytes in every state
(`KIT1-XE10-CG0-USERCG.TXT` .. `-CGR3-USERCG.TXT`); with the battery dead the ITF may never keep
a table, so that run cannot tell the battery's effect from the ITF's rule. Affected software:
none known; the visible effect is the SET THE SOFTWARE DIP-SWITCH message and the 1M floppy /
port 0x31 = 73 / 0x881E = DC factory install on every second reset (`docs/dev/bios-setup.md`), and
the boot time of a reset.

**Xe10 test (needs a working battery; kit 1's step list is the harness,
`tools/hwprobe/xe10kit1/mkkit1.py` STEPS).**
1. Confirm the battery first: set the calendar to a known valid date and time (DOS
   `DATE`/`TIME`, or `XE10M /CALSET`'s valid base set), power off for at least a minute, power
   on, read it back. A calendar that counts on from the set time (not from zero, and
   `XE10M /CALSET` accepts the as-found date) means the battery holds; if it restarts from zero,
   fit a battery and repeat (this also unblocks `todo/capture-pending/upd4990a-time-set.md`'s TICK row).
2. Cold power-on, then `XE10CFG /CG` (`xe10cfg_ext.inc`: the user-CG store through the 0xA4000
   window, the record as the ITF reads it, the saved-table length at 0x1056 A5=20 rows 0/1, and
   the saved table from 0x1056 line 0x20 up), then `XE10CFG`, then three RESET-button presses
   each followed by `XE10CFG /CG`, then a software reboot and `XE10CFG /CG`, with the boot-time
   stamps (`stamp`, `stamp_decode.py`) on every boot. A row is a pass only when the captured
   calendar is still valid at each step.
3. Record per state: code 0x2056 rows 0..0xF (the record), the table length word, the saved
   table bytes, the first-AUTOEXEC time, and `XE10CFG`'s port 0x31, 0x881E and 0x8B1E reads (the
   factory-install signature is 73 / DC). What each result means: (a) the record reads the
   default (non-zero, parity-valid) bytes after a cold boot and after RESETs: the KANJI test
   spares it, the core's default record is right, and a RESET keeps the user's SETUP values, so
   the pram reseed on a platform reset stays only where the 0xF0 / 0x534 path really re-seeds
   (decided by step 3's ports after a SETUP change made before the RESET: repeat with one
   OSD-visible SETUP item changed); (b) the record reads `00` with a good battery: the zeros are
   the machine's own state, and the core's default record there is a divergence to fix (reads
   `00` through the window, with the ITF still installing its tables through the ports); (c) the
   table length is non-zero after a RESET and the first-AUTOEXEC time drops (BANK4@0x1D64 fast
   path): remove the length clear from the reset walk (`CG_RESTORE_LEN` 40 -> 38, T82 closed);
   (d) the length is zero or the time is unchanged after every RESET: the clear is the machine's
   behaviour and T82's "revisit" is retired. If a SETUP change survives a RESET (and a power
   cycle), the machine-reset re-seed of the DIP store becomes a fixed-by-evidence divergence to
   remove (the store must then persist across the reset strobe and be re-seeded only at
   power-up).
The 0x851E round trip that the bit-split rests on (`tools/hwprobe/xe10cfg/xe10cfg.s` `rttab`)
writes the as-found byte with only bit 4 flipped (02 -> 12 -> 02), so it shows that bit 4 is
stored but cannot tell whether bits 7:5 and 3:0 are stored or reach port 0x31: the 0x851E bits
7:5/3:0 and the port-0x31 mirror are **UNVERIFIED (INFERRED)** until XE10CFG `/WR`, whose `rttab` now writes 5A, A5 and E3 to 0x851E with 0x851E and port 0x31 read back, runs on the Xe10.
**Done when:** the battery is confirmed good (the calendar survives a power
   cycle), the run above is captured under `docs/probes/` and the item's two questions are
   answered, with the core changed to match: one fail-first bench in `tb_pc9821_cg_gaiji_record`
   (the restore walk's length cells, expected values from the new capture rows) and
   `tb_pc9821_pram` (a store written before the machine-reset strobe is kept or re-seeded as the
   capture shows), each failing on the current RTL when the capture contradicts it, and T82
   updated or closed.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_sdip.txt: io_sdip.txt (target list includes PC-9821Xe10) documents the software DIP switch bytes 0x841E-0x8F1E: each port has a FRONT and BACK bank, selected on Xe10-class machines by 'out 8F1Fh,80h' (front) / 'out 8F1Fh,C0h' (back).
- hobbyist page or inference, https://www7b.biglobe.ne.jp/~marimo9821/knowhow/switches_of_pc98e.html: A hobbyist page (marimo9821 'switches of pc98e') states that in the latest PC-9821 models some of the software-DIP settings 'may be stored in the serial EEPROM 24C01' (the settings are otherwise in battery-backed SRAM and procedures vary by model generation), and that its MEMSWBT tool only works on ...
