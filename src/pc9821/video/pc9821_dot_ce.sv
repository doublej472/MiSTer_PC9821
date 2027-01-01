// The dot enable on clk_sys: 400/19 MHz at 24 kHz, 25.168 MHz at 31 kHz (0x09A8 bit 0; pc9821_vclk_pkg.sv).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, active-high synchronous reset (clears accumulator
//    acc=0 on posedge clk). SYS_CLOCK_HZ must be > 0 and > 2x dot clock (> 42.105 MHz for 24 kHz;
//    > 50.336 MHz for 31 kHz, guarded at elaboration in synthesis and at runtime in simulation).
// 2. Handshake: free-running rational phase accumulator producing non-consecutive 1-clk ce pulses
//    (enforced by sim-only $fatal); no backpressure.
// 3. Latency & mode asymmetry:
//    - Combinational c31 -> ce path: ce = !dif[W] responds in 0 cycles to c31 and is NOT masked by
//      reset on the active reset clock edge (acc clears at posedge clk); caller must drive glitch-free
//      synchronous c31 and gate downstream consumers with reset if needed.
//    - `ifndef VERILATOR around g_too_slow_31 lets synthesis unconditionally require clk_sys > 50.336 MHz
//      while simulation allows 50 MHz 24 kHz-only testbenches to elaborate and relies on the sim-only
//      runtime $fatal when c31 is asserted at too low a SYS_CLOCK_HZ.
// 4. Packing & valid ranges: c31 = 0 selects 24 kHz (400/19 MHz), c31 = 1 selects 31 kHz (25.168 MHz);
//    reset and ce are 1-bit active-high.
`timescale 1ns / 1ps

`default_nettype none

module pc9821_dot_ce #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire clk,
    input  wire reset,
    input  wire c31,
    output wire ce
);

  import pc9821_vclk_pkg::*;

  function automatic longint gcd(input longint a, input longint b);
    longint x, y, t;
    x = a;
    y = b;
    while (y != 0) begin
      t = x % y;
      x = y;
      y = t;
    end
    return x;
  endfunction

  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
    pc9821_dot_ce_requires_positive_sys_clock_hz u_err ();
  end endgenerate

  localparam longint SYS_CLK_SAFE = (SYS_CLOCK_HZ > 0) ? longint'(SYS_CLOCK_HZ) : 64'd100_000_000;
  localparam longint SCALE     = 64'd1 << FRAC_BITS;
  localparam longint KSH       = 64'd32 - longint'(FRAC_BITS);
  localparam longint MK24      = longint'(VPLL_M24) * SCALE + (longint'(VPLL_K24) >> KSH);
  localparam longint MK31      = longint'(VPLL_M31) * SCALE + (longint'(VPLL_K31) >> KSH);
  localparam longint NUM24_RAW = 64'd25_000_000 * MK24;
  localparam longint NUM31_RAW = 64'd25_000_000 * MK31;
  localparam longint DEN_RAW   = longint'(VPLL_C) * SCALE * SYS_CLK_SAFE;
  localparam longint G         = gcd(gcd(NUM24_RAW, NUM31_RAW), DEN_RAW);
  localparam longint NUM24     = NUM24_RAW / G;
  localparam longint NUM31     = NUM31_RAW / G;
  localparam longint DEN       = DEN_RAW / G;
  localparam integer W         = $clog2(DEN + NUM31 + 1);

  generate if (((longint'(VPLL_K24) | longint'(VPLL_K31)) & ((64'd1 << KSH) - 1)) != 0) begin : g_k_bits
    pc9821_dot_ce_k_has_bits_below_frac_bits k_bits ();
  end endgenerate

  // Planar line_q and 256-colour registered palette alignment require non-consecutive pixel_ce pulses
  // (clk_sys > 2 * dot_clock: > 42.105 MHz for 24 kHz, > 50.336 MHz for 31 kHz).
  generate if ((SYS_CLOCK_HZ > 0) && (2 * NUM24 >= DEN)) begin : g_too_slow_24
    pc9821_dot_ce_needs_clk_sys_above_2x_24k_dot_clock too_slow_24 ();
  end endgenerate

`ifndef VERILATOR
  // Synthesis requires clk_sys > 2 * 31 kHz dot clock; Verilator defers 31 kHz check to runtime $fatal
  // below so 50 MHz 24 kHz-only testbenches can still elaborate.
  generate if ((SYS_CLOCK_HZ > 0) && (2 * NUM31 >= DEN)) begin : g_too_slow_31
    pc9821_dot_ce_needs_clk_sys_above_2x_31k_dot_clock too_slow_31 ();
  end endgenerate
`endif

  /* verilator lint_off PROCASSINIT */
  reg  [W-1:0] acc = '0;
  /* verilator lint_on PROCASSINIT */
  wire [W-1:0] sum = acc + (c31 ? W'(NUM31) : W'(NUM24));
  wire [W:0]   dif = {1'b0, sum} - {1'b0, W'(DEN)};
  wire [W-1:0] acc_n = dif[W] ? sum : dif[W-1:0];
  assign ce = !dif[W];
  always @(posedge clk) begin
    if (reset) acc <= '0;
    else       acc <= acc_n;
  end

  // synthesis translate_off
  reg ce_prev_q;
  initial ce_prev_q = 1'b0;
  always @(posedge clk) begin
    if (reset) ce_prev_q <= 1'b0;
    else begin
      if (c31 && (2 * NUM31 >= DEN))
        $fatal(1, "pc9821_dot_ce: 31 kHz mode needs clk_sys > 2 * 25.168 MHz (got SYS_CLOCK_HZ=%0d)", SYS_CLOCK_HZ);
      if (ce && ce_prev_q)
        $fatal(1, "pc9821_dot_ce: consecutive ce pulses violate non-consecutive pixel_ce contract (SYS_CLOCK_HZ=%0d, c31=%0b)",
               SYS_CLOCK_HZ, c31);
      ce_prev_q <= ce;
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
