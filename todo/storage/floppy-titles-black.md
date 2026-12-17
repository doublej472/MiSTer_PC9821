# Two floppy titles stay black on the core: a 15x512 2HD and a 16x256 2DD disk.

- Status: **NEEDS RE-VERIFICATION**
- Theme: storage

Neither failure has been traced; both D88 dumps mount (headers walked: every
track present, C/H/R/N and sector sizes consistent) so the fault is in what the IPL does next.
**Core now.** `pc9821_fdd_media.sv` (`mode_ok`, "wire mode_ok = is_d88[req_u]") serves a D88
only in its class: a 2DD-class disk (fd_type major 0/1) answers only with the controller in 2DD
mode and the unit's rpm bit 0; a 2HD class (major 2) only in 2HD mode, a minor-0 one never at
the rpm bit set. `pc9821_fdc.sv` line 4 (0x00BE bit 2 `fd_auto`) and the **Floppy mode** /
**Boot order** OSD entries (`docs/user/options.md`) pick the 1M or 640K interface;
the Xe10 BIOS (real ROM) does the boot and the INT 1Bh work, so the question is which FDC
answers it gets. **Disk 1, the 2HD title** (`docs/user/compatibility.md`, Solitaire Royale; D88 and
NFD dumps both black): D88 fd_type 0x20, 15 sectors x N=2 on every track. Its
IPL (1 sector, N=2) is `mov al,[0584]` -> `[DA]`, `out 68h,8`, INT 18h AH=40h/42h CH=C0h, then
INT 1Bh AH=46h (MFM read) one sector at a time into 0060:0000 from R=3 on, DA taken from BDA
0x0584; if DA bit 7 is set (0x90) it reads 15-4 more sectors (R up to 15), else 9-4. So it needs
the BIOS to boot it as DA 0x90 (1.25 MB mode) and 15-sector MFM N=2 reads on the 1M interface.
NP2kai (same firmware, simulated BIOS hooks) reaches the title; its boot reads the IPL as 1.25
MB first, then 1.44 MB (`bios/bios1b.c` `boot_fd1` line 721, `boot_fd` lines 772-813, devtype
table from line 1056), so whether the real Xe10 BIOS boots this layout is unknown. **Disk 2, the
2DD title** (`docs/user/compatibility.md`, Savior; Disk 1 and Disk 2): D88 fd_type 0x10, 80
cylinders x 2 x 16 x 256 (N=1). Disk 2 sector 1 is all 0x40 bytes (not a boot sector; Disk 1 is
the boot disk). Disk 1's IPL (4 x 256 B loaded at 1FC0:0000) tests `[0584]`: DA 0x70 takes the
2DD path (INT 1Bh AH=0Eh AL=5Fh, AH=07h recalibrate on DA `[0584]`, AH=56h reads of N=1 sectors,
then a 0x70 hand-off); any other DA takes a 2D path (AL=50h, AH=56h reads) whose every read
failure jumps back to the start (`jc` to offset 0x13), the infinite retry seen. So the title
works only when the BIOS boots it as DA 0x70 and then reads 16x256 MFM sectors. NP2kai is black
on it too, so the dump or a check cannot be excluded; the Known issues on floppy copy protection
and media (`docs/user/troubleshooting.md`: no CRC/deleted marks, READ ID returns the
track and head registers, 2DD on the 1M interface timed at 360 rpm) are only candidates. The
Boot order `640K` entry (boots only the floppies in 640K mode and sets that interface) is not
recorded as tried on this disk; run it first. **Unknown:** the DA the core's BIOS passes
(`[0584]` at IPL entry) for each disk, the first FDC command that fails, whether the Xe10 boots
either disk. No capture of a real 2DD or 15x512 boot is in `docs/probes/` (`FDMODE-XE10*.TXT`
hold only INT 1Bh SENSE on DA 0x90/0x70). **Done when:**
1. On the core, for each disk: a `--dbg-fdc` capture of the boot
   (`tools/debug/decode_dbglog.py CAPTURE --fdc`, `docs/dev/debug-instruments.md`) plus a `--dbg-cpu`
   sample or `--dbg-trig pc:1FC0:0000` to confirm the IPL runs (for the 2HD one the IPL is at
   0000:0000 after the BIOS's copy, check by CS:EIP), `[0584]` read at the stop, the 2DD disk
   also with Boot order `640K` and Floppy mode `640K`. Record the first READ ID/READ DATA/
   RECALIBRATE whose result differs from NP2kai's for the same D88 (NP2kai `fdd_operate`,
   `bios/bios1b.c`, with TRACEOUT enabled, or its FDC `io/fdc.c`), and the result bytes
   (ST0-ST2, C/H/R/N) the IPL rejects.
2. If the divergence is in the core's FDC or media path, fix it with a fail-first bench built
   from NP2kai's answer for that command (`tb_pc9821_fdc*`, `tb_pc9821_fdd_media_d88`), and move
   the title's row to works.
3. If the core matches NP2kai (and the 2HD one still fails only in the core), or both agree on a
   failure: write the 2HD dump to a real 2HD disk with `tools/hwprobe/fdwrite` (MFM N=2 SC=15 is
   in its BIOS format table, `d88tofdw.py` lines 30-35; `FDWRITE image.FDW 1`, verify with `/V`)
   and boot it on the Xe10 with the same boot order; the capture shows the machine boots it
   (then the core is wrong at the step found in 1) or stays black (then the row says so, citing
   the capture). FDWRITE writes only 2HD units 1 and 2 (DA 0x90/0x91), so the 2DD title needs
   either an extension of `fdwrite` to the 640K interface (DA 0x70) or an original disk; until
   one exists, its row stays "not established" with the step-1 trace.
