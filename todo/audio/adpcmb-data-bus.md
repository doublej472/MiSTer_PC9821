# OPNA ADPCM-B over the data bus: the read-back and BRDY timing.

- Status: **CAPTURE-PENDING**
- Theme: audio

The
write half is modelled from XE10T `/OPNA2` (`docs/probes/XE10T-XE10-OPNA2.TXT`): bytes written
through 0x108 in memory-write mode move the unit's address, EOS sets at the stop address (`i=32
... st=0C`), the +6 read answers the byte written (`s6=80`), and a `0x110 = 80` flag reset
leaves BRDY clear for the next read. BRDY returns 1 us later with the unit idle, as XAUTO2 OPNK
`ADB_BR` measures (`docs/probes/XAUTO2-XE10-OPNK.TXT`: the second read after the reset finds it
set in 32/32 trials; ADPCMB2's first read after an idle reset is already 08,
`docs/probes/ADPCMB2-steps-XE10.txt`, its 8-9 ticks being the probe's own overhead) (a marked
LOCAL FIX, `docs/dev/opna-vendoring.md`; `tb_pc9821_opna_adpcmb_mem`,
`tb_pc9821_opna_brdy_return`; trade row T99). Open: what a read returns after a pattern is
written (whether RAM is behind ADPCM-B on the machine), and the BRDY the machine kept through
three resets right after EOS (FR_ADB i=0..2, which time out at 4096 reads), which no reference explains. The core's own -86 0x108 read
now starts a memory cycle on every read (`pc9821_opna.sv` `rr_cnt`/`rr_fire`,
`tb_pc9821_opna_adpcmb_rd86`); the read-back capture is still pending. ADPCMB2 resolves BRDY
in playback only from its first read 8-12 ticks after a flag reset, and
`tb_pc9821_opna_adpcmb_cpu` reads in that window; a tight post-reset read during playback
decides whether the chip clears BRDY for about 1 us there as it does idle.
The probe review narrows what the committed rows show (P1). (1) `/OPNA2` ADB_W: BRDY already
reads set after the set-up and nothing clears it between bytes, so each row is one status read
about 1 us after the 0x108 write (`reads=1` in 40 of 40): "BRDY set after every byte" is only
"never seen clear", and the EOS read cannot place EOS in time (plausible). (2) XAUTO2 OPNK's
`ADB_BR` prints the sorted raw 0x18C bytes as decimals (`first=0/128/136`), and a byte's numeric
order does not follow bit 3, so the median says nothing about how many first reads had BRDY
clear; `tb_pc9821_opna_brdy_return` asserts only what the row supports (`reads=1` every trial,
min 0, max 0x88) until the bytes are logged in hex. (3) ADPCMB2's `samp` stamps its delays from
before `xdat`'s BUSY poll and `io_delay` (about 12 ARTIC ticks), so its 0, 6 and 12 slots
collapse onto one read about +12 (`ADPCMB2-XE10.TXT` SEG 04); (4) so it resolves BRDY only from
about 26-39 us after a reset in playback, where the RTL re-sets BRDY at once when no byte is
pending and clears it for 1 us outside playback: the bench comments say so, and a tight
post-reset poll with START set (OPNK-style read pairs) settles the in-playback case. The probes
clear BRDY (0x110 <- 80) before each ADB_W byte and log the first read, the read after BUSY
clears and EOS, log ADB_BR's first bytes in hex, and stamp `samp` after the write's own
overhead.
**Done when:** a probe writes a pattern through `0x108` and reads it back through
`0x108`/BRDY, and polls 0x18C with PIT timestamps for about 1 ms after a reset right after EOS,
on the machine and the core, and the RTL follows it with fail-first benches.
