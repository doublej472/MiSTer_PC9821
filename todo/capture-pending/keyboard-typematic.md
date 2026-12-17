# Keyboard 0x9C: typematic delay and rate.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core honours only the
value 0x70 of the 0x9C parameter and ignores the rest. `src/pc9821/input/pc9821_kbd.sv` ACKs
both bytes (`8'h9C: begin repeat_inhibit <= (din == 8'h70);`, the opcode arm
`8'h95, 8'h9C, 8'h9D: begin cmd_opcode <= din;`) and times every typematic with the fixed
parameters `REPEAT_DELAY = SYS_CLOCK_HZ / 2` (500 ms) and `REPEAT_INTERVAL = SYS_CLOCK_HZ / 20`
(50 ms); a break+make pair is sent per interval (`rep_pend <= 2'd2`). The references: NP2kai
`keystat.c:213` and `:246-247` (`keyctrl.keyrep = dat;` after FA), `:36` (power-up
`keyrep = 0x21`), `:283-284` (`if (keyctrl.keyrep != 0x70 && ...)`: 0x70 is "STOP AUTO REPEAT",
every other value repeats at the configured `keyrepeat_delay`/`keyrepeat_interval`, so the
parameter's delay and rate fields are never decoded); MAME `src/mame/nec/pc98_kbd.cpp:284`
hard-codes `typematic_start(..., 500 ms, 60 ms)` and its header (lines 15-16) lists typematic as
unmodelled ("break and make alternate", "depends on RTY?"). undoc98vol2 `io_kb.txt` (9Ch; not in
the local tree, not re-read here) is recorded in the RTL comment as defining bits 6,5 as the
delay and bits 4-0 as the speed, which makes 0x70 a 1000 ms delay rather than "inhibit"; no
capture decides between the two. Affected software: none known (a program that sets 0x9C 0x70 to
stop repeat is the only caller the references model; the BIOS does not alter the default), so
the question is fidelity, not a failing title. No valid capture exists (the "keyboard logs" comment in `tests/pc9821/tb_pc9821_8251.sv`,
`s9C r00FA s70 r00FA`, has no committed source).

**Xe10 test (needs a person at the keyboard).** `XE10G /KBDR` (`tools/hwprobe/xe10t/sec_kbdr.inc`,
run sheet `tools/hwprobe/xe10t/README.md` "XUNI2", image from `tools/hwprobe/xe10auto/mkauto.py --xuni2`):
for no parameter and for P = 00 20 40 60 70 21 3F 7F it resets the keyboard, sends 0x9C and P, then
logs every byte with its ARTIC time while the A key is held for 3 s. It waits 52 us after RxRDY
before every read (the PC-9800 technical data book's minimum is 37 us) and resends a 0x9C or
parameter answered FC or nothing (`try=`). On the core every command ACKs on the first send
(`docs/probes/core/XUNI2-CORE-ccfd6d047s1-KBDR.TXT`). Its predecessor's Xe10 run
(`docs/probes/XUNI-XE10-KBDR.TXT`) is inconclusive: it read each byte as soon as RxRDY rose, 0x9C
answers FA, FC or FF erratically and several rows caught no key; its default rows show one repeat at
about 498 ms, then nothing within 4 s.
Meaning: delay and interval identical for all P except 70 = the keyboard ignores the fields and the
RTL (500/50 ms, 0x70 inhibit) is right apart from the measured constants; delay varying with bits 6-5
and interval with bits 4-0 = undoc98's decode holds and 0x70 is NOT an inhibit; no repeat at all on
any P = this keyboard has no programmable typematic. The default rows fix
`REPEAT_DELAY`/`REPEAT_INTERVAL` whatever the outcome. **Done when:** the capture is committed under `docs/probes/`, its decoder
(`xe10t_decode.py`, with `--selftest`) checks the section, and the RTL follows it: delay and
interval decoded from the parameter by the measured table (a compile-time table, not a runtime
mux of constants) with a fail-first bench in `tests/pc9821/tb_pc9821_kbd_repeat_inhibit.sv`'s
style (a held key; a 0x9C write of each captured P; the make-to-first-repeat and
repeat-to-repeat clk counts quoted from the capture rows, 0x70's expected result from the
capture). `tb_pc9821_8251`'s 0x9C 0x70 and 0x9C 0x21 checks are updated to the measured result,
and the item closes. If the Xe10 keyboard ignores the parameter, the RTL stays and only the
default constants follow the measurement.

The core keeps NP2kai's reading (0x70 stops repeat, other values ignored) until the rows decide.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/mamedev/mame/master/src/mame/nec/pc98_kbd.cpp: MAME's current pc98_kbd.cpp (119 keyboard variant) decodes 0x9C as: bits 6:5 = delay {00=250 ms, 01=500, 10=500, 11=1000 ms}, bits 4:0 = repeat rate (slow 11111 to fast 00001), and notes 'win95: sets 0x70 at startup by default, 0x51 at shutdown'.
- hobbyist page or inference, https://github.com/tmk/tmk_keyboard/wiki/PC-9801-Keyboard: TMK PC98-USB converter wiki and firmware: '9Ch 70h' is the 'inhibit key repeating' command on newer PC-98 keyboards.
