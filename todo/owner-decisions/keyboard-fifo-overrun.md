# Keyboard receive FIFO overrun: which byte is lost.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

Now:
`pc9821_kbd.sv` holds 16 bytes (`reg [7:0] fifo[0:15]`,
`fifo_can_enqueue = (fifo_cnt < 5'd16) || deliver_key`) and on overrun drops the NEW byte and
raises OE (`st_overrun = ... event_valid && !enqueue_key`). A key release is never the byte
lost: `brk_owed` counts the keys held down and each owes its break a slot, so a make is queued
only while it and its break fit (`room_2`: `fifo_owed < 9'd15`), a lock press or typematic byte
only beside every owed break, and `tb_pc9821_kbd_overrun_break` pins that (a stuck key cannot
result). Facts: NP2kai `io/serial.c:137-150` `keyboard_send` drops the new byte and sets status
0x10 only when `keybrd.buffers` reaches `KB_BUF` (`io/serial.h:8`, 1 << 7 = 128 bytes, so
NP2kai's queue is eight times ours); undoc98vol2 `io_kb.txt` (port 0043h bit 4) says OE does not
occur while the keyboard handshake is kept (the comment at
`pc9821_kbd.sv:335` `OE does not occur while the keyboard handshake`); the uPD8251A has a
one-byte receive register and overwrites the OLD character (datasheet; not re-fetched here).
QEMU's `hw/input/pc98-kbd.c` drop-newest claim was not re-verified. Divergences left waived in
the same 8251 table: no receiver gating by RxEN/RTS, every 0x43 write after an internal reset
taken as a command, 0x99 answering FA FB where NP2kai answers FC, and the residual IRQ re-poke
window. The re-poke: while a received byte is unread, IRQ1 is raised again once per transfer
tick, about every 781 us, after NP2kai's `keyboard_callback`
(`pc9821_kbd.sv:637` `assign irq = status_reg[1] && !st_read && (xfer_div != '0);`); an edge-triggered 8251 and 8259 pair would fire once, so a handler that leaves the
byte unread is entered again on the core and once on the machine. The committed XAUTO KBDK
capture (`docs/probes/XAUTO2-XE10-KBDK.TXT`, `XAUTO-XE10-KBDK.TXT`) does not reach this: it polls with IRQ1
masked and drains every answer (`X KBDK KRST drained=0`), so it has no undrained burst, no OE read
and no re-poke count; the re-poke and the lost byte stay unmeasured (a `/KBDK` row that leaves a
burst unread with IRQ1 unmasked and counts the interrupts would settle the re-poke). Software affected: none known (a guest must leave 16 bytes unread while the user types
or holds many keys; a game stalled in a long load is the only way). No Xe10 capture of the
overrun exists; the real keyboard handshake may make it unreachable (see source above).
**Options.** (a) Keep drop-newest with the break reservation: matches NP2kai and QEMU; cost:
with many keys held OE rises while slots remain (`room_2`, rests on no reference) and the depth
is 16, not 128. (b) Drop the oldest and set OE (the die): loses a byte the guest was about to
read, which can be a make whose break survives, so the guest sees a release without a press
(harmless) or the reverse for a lost break (stuck key); needs the reservation reworked. (c)
Deepen to NP2kai's 128 (cost: 112 more bytes of FIFO, a guest-visible change to when OE appears;
a latency/area trade, so owner-decided). **Done when:** the choice is recorded and either (a)
the reference behaviour, the 16-vs-128 depth and the waived rows are written into
`docs/dev/pc9821-port-status.md` (the keyboard paragraph) as deliberate divergences, with OE on a
refused make either kept (recorded the same way) or raised only when the queue is full and
`tb_pc9821_kbd_overrun_break` asserting that; or (b)/(c) a fail-first bench with expected values
from the datasheet (b) or `serial.h` (c) kills a mutant restoring drop-newest or depth 16; and
the IRQ1 re-poke follows such a capture (a fail-first `tb_pc9821_kbd` row counting
the interrupts while a byte stays unread), or is recorded as NP2kai's in the same paragraph.
