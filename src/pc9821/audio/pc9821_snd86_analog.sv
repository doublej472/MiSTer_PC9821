// The PC-9801-86's analog output: a low-pass on the PCM, the 0xA466 attenuators, the unclamped sum with the YM2608,
// and the line-out low-pass, at 7.9872 MHz / 16 (499.2 kHz). The response is the Xe10's line out
// (docs/probes/XAUD-XE10-decode.txt HF); tools/gen/gen_snd86_filter.py holds the fit and writes the coefficients.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; resetless — internal divider, pipeline,
//      outputs, and filter state RAM (`sram`) power up to `0`, and attenuation easing states
//      initialize to 0 dB (`att = 4'h0`). No parameters.
//   2. Handshake: `cen` is an active-high 1-cycle clock enable (nominally 7.9872 MHz), divided
//      internally by 16 (`cdiv == 15`) into a 499.2 kHz processing strobe (`stb_n`, followed 1
//      `clk` later by `stb`). Consecutive `stb_n` pulses must be spaced by `>= 29` `clk` cycles
//      (1 `stb` cycle + 1 launch cycle + 24 pipeline steps + 3 pipeline flush cycles until `p_v`
//      clears; checked by sim-only `$fatal`). No backpressure.
//   3. Latency / mode asymmetry:
//      - 1-cycle sampling skew between `stb_n` and `stb`: `pcm_phase`, `opna_l`, `opna_r`,
//        `opna_att`, and `pcm_att` are sampled on `stb_n`; `pcm_a_l/r` and `pcm_b_l/r` are
//        sampled 1 `clk` cycle later on `stb`. Attenuation changes ease exponentially toward
//        their target gain (~1.026 ms time constant at 499.2 kHz, matching ~1 ms measured in
//        `docs/probes/XUNI-XE10-decode.txt`).
//      - `out_l` and `out_r` update simultaneously at the 499.2 kHz cadence (25 `clk` cycles after
//        `stb_n`, when step 19 `D_C` completes `p_v` at `t=24`) and hold steady until the next
//        round completes.
//   4. Packing / valid ranges:
//      - `pcm_a_l/r`, `pcm_b_l/r`: signed 18-bit FOH interval endpoints (`|word| <= PCM_PEAK =
//        98304`, checked by sim-only `$fatal`).
//      - `pcm_phase[11:0]`: unsigned Q12 fractional FOH position in `[0, 4095] / 4096`.
//      - `opna_l`, `opna_r`: signed 20-bit unclamped YM2608 mix (`|word| <= OPNA_PEAK = 65536`,
//        checked by sim-only `$fatal`).
//      - `opna_att[3:0]`, `pcm_att[3:0]`: unsigned 4-bit attenuation codes (`4'h0` = 0 dB /
//        reference gain .. `4'hE` = -64 dB, `4'hF` = -88 dB sub-LSB floor, not exact zero).
//        `pcm_gain` implements the two-board mean `0xA466` select-`101` law scaled to the
//        measured +15.31 dB PCM:FM balance at `0xA0` (`docs/probes/PCMVOL-steps-XE10.txt`,
//        `docs/probes/PCMVOL-steps-XE10-board2.txt`, `docs/probes/SNDTEST-balance-XE10-PCM.txt`,
//        `docs/probes/core/SNDTEST-CORE-r6-c3ef0e7b-s5.TXT`); `opna_gain` implements the
//        select-`000` FM/SSG attenuation law with unit gain at `4'h0`
//        (`docs/probes/PCMVOL2-steps-XE10-B1.txt`, `docs/probes/PCMVOL2-steps-XE10-B2.txt`).
//      - `out_l`, `out_r`: signed 20-bit unclamped line-out stereo sum (`|out| <= 163840`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_snd86_analog (
    input  wire               clk,
    input  wire               cen,       // active-high 7.9872 MHz clock enable (divided /16 -> 499.2 kHz)
    input  wire signed [17:0] pcm_a_l,   // FOH interval start sample, left  (sampled on stb = stb_n + 1)
    input  wire signed [17:0] pcm_a_r,   // FOH interval start sample, right (sampled on stb = stb_n + 1)
    input  wire signed [17:0] pcm_b_l,   // FOH interval end sample, left    (sampled on stb = stb_n + 1)
    input  wire signed [17:0] pcm_b_r,   // FOH interval end sample, right   (sampled on stb = stb_n + 1)
    input  wire        [11:0] pcm_phase, // unsigned Q12 FOH fraction 0..4095/4096 (sampled on stb_n)
    input  wire signed [19:0] opna_l,    // signed 20-bit unclamped YM2608 mix, left  (sampled on stb_n)
    input  wire signed [19:0] opna_r,    // signed 20-bit unclamped YM2608 mix, right (sampled on stb_n)
    input  wire        [3:0]  opna_att,  // 4-bit YM2608 attenuation code 0..15 (sampled on stb_n)
    input  wire        [3:0]  pcm_att,   // 4-bit PCM attenuation code 0..15    (sampled on stb_n)
    output wire signed [19:0] out_l,
    output wire signed [19:0] out_r
);
  // BEGIN gen_snd86_filter.py iir
  // y = G * (x0 + x1) / 2 - A1 * y1 (E), y = G * (x0 + 2 x1 + x2) / 4 - A1 * y1 - A2 * y2 (C), Q16.
  localparam signed [17:0] E_G = 18'sd14392;
  localparam signed [17:0] E_A1 = -18'sd51144;
  localparam signed [17:0] C_G = 18'sd3258;
  localparam signed [17:0] C_A1 = -18'sd109845;
  localparam signed [17:0] C_A2 = 18'sd47567;
  // END gen_snd86_filter.py iir
  // Accepted input peak range (checked in simulation).
  localparam integer OPNA_PEAK = 65536;
  localparam integer PCM_PEAK  = 98304;
  localparam integer F = 8;   // fraction bits of the filter states
  localparam integer GAIN_SHIFT = 17;
  // An attenuation change eases in with a time constant near 1 ms (docs/probes/XUNI-XE10-decode.txt "Line out",
  // VSTEP): 2^-GAIN_EASE of the way per strobe, 1.026 ms.
  localparam integer GAIN_EASE = 9;

  // In 2^-17, per 0xA466 attenuation (select 101): the mean of two boards (docs/probes/PCMVOL-steps-XE10.txt,
  // PCMVOL-steps-XE10-board2.txt), times the PCM:FM level at A0, +15.31 dB on the Xe10
  // (docs/probes/SNDTEST-balance-XE10-PCM.txt) against +18.08 dB here at unit gain (docs/probes/core/README.md,
  // SNDTEST-CORE-r6-c3ef0e7b-s5).
  function automatic [16:0] pcm_gain(input [3:0] att);
    case (att)
      4'h0:    pcm_gain = 17'd95232;  //    0.000 dB
      4'h1:    pcm_gain = 17'd85730;  //   -0.913 dB
      4'h2:    pcm_gain = 17'd75090;  //   -2.064 dB
      4'h3:    pcm_gain = 17'd63648;  //   -3.500 dB
      4'h4:    pcm_gain = 17'd51854;  //   -5.280 dB
      4'h5:    pcm_gain = 17'd40736;  //   -7.376 dB
      4'h6:    pcm_gain = 17'd31098;  //   -9.721 dB
      4'h7:    pcm_gain = 17'd23064;  //  -12.317 dB
      4'h8:    pcm_gain = 17'd16483;  //  -15.235 dB
      4'h9:    pcm_gain = 17'd11570;  //  -18.309 dB
      4'hA:    pcm_gain = 17'd8059;   //  -21.450 dB
      4'hB:    pcm_gain = 17'd5549;   //  -24.691 dB
      4'hC:    pcm_gain = 17'd3759;   //  -28.075 dB
      4'hD:    pcm_gain = 17'd1440;   //  -36.407 dB
      4'hE:    pcm_gain = 17'd60;     // -64.013 dB (measured -63.942)
      default: pcm_gain = 17'd4;      // -87.534 dB (measured -88.653)
    endcase
  endfunction

  // In 2^-17, per select-000 attenuation: the PCM's steps (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt), unit gain
  // at 0.
  function automatic [17:0] opna_gain(input [3:0] att);
    case (att)
      4'h0:    opna_gain = 18'd131072;
      4'h1:    opna_gain = 18'd117994;
      4'h2:    opna_gain = 18'd103350;
      4'h3:    opna_gain = 18'd87601;
      4'h4:    opna_gain = 18'd71369;
      4'h5:    opna_gain = 18'd56067;
      4'h6:    opna_gain = 18'd42802;
      4'h7:    opna_gain = 18'd31744;
      4'h8:    opna_gain = 18'd22686;
      4'h9:    opna_gain = 18'd15924;
      4'hA:    opna_gain = 18'd11092;
      4'hB:    opna_gain = 18'd7638;
      4'hC:    opna_gain = 18'd5173;
      4'hD:    opna_gain = 18'd1982;
      4'hE:    opna_gain = 18'd83;     // -63.969 dB
      default: opna_gain = 18'd5;      // -88.371 dB
    endcase
  endfunction
  /* verilator lint_off PROCASSINIT */
  reg  [3:0] cdiv = 4'd0;
  reg        stb = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire       stb_n = cen && (cdiv == 4'd15);
  always @(posedge clk) begin
    if (cen) cdiv <= cdiv + 4'd1;
    stb <= stb_n;
  end

  // sram holds, per channel: the hold's last outputs (0, 1), the line-out stage's inputs (2, 3) and outputs (4, 5),
  // the post-filter's output (6). The strobe's parity q picks the newer of a pair.
  /* verilator lint_off PROCASSINIT */
  reg signed [17:0] ha_l = 0, ha_r = 0;
  reg signed [18:0] hd_l = 0, hd_r = 0;
  reg        [11:0] hmu = 0;
  reg signed [19:0] s0_l = 0, s0_r = 0;
  // One easing step serves both gains, the YM2608's at stb_n and the PCM's at stb, rotating through the pair: ga
  // and gb hold the YM2608 and the PCM gain outside the stb cycle.
  reg        [17+GAIN_EASE:0] ga = 27'(opna_gain(4'd0)) << GAIN_EASE;
  reg        [17+GAIN_EASE:0] gb = 27'(pcm_gain(4'd0)) << GAIN_EASE;
  reg        [3:0]  pcm_att_q = 4'd0;
  reg signed [19:0] yc_l_q = 0;
  reg               q = 1'b0;
  reg        [4:0]  step = 5'd31;
  reg signed [17:0] pcm_l_q = 0, pcm_r_q = 0;
  reg signed [19:0] out_l_q = 0, out_r_q = 0;
  /* verilator lint_on PROCASSINIT */
  (* ramstyle = "M10K" *) reg signed [26:0] sram [0:15];
  integer si;
  initial for (si = 0; si < 16; si = si + 1) sram[si] = 27'sd0;

  // Steps 0-3: the join (YM2608 x gain000, PCM x gain101, left then right). Then ten per channel: 0 hold, 1-5
  // line-out (x0, x1, x2, y1, y2), 6 store x0, 7-9 post-filter (x0, x1, y1).
  localparam [2:0] D_HOLD = 3'd0, D_E = 3'd1, D_C = 3'd2, D_ST = 3'd3, D_J0 = 3'd4, D_J1 = 3'd5;
  localparam [1:0] S_S0 = 2'd1, S_HD = 2'd2, S_PCM = 2'd3;   // 0: sram
  typedef struct packed {
    logic       c;
    logic [1:0] src;
    logic [2:0] dst;
    logic [2:0] slot;
    logic       op_first;
    logic       op_last;
  } op_t;
  function automatic op_t dec(input [4:0] s, input qq);
    logic [4:0] w;
    logic [3:0] u;
    dec = '0;
    if (s < 5'd4) begin
      dec.c = s[1];
      dec.op_first = 1;
      dec.op_last  = 1;
      if (!s[0]) begin dec.src = S_S0;  dec.dst = D_J0; end
      else       begin dec.src = S_PCM; dec.dst = D_J1; end
    end else begin
      w = s - 5'd4;
      dec.c = (w >= 5'd10);
      u = 4'(dec.c ? w - 5'd10 : w);
      case (u)
        4'd0: begin dec.src = S_HD; dec.op_first = 1; dec.op_last = 1; dec.slot = {2'd0, qq}; dec.dst = D_HOLD; end
        4'd1: begin dec.src = S_S0; dec.op_first = 1; dec.dst = D_C; end
        4'd2: begin dec.slot = {2'd1, !qq}; dec.dst = D_C; end
        4'd3: begin dec.slot = {2'd1, qq};  dec.dst = D_C; end
        4'd4: begin dec.slot = {2'd2, !qq}; dec.dst = D_C; end
        4'd5: begin dec.slot = {2'd2, qq};  dec.op_last = 1; dec.dst = D_C; end
        4'd6: begin dec.slot = {2'd1, qq};  dec.op_last = 1; dec.dst = D_ST; end
        4'd7: begin dec.slot = {2'd0, qq};  dec.op_first = 1; dec.dst = D_E; end
        4'd8: begin dec.slot = {2'd0, !qq}; dec.dst = D_E; end
        default: begin dec.slot = 3'd6; dec.op_last = 1; dec.dst = D_E; end
      endcase
    end
  endfunction
  function automatic signed [26:0] coef(input [4:0] s, input [17:0] og, input [16:0] pg,
                                        input [11:0] mu);
    logic [4:0] w;
    logic [3:0] u;
    coef = 27'sd0;
    if (s < 5'd4)
      coef = s[0] ? $signed({10'd0, pg}) : $signed({9'd0, og});
    else begin
      w = s - 5'd4;
      u = 4'((w >= 5'd10) ? w - 5'd10 : w);
      case (u)
        4'd0:    coef = $signed({11'd0, mu, 4'd0});
        4'd1, 4'd3: coef = 27'(C_G) <<< (F - 2);
        4'd2:    coef = 27'(C_G) <<< (F - 1);
        4'd4:    coef = 27'(-C_A1);
        4'd5:    coef = 27'(-C_A2);
        4'd6:    coef = 27'sd0;
        4'd7, 4'd8: coef = 27'(E_G) <<< (F - 1);
        default: coef = 27'(-E_A1);
      endcase
    end
  endfunction
  wire issue = (step <= 5'd23);
  /* verilator lint_off UNUSEDSIGNAL */
  op_t i_op;
  assign i_op = dec(step, q);

  /* verilator lint_off PROCASSINIT */
  reg signed [26:0] rd = 0;
  reg        [4:0]  r_step = 0, m_step = 0, p_step = 0;
  reg               r_v = 0, m_v = 0, p_v = 0;
  reg signed [26:0] m_a = 0;
  reg signed [26:0] m_b = 0;
  reg               m_first = 0, m_rnd = 0;
  reg signed [47:0] acc = 0;
  reg signed [19:0] j0 = 0;
  /* verilator lint_on PROCASSINIT */
  op_t r_op, p_op;
  /* verilator lint_on UNUSEDSIGNAL */
  assign r_op = dec(r_step, q);
  assign p_op = dec(p_step, q);
  wire signed [26:0] r_a = (r_op.src == S_S0)  ? 27'(r_op.c ? s0_r : s0_l) :
                           (r_op.src == S_HD)  ? 27'(r_op.c ? hd_r : hd_l) :
                           (r_op.src == S_PCM) ? 27'(r_op.c ? pcm_r_q : pcm_l_q) : rd;
  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [53:0] prod = m_a * m_b;
  /* verilator lint_on UNUSEDSIGNAL */
  always @(posedge clk) begin
    step   <= stb ? 5'd0 : (issue ? step + 5'd1 : step);
    rd     <= sram[{i_op.c, i_op.slot}];
    r_v    <= issue;
    r_step <= step;
    m_v    <= r_v;
    m_step <= r_step;
    m_a    <= r_a;
    m_b    <= coef(r_step, ga[17+GAIN_EASE:GAIN_EASE], gb[16+GAIN_EASE:GAIN_EASE], hmu);
    m_first <= r_op.op_first;
    m_rnd  <= r_op.dst != D_J0 && r_op.dst != D_J1;
    acc    <= (m_first ? (m_rnd ? 48'sd32768 : 48'sd0) : acc) + prod[47:0];
    p_v    <= m_v;
    p_step <= m_step;
  end

  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [47:0] r16 = acc >>> 16;
  wire signed [25:0] ye_n  = r16[25:0];
  wire signed [26:0] yc_n  = r16[26:0];
  wire signed [17:0] foh_n = 18'((p_op.c ? ha_r : ha_l) + 18'(r16));
  wire signed [26:0] yc_rd = (yc_n + 27'sd128) >>> F;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        [3:0] e_att = stb ? pcm_att_q : opna_att;
  wire       [17:0] e_t = stb ? {1'b0, pcm_gain(e_att)} : opna_gain(e_att);
  wire signed [18+GAIN_EASE:0] e_d = $signed({1'b0, e_t, {GAIN_EASE{1'b0}}}) - $signed({1'b0, ga});
  wire signed [18:0] e_s = 19'(e_d >>> GAIN_EASE);
  wire [17+GAIN_EASE:0] e_n = (e_s == 19'sd0 || e_s == -19'sd1) ? {e_t, {GAIN_EASE{1'b0}}}
                                                                : 27'($signed({1'b0, ga}) + 28'(e_s));
  wire signed [19:0] fl_n  = acc[GAIN_SHIFT +: 20];
  wire signed [26:0] wd = (p_op.dst == D_HOLD) ? 27'(foh_n) :
                          (p_op.dst == D_E)    ? 27'(ye_n)  :
                          (p_op.dst == D_C)    ? yc_n       : 27'(p_op.c ? s0_r : s0_l);

  always @(posedge clk) begin
    if (stb_n) begin
      hmu    <= pcm_phase;
      s0_l   <= opna_l;
      s0_r   <= opna_r;
      pcm_att_q <= pcm_att;
    end
    if (stb_n || stb) begin
      ga <= gb;
      gb <= e_n;
    end
    if (stb) begin
      ha_l <= pcm_a_l;
      ha_r <= pcm_a_r;
      hd_l <= 19'(pcm_b_l) - 19'(pcm_a_l);
      hd_r <= 19'(pcm_b_r) - 19'(pcm_a_r);
      q    <= !q;
    end
    if (p_v && p_op.op_last && p_op.dst != D_J0 && p_op.dst != D_J1) sram[{p_op.c, p_op.slot}] <= wd;
    if (p_v && p_op.dst == D_J0) j0 <= fl_n;
    if (p_v && p_op.dst == D_J1) begin
      if (p_op.c) s0_r <= j0 + fl_n;
      else        s0_l <= j0 + fl_n;
    end
    if (p_v && p_op.op_last && p_op.dst == D_E) begin
      if (p_op.c) pcm_r_q <= yc_rd[17:0];
      else        pcm_l_q <= yc_rd[17:0];
    end
    if (p_v && p_op.op_last && p_op.dst == D_C) begin
      if (p_op.c) begin
        out_r_q <= yc_rd[19:0];
        out_l_q <= yc_l_q;
      end else
        yc_l_q <= yc_rd[19:0];
    end
  end
  assign out_l = out_l_q;
  assign out_r = out_r_q;

  // For the benches.
  /* verilator lint_off UNUSEDSIGNAL */
  wire [16:0] pcm_g_n = pcm_gain(pcm_att);
  /* verilator lint_on UNUSEDSIGNAL */

  // synthesis translate_off
  function automatic bit out_of(input signed [19:0] w, input integer p);
    out_of = int'(w) > p || int'(w) < -p;
  endfunction
  // R8: a strobe never finds the previous round in flight.
  always @(posedge clk) begin
    if (stb_n && (issue || r_v || m_v || p_v))
      $fatal(1, "pc9821_snd86_analog: strobe with the previous round in flight");
    if (stb_n && (out_of(opna_l, OPNA_PEAK) || out_of(opna_r, OPNA_PEAK)))
      $fatal(1, "pc9821_snd86_analog: YM2608 word %0d/%0d outside OPNA_PEAK", opna_l, opna_r);
    if (stb && (out_of(20'(pcm_a_l), PCM_PEAK) || out_of(20'(pcm_a_r), PCM_PEAK) ||
                out_of(20'(pcm_b_l), PCM_PEAK) || out_of(20'(pcm_b_r), PCM_PEAK)))
      $fatal(1, "pc9821_snd86_analog: DAC words %0d %0d %0d %0d outside PCM_PEAK", pcm_a_l, pcm_a_r, pcm_b_l, pcm_b_r);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
