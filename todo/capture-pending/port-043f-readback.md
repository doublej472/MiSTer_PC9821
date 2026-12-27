# `0x043F` read-back encoding, and the writes that freeze the machine.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core reads 0x043F as C4 always. The Xe10's read changes with the value written, by an unknown rule:

| sequence | reads | source |
|---|---|---|
| 20, 20, 80, 82, C4, nothing between | C4 C4 C5 C7 CB | `docs/probes/EMS.TXT` |
| 5A | C8 | `docs/probes/SHADOWW.TXT` |
| 20, 21, 24, 25, each then put back with 20 | C4 | `docs/probes/KIT2-XE10-RISKY-43F.TXT` |
| 22, then put back | C5 | the same |

So it may be a latch of earlier writes, not only of the last one. undoc98 calls the read "none"; NP2kai, MAME
and qemu model only writes. Values 23 and 26 stopped the machine and needed a power cycle. The rows do not
prove that the write itself froze it: the run stopped between two log lines. The B0000 word they log cannot
show an EMS bank switch either. The probe now writes a marker, sums B0000 and shows a step digit on the
screen. Affected software: none known; firmware writes only 20, 22, 80, A0, C4 and Ex.

**Xe10 test** (core first):

1. `RISKY /43F` from plain DOS with a new output file. It resumes after the value that hung, and each hang
   costs a power cycle.
2. A new section `/43FSEQ` with no put-back between writes, reading twice after each: `20 20 80 82 C4`;
   `80 82 80`; `22 80 22`; `A0 80`; `E4`; `C4 C4`; each of 80, 82, A0, C4 after a 20; then 20 and 043D <- 02.

Reads that differ from the sweep mean a latch of history; reads that agree mean a table by last value.

**Done when:** both captures are committed, the rule (or a table, with the values that hang listed as not
taken) is in `pc9821_iobus.sv`, and a bench asserts every captured read, failing on the constant C4.
