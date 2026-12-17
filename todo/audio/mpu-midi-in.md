# MPU-PC98II: MIDI IN.

- Status: **WORK**
- Theme: audio

**WORK** (UART-mode input) / **UNVERIFIED (INFERRED)**
(intelligent-mode input). Separate from the play sequencer (`todo/audio/mpu-play-mode.md`): this is the
receive path. Now: `UART_RXD` is an input port of `z486_mister.sv` (`input         UART_RXD,`)
read nowhere. `src/pc9821/core/pc9821_mpu.sv` has `output wire uart_tx` and no receive pin; its
receive queue `rq` (`RQ_DEPTH = 128`) takes only the bytes the device makes itself: the ACK, the
request-data byte, clock-to-host and 0xFC
(`rq_push     = (cmd_ack || rqd_pend || hclk_fire || fc_pend) && !rq_full;`,
`rq_push_byte = cmd_ack ? 8'hFE : rqd_pend ? rqd_byte : hclk_fire ? 8'hFD : 8'hFC;`), so a
receive source joins a four-way push arbitration. Status bit 7 is `!pend_now`
(`{!pend_now, tx_busy_level, 6'b000000}`) and `irq  = pend_now && !rq_repoke`, so bit 7 can
only report the device's own bytes and no MIDI byte from MidiLink or an MT32-Pi reaches the guest.
`pc9821_system.sv` instantiates `u_mpu` with `.uart_tx` and `.irq` only; `z486_mister.sv` routes
the line out as `UART_TXD = ... uart_midi_mode ? mt32_uart_tx : ...` (uart_mode 3 = MIDI).
Reference: NP2kai queues every byte its MIDI-in device delivers, in any mode, with no framing:
`mpu98ii_callback` (`cbus/mpu98ii.c:1228-1260`) loops
`while (r.cnt < MPU98_RECVBUFS && cm_mpu98->read(...))`, calls `mpu98ii_int()` when the queue
was empty, then `setrecvdata` (:198-206, drops when full; the queue is 128 bytes,
`cbus/mpu98ii.h:6`). Status bit 7 (`MIDIIN_AVAIL`, :35) is set only while
`r.cnt == 0 && intreq == 0` (:1129-1131). A data read pops one byte and re-raises the IRQ while
a byte remains, else `pic_resetirq` (:1078-1112). The core's existing queue/IRQ rules already
match these (comments at `pc9821_mpu.sv:508` `raises the IRQ on every enqueue`), so input only
adds a push source. NP2kai does not model intelligent-mode recording (Rec under
`#if 0`, :461-466). MAME's `mpu401_device` runs the MCU firmware and only wires `midi_rx_w` to a
port bit (`src/devices/machine/mpu401.cpp:91, :233-241`), so it is no byte-level reference.
Unknown: what the real MPU-PC98II delivers in intelligent mode (timing bytes, 0xF8/0xFC marks,
which commands enable it). The Roland MPU-401 Technical Reference Manual covers it (the scan at
https://www.shot.org/mirrors/misc/mindcandydvd.com/pub/drivers/Roland/MPU-401%20technical%20reference%20manual.pdf
has no text layer; read it by OCR) and the facts stay unwritten here until read. Also
unverified: whether MidiLink sends MIDI-in data back on the user-port UART, and at what baud
(its README names only `MIDI_BAUD = 38400` for ao486,
https://github.com/bbond007/MiSTer_MidiLink); with an MT32-Pi the Pi has no MIDI source, so the
RX is unused there (`pc9821_mt32pi_link` owns the user port). Software: none known; sequencers
that record or echo, and setup programs that identify a Roland module with a SysEx data request
and wait for the reply, are the likely users. `docs/user/hardware.md` (MIDI section) does not
say input is absent. Implement: a 31250-baud 8N1 receiver on `clk_sys` (mirror of
`src/common/uart_tx_V2.v`: 2FF synchronizer on `UART_RXD`, mid-bit sampling, start-bit edge
detect, no cross-domain use of the raw pin), gated by `uart_midi_mode` and an MT32-Pi absent/Off
(otherwise the line is idle or ignored), pushed into `rq` as a fifth source beside
`cmd_ack`/`rqd_pend`/`hclk_fire`/`fc_pend` (resolve same-cycle collisions as R4 at
`pc9821_mpu.sv:486` `R4: an ACK and a tick in one cycle each get a` does: one byte per cycle,
the other owed); the receiver is reset with the MPU (`reset` includes `!mpu_present_r`). Add the
new pin crossing to `docs/dev/clock-domains.md` (next to row A12) and
`tools/timing/cdc_baseline.json`, and the receiver's one-cycle strobe under
`docs/dev/single-cycle-event-discipline.md`.  **Done when:** a new section of
`tests/pc9821/tb_pc9821_mpu.sv` (fail-first: the pin is absent and the read returns the latch
today) drives 31250-baud frames on a new `midi_rx` input and expects, per NP2kai above and not
from our RTL: status 0x00 bit 7 clear after the first byte, bytes read back from 0xE0D0 in
order, the IRQ raised on the first and re-raised while bytes remain, bit 7 set and the IRQ
dropped after the last read, a full queue dropping the extra byte, and (with `uart_mode` set by
0x3F) the same; framing-error and glitch (< half bit) frames are discarded; two clocks (50 and
100 MHz) see the same bit time as the existing `tb_mpu_rate_probe`; `docs/user/hardware.md` says
what input works (UART mode and what MidiLink returns, once measured); intelligent-mode input
framing is implemented from the manual with its own rows, or listed under Known issues in
`docs/user/troubleshooting.md`.
