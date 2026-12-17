# The release game sample

The titles a release is checked with, by eye, on real hardware
([how the test sets work](mister-testing.md#game-test-sets)). A release keeps a screenshot for every
title below.

Each title is a row of [`user/compatibility.md`](../user/compatibility.md), which holds its media,
status and full setup. The Setup column says only what the run must do or mount.

After an edit, run `python3 tools/mister/check_game_sample.py`. It fails if a title is not in the
compatibility list or a category has no title. It reads every table row on this page as a title, so
keep other tables out.

Categories:

- `hdd`, `cd`, `floppy`: the medium.
- `mouse`: driven by clicks.
- `cd-audio`, `256-colour`, `win95`: the feature it exercises.
- `change`: a recent change could affect it (audio levels, disk swaps, the DX386 extender, EMS).
- `lead`: an open lead in the compatibility list.

| Title | Categories | Setup |
|---|---|---|
| Touhou 5 (Mystic Square) | hdd | Sound select, then the title and demo; byte-comparable across releases |
| Rance 4.1 | hdd, 256-colour | |
| Taikou Risshiden II | hdd, mouse | Display selector and settings box take mouse clicks |
| SimCity 2000 DX | hdd, mouse, 256-colour | The vendor boot floppy, with no memory manager and no mouse driver; 640x480 |
| Wolfenstein 3D | hdd | No memory manager, as the image ships |
| Brandish 2 - The Planet Buster | hdd, mouse | Reads the bus mouse itself; click Game Start |
| Winning Post 2 Plus | hdd, change | EMS: VEM486 + VEMEMM.SYS enabled |
| DOOM (installed on the hard disk) | hdd, change | HIMEM only, no EMM386 or VEM486 |
| Metajo SP | hdd, lead | Run from an NEC MS-DOS boot with HIMEM |
| Olivia's Mystery | hdd, lead | VEM486 /U and QMOUSE |
| Strike Commander Plus | cd, hdd, 256-colour, change | Its CD mounted |
| Sangokushi V | cd, hdd, change | EMS; the Oak CD driver and MSCDEX |
| Psychic Detective Series Vol. 1 - Invitation | cd | Boots from the CD boot floppy |
| Psychic Detective Series Vol. 2 - Memories | cd, cd-audio, mouse | Boots from the CD boot floppy |
| Toushin Toshi II - Soshite, Sorekara | cd, cd-audio | CD mounted beside the hard disk |
| F-117A Nighthawk Stealth Fighter 2.0 (256-color version) | cd, hdd, 256-colour | Answer the setup questions with n |
| Race into Space - Uchuu e no Chousen | cd, hdd, mouse, change | HIMEM only: its DX386 extender refuses V86 mode |
| Policenauts | cd, cd-audio, lead | NECCDD.SYS (the Oak OTI-011 driver) and MSCDEX |
| Star Cruiser 2 | cd, lead | Boots from the game disk; the CD mounted |
| Dead of the Brain | floppy | Disk A in drive 1, Disk B in drive 2 |
| Ys | floppy | |
| Quarth | floppy | |
| Cruise Chaser Blassty | floppy | Answer n to the animation prompt |
| Sorcerian | floppy, change | The user disk swapped into drive 2 from the OSD |
| Zavas II | floppy, change | The Opening disk swapped into drive 1 from the OSD |
| Romancia | floppy | Floppy mode `Auto (1M)` |
| Cybernetic Hi-School | floppy, change | The boot disk, then Disks A and B; its music and drum levels follow the Xe10's volume steps |
| Solitaire Royale | floppy, lead | |
| Windows 95 (PC-98) | hdd, win95, 256-colour | HIMEM.SYS and EMM386.EXE /UMB |
