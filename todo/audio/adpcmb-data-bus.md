# OPNA ADPCM-B over the data bus: the read-back and BRDY timing.

- Status: **CAPTURE-PENDING**
- Theme: audio

The write half and BRDY's return about 1 us after a flag reset with the unit idle are measured and modelled
(`docs/probes/XE10T-XE10-OPNA2.TXT`; `docs/probes/XAUTO2-XE10-OPNK.TXT`, `ADB_BR`; trade T99). Open:

1. What a read returns after a pattern is written, that is, whether the -86 has RAM behind ADPCM-B.
2. Why the machine kept BRDY through three resets right after EOS (`FR_ADB` i=0..2, each timing out at 4096
   reads). No reference explains it.
3. Whether a flag reset clears BRDY for about 1 us during playback too. The core sets it again at once when no
   byte is pending.
4. EOS after a flag reset. `OPNAXT /G` reads 0x188 at the start of each row, after the previous row's
   ADPCM-B run and its 0x110 <- 80: the Xe10 reads 0C (EOS and BRDY), the core 08
   (`docs/probes/KIT14-XE10-OPNAXT.TXT:6-11`, `docs/probes/core/KIT14-CORE-beca58581-s1-OPNAXT.TXT:6-11`; kit 13's
   OPNAXG sets bit 2 on the Xe10 only, too). The status read before the reset, `st_end`, agrees.

Limits of the committed rows:

- `/OPNA2` `ADB_W` has one status read about 1 us after each write (`reads=1` in 40 of 40), so it shows only
  that BRDY was never seen clear, and cannot time EOS.
- `ADB_BR` prints sorted raw bytes in decimal (`first=0/128/136`), so its median does not say how many first
  reads had BRDY clear.
- ADPCMB2's `samp` delays start before the BUSY poll, so its 0, 6 and 12 slots are one read at about +12
  ticks. It resolves BRDY only 26-39 us after a reset.

**Xe10 test** (core first): write a pattern through 0x108 and read it back; poll 0x18C with PIT stamps for
about 1 ms after a reset right after EOS; poll tightly after a reset with START set (a bare OUT, then reads);
clear BRDY (0x110 <- 80) before each `ADB_W` byte and log the first read, the read after BUSY clears, and EOS;
log `ADB_BR`'s bytes in hex.

**Done when:** the captures are committed and the RTL follows them with fail-first benches.
