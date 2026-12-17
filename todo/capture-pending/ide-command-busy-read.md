# IDE command during a busy READ: the block the drive offers.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core
replaces a READ with a command written while it is busy and offers that command's block
(`pc9821_ata.sv` `// (one IDENTIFY page, no sector) and C2B_91 (no data, status 50).`;
`tb_pc9821_ata_ideki` asserts an IDENTIFY page), but the C2 rows log only block counts and
times, never the content: `X IDEK C2B_EC ... blk=1 words=256` fits the IDENTIFY page and fits
the READ's own (or a stale) sector offered once, and C2D_EC's busy before the block (741
ticks against about 185 for a plain IDENTIFY) adds doubt. Affected: a driver that issues a
command over a running READ; none known. **Xe10 test:** `/IDEK` as it is now (`tools/hwprobe/xe10t/sec_idek.inc`): its C2B/C2D rows keep word 0 and a CRC of the first block (`b0w0`, `b0ck`) beside the `I IDEK C2REF` line's IDENTIFY page and addressed sector; run it on the core and the Xe10. **Done when:** the rows are committed and the ATA
model offers what they show, with `tb_pc9821_ata_ideki` taking its expected block from them.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://www.pjrc.com/docs/specs/disk/ata3r6_6.html: ATA-3 rev 6: 'If the host writes to any Command Block register when BSY or DRQ is set to one, the results are indeterminant and may result in the command in progress ending with a command abort error';
