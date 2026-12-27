# Keyboard 0x9C: typematic delay and rate.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core repeats after 500 ms, every 50 ms, and takes only one value of the 0x9C parameter: 70 stops repeat,
as in NP2kai (`keystat.c:283-284`). Other readings differ: undoc98 and MAME's current keyboard
(`pc98_kbd.cpp`) give bits 6:5 as the delay (00 = 250 ms, 01 and 10 = 500, 11 = 1000) and bits 4:0 as the rate
(1F slow, 01 fast), which makes 70 a 1000 ms delay. MAME also notes that Windows 95 sets 70 at startup and 51
at shutdown; TMK's converter calls 70 "inhibit". No title is known to fail.

The first Xe10 run (`docs/probes/XUNI-XE10-KBDR.TXT`) is inconclusive: it read bytes too early, 0x9C was
answered FA, FC or FF at random, and several rows caught no key. Its default rows show one repeat at about 498
ms, then nothing for 4 s.

**Xe10 test** (a person at the keyboard): `XE10G /KBDR` (`sec_kbdr.inc`; `tools/hwprobe/xe10t/README.md`,
"XUNI2"). For no parameter and P = 00, 20, 40, 60, 70, 21, 3F, 7F it resets the keyboard, sends 0x9C and P,
and logs every byte while A is held for 3 s. The core's run is
`docs/probes/core/XUNI2-CORE-ccfd6d047s1-KBDR.TXT`.

- The same times for every P but 70: the fields are ignored and the core is right, apart from its constants.
- Delay and rate follow the bits: the undoc98 reading holds, and 70 does not stop repeat.
- No repeat at all: the keyboard has no programmable repeat.

**Done when:** the capture is committed and decoded, and the delay, rate and 70 follow it, with a fail-first
bench beside `tb_pc9821_kbd_repeat_inhibit` and `tb_pc9821_8251`'s 0x9C checks updated.
