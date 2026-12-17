# Re-run probe2 /WIPE and /RDBACK with a real blank and a valid restore.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The committed `/WIPE` captures are not valid for W3, W4C and W6: W3 wrote a mode-register
read-back to 0x68 instead of blanking the display (`docs/probes/WIPE-XE10-RWIPEKIT-S01.TXT:172`
`0068=18 -> blank 18 readback=18`), the restore replayed the write-only 0x7C/0x68/0x6A
read-backs (leaving the GRCG on), and the W4C/W6 stamps included the printing. The probe is
fixed (`tools/hwprobe/probe2/probe2.s`: W3 blanks through INT 18h AH=41h/40h and prints 00A0;
0x7C and 0x6A are restored as commands, 0x68 is never written, `/RDBACK` puts 0x7C to 00; the
W6 base is taken after the print), and `wipe_decode.py` marks the old W3 rows VOID and flags the
old 0x7C=FF replay. **Test:** probe2 `/WIPE` and `/RDBACK` on the core, then the Xe10, the same
binary, after a fresh boot (`wipe_decode.py --core` reads the core's run). **Done when:** both
captures are committed and the W3, W4C and W6 claims cite them.
