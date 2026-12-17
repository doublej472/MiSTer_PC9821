# FDC MSR during a SEEK or RECALIBRATE head move.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

While a SEEK or
RECALIBRATE moves the head the core's MSR reads 0x11 (the drive's busy bit and CB) where NP2kai
reads 0x81 (RQM and the drive's busy bit); no capture reads MSR right after a SEEK's last
parameter byte. **Done when:** an XE10T `/FDC` row reads MSR right after the SEEK's last
parameter and during the move (the same binary on the core first), and the core's MSR follows it
with a fail-first bench row.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://ia601607.us.archive.org/14/items/bitsavers_necdatashe79_1461697/uPD765_App_Note_Mar79.pdf: uPD765 datasheet and application note (1979): MSR bit 4 CB 'goes high upon receipt of the first byte in the command phase and remains high until the last byte has been read out in the result phase'.
