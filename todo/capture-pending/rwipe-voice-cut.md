# RWIPE: the voice cut and the empty-drive INT 1Bh time on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The V=2 rwipe kit's `/P` steps (S00, S05, S12, S13) have not run on the Xe10; `docs/probes/RWIPE-XE10.TXT`
predates them. So how the game's voice is cut, and how long INT 1Bh AH=07h takes on an empty drive, are
unmeasured there.

**Done when:** the V=2 kit with `/P` has run on the core, then on the Xe10, both captures are committed, and
the claims on both points cite them.
