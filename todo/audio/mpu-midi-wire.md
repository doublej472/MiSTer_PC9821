# MIDI wire capture of the MPU card.

- Status: **CAPTURE-PENDING**
- Theme: audio

The MPUTEST runs on the Xe10's
original MPU-PC98 played correctly into an SC-88 Pro (a listening check, every labelled section
as described), but what reached MIDI OUT was not recorded. Open: whether 0xFF and 0x3F send the
all-notes-off bursts NP2kai's MPU-PC98II model sends (the capture's long wait after a UART-mode
0xFF is the unACKed exit's ACK-poll timeout (`todo/audio/mpu-uart-exit.md`), not a busy period, so
nothing in it shows a burst), how many of the 200 blind `/RAW` bytes reach MIDI OUT, and whether
the running-status 0xD0 stream is byte-exact. Evidence about the older card only (`todo/audio/mpu-uart-exit.md`).
*Core now:* `pc9821_mpu.sv` pushes 16 x `Bn 7B 00` through the TX queue
(`tx_push_burst`, `tx_push_byte`: `(8'hB0 + {4'd0, burst_ch}) / 8'h7B / 8'h00`) for 0xFF and for
0x3F, and none for the UART-mode 0xFF. *Sources:* NP2kai `cbus/mpu98ii.c`
`sendmpureset` (:247-258) is called by `mpucmd_3f` (:471-477) and `mpucmd_ff` (:627-634);
DOSBox-X `mpu401.cpp` sends none; the Roland MPU-401 Technical Reference Manual names no MIDI
OUT bytes for either command. So the burst is NP2kai's behaviour only, and no hardware source
settles it, nor the `/RAW` loss count (the capture holds
`RAWW n=00C8 t=00004C st=FF`, `docs/probes/MPUTEST-XE10.TXT:69`: the 200 writes took 76 ticks of
3.255 us, about 1.24 us per byte: `do_raw` writes them with a bare `out` loop and never polls
DRR, so the time is the host's blind-write cost and the card paced nothing; at 320 us a byte on
the line most of them are lost or overwritten, and the survivors show only on the wire). Software affected: none known; the burst only silences stuck notes after a reset, and a
card that sends none leaves a synth's held notes sounding. *Xe10 test (no new probe; MPUTEST
already has the sections).* Cable the MPU-PC98's MIDI OUT to a USB-MIDI interface on a Linux
host (or any raw MIDI capture; the SC-88 Pro may stay on the thru). Run 1: on the host
`amidi -p hw:N,0,0 -a -c -r WIRE1.BIN` (`-a -c` keep 0xFE/0xF8), then on the Xe10 in plain DOS
with no MIDI driver `RUNMPU BYTES` (= `MPUTEST /BYTES /O:MPUBYTES.TXT`); stop amidi after
`MPUTEST /BYTES DONE`. Run 2, a fresh capture: `RUNMPU` (= `MPUTEST /RAW /O:MPUTEST.TXT`, about
75 s, the default flow) into `WIRE2.BIN`. Record both `.TXT` files and both `.BIN` files under
`docs/probes/`, then
`python3 tools/hwprobe/mputest/mputest_decode.py MPUBYTES.TXT --wire WIRE1.BIN` (and
`MPUTEST.TXT --wire WIRE2.BIN`). Reading: the verdict `matches model manual` (byte-exact or
message-level) means the card sends the bursts at 0xFF and 0x3F, as the core does: close the
burst question; `matches model quiet` means 0xFF/0x3F send nothing: the burst is NP2kai's
invention and the core drops it (a fail-first `tb_pc9821_mpu` row, expected values from the
capture); `matches no model` means read the first-difference lines (a burst on 0xFF only, a
different length, a lost or altered byte) and add a model to `wire()`. Message-level `messages`
with a byte difference only means running status was re-inserted by the capture path (USB-MIDI),
so judge the 0xD0 stream by messages. For `/RAW` the decoder lists the 7D SysEx lengths that
survived; fewer than 200 bytes or an `(unterminated)` SysEx gives the loss count and place (the
card's finite UART loss pattern). A card whose capture shows a burst also repeats the question
for the MPU-PC98II (`todo/audio/mpu-uart-exit.md`), since this card is the older one. **Done when:**
`amidi -p hw:N,0,0 -a -c -r` captures `mputest /BYTES` and `/RAW` on the card's MIDI OUT and
`mputest_decode.py --wire` reads it, the captures are in `docs/probes/`, and the core's burst on
0xFF/0x3F and the `/RAW` expectation follow the verdict with a fail-first `tb_pc9821_mpu` row
(expected bytes from the capture).
