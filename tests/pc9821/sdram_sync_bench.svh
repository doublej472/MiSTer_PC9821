// Default 50 MHz SDRAM bench clock macros for benches that drive sdram_backend directly
// at 50 MHz (benches that run the shipped 90 MHz clock override or supply their own frequency).
//
// The SDRAM controller runs on clk_sys in every build, so a bridge bench clocks both the
// controller and its device model from clk_sys. At 50 MHz (20 ns period), sdram.v derives
// tRP = ceil(20 ns / 20 ns) = 1 cycle and tWR = ceil(15 ns / 20 ns) = 1 cycle.
`ifndef SDRAM_SYNC_BENCH_SVH
`define SDRAM_SYNC_BENCH_SVH
  `define TB_SDRAM_FREQ     50_000_000
  `define TB_SDRAM_CYCLE_NS 20       // a bench's controller-clock pin monitors run at clk_sys
  `define TB_CHIP_TRP       1
  `define TB_CHIP_TWR       1
`endif
