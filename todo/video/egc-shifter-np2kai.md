# EGC shifter rows that rest on NP2kai alone.

- Status: **CAPTURE-PENDING**
- Theme: video

`tb_pc9821_egc` sections 10-11 and `tb_pc9821_egc_shift` sections 3, 7 and 8 take these values from NP2kai's
`mem/memegc.c`, with no hardware row:

- (a) **A word feed over several units at srcbit 8-15:** `shiftinput_incw` moves the source window one byte
  (`outptr++`, :611-623; mirrored in `shiftinput_decw`).
- (b) **A byte feed at dstbit 9-15:** `egc.stack < (UINT)(8 - egc.dstbit)` wraps (:374 and others), so nothing
  is ever stored.
- (c) **The descending direction** (sft bit 12) over several units.

**What the Xe10 already gives:** `docs/probes/egc-conformance/xe10/EGCSHFT.CSV` equals the core's run byte for
byte. It holds 256 single-unit copies, `S02_A_<src>_<dst>`, and the fingerprints `S05_DIR_DEC_FP0`
(`4E5C,92A0,AAAA,5655`) and `S05_DIR_DEC_FP1` (`05AC,15AD,26AE,35AF`). No bench replays them. The S05 stimulus
is not in the repository, so those two cannot be replayed. Affected: none known; games use srcbit 0-7 and
byte-aligned shifts, and master.lib's `egc_shift_down` sets bit 12.

**Step 1, ready now:** replay the 256 S02_A rows (source 96C3, prefill A55A, the CSV's actual column) in a
bench, through `tools/gen/gen_egc_compare_vectors.py`.

**Step 2, the Xe10 test:** a new probe `tools/hwprobe/egcshift` on `egcplane`'s `egc_prog`, core first.
Distinct source rows in four planes, destination prefilled A55A, 0x4A0 all planes, 0x4A2 = 00FF, 0x4A8 = FFFF;
dump four destination words of each plane.

- Word feed (0x4A4 = 28F0, length 63): srcbit 8, 9, 12, 15 with dstbit 0, 3, 8.
- The same with sft bit 12 from the row's last word: srcbit 0, 2, 8, 10 with dstbit 0, 2, 8.
- Byte feed (`mov [di],al`, even and odd addresses): dstbit 0, 7, 8, 9, 12, 15 with srcbit 0 and 2. Is the
  byte stored at all?

**Kit 14 (step 2 run as `XE10D /ESHFT`, step 19).**

- (a) and (c) hold on the machine: the 24 word-feed rows (srcbit 8, 9, 12, 15 ascending; sft bit 12 descending)
  equal the core's run byte for byte (`docs/probes/KIT14-XE10-ESHFT.TXT:29-52`). `tb_pc9821_egc_mask_pattern`
  section J asserts them.
- (b) is wrong in NP2kai and in the core: a byte feed at dstbit 9-15 stores. Every byte row but dstbit 0 with
  srcbit 0 differs from the core (`:55-76`); the destination bytes 0x0E80-0x0E85 (five byte stores 96 C3 5A 3C E1
  from 0x0E80, E, or 0x0E81, O; ope 0CF0, 4AE 001F), Xe10 then core:

  | row | Xe10 | core | | row | Xe10 | core |
  |---|---|---|---|---|---|---|
  | BE0_7 | 5B01860079A5 | 5B2D86B478A5 | | BO0_7 | 5A012DA55A01 | 5AA52D86B479 |
  | BE0_8 | 5A00C3003CA5 | 5A96C35A3CA5 | | BO0_8 | 5A0096A55A00 | 5AA596C35A3C |
  | BE0_9 | 5A0061801EA5 | 5AA55AA55AA5 | | BO0_9 | 5A804B255A00 | 5AA55AA55AA5 |
  | BE0_12 | 5A000CA003A5 | 5AA55AA55AA5 | | BO0_12 | 5AA009055A00 | 5AA55AA55AA5 |
  | BE0_15 | 5A0001A400A5 | 5AA55AA55AA5 | | BO0_15 | 5AA401015A00 | 5AA55AA55AA5 |
  | BE2_0 | 5A0003A500A5 | 5A5B0D68F3A5 | | BO2_0 | 5AA502005A00 | 5AA55B0D68F3 |
  | BE2_7 | 5A061A01E7A5 | 5AB61AD1E6A5 | | BO2_7 | 5A04B6A55B07 | 5AA4B61AD1E7 |
  | BE2_8 | 5A030D00F3A5 | 5A5B0D68F3A5 | | BO2_8 | 5A025BA55A03 | 5AA55B0D68F3 |
  | BE2_9 | 5A01868079A5 | 5AA55AA55AA5 | | BO2_9 | 5A812D255A01 | 5AA55AA55AA5 |
  | BE2_12 | 5A0030A00FA5 | 5AA55AA55AA5 | | BO2_12 | 5AA025055A00 | 5AA55AA55AA5 |
  | BE2_15 | 5A0006A401A5 | 5AA55AA55AA5 | | BO2_15 | 5AA404015A00 | 5AA55AA55AA5 |

  One reading fits 0x0E80-0x0E82 and 0x0E85 of every row and six rows whole: the byte enters a 16-bit shifter
  as a word with 00 in the other lane, and the store writes its own lane of the shifted word, the first unit
  masked below dstbit. 0x0E83 differs in 17 rows and 0x0E84 in 10, so the byte unit's length count (32 dots
  here) is the open part. MAME's egc_shift
  fits fewer rows. The fix replaces the core's byte feed (`pc9821_egc.sv`, the egcsftb_* path) and its
  reference; no game is known to feed the shifter bytes.
- **The re-arm rule: settled and fixed** (kit 15 step 11, `XE15D /SHRA2`,
  `docs/probes/KIT15-XE10-SHRA2.TXT:45-57`). Mid-run, a 0x4AE word write re-arms (W4AE with the same 003F and
  W4AEN with 002F store `41 27 04 05 C9 AF`), while 0x4AC with its own value, the byte 0x4AD and the byte 0x4AF
  re-arm nothing (`41 27 85 6B C9 AF`, as NONE). 0x4AC with a new shift (0005) shifts the rest of the run by it
  with no re-arm (`41 27 0A D7 93 5E`). `pc9821_iobus` now pulses the re-arm on 0x4AE only; the core's held
  pointers then give the W4AC5 row by themselves (`tb_pc9821_egc_regs` section F replays all seven rows). Not
  captured: a new 0x4AC shift that turns the direction of the shift. Settled under Linux
  (`docs/probes/LNX-XE10-SFTCPU.TXT`, `LNX-XE10-SHRA3.TXT`, `LNX-XE10-EGC4AE.TXT`; `tb_pc9821_egc_regs` sections
  G-K): a 0x4AC write between the 0x4AE re-arm and the first unit re-arms with the new shift, for srcbit and
  dstbit, CPU-fed and VRAM-fed (Brah - Choushinden's draw-back order); a 0x4AC 0000 alone after a run that ended
  stores the next word unshifted; a word OUT 0x4AE takes all sixteen length bits; and byte OUT 0x4AE 3F then byte
  OUT 0x4AF 01 gives a 64-dot run (the 0x4AF byte re-arms nothing, where NP2kai re-arms).
- **The byte feed: kit 15 step 12** (`XE15D /EBYTE`, `docs/probes/KIT15-XE10-EBYTE.TXT:30-88`, ten byte stores
  96 C3 5A 3C E1 87 1E 78 69 A5 from 0x0E80 (E) or 0x0E81 (O), 4AE = 000F, 001F, 003F; core
  `docs/probes/core/KIT15-CORE-ef429141d-s10-EBYTE.TXT`). The six sft-0 rows match the core; the 24 others differ.
  The length count is per run of stores: with sft 0070 (dst 7) from an even address, 16 dots write store 1 only
  (one dot, `5B`) and store 5 starts a new run; 32 dots write stores 1-5 and re-arm at store 7; 64 dots write
  stores 1-9. Kit 14's reading (the byte as a word with 00 in the other lane, its own lane stored, a 16-bit
  shift carried from store to store) gives every byte the even-address dst-7 rows store, except 0x0E84 at
  4AE = 003F (`78`, the reading `79`). It fails from an odd address: BO0_7 at 001F stores nothing at stores 2-3
  and starts again at store 5. No game is known to feed the shifter bytes, so the byte path stays NP2kai's.
- **EGCBYTE** (`docs/probes/LNX-XE10-EGCBYTE.TXT`, the sixteen byte stores at sft 0070 from 0x0E80 or 0x0E81,
  4AE = 0007, 000F, 0017, 001F, with and without a word C396 at 0x0E80 first; destination A5 5A): every row differs
  from the core, and the length's effect is not monotonic. From 0x0E80 with no word, 0007 and 0017 store 00 in
  every odd byte 0x0E81-0x0E8F and clear bit 0 of the even bytes 0x0E82 and 0x0E86-0x0E8E, while 000F stores only those bit-0
  clears and leaves the odd bytes 5A; 001F stores data (`a5 01 87 00 79 5a a4 00 f1 01 4a 5a a4 01 99 01`). The
  four planes are equal in every row. No reading above fits these rows yet.

**Done when:** step 1 is in, and the byte feed follows the machine with a fail-first replay of the kit 14 table
and the kit 15 EBYTE rows.
