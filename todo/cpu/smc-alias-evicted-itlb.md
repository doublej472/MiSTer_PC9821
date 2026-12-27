# A jump right after a store through a page alias can run the old code.

- Status: **WORK**
- Theme: cpu

`itlb_alias` in `src/z486/z486_mmu_arb.sv` compares a store's page with the two live ITLB entries only. With
paging on, a store through a second linear address of a code page can wait behind a D-cache miss while the
prefetch of the next page evicts the code page. A jump to the stored bytes at the end of that page then runs
the old bytes once. Memory and the I-cache stay right. No program is known to do this. LRU replacement passes
the directed programs but still tracks only two pages.

The same batch takes a second case: a prefetch walk can set a page entry's A bit between the read and the
write of a locked read-modify-write of that entry, which then ends with A clear (`ic_walk_hold` in
`src/z486/z486.sv` is tested only when the walk starts).

**Done when:** the fork treats the next store after an ITLB eviction with instructions in flight as an alias
hit (or proves another rule), a program that fails before covers each case, and the fork's gate, Dhrystone and
the boot goldens are reported.
