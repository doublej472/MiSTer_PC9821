# Memory subsystem: the mapper-local line fill and the memory map's unused CPU paths.

- Status: **WORK**
- Theme: memory

Two dead-looking paths stay because no proof covers them: the mapper-local line fill
in `pc9821_memory_subsystem.sv` (`map_local_line_accept`) and `pc9821_memory_map.sv`'s
`fw_high`/`local_open_bus`/`cpu_dout`/`cpu_resp_valid` paths. A combinational SAT over the
subsystem finds `map_local_line_accept` = 1 in the state `pres_locked=1, pres_pass=1,
map_valid=0, cpu_line_read=1, cpu_write=0`, which is unreachable only if the CPU holds its
request until it is accepted (a z486 bus protocol property, not one of this module). Removing a
CPU response term on an unproven claim risks a hung line read; the memory map is also
instantiated standalone by benches that assert those outputs (`tb_pc9821_memory_map`) and read
by the `check_*_equiv.py` proofs. **Done when:** a proof that assumes the request hold (a `sat
-tempinduct` wrapper, or a translate_off `$fatal` on `map_local_line_accept` run through the
battery and the boot golden) shows the paths dead, and both are removed as one change with the
benches and the equivalence scripts following, or the proof fails and the paths are recorded as
live.
