# Why some titles fail

Diagnosed causes behind entries in the [compatibility list](../user/compatibility.md), for developers.
Titles with their own open item are under [`todo/`](../../todo/README.md) and are not repeated here.

| Title | Cause | Evidence |
|---|---|---|
| Mid-Garts | The -86 board's timer A flag is still set after boot and holds IRQ12, so the music driver's timer B interrupts never arrive. A real Xe10 freezes too. | `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`, `docs/probes/XAUTO2-XE10-OPNIRQ2.TXT` |
| Yaksa | Probably the same as Mid-Garts. | Not tried on an Xe10 |
| Cybernetic Hi-School | Works because a YM2608 write of 0x29 = 0 is dropped while 0xA460 bit 0 is clear. Its timer interrupts need that. | `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`, rows CA and CB |
| Star Cruiser 2 | Open: stops on the first intro text. It needs EMS; without EMM386 it stops with "invalid interrupt 67H". | NP2kai stops on the same page |
| Ginga Eiyuu Densetsu | Open: black screen. Its IPL's boot-drive check or self-modifying code are suspected. | None yet |
| Daiva Story 7 | A real-mode LODSW at offset FFFF raises #GP on a 286 or newer. | Not confirmed on an Xe10 |
| Brah - Choushinden | Script opcode 0x67 (BRAH.COM 6EE9) takes a palette-cycle list pointer; FFFF means none, but the handler still scans it with LODSW at DS:FFFF (6F10). 60 of the 104 battle scene records (`BRAH.001` table at 0x64C4, every attack, special and defeat record) carry FFFF. Under a V86 memory manager (VEM486, EMM386) the first battle action stops with #GP. The manual asks only for XMS (2 MB); with HIMEM.SYS alone the attack completes and its palette effect plays. Preinstalled images that load VEM486 need that line replaced by HIMEM.SYS | Static: `BRAH.COM`, `BRAH.001`; manual p. 4 (i386, XMS 2 MB). The reference Xe10 faults identically under VEM486 (EIP 6F10, SI = FFFF) and plays the attack with HIMEM.SYS only |
| Gambler Jikochuushinha | LOCK MOV is an invalid opcode on a 386 or 486. | Not confirmed on an Xe10 |
| Jotunn | Needs an 8 MHz-family machine: it reads port 0x42 bit 5 at boot. | The Xe10 reads 0x42 = 0x94; NP2kai runs it at a 1.9968 MHz base clock |
| Das Schwert des Paracelsus | Its PAM.Z98 script lacks the end mark, so the game reads on into old memory. | With the byte added, 110 of 110 starts worked |
| Konpeki no Kantai | It compares a checksum of F800:0000-7FFE with the one its installer stored. | `KONPEKI\PRACTICE.DBF` on the disk; a real Xe10 shows the same message |
| TFX | Under VEM486 the machine restarts as DOS/4GW loads. Without VEM486, DOS/16M leaves a garbled screen and the machine hangs. | A real Xe10 does both. Under VEM486 the core showed VEM486's #GP screen (int 0Dh at 151E:00000088) before a restart; one Xe10 attempt restarted without it |
| Policenauts | With Sony's CD driver the game checks the drive before the song has ended, then skips the next track. | NP2kai does the same |
| Rusty | OP.COM stops the voice after searching every drive letter, so the cut depends on how fast empty floppy drives answer. | The Xe10's side is not captured; the logo wipe is in `docs/probes/RWIPE-XE10.TXT` |
