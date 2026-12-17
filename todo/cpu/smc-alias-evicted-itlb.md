# A jump right after a store through a page alias can run the old code when the ITLB has evicted the page.

- Status: **WORK**
- Theme: cpu

`src/z486/z486_mmu_arb.sv`'s `itlb_alias` compares a store's page with the two live ITLB entries only.
With paging on, a store through a second linear address of a code page, waiting behind a D-cache miss,
followed at once by a jump to the stored bytes at the end of that page, can commit after the prefetch
of the next page has evicted the code page (replacement is round robin): no flush, and the old bytes
run once. Memory and the I-cache are right. No program is known to do this. `itlb_repl <= itlb_h0` on
an ITLB hit (LRU) passes the directed programs but still tracks two pages.
The same batch takes the prefetch walk that sets A between the read and the write of a locked
read-modify-write of that same entry: the entry ends with A clear (`ic_walk_hold` in
`src/z486/z486.sv` is tested only when the walk starts).
**Done when:** the fork remembers an ITLB eviction while instructions are in flight and treats the next
store as an alias hit (or proves another closed form), a program that fails before and passes after
covers it, and the fork's gate, Dhrystone and the boot goldens are re-reported.
