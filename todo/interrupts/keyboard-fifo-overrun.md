# Keyboard receive FIFO overrun: which byte is lost.

- Status: **WORK**
- Theme: interrupts

**Settled by the Xe10-matching policy (ce67148b3): option (d), and IRQ1 raised once per byte.** The Xe10's
answers wait on the handshake with no host-side queue and no OE (OVF), and it enters IR1 once for an unread byte
(RPT). The answer pace is the keyboard's own timing, outside the CPU IO port timing option: it is matched to the
Xe10, erring faster, after this release, under a device-timing option to be added
(`todo/owner-decisions/trade-rows-raised.md`, question 3), and (d) ships with the pacing of
`todo/capture-pending/keyboard-byte-time.md`. **Gate before the per-tick re-raise goes:** the EMM386 case that
commit 690a900da fixed is run on the core without it. The Xe10 runs EMM386 with one entry, so a freeze there
is a separate core difference to find first. If it cannot be found, the re-raise goes back to the owner as a
game-breaking case. The waived rows with no capture (RxEN/RTS gating, the 0x43 command rule, 0x99's answer)
stay as NP2kai has them.

`pc9821_kbd.sv` queues 16 bytes. When full it drops the new byte and sets OE. A key release is never lost,
because each held key reserves a slot (`tb_pc9821_kbd_overrun_break`), so no key can stick; with many keys
held, OE can therefore rise before the queue is full. NP2kai also drops the new byte, at 128
(`io/serial.c:137-150`, `io/serial.h:8`). The uPD8251A has a one-byte register and overwrites the old
character (data sheet). undoc98 (`io_kb.txt`) says OE does not occur while the handshake is kept. Affected: only
a guest that leaves 16 bytes unread; none known.

**Measured** (`XE16P /KBDI`): with eight 0x9F answers left unread, the Xe10 hands back one byte, FA, with status 87
and no OE (`docs/probes/D3-XE10-KBDI.TXT:31` `X KBDI OVF n=1 b=FA s=87`); the core hands back three, FA A0 80
(`docs/probes/core/D3-CORE-rc17-s5-KBDI.TXT:27`). The keyboard is not queued ahead of the host: it waits on the
handshake. With one answer unread and IR1 open for 50 ms, the Xe10 enters once (`docs/probes/D3-XE10-KBDI.TXT:33`
`RPT st=87 n=1 storm=0`); the core enters 64 times, every 781 us (`docs/probes/core/D3-CORE-rc17-s5-KBDI.TXT:29`).
The per-tick re-raise in `pc9821_kbd.sv` came in with commit 690a900da for an EMM386 freeze, so it is not removed
without the owner: removing it follows the capture and risks that regression. The answer pacing behind the single
byte ties to `todo/capture-pending/keyboard-byte-time.md`.

**Options:**

- (a) Keep it, and record the depth and the early OE as deliberate differences (or raise OE only when the
  queue is full).
- (b) Drop the oldest byte, as the chip does; the reservation needs rework.
- (c) 128 bytes, as NP2kai; 112 more bytes of storage.
- (d) Follow OVF: no host-side queue for answers; the keyboard holds each byte until the handshake (needs the
  byte timing of `todo/capture-pending/keyboard-byte-time.md`).

**Other differences waived in the same block:** no receiver gating by RxEN or RTS; every 0x43 write after an
internal reset is taken as a command; 0x99 answers FA FB where NP2kai answers FC; and while a byte is unread
IRQ1 is raised again every 781 us, after NP2kai's `keyboard_callback`; the Xe10 raises it once (RPT above).

**Xe10 test:** `XE16P /KBDI` (`tools/hwprobe/xe10t/sec_k16p.inc`): `OVF` leaves eight 0x9F answers unread and
reads every byte with 0x43 before each (OE, the depth); `RPT` leaves one answer unread, opens IR1 for 50 ms and
counts the entries with their times.

**Done when:** the EMM386 case of 690a900da passes on the core without the per-tick re-raise; (d) and the
single IRQ1 entry ship with fail-first rows from OVF and RPT, with the answer pace; and the waived rows are in
`docs/dev/pc9821-port-status.md`.
