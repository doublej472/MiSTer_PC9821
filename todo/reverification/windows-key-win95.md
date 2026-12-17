# The Windows key in Windows 95.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

In a Windows 95 (4.00.950) installation on the core, a left Windows key press (E0 1F) did not open
the Start menu, where a mouse click on Start did. The core sends the Windows keys only after the
guest's 0x95 0x03 (`docs/user/input.md`; `tb_pc9821_kbd_winkeys`), and whether this Windows ever
sends that command has not been observed. Its keyboard is set up as `NEC PC-9800` series keyboard,
the one type its keyboard INF lists.

**Done when:** a log of the guest's 0x41 writes during a Windows 95 boot shows whether 0x95 is sent
and with which parameter. If it is sent, the missing key is a fault to fix; if not, the known
issues in `docs/user/troubleshooting.md` say that Windows 95 does not use the key.
