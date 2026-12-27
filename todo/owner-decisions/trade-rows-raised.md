# Trade rows still open: a disposition for each.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**Sorted under the Xe10-matching policy (ce67148b3):**

| row | class | disposition |
|---|---|---|
| T25 | policy | taken: 0x68 plus the unit, as in the UNIT rows of `docs/probes/XE10T-XE10-FDC2B.TXT`. Its bench also checks that `DISK_EQUIP` keeps the Xe10's value |
| T83 | policy | refused: a stale prefetch is the policy's own example of a quirk that breaks games, and `docs/dev/known-differences.md` lists it |
| T101, T112 | mode | taken for CPU IO port timing `Xe10` by the Xe10-timing rule (c5138c16f), unpaced in `Fast`: T101 a 677 ns class row for EGC reads, T112 the Xe10's extra 16-22 ns on an I/O after a non-I/O instruction in the `Xe10` arm of `pc9821_iobus`. Area not priced; a large cost goes to the owner with the default "build it" |
| T98, T117 | device | taken after this release, under a device-timing option to be added (question 3); until then the devices keep their current timing in both modes. The CPU IO port timing option prices CPU accesses only, not a device's own rate. T98: the paced build options in every preset (1400 ns a word, 1401 a dot). T117: the step time from SRT (`todo/storage/disk-mechanics.md`). Area not priced; a large cost goes to the owner with the default "build it" |
| T55 | policy | refused: 0.19 ppb is far inside any crystal's tolerance, so no capture can tell the two apart |
| T20 | settled | refused: at 97.5 us a sector the core already beats the Xe10's 143.2, and wider bursts gain nearly nothing for their area |
| T26 | settled | refused: it gives up read speed for pin timing (`AGENTS.md`, never reduce performance to meet timing) |
| T33, T34 | test | the rate model at depth 4 and at K = 3, against the Xe10's fast-state PKW, PKD and PKR rates (`docs/probes/XE10W-XE10-MIS2RUN1.TXT`, kit 14 `PKAB`). Refused if slower than the Xe10; otherwise it joins the area rows below |
| T39 | test | read how Main_MiSTer uses the `sd_lba` word. Take the row if it reads the word only for a slot whose read or write bit is set, and refuse it otherwise |
| T90, T118 | test | a six-seed sweep per side of `CHAIN_KEY_REG` against `WRITE_CHAIN`, with the real-controller lines. Take the one that keeps the clk_sys and `pll_hdmi` margins |
| T104 | test | price it in the fork with `res_exp_map.py` and Dhrystone. It only removes refills, so the policy allows it, and the area decides; a large cost goes to the owner |
| T119 | test | an Xe10 row for the TLB size: page walks timed with 16, 24, 32, 48 and 64 pages touched in a loop, at a page stride and at an 8-page stride. Take the 8 x 4 shape only if the Xe10 shows 32 entries and the area is small: it is slower than now, but never slower than the Xe10 |
| T63, T73 | open | value-identical. T63 reopens after the next Quartus change, T73 after a new path census |
| T10, T16, T19, T42, T56, T61, T68 | owner | area bought with speed or fit margin. Each is still faster than the Xe10, or not guest-visible |
| T76 | owner | about 674 ALMs to overlap the two IDE banks |

**Owner question 1:** for the area rows T10, T16, T19, T42, T56, T61 and T68, either hold them in reserve as
T113 is, taking one only when a sweep fails placement, or refuse them now. **Recommended:** reserve them, except
T56, which should be refused, since a stability argument should not replace the synchroniser that every other
audio crossing uses.

**Owner question 2:** for T76, either build the second IDE engine (about 674 ALMs, more than the device has
free) or keep the shared engine and list in `docs/dev/known-differences.md` that a command to one bank waits
for the other bank's transfer. **Recommended:** keep the shared engine. First run an Xe10 row with a command on
bank 1 during a bank 0 transfer, to see whether this differs from the Xe10 at all.

**Owner question 3 (answered 2026-12-22):** device timing that the CPU IO port timing option does not select
(the GDC's draw rate T98, the floppy seek T117 and `todo/storage/disk-mechanics.md`, the keyboard's answer pace,
the MPU's ACK) does not go under that option. The owner: "For now we can rename it CPU IO port timing, and we can
add more later after this release for device timing, etc." The OSD option is named **CPU IO port timing** and
sets only the cost of a CPU access. Device pacing is work after this release, under a device-timing option to be
added; until then each device keeps its current timing in both modes.

These rows of `docs/dev/trade-candidates.md`, "Open", have no disposition: T10, T16, T19, T20, T25, T26, T33,
T34, T39, T42, T55, T56, T61, T63, T68, T73, T76, T83, T90, T98, T101, T104, T112, T118 and T119. T113 is held in reserve for a placement failure (`docs/dev/trade-candidates.md`).

**Rows with a measured case:**

- **T83**, the CPU prefetch behind a store with a displacement and an immediate. On the Xe10, code changed up
  to the end of the next 16-byte line still runs the old bytes (`docs/probes/KIT1-XE10-SM.TXT`,
  `docs/probes/KIT2-XE10-SM2.TXT`), with unexplained exceptions for a field across a line. The core's captures
  are from an earlier CPU and must be made again. A fork change first.
- **T90**, the SDRAM row kept open (tag `archive/sd-impl`): use the `CHAIN_KEY_REG=1` variant after a 6-seed
  sweep per side. It moves the real-controller pins (boot 1722180, Dhrystone 235346).
- **T101**, EGC reads at the Xe10's 677 ns (`docs/probes/EGCP.TXT`). Its core side is the `/EGC` part of
  `todo/capture-pending/xe10t-core-run.md`.
- **T33, T34**, judged against the PKW, PKD and PKR rows of `docs/probes/XE10W-XE10-MIS2RUN1.TXT`, at the
  higher of the two 24 kHz rates (`todo/video/gvram-store-period.md`).

**Limits of the captures that rows quote** (taken rows included):

- T10, T20, T85: IDELAT has no core run. Its 143.2 us is the guest's word loop alone; the command-to-DRQ time
  has two modes (77 us or 1 ms) that its medians hide; T85's "at least 76 us" includes about 7 us of the
  probe's own time.
- T41, T101: an EGC read fetches all four planes, so these rows cannot show a dependence on the plane count.
- T68: the GRCGPACE figures have no 16-bit control and no committed capture.
- T83: the "fresh" R1 of SELFMOD runs from lines already in the L1, so R1 against R2 is not cold against warm.
- T99: the OPNAX row includes the 20 ms idle tail, its decoder gives the Xe10's capture a core-side cause, and
  the bench models two I/O accesses where the probe makes four.
- T103: a core dump from an older draw path (`todo/video/gdc-draw-replay.md`) and a wait that is not an
  end-of-draw wait (`todo/video/gdc-figure-start.md`).
- PEGCRD reads each row right after its own write, so it does not prove 256 separate entries.

**Done when:** every row is taken, refused, or left open with the condition that reopens it. A taken T83
reproduces the SELFMOD tables; a taken T90 costs no clk_sys or `pll_hdmi` margin on the sweep, keeps
`tb_pc9821_sdram_chain` green and moves the pins with its attribution; a taken T101 has a class row and a
fail-first bench.
