# Keyboard: held keys re-sent after an 8251 reset.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

After the keyboard's 8251 reset (0x43 <- 3A..32) the core sends nothing until a key changes
(`tb_pc9821_kbd_warmreset`). NP2kai sends the make code of every held key again
(`io/serial.c:118-119`, `keystat.c:401`); MAME clears the key state. Affected: a game that resets the keyboard
while a direction or shot is held; none known broken.

**Xe10 test** (core first): hold a key, reset the 8251, and poll 0x43/0x41 for 100 ms, logging each byte with
its ARTIC time.

**Done when:** the capture is committed and the core follows it with a fail-first row in
`tb_pc9821_kbd_warmreset`.
