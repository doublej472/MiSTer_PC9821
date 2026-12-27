# todo/capture-pending/port-043b-bit3.md, step 3: 0x043B bit 3 with no write, at a cold boot and after 10 minutes. Kit
# 13 read FB in 65536 reads in a row (docs/probes/KIT13-XE10-P43B.TXT:26); F3 (bit 3 clear) appears in older captures.
# The row writes nothing. Run first after a cold power-on (`I prov` records how the boot began) and again 10 minutes
# later, it gives the cold and warm-up legs; the L1-off leg needs DOS (CR0.CD). Per bit, one poll for the opposite of
# its FB value; run with --poll-time 2.
STEPS = ["title 0x043B with no write: each bit polled for a change from its FB value, 65536 reads a bit"]
STEPS += ["inb 0x43B", "inb 0x43B"]
for b in range(8):
    m = 1 << b
    STEPS += [f"echo BIT{b}", f"poll 0x43B 0x{m:02X} 0x{(~0xFB) & m:02X} 65536"]
STEPS += ["inb 0x43B"]
