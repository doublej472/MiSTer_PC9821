# The -86 board's data-port read-back: a read of 0x18A or 0x18E after a data write with no new select. The read map
# (pc9821_opna.sv reads_ff_closed; docs/probes/KIT2-XE10-OPNA4.TXT:126-142 RMAP_C) echoes the select for 0x30 and
# reads FF for 0x22 and 0xB4 with the extension closed. Each case: BUSY clear, select, BUSY clear, data, then the
# data port read twice and the status port once; the controls read straight after a select. The registers keep
# their sound silent: 0x30 (DT/MUL of channel 1 slot 1, no key on), 0x22 (LFO off, 00), 0xB4 (pan, C0). 0xA460 is
# saved, opened for the extended cases and put back.
STEPS = ["title 0x18A/0x18E read after select+data, for selects 30 (echo), 22 and B4 (FF), base and extended banks",
         "save a460 0xA460"]


def busy(st):
    return [f"poll 0x{st:X} 0x80 0x00 200"]


def wr(sel_port, sel, data):
    return busy(sel_port) + [f"outb 0x{sel_port:X} 0x{sel:02X}"] + busy(sel_port) + \
        [f"outb 0x{sel_port + 2:X} 0x{data:02X}"]


def sel_only(sel_port, sel):
    return busy(sel_port) + [f"outb 0x{sel_port:X} 0x{sel:02X}"]


def rd(sel_port):
    return [f"inb 0x{sel_port + 2:X}", f"inb 0x{sel_port + 2:X}", f"inb 0x{sel_port:X}"]


for ext in (0, 1):
    STEPS += [f"outb 0xA460 0x{ext:02X}", "inb 0xA460"]
    banks = (0x188, 0x18C) if ext else (0x188,)
    for sp in banks:
        b = "B" if sp == 0x188 else "X"
        for sel, data in ((0x30, 0x5A), (0x22, 0x00), (0xB4, 0xC0)):
            tag = f"E{ext}{b}{sel:02X}"
            STEPS += [f"case {tag}_SEL"] + sel_only(sp, sel) + rd(sp) + ["endcase"]
            STEPS += [f"case {tag}_DAT"] + wr(sp, sel, data) + rd(sp) + ["endcase"]
            if ext:
                other = 0x18C if sp == 0x188 else 0x188
                STEPS += [f"case {tag}_XRD"] + wr(sp, sel, data) + rd(other) + ["endcase"]
        STEPS += wr(sp, 0x30, 0x00)
for v in range(4):
    STEPS.append(f"ifsave a460 0x03 0x{v:02X} outb 0xA460 0x{v:02X}")
STEPS += ["inb 0xA460"]
