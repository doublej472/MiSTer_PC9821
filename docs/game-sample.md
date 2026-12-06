# The release game sample

The representative sample a release validates on (`AGENTS.md` "Releases";
[`mister-testing.md`](mister-testing.md#game-test-sets)): hard-disk, CD and floppy titles, the
mouse-driven and CD-audio ones, 256-colour ones, the titles a recent change could affect, every open
lead, and Windows 95. Each title is a row of [`user/compatibility.md`](user/compatibility.md), which
holds its media, its status and the setup it needs; the Setup column here says only what the run has
to do or mount. A release keeps a screenshot for every title below, and a title that leaves the
compatibility list leaves this one (`tools/check_game_sample.py`).

Categories: `hdd`, `cd` and `floppy` (the medium), `mouse` (driven by clicks), `cd-audio`,
`256-colour`, `win95`, `change` (a title a recent change could affect: audio levels, disk swaps,
the DX386 extender or EMS) and `lead` (an open lead in the compatibility list).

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
| Policenauts | cd, cd-audio, lead | PATACD.SYS and MSCDEX |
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
