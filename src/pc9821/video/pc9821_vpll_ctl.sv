// Switches the video PLL between its three settings (pc9821_vclk_pkg) through sys/pll_cfg/pll_cfg_hdmi.v.
// Reconfiguration registers (Cyclone V altera_pll_reconfig; Main_MiSTer video.cpp setPLL): 2 = start, 3 = N, 4 = M, 7
// = K; counter word {odd[17], bypass[16], high[15:8], low[7:0]}. TIMEOUT is 5x the PLL's 1 ms maximum lock time
// (tLOCK).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk (assumed 50 MHz reference: default STABLE=75_000 is
//    1.5 ms, TIMEOUT=250_000 is 5 ms, SETTLE=4096 is ~82 us, RST_CLKS=64 is ~1.3 us); no reset port
//    (powers up in S_SETTLE with busy=1, vclk_31=VPLL_GEN_31[0], vclk_15=0). Elaboration guards
//    require SETTLE >= 1, TIMEOUT > SETTLE (so S_SETTLE can complete before the watchdog fires),
//    RST_CLKS >= 1, and STABLE >= 0.
// 2. Handshake:
//    - Async inputs (2-FF synchronized internally into clk): want_31k, want_15k, pll_locked.
//    - Synchronous Avalon-MM write master in clk domain: mgmt_write, mgmt_address, mgmt_writedata,
//      mgmt_waitrequest (writes N=3, M=4, K=7, Start=2 in order; holds each transfer until !waitrequest).
//    - Registered clk-domain outputs: pll_rst, vclk_31, vclk_15, busy.
// 3. Latency & mode asymmetry:
//    - SETTLE and RST_CLKS compare count == N starting from 0, so S_SETTLE holds for SETTLE + 1
//      clean locked cycles (!mgmt_waitrequest && lock_s[1]) and S_RESET pulses pll_rst for RST_CLKS + 1
//      cycles. STABLE > 0 requires STABLE + 1 consecutive matching cycles in S_IDLE (0 = immediate).
//    - vclk_31 and vclk_15 switch at S_START -> S_SETTLE while busy stays high throughout the entire
//      reconfiguration + settle (and watchdog reset) sequence, so downstream sees settled vclk_*
//      before busy deasserts.
// 4. Packing & valid ranges:
//    - want_31k has strict priority over want_15k (want_c15 = c15_s[1] & ~c31_s[1]), so {vclk_31,
//      vclk_15} is never 2'b11 (00=24 kHz, 10=31 kHz, 01=15 kHz).
//    - Counter word encoding: {14'd0, odd[17], bypass[16], high[15:8], low[7:0]}.
`timescale 1ns / 1ps

`default_nettype none

module pc9821_vpll_ctl #(
    parameter integer SETTLE = 4096,
    // The ITF toggles 0x09A8 256 times at every POST (Xe10 BANK4 F800:52C0..5326). 75 000 clocks is the longest
    // measured POST burst plus 20.8 % margin.
    parameter integer STABLE = 75_000,
    parameter integer TIMEOUT = 250_000,
    parameter integer RST_CLKS = 64
) (
    input             wire clk,
    input             wire want_31k,
    input             wire want_15k,
    input             wire pll_locked,
    input             wire mgmt_waitrequest,
    output wire        mgmt_write,
    output wire  [5:0] mgmt_address,
    output wire [31:0] mgmt_writedata,
    output wire        pll_rst,
    output wire        vclk_31,
    output wire        vclk_15,
    output wire        busy
);

  import pc9821_vclk_pkg::*;

  generate if (SETTLE < 1) begin : g_bad_settle
    pc9821_vpll_ctl_requires_settle_ge_1 u_err ();
  end endgenerate
  generate if (TIMEOUT < 1) begin : g_bad_timeout
    pc9821_vpll_ctl_requires_timeout_ge_1 u_err ();
  end endgenerate
  generate if (TIMEOUT <= SETTLE) begin : g_bad_timeout_vs_settle
    pc9821_vpll_ctl_requires_timeout_gt_settle u_err ();
  end endgenerate
  generate if (RST_CLKS < 1) begin : g_bad_rst_clks
    pc9821_vpll_ctl_requires_rst_clks_ge_1 u_err ();
  end endgenerate
  generate if (STABLE < 0) begin : g_bad_stable
    pc9821_vpll_ctl_requires_stable_ge_0 u_err ();
  end endgenerate

  function automatic [31:0] counter_word(input int unsigned n);
    if (n <= 1) counter_word = 32'h0001_0000;
    else        counter_word = {14'd0, n[0], 1'b0, 8'((n + 1) / 2), 8'(n / 2)};
  endfunction

  localparam [31:0] N_WORD   = 32'h0001_0000;
  localparam [31:0] M24_WORD = counter_word(VPLL_M24);
  localparam [31:0] M31_WORD = counter_word(VPLL_M31);
  localparam [31:0] M15_WORD = counter_word(VPLL_M15);

  localparam [2:0] S_IDLE = 3'd0, S_WRITE_N = 3'd1, S_WRITE_M = 3'd2, S_WRITE_K = 3'd3,
                   S_START = 3'd4, S_SETTLE = 3'd5, S_RESET = 3'd6;
  localparam integer SETTLE_SAFE   = (SETTLE   >= 1) ? SETTLE   : 1;
  localparam integer TIMEOUT_SAFE  = (TIMEOUT  >= 1) ? TIMEOUT  : 1;
  localparam integer RST_CLKS_SAFE = (RST_CLKS >= 1) ? RST_CLKS : 1;
  localparam integer STABLE_SAFE   = (STABLE   >= 0) ? STABLE   : 0;
  localparam integer SETTLE_W      = $clog2(SETTLE_SAFE + 1);
  localparam integer STABLE_W      = $clog2(STABLE_SAFE + 2);
  localparam integer WDW           = $clog2(TIMEOUT_SAFE + 1);
  localparam integer RST_W         = $clog2(RST_CLKS_SAFE + 1);
  localparam [SETTLE_W-1:0] SETTLE_MAX = SETTLE_W'(SETTLE_SAFE);
  localparam [STABLE_W-1:0] STABLE_MAX = STABLE_W'(STABLE_SAFE);
  localparam [WDW-1:0]      WD_MAX     = WDW'(TIMEOUT_SAFE);
  localparam [RST_W-1:0]    RST_MAX    = RST_W'(RST_CLKS_SAFE);

  /* verilator lint_off PROCASSINIT */
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] lock_s = 2'b00;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] c31_s  = 2'b00;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] c15_s  = 2'b00;
  reg [2:0]  state  = S_SETTLE;
  reg [SETTLE_W-1:0] settle = '0;
  reg        known  = 1'b1;
  reg [STABLE_W-1:0] stable_n = '0;
  reg [WDW-1:0] wd  = '0;
  reg [RST_W-1:0] rst_n = '0;
  reg        mgmt_write_r     = 1'b0;
  reg  [5:0] mgmt_address_r   = 6'd0;
  reg [31:0] mgmt_writedata_r = 32'd0;
  reg        pll_rst_r        = 1'b0;
  reg        vclk_31_r        = VPLL_GEN_31[0];
  reg        vclk_15_r        = 1'b0;
  reg        tgt_31           = VPLL_GEN_31[0];
  reg        tgt_15           = 1'b0;
  reg  [1:0] want_q           = 2'b00;
  reg        busy_r           = 1'b1;
  /* verilator lint_on PROCASSINIT */
  assign mgmt_write     = mgmt_write_r;
  assign mgmt_address   = mgmt_address_r;
  assign mgmt_writedata = mgmt_writedata_r;
  assign pll_rst        = pll_rst_r;
  assign vclk_31        = vclk_31_r;
  assign vclk_15        = vclk_15_r;
  assign busy           = busy_r;

  wire want_c31  = c31_s[1];
  wire want_c15  = c15_s[1] & ~c31_s[1];
  wire want_same = ({want_c31, want_c15} == want_q);
  wire differs   = (want_c31 != vclk_31) || (want_c15 != vclk_15);
  wire waiting   = (state != S_IDLE) && (state != S_RESET);
  wire wd_clear  = !waiting || (wd == WD_MAX) ||
                   (((state == S_WRITE_N) || (state == S_WRITE_M) ||
                     (state == S_WRITE_K) || (state == S_START)) && !mgmt_waitrequest);

  always @(posedge clk) begin
    lock_s <= {lock_s[0], pll_locked};
    c31_s  <= {c31_s[0], want_31k};
    c15_s  <= {c15_s[0], want_15k};
    want_q <= {want_c31, want_c15};
    wd <= wd_clear ? '0 : wd + 1'd1;
    if (waiting && wd == WD_MAX) begin
      mgmt_write_r <= 1'b0;
      pll_rst_r    <= 1'b1;
      busy_r       <= 1'b1;
      known        <= 1'b0;
      rst_n        <= '0;
      state        <= S_RESET;
    end else case (state)
      S_IDLE: begin
        stable_n <= (known && differs && want_same && stable_n != STABLE_MAX)
                    ? stable_n + 1'd1 : '0;
        if (!known || (differs && ((STABLE == 0) || (want_same && stable_n == STABLE_MAX)))) begin
          tgt_31           <= want_c31;
          tgt_15           <= want_c15;
          busy_r           <= 1'b1;
          known            <= 1'b1;
          mgmt_write_r     <= 1'b1;
          mgmt_address_r   <= 6'd3;
          mgmt_writedata_r <= N_WORD;
          state            <= S_WRITE_N;
        end else if (!lock_s[1]) begin
          busy_r <= 1'b1;
          settle <= '0;
          state  <= S_SETTLE;
        end else
          busy_r <= 1'b0;
      end
      S_WRITE_N: if (!mgmt_waitrequest) begin
        mgmt_address_r   <= 6'd4;
        mgmt_writedata_r <= tgt_31 ? M31_WORD : tgt_15 ? M15_WORD : M24_WORD;
        state            <= S_WRITE_M;
      end
      S_WRITE_M: if (!mgmt_waitrequest) begin
        mgmt_address_r   <= 6'd7;
        mgmt_writedata_r <= tgt_31 ? VPLL_K31 : tgt_15 ? VPLL_K15 : VPLL_K24;
        state            <= S_WRITE_K;
      end
      S_WRITE_K: if (!mgmt_waitrequest) begin
        mgmt_address_r   <= 6'd2;
        mgmt_writedata_r <= 32'd0;
        state            <= S_START;
      end
      S_START: if (!mgmt_waitrequest) begin
        vclk_31_r    <= tgt_31;
        vclk_15_r    <= tgt_15;
        mgmt_write_r <= 1'b0;
        settle       <= '0;
        state        <= S_SETTLE;
      end
      S_RESET: begin
        if (rst_n == RST_MAX) begin
          pll_rst_r <= 1'b0;
          settle    <= '0;
          state     <= S_SETTLE;
        end else
          rst_n <= rst_n + 1'd1;
      end
      default: begin
        if (mgmt_waitrequest || !lock_s[1]) settle <= '0;
        else if (settle == SETTLE_MAX)
          state <= S_IDLE;
        else settle <= settle + 1'd1;
      end
    endcase
  end

endmodule

`default_nettype wire
