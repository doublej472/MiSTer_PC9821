# SDRAM: a warm reset leaves a row open and the device unrefreshed for 200 us.

- Status: **WORK**
- Theme: memory

Every platform reset except a pack load also resets the controller (`z486_mister.sv`
`split_sdram_backend .reset(rst_top[T_SDRAM] && !pack_load_hold)`, `rst_top` from
`reset_sync_r[2]`); `sdram.v`'s reset arm
(`if (!resetn) begin state_n = INIT; ... cmd_n = CMD_NOP;`) forces NOP, drops DQ and clears
`refresh_cnt`, with no PRECHARGE and no AUTO REFRESH. The INIT state leaves only on `cfg_now`,
the edge of `rst_done`, which `rst_cnt` raises after `RST_TERM = (FREQ/1000)*200/1000` clocks
(200 us) counted from the reset's release; the CONFIG state then issues PRECHARGE ALL, 8 CBRs
and the MRS for each chip select. A row an ACT opened before the reset (an access between ACT
and its auto-precharge CAS, or a row opened ahead for a reserved `pnd_take` request) therefore
stays open for the reset's hold plus 200 us, and no AUTO REFRESH reaches the device in that time
(more than the 8 postponed tREFI of 7.8 us); a held reset button extends both for the whole
press. The refresh-retention margin of the cells is milliseconds, so no lost data is known; the
exposure is a command-protocol violation (tRAS max, the 8192-per-64-ms rule) and a module that
enforces either. The firmware pack in SDRAM is expected to survive a warm reset, and a pack load
(`pack_load_hold`) is the case that already skips this reset. The shipped strict model,
`tests/pc9821/xsds_128mbyte_sdram_model.sv`, checks tRAS(max) on every clock for every open bank
(`tRAS_MAX = 120_000.0` ns, :361 `parameter realtime tRAS_MAX = 120_000.0,` and the loop
:1793-1802 `for (int i = 0; i < BANKS; i++) begin`) and keeps a per-chip refresh window
(`REFRESHES_PER_WINDOW = 8192` per 64 ms, :388-390 `8192 refresh cycles per 64 ms.`;
:953 `task automatic record_refresh`); no bench resets the controller mid-run
(`tb_pc9821_sdram_strict.sv` holds `resetn` low only at power-up, :35 `reg resetn = 1'b0;` and
:263 `resetn = 1'b1;`). Affected software: none known (the symptom would be corrupted pack or
RAM contents after a Reset on a module with a shorter tRAS(max) or strict refresh accounting;
none observed). **Done when:** a warm reset closes open rows within tRAS(max) and keeps refresh
going (for example: let an access in flight finish, PRECHARGE ALL, then keep CBRs on the tREFI
schedule while reset is held, and skip the 200 us wait after the power-up one), proven by a new
bench on the strict chip model that fails first: it runs traffic, asserts `resetn` low with an
ACT issued and no CAS yet (so the row is open), holds it for more than tRAS_MAX and across
several tREFI, releases it, and requires (a) zero model errors (the model's own tRAS(max) and
refresh counts judge, not the bench), (b) every chip's maximum gap between AUTO REFRESH commands
at most 7812.5 ns across the hold, (c) a read-back of data written before the reset. The
expected limits come from the model (AS4C32M16SB datasheet Rev 1.4 Table 16 as the model carries
it), never from `sdram.v`; prove the bench with `tools/testing/mutate_bench.py` (the
INIT-without-PRECHARGE mutant must fail it). The `docs/dev/sdram.md` timing gates and both
real-controller lines (`AGENTS.md`, Gates) stay unchanged, and a Quartus
compile is needed for the RTL change.
