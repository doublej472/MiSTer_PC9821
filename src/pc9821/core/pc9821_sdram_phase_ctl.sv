// Run-time SDRAM_CLK phase shift, a measurement instrument for --dbg-sdram-phase builds only (docs/dev/sdram-margin.md).
// PLL DPS protocol: Intel Cyclone V Device Handbook, "Dynamic Phase Shift"; one PHASEEN pulse is one VCO/8 step.
// Ports 0x5FF0/0x5FF2 are named by neither NP2kai's nor MAME's PC-9821 port map.

`default_nettype none

/* verilator lint_off PROCASSINIT */
module pc9821_sdram_phase_ctl #(
    parameter integer CLOCK_RATE_HZ = 50_000_000,
    parameter integer WDOG_MS = 100
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        cs,
    input  wire [15:0] addr,
    input  wire        wr,
    input  wire  [7:0] din,
    output wire  [7:0] dout,
    output wire        step_req,
    output wire        step_up,
    input  wire        step_ack_async,
    input  wire        fault_async
);
  localparam integer TICK_DIV = (CLOCK_RATE_HZ + 999) / 1000;
  localparam integer TICK_W = $clog2(TICK_DIV + 1);
  localparam integer MS_W = $clog2(WDOG_MS + 1);

  wire cmd_wr = cs && wr && (addr == 16'h5FF0);
  wire tgt_wr = cs && wr && (addr == 16'h5FF2);
  wire any_wr = cmd_wr || tgt_wr;

  reg [1:0] ack_sync = 2'b00;
  reg [1:0] fault_sync = 2'b00;
  reg       ack_seen = 1'b0;
  always @(posedge clk) begin
    ack_sync <= {ack_sync[0], step_ack_async};
    fault_sync <= {fault_sync[0], fault_async};
  end
  wire ack_edge = ack_sync[1] != ack_seen;
  wire step_failed = ack_edge && fault_sync[1];
  reg  fault_st = 1'b0;
  always @(posedge clk)
    fault_st <= (fault_st && !reset) || step_failed;
  wire fault = fault_st;

  reg step_req_q = 1'b0, step_up_q = 1'b0;
  assign step_req = step_req_q;
  assign step_up = step_up_q;
  reg signed [7:0] offset = 8'sd0;
  reg signed [7:0] target = 8'sd0;
  reg              pending = 1'b0;
  wire             want_step = !pending && !fault && (offset != target);
  always @(posedge clk) begin
    if (ack_edge) begin
      ack_seen <= ack_sync[1];
      pending <= 1'b0;
      offset <= step_up_q ? offset + 8'sd1 : offset - 8'sd1;
    end else if (want_step) begin
      step_up_q <= target > offset;
      step_req_q <= ~step_req_q;
      pending <= 1'b1;
    end
  end

  wire armed = (offset != 8'sd0) || (target != 8'sd0);
  reg [TICK_W-1:0] tick = '0;
  reg [MS_W-1:0]   ms = '0;
  wire tick_wrap = (tick == TICK_W'(TICK_DIV - 1));
  wire wdog_fire = armed && !any_wr && tick_wrap && (ms == MS_W'(WDOG_MS - 1));
  always @(posedge clk) begin
    if (any_wr || !armed || wdog_fire) begin
      tick <= '0;
      ms <= '0;
    end else if (tick_wrap) begin
      tick <= '0;
      ms <= ms + 1'b1;
    end else begin
      tick <= tick + 1'b1;
    end
  end

  reg signed [7:0] target_n;
  always @(*) begin
    target_n = target;
    if (reset)
      target_n = 8'sd0;
    else if (cmd_wr && din == 8'h01)
      target_n = (target == 8'sd127) ? target : target + 8'sd1;
    else if (cmd_wr && din == 8'h02)
      target_n = (target == 8'sh80) ? target : target - 8'sd1;
    else if (cmd_wr && din == 8'h03)
      target_n = 8'sd0;
    else if (tgt_wr)
      target_n = din;
    else if (wdog_fire)
      target_n = 8'sd0;
  end
  reg reverted = 1'b0;
  wire clear_rev = cmd_wr && (din == 8'h04);
  always @(posedge clk) begin
    target <= target_n;
    reverted <= (reverted && !clear_rev) || wdog_fire;
  end

  wire busy = pending || (offset != target);
  assign dout = (addr == 16'h5FF2) ? offset : {4'hA, fault, reverted, busy, armed};

  // synthesis translate_off
  always @(posedge clk) begin
    if (ack_edge && !pending)
      $fatal(1, "pc9821_sdram_phase_ctl: a step acknowledged with none in flight");
    if (ack_edge && want_step)
      $fatal(1, "pc9821_sdram_phase_ctl: pending_ack_issue - an issue and an ack in one cycle");
    if (wdog_fire && any_wr)
      $fatal(1, "pc9821_sdram_phase_ctl: the watchdog fired in a write's cycle");
  end
  // synthesis translate_on
endmodule
/* verilator lint_on PROCASSINIT */

`default_nettype wire
