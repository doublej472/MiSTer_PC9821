# IDE command during a busy READ: the block the drive offers.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

When a command is written over a busy READ, the core drops the READ and offers the new command's block;
`tb_pc9821_ata_ideki` asserts an IDENTIFY page. The capture logs only counts and times:
`X IDEK C2B_EC ... blk=1 words=256` fits the IDENTIFY page and equally a sector of the READ, and C2D_EC's 741
busy ticks against about 185 for a plain IDENTIFY add doubt. ATA-3 calls the case indeterminate. Affected: a
driver that does this; none known.

**Xe10 test:** `/IDEK` as it is now logs word 0 and a CRC of the first block (`b0w0`, `b0ck`) beside the
reference line `C2REF`; core first.

**Done when:** the rows are committed and the ATA model offers what they show, with the bench's expected block
taken from them.
