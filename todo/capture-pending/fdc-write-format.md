# FDC write-side and FORMAT rows: what `/FDW` leaves open.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`docs/probes/XAUTO2-XE10-FDW.TXT` (`XE10N /FDW`, `tools/hwprobe/xe10t/sec_fdw.inc` K6.1;
columns of `sec=eq.z.e`: bytes equal to the written source, bytes 0x00, bytes 0xE5) holds the
Xe10's WRITE DATA and FORMAT rows on cylinder 74; the core's run of the same binary is
`docs/probes/core/XAUTO2-CORE-FDW-rc-ccfd6d047-s1.TXT`. `pc9821_fdc.sv` follows every row:
the TC rows (`WR1`, `WRTC300`, `WRTCEOT`, `WRMT`), FORMAT's result (`FMT74H0`/`FMT74H1`),
CB alone through a DMA write's or FORMAT's data phase (`WR1 msr=10:11583:5`,
`FMT74H0 msr=10:25209:5`; `tb_pc9821_fdd_write` W2e, `tb_pc9821_fdd_format_d88` F1), the 0x00
pad after a mid-sector TC (`RB74H0` `1024.726.1`; `tb_pc9821_fdd_write` W5,
`tb_pc9821_fdc_handoff` H5) and EN for a write reaching EOT with no TC (`WREOT`
`st0=40 st1=80 ... r=06 n=03 dmacnt=03FF`; W2e). Not measured: RQM during a polled (non-DMA)
write, which keeps 0x90 (NP2kai `FDC_WriteData`), and the NW (protected medium) answer's busy
bit.

**B. Still unmeasured (Xe10 test, extend `/FDW`, `sec_fdw.inc`, drive 1 unit 0, cylinders 72/74
only, nothing runs on a non-scratch disk; add rows after `WRMT` in `fw_wlist`, each `NXROW` like
`fw_wrmt`, formatted track from `FMT74H0/H1`):**
- `WRTCMT0`: MT WRITE DATA R7 H0 EOT8, 2048 bytes (TC at the end of side 0's R8); `WRTCMT1`: MT
  R7 H0 EOT8, 10240 bytes (R7 R8 on side 0, R1..R8 on side 1, TC at the end of side 1). Record
  st0 (HD), c h r. The read twins give `TC_MT0 st0=00 h=01 r=01` (HD = the last sector's side)
  and `TC_MT1 st0=04 c=01 h=00 r=01`. The core's write path flips HD at a side-0 EOT TC
  (`pc9821_fdc.sv` X_WEND: `res0 <= {5'd0, (stp_flip ? ~x_hd : x_hd), x_us}`, NP2kai's rule). If
  the machine reports HD = 0 there, drop the flip for writes (a fail-first bench with
  `st0=00 h=01 r=01`); if 04, keep it and the `tb_pc9821_fdc_read` MT-TC comment's NP2kai remark
  stays for writes only.
- `WREOTMT`: MT WRITE R7 H0 EOT8 with an 11-sector count (EN on side 1); the read twin
  `EOT_MT st0=44 st1=80 h=01 r=08` (`FDC2A:45`). `WRPAST`: WRITE DATA R7 with EOT6 (R > EOT,
  sector exists): record whether R7 is written (read it back), st0/st1, and c h r.
- Not-ready WRITE DATA and FORMAT on an empty drive: in `/FDC2` (`sec_fdc2.inc` `f2_nr`, today
  AL = 0 READ ID, 1 READ DATA; the section writes nothing and an empty drive keeps that true)
  add AL = 2 (opcode 0x45, DMA armed memory-to-device, 1 sector) and AL = 3 (0x4D, N3 SC8, 32
  bytes) as `NRWR`, `NRFMT`; compare `NRRD ... t_end_art=8 msr=D0:1:6 st0=49 dmacnt=03FF`
  (`FDC2A:59`) and `NRID end=I t_end_art=9` (`docs/probes/XE10T-XE10-FDC2B.TXT:36`; FDC2A's `:57` row is masked by the VFO order). Results: same ST0 48|u, result at ~6-8 ticks =
  the core's `NR_DATA_CYCLES` (done, nothing to change); a different time or an MSR other than
  10 then D0 = give the write and FORMAT their own constant
  (`pc9821_fdc.sv:379` `Not-ready execution phase, ARTIC ticks of 3.255 us`,
  :380 `localparam [15:0] NR_DATA_CYCLES`). Run on the Xe10 first, then the core with the same
  binary (`tools/hwprobe/README.md`), commit the capture under `docs/probes/`, decode with `xe10t_decode.py` and compare.

**C. D88 layout.** A D88 sector stored shorter than its N keeps only its stored bytes
(`tb_pc9821_fdd_write` W3b): the author's reading, to cite from NP2kai `diskimage/fd/fdd_d88.c`
`fdd_write_d88` (not re-read here); no Xe10 can measure an image format.

`/FDW` SETTLE has no valid READ ID yet: the captured binary sought cylinder 10, which the scratch disk
does not format, so every READ ID failed (MA on the Xe10, ND on the core;
`todo/storage/fdc-read-id-no-id.md`) and `rid_art` prints `-` in every row. The probe now seeks
0 -> 9, the last prepared cylinder; the row is re-captured with the B rows.
**Done when:** the B rows are captured on the Xe10 and the core follows them with benches (or
the item names the row that matched), and `fdd_write_d88` is cited for C. Timing: the
machine's WRITE/FORMAT results wait for the sector's angular position (`WR1` 52213 ticks,
`WRTC300` 52124, `WREOT` 57102, `WRMT` 73203, `FMT74H0` 105667, `FMT74H1` 96869), as READ DATA
does (`XE10T-XE10-FDC.TXT` `READ1` 51221 ticks, the core's `XR_R1` 369); the core answers within
2-7 ms. That is a guest-visible latency trade, raised to the maintainer, not part of this item.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://ia601607.us.archive.org/14/items/bitsavers_necdatashe79_1461697/uPD765_App_Note_Mar79.pdf: The uPD765 application note's READ ID flow chart contains a '2ND TIME INDEX HOLE' exit, meaning the chip counts index holes and gives up on the second one.
