// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov.
// Derived from ao486_MiSTer rtl/soc/sound/sound.v, module sb_volume
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

// Code 0 is exact zero (NP2kai sound/beepg.c:166, cbus/ideio.c:1737-1745), 1..31 are -60..0 dB in 2 dB steps.
`default_nettype none

module pc9821_audio_volume
#(
    parameter integer NUM_CH       = 10,
    parameter integer SAMPLE_WIDTH = 16,
    parameter [NUM_CH-1:0] USED    = {NUM_CH{1'b1}},
    parameter [NUM_CH-1:0] SUM_A   = {NUM_CH{1'b0}},
    parameter [NUM_CH-1:0] SUM_B   = {NUM_CH{1'b0}},
    parameter [NUM_CH-1:0] ONCE    = {NUM_CH{1'b0}},  // the word changes at most once a frame
    // Each channel's accepted range, |word| <= PEAK (tools/formal/check_fir_acc_bound.py).
    parameter [NUM_CH*SAMPLE_WIDTH-1:0] PEAK = {NUM_CH*SAMPLE_WIDTH{1'b0}}
)(
    input                                clk,
    input                 [NUM_CH*5-1:0] volumes_in,
    input                          [1:0] out_level,   // 0, -6, -12, -12 dB
    /* verilator lint_off UNUSEDSIGNAL */
    input      [NUM_CH*SAMPLE_WIDTH-1:0] samples_in,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire [NUM_CH*SAMPLE_WIDTH-1:0] samples_out,
    output reg       [SAMPLE_WIDTH-1:0] sum_a,
    output reg       [SAMPLE_WIDTH-1:0] sum_b,
    output reg                           valid
);

  localparam [511:0] gain_lut = {
      16'hFFFF,  // 0 dB
      16'hCB59,
      16'hA186,
      16'h804E,
      16'h65EA,
      16'h50F4,
      16'h404E,
      16'h3314,
      16'h2893,
      16'h203A,
      16'h199A,  // -20 dB
      16'h1456,
      16'h1027,
      16'h0CD5,
      16'h0A31,
      16'h0818,
      16'h066E,
      16'h051C,
      16'h040F,
      16'h0339,
      16'h028F,  // -40 dB
      16'h0209,
      16'h019E,
      16'h0148,
      16'h0105,
      16'h00CF,
      16'h00A5,
      16'h0083,
      16'h0068,
      16'h0053,
      16'h0042,  // -60 dB
      16'h0000  // mute
  };

  localparam [3:0] CH_LAST = 4'(NUM_CH-1);
  localparam integer GAIN_SHIFT  = 19;
  localparam integer FRAME_UNITY = ((1 << GAIN_SHIFT) + NUM_CH / 2) / NUM_CH;
  generate if (NUM_CH < 5 || NUM_CH > 16) begin : g_bad_num_ch
    pc9821_audio_volume_frame_gain_needs_5_to_16_channels bad_num_ch ();
  end endgenerate

  // |product| for |word| <= p.
  localparam integer GAIN_OVER = (FRAME_UNITY * NUM_CH > (1 << GAIN_SHIFT)) ? FRAME_UNITY * NUM_CH - (1 << GAIN_SHIFT) : 0;
  function automatic integer product_bound(input integer p);
    product_bound = p + ((p * GAIN_OVER + (1 << (GAIN_SHIFT - 1))) >>> GAIN_SHIFT);
  endfunction
  function automatic integer sum_bound(input [NUM_CH*SAMPLE_WIDTH-1:0] pk, input [NUM_CH-1:0] m);
    integer c;
    sum_bound = 0;
    for (c = 0; c < NUM_CH; c = c + 1)
      if (m[c]) sum_bound = sum_bound + product_bound(32'(pk[SAMPLE_WIDTH*c +: SAMPLE_WIDTH]));
  endfunction
  localparam integer WORD_MAX = (1 << (SAMPLE_WIDTH - 1)) - 1;
  function automatic integer peaks_fit(input [NUM_CH*SAMPLE_WIDTH-1:0] pk, input [NUM_CH-1:0] m);
    integer c;
    peaks_fit = 1;
    for (c = 0; c < NUM_CH; c = c + 1)
      if (m[c] && (32'(pk[SAMPLE_WIDTH*c +: SAMPLE_WIDTH]) > WORD_MAX || product_bound(32'(pk[SAMPLE_WIDTH*c +: SAMPLE_WIDTH])) > WORD_MAX))
        peaks_fit = 0;
  endfunction
  generate if (peaks_fit(PEAK, USED) == 0 || sum_bound(PEAK, SUM_A) > WORD_MAX || sum_bound(PEAK, SUM_B) > WORD_MAX) begin : g_bad_peak
    pc9821_audio_volume_peak_products_or_sums_exceed_the_word bad_peak ();
  end endgenerate
  /* verilator lint_off PROCASSINIT */
  reg [3:0] ch = 4'd0;

  localparam integer IW = SAMPLE_WIDTH + 4;
  // Signed bits for |sum| <= b, at most IW.
  function automatic integer acc_width(input integer b);
    integer w;
    begin
      w = 1;
      while (w < IW && ((1 << (w - 1)) - 1) < b) w = w + 1;
      acc_width = w;
    end
  endfunction
  wire [NUM_CH*IW-1:0] frame_sum;
  genvar gc;
  generate for (gc = 0; gc < NUM_CH; gc = gc + 1) begin : g_frame
    if (USED[gc] && ONCE[gc]) begin : g_once
      assign frame_sum[IW*gc +: IW] = IW'($signed(samples_in[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH]));
    end else if (USED[gc]) begin : g_used
      // A frame sums NUM_CH words of at most PEAK.
      localparam integer AW = acc_width(NUM_CH * int'(PEAK[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH]));
      reg signed [AW-1:0] acc = '0;
      /* verilator lint_off UNUSEDSIGNAL */   // a word within PEAK repeats its sign above AW bits
      wire signed [SAMPLE_WIDTH-1:0] s = samples_in[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH];
      /* verilator lint_on UNUSEDSIGNAL */
      always @(posedge clk)
        acc <= ((ch == 4'(gc)) ? {AW{1'b0}} : acc) + AW'(s);
      assign frame_sum[IW*gc +: IW] = IW'(acc);
    end else begin : g_unused
      assign frame_sum[IW*gc +: IW] = '0;
    end
  end endgenerate

  reg [4:0] volume_5bit;
  reg signed [IW-1:0] sample_sel;
  reg once_sel;
  integer ci;
  always @* begin
    volume_5bit = 5'd0;
    sample_sel  = '0;
    once_sel    = 1'b0;
    for (ci = 0; ci < NUM_CH; ci = ci + 1)
      if (USED[ci] && (ch == 4'(ci))) begin
        volume_5bit = volumes_in[5*ci +: 5];
        sample_sel  = frame_sum[IW*ci +: IW];
        once_sel    = ONCE[ci];
      end
  end

  reg signed [IW-1:0] sample = '0;
  reg         gain_valid = 1'b0;
  /* verilator lint_on PROCASSINIT */

  // No power-up value on gain_q: it makes Quartus drop the M10K ROM for LUTs (Info 276007).
  localparam integer GW = 21;
  (* ramstyle = "M10K" *) reg [GW-1:0] gain_mem [0:63];
  reg  [GW-1:0] gain_q;
  wire [GW-1:0] gain = gain_valid ? gain_q : {GW{1'b0}};
  integer gi;
  reg [16:0] g1;
  initial begin
    for (gi = 0; gi < 32; gi = gi + 1) begin
      g1 = (gi == 31) ? 17'(FRAME_UNITY) : 17'(({1'b0, gain_lut[gi*16 +: 16]} * (1 << (GAIN_SHIFT - 16)) + NUM_CH / 2) / NUM_CH);
      gain_mem[gi]      = GW'(g1);
      gain_mem[32 + gi] = GW'(g1) * GW'(NUM_CH);
    end
  end
  always @(posedge clk) begin
    gain_q     <= gain_mem[{once_sel, volume_5bit}];
    gain_valid <= 1'b1;
    sample     <= sample_sel;
  end

  /* verilator lint_off UNUSEDSIGNAL */
  wire [1:0] out_shift = (out_level == 2'd3) ? 2'd2 : out_level;
  wire signed [IW+17:0] gain_product = $signed({1'b0, gain}) * sample + ((IW+18)'(1 << (GAIN_SHIFT - 1)) << out_shift);
  /* verilator lint_on UNUSEDSIGNAL */

  localparam [NUM_CH-1:0] HOLD = USED & ~(SUM_A | SUM_B);
  wire [SAMPLE_WIDTH-1:0] product = (out_shift == 2'd0) ? gain_product[GAIN_SHIFT +: SAMPLE_WIDTH] :
                                    (out_shift == 2'd1) ? gain_product[GAIN_SHIFT + 1 +: SAMPLE_WIDTH] :
                                                          gain_product[GAIN_SHIFT + 2 +: SAMPLE_WIDTH];
  reg in_a, in_b;
  integer sc;
  always @* begin
    in_a = 1'b0;
    in_b = 1'b0;
    for (sc = 0; sc < NUM_CH; sc = sc + 1)
      if (ch == 4'((sc + 1) % NUM_CH)) begin
        in_a = SUM_A[sc];
        in_b = SUM_B[sc];
      end
  end

  reg [NUM_CH*SAMPLE_WIDTH-1:0] out_q;
  assign samples_out = out_q;
  integer oc;
  always @(posedge clk) begin
    for (oc = 0; oc < NUM_CH; oc = oc + 1)
      if (HOLD[oc] && (ch == 4'((oc + 1) % NUM_CH)))
        out_q[SAMPLE_WIDTH*oc +: SAMPLE_WIDTH] <= product;
    sum_a             <= ((ch == 4'd1) ? {SAMPLE_WIDTH{1'b0}} : sum_a) + (in_a ? product : {SAMPLE_WIDTH{1'b0}});
    sum_b             <= ((ch == 4'd1) ? {SAMPLE_WIDTH{1'b0}} : sum_b) + (in_b ? product : {SAMPLE_WIDTH{1'b0}});
    valid             <= (ch == 0);
    ch                <= (ch == CH_LAST) ? 4'd0 : ch + 4'd1;
  end

  // synthesis translate_off
  generate for (gc = 0; gc < NUM_CH; gc = gc + 1) begin : g_peak_chk
    if (USED[gc]) begin : g_chk
      wire signed [SAMPLE_WIDTH-1:0] w = samples_in[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH];
      localparam integer P = int'(PEAK[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH]);
      always @(posedge clk)
        if (int'(w) > P || int'(w) < -P)
          $fatal(1, "pc9821_audio_volume: channel %0d's word %0d is outside its PEAK %0d", gc, w, P);
    end
  end endgenerate
  // A ONCE channel changes at most once in NUM_CH cycles.
  generate for (gc = 0; gc < NUM_CH; gc = gc + 1) begin : g_once_chk
    if (USED[gc] && ONCE[gc]) begin : g_chk
      /* verilator lint_off PROCASSINIT */
      reg [SAMPLE_WIDTH-1:0] prev = '0;
      integer since = NUM_CH;
      /* verilator lint_on PROCASSINIT */
      always @(posedge clk) begin
        if (samples_in[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH] !== prev) begin
          if (since < NUM_CH)
            $fatal(1, "pc9821_audio_volume: channel %0d's word changed twice in one frame", gc);
          since <= 1;
        end else if (since < NUM_CH)
          since <= since + 1;
        prev <= samples_in[SAMPLE_WIDTH*gc +: SAMPLE_WIDTH];
      end
    end
  end endgenerate
  // synthesis translate_on

  /* verilator lint_off PROCASSINIT */
  initial begin
    out_q = '0;
    sum_a = '0;
    sum_b = '0;
    valid = 1'b0;
  end
/* verilator lint_on PROCASSINIT */

endmodule

`default_nettype wire
