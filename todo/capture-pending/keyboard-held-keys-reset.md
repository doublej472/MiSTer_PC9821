# Keyboard: held keys re-sent after an 8251 reset.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

After the keyboard
8251 reset (0x43 <- 0x3A..0x32) the core sends nothing until a key changes
(`src/pc9821/input/pc9821_kbd.sv:366` `keystat_resendstat is not modelled`;
`tests/pc9821/tb_pc9821_kbd_warmreset.sv` asserts the silence). NP2kai re-sends the make code
of every held key (`io/serial.c:118-119` `keystat_ctrlreset(); keystat_resendstat();`,
`keystat.c:401` `keystat_resendstat`). Affected software: a game that resets the keyboard while
a key is held (a held direction or shot after a scene change); none known broken. **Xe10 test**
(a hwprobe row, core first): the operator holds a key, the probe resets the 8251 and polls
0x43/0x41 for 100 ms, logging every byte with an ARTIC stamp. **Done when:** the capture is
committed and the core follows it with a fail-first row in `tb_pc9821_kbd_warmreset`, whose
header then cites `keystat_resendstat` and the capture.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- hobbyist page or inference, https://geekhack.org/index.php?topic=110094.msg3164146: A real PC-9821 119-type keyboard returns an extra 0xFB ('not ready') byte before the FA ACK on its first command after a cold start;
- reference book, https://raw.githubusercontent.com/mamedev/mame/master/src/mame/nec/pc98_kbd.cpp: MAME's pc98_kbd.cpp does a reset_key_state() and typematic_stop() on the reset byte 0xFF and keeps no held-key re-send.
