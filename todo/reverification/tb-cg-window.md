# `tb_pc9821_cg_window`: the reset-persistence check and two unconnected inputs.

- Status: **WORK**
- Theme: reverification

Now: `tests/pc9821/tb_pc9821_cg_window.sv` ties `.cfg_seed_reload(1'b0)` and leaves
`cfg_seed_en` and `cfg_ram_mib` of `pc9821_gdc_text_dut` unconnected (so 0 in Verilator;
`bios_set` is also unconnected, so the non-Xe record rows, with `setup_cfg` fixed at 24'h763EF3
in the dut). With `cfg_seed_en` 0 the seed overlay in `pc9821_cg.sv`
(`assign cg_ram_q = (cfg_seed_hit_q && !cfg_wt_hit_q) ? cfg_seed_read_q : cg_ram_read`) never
answers, so the section "DIP record survives a warm reset" (write 0xAB at window offset 3 =
store 0x811, reset via `rst_n_sys`, expect 0xAB back and the untouched store 0x81D = 0xFF) only
tests the plain RAM. The core wires `cfg_seed_en(1'b1)`, `cfg_ram_mib` from the OSD size and
`cfg_seed_reload(cpu_reset_req)` (`pc9821_system.sv:1492-1493` `.cfg_ram_mib(cfg_ram_mib), .cfg_seed_en(1'b1),`).
What the re-seed does (RTL, `pc9821_cg.sv` `cfg_seed_dec`/`cfg_wt_written`): the seeded cells
are store 0x0497, 0x1CA7, 0x1C67, 0x1C6D-0x1C6F and the record rows 0x810-0x81D; each reads the
seed value until the guest writes it (`cfg_wt_written` bit set by `cg_we && cfg_seed_en`), and
`rst_n_sys || cfg_seed_reload` clears every bit, so after a reset a guest-written seeded byte
reads the seed again. Cells outside that set (e.g. store 0x820) are plain RAM and keep a guest
write. This is the documented design: "re-seeded from the OSD at every reset"
(`docs/dev/pc9821-port-status.md:603` `and verifies them. The store, its CG mirror and`,
`docs/dev/bios-setup.md:8` `the configuration" below), and every reset`). With the inputs connected
the current assertion (0xAB survives) would FAIL; the section must be rewritten, not just
rewired. Expected values (independent of our RTL): the ITF record
`c1 8c 81 cd ff 00 00 aa 55 67 ...` (`BANK4@0x4924`, quoted in the bench's own comment,
qemu-pc98 `memsw.inc`) puts 0xC1 at store 0x811 and the tail row 0x81D = 0xFF; the seed must
read these after a reset. Which hardware facts are unknown: whether the Xe10 keeps a
guest-written record byte across a warm reset is not captured here; the core's choice is the
re-seed, so the bench asserts the core's design, not a hardware measurement. Affected software:
none known (the ITF re-validates the record at POST). **Done when:** the bench connects
`cfg_seed_en` (1), `cfg_ram_mib` (the 32 MiB `guest_ram_bytes` gives 7'd32) and
`cfg_seed_reload` to a reg it pulses without `rst_n_sys` (as `cpu_reset_req` does); and its
reset section asserts, with the seed on: (a) a guest write of 0xAB to store 0x811 reads back
0xAB before the reset; (b) after the `cfg_seed_reload` pulse alone and after the `rst_n_sys`
reset, store 0x811 reads 0xC1 (the seed) and 0x81D reads 0xFF; (c) a guest write to an unseeded
store cell (0x820) still reads back after both; and the section claim in the bench header and
`tools/gen/gen_bench_sources.py` (verbatim, one line) says "re-seeded" not "survives". Fail-first:
the old assertion (0xAB survives) fails against the connected design. Run
`tools/testing/mutate_bench.py` while writing it with at least these mutants, each killed:
`--from "if (!rst_n_sys || cfg_seed_reload) begin" --to "if (!rst_n_sys) begin"` in
`pc9821_cg.sv` (killed only by the reload-alone pulse in (b));
`--from "cfg_seed_hit_q  <= cfg_seed_en && cfg_seed_rd[5]" --to "cfg_seed_hit_q  <= 1'b0"` (seed
never answers); and `--from "5'd0: cfg_seed_byte = 8'h01;"` row-0 value changed, or the
`rec_idx` offset `- 4'd6` changed to `- 4'd5`, which moves store 0x811's seed. The other window
sections (fresh power-up record, 10-byte sum) must still pass with the seed on, since they now
read the seed; if the sum check changes under `bios_set` 0, connect `bios_set` explicitly and
say which model it is.
