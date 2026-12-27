# SDRAM margin: the 100 MHz CL2 pair and the warm soak.

- Status: **WORK**
- Theme: memory

`docs/dev/sdram-margin.md`, "Still open", lists two runs that have not been made: the rebuilt `cl2-100-trcd2`
and `cl2-100-trcd3` pair (section 3; the first builds had a stuck `fault` flag), and the warm soak (section 5,
step 7).

Analysis notes (2026-12-23): `AS4C32M16SB` (`-6`/`-7`) and `EM63B165TS-6SG` rate `tCK(min, CL2) = 10.0 ns`
(zero PLL jitter margin at 100 MHz), and Cyclone V `-7` Bank 8A vs Bank 3A/3B/4A skew leaves +0.035 ns/side
at 100 MHz CL2. `95 MHz CL2 (tRCD=2)` is faster than `100 MHz CL2 (tRCD=3)` on both single-dword reads and
4-dword line fills while keeping +526 ps `tCK` margin and +0.246 ns all-corner `sdram_io_min`.

**Done when:** both have run on a real MiSTer as section 5 describes and their results are in section 7.
