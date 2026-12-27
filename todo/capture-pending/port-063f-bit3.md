# Port 0x063F: bit 3 changes between two back-to-back reads.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

In 6 of 13 Xe10 captures two reads in a row gave 6C, then 64; the rest gave 6C twice
(`docs/probes/XE10CFG-XE10-CFG0.TXT:19`, `PORT 063F=6C 64`). Bit 3 is therefore live, or needs recovery time.
The core holds a writable latch that powers up at 6C; its one run of the probe read 20 20
(`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CFG0.TXT:19`). undoc98 (`io_mem.txt`) calls the port cache
control. `tb_pc9821_system_integration` cites R10.TXT for 6C, which has no such row. Affected: none known.

**Kit 13** (steps 1, 29, 14): every read gave 6C, 32 in a row and with delays, on both boots
(`docs/probes/KIT13-XE10-CFG0.TXT:19` and `docs/probes/KIT13-XE10-CFG1.TXT:19`, `PORT 063F=6C 6C`); `/WR` wrote 93 and read DF
(`docs/probes/KIT13-XE10-CFGWR.TXT:13`), so bits 6, 3 and 2 read 1 and the rest is a latch. The core now ORs 4C into
the read (`tb_pc9821_iobus`). The bit-3 flicker did not recur.

**Kit 14:** `/WR` writes of 00 and FF, and 65536 back-to-back reads counting bit 3.

**Xe10 run XL0** (`docs/probes/LNX-XE10-P63F.TXT`, under Linux, 110 min after boot): the flicker is back. Each of
three passes reads 6C twice with separate `pio` calls, then polls each bit for its opposite for 131 ms (about
40000 reads). Bit 3 falls on the second or third back-to-back read in every pass (`O n=2 v=0x64 us=60`, `n=3`);
every other bit holds its 6C value through its poll, and the last value of those polls shows bit 3 at either
level. So bit 3 is live, and a pause before a read (the separate `pio` calls) brings it back to 1. The core holds
6C. The rate and what sets the bit are not measured: the runner's `poll` stops at the first change. Port 0x043B
bit 3 flickered in the same session (`todo/capture-pending/port-043b-bit3.md`).

Next: a row that records bit 3 per read over a few thousand back-to-back reads, and after pauses of 1 us to
10 ms (a `pio` sampling op), under Linux and under DOS.

**Done when:** the flicker is seen again and explained, or 65536 reads hold 6C.
