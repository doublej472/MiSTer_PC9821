
// Gated-CPU-clock to ungated-platform-clock bus bridge.
//
// Port contract:
// - Clock / reset: runs on ungated `clk` with synchronous active-low `reset_n`. `cpu_ce`
//   is `1` during each `clk` cycle whose closing rising edge advances the gated CPU
//   domain (`c_*` ports); platform ports (`p_*`) run on every `clk` edge.
// - Handshake:
//   - Request/accept (`c_valid`/`c_inta` -> `p_valid`/`p_inta`, `p_ready` -> `c_ready`):
//     combinational passthrough gated by `reset_n && !acc_pend && !rst_hold`; an accept while
//     `!cpu_ce` latches `acc_pend` so `p_valid`/`p_inta` drop immediately and `c_ready` stays held
//     until the CPU consumes it on the next `cpu_ce == 1` edge. If `!reset_n` occurs while
//     `!cpu_ce` with `c_valid || c_inta` asserted, `rst_hold` latches `1` and keeps `p_valid`/
//     `p_inta` masked low across `reset_n` release until `cpu_ce == 1` (or both drop) so the
//     platform never re-takes a stale pre-reset request.
//   - Read response (`p_resp_valid`/`p_din` -> `c_resp_valid`/`c_din`): combinational
//     bypass when the `RESP_DEPTH`-deep FIFO is empty; buffers beats while `!cpu_ce` or
//     non-empty. Caller must keep at most `RESP_DEPTH` beats in flight (overflow is `$fatal`).
//   - Cache flush: `p_flush_req` is a 1-cycle pulse issued only while `!p_flush_busy`
//     (issuing while `flush_pend` is `$fatal`); `c_flush_req` and `p_flush_busy` hold
//     across disabled cycles until `cpu_ce == 1`. `c_flush_done` is held by the CPU across
//     disabled cycles and gated with `cpu_ce` into a 1-cycle `p_flush_done` pulse.
//   - DMA snoop (`p_snoop_valid`/`p_snoop_addr` -> `c_snoop_valid`/`c_snoop_addr`):
//     strictly registered 1-deep hold (`c_snoop_*` never depends combinationally on
//     `p_snoop_*`). Caller MUST NOT assert `p_snoop_valid` while `p_snoop_busy` (`$fatal`).
//     After `SNOOP_RUN_MAX` consecutive enabled CPU edges carrying a snoop, `p_snoop_busy`
//     stays high for one extra enabled CPU rest edge (`snoop_rest`) with no snoop.
//   - CPU event pulses (`c_triple_fault`, `c_dbg_pulse[2:0]`): held stable by the CPU
//     across disabled cycles and gated with `cpu_ce` into 1-cycle `p_*` pulses.
// - Latency / mode asymmetry: request, accept, empty-FIFO response, flush, triple-fault,
//   and debug channels have 0-cycle combinational latency when `cpu_ce == 1`; snoop
//   channel always adds >= 1 `clk` cycle (registered hold) and yields on the next `cpu_ce`
//   edge after capture.
// - Packing / valid ranges: `RESP_DEPTH` must be a power of 2 >= 2 (default 4,
//   elaboration-guarded); `SNOOP_RUN_MAX` >= 1 (default 5, elaboration-guarded);
//   `p_din`/`c_din` and `p_snoop_addr`/`c_snoop_addr` are 32-bit unsigned; all other
//   control ports are active-high except `reset_n`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_bus_bridge #(
    parameter integer RESP_DEPTH    = 4,
    parameter integer SNOOP_RUN_MAX = 5
) (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        cpu_ce,

    input  wire        c_valid,
    input  wire        c_inta,
    output wire        p_valid,
    output wire        p_inta,
    input  wire        p_ready,
    output wire        c_ready,
    input  wire        p_resp_valid,
    input  wire [31:0] p_din,
    output wire        c_resp_valid,
    output wire [31:0] c_din,

    input  wire        p_flush_req,
    output wire        c_flush_req,
    input  wire        c_flush_busy,
    output wire        p_flush_busy,
    input  wire        c_flush_done,
    output wire        p_flush_done,

    input  wire        p_snoop_valid,
    input  wire [31:0] p_snoop_addr,
    output wire        c_snoop_valid,
    output wire [31:0] c_snoop_addr,
    output wire        p_snoop_busy,

    input  wire        c_triple_fault,
    output wire        p_triple_fault,
    input  wire [2:0]  c_dbg_pulse,
    output wire [2:0]  p_dbg_pulse
);

  generate
    if (RESP_DEPTH < 2 || ((RESP_DEPTH & (RESP_DEPTH - 1)) != 0)) begin : g_bad_resp_depth
      pc9821_cpu_bus_bridge_requires_pow2_resp_depth_ge_2 bad_resp_depth ();
    end
    if (SNOOP_RUN_MAX < 1) begin : g_bad_snoop_run_max
      pc9821_cpu_bus_bridge_requires_snoop_run_max_ge_1 bad_snoop_run_max ();
    end
  endgenerate

  localparam integer RESP_SAFE  = (RESP_DEPTH >= 2 && ((RESP_DEPTH & (RESP_DEPTH - 1)) == 0)) ? RESP_DEPTH : 4;
  localparam integer RESP_PW    = $clog2(RESP_SAFE);
  localparam integer RESP_CW    = $clog2(RESP_SAFE + 1);
  localparam integer SNOOP_SAFE = (SNOOP_RUN_MAX >= 1) ? SNOOP_RUN_MAX : 1;
  localparam integer SNOOP_W    = $clog2(SNOOP_SAFE + 1);

  reg acc_pend;
  reg rst_hold;
  always @(posedge clk) begin
    if (!reset_n) begin
      acc_pend <= 1'b0;
      rst_hold <= !cpu_ce && (c_valid || c_inta);
    end else begin
      if (cpu_ce)                  acc_pend <= 1'b0;
      else if (p_valid && p_ready) acc_pend <= 1'b1;

      if (cpu_ce || (!c_valid && !c_inta)) rst_hold <= 1'b0;
    end
  end
  // z486 resets ext_valid_r synchronously on gclk (src/z486/bus_unit.sv:238-240 `always_ff @(posedge clk) begin` /
  // `if (!reset_n) begin` / `ext_valid_r <= 1'b0;`), so when !reset_n clears acc_pend while !cpu_ce, c_valid/c_inta
  // can stay high across reset_n release until the next enabled edge; rst_hold keeps p_valid/p_inta masked low
  // until cpu_ce clocks z486 (or c_valid/c_inta clear), adding zero latency on normal resets.
  assign p_valid = reset_n && c_valid && !acc_pend && !rst_hold;
  assign p_inta  = reset_n && c_inta  && !acc_pend && !rst_hold;
  assign c_ready = p_ready || acc_pend;

  // At most one line fill's RESP_DEPTH dwords wait (src/z486/memory.sv burstcount).
  (* ramstyle = "MLAB, no_rw_check" *) reg [31:0] fifo_q [0:RESP_SAFE-1];
  reg [RESP_PW-1:0] rd_ptr, wr_ptr;
  reg [RESP_CW-1:0] count;
  wire              fifo_empty = (count == {RESP_CW{1'b0}});
  wire              push = p_resp_valid && (!cpu_ce || !fifo_empty);
  wire              pop  = cpu_ce && !fifo_empty;
  always @(posedge clk) begin
    if (push) fifo_q[wr_ptr] <= p_din;
  end
  always @(posedge clk) begin
    if (!reset_n) begin
      rd_ptr <= '0;
      wr_ptr <= '0;
      count  <= '0;
    end else begin
      if (push) wr_ptr <= wr_ptr + RESP_PW'(1);
      if (pop)  rd_ptr <= rd_ptr + RESP_PW'(1);
      count <= count + {{(RESP_CW-1){1'b0}}, push} - {{(RESP_CW-1){1'b0}}, pop};
    end
  end
  assign c_resp_valid = fifo_empty ? p_resp_valid : 1'b1;
  assign c_din        = fifo_empty ? p_din : fifo_q[rd_ptr];

  reg flush_pend;
  always @(posedge clk) begin
    if (!reset_n) flush_pend <= 1'b0;
    else          flush_pend <= c_flush_req & ~cpu_ce;
  end
  assign c_flush_req  = p_flush_req | flush_pend;
  assign p_flush_busy = c_flush_busy | flush_pend;
  assign p_flush_done = c_flush_done & cpu_ce;

  reg        snoop_pend;
  reg [31:0] snoop_addr_q;
  always @(posedge clk) begin
    if (!reset_n) begin
      snoop_pend   <= 1'b0;
      snoop_addr_q <= 32'd0;
    end else if (p_snoop_valid) begin
      snoop_pend   <= 1'b1;
      snoop_addr_q <= p_snoop_addr;
    end else if (snoop_pend && cpu_ce)
      snoop_pend   <= 1'b0;
  end
  reg               snoop_rest;
  reg [SNOOP_W-1:0] snoop_run;
  always @(posedge clk) begin
    if (!reset_n) begin
      snoop_rest <= 1'b0;
      snoop_run  <= '0;
    end else if (cpu_ce) begin
      snoop_rest <= snoop_pend && (snoop_run == SNOOP_W'(SNOOP_SAFE - 1));
      snoop_run  <= snoop_pend ? snoop_run + SNOOP_W'(1) : '0;
    end
  end
  assign c_snoop_valid = snoop_pend;
  assign c_snoop_addr  = snoop_addr_q;
  assign p_snoop_busy  = snoop_pend | snoop_rest;

  assign p_triple_fault = c_triple_fault & cpu_ce;
  assign p_dbg_pulse    = c_dbg_pulse & {3{cpu_ce}};

  // synthesis translate_off
  always @(posedge clk) begin
    if (reset_n && push && !pop && count == RESP_CW'(RESP_SAFE))
      $fatal(1, "pc9821_cpu_bus_bridge: a response beat arrived while %0d wait for the CPU (more than one read's beats outstanding)", RESP_SAFE);
    if (reset_n && p_flush_req && p_flush_busy)
      $fatal(1, "pc9821_cpu_bus_bridge: a flush request while p_flush_busy is asserted");
    if (reset_n && p_snoop_valid && snoop_pend)
      $fatal(1, "pc9821_cpu_bus_bridge: a DMA snoop while the previous one still waits for the CPU (the platform accepted two writes inside one disabled run - the DMA-write back-pressure failed)");
    if (reset_n && p_snoop_valid && snoop_rest)
      $fatal(1, "pc9821_cpu_bus_bridge: a DMA snoop while the CPU's rest edge after a run of snooped edges is still owed (the DMA-write back-pressure failed)");
    if (reset_n && cpu_ce && snoop_rest && snoop_pend)
      $fatal(1, "pc9821_cpu_bus_bridge: a snoop on the CPU's rest edge (more than SNOOP_RUN_MAX consecutive enabled edges carried a snoop)");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
