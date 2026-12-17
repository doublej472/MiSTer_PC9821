# RWIPE: the voice cut and the empty-drive INT 1Bh time on the Xe10.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The
current V=2 rwipe kit's `/P` steps (S00, S05, S12, S13) have not run on the Xe10, so the
mechanism of the voice cut and the time of INT 1Bh AH=07h on an empty drive are unmeasured on
the machine; `docs/probes/RWIPE-XE10.TXT` predates them. **Xe10 test:** the V=2 kit with `/P`,
core first, the same binary. **Done when:** both captures are committed beside RWIPE-XE10.TXT
and the claims on the voice cut and the empty-drive time cite them.
