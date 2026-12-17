# EGC shifter rows that rest on NP2kai alone.

- Status: **CAPTURE-PENDING**
- Theme: video

Four groups of expected
values in the benches come from a port of NP2kai's `mem/memegc.c` with no hardware row behind
them (the bench claims say so: `tb_pc9821_egc` sections 10-11, `tb_pc9821_egc_shift` sections 3,
7, 8): (a) **Multi-unit word feed at srcbit 8-15.** NP2kai's `shiftinput_incw` adds
`16 - srcbit`, clears srcbit and does
`if (egc.srcbit >= 8) egc.outptr++` (`mem/memegc.c:611-623`, the increment at
:616; `shiftinput_decw` mirrors it with `outptr--`, :625-637), so the source window sits one
byte off for the rest of the row. The core models it in `src/pc9821/core/pc9821_egc.sv`:
`outptr_feed = outptr + ((feed_gate && unit_word && (srcbit >= 4'd8)) ? (sft_dir ? -1 : 1) : 0)` (:344-345 `wire [5:0] outptr_feed = outptr + ((feed_gate &&`)
and `stack_add` (:397-399 `wire [5:0] stack_add = unit_word ? (6'd16 -`, byte feed with srcbit
>= 8 adds nothing, word feed adds `16 - srcbit`). (b) **Byte produce at dstbit 9-15.** NP2kai
gates it forever: `egc.stack < (UINT)(8 - egc.dstbit)` wraps to a huge value
(`memegc.c:374`, :407, :441, :474, :508), so `srcmask` becomes 0 and nothing is stored. The
core: `db_early = (dstbit >= 4'd8)` (:437 `wire db_early   = (dstbit >= 4'd8);`) and `produce_gated`, bench section 8 "stack-gated
byte blit (dstbit 9)". (c) **Descending direction** (sft bit 12, `sft_dir = acc_sft[8]`, :128;
efunc :131). (d) The decrement fingerprint rows `S05_DIR_DEC_FP0` (`4E5C,92A0,AAAA,5655`) and
`S05_DIR_DEC_FP1` (`05AC,15AD,26AE,35AF`) in `docs/probes/egc-conformance/xe10/EGCSHFT.CSV`
(INFO rows, expected columns 0000). **What the Xe10 already gives.** `EGCSHFT.CSV` is
byte-identical between `xe10/` and `mister/` (core on the same binaries), so the core already
agrees with the hardware on every captured row: 256 `S02_A_<src>_<dst>` single-unit copies (src
0-F x dst 0-F, `len = 16 - dst`, source word reads back `96C3` at src 0 dst 0, destination
prefill `A55A` per `S03_UNDERFLOW_NOP`), including srcbit 8-15 and dstbit 9-15, and
S05_DIR_DEC_FP0/FP1 (both machines return the same words). No bench replays any S02_A row or the
S05 rows (`tools/gen/gen_egc_compare_vectors.py` GROUPS lists EGCSHFT but emits no S0x vector), so
nothing guards them. The suite's stimulus for S05 (mode, feed width, source data) is not in the
repo: the `EGC*.EXE` binaries and the developer documentation are not distributed
(`docs/probes/egc-conformance/README.md`, `README.TXT` "SHIFT COVERAGE": write side strict over
all 256 srcbit/dstbit pairs, read side "reverse direction ... fingerprinted"), so S05 cannot be
replayed without reconstructing the stimulus, and a capture-only check cannot fail the RTL.
**Affected software:** none known. master.lib's `egc_shift_down` sets sft bit 12 (the descending
row shift); the games use srcbit 0-7 and byte-aligned shifts. **Xe10 test (new probe
`tools/hwprobe/egcshift`, built on `egcplane`'s `egc_prog` register-file writer and its
read+write shifted-copy shape,
`tools/hwprobe/egcplane/egcplane.s:167-193` `egc_prog: write the 0x4A0-0x4AF register file`,
:21 `EGC28F0SP: 0x4A2=0x00FF 0x4A4=0x28F0`):** fixed source rows at plane 0 (and the other
planes with distinct patterns), a row of 4 words source, destination prefilled `A55A`, 0x4A0
four planes, 0x4A8 = FFFF; for each case write 0x4A2/0x4A4/0x4A6 (=sft)/0x4AC/0x4AE then run the
row and dump all four planes' 4 destination words as hex lines, same binary on the Xe10 and on
the core.
1. word feed 0x28F0 (read source word, write it) with sft low nibble (srcbit) 8, 9, 12, 15 x
   dstbit 0, 3, 8; length 0x4AE = 63 (4 words), so each case spans 4 units: the destination
   words reveal the one-byte window offset (a). Expected by NP2kai: a row shifted by
   `16 - srcbit` per unit with the window offset after the first unit; if the machine instead
   carries the srcbit-8 bytes straight, the row differs by exactly one byte per unit.
2. the same with sft bit 12 set (0x1000), start pointers at the row's last word, descending
   addresses (c), src 0, 2, 8, 10 x dst 0, 2, 8: records what the machine writes in the
   decrement direction, multi-unit.
3. byte feed (0x28F0 with byte stores on even and odd addresses: `mov [di], al`) at dstbit 0, 7,
   8, 9, 12, 15 with srcbit 0 and 2 (b): record whether the byte is stored at all. NP2kai
   predicts no store at dstbit 9-15 (all planes keep `A55A` bytes); S02_A_x_9..F show the
   machine does produce for its (unknown) feed at those dstbits, so a store here would show the
   byte feed differs.
4. rerun the suite's S05 cases is not possible; if a copy of `EGCSHFT.EXE` is run, keep the CSV.
   Meaning: all rows equal the core's output -> the benches' NP2kai-derived values are
   hardware-true; freeze them as `EGCSHIFT.TXT` capture rows and cite the capture. A row that
   differs -> the core follows the hardware (fix `pc9821_egc.sv` fail-first against the capture
   row) and the NP2kai port in `pc9821_egc_ref.sv` / the bench gets the hardware value, with the
   divergence noted. **Done when:** the probe is run on the Xe10 and on the core, the capture is
   committed under `docs/probes/`, the multi-unit srcbit 8-15 copy (a), the descending
   multi-unit copy (c) and the dstbit 9-15 byte feed (b) are asserted in `tb_pc9821_egc`
   sections 10-11 and `tb_pc9821_egc_shift` sections 3, 7, 8 with expected words taken from the
   capture (the "NP2kai-only" wording in both claims is removed or narrowed to what is still
   unmeasured), fail-first proven with `tools/testing/mutate_bench.py` where the core already matches (a
   divergence additionally needs an RTL fix whose bench fails before it). Independent cheap
   step: replay the 256 S02_A rows (source `96C3`, prefill `A55A`, the CSV's actual column as
   expectation) through the existing EGC shift bench or `gen_egc_compare_vectors.py`.
