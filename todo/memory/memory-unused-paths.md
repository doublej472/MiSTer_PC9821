# Memory subsystem: the mapper-local line fill and the memory map's unused CPU paths.

- Status: **WORK**
- Theme: memory

Two paths look dead but no proof covers them: `map_local_line_accept` in `pc9821_memory_subsystem.sv`, and
`fw_high`, `local_open_bus`, `cpu_dout` and `cpu_resp_valid` in `pc9821_memory_map.sv`. A combinational SAT
reaches `map_local_line_accept` = 1 in the state
`pres_locked=1, pres_pass=1, map_valid=0, cpu_line_read=1, cpu_write=0`. That state is unreachable only if the
CPU holds its request until it is accepted, which is a property of the z486. Removing a response on an
unproven claim risks a hung line read. Standalone benches and `check_*_equiv.py` also read those outputs.

**Done when:** a proof that assumes the request hold (`sat -tempinduct`, or a translate_off `$fatal` run
through the battery and the boot golden) shows the paths dead and they are removed with their benches and
scripts, or the proof fails and the paths are recorded as live.
