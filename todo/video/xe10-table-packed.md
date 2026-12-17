# Xe10 timing table: the packed-pixel rows' mode, and the 478 ns read floor.

- Status: **WORK**
- Theme: video

`/RDLAT`'s phase routine for the 24 and 31 kHz modes (`tools/hwprobe/xe10t/sec_rdlat.inc`
`rd_ph16`) calls `m2_pegc_on` before its PEGC rows, which turns the 256-colour display on, so
PKR_24O/24A/24V, PKR_31A/31V and PKW were measured with it on, where the table files them
under mode 0 (24 kHz) and mode 1 (`pc9821_xe10_timing_pkg.sv` "1 = 31 kHz with the 256-colour
display off"); no STATE line after the switch records it (`tools/gen/xe10_classes.csv`,
`docs/dev/gvram-timing.md` carry the same labels). And the plain plane-window read floor, 478 ns
(`docs/dev/gvram-timing.md`, `tb_pc9821_gvram_latency` `CAP_RD_PS`), is derived, not measured:
2 x 310.2 - 142 subtracts GFXB's back-to-back store rate from looped read+store rows whose
store may be partly hidden, so its basis is a mix of programs (XE10X `/RDLAT`'s net plain-read
rows are the measured figure). Affected: the Xe10 I/O timing mode's packed-pixel and plane
read prices. **Done when:** the PK cells are relabelled as 256-colour-on (and the
256-colour-off cells marked unmeasured or measured with a row that leaves it off), the 478 ns
floor is stated as a derived floor beside the measured `/RDLAT` figure (or replaced by it,
with the bench failing first), and the CSV, the package and `docs/dev/gvram-timing.md` agree.
