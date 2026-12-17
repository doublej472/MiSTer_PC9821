# IDE bank-select `0x0432`: what the measured rows leave open.

- Status: **CAPTURE-PENDING**
- Theme: storage

The core
reads 0x0432 back as the two kits measured: 00/01/02/03/2A/80 -> 00/01/00/01/22/00
(`docs/probes/KIT1-XE10-IDE1.TXT`), 04/06/07/10/20/22/23/40 -> 00/00/01/10/20/22/23/FF
(`docs/probes/KIT2-XE10-IDE2.TXT:4-18`; bit 6 set reads FF), 0x074E reads `0F` with the slave
selected (`KIT1-XE10-IDE1.TXT:16`), and with bit 2 set the task file 0x0642-0x064E, 0x074C and
0x074E read that read-back byte (`pc9821_ata.sv` `tf_b2_echo`; `tb_pc9821_readback_ata`) while
the data port stays with the selected bank's device, the CD's included
(`tb_pc9821_atapi_b2_data`). NEC's NECCDD.SYS writes 07 and reads 0x0432 only, then writes 01
before its first task-file access (its file offsets 0x2007-0x201A; `tb_pc9821_atapi` C10 follows
it). The references do not model any of this: NP2kai keeps `bank & 0x71` and serves a device
only when `(bank & 0x7f) < 2` (`cbus/ideio.c:42-44`, `:606-609`), qemu-pc98 selects the bus by
`val & 1`. Still open: (a) whether a write, the 0x064E acknowledge or the data port
0x0640/0x0641 and 0x0740-0x074A reach the device in the bit-2 state (they keep the bank-0/1
window; kit 2's CHECK POWER MODE there did not run, `ran=0`, `KIT2-XE10-IDE2.TXT:20,22`); (b)
the bank 02/03 task file (only status 00/04 and 0x074E 00/04 are measured,
`KIT1-XE10-IDE1.TXT:8,10`), not modelled; (c) `23` read bank 0's registers (sector 04, cylinder
05, drive/head A1, `KIT2-XE10-IDE2.TXT:16`) although bit 0 is set, so whether bit 1 + bit 5
select bank 0 or that machine's bank 1 answered alike is unknown (a row with 21 and 23 and a
distinct device on each bank settles it). Affected software: NECCDD.SYS/NECCD.SYS (the 07
state), Windows 95's ATA driver; none known to use 02/03, 21 or 23.

**Xe10 test (extend `/IDE2` in `tools/hwprobe/xe10cfg/xe10cfg_ext.inc`, `ide2_mode`; same binary
on the core first, then the Xe10, raw capture to `docs/probes/`).** Setup: `todo/capture-pending/ide-second-disk.md`'s machine, a
different ATA disk on each connector (distinguishable by IDENTIFY words 1/3/6 and a marker,
below). Every row keeps the existing discipline (IF=0, IRQ9 masked, only the rows listed write a
register, the as-found 0x0432 and 0x064C put back, a ROW line committed first). Step 0: print
why `IDE2C w=01` gave `ran=0` although `IDEB w=01` read st=50 in kit 1 (`ide2_cpm_row`'s three
exits: `ide_wait_nbsy` carry, 0xFF, no DRDY); that must be explained before bank 1 rows are
trusted. Rows, each read back with the IDE2B field set (432/err/cnt/sec/
cyl/cyh/dh/st/ast/da/433): (b) add 02 and 03 to the IDE2B list (full task file, 0x074C, 0x074E,
0x0433). (c) with a disk on each bank, write marker M0 to sector number 0x0646 on bank 0 and M1
on bank 1 (distinct from both disks' as-found values, restored at the end), then read the task
file at 0x0432 = 00, 01, 20, 21, 22, 23, 03, 02. Result 23 == 01 row: bit 0 selects bank 1 there
and the kit-2 23 row read bank 0 only because bank 1 was empty (core: already right for a
populated bank 1; the `mounted1` gate of `bank_has_interface` stays); 23 == 00 row: bit 1/bit 5
override bit 0 (core: `c432_rd`/`bank_eff_next` need the bit-5 term to override). (a1) write: at
0x0432 = 07 write marker M2 to 0x0646, then read 0x0646 at 01 and at 00. Landed on bank 1 or
bank 0 -> writes go through the bank-0/1 window (the core's current model, no change); on
neither -> writes are dropped in the bit-2 state (core: gate task-file writes on
`channel_reg[2]`); on both would be a new finding. (a2) data port: issue IDENTIFY DEVICE (0xEC)
at 01, wait DRQ, set 0x0432 = 07, read 0x0640/0x0641 words 0 and 1, set 01 and read the
remaining 254 words. If word 2 of the tail equals the disk's IDENTIFY word 2 the data port
reached the device at 07 (the core's current model); if the tail starts at word 0 the port did
not advance (the core must hold the FIFO at 07). Reading words from the bit-2 state at
0x0740-0x074A: record only. (a3) acknowledge: at 01 run CHECK POWER MODE (0xE5) with nIEN clear,
wait, set 0x0432 = 07, read 0x064E, set 01, read 0x0433 and then status: 0x0433 bit 1 still set
after the 07 read means the echoed read does not acknowledge (core: matches, `tf_b2_echo`
returns before the status path); cleared means it does (core: the 07 read must clear the pending
interrupt). Also repeat with a 0x0640 read at 07.

**Done when:** the (a), (b) and (c) rows are captured on both sides and the RTL follows them
(`tb_pc9821_readback_ata` extended with the 02/03 task file, the 21/23 rows and the 07 write,
data-port and acknowledge rows, each expected value from the new capture and failing on the
current RTL where the capture disagrees; `tb_pc9821_atapi_b2_data` for the data port), and
NECCDD.SYS still finds the CD-ROM on a card after this change.

**`0x0433`: bank 1's interrupt bit.** **CAPTURE-PENDING.** The core answers 0x0433 as the
per-bank interrupt-pending port: bit 0 bank 0's INTRQ, as `docs/probes/KIT1-XE10-IDE1.TXT`
measures it (`00` with every bank written, `01` while a CHECK POWER MODE completion pends on
bank 0, `00` after the status read; `tb_pc9821_readback_ata`), and bit 1 bank 1's whichever bank
is selected, each gated by its nIEN, which is qemu-pc98's `irq_levels` form. The nIEN half
matches the machine: with nIEN set on bank 0 the CHECK POWER MODE completion leaves 0x0433 at
`00` (`docs/probes/KIT2-XE10-IDE2.TXT:26`, `433/433@00` `00 00`, the command ran: count `FF`).
Bank 1 is still unmeasured: XE10CFG `/IDE2`'s bank-1 row issued no command, because bank 1's
status read showed no DRDY (`ran=0`, `KIT2-XE10-IDE2.TXT:24`), so the Xe10 as measured has no
ready device there; `todo/capture-pending/ide-second-disk.md`'s capture with an ATA disk on each connector is the setup that
can run it. **Done when:** the IRQ433 row runs with a device on bank 1 (0x0433 read with
0x0432 = 01 and = 00 while it pends) and the RTL follows it; and Windows 95's ATA driver, which
reads the port, is re-checked on a card.
