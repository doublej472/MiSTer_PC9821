# Keyboard 0x9D: the NUM lamp bit.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`pc9821_kbd.sv` keeps bit 0
(NUM) of the 0x9D lamp command (`lock_flags <= din[3:0] & (LOCK_NUM | LOCK_CAPS | LOCK_KANA)`),
drives the NUM lamp from it and echoes it in the 0x9D+0x60 query, and `tb_pc9821_kbd_led`
expects it "as NP2kai does". NP2kai's `keystat.c` stores only CAPS and KANA and its
`getledstat()` never reports NUM. The committed KBDK captures (`XAUTO2-XE10-KBDK.TXT:48-50`)
hold only the 0x9D 60 query with the lamps as DOS left them (FA 04, which the core now gives as
`{4'd0, lock_flags}`), no lamp set; a KBDK row that sets each lamp, NUM included, and queries
after it decides whether NUM is kept (the machine echoes 01) or dropped (as NP2kai). **Done when:** the
RTL follows the decoded capture, with `tb_pc9821_kbd_led` changed first to assert the captured
query after a NUM set (fail-first if the core differs), and the keyboard paragraph of
`docs/dev/pc9821-port-status.md` cites the capture.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The PC-9800 Technical Data Book (1993) LED control section documents 0x9D followed by a second byte 7X with only a CAPS LED bit and a Kana LED bit, and the lock section only covers CAPS and kana lock.
