// Switches the video PLL between its three settings (pc9821_vclk_pkg) through sys/pll_cfg/pll_cfg_hdmi.v.
// Reconfiguration registers (Cyclone V altera_pll_reconfig; Main_MiSTer video.cpp setPLL): 2 = start, 3 = N, 4 = M, 7
// = K; counter word {odd[17], bypass[16], high[15:8], low[7:0]}. TIMEOUT is 5x the PLL's 1 ms maximum lock time
// (tLOCK).
`timescale 1ns / 1ps

module pc9821_vpll_ctl #(
    parameter integer SETTLE = 4096,
    // The ITF toggles 0x09A8 256 times at every POST (Xe10 BANK4 F800:52C0..5326). 75 000 clocks is the longest
    // measured burst plus 20.8 %: docs/dev/video-clock.md.
    parameter integer STABLE = 75_000,
    parameter integer TIMEOUT = 250_000,
    parameter integer RST_CLKS = 64
) (
    input             clk,
    input             want_31k,
    input             want_15k,
    input             pll_locked,
    input             mgmt_waitrequest,
    output wire        mgmt_write,
    output wire  [5:0] mgmt_address,
    output wire [31:0] mgmt_writedata,
    output wire        pll_rst,
    output wire        vclk_31,
    output wire        vclk_15,
    output wire        busy
);

  import pc9821_vclk_pkg::*;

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
  localparam integer WDW = $clog2(TIMEOUT + 1);
  localparam [WDW-1:0] WD_MAX = WDW'(TIMEOUT);

  /* verilator lint_off PROCASSINIT */
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] lock_s = 2'b00;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] c31_s  = 2'b00;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] c15_s  = 2'b00;
  reg [2:0]  state  = S_SETTLE;
  reg [$clog2(SETTLE+1)-1:0] settle = '0;
  reg        known  = 1'b1;
  reg [$clog2(STABLE+2)-1:0] stable_n = '0;
  reg [WDW-1:0] wd  = '0;
  reg [$clog2(RST_CLKS+1)-1:0] rst_n = '0;
  reg        mgmt_write_r     = 1'b0;
  reg  [5:0] mgmt_address_r   = 6'd0;
  reg [31:0] mgmt_writedata_r = 32'd0;
  reg        pll_rst_r        = 1'b0;
  reg        vclk_31_r        = VPLL_GEN_31[0];
  reg        vclk_15_r        = 1'b0;
  reg        busy_r           = 1'b1;
  /* verilator lint_on PROCASSINIT */
  assign mgmt_write     = mgmt_write_r;
  assign mgmt_address   = mgmt_address_r;
  assign mgmt_writedata = mgmt_writedata_r;
  assign pll_rst        = pll_rst_r;
  assign vclk_31        = vclk_31_r;
  assign vclk_15        = vclk_15_r;
  assign busy           = busy_r;

  wire want_c31 = c31_s[1];
  wire want_c15 = c15_s[1] & ~c31_s[1];
  wire differs  = (want_c31 != vclk_31) || (want_c15 != vclk_15);
  wire waiting  = (state != S_IDLE) && (state != S_RESET);

  always @(posedge clk) begin
    lock_s <= {lock_s[0], pll_locked};
    c31_s  <= {c31_s[0], want_31k};
    c15_s  <= {c15_s[0], want_15k};
    wd <= (waiting && wd != WD_MAX) ? wd + 1'd1 : '0;
    if (waiting && wd == WD_MAX) begin
      mgmt_write_r <= 1'b0;
      pll_rst_r    <= 1'b1;
      busy_r       <= 1'b1;
      known        <= 1'b0;
      rst_n        <= '0;
      state        <= S_RESET;
    end else case (state)
      S_IDLE: begin
        stable_n <= (known && differs && stable_n != STABLE[$clog2(STABLE+2)-1:0])
                    ? stable_n + 1'd1 : '0;
        if (!known || (differs && stable_n == STABLE[$clog2(STABLE+2)-1:0])) begin
          vclk_31_r        <= want_c31;
          vclk_15_r        <= want_c15;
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
        mgmt_writedata_r <= vclk_31 ? M31_WORD : vclk_15 ? M15_WORD : M24_WORD;
        wd               <= '0;
        state            <= S_WRITE_M;
      end
      S_WRITE_M: if (!mgmt_waitrequest) begin
        mgmt_address_r   <= 6'd7;
        mgmt_writedata_r <= vclk_31 ? VPLL_K31 : vclk_15 ? VPLL_K15 : VPLL_K24;
        wd               <= '0;
        state            <= S_WRITE_K;
      end
      S_WRITE_K: if (!mgmt_waitrequest) begin
        mgmt_address_r   <= 6'd2;
        mgmt_writedata_r <= 32'd0;
        wd               <= '0;
        state            <= S_START;
      end
      S_START: if (!mgmt_waitrequest) begin
        mgmt_write_r <= 1'b0;
        settle       <= '0;
        wd           <= '0;
        state        <= S_SETTLE;
      end
      S_RESET: begin
        if (rst_n == RST_CLKS[$clog2(RST_CLKS+1)-1:0]) begin
          pll_rst_r <= 1'b0;
          settle    <= '0;
          state     <= S_SETTLE;
        end else
          rst_n <= rst_n + 1'd1;
      end
      default: begin
        if (mgmt_waitrequest || !lock_s[1]) settle <= '0;
        else if (settle == SETTLE[$clog2(SETTLE+1)-1:0])
          state <= S_IDLE;
        else settle <= settle + 1'd1;
      end
    endcase
  end

endmodule
