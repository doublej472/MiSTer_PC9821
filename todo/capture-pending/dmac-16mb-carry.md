# DMAC address past 0xFFFFFF (bound mode 3) and below 0.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core's uPD71071 address register is 31 bits: in bound mode 3 a step past 0xFFFFFF carries into
bits 30:24, and a decrement from 0 borrows to 0x7FFFFFFF, so the memory subsystem sees an ordinary
32-bit address. Reachable by a guest that programs a transfer across the 16 MiB edge (address
0xFFFFFF with a count of two or more, or a decrement channel at 0). `docs/probes/XAUTO2-XE10-DMAK.TXT`
(DMAK WRAP rows) covers only the 64 KiB and 1 MiB edges; NP2kai zeroes bits 30:24 on a bank write
(`io/dmac.c`) but no capture fixes what the real chip does at 16 MiB, and the contract proof
(`tools/formal/check_counters_contracts.py`) can only state `mem_addr_nx[31] == 0`. **Done when:** a DMAK
probe row programs a transfer across 0xFFFFFF and below 0 (the same binary on the core first), and
the core's address follows the capture with a fail-first bench row in the DMAC bench.
