# The Windows key in Windows 95.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

In Windows 95 (4.00.950) on the core, the left Windows key (E0 1F) did not open the Start menu; a mouse click
did. The core sends the Windows keys only after the guest's 0x95 0x03 command (`tb_pc9821_kbd_winkeys`).
Whether this Windows sends it is unknown. Its keyboard INF lists one type, `NEC PC-9800` series.

**Done when:** a log of the 0x41 writes during a Windows 95 boot shows whether 0x95 is sent, and with which
parameter. If it is, the missing key is a fault to fix. If not, the Known issues line in
`docs/user/troubleshooting.md` says that Windows 95 does not use the key.
