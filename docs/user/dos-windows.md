# DOS and Windows 95

How to install NEC MS-DOS on a new hard disk, which drivers to load, how to play a CD title, and what
Windows 95 needs. The drivers named here come with NEC MS-DOS or with the software that uses them.

## Setting up DOS on a new hard disk

These steps are for NEC MS-DOS 6.20.

1. [Make a blank hard-disk image](images.md#making-a-new-hard-disk) on a computer and copy it to the SD card.
2. **Mount HDD** the new image and **Mount FDD1** an NEC MS-DOS boot floppy that has `FORMAT.EXE`. Reset.
3. Run `FORMAT`, choose the fixed disk (固定ディスク, `1: 固定ディスク #1`) and confirm.
4. Choose initialize (初期化), then allocate (領域確保).
5. Accept the size and start cylinder, keep "transfer the system" (システム: 転送する) and run it (実行).
6. Leave `FORMAT` (Esc, then yes) and restart. The floppy boots again and the hard disk is now `C:`. Copy
   your files to it.
7. [Eject the floppy](images.md#ejecting-an-image) and reset. DOS starts from the hard disk, which is now
   `A:`.

DOS asks for the date and time at each start until you add an `AUTOEXEC.BAT`, such as the one below.

## Recommended drivers

Start with this setup. Change it only for the titles listed under [Exceptions](#exceptions).

| for | use | notes |
|---|---|---|
| memory | `HIMEM.SYS` and `EMM386.EXE /UMB` | from NEC MS-DOS 6.2; almost all software needs `HIMEM.SYS` |
| CD-ROM | the Oak OTI-011 driver and `MSCDEX.EXE` | the driver file is usually named `NECCDD.SYS` |
| mouse | `QMOUSE` | some games read the mouse directly and need no driver |

**Check the CD driver by the name it prints while DOS starts**, not by its file name. Different drivers share the
same names. The one to use prints `Oak Technology Inc. OTI-011 CD-ROM device driver`.

### CONFIG.SYS and AUTOEXEC.BAT

Here the hard disk is `A:`, the drivers are in `A:\DOS`, and the CD becomes `Q:`. The name after `/D:` must be
the same in both files.

```
REM CONFIG.SYS
DOS=HIGH,UMB
DEVICE=A:\DOS\HIMEM.SYS
DEVICE=A:\DOS\EMM386.EXE /UMB
DEVICE=A:\DOS\NECCDD.SYS /D:CD_101
LASTDRIVE=Z

REM AUTOEXEC.BAT
LH A:\DOS\MSCDEX.EXE /D:CD_101 /L:Q
```

### Exceptions

| setup | titles |
|---|---|
| `HIMEM.SYS` only | Needed by Brah - Choushinden, DOOM, Doom II, Theme Park, Race into Space and Golf Links 386 Pro. Also used for Alone in the Dark 3 and Warcraft. |
| No `VEM486.EXE` | PGA Tour Golf III, SimCity 2000 DX, Strike Commander and Viper F-40 |
| `VEM486.EXE /U` and `VEMEMM.SYS` | Genpei Kassen, Nobunaga no Yabou - Tenshouki, Policenauts, Professional Baseball 1996, Riql, Sangokushi V, Teitoku no Ketsudan III and Winning Post 2 Plus |

- **`HIMEM.SYS` only**: remove the `EMM386.EXE` or `VEM486.EXE` line. With either loaded, such a title stops with
  a message like "already running in virtual-86 mode".
- **No `VEM486.EXE`**: these titles were tested without it. If one fails with `EMM386.EXE`, try `HIMEM.SYS` only.
- **`VEM486.EXE` and `VEMEMM.SYS`**: use them in place of `EMM386.EXE`. The titles listed were
  tested this way; `EMM386.EXE` has not been tried with them. Use plain `/U`: with an address range after it, the machine can stop after VEM486's banner, as on a real
  PC-9821Xe10.

Policenauts was tested with these `CONFIG.SYS` lines, with each file's folder added:

```
DOS=HIGH,UMB
DEVICE=VEM486.EXE /U
DEVICE=VEMEMM.SYS
DEVICE=NECCDD.SYS /D:CD_101
DEVICE=AVSDRV.SYS /E
```

### Drivers to avoid

| driver | problem |
|---|---|
| `Sony ATAPI CDROM Device Driver, Version 2.10`, usually named `NECCD.SYS` | In Policenauts, the montage after the opening song has no music. It works for other uses. |
| `PATACD.SYS` | Reads files and plays CD audio, but rejects some programs' direct requests. |
| NEC's `EMM.SYS` from 1989 | Under it Flame Zapper Kotsujin's screen goes black and the machine restarts, as on a real PC-9821Xe10. Use `EMM386.EXE /UMB`. |

What each tested title needs is in the [compatibility list](compatibility.md).

## Playing a CD title

1. Convert a CUE/BIN or CloneCD set [to `.pcd`](images.md#converting-cd-images). An `.iso` needs no conversion.
2. Boot DOS from the hard disk with the [CD drivers](#recommended-drivers) loaded.
3. Choose **Mount CD-ROM** and pick the image. The machine does not restart.
4. Start the title from the CD's drive letter, `Q:` in the setup above.

**IDE bank 1** must be `CD-ROM`, which is the default. If the title comes with a boot floppy, start from that
with the CD mounted.

## Windows 95

The PC-98 version of Windows 95 runs from a hard-disk image. Its `CONFIG.SYS` needs the `HIMEM.SYS` and
`EMM386.EXE /UMB` lines [above](#configsys-and-autoexecbat).

These display drivers work: 256 colours at 640x480 or 640x400, and 16 colours at 640x400. With 256 colours at
640x400, Windows shows a display-settings message. Restart, Shut down and MS-DOS mode work.

**If `CONFIG.SYS` loads `NECCDM.SYS`**, Windows hangs the first time it reads a 720 KB floppy. The real machine
does the same. To prevent it:

1. Open `IOS.INI` in the Windows folder (`C:\WINDOWS\IOS.INI`).
2. Add the line `NECCDM.SYS` under `[SafeList]`.
3. Restart.
