# Compatibility

Which games and programs run on the core, and what each needs from you. Find your title in the
tables; an empty note means there is nothing special to do.

| Section | Entries | works | works with notes | partial | fails | missing feature | not a core bug |
|---|---|---|---|---|---|---|---|
| [HDD-installed games](#hdd-installed-games) | 148 | 125 | 16 | 3 | 0 | 0 | 4 |
| [CD-ROM titles](#cd-rom-titles) | 54 | 44 | 8 | 1 | 0 | 0 | 1 |
| [Floppy titles](#floppy-titles) | 178 | 153 | 10 | 1 | 5 | 1 | 8 |

There is also a short table for [Windows 95](#windows-95) and one for
[DOS utilities and drivers](#dos-utilities-and-drivers). A title that is not listed has not been
tried, or has no result yet.

## How to read it

Every title was checked from screenshots, with the Xe10 firmware. Most were taken to the title, the
menu or the first scenes, not played through. Sound was checked for only a few.

| Status | Meaning |
|---|---|
| **works** | reached the title, menu or game and looked right |
| **works with notes** | runs, but needs an unusual setting or setup, or has a problem to know about: see its note |
| **partial** | starts, but stopped short of the game |
| **fails** | does not run |
| **missing feature** | needs hardware that neither the core nor a real PC-9821Xe10 has |
| **not a core bug** | does not run for a reason outside the core, such as a disk that cannot boot or a game that cannot run on this CPU |

| Media | Meaning |
|---|---|
| **HDD image** | a hard-disk image with the title installed. Most must be [converted](images.md#converting-hard-disk-images) first |
| **CD + HDD image** | a CD image, with DOS and a [CD driver](dos-windows.md#recommended-drivers) on a hard-disk image |
| **CD + boot floppy** | a CD image, started from the title's own boot floppy |
| **Floppy** | one or more floppy images |

## Setup many titles share

Start from the [recommended drivers](dos-windows.md#recommended-drivers). A title's note says only what it
needs beyond them or instead of them.

### Floppy disks

- When a title asks for another disk, mount it from the OSD: **Mount FDD1** is drive 1, **Mount FDD2**
  is drive 2.
- A disk that cannot boot stops the machine at `No system files`, or on a black screen. Mount it
  after DOS has started, or set **Boot order** to `SASI1`.

### EMS memory

Load both `VEM486.EXE /U` and `VEMEMM.SYS` in `CONFIG.SYS`. Without EMS these titles stop with a
message such as "not enough free memory".

### HIMEM only

Some titles refuse to start under a memory manager, often with a message about virtual-86 mode.

- **HIMEM only:** load `HIMEM.SYS` in `CONFIG.SYS`, and remove the `EMM386` and `VEM486` lines.
- **Without VEM486:** remove the `VEM486` line.

## HDD-installed games

| Title | Media | Status | Notes |
|---|---|---|---|
| 3x3 Eyes - Sanjiyan Henjou | HDD image | works | Use the mouse in the setup menu. |
| 46 Okunen Monogatari - The Shinkaron | HDD image | works |  |
| A Ressha de Ikou III HD | HDD image | not a core bug | Says there is not enough memory and asks for its boot disk, as on a real PC-9821Xe10. |
| A Ressha de Ikou IV | HDD image | works |  |
| AD&D Eye of the Beholder II - The Legend of Darkmoon | HDD image | works |  |
| Advanced Power Dolls 2 | HDD image | works | Move the mouse slowly in the setup menu: the pointer speeds up. [Mouse speed](input.md#mouse-speed) slows it. |
| Alice no Yakata III | HDD image | works |  |
| Battle Skin Panic 9821 | HDD image | works | Enter your name with the mouse, then click 終わり. |
| Big Honour | HDD image | not a core bug | Returns to DOS right after its mouse driver loads, as on a real PC-9821Xe10. |
| Brah - Choushinden | HDD image | works with notes | Needs [`HIMEM.SYS` alone](dos-windows.md#exceptions): a memory manager such as `VEM486` or `EMM386` breaks it. |
| Brandish 2 - The Planet Buster | HDD image | works | Click Game Start in the launcher. |
| Brandish 3 - Spirit of Balcan | HDD image | works | The launcher needs the mouse. |
| Brandish VT | HDD image | works |  |
| Branmarker 2 | HDD image | works |  |
| Call of Cthulhu - Shadow of the Comet | HDD image | works |  |
| Classic Road 4 | HDD image | works |  |
| Crusher Joe - Kanraku Wakusei no Inbou | HDD image | works |  |
| Cybernetic Hi-School IV | HDD image | works | Asks for the system disk in drive 1. |
| Daikoukai Jidai II | HDD image | works | Keep Disk A in floppy drive 1. Without it a red DISK ERROR bar appears. |
| Dalk | HDD image | works |  |
| Dawn Patrol - Yoake no Pilot | HDD image | works with notes | Load VEM486 with the `/U` option alone. With an address range after it, the machine stops after VEM486's banner, as on a real PC-9821Xe10. |
| Dead of the Brain 2 | HDD image | works |  |
| Devil Force Trilogy | HDD image | works | At the boot menu, press 1, then pick a game. |
| Disc Station Vol. 09-10-11 | HDD image | works |  |
| DOOM (installed on the hard disk) | HDD image | works with notes | Run it with [HIMEM only](#himem-only). Under EMM386 its extender refuses to start, as on a real PC-9821Xe10. |
| Doukyuusei | HDD image | works |  |
| Doukyuusei 2 | HDD image | works | At the boot menu, press 1. |
| Dr. Brain - Puzzle no Shiro | HDD image | works |  |
| Dr. Stop! | HDD image | works |  |
| Dracula Hakushaku | HDD image | works | Opens on a menu where you pick the sound source. |
| Dragon Knight II | HDD image | works |  |
| Dragon Knight III | HDD image | works |  |
| Dragon Slayer - The Legend of Heroes (Eiyuu Densetsu) II | HDD image | works |  |
| Dragon Wars | HDD image | works |  |
| Dungeon Master II - Skullkeep | HDD image | works | Put the key disk (Disk B) in drive 2 when it asks. |
| Edge | HDD image | works |  |
| Eisei Meijin II | HDD image | works |  |
| Elm Knight - A Living Body Armor (FD version) | HDD image | works | In the start menu, use keypad 2 to move and Space to confirm. Then it asks for Game Disk 1. |
| Eve Burst Error | HDD image | works |  |
| Farland Story - Juuou no Akashi | HDD image | works | Pick the sound source at its prompt. GS needs [MIDI](hardware.md#midi) set up. Any key skips the opening. |
| Farland Story - Kamigami no Isan | HDD image | works | Install it to a hard disk first. Pick the sound source at its prompt. |
| Final Breaker | HDD image | works |  |
| First Queen III | HDD image | works |  |
| Flame Zapper Kotsujin | HDD image | works with notes | Use `EMM386.EXE /UMB`. With the `EMM.SYS` on its disk the screen goes black and the machine restarts, as on a real PC-9821Xe10. |
| Flashback | HDD image | works |  |
| Foxy 2 | HDD image | works |  |
| Fushigi no Umi no Nadia | HDD image | works | Use the mouse in the display menu. |
| G.R. - Gravity Response | HDD image | works |  |
| Gaias Lord | HDD image | works |  |
| Gaogao! 1st | HDD image | works with notes | Set **Sound board** to `Speak Board` in the OSD, then reset. See [Speak Board](hardware.md#sound). |
| Genpei Kassen | HDD image | works with notes | Needs [EMS memory](#ems-memory). Asks for its key disk. |
| Gensei Kitan - Disc Saga III | HDD image | works |  |
| Giten Megami Tensei - Tokyo Mokushiroku | HDD image | works |  |
| Hal | HDD image | works |  |
| J. League Professional Soccer 1995 | HDD image | works | Start it from its HD Boot disk: [steps](#j-league-professional-soccer-1995). |
| Janou Touryuumon II | HDD image | works |  |
| Jinn - Eternal Hero | HDD image | works |  |
| Kakyuusei | HDD image | works | At the boot menu, press 1. |
| King's Quest V | HDD image | works |  |
| Kizuato | HDD image | works |  |
| Kono Yo no Hate de Koi o Utau Shoujo YU-NO | HDD image | works |  |
| Konpeki no Kantai | HDD image | not a core bug | An installed copy only runs on the machine it was installed on, as on a real PC-9821Xe10. Install it again on the core. |
| Kyrandia II - The Hand of Fate | HDD image | works |  |
| Lands of Lore | HDD image | works |  |
| Lemmings | HDD image | works | The view can scroll past the edge of a level into black. The minimap shows where you are. |
| Lunatic Dawn | HDD image | works | Spend all the extra points when you make a character. |
| Madou Monogatari A.R.S | HDD image | works |  |
| Mahjong Fantasia (Mahjong Gensoukyoku) II | HDD image | works |  |
| Mahjong Fantasia the 3rd Stage (Mahjong Gensoukyoku III) | HDD image | works |  |
| Makyouden | HDD image | works | Asks for Disk B in drive 2. |
| Martial Age | HDD image | works |  |
| Mega lo Mania | HDD image | partial | Reaches the Player Select screen, but no choice was accepted. |
| Metajo SP | HDD image | works with notes | Start it from NEC MS-DOS 6.20 with `HIMEM.SYS`. From its own FreeDOS it stops on a black screen after the R-FORCE logo. |
| Metal Force | HDD image | works | Also supports the [Speak Board](hardware.md#sound): choose it under **Sound board** in the OSD, then reset. |
| Microsoft Flight Simulator Version 5.0a | HDD image | works |  |
| Microsoft Space Simulator - 42-oku Kounen no Fantasy | HDD image | works |  |
| Might and Magic - World of Xeen | HDD image | works |  |
| Might and Magic III | HDD image | works |  |
| Might and Magic IV - Clouds of Xeen | HDD image | works |  |
| Might and Magic V - Darkside of Xeen (256-color version) | HDD image | partial | Reaches the title menu, but no game was started: S did nothing, and the mouse pointer jumps about. |
| Mouryou Senki Madara | HDD image | works | Start it from the DOS prompt. Asks for Game disk 1. |
| Necronomicon | HDD image | works | Runs without its CD and without a CD driver. |
| New 3D Golf Simulation | HDD image | works |  |
| Nobunaga no Yabou - Haouden | HDD image | works |  |
| Nobunaga no Yabou - Tenshouki | HDD image | works with notes | Needs [EMS memory](#ems-memory). |
| Olivia's Mystery | HDD image | partial | Needs `VEM486 /U` and `QMOUSE`. The title and demo run, but no way to start a game was found. |
| Otome Senki | HDD image | works |  |
| Phantasie IV | HDD image | works |  |
| Pia Carrot e Youkoso!! | HDD image | works |  |
| Police Quest II | HDD image | works |  |
| Popful Mail | HDD image | works |  |
| Possessioner | HDD image | works |  |
| Power Dolls 2 | HDD image | works | Start it from the DOS prompt. Asks for the Briefing disk. |
| Powermonger | HDD image | works | In the launcher, 2 selects Japanese. |
| Prince of Persia 2 | HDD image | works |  |
| Princess Maker 2 | HDD image | works | Click Colour in the display menu. |
| Puyo Puyo 2 | HDD image | works |  |
| Ragnarokkr | HDD image | works |  |
| Railroad Tycoon Deluxe | HDD image | works |  |
| Rance 4.1 | HDD image | works |  |
| Rance II | HDD image | works |  |
| Rance III | HDD image | works |  |
| Rance IV | HDD image | works |  |
| Revival Xanadu | HDD image | works |  |
| Riql | HDD image | works | The box with the lace frame above the menu is empty, as on a real PC-9821Xe10. |
| Rusty | HDD image | works with notes | At CPU Speed `Full` the opening's voice is cut short, as on a real PC-9821Xe10. At `16 MHz` it plays complete. |
| Sangokushi IV | HDD image | works | Asks for the game disk in a floppy drive. |
| Sangokushi V | HDD image | works with notes | Needs [EMS memory](#ems-memory). A click outside the menu box quits to DOS. |
| ShadowCaster | HDD image | works | Boot from the game's HD Boot disk with the hard disk mounted. |
| Shizuku | HDD image | works |  |
| Sichuan | HDD image | works |  |
| Sid Meier's Civilization | HDD image | works |  |
| SimAnt | HDD image | works with notes | Once DOS is up, put the Data disk in floppy drive 1. Answer R when the game asks for drive B. |
| SimCity 2000 DX | HDD image | works with notes | Run it from the hard disk [without VEM486](#himem-only), with a mouse driver loaded. |
| SimEarth | HDD image | works | A hint strip stays drawn over the windows, as on a real PC-9821Xe10. |
| Sinora's Quest 2 (alchem) | HDD image | works |  |
| Slayers | HDD image | works |  |
| Space Hulk | HDD image | works |  |
| Space Quest IV | HDD image | works |  |
| Strike Commander | HDD image | works with notes | Run it [without VEM486](#himem-only). |
| Super Real Mahjong PII & PIII | HDD image | works |  |
| Sword World PC | HDD image | works |  |
| Syndicate (256-color version) | HDD image | works | Boot from the game's HD Boot disk with the hard disk mounted. |
| Taikou Risshiden II | HDD image | works | Use the mouse in the display and settings menus. |
| Teitoku no Ketsudan III | HDD image | works with notes | Needs [EMS memory](#ems-memory). Asks for the Powerup Kit disk. |
| Tenbu - Mankan Zenseki | HDD image | works | Press N at the "MIDI sound?" question, unless you use MIDI. |
| Tetris | HDD image | works |  |
| Tetris 2 + Bombliss | HDD image | works |  |
| The Atlas HD | HDD image | not a core bug | Says there is not enough memory and asks for its boot disk, as on a real PC-9821Xe10. |
| The Atlas II | HDD image | works |  |
| The Legend of Heroes (Eiyuu Densetsu) III - Shiroki Majo | HDD image | works |  |
| The Magic Candle | HDD image | works |  |
| The Story of King Aress (Aress Ou no Monogatari) | HDD image | works |  |
| Tokyo Twilight Busters | HDD image | works |  |
| Touhou 1 Reiiden | HDD image | works |  |
| Touhou 2 Fuumaroku | HDD image | works |  |
| Touhou 3 Yumejikuu | HDD image | works |  |
| Touhou 4 Gensoukyou | HDD image | works |  |
| Touhou 5 (Mystic Square) | HDD image | works |  |
| Toushin Toshi | HDD image | works |  |
| Toushin Toshi II | HDD image | works |  |
| Ultima VIII - Pagan | HDD image | works | Asks for a keyword from the manual. |
| Urban Soldier | HDD image | works |  |
| Winning Post 2 Plus | HDD image | works with notes | Needs [EMS memory](#ems-memory). |
| Wizardry VI | HDD image | works with notes | Use a copy installed from the floppies. The hard-disk image tested stops with a font error, as on a real PC-9821Xe10. |
| Wolfenstein 3D | HDD image | works | Tested without a memory manager. |
| Words Worth | HDD image | works |  |
| Yougekitai - Jashin Koumaroku | HDD image | works | Click Initial Start in the setup menu. |

### J. League Professional Soccer 1995

The hard disk alone stops on a black screen, because it lacks the drivers the boot disk loads.

1. Mount the hard-disk image, put the game's HD Boot disk in drive 1 and start the machine.
2. When it asks for the Program disk, put it in drive 1 and click 確認.

## CD-ROM titles

| Title | Media | Status | Notes |
|---|---|---|---|
| Alone in the Dark 2 | CD + HDD image | works |  |
| Alone in the Dark 3 | CD + HDD image | works | Tested with [HIMEM only](#himem-only). |
| Brandish 2 Renewal | CD + HDD image | works | Click BR2 Start in the upper right of the launcher. |
| Brandish 3 - Spirit of Balcan | CD + HDD image | works |  |
| Brandish 3 Renewal | CD + HDD image | works | The launcher needs the mouse. |
| Brandish Renewal | CD + HDD image | works |  |
| Brandish VT | CD + HDD image | works |  |
| Cyber War | CD + HDD image | works |  |
| Disc Station Vol. 11 | CD + HDD image | works | Has no boot disk: start DOS with a CD driver, then run `DS` from the CD. |
| Doom | CD + HDD image | works with notes | Run it with [HIMEM only](#himem-only). |
| Dragon Lore | CD + HDD image | works |  |
| Eimmy to Yobanaide | CD + HDD image | works | Tested with `CDXNP.SYS` as the CD driver. |
| El-Hazard - The Magnificent World | CD + HDD image | works |  |
| Emit Vol. 1 - Toki no Maigo | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Emit Vol. 3 - Watashi ni Sayonara o | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| F-117A Nighthawk Stealth Fighter 2.0 (256-color version) | CD + HDD image | works | Answer the setup questions with N (joystick), 2 (sound) and 1 (256 colours). |
| Gakuen King | CD + HDD image | works |  |
| Giten Megami Tensei - Tokyo Mokushiroku | CD + HDD image | works |  |
| Golf Links 386 Pro | CD + HDD image | works with notes | Run it [without VEM486](#himem-only). Under VEM486 its extender refuses to start, as on a real PC-9821Xe10. |
| Inherit the Earth - Quest for the Orb | CD + HDD image | works |  |
| Macross - Skull Leader Complete Pack | CD + HDD image | works | When it asks where to save, pick the hard disk's letter. |
| Magical Squadron | CD + HDD image | works | Right-click to leave the setup menu on the first start. |
| Ms. Detective #1 - Iwami Ginzan Satsujin Jiken | CD + boot floppy | works | Boots from the game's own CD boot disk. Tested with the CanBe version of the CD. |
| Mugen Houyou | CD + HDD image | works |  |
| My Home Dream 2 | CD + HDD image | works |  |
| Only You - Seikimatsu no Juliet-tachi | CD + HDD image | works |  |
| PGA Tour Golf III | CD + HDD image | works with notes | Run it [without VEM486](#himem-only). |
| Photo Genic | CD + HDD image | works |  |
| Policenauts | CD + HDD image | works | Use the Oak CD driver, `NECCDD.SYS`. With Sony's driver part of the opening has no music: [tested setup](#policenauts). |
| Professional Baseball 1996 | CD + HDD image | works with notes | Needs [EMS memory](#ems-memory). |
| Psychic Detective Series Vol. 1 - Invitation | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Psychic Detective Series Vol. 2 - Memories | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Psychic Detective Series Vol. 3 - Aya | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Race into Space - Uchuu e no Chousen | CD + HDD image | works with notes | Run it with [HIMEM only](#himem-only). Under VEM486 its extender refuses to start, as on a real PC-9821Xe10. |
| Revival Xanadu | CD + HDD image | works |  |
| Revival Xanadu II Remix | CD + HDD image | works |  |
| Sangokushi V | CD + HDD image | works with notes | Needs [EMS memory](#ems-memory). |
| Schwarzschild GX - Sabita Sousei | CD + HDD image | works |  |
| Shamhat - The Holy Circlet | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Star Cruiser 2 | CD + boot floppy | partial | Stops at the first text of the intro. Press Enter during the Arsys logo to skip it. Keep `EMM386` in its `CONFIG.SYS`. |
| Strike Commander Plus | CD + HDD image | works | Keep the CD mounted: it does not start without it. |
| Super Real Mahjong PIV Final | CD + HDD image | works |  |
| TFX | CD + HDD image | not a core bug | Does not start, as on a real PC-9821Xe10: under VEM486 the machine restarts, and without it the screen stays garbled. |
| The Legend of Heroes (Eiyuu Densetsu) III - Shiroki Majo Renewal | CD + HDD image | works |  |
| The Legend of Heroes (Eiyuu Densetsu) IV - Akai Shizuku | CD + HDD image | works |  |
| The Legend of Kyrandia | CD + boot floppy | works | Boots from the game's own CD boot disk. |
| Theme Park | CD + HDD image | works with notes | Run it with [HIMEM only](#himem-only). Under VEM486 its extender refuses to start, as on a real PC-9821Xe10. |
| Tokio 2 - Kaitaku Imin Boshuuchuu! | CD + HDD image | works | Asks for a code from the manual's table. |
| Touhou Project CD (with Touhou 5 HDD install) | CD + HDD image | works | A CD with Touhou 1 to 5. Touhou 5 was tested here. |
| Toushin Toshi II - Soshite, Sorekara | CD + HDD image | works | A separate side story on CD, not the same release as Toushin Toshi II. |
| Viper CTR - Asuka | CD + HDD image | works |  |
| Viper F-40 | CD + HDD image | works with notes | Load the `SGSCD` driver and MSCDEX, [without VEM486](#himem-only), then run `SGS21`. |
| Warcraft | CD + HDD image | works | Tested with [HIMEM only](#himem-only). |
| Xenon - Mugen no Shitai | CD + HDD image | works |  |

### Policenauts

- **CD driver:** `NECCDD.SYS`, the Oak OTI-011 driver, with MSCDEX. With Sony's driver version 2.10, often
  named `NECCD.SYS`, the newspaper montage after the opening song has no music.
- **Also loaded in the tested setup:** `VEM486 /U`, `VEMEMM.SYS` and `AVSDRV.SYS /E`.

## Floppy titles

| Title | Media | Status | Notes |
|---|---|---|---|
| 46 Okunen Monogatari - The Shinkaron | Floppy | works | Boot from Disk 1, the user disk, with Disk 2 in drive 2. |
| 7N2BXW (Packet Fighter 2) | Floppy | works |  |
| A Ressha de Ikou | Floppy | works |  |
| A Ressha de Ikou III | Floppy | works | Put the user disk in drive 2, then click the mouse. |
| Acrojet | Floppy | works |  |
| AD&D Pool of Radiance | Floppy | works |  |
| Advanced Lord Monarch | Floppy | works with notes | Put the User disk in drive 2. Click MAP LOAD to load a map. The day counter did not advance in testing. |
| Albatross | Floppy | works | Answer the sound-board question with Y or N. |
| Alpha | Floppy | works |  |
| Angelus - Akuma no Fukuin | Floppy | works |  |
| Arcus | Floppy | works |  |
| Arcus II | Floppy | works | Asks for Disk 3 partway through. |
| Arcus III | Floppy | works |  |
| Arcush | Floppy | works |  |
| Arguice no Tsubasa | Floppy | works |  |
| Arkanoid | Floppy | works |  |
| Asteka | Floppy | works |  |
| Battle Chess | Floppy | works |  |
| Bible Master | Floppy | works | Boot from the System disk, with the Data disk in drive 2. |
| Bomberman - Panic Bomber | Floppy | works |  |
| Brandish | Floppy | works |  |
| Bubblegum Crisis | Floppy | works | Type 1 to start or 2 to load, then press Return. |
| Burai Part 1 (Joukan) | Floppy | works |  |
| Burai Part 2 (Gekan) - Kanketsuhen | Floppy | works with notes | When the first chapter asks for Disk 3, put it in drive 2 within about 10 seconds: [details](#burai-part-2). |
| Cluju | Floppy | works |  |
| Creastar - Planets in Legend | Floppy | works |  |
| Crimson III | Floppy | works | Boot from the installed Opening disk, not the install master. Then it asks for the Game and Scenario disks. |
| Cruise Chaser Blassty | Floppy | works | Press N at the "NO ANIMATION MODE" prompt, again if the first press is ignored. Keypad 2 moves to NEW CHARACTER. |
| Crystal Chaser - Tenkuu no Mashoukyuu | Floppy | works |  |
| Cybernetic Hi-School | Floppy | works | Put in Disks A and B when asked, and type `DEN` to start. Answer the mouse or keyboard question with 2. |
| Daikairei - Dai Nippon Teikoku Kaigun no Kiseki | Floppy | works |  |
| Daikoukai Jidai | Floppy | works |  |
| Daisenryaku IV | Floppy | works |  |
| Daiva Story 7 | Floppy | not a core bug | Stops at an empty blue window: the game uses an instruction that 286 and newer CPUs reject. |
| Das Schwert des Paracelsus (Paracelsus no Maken) | Floppy | works with notes | About 1 start in 80 stays on a black screen, a fault of the game. Reset and try again. |
| Dead of the Brain | Floppy | works | Put Disk B in drive 2 before booting. If a drive B error appears, mount it and press Return. |
| Death Bringer | Floppy | works |  |
| Derby Stallion | Floppy | works |  |
| Dezeni Land | Floppy | works |  |
| Dinosaur | Floppy | works | Put Scenario disk 1 in drive 2. |
| Dios | Floppy | works |  |
| Disc Station 98 #01 - Soukangou | Floppy | works |  |
| Disc Station 98 #14 | Floppy | works |  |
| Disc Station 98 #20 | Floppy | works | Its installer needs a [blank disk](images.md#making-a-blank-floppy) in drive 2. |
| Doom II | Floppy | works with notes | Install it to the hard disk and start from the HD Boot floppy, with [HIMEM only](#himem-only). |
| Door Door | Floppy | works |  |
| Dragon Half | Floppy | works | Asks for the save disk in drive 2. |
| Dragon Knight | Floppy | works |  |
| Dragon Princess - Ryuu no Densetsu | Floppy | works |  |
| Eisei Meijin III | Floppy | works |  |
| Elysion | Floppy | works |  |
| Emerald Dragon | Floppy | works |  |
| Fantasian | Floppy | works | Menus use the numeric keypad: 2 and 8 move, 0 goes back, + raises a stat. Enter selects. |
| Fantasy Knight | Floppy | works | At the RAM disk prompt, type 1. |
| Farland Story | Floppy | works | Put Disk B in drive 2. The opening is on Disk D: boot that disk alone to watch it. |
| Farland Story - Daichi no Kizuna | Floppy | works | Put Disk B in drive 2. A new game asks for the barcode digits from the box and the letter it shows (A). |
| Farland Story - Hakugin no Tsubasa | Floppy | works | Put Disk B in drive 2. A new game asks for Disk C. |
| Farland Story - Tenshi no Namida | Floppy | works | Put Disk B in drive 2. A new game asks for Disk C. |
| Farland Story Denki - Arc Ou no Ensei | Floppy | works | Put Disk B in drive 2. The opening is on Disk D: boot that disk alone to watch it. |
| Fray | Floppy | works | Uses Disk 1 and Disk 2. |
| Galaga | Floppy | works |  |
| Galf Streem | Floppy | works with notes | Set CPU Speed to `4 MHz` before booting. At `Full` it runs far too fast, as on a real PC-9821, and the intro can hang. |
| Gambler Jikochuushinha | Floppy | not a core bug | Stays on a black screen: the game uses an instruction that 386 and newer CPUs reject. |
| Gandhara | Floppy | works |  |
| Ginga Eiyuu Densetsu | Floppy | fails | Stays on a black screen. The cause is not known yet. |
| Godzilla | Floppy | works with notes | Has no boot disk: copy the disks to a hard disk and start it from DOS. |
| Ground Master - Ushinawareta Houju no Densetsu | Floppy | works |  |
| Gulf War - Soukouden | Floppy | works | Put the user disk (Disk 4) in drive 2 before booting. Change disks and reset when it asks. |
| Hideger | Floppy | works | The menu uses the numeric keypad. Press 3 to start a new game. |
| Hiouden | Floppy | works | Put the User disk in drive 2 before booting. A new game asks for Disk 3 in drive 2. |
| Hiouden II | Floppy | works | Put Disk 3 in drive 2 to see the opening. A new game then asks for Disk 2. |
| Hokuto no Ken | Floppy | works |  |
| Hozonban Lode Runner | Floppy | works |  |
| Hydlide | Floppy | works |  |
| Hydlide 3 SV | Floppy | works |  |
| Illusion City | Floppy | works |  |
| Imperial Force | Floppy | works |  |
| Janou Touryuumon | Floppy | works | Asks for the user disk in drive 2. |
| Jesus II | Floppy | works |  |
| Jotunn | Floppy | missing feature | Does not start: it needs an older PC-98 with an 8 MHz system clock. CPU Speed does not help. |
| Klax | Floppy | works |  |
| Last Armageddon | Floppy | works | Uses Disk A and Disk B. |
| Lode Runner | Floppy | works |  |
| Lord Monarch | Floppy | works | Put a user disk or map disk in drive 2. |
| Madou Monogatari 1-2-3 | Floppy | works | Put the Sampling disk in drive 2: without it the screen stays black. |
| Madou Monogatari A.R.S | Floppy | works | Needs all three disks: game, data and demo. |
| Majinkyuu | Floppy | works |  |
| Mario Bros. Special | Floppy | works |  |
| Martial Age | Floppy | works with notes | Copy the disks to a hard disk and start it from DOS. |
| Master of Monsters | Floppy | works |  |
| Metal Eye | Floppy | works |  |
| Mid-Garts | Floppy | not a core bug | Freezes on the Wolf Team logo, as on a real PC-9821Xe10. |
| Might and Magic III (Disk A+B) | Floppy | not a core bug | Disk A is not a boot disk. Use the hard-disk version. |
| Misty Vol. 1 | Floppy | works |  |
| Mugen Senshi Valis | Floppy | works | Wait about 20 seconds for the logo. |
| Mugen Senshi Valis II | Floppy | works | Asks for Disk A in drive 1 and Disk C in drive 2. |
| Multi Paint | Floppy | works | Keep the boot disk writable: the program stores temporary files on it. |
| Murder Club | Floppy | works |  |
| Nazo Puyo | Floppy | works |  |
| Nectaris | Floppy | works |  |
| Nobunaga no Yabou | Floppy | works |  |
| Nobunaga no Yabou - Zenkoku-ban | Floppy | works | Put Disk B in drive 2 before booting. |
| Nobunaga no Yabou Haouden (floppy) | Floppy | works | Asks for the Scenario disk in drive 1. |
| Pirates! | Floppy | works | Uses Disk 1 and Disk 2. Asks a question from the manual. |
| Popful Mail | Floppy | works |  |
| Populous | Floppy | works | On the title menu, press F1 (Tutorial), F2 (Conquest) or F3 (Custom). |
| Populous II Expert | Floppy | works | Uses Disk 1 and Disk 2. |
| Princess Maker | Floppy | works | Put Disk B in drive 2 before booting. |
| Princess Minerva | Floppy | works | Asks for the scenario disk in drive 2. |
| Psy-O-Blade | Floppy | works | Put the Data disk in drive 2. At the load prompt, click いいえ for a new game. |
| Puyo Puyo | Floppy | works | Put the Demo disk in drive 2. |
| Quarth | Floppy | works |  |
| Quest for Glory | Floppy | works with notes | Install it to a hard disk and start it from DOS. |
| Ranma 1-2 - Hiryuu Densetsu | Floppy | works | Asks for Disk 4 in drive 1. |
| Reichsritter - Teikoku Kishidan | Floppy | works |  |
| Rogue | Floppy | works |  |
| Rogue Alliance | Floppy | works | Put the Scenario disk in drive 2. |
| Romancia | Floppy | works | Leave **Floppy mode** at `Auto (1M)`. |
| Royal Blood | Floppy | works | Asks for a [blank](images.md#making-a-blank-floppy) user disk in drive 2. |
| Rune Worth - Kokui no Kikoushi | Floppy | works | Asks for the user disk. |
| Rune Worth 3 - Shinseiki Kourin | Floppy | works | Put the User disk in drive 2. |
| Ryu - Naki no Ryu yori | Floppy | works |  |
| Saisoku Densetsu Racer X | Floppy | works |  |
| Salad no Kuni no Tomato-hime | Floppy | works | At the prompt, type `START` and press Return. Leave **Floppy mode** at `Auto (1M)`. |
| Sangokushi II | Floppy | works |  |
| Savior | Floppy | fails | Stays on a black screen. The cause is not known yet. |
| Schwarzschild IV - The Cradle End | Floppy | works | Put the User disk in drive 2. The opening asks for Disk B in drive 1. |
| Seilane | Floppy | works |  |
| Shanghai II | Floppy | works |  |
| Shin Kugyokuden | Floppy | works |  |
| Shuten Douji | Floppy | works |  |
| Silent Mobius | Floppy | works | Uses Disk 1 and Disk 2. The start menu needs the mouse. |
| SimAnt | Floppy | works | Boot the installed Program disk with the Data disk in drive 2. |
| Solitaire Royale | Floppy | fails | Stays on a black screen. The cause is not known yet. |
| Sorcerian | Floppy | works | Asks for the user disk in drive 2. |
| Sorcerian System Scenario Vol. 3 - Pyramid Sorcerian | Floppy | not a core bug | A data disk for Sorcerian. It does not boot on its own. |
| Span of Dream | Floppy | works |  |
| Spindizzy II | Floppy | works |  |
| Star Cruiser | Floppy | fails | Freezes on the Arsys logo at every CPU Speed tried. |
| Star Trader | Floppy | works |  |
| Suikoden - Tenmei no Chikai | Floppy | works |  |
| Super Battle Skin Panic | Floppy | partial | Reaches the title, but the mouse or keyboard choice was not accepted. |
| Suzaku | Floppy | works with notes | Set CPU Speed to `16 MHz` before booting. At `Full` the opening rushes past. Long pauses between scenes remain. |
| Templo del Sol (Taiyou no Shinden) - Asteka II | Floppy | works | Press Space at the title, then move with the numeric keypad. |
| Ten to Chi to | Floppy | works | Asks for game Disk B in drive 2. |
| Tenbu - Sangokushi Seishi | Floppy | works | Asks for the scenario disk. |
| Tenka Touitsu | Floppy | works |  |
| The 4th Unit | Floppy | works |  |
| The Bard's Tale III | Floppy | works |  |
| The Legend of Heroes (Eiyuu Densetsu) IV - Akai Shizuku | Floppy | works |  |
| Thexder | Floppy | works |  |
| Thunder Force | Floppy | works |  |
| Tir-nan-og - Descendants of Danaan | Floppy | works | Uses the Program and User disks. Menus take the numeric keypad digits only. |
| Tritorn II | Floppy | works |  |
| Ultima Underworld | Floppy | not a core bug | Disk 1 is not a boot disk. It needs a hard-disk install. |
| Ultima V | Floppy | works |  |
| Vain Dream | Floppy | works |  |
| Will - The Death Trap 2 | Floppy | works |  |
| Wing Commander - Armada | Floppy | not a core bug | Disk 1 is not a boot disk. |
| Wing Man 2 | Floppy | works | Press the KANA key when it asks. |
| Wings | Floppy | works with notes | Set CPU Speed to `8 MHz` before booting. At `Full` it runs several times too fast. |
| Wizardry | Floppy | works |  |
| World Golf III | Floppy | works |  |
| Xak - The Art of Visual Stage | Floppy | works |  |
| Xak - The Tower of Gazzel | Floppy | works |  |
| Xak II - Rising of The Redmoon | Floppy | works |  |
| Xak III - The Eternal Recurrence | Floppy | works | Asks for the user disk in drive 1. |
| Xanadu | Floppy | works | Put Disk C, the user disk, in drive 2. |
| Xanadu Scenario II | Floppy | not a core bug | The user disk image tested is incomplete. Make a new one from a blank disk. |
| Xevious | Floppy | works | Press Space at the title. |
| XZR (Exile) | Floppy | works |  |
| Yaksa | Floppy | fails | Freezes on the Wolf Team logo. |
| Ys | Floppy | works |  |
| Ys II | Floppy | works | Asks for Disk A in drive 1. |
| Ys III - Wanderers from Ys | Floppy | works |  |
| Zan - Kagerou no Toki | Floppy | works | Asks for the Data disk in drive 1. |
| Zarth | Floppy | works |  |
| Zavas II | Floppy | works | Put the System Data disk in drive 2, and hold the key at the disk prompt: [steps](#zavas-ii). |

### Burai Part 2

A disk mounted later than about 10 seconds after the prompt is not noticed. You do not need to press
a key. You can also avoid the prompt: mount Disk 1 in drive 1 and Disk 3 in drive 2 before you start
the machine.

### Zavas II

1. Boot the Start disk with the System Data disk in drive 2.
2. When it asks for the Opening disk, put it in drive 1.
3. Press a key and hold it briefly. The game can miss a quick tap.

## Windows 95

| Title | Media | Status | Notes |
|---|---|---|---|
| Windows 95 (PC-98) | HDD image | works | Needs `HIMEM.SYS` and `EMM386.EXE /UMB`. Read [Windows 95](dos-windows.md#windows-95) first if you use `NECCDM.SYS`. |

## DOS utilities and drivers

Which drivers to use is under [Recommended drivers](dos-windows.md#recommended-drivers). This table lists
every one that was tried.

| Item | Status | Notes |
|---|---|---|
| `HIMEM.SYS` | works | Almost everything needs it. |
| `EMM386.EXE /UMB` (NEC MS-DOS 6.2) | works | Gives EMS and upper memory. Some titles need [HIMEM only](#himem-only) instead. |
| NEC `EMM.SYS` (1989) | works with notes | One title's screen goes black and the machine restarts under it, as on a real PC-9821Xe10. Use `EMM386.EXE /UMB`. |
| `VEM486.EXE /U` + `VEMEMM.SYS` | works | Some Koei titles use it for [EMS](#ems-memory). Use plain `/U`: an address range after it can stop the machine, as on a real PC-9821Xe10. |
| `HSB.EXE` (HSB-98) | works | `HSB.EXE IGDC:31` switches to the 31 kHz mode. |
| MSCDEX 2.23 + `NECCD.SYS` | works | The `/D:` name must match on both lines. Files cannot be read while CD audio plays, as on real hardware. |
| `NECCDD.SYS` (Oak OTI-011 CD driver) + MSCDEX | works | The recommended CD driver. |
| `NECCDM.SYS` | works | Needs an extra setting under [Windows 95](dos-windows.md#windows-95). |
| `PATACD.SYS` | works with notes | Reads files and plays CD audio. Rejects some direct driver calls. |
| `CDXNP.SYS` | works | The CD driver one title uses. |
| `SGSCD` resident driver | works | Viper F-40 needs it: load it before the game. |
| DX386 DOS extender (DOOM, Theme Park) | works with notes | Boot with [HIMEM only](#himem-only). |
| DOS/4GW extender | works with notes | Restarts the machine under VEM486 in one title, as on a real PC-9821Xe10. |
| DOS/16M extender | works with notes | Leaves a garbled screen without VEM486 in one title, as on a real PC-9821Xe10. |
| 32-bit extender titles (256-colour) | works | Run them [without VEM486](#himem-only). |
| Mouse driver (`QMOUSE`) | works | Most mouse-driven hard-disk titles load it. Some games need no driver. |
| Floppy `FORMAT` | works with notes | Use a raw `.hdm` image, or a [blank D88 made for it](images.md#making-a-blank-floppy). |
