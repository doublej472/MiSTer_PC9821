# Two floppy titles stay black on the core: a 15x512 2HD and a 16x256 2DD disk.

- Status: **WORK**
- Theme: storage

Neither is traced. Both dumps mount, with consistent headers, so the fault is in what the boot sector (IPL)
does next. Which drive number (DA, at BDA 0x0584) the core's BIOS passes to each, which FDC command fails
first, and whether an Xe10 boots either are unknown.

- **Solitaire Royale** (2HD; D88 and NFD dumps): fd_type 20, 15 sectors x 512. The IPL reads one sector at a
  time with INT 1Bh AH=46h from R=3 to 0060:0000; with DA bit 7 set up to sector 15, else to 9. It needs DA
  90. NP2kai reaches the title; it tries the IPL as 1.25 MB, then 1.44 MB (`bios/bios1b.c`, `boot_fd1`,
  `boot_fd`).
- **Savior** (2DD, Disk 1 boots): fd_type 10, 80 x 2 x 16 x 256. The IPL (1FC0:0000) works only with DA 70;
  any other DA takes a 2D path that retries for ever. NP2kai is black too, so the dump or a protection cannot
  be excluded. Boot order `640K` has no recorded try; do that first.

**Steps:**

1. On the core, for each disk: a `--dbg-fdc` log of the boot (`tools/debug/decode_dbglog.py CAPTURE --fdc`), a
   `--dbg-cpu` sample or `--dbg-trig pc:1FC0:0000`, and the DA; Savior also with Boot order and Floppy mode
   `640K`. Find the first READ ID, READ DATA or RECALIBRATE whose result differs from NP2kai's (with
   TRACEOUT).
2. If the core is at fault, fix it with a fail-first bench from NP2kai's answer.
3. If not, write the 2HD dump to a real disk with `tools/hwprobe/fdwrite` (`FDWRITE image.FDW 1`, check with
   `/V`) and boot it on the Xe10. `fdwrite` writes only 2HD, so Savior needs an extension or an original disk.

**Done when:** each title's row in `docs/user/compatibility.md` says it works, or names the cause with its
trace or capture.
