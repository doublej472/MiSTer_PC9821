# FDC READ ID: the gap across the index.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

On the Xe10 the READ ID
interval that crosses the index is about 1.54 sector periods (`docs/probes/XE10T-XE10-FDC.TXT`
lines 40 and 48); the core spaces the headers uniformly, and `tb_pc9821_fdc_readid_wait` holds
the index-wrap gap to its lower bound only (printed WAIVED). **Done when:** more trials of the
XE10T `/FDC` READ ID rows (the same binary on the core first) fix the gap, the core times the
first header after the index to it, and the bench's WAIVED line becomes a checked bound.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://ia601607.us.archive.org/14/items/bitsavers_necdatashe79_1461697/uPD765_App_Note_Mar79.pdf: The uPD765 application note's READ ID flow chart contains a '2ND TIME INDEX HOLE' exit, meaning the chip counts index holes and gives up on the second one.
