# 86-PCM: an acknowledge under the threshold leaves bit 4 set on the Xe10, and the core clears it.

- Status: **CAPTURE-PENDING**
- Theme: audio

Batch D4's `/LATEP` raised the FIFO interrupt by starting playback 127 bytes under a 128-byte threshold, then wrote
0xA468 with bit 4 clear (A7). On the Xe10, bit 4 and slave IRR bit 4 stayed set in 62-64 of 64 trials, from the
first read to 20.5 us after the write, and an INTA entered with the flag set in 63-64 of 64
(`docs/probes/D4-XE10-LTP.TXT:32`-`:90`). The core cleared the flag and the request at the write (`hi=0`, `own=0`,
`docs/probes/core/D4-CORE-xl1-s2-LTP.TXT:28`-`:86`): `pc9821_pcm86` clears `irq_pending` on any bit-4-0 write.

PCMTRK's acknowledge, on a FIFO drained down to the threshold, read bit 4 clear right after it
(`docs/probes/LNX-XE10-SND-PCMTRK.TXT:1222` `in A468 =A2`). NP2kai sets the flag again on any 0xA468 write while the
count is at or under the threshold (`cbus/pcm86io.c:97` `if (g_pcm86.virbuf <= g_pcm86.fifosize)`, `:99`
`g_pcm86.irqflag = 1;`). That fits D4 and not PCMTRK. What separates the two cases is open: the raise at the start
write against one by a drain step, the count under the threshold, or the rate (7 against 2 and 4).

A driver that acknowledges without refilling gets a second interrupt on the Xe10 under D4's conditions and none on
the core.

**Capture:** acknowledges at counts from threshold-1 down to 1, raised by the start write and by a drain step, at
rates 2 and 7, with 0xA468 read right after each.

**Done when:** the Xe10 rows settle which cases keep bit 4, and `pc9821_pcm86` follows them with a fail-first bench.
