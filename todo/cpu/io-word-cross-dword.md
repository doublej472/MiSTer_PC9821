# Xe10 I/O timing: a word that crosses a dword.

- Status: **VERIFIED (HW)**
- Theme: cpu

A word at lanes 1-2
of a dword is measured and priced (XE10W `/MISAL2`, `docs/probes/XE10W-XE10-MIS2RUN1.TXT`:
`IOOW_5` one class, `IOIW_1` two classes less 127.1 ns). A word that CROSSES a dword (`IOOW_3`,
`IOIW_3`, port 4n+3) reaches the iobus as two separate requests (the six-stage z486 issues one I/O request per
in-dword chunk: `src/z486/z486_mmu_arb.sv:1337` `mstate <= MS_IO_REQ;` re-enters the request for
the next chunk, `:839` `dcache_req_be             = cur_chunk_be;`), each priced on its own, and nothing marks the second half: the machine's
`out dx,ax` at 0xA3 is 499.1 ns, the core's two fast-class halves about 610
(`docs/probes/core/XE10W-CORE-xt-3ffc7854-s2-XE10-MIS2RUN1.TXT:142` `R MISAL2 IOOW_3`, art 198) (the read, 1519.5
against about 1570, is close; that core run predates the six-stage CPU and is repeated on it). Pricing it needs the CPU to tag the split's second request, a
z486 fork change first (`AGENTS.md`, "The CPU: fork first"); the rest of the Xe10 I/O timing
work is `todo/capture-pending/xe10-io-timing-egc.md`. **Done when:** the fork tags the second request of a split access, the iobus
prices it as the machine does, and `tb_pc9821_io_class` holds the `IOOW_3` and `IOIW_3` rows.
