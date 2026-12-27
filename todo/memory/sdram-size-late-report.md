# The SDRAM size can change after reset, moving the pack and the address geometry.

- Status: **UNVERIFIED (INFERRED)**
- Theme: memory

`sdram_sz` is registered in `sys/hps_io.sv` (`'h31: if(byte_cnt == 1) sdram_sz <= io_din;`) and
read by `z486_mister.sv` as `detected_ram_size` (0 maps to 1) and `.sdram_size(sdram_sz[1:0])` of
the controller; `src/memory/sdram.v` notes the report may arrive late. `ram_size_max`, and with it
`pack_base = size_code_bytes(ram_size_max)` (16 / 32 / 96 MiB), and the controller's
row/bank/column geometry (`rc_of`, the chip select at size 3) follow the live value. Reachable
scenario: the HPS reports 2 or 3 after the pack was loaded under the default 1; `pack_base` moves
(16 to 32 or 96 MiB) and the controller's address mapping changes under data already in SDRAM, so
the ROM, font and guest RAM no longer sit where the loader put them. The request-contract
assertion (`req_contract` in `sdram.v`) and `tools/formal/check_sdram_contracts.py` assume the value is
static per run; they prove the bound for each value separately, not across a change. No capture
shows it on a card, so the exposure is inferred from the port's definition. **Done when:** the report's timing
relative to the first access is established on each test card (a debug-UART trace of
`sdram_sz` against the first SDRAM request) and either the core holds its reset until the first
report or `sdram_sz` is latched once after reset, with a bench that changes `sdram_size` mid-run
and fails before the fix (a request after the change must not use the old geometry).
