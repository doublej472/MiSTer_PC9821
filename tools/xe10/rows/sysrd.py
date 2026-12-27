# Reads only, after a boot (`I prov` records how it began): 0x0439 for todo/capture-pending/dma-bank-ports.md (kit 15's
# DMABK2 B1 did not record it, and MAME masks the DMA address to 1 MiB when its bit 2 is set), the DMA bank ports
# 0x21/0x23/0x25/0x27, and 0x9892/0x9894 for todo/capture-pending/port-989x-latch.md step 4 (0x9894 reads F0 after
# a normal POST). Each port is read twice.
STEPS = ["title post-boot reads: 0x0439, the DMA bank ports, 0x9892 and 0x9894"]
for p in (0x439, 0x21, 0x23, 0x25, 0x27, 0x9892, 0x9894):
    STEPS += [f"echo P{p:04X}", f"inb 0x{p:X}", f"inb 0x{p:X}"]
