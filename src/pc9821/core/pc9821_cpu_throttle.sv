// Fractional-N CPU clock-enable generator.
//
// Port contract:
// - Clock / reset: single ungated `clk` domain; synchronous active-low `reset_n`.
//   Reset clears `sel_r` to 4'd0 and `acc` to 0 and drives `cpu_ce` high.
// - Handshake: `speed_sel` is level-sampled; `cpu_ce` is a registered 1-cycle-ahead
//   clock enable (`1` = next rising edge enabled, `0` = suppressed).
// - Latency / mode asymmetry: 2-cycle latency from a `speed_sel` change to `cpu_ce`
//   (`speed_sel` -> `sel_r` -> `cpu_ce`). During `!reset_n` or in full-speed mode
//   (`rate_khz(sel_r) == 0` or `>= SYS_CLOCK_HZ / 1000`), `acc` holds 0 and `cpu_ce`
//   stays constant `1`. After `reset_n` deasserts, `sel_r == 4'd0` gives one full-speed
//   cycle before throttling engages.
// - Packing / valid ranges: `SYS_CLOCK_HZ` >= 1000 (elaboration-guarded; default 0
//   requires explicit override); `speed_sel[3:0]`: 0 = full speed, 1..13 = 33000..500 kHz,
//   14..15 = reserved (full speed).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_throttle #(
    parameter int SYS_CLOCK_HZ = 0
)(
    input  logic       clk,        // ungated clock
    input  logic       reset_n,
    input  logic [3:0] speed_sel,  // 0 = full speed (cpu_ce constant 1); 14, 15 reserved = full
    output logic       cpu_ce      // registered: the CPU gets the edge ending this cycle
);

  generate
    if (SYS_CLOCK_HZ < 1000) begin : g_bad_sysclk
      pc9821_cpu_throttle_requires_sys_clock_hz_ge_1000 bad_sysclk ();
    end
  endgenerate

  function automatic int rate_khz(input logic [3:0] sel);
    case (sel)
      4'd1:    rate_khz = 33000;
      4'd2:    rate_khz = 25000;
      4'd3:    rate_khz = 16000;
      4'd4:    rate_khz = 12000;
      4'd5:    rate_khz = 8000;
      4'd6:    rate_khz = 6000;
      4'd7:    rate_khz = 4000;
      4'd8:    rate_khz = 3000;
      4'd9:    rate_khz = 2000;
      4'd10:   rate_khz = 1500;
      4'd11:   rate_khz = 1000;
      4'd12:   rate_khz = 750;
      4'd13:   rate_khz = 500;
      default: rate_khz = 0;
    endcase
  endfunction

  localparam int CLOCK_RATE_KHZ = (SYS_CLOCK_HZ >= 1000) ? (SYS_CLOCK_HZ / 1000) : 1;
  localparam int AW = $clog2(CLOCK_RATE_KHZ + 1) + 1;

  logic [3:0]    sel_r;
  logic [AW-1:0] acc;

  wire [AW-1:0] inc     = AW'(rate_khz(sel_r));
  wire          full    = (rate_khz(sel_r) == 0) || (rate_khz(sel_r) >= CLOCK_RATE_KHZ);
  wire [AW-1:0] sum     = acc + inc;
  wire          fire    = sum >= AW'(CLOCK_RATE_KHZ);

  always_ff @(posedge clk) begin
    if (!reset_n) begin
      sel_r  <= 4'd0;
      acc    <= '0;
      cpu_ce <= 1'b1;
    end else begin
      sel_r <= speed_sel;
      if (full) begin
        acc    <= '0;
        cpu_ce <= 1'b1;
      end else begin
        cpu_ce <= fire;
        acc    <= fire ? sum - AW'(CLOCK_RATE_KHZ) : sum;
      end
    end
  end

endmodule

`default_nettype wire
