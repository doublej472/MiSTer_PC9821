# GVRAM store period: the residuals of the Xe10 table.

- Status: **DECISION (OWNER)**
- Theme: video

A capture is owed for (b). OSD I/O timing = Xe10 prices every GVRAM store by mode (GRCG RMW, TDW,
plain),
width (one 16-bit GVRAM word or two: a dword, or a word at dword offset 1) and raster (on a
graphics line or not), from XE10V `/MISAL` on the machine (`docs/probes/XE10V-XE10-MISAL1.TXT`,
`-MISAL2.TXT`; the generated class table `tools/gen/xe10_classes.csv`, priced in
`src/pc9821/core/pc9821_gvram_arb.sv` from `pc9821_xe10_timing_pkg`;
`tb_pc9821_gvram_xe10_store`; `docs/dev/gvram-timing.md` "Two GVRAM words"). The core's run of the
same kit (`docs/probes/core/XE10V-CORE-grcgmis-2a8b78b5-s2-XE10-MISAL1.TXT`) lands within 3.4 %
of every fixed-offset row and every RMW and plain string row. ns = `pit` median x 406.9 / n, nop
0. Two residuals remain:

(a) **TDW word string from an odd DI** (`TDW_SW1`, `TDW_SW3`, `TDW_MW1`, `TDW_MW3`, `TDW_WA`:
offsets 1 and 3 alternating). Machine 298 ns a word off a graphics line (`_O`), 347-348 on one
(`_A`), the same in both runs (MISAL1 :123/:126/:276/:279, MISAL2 the same lines); core 276 /
315 (-7.6 % / -9.3 %). The core charges each access its own class, so a pair costs W1 (211 /
245, one dword access) + W3 (340 / 390, two accesses) averaged = 275 / 317; the machine charges
about 45 ns (`_O`) / 65 ns (`_A`) more per pair than that sum, an order effect (a word after a
split pair) the per-access table does not model. The single-offset rows (`TDW_W1`, `TDW_W3`) are
within 2.1 %. No capture isolates the rule; the cheapest model is one extra period term on a
non-split access that follows a split one, in the TDW class only.

(b) **The plain two-word store is bimodal on the machine**: a dword (`PLN_D0`) or word at offset
1 (`PLN_W1`) reads about 200 ns (`_A` 228) or 282 (`_A` 322), and which mode a row reads FLIPS
between the kit's two runs in one boot, in opposite directions for the two shapes: `PLN_W1_O`
195.9 in MISAL1 :135 and 281.3 in MISAL2 :135, `PLN_D0_O` 285.3 and 201.1 (:165); `_A` W1 223.7
/ 322.3, D0 228.1 / 321.9 (:318). The word-string rows follow: `PLN_SW1/MW1/SW3/MW3` 283-289 in
MISAL1 and 250 in MISAL2 (`_O`), 282-286 / 327-329 (`_A`); `PLN_WA` 253 / 284 (`_O`), 282 / 327
(`_A`). XE10T `/GVRAM W32` (`XE10T-XE10.TXT:68-72`, nop 0-16) reads the upper mode, 278 ns, at
every device-bound point. The table (`GV_WR_PLAIN_2W_*`, from MISAL2 :318, 321.9 ns `_A`)
charges the upper mode, so the core is exact on the rows that read high (`PLN_D0_A` core 329.0
is +44.3 % against MISAL1's low 228.1 and +2 % against MISAL2's 321.9; `PLN_W1_A` core 325.8 is
+45.6 % against MISAL1 and +1 % against MISAL2). The same two-state signature is
`todo/video/gvram-store-period.md`'s PEGC
packed-store entry below (145 / 181 ns fixed per row, chosen before it); a common cause (a
refresh or video-fetch beat the store stream phase-locks to) is not established.

Affected software: none known. The wipe that motivated the table (C-Lab logo) uses RMW
(`docs/probes/RWIPE-XE10.TXT`), which is not bimodal; plain 32-bit plane stores in a tight loop
are the only exposure, and a 2.4x spread on one kind of store means no single value is right.

**Options.** (1) Leave both: (a) costs 8-9 % on TDW odd-DI string stores, (b) is exact on one
mode and 40 % slow on the other; zero risk, no area. (2) Model (a) only: one flag bit in the
arbiter's store class (the previous access was a split) and one table cell; bench from MISAL1
:276 (347.3 ns) with expected value from the capture; deterministic. (3) Charge (b) at the mean
(about 240 ns / 275 `_A`): halves the worst error on both modes, but is right on neither and
contradicts XE10T W32's steady upper reading; not recommended. (4) Model (b)'s phase: needs the
capture below, and is worth it only if the rule is a function of observable store history; if it
depends on the DRAM/refresh phase it is not reproducible and the upper mode stays.
Recommendation: do (2) if the owner wants (a) closed, keep (b) at the upper mode unless the
capture names a rule.

**Xe10 test for (b)** (extend `tools/hwprobe/xe10t/sec_misal.inc`, built into XE10V only; XE10Y
does not carry `/MISAL`, and `/REP n` exists only in XE10Y, so add `/REP` to the XE10V build or
run the kit's two runs plus extra boots). Per boot, 6 passes of the PLN rows `_A` and `_O` in
each of these orders, recording per row pit, the previous row's tag and the time since boot:
`W1,D0`; `D0,W1`; `W1,W1`; `D0,D0`; `W1` after a 60-frame wait; `D0` after a `TDW_D0`/`RMW_D0`
row (store history); each with the loop's alignment of the first store (DI = 0 and 8). Also run
`PLN_W1` and `PLN_D0` alone in a fresh boot. Meaning: (i) mode follows the previous row's class
or shape -> a store-history rule, model it (option 4) with a bench per ordered pair from the
capture; (ii) mode follows the pass number or time (alternates run to run regardless of order)
-> an unobservable phase, keep the upper mode and close (b) with the capture cited; (iii) mode
follows the loop's start alignment -> a fixed rule in DI, model it. The same boot should rerun
XE10Y `/PKAB` rows for the PEGC two-state entry so the two are compared.

**Done when:** the owner picks an option; for (a) a bench in `tb_pc9821_gvram_xe10_store` holds
`TDW_SW1` at 298.8 ns `_O` / 347.3 `_A` (MISAL1 :123, :276) within one clk_sys and fails before
the change (core 276 / 315); for (b) either the capture's rule has a fail-first bench per mode,
or the item is closed as unmodellable with the upper-mode choice stated in
`docs/dev/gvram-timing.md`.

**Xe10 class table: the aperture's own read class.** **DECISION (OWNER)** (the aperture's read
class). OSD I/O timing = Xe10 prices every GVRAM, text-RAM and PEGC packed access from
`tools/gen/xe10_classes.csv` by display mode and raster phase; every cell still declared a fallback
is so on purpose (unreachable, or the upper mode of a bimodal store, the two-state store below),
so no capture is owed. The 0xF00000 linear aperture is measured
(`docs/probes/XE10Y-XE10-RUN3-APER2.TXT`: it is the packed bank 0, and costs what the packed
bank costs) and the core routes it through `pc9821_pegc_xe10_pace` with the packed classes
(`tb_pc9821_xe10_aperture`). Left: the aperture's measured loads at 24 kHz with 256 colours
(731.2 / 591.3 ns net, `:40` PAR_2PA, `:64` PAR_2PV) sit 4-5 % below the table's
PK_RD_24PA/PK_RD_24PV (761.4 / 622.3), so the core's aperture read is slower than the machine's
there. **Done when:** the aperture's loads get their own measured cells with a
`tb_pc9821_xe10_aperture` row, or the owner accepts the 4-5 % as within the table's tolerance. The
bench's "Expected values"
header line cites the measured 731.2 / 144.6 ns while it asserts the packed cells 761.4 / 182.8;
the change that closes this entry brings that line into line with what the bench asserts.

**PEGC packed store: two states.** **CAPTURE-PENDING.** On the Xe10 a 24 kHz PEGC packed store
on a graphics line runs at one of two rates, about 145 or about 181 ns per store, fixed within a
row and chosen by something before it: /MISAL2's sequence always reads the low state and
/RDLAT's always the high one (in every binary and in both `/REP` passes,
`docs/probes/XE10Y-XE10-REP.TXT`), while `XE10Y /PKAB` flips between rows and even between the
nop points of one sweep, in both test orders and every factor row
(`docs/probes/XE10Y-XE10-PKAB_AB.TXT`; the L1 off, `-PKAB_N.TXT`, does not explain it, and
`-PKAB_D.TXT`'s drain read cannot test the write buffer, `time_call`'s I/O reads emptying it
first). What sets the state is unknown. PKAB's M/R rows each follow a STATE line's register
reads; `XE10K /PKAB /AB` and `/PKAB /AB /NOSTATE` in one boot test that. Until a probe separates
the
two states by method, `tools/gen/xe10_classes.csv` keeps PK_WR_24A (and its 24P copy) at the high
state, 182.8. The 24 kHz text stores with 256 colours on look like the same effect (CELLS' 3PA
one-word store reads 162.1 ns where /RDLAT1 reads 139.9 in that state), so their 24P cells stay
declared fallback-24 (the 24 kHz values). **Done when:** a probe names what selects the state
(the access before the store stream, the loop's alignment or phase) and the table and
`pc9821_pegc_xe10_pace.sv` follow it, with a bench row. The mode also changes between two runs
of the same binary in one boot (`docs/probes/XAUTO2-XE10-GVSTS.TXT:78`, `-GVSTS2.TXT:78`,
`-GVST.TXT:78`: GD_24A `pit=` medians 287, 404, then 289 counts per 512 after
the reboot, about 228 / 321 / 230 ns; the gross ART medians 38, 53, 39 include both PIT reads), so
it is set by run-time state, not by the loop shape;
the 31 kHz rows are stable (GD_31A 47, GD_31V 40). The core always charges the upper mode at 24
kHz. One more timed row: the EGC dword store in the 31 kHz vertical blank (EGCD_31V) is 32
ART/512 on the machine (`docs/probes/XAUTO2-XE10-GVST.TXT:414`; 31 in `-GVSTS2.TXT:414`; the
ART window holds both PIT reads, about 2.25 ticks over the PIT window across the capture's rows,
so the store period is quoted and asserted from `pit=`, 231 counts, 183.6 ns) and was
read as 38 on the core, about 19 % slower, from a core run that is not committed (no core GVST
capture is under `docs/probes/core/`: commit the core's run of the same binary with the bench);
every other EGC store row is equal or faster on the core (the EGC is exempt from the
Xe10 class table). That row needs no new
capture and comes first: it is done when
a fail-first bench drives the EGC dword store in the 31 kHz vertical blank and expects the
machine's 183.6 ns per store (pit 231 per 512), and the core's store path meets it.
