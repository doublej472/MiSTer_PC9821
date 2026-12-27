# XAUTO probe rows that need a new or split step before the core can be judged.

- Status: **NEEDS RE-VERIFICATION**
- Theme: probe-corrections

Each part is a gap in a probe, not yet a divergence of the core. Part letters are cited elsewhere. All run
from `tools/hwprobe/xe10auto/mkauto.py`, core first.

**(a) The 4 KiB CG window of an ANK code.** Settled: a one-byte code's window repeats every 64 bytes, the
upper 32 reading FF at even and 00 at odd bytes (`docs/probes/KIT13-XE10-CG4A.TXT:1456-1463`, CG4B alike);
`docs/dev/cg.md` states the rule and `tb_pc9821_cg_read_path` asserts it.


**(b) EGC pattern register, row PPRS.** After a pattern load and NP2kai's reset values written to the EGC
registers, the Xe10 reads plane 0 as 0000 and keeps planes 1 and 2 (`X GVST PAT cfg=PPRS p0=000102030000` in
`docs/probes/XAUTO2-XE10-GVST.TXT`, `XAUTO2-XE10-GVSTS.TXT`, `XAUTO2-XE10-GVSTS2.TXT`). The core and NP2kai
keep all three: no register write clears the pattern. Which write does is unknown; FG or BG bit 0 is a guess.

- **Kit 13** (step 19, the split rows): only `PPRS_BG0` and `PPRS_OBG0`, the two that write 4AA = 0000 under
  ope 1200, clear plane 0's word and keep planes 1 and 2 (`docs/probes/KIT13-XE10-GVSTH.TXT:53`, `:55`,
  `p0=000102030000`); FB, OPE, FG0, OFG0 and SFT do not. The core never clears it (the same rows read
  `p0=000102030809`). Whether plane 0 follows BG bit 0 or only BG = 0000 is open.
- **Kit 14 steps 14 and 15** (`XE10D /PCLR`, `/PPRSB`): a BG write after a pattern load does not clear plane 0.
  It stores the written BG value in one pattern plane, a different plane on each row, until four rows have
  hit planes 0, 1, 2 and 3 in turn; later rows store nothing. PPRSB at c16=0 (`docs/probes/KIT14-XE10-PPRSB.TXT:29-31`):
  BG0 puts 0000 in plane 0, BG0001 0001 in plane 1, BG0002 0002 in plane 2, then BG0100 (plane 3 is not
  visible at c16=0), BGFFFE, S01, S10 and S11 change nothing; at c16=1 no row changes a plane. PCLR at c16=0
  (`docs/probes/KIT14-XE10-PCLR.TXT:30-32`): BGW_0000, BGW_0001 and BGW_0003 hit planes 0, 1 and 2; the rest
  change nothing. At c16=1 (`:49-53`) the run starts later: BGW_FFFF hits plane 0, BGW_5AA5 plane 1, BGB_LO (a
  byte 00 at 0x4AA) plane 2 as 0000, BGW_NK (no KFB) plane 3; NONE through BGW_FF00 and BGB_HI change nothing.
  The program of each row is the same in both passes, so the plane and the start of a run follow machine state
  the probe does not set. The as-found pattern differs too: plane 2 reads 0020 at every kit 14 step (`cfg=AF`,
  14-19), 0000 in kit 13, as if an earlier BG write had landed there. The core and NP2kai never write the
  pattern from 0x4AA.
- **Kit 15 steps 9-10** (`XE15D /PPRSF`, `/PPRS3`). PPRS3 (`docs/probes/KIT15-XE10-PPRS3.TXT:30-85`): the
  value lands whole, in the plane a run has reached. At c16=0, B1 1111 lands in plane 0, B2 2222 in plane 1, B3
  3333 in plane 2 (B4, plane 3, is not shown at c16=0); B5-B8, TWO (two writes), RDB and B1R-B4R land nowhere.
  At c16=1 B1 lands nowhere, B2 2222 lands in plane 0 (`:61` `p0=000102032222`), B3 in 1, B4 in 2, B5 5555 in
  plane 3 (`:67`), and nothing after. PPRSF, first in its boot (`docs/probes/KIT15-XE10-PPRSF.TXT:28`, `:31`):
  B1 lands in plane 0 at c16=0 and in plane 1 at c16=1. The core and NP2kai never write the pattern from
  0x4AA, and the core drops a BG write under selector 00 (`pc9821_iobus.sv`, `HX_04AA`).
- **One rule fits kits 14 and 15.** A 4-bit count of the 0x4AA writes made under fgbg selector 00 (the word, or
  the low byte; a byte at 0x4AB does not count): a write lands in pattern plane n while the count n is 0-3,
  and the count wraps at 16. PPRS3 makes exactly 12 such writes between B4 of the first pass and B2 of the
  second (B5-B8, two in TWO, one in RDB, B1R-B4R, B1). Kit 14 PCLR fits with BGB_HI not counted
  (`docs/probes/KIT14-XE10-PCLR.TXT:32`, `:49-53`), and PPRSB with S01/S10/S11 (selectors 01/10/11) not
  counted. The rows' own KFB writes are made under selector 01 and do not count. The count is 0 at the first
  counted write of every section in kits 14 and 15.
- **What the rule does not explain.** Kit 13 GVSTH (`docs/probes/KIT13-XE10-GVSTH.TXT:49`, `:53`, `:55`): PPRS,
  PPRS_BG0 and PPRS_OBG0 each write 0000 under selector 00 and all three land in plane 0, with PBG0 (0003,
  selector 00) landing nowhere before them. A count would put them in three planes. PPRS and OBG0 write under
  ope 0000, BG0 under 1200. And something writes 0000 to plane 0 between PPRSF and PPRS3's first row (PPRS3's
  AF row, `:27`, `p0=000102030000`, while PPRSF left 0809): the exit's reset-value write (selector 00, ope
  0000) at a count of 2, or a reset of the count. A write under ope 0000 landing in plane 0 and clearing the
  count would fit kit 13 and the AF rows, but nothing tests it. Not modelled: no software is known to write
  0x4AA under selector 00 and use the pattern after it.
- **EGCPPRS** (`docs/probes/LNX-XE10-EGCPPRS.TXT`; after the load 0809 4849 8889 C8C9, twenty writes 1111-FFFF,
  0001-0005 under selector 00, the pattern stored after each):
  - **The count wraps at 16.** In CNT, 1111 lands in plane 1, 2222 in 2, 3333 in 3, 4444-FFFF nowhere, then 0001 in
    plane 0, 0002 in 1, 0003 in 2, 0004 in 3 and 0005 nowhere. Every row's first write lands in plane 1, so one
    counted event comes between the row's start and its first write (the KFB BG write under selector 01 and the
    pattern load are the candidates), and the count does not carry from row to row.
  - **Not counted, nothing reset:** a write under ope 0000 at the fifth (OPE0), a byte OUT 0x4AB 00 before each
    (BYTEH) and a 4A4 <- 1000 before each (W4A4) leave the rows as CNT. A byte OUT 0x4AA counts and lands as 00xx
    (BYTEL).
  - **Between rows** plane 0 reads the loaded 0809 again while planes 1-3 keep the last values landed (the k=0
    word of OPE0 onward: `0809 0002 0003 0004`), and as found plane 0 read 0000 with 4647 8687 C6C7 in planes 1-3.
  - The core keeps 0809 4849 8889 C8C9 after every write.

**Done when:** the rule is known and a fail-first row in `tb_pc9821_egc_mask_pattern` expects the capture's
  planes.

**(c) The IDE data port with no transfer.** Settled, not modelled. 0x0641 reads FF on every row, both banks and
both devices, as the core does (`tb_pc9821_ata_regs`, `tb_pc9821_atapi` C1). 0x0640 reads a property of each
drive: 06 from the hard disk (a CF card) whatever the access before it
(`docs/probes/KIT13-XE10-IDE6402.TXT:9-13`), and from the CD drive what the last task-file register accessed,
read or written, reads now (`:17-21`: 03 after 0x0644 <- 3C, `:18` `step=S02 st=50 r640=03`, as 0x0644
reads at `:23`; `ide640_decode.py`'s LAST-REGISTER). The owner reports this CD drive faulty. With device 1
selected 0x0640 reads the interface's 0E. The core reads 00 on both banks; `pc9821_ata.sv`, `pc9821_atapi.sv` and
`docs/user/troubleshooting.md` give the measured values. No software is known to read 0x0640 outside a
transfer.

**(d) IDEKI warm READ SECTORS.** Settled: the Xe10 and the core both set DRQ and 0x0433 bit 0 in the same
sample (`docs/probes/XUNI-XE10-IDEKI.TXT`, `docs/probes/core/XUNI-CORE-6fe99a325s10-IDEKI.TXT`).

- **Done when:** `tb_pc9821_ata_ideki.sv` cites the new core capture at its RD_0M and RD_0S rows.

**(e) IDEK data checks on a blank sector.** The GEOM and SHAPE rows summed LBA 1000, which is all zero on the
boot card (`ck=0000 ck_ref=0000`, `docs/probes/XAUTO-XE10-IDEK.TXT`), so they prove nothing about the data.
The probe now takes the first non-blank sector, a CRC-16, and prints the bank.

- **Done when:** the rebuilt `/IDEK` has run attended on the core, then the Xe10, and
  `todo/storage/xe10n-idek.md` cites the new rows.
