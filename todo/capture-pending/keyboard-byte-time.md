# Keyboard link byte time.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`pc9821_kbd` paces KEY bytes one per
`XFER_TICK_CYCLES = SYS_CLOCK_HZ / 1280` (781 us, `pc9821_kbd.sv` header: "XFER_TICK_CYCLES =
26'(SYS_CLOCK_HZ / 1280)"; `pace_div` is loaded only on `deliver_key`). Command RESPONSE bytes
are not paced: `deliver_resp = can_deliver && (resp_count != 2'd0)` has no `pace_ready` term,
and the status RXRDY rises at once on the 0x41 write, so a guest that reads FA A0 80 back to
back gets the three bytes one read apart. The comment's derivation is off: NP2kai
`io/serial.c:154` `keybrd.xferclock = pccore.realclock / 1920;` is in CPU clocks, so one byte
per 1/1920 s (521 us), not 1/1280 s; the 1280 coincides with the Xe10 measurement below, not
with NP2kai. The link is 19200 bps, 11-bit frames, about 573 us / 1,745 bytes/s (undoc98vol2
io_kb.txt). **Xe10 measurement** (XE10M `/KBDK`, `tools/hwprobe/xe10t/sec_kbdk.inc`; two runs,
PIT counts at 2.4576 MHz, `CAL` rows give 49160 PIT per 6145 ARTIC per 20 ms): after a 0x41
write the first byte arrives 4638-4946 counts later (1.89-2.01 ms); the gap between consecutive
response bytes is 1844 and 1846 (0x9F, FA A0 80, run 1), 1848 and 1848 (0x9F, run 2), 1893/1899
(0x99, FA FB), 1920/1898 (0x9D 60, FA 04): 750-781 us, 1,280-1,333 bytes/s. The loop polls, so
each gap carries up to one poll period of error. Also measured (`XAUTO2-XE10-KBDK.TXT:28-64`,
run 1 alike): 0x9F FA A0 80, 0x99 FA FB, 0x9C FA, 0x9E and 0xA0 FC, and 0x9D 60 FA then FA 04,
all of which the core gives (`tb_pc9821_8251`; the 0x9D 60 state byte is `{4'd0, lock_flags}`).
0x96 and 0x95 answer a single FC each on the Xe10; the core keeps the PC-9801-119 answers so
the Windows keys work (`docs/dev/policies.md`, fixed design decisions). Affected software:
none known for the byte time; the ITF identity burst (0x00 then 0x9F, `tb_pc9821_kbd_codes`) reads FA A0 80 and must keep doing so. The status
port's transmitter bits are a third question: the core ORs TxRDY, TxE and DSR into every 0x43
read (`pc9821_kbd.sv:638` `assign dout     = a0 ? (status_reg | 8'h85) : rx_latch;`, NP2kai's
constant), where the KBDK rows read the status right after the command byte as `st0=80`
(`tools/hwprobe/xe10t/sec_kbdk.inc` `qk_xfer`: `out 0x41` then `in al, 0x43`) and time the
transmitter in a `tx=` column (84-158 PIT counts in the CMD96 rows). Before a command both
machines read 85 (the STATE line, `docs/probes/XAUTO2-XE10-KBDK.TXT:25` `st43=85`); after a
0x41 write the Xe10 reads 80 until TxRDY returns, while the core reads 87 at once. **The XAUTO capture** (run 1
`docs/probes/XAUTO-XE10-KBDK.TXT` the same; decoded by `xe10t_decode.py`'s `kbdk`;
`docs/probes/XAUTO2-XE10-KBDK.TXT:28-64`) repeats every answer above (`:28` `X KBDK CMD96
st0=80 tx=158 b=FC`, `:44` `X KBDK CMD9F st0=80 tx=82 b=FAA080`, `:50` `X KBDK P60 st0=80 tx=80
b=FA04`, `:52` `X KBDK CMD95 st0=80 tx=85 b=FC`) and the
byte times (first byte 4638-4946 PIT counts after the write, 1.89-2.01 ms; the bytes of one
answer 1848-1899 apart, 752-773 us), and adds the status: 0x43 reads `st0=80` at once after
every 0x41 write and TxRDY returns 80-158 counts later (33-64 us, one poll included), where the
core reads 87 at once. So the core diverges on the unpaced answer bytes and on the immediate
TxRDY. **Next:** (1) the gap and first-byte
latency also
hold for key bytes only if the keyboard MCU sends make/break at the same rate: run `/KBDK`
extended with a section that polls 0x43 and logs PIT counts of 8 key presses made at once (a
chord, held for 1 s) to give the keyboard-originated byte gap (a person at the Xe10); (2) owner
decision: the constant stays 1280 if the measurement stands (it is within 4% of the 750-781 us
gaps and costs nothing); pacing the responses and the 1.9 ms write-to-first-byte latency would
add guest-visible latency, so they are raised, not decided, here. **Done when:** the 0x43 TxRDY/TxE bits follow the
`st0=`/`tx=` columns (a fail-first status read before and after a command write), and the owner has recorded the
response-pacing choice; a pacing change gets a bench in the style of `tb_pc9821_kbd_pace`
asserting the 0x9F bytes arrive one tick apart with the tick from the capture.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: Databook keyboard interface: uPD8251A on the host side; async serial 19.2 kbps, 8 data bits, 1 start, 1 stop, ODD parity (11-bit frame, about 573 us/byte).
- hobbyist page or inference, https://geekhack.org/index.php?topic=110094.msg3164146: A real PC-9821 119-type keyboard returns an extra 0xFB ('not ready') byte before the FA ACK on its first command after a cold start;
