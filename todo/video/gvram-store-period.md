# GVRAM store period: the residuals of the Xe10 table.

- Status: **VERIFIED (HW)**
- Theme: video

**Settled by the Xe10-matching policy (ce67148b3) and the Xe10-timing rule (c5138c16f).** Every cell here
is priced under CPU IO port timing `Xe10` only, so each follows the capture as closely as it can, erring faster; `Fast`
is unchanged.

- (a): add the flag and the one TDW cell for a word after a split pair (298 `_O`, 347 `_A`), with a fail-first
  row in `tb_pc9821_gvram_xe10_store`.
- (b) and (d): charge the fast state (about 200 ns for (b); 140.7 ns a store and 649 a read for (d), kit 13)
  unless kit 16 names the rule that flips it. The upper state charged now leaves the core 40-46 % slower than
  the Xe10 on half the rows.
- (c): the aperture gets its own cells at the captured 730.4-731.2 and 591.3-592.9 ns. The core's 755.8 and
  603.2 are slower.
- (e): option (2), the open-bus class for the empty on-board windows in `Xe10` timing (about 20-40 ALMs, no
  effect in `Fast`), priced with `todo/capture-pending/window-access-cost.md`.

The cells change in `tools/gen/xe10_classes.csv`, followed by a regeneration.

With OSD CPU IO port timing = Xe10 every GVRAM, text and PEGC access is priced from `tools/gen/xe10_classes.csv`
(`docs/dev/gvram-timing.md`). The core lands within 3.4 % of every fixed-offset row and every RMW and plain
string row of `docs/probes/XE10V-XE10-MISAL1.TXT`
(`docs/probes/core/XE10V-CORE-grcgmis-2a8b78b5-s2-XE10-MISAL1.TXT`). `_A` is on a graphics line, `_O` and `_V`
off it. The EGC dword store (EGCD_31V) is `todo/video/egcd-31v-store.md`.

**(a) A TDW word string from an odd DI.** The machine takes 298 ns a word `_O` and 347-348 `_A` (MISAL1 :123,
:276); the core 276 and 315. Each pair costs the machine 45 or 65 ns more than its two accesses: a word after
a split pair is slower. **Decision:** leave it (8-9 % fast), or add one flag and one table cell for an access
after a split one, in the TDW class.

**(b) The plain two-word store has two states.** A dword or a word at offset 1 takes about 200 ns (228 `_A`)
or 282 (322 `_A`), and the state flips between two runs in one boot, the opposite way for the two shapes:
`PLN_W1_O` 195.9 (MISAL1 :135) and 281.3 (`docs/probes/XE10V-XE10-MISAL2.TXT:135`), `PLN_D0_O` 285.3 and 201.1
(:165). The table charges the upper state, which `docs/probes/XE10T-XE10.TXT:68-72` always reads, so the core
is right on one state and 40-46 % slow on the other. No title is known to depend on it. The mean would be
right on neither.

**Xe10 test for (b):** `sec_misal.inc` in XE10V with `/REP`; six passes per boot of the PLN rows in the orders
`W1,D0`, `D0,W1`, `W1,W1`, `D0,D0`, after a 60-frame wait, and after `TDW_D0` or `RMW_D0`; DI = 0 and 8; and
each row alone in a fresh boot. A state that follows the previous row or the alignment is a rule to model. One
that follows time or the pass is not: keep the upper state. Run XE10Y `/PKAB` in the same boot.

**(c) The aperture's loads.** The 0xF00000 aperture is charged as the packed bank. Its own loads at 24 kHz in
256 colours measure 731.2 and 591.3 ns (`docs/probes/XE10Y-XE10-RUN3-APER2.TXT:40`, `:64`) against the table's
761.4 and 622.3. **Decision:** its own cells, or accept 4-5 %. Kit 15 repeats it: PAR 730.4 and 592.9 ns
(`docs/probes/KIT15-XE10-APERC.TXT:264`, `:304`), PKR 759.0 and 624.7 (`:95`, `:207`); the core 755.8 and 603.2.

**Adjacent rows, settled (kit 14 steps 32-33).** A GRCG RMW word store costs the same whatever its data and plane
mask: 260.7-273.4 ns net at `_24A` and 222.5-228.9 at `_24V` for data 0000, FFFF, 55AA and 0x7C = C7, against TDW's
158.9 and 139.9 (`docs/probes/KIT14-XE10-RMWT.TXT`); the core is within 5 % on every row
(`docs/probes/core/KIT14-CORE-beca58581-s1-RMWT.TXT`). A compare read under 0x7C = C0 takes what it does under
80: 750.2 ns at 24 kHz and 686.6 at 31 kHz, the core 1.7 % faster (`KIT14-XE10-TCRC0.TXT`).

**(d) The PEGC packed store has two states** on a graphics line at 24 kHz: about 145 or 181 ns, fixed within a
row. `/MISAL2` always reads the low one and `/RDLAT` the high one; `/PKAB` flips
(`docs/probes/XE10Y-XE10-REP.TXT`, `docs/probes/XE10Y-XE10-PKAB_AB.TXT`); turning the L1 off does not explain
it. GD_24A moves too between runs of one binary (287, 404, 289 counts, line 78 of
`docs/probes/XAUTO2-XE10-GVSTS.TXT`, `docs/probes/XAUTO2-XE10-GVSTS2.TXT` and
`docs/probes/XAUTO2-XE10-GVST.TXT`), so run-time state sets it. The 31 kHz rows are stable. The table keeps
the high state, 182.8; the 24 kHz text stores in 256 colours look alike (162.1 against 139.9). **Xe10 test:**
`XE10K /PKAB /AB` and `/PKAB /AB /NOSTATE` in one boot show whether the STATE line's register reads select it.

**Recommended:** the flag for (a) if it is to be closed; the upper state for (b) and (d) unless a capture
names a rule.

**Kit 13 (step 10):** the STATE reads are not the cause: `/NOSTATE` reads 141.5, 137.8, 140.9, 139.1 ns a
store, and `/PKAB` rounds 2-3 about 140.7 with the reads in (`docs/probes/KIT13-XE10-PKABN.TXT`,
`docs/probes/KIT13-XE10-PKAB.TXT`). The slow state shows only in round 1 of the first run in a boot, flipping
between rows, and slows reads too (784 against 649 ns). Over a session the low state (140.7 store, 649 read)
is the steady one; the core charges the slow one everywhere (190, 781). Decision (a) should weigh this.
**Kit 14 (steps 20-24).** Both states follow the probe's own sequence, the same in every run; neither time
nor the row's shape or alignment sets them.

- (b) `/PLNORD` (`docs/probes/KIT14-XE10-PLNORD.TXT`): the plain store rows alternate fast and slow, one row to
  the next, through all 168 PLN rows of six passes, whatever the order (WD, DW, WW, DD), DI (0 or 8), a 60-frame
  wait or a TDW or RMW row between them, starting fast: W 195.5-200.3 and D 199.5-202.7 ns a store (pit) fast,
  W 280.1-285.7 and D 283.7-290.1 slow. `/W1ONLY` and `/D0ONLY` (`KIT14-XE10-PLNW1.TXT`,
  `KIT14-XE10-PLND0.TXT`) alternate the same way from a slow first row, so DI 0 is slow and DI 8 fast in every
  pass. The core charges the slow state on every row (`docs/probes/core/KIT14-CORE-beca58581-s1-PLNORD.TXT`).
  Each row stores an even number of times (six windows of n = 1024 or 512) from the same code address, so
  what flips the state is something the harness does once per row.
- (d) `/PKAB` three times in one boot and once two minutes in (`KIT14-XE10-PKAB1.TXT`, `PKAB2`, `PKAB3`,
  `PKAB2M`): the four runs read alike, row by row and round by round. PKW_1 is slow in round 1 (181.2-182.0)
  and fast in rounds 2-3 (143.9-146.2); PKW_3 and PKD_1 flip the other way (281.3-282.1 then 356.0-358.4;
  356.0-359.2 then 279.8-282.1); the late PKW row is fast in round 3 only (143.9-146.2). XCW_1 and XAW_1 take
  228-230 or 319-323 in a pattern that differs between runs. The core charges the high state everywhere
  (PKW 190.7, PKW_3 367.2).
- **Kit 15 step 14** (`XE15D /PLNTOG`, `docs/probes/KIT15-XE10-PLNTOG.TXT`; two passes of W8, then S, R, C and F
  with five rows each). Each row flips the state, as in kit 14: W8 reads fast, slow, fast ... (pit 493-506
  against 704-716 per 1024 stores, about 200 and 283 ns). One plain store, one GVRAM word read or one file commit
  (INT 21h AH=68h and 0Dh) between rows leaves the alternation running. One console line between rows flips it
  back: all ten C rows of both passes are fast (`:82` `pit=494/503/509`, `:85` `pit=491/495/514`), and the
  alternation resumes after them. So the state follows an event that the row's harness and the DOS console
  output both make once (an even count of them keeps it), not time, a GVRAM access or disk I/O. The core
  charges the slow state on every row (`docs/probes/core/KIT15-CORE-ef429141d-s10-PLNTOG.TXT:28`,
  `pit=710/710/712`).
- **Kit 16:** split the console line: a text-VRAM word store, a text GDC CSRW (cursor) command, INT 18h AH=13h,
  a port 0x60/0x62 status read, and INT 29h with one character, each between rows; and the harness's own
  per-row steps (`vc_rearm`, the row line to disk) one at a time.

**Done when:** (a) and (e) have their cells with fail-first rows; (c) has its own cells with a fail-first row in
`tb_pc9821_xe10_aperture`; and (b) and (d)
follow a captured rule with a bench per state, or charge the fast state with a fail-first row in
`tb_pc9821_gvram_xe10_store`, and `docs/dev/gvram-timing.md` states why.

**(e) 0xB8000 with 256 colours on.** The window reads FFFF and drops stores (`X CELLS B8`), and each access
takes a fixed bus cycle. Net per access (PIT, n = 512, nop 0): word read 399.7 ns, dword read 750.2, word store
359.2 ns a store, dword store 708.9 (`docs/probes/KIT15-XE10-APERC.TXT:111` `BRW_2PA unit=w`, `:119`, `:127`,
`:135`). The figures are the same on and off a graphics line and in modes 2P, 3P and 48 (`:223` `BRW_2PV`,
`:551` `BRW_3PA`, `:650` `BRW_48A`), and in two earlier sessions (`docs/probes/XE10Y-XE10-CELLS.TXT:111`
`BRW_2PA`, `docs/probes/XAUTO2-XE10-CELLS3.TXT:111` `BRW_2PA`). Stores are posted: the word-store time does not
grow up to 32 `nop`s (`docs/probes/KIT15-XE10-APERC.TXT:132` `nop=32`); reads add every `nop` past 2.

- **Not a GVRAM cycle.** The plane-G read there in 16 colours costs 623.9 ns off a line and 697.0 on one, a
  store 142.6 (`GV_RD_PLAIN_1W_24V`, `GV_RD_PLAIN_1W_24A`, `GV_WR_PLAIN_1W_24V` in
  `tools/gen/xe10_classes.csv`); the hole is faster to read, slower to store and blind to the raster.
- **The same cycle as the other empty on-board windows.** The text gap at 0xA5000 reads in 399.4 ns net and
  0xE0000 in digital mode in 399.7, its store 333.0 (`docs/probes/KIT13-XE10-IOK.TXT:116` `MA5000`, `:164`
  `ME0000D`, `:166` `ME0000DW`); the hole's word read is 399.7 and its store 334.6 net. An empty C-bus window
  (0xC0000, 0xD0000, 0xCC000) is a different, slower cycle, 717 ns (`:112` `MC0000`). A dword is two word
  cycles (750.2 against 2 x 399.7): a 16-bit bus.
- NP2kai maps the hole to `memnc_rd16`/`memnc_wr16` (`i386c/cpumem.c:618`), which charge no wait; MAME returns
  FFFF for the third bank (`src/mame/nec/pc9821.cpp:321-322`) with no wait. Neither models the cost.
- The core sends every one of these windows to `pc9821_open_bus`, about 95 ns net whatever the timing
  (`docs/probes/core/KIT15-CORE-ef429141d-s10-APERC.TXT:111` `BRW_2PA unit=w`; `MA5000` and `ME0000D` alike in
  `docs/probes/core/KIT13-CORE-9511e55a0-s3-IOK.TXT:116` `MA5000`).
- No title is known to touch these windows; a planar clear left running after the switch to 256 colours
  would (32 KiB at 0xB8000: about 5.9 ms on the Xe10, 1.4 ms on the core).

**Options.** (1) Leave it: speed only. (2) Under Xe10 timing, one open-bus class for the empty on-board
windows (0xB8000 and the plane-mode banks under 256 colours, 0xA5000-0xA7FFF, 0xE0000 in digital mode): read
latency 399.7 / 750.2 ns and store period 359.2 / 708.9 by width, rows in `tools/gen/xe10_classes.csv` and a
wait counter in `pc9821_open_bus` (one counter, a 2-bit class from `pc9821_memory_map`; about 20-40 ALMs, no
effect in Fast). The C-bus windows are a second class, from `todo/capture-pending/window-access-cost.md`.
Benches: `tb_pc9821_open_bus` and `tb_pc9821_io_class` with the cells above, fail-first.

**Kit 16 (`XE10T /CELLS`, bounded memory loops):** in one boot, byte, word, misaligned word (offset 1) and
dword reads and stores with the `nop` sweep at 0xB8000 (256 colours), 0xA5000 and 0xE0000 (digital mode); the
same at 0xA8000 and 0xB0000 with the 256-colour plane mode on (0xE0100 = 1, put back after); and store rows at
0xC0000 for the C-bus class.
