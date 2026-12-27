# The display state a session starts from: 0x9A0 indexes 0x00-0x0F, then the slave GDC's status.
STEPS = ["title 0x9A0 indexes 0x00-0x0F and the slave GDC status, changing nothing"]
for i in range(16):
    STEPS += [f"outb 0x9A0 0x{i:02X}", "inb 0x9A0"]
STEPS += ["inb 0xA0", "inb 0x60"]
