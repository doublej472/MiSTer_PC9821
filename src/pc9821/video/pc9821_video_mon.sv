// Test builds only: reports the analog picture's measured timing to the debug UART, one line per VCLK_HZ clocks:
//   "VM L0350-0350 H040-040 F370-370 V03-03 O000-000 N38 E0000 D0000\r\n" (min-max of line, hsync, frame, vsync,
//   offset; frames, FIFO events, DE-in-sync samples; hex)
//
// Port-group contract:
// 1. Clock/Reset & Parameters: dual-clock monitor with no reset port (all registers initialize via
//    PROCASSINIT). clk_vid domain samples ce/hs/vs/de/fifo_ev; clk_sys domain drives 115200-baud
//    8N1 UART tx. VCLK_HZ > 0 and SYS_CLOCK_HZ > 0 are guarded at elaboration (VCLK_HZ sets the
//    measurement window in clk_vid cycles; should exceed 65-byte UART TX time ~5.6 ms so snapshot
//    fields stay stable across transmission, while a `go` arriving mid-frame is deferred via
//    `go_pend` per R7 so UART framing is never truncated/restarted).
// 2. Handshake: passive video tap on clk_vid (hs/vs edges detected on ce; fifo_ev sampled every
//    clk_vid cycle as a level/pulse); toggle CDC (r_tog -> 3-FF tog_s) triggers 65-byte UART frame
//    (or latches `go_pend` if a 65-byte frame is already transmitting, launching on idle).
// 3. Latency & mode asymmetry: one 65-byte report emitted every VCLK_HZ clk_vid cycles (or back-
//    to-back at UART line rate if VCLK_HZ is shorter than 65-byte TX time); counters reset on
//    win_end (seeding with any event on that cycle).
// 4. Packing & valid ranges:
//    - hs and vs are ACTIVE-LOW; de and fifo_ev are ACTIVE-HIGH (fifo_ev is in clk_vid domain).
//    - Units: L/H/O = clk_vid cycles, F/V = lines (falling hs; 12-bit wrapping fl/vw counters),
//      N = frames (wraps mod 256), E = clk_vid cycles with fifo_ev high (saturating 16-bit),
//      D = ce-qualified cycles with de && (~hs || ~vs) (saturating 16-bit).
//    - Hex field truncation: H and O print low 12 bits [11:0] of 16-bit counters (bits [15:12]
//      truncated); V prints low 8 bits [7:0] of 12-bit counter (bits [11:8] truncated).
`timescale 1ns / 1ps

`default_nettype none

module pc9821_video_mon #(
    parameter integer VCLK_HZ = 42_105_263,
    parameter integer SYS_CLOCK_HZ  = 0
) (
    input        wire clk_vid,
    input        wire ce,
    input        wire hs,
    input        wire vs,
    input        wire de,
    input        wire fifo_ev,
    input        wire clk_sys,
    output       wire tx
);

  generate if (VCLK_HZ <= 0) begin : g_bad_vclk_hz
    pc9821_video_mon_requires_positive_vclk_hz u_err ();
  end endgenerate
  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
    pc9821_video_mon_requires_positive_sys_clock_hz u_err ();
  end endgenerate

  localparam integer VCLK_SAFE = (VCLK_HZ > 0) ? VCLK_HZ : 1;

  /* verilator lint_off PROCASSINIT */
  reg        hs_q = 1'b1, vs_q = 1'b1;
  reg [15:0] lcnt = '0, hcnt = '0, ocnt = '0;
  reg [11:0] fl = '0, vw = '0;
  reg [15:0] l_lo = 16'hFFFF, l_hi = '0, h_lo = 16'hFFFF, h_hi = '0, o_lo = 16'hFFFF, o_hi = '0;
  reg [11:0] f_lo = 12'hFFF, f_hi = '0, v_lo = 12'hFFF, v_hi = '0;
  reg [7:0]  nfr = '0;
  reg [15:0] nev = '0, nde = '0;
  reg [31:0] win = '0;
  reg        have_l = 1'b0, have_f = 1'b0;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] r_l_lo = '0, r_l_hi = '0, r_h_lo = '0, r_h_hi = '0, r_o_lo = '0, r_o_hi = '0, r_nev = '0, r_nde = '0;
  reg [11:0] r_f_lo = '0, r_f_hi = '0, r_v_lo = '0, r_v_hi = '0;
  reg [7:0]  r_nfr = '0;
  /* verilator lint_on UNUSEDSIGNAL */
  reg        r_tog = 1'b0;

  wire hs_fall = ce & hs_q & ~hs;
  wire hs_rise = ce & ~hs_q & hs;
  wire vs_fall = ce & vs_q & ~vs;
  wire vs_rise = ce & ~vs_q & vs;
  wire win_end = (win == 32'(VCLK_SAFE - 1));
  wire [15:0] o_now = hs_fall ? 16'd0 : ocnt;

  always @(posedge clk_vid) begin
    if (ce) begin
      hs_q <= hs;
      vs_q <= vs;
    end
    lcnt <= hs_fall ? 16'd1 : (&lcnt ? lcnt : lcnt + 1'd1);
    hcnt <= hs_fall ? 16'd1 : (~hs & ~&hcnt) ? hcnt + 1'd1 : hcnt;
    ocnt <= hs_fall ? 16'd1 : (&ocnt ? ocnt : ocnt + 1'd1);
    win  <= win_end ? '0 : win + 1'd1;
    if (win_end) begin
      {r_l_lo, r_l_hi, r_h_lo, r_h_hi, r_o_lo, r_o_hi} <= {l_lo, l_hi, h_lo, h_hi, o_lo, o_hi};
      {r_f_lo, r_f_hi, r_v_lo, r_v_hi, r_nfr, r_nev, r_nde} <= {f_lo, f_hi, v_lo, v_hi, nfr, nev, nde};
      r_tog <= ~r_tog;
      l_lo <= (hs_fall && have_l) ? lcnt : 16'hFFFF;
      l_hi <= (hs_fall && have_l) ? lcnt : 16'd0;
      h_lo <= hs_rise ? hcnt : 16'hFFFF;
      h_hi <= hs_rise ? hcnt : 16'd0;
      o_lo <= vs_fall ? o_now : 16'hFFFF;
      o_hi <= vs_fall ? o_now : 16'd0;
      f_lo <= (vs_fall && have_f) ? fl : 12'hFFF;
      f_hi <= (vs_fall && have_f) ? fl : 12'd0;
      v_lo <= vs_rise ? vw : 12'hFFF;
      v_hi <= vs_rise ? vw : 12'd0;
      nfr  <= (vs_fall && have_f) ? 8'd1 : 8'd0;
      nev  <= fifo_ev ? 16'd1 : 16'd0;
      nde  <= (ce && de && (~hs || ~vs)) ? 16'd1 : 16'd0;
    end else begin
      if (hs_fall && have_l) begin
        if (lcnt < l_lo) l_lo <= lcnt;
        if (lcnt > l_hi) l_hi <= lcnt;
      end
      if (hs_rise) begin
        if (hcnt < h_lo) h_lo <= hcnt;
        if (hcnt > h_hi) h_hi <= hcnt;
      end
      if (vs_fall) begin
        if (o_now < o_lo) o_lo <= o_now;
        if (o_now > o_hi) o_hi <= o_now;
        if (have_f) begin
          if (fl < f_lo) f_lo <= fl;
          if (fl > f_hi) f_hi <= fl;
          nfr <= nfr + 1'd1;
        end
      end
      if (vs_rise) begin
        if (vw < v_lo) v_lo <= vw;
        if (vw > v_hi) v_hi <= vw;
      end
      if (fifo_ev && ~&nev) nev <= nev + 1'd1;
      if (ce && de && (~hs || ~vs) && ~&nde) nde <= nde + 1'd1;
    end
    if (hs_fall) have_l <= 1'b1;
    if (vs_fall) begin
      have_f <= 1'b1;
      fl     <= hs_fall ? 12'd1 : 12'd0;
    end else if (hs_fall) fl <= fl + 1'd1;
    if (vs_fall) vw <= hs_fall ? 12'd1 : 12'd0;
    else if (hs_fall && ~vs) vw <= vw + 1'd1;
  end

  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [2:0] tog_s = '0;
  always @(posedge clk_sys) tog_s <= {tog_s[1:0], r_tog};
  wire go = tog_s[2] ^ tog_s[1];

  function automatic [7:0] hx(input [3:0] n);
    return (n < 4'd10) ? (8'h30 + {4'd0, n}) : (8'h37 + {4'd0, n});
  endfunction
  reg [6:0] idx = 7'd127;
  reg [7:0] ch;
  always @(*) begin
    case (idx)
      7'd0: ch = "V"; 7'd1: ch = "M"; 7'd2: ch = " ";
      7'd3: ch = "L"; 7'd4: ch = hx(r_l_lo[15:12]); 7'd5: ch = hx(r_l_lo[11:8]); 7'd6: ch = hx(r_l_lo[7:4]); 7'd7: ch = hx(r_l_lo[3:0]);
      7'd8: ch = "-"; 7'd9: ch = hx(r_l_hi[15:12]); 7'd10: ch = hx(r_l_hi[11:8]); 7'd11: ch = hx(r_l_hi[7:4]); 7'd12: ch = hx(r_l_hi[3:0]);
      7'd13: ch = " "; 7'd14: ch = "H"; 7'd15: ch = hx(r_h_lo[11:8]); 7'd16: ch = hx(r_h_lo[7:4]); 7'd17: ch = hx(r_h_lo[3:0]);
      7'd18: ch = "-"; 7'd19: ch = hx(r_h_hi[11:8]); 7'd20: ch = hx(r_h_hi[7:4]); 7'd21: ch = hx(r_h_hi[3:0]);
      7'd22: ch = " "; 7'd23: ch = "F"; 7'd24: ch = hx(r_f_lo[11:8]); 7'd25: ch = hx(r_f_lo[7:4]); 7'd26: ch = hx(r_f_lo[3:0]);
      7'd27: ch = "-"; 7'd28: ch = hx(r_f_hi[11:8]); 7'd29: ch = hx(r_f_hi[7:4]); 7'd30: ch = hx(r_f_hi[3:0]);
      7'd31: ch = " "; 7'd32: ch = "V"; 7'd33: ch = hx(r_v_lo[7:4]); 7'd34: ch = hx(r_v_lo[3:0]);
      7'd35: ch = "-"; 7'd36: ch = hx(r_v_hi[7:4]); 7'd37: ch = hx(r_v_hi[3:0]);
      7'd38: ch = " "; 7'd39: ch = "O"; 7'd40: ch = hx(r_o_lo[11:8]); 7'd41: ch = hx(r_o_lo[7:4]); 7'd42: ch = hx(r_o_lo[3:0]);
      7'd43: ch = "-"; 7'd44: ch = hx(r_o_hi[11:8]); 7'd45: ch = hx(r_o_hi[7:4]); 7'd46: ch = hx(r_o_hi[3:0]);
      7'd47: ch = " "; 7'd48: ch = "N"; 7'd49: ch = hx(r_nfr[7:4]); 7'd50: ch = hx(r_nfr[3:0]);
      7'd51: ch = " "; 7'd52: ch = "E"; 7'd53: ch = hx(r_nev[15:12]); 7'd54: ch = hx(r_nev[11:8]); 7'd55: ch = hx(r_nev[7:4]); 7'd56: ch = hx(r_nev[3:0]);
      7'd57: ch = " "; 7'd58: ch = "D"; 7'd59: ch = hx(r_nde[15:12]); 7'd60: ch = hx(r_nde[11:8]); 7'd61: ch = hx(r_nde[7:4]); 7'd62: ch = hx(r_nde[3:0]);
      7'd63: ch = 8'h0D; 7'd64: ch = 8'h0A;
      default: ch = 8'h00;
    endcase
  end

  wire       busy;
  reg        wr = 1'b0;
  reg        go_pend = 1'b0;
  reg  [7:0] data = '0;
  wire       tx_idle  = (idx > 7'd64);
  wire       start_tx = tx_idle && (go || go_pend);
  // R4/R7: defer `go` arriving while a 65-byte snapshot is actively streaming (`idx <= 64`) into
  // `go_pend`, launching the deferred report on the first idle cycle so framing is never truncated.
  always @(posedge clk_sys) begin
    wr      <= 1'b0;
    go_pend <= start_tx ? 1'b0 : (go_pend || go);
    if (start_tx) begin
      idx <= 7'd0;
    end else if (idx <= 7'd64 && !busy && !wr) begin
      data <= ch;
      wr   <= 1'b1;
      idx  <= idx + 1'd1;
    end
  end
  /* verilator lint_on PROCASSINIT */

  uart_tx_V2 #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .uart_freq(115200)) tx_i (
      .clk(clk_sys), .din(data), .wr_en(wr), .tx_busy(busy), .tx_p(tx)
  );

endmodule

`default_nettype wire
