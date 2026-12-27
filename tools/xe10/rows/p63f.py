# todo/capture-pending/port-063f-bit3.md: does a bit of 0x063F change between back-to-back reads? 6C then 64 was read
# in 6 of 13 early captures (docs/probes/XE10CFG-XE10-CFG0.TXT:19); kits 13 and 14 read 6C throughout. Reads only.
# Per bit, one poll for the opposite of its 6C value: a flip ends the poll with its read count and value, a steady
# bit times out. Run with --poll-time 2 (one `pio poll` per bit, bounded by 65536 x 2 us); the `n=` count is the
# number of reads made. Three passes, so a flicker that needs time shows as a pass that ends early.
STEPS = ["title 0x063F: each bit polled for a change from its 6C value, 65536 reads a bit, three passes"]
for p in range(3):
    STEPS += [f"echo PASS{p}", "inb 0x63F", "inb 0x63F"]
    for b in range(8):
        m = 1 << b
        STEPS += [f"echo BIT{b}", f"poll 0x63F 0x{m:02X} 0x{(~0x6C) & m:02X} 65536"]
STEPS += ["inb 0x63F"]
