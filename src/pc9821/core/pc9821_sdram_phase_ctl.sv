// Shifts the SDRAM_CLK phase at run time, for --dbg-sdram-phase measurement builds only. One PHASEEN
// pulse is one VCO/8 step (Cyclone V Device Handbook, "Dynamic Phase Shift").
//
// Port contract:
// - Clock / reset: host-side `clk` domain with 2-FF CDC synchronizers on `step_ack_async`
//   and `fault_async`; internal registers power up to 0. Active-high synchronous `reset`
//   clears `fault` and sets `target <= 0` so `offset` walks back to 0 via normal steps
//   while preserving `reverted`, `offset`, `pending`, and toggle CDC state across warm reset.
// - Handshake: synchronous 1-cycle register write (`cs && wr` on `reg_sel`); combinational
//   `cs`-independent read mux `dout` selected solely by `reg_sel`; single-in-flight
//   toggle CDC handshake (`step_req` toggles with `step_up` held stable until `step_ack_async`
//   toggles to match; `fault_async` is sampled on the synchronized ack edge). Partner CDC
//   preconditions: at most one step is in flight (`step_ack_async` toggles only in response to
//   a `step_req` toggle, sim-asserted `$fatal` on unsolicited ack), and `fault_async` must be
//   settled at least 1 `clk` period before `step_ack_async` toggles (e.g. `pc9821_sdram_dps`
//   provides `FLT_LEAD=2` scan clocks) so `fault_sync[1]` is stable on the synchronized ack edge.
// - Latency / mode asymmetry: writes take effect on `posedge clk` (`reset` > `cmd_wr` >
//   `tgt_wr` > `wdog_fire`). While `armed` (`offset != 0 || target != 0`) with no writes,
//   the watchdog fires after `WDOG_MS` ms (exact fractional 1000 Hz Bresenham accumulator),
//   setting `target <= 0` and latching `reverted` (cleared only by command `0x04`, never by
//   `reset`). A latched `fault` halts stepping until `reset`.
// - Packing / valid ranges: `SYS_CLOCK_HZ` >= 1000 (elaboration-guarded; default 0 requires
//   override) and `WDOG_MS` >= 1 (elaboration-guarded). Register map (`reg_sel`):
//     - `1'b0` (cmd/status) write: 8'h01 = target+1 (sat +127), 8'h02 = target-1 (sat -128),
//       8'h03 = target=0, 8'h04 = clear `reverted` (other values ignored).
//     - `1'b1` (target/offset) write: signed 8-bit `target` (-128..+127).
//     - `1'b1` (target/offset) read:  signed 8-bit current `offset`.
//     - `1'b0` (cmd/status) read:     `{4'hA, fault, reverted, busy, armed}`.

`timescale 1ns / 1ps
`default_nettype none

/* verilator lint_off PROCASSINIT */
module pc9821_sdram_phase_ctl #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter integer WDOG_MS = 100
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        cs,
    input  wire        reg_sel,
    input  wire        wr,
    input  wire  [7:0] din,
    output wire  [7:0] dout,
    output wire        step_req,
    output wire        step_up,
    input  wire        step_ack_async,
    input  wire        fault_async
);
  generate
    if (SYS_CLOCK_HZ < 1000) begin : g_bad_sysclk
      pc9821_sdram_phase_ctl_requires_sys_clock_hz_ge_1000 bad_sysclk ();
    end
    if (WDOG_MS < 1) begin : g_bad_wdog_ms
      pc9821_sdram_phase_ctl_requires_wdog_ms_ge_1 bad_wdog_ms ();
    end
  endgenerate

  localparam integer SYS_CLK_SAFE = (SYS_CLOCK_HZ >= 1000) ? SYS_CLOCK_HZ : 1000;
  localparam integer WDOG_SAFE    = (WDOG_MS >= 1) ? WDOG_MS : 1;

  function automatic [63:0] tick_gcd(input [63:0] a, input [63:0] b);
    reg [63:0] x, y, t;
    begin
      x = a;
      y = b;
      while (y != 64'd0) begin
        t = y;
        y = x % y;
        x = t;
      end
      tick_gcd = x;
    end
  endfunction

  localparam [63:0]  TICK_HZ_64  = 64'd1000;
  localparam [63:0]  SYS_CLK_64  = {32'd0, SYS_CLK_SAFE[31:0]};
  localparam [63:0]  TICK_GCD    = tick_gcd(TICK_HZ_64, SYS_CLK_64);
  localparam [63:0]  TICK_INC_64 = TICK_HZ_64 / TICK_GCD;
  localparam [63:0]  TICK_MOD_64 = SYS_CLK_64 / TICK_GCD;
  localparam integer TICK_W      = ($clog2(TICK_MOD_64 + 64'd1) < 1) ? 1 : $clog2(TICK_MOD_64 + 64'd1);
  localparam [63:0]  TICK_TH_64  = TICK_MOD_64 - TICK_INC_64;
  localparam [63:0]  TICK_ADJ_64 = TICK_INC_64 - TICK_MOD_64;
  localparam [TICK_W-1:0] TICK_INC = TICK_INC_64[TICK_W-1:0];
  localparam [TICK_W-1:0] TICK_TH  = TICK_TH_64[TICK_W-1:0];
  localparam [TICK_W-1:0] TICK_ADJ = TICK_ADJ_64[TICK_W-1:0];
  localparam integer MS_W = ($clog2(WDOG_SAFE + 1) < 1) ? 1 : $clog2(WDOG_SAFE + 1);

  wire cmd_wr = cs && wr && !reg_sel;
  wire tgt_wr = cs && wr && reg_sel;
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
      if (!fault_sync[1])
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
  wire tick_wrap = (tick >= TICK_TH);
  wire wdog_fire = armed && !any_wr && tick_wrap && (ms == MS_W'(WDOG_SAFE - 1));
  always @(posedge clk) begin
    if (any_wr || !armed || wdog_fire) begin
      tick <= '0;
      ms <= '0;
    end else if (tick_wrap) begin
      tick <= tick + TICK_ADJ;
      ms <= ms + 1'b1;
    end else begin
      tick <= tick + TICK_INC;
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
  assign dout = reg_sel ? offset : {4'hA, fault, reverted, busy, armed};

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
