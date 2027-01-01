// Stereo 5th-order CIC (16-tap boxcar^5) decimate-by-4 audio filter with unity DC gain.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; resetless — internal pointers, counters,
//      `coef_q`, and delay RAM power up to `0` (first 16 input samples ramp from zero history).
//      No parameters.
//   2. Handshake: `valid` is a 1-cycle input sample strobe (no backpressure). `out_valid` is a
//      1-cycle output strobe emitted once every 4 `valid` pulses. Because the internal FIR runs
//      with `HOLD_OUT = 0`, `out_l` and `out_r` are valid ONLY on the single `clk` cycle where
//      `out_valid == 1` (they are NOT held between pulses).
//   3. Latency / mode asymmetry: decimate-by-4 with unity DC gain (sum of the 16 non-negative
//      coefficients = `131072 = 2^17`, rounded and shifted right by 17). Caller must provide
//      `>= 20` `clk` cycles per 4 `valid` pulses (`u_fir_a` with `TAPS=16, SERIAL=0` has sustained
//      start spacing `TAPS + 4 = 20` cycles — `16 + 3 = 19` active cycles plus 1 idle launch
//      cycle; faster sustained bursts drift and overrun the 1-deep start queue, triggering
//      sim-only `$fatal`). Latency from the 4th `valid` strobe to `out_valid` is `21` `clk`
//      cycles (`1` registered-start cycle + `TAPS + 4 = 20` cycles in `u_fir_a`).
//   4. Packing / valid ranges: `in_l`, `in_r`, `out_l`, `out_r` are signed 20-bit two's-complement
//      stereo samples. Non-saturating (`SAT = 0`); because all coefficients are positive and sum
//      to `2^17`, any input within `[-524287, +524287]` stays inside signed 20-bit without overflow.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_audio_cic4 (
    input  wire               clk,
    input  wire               valid,
    input  wire signed [19:0] in_l,
    input  wire signed [19:0] in_r,
    output wire               out_valid,
    output wire signed [19:0] out_l,
    output wire signed [19:0] out_r
);

  /* verilator lint_off PROCASSINIT */
  reg [4:0] wptr = 0;
  reg [1:0] vcnt = 0;
  reg       start = 0;
  reg [4:0] saddr = 0;
  reg       wr_pend = 0;
  reg [4:0] waddr_q = 0;
  reg signed [19:0] in_l_q = 0;
  reg signed [19:0] in_r_q = 0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk) begin
    start   <= 1'b0;
    wr_pend <= 1'b0;
    if (valid) begin
      wr_pend <= 1'b1;
      waddr_q <= wptr;
      in_l_q  <= in_l;
      in_r_q  <= in_r;
      wptr    <= wptr + 5'd1;
      vcnt    <= vcnt + 2'd1;
      if (vcnt == 2'd3) begin
        start <= 1'b1;
        saddr <= wptr;
      end
    end
  end

  reg signed [17:0] coeff [0:15];
  reg signed [17:0] coef_q;
  initial begin
    coef_q    = 18'sd0;
    coeff[0]  = 18'sd128;
    coeff[1]  = 18'sd640;
    coeff[2]  = 18'sd1920;
    coeff[3]  = 18'sd4480;
    coeff[4]  = 18'sd8320;
    coeff[5]  = 18'sd12928;
    coeff[6]  = 18'sd17280;
    coeff[7]  = 18'sd19840;
    coeff[8]  = 18'sd19840;
    coeff[9]  = 18'sd17280;
    coeff[10] = 18'sd12928;
    coeff[11] = 18'sd8320;
    coeff[12] = 18'sd4480;
    coeff[13] = 18'sd1920;
    coeff[14] = 18'sd640;
    coeff[15] = 18'sd128;
  end

  wire [3:0] coef_addr;
  always @(posedge clk) coef_q <= coeff[coef_addr];

  pc9821_audio_fir_engine #(
      .TAPS(16), .STRIDE(1), .RAM_AW(5), .CMIRROR(15), .COEF_AW(4), .SHIFT(17), .DW(20), .OW(20), .HOLD_OUT(0), .SAT(0),
      .MIRROR(0)
  ) u_fir_a (
      .clk(clk),
      .wr_en(wr_pend), .wr_addr(waddr_q), .wr_l(in_l_q), .wr_r(in_r_q),
      .start(start), .start_addr(saddr), .phase(3'd0),
      .coef_addr(coef_addr), .coef_data(coef_q),
      /* verilator lint_off PINCONNECTEMPTY */
      .busy(),
      /* verilator lint_on PINCONNECTEMPTY */
      .done(out_valid), .out_l(out_l), .out_r(out_r)
  );

endmodule

`default_nettype wire
