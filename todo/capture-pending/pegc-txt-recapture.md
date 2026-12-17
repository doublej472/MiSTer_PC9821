# Re-capture PEGC.TXT with a fixed pegcwatch.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`docs/probes/PEGC.TXT`
(the DOOM run) is not valid evidence for its INT 18h counters or its BASE/POST rows: the kit
that made it wrote its INT 18h counters through the caller's DS, printed a BASE buffer nothing
filled and stale INT 18h data as POST, sampled on INT 1Ch (on the PC-98 the timer/calendar BIOS
call, not a periodic tick), clobbered the upper halves of EAX/EBX/ECX in the interrupted program
and double-counted an ARTIC low-word wrap (`todo/probe-corrections/artic-read-wrap.md`). The kit is fixed
(`tools/hwprobe/pegcwatch/pegcwatch.s`: the INT 18h hook addresses its data through CS,
`inc     word ptr cs:[i18_seen]`; BASE and POST measured; 32-bit saves; IRQ0/VSYNC samplers;
the high/low/high ARTIC reader), and `pegcwatch_decode.py` reads V=1 captures as such and
refuses the engine verdict, the engine-use detection being blind on the Xe10, where
0xE0104-0xE019F and port 0x6A always read 00. Any bench or doc that cites PEGC.TXT's
I18*/BASE/POST fields waits for the re-capture, which also needs a V=2 run. Still open in the kit: the HOOK/VEC rows print without the
PEGCWATCH marker (`msg_vec`), so the decoder's vector check is dead. **Test:** pegcwatch
under DOOM on the core, then on the Xe10, the same binary. **Done when:** both captures are
committed and every claim citing PEGC.TXT's counters or BASE/POST rows cites the new ones.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://www.satotomi.com/sl9821/sl9821_tec5.html: The SL9821 page documents the PEGC MMIO map from E0000h: E0100h bit0 packed(0)/planar(1);
