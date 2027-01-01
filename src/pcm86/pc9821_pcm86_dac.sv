// The PC-9801-86's PCM DAC: an 8x oversampling interpolator, as the board's YM3433B ahead of two PCM61P DACs (MAME
// src/devices/bus/pc98_cbus/pc9801_86.cpp:104 `// 2x Burr-Brown pcm61p`). The image levels it meets are in
// docs/probes/XAUD-XE10-decode.txt HF P4S10-P7S10 and docs/probes/XAUD-XE10-HF-wide.txt. It outputs the pair
// (y[m-2], y[m-1]) for downstream first-order hold reconstruction.
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; resetless — all internal registers,
//      delay RAM, and coefficient ROM power up to `0`. No parameters.
//   2. Handshake: `sub_phase` changes drive interpolation without backpressure. After initial
//      phase alignment on the first transition, `sub_phase` must step monotonically `+1 mod 8`
//      with `>= 105` `clk` cycles of dwell per branch (`start` registers 1 cycle after `tick` and
//      the 48-tap serial FIR completes `out_r_q` on edge `T+104`, visible on `T+105`, requiring
//      `clk >= 37.1 MHz` at 352.8 kHz = 8 * 44.1 kHz to avoid L/R skew); a phase reset directly
//      to `3'd0` is permitted provided consecutive steps do not overrun the FIR queue. Step and
//      dwell violations trigger sim-only `$fatal`.
//   3. Latency / mode asymmetry: `pcm_in_l`/`pcm_in_r` are captured on the `clk` cycle where
//      `sub_phase` transitions to `3'd0` (written into the 48-tap history on the next edge). On
//      every `sub_phase` transition (`tick`), `prev_l/r <= curr_l/r` and `curr_l/r <= y_l/r`
//      (the completed FIR result from the previous branch), then a new 105-cycle serial FIR
//      completion window starts for the new branch (`start` registers 1 cycle after `tick` and
//      `y_l`/`y_r` are both settled by `T+105`).
//   4. Packing / valid ranges: `pcm_in_l`/`pcm_in_r` are signed 16-bit two's-complement samples
//      `[-32768, +32767]`; `sub_phase[2:0]` is the unsigned 8x polyphase branch index `0..7`;
//      `prev_l/r` and `curr_l/r` are signed 18-bit interpolated outputs (peak magnitude stays
//      within `+-98304`, well inside signed 18-bit `[-131072, +131071]`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pcm86_dac (
    input  wire               clk,
    input  wire signed [15:0] pcm_in_l,  // signed 16-bit PCM input sample, left
    input  wire signed [15:0] pcm_in_r,  // signed 16-bit PCM input sample, right
    input  wire        [2:0]  sub_phase, // 8x polyphase branch index 0..7
    output wire signed [17:0] prev_l,    // previous 8x interpolated sample y[m-2], left  (FOH interval start)
    output wire signed [17:0] prev_r,    // previous 8x interpolated sample y[m-2], right (FOH interval start)
    output wire signed [17:0] curr_l,    // latest   8x interpolated sample y[m-1], left  (FOH interval end)
    output wire signed [17:0] curr_r     // latest   8x interpolated sample y[m-1], right (FOH interval end)
);
  // BEGIN gen_snd86_filter.py interpolator
  // Branch j of output m = 8n + j: sum over k of PROTO[8k + j] * x[n - k], in units of 2^-16.
  localparam [18*384-1:0] PROTO = {
      18'sh00000, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff,
      18'sh3fffe, 18'sh3fffe, 18'sh3ffff, 18'sh00000, 18'sh00001, 18'sh00002, 18'sh00003, 18'sh00004, 18'sh00005, 18'sh00004,
      18'sh00003, 18'sh00001, 18'sh3ffff, 18'sh3fffc, 18'sh3fff9, 18'sh3fff7, 18'sh3fff6, 18'sh3fff7, 18'sh3fff9, 18'sh3fffd,
      18'sh00003, 18'sh00008, 18'sh0000e, 18'sh00011, 18'sh00013, 18'sh00011, 18'sh0000c, 18'sh00005, 18'sh3fffb, 18'sh3fff1,
      18'sh3ffe8, 18'sh3ffe1, 18'sh3ffdf, 18'sh3ffe2, 18'sh3ffeb, 18'sh3fff8, 18'sh00008, 18'sh0001a, 18'sh00029, 18'sh00033,
      18'sh00036, 18'sh00030, 18'sh00022, 18'sh0000d, 18'sh3fff3, 18'sh3ffd8, 18'sh3ffc0, 18'sh3ffb0, 18'sh3ffac, 18'sh3ffb5,
      18'sh3ffcb, 18'sh3ffec, 18'sh00015, 18'sh0003d, 18'sh00061, 18'sh00078, 18'sh0007e, 18'sh00070, 18'sh0004e, 18'sh0001d,
      18'sh3ffe2, 18'sh3ffa6, 18'sh3ff73, 18'sh3ff51, 18'sh3ff49, 18'sh3ff5e, 18'sh3ff8f, 18'sh3ffd7, 18'sh0002b, 18'sh00081,
      18'sh000c9, 18'sh000f7, 18'sh00102, 18'sh000e4, 18'sh0009f, 18'sh0003a, 18'sh3ffc4, 18'sh3ff4d, 18'sh3fee9, 18'sh3feaa,
      18'sh3fe9c, 18'sh3fec6, 18'sh3ff26, 18'sh3ffb1, 18'sh00053, 18'sh000f4, 18'sh0017b, 18'sh001d0, 18'sh001e1, 18'sh001a7,
      18'sh00125, 18'sh0006b, 18'sh3ff91, 18'sh3feb9, 18'sh3fe06, 18'sh3fd95, 18'sh3fd7f, 18'sh3fdce, 18'sh3fe7b, 18'sh3ff73,
      18'sh00092, 18'sh001af, 18'sh0029b, 18'sh0032d, 18'sh00349, 18'sh002e1, 18'sh001fd, 18'sh000b9, 18'sh3ff41, 18'sh3fdce,
      18'sh3fc9c, 18'sh3fbde, 18'sh3fbbc, 18'sh3fc44, 18'sh3fd6c, 18'sh3ff11, 18'sh000f7, 18'sh002d6, 18'sh00461, 18'sh00555,
      18'sh00580, 18'sh004d0, 18'sh00351, 18'sh00134, 18'sh3fec2, 18'sh3fc5b, 18'sh3fa5f, 18'sh3f927, 18'sh3f8ef, 18'sh3f9d2,
      18'sh3fbbd, 18'sh3fe75, 18'sh00198, 18'sh004ae, 18'sh0073b, 18'sh008cd, 18'sh00916, 18'sh007f4, 18'sh0057c, 18'sh001fd,
      18'sh3fdf2, 18'sh3f9f5, 18'sh3f6a8, 18'sh3f49c, 18'sh3f439, 18'sh3f5ad, 18'sh3f8de, 18'sh3fd68, 18'sh002af, 18'sh007e9,
      18'sh00c44, 18'sh00eff, 18'sh00f8d, 18'sh00dad, 18'sh0097c, 18'sh00376, 18'sh3fc67, 18'sh3f558, 18'sh3ef65, 18'sh3eb96,
      18'sh3eab5, 18'sh3ed26, 18'sh3f2d5, 18'sh3fb29, 18'sh00513, 18'sh00f2e, 18'sh017e5, 18'sh01db5, 18'sh01f60, 18'sh01c29,
      18'sh013f9, 18'sh00778, 18'sh3f805, 18'sh3e7a0, 18'sh3d8b0, 18'sh3cdc4, 18'sh3c93f, 18'sh3cd08, 18'sh3da46, 18'sh3f12a,
      18'sh010d9, 18'sh03773, 18'sh06235, 18'sh08dc0, 18'sh0b66e, 18'sh0d8a8, 18'sh0f165, 18'sh0fe56, 18'sh0fe56, 18'sh0f165,
      18'sh0d8a8, 18'sh0b66e, 18'sh08dc0, 18'sh06235, 18'sh03773, 18'sh010d9, 18'sh3f12a, 18'sh3da46, 18'sh3cd08, 18'sh3c93f,
      18'sh3cdc4, 18'sh3d8b0, 18'sh3e7a0, 18'sh3f805, 18'sh00778, 18'sh013f9, 18'sh01c29, 18'sh01f60, 18'sh01db5, 18'sh017e5,
      18'sh00f2e, 18'sh00513, 18'sh3fb29, 18'sh3f2d5, 18'sh3ed26, 18'sh3eab5, 18'sh3eb96, 18'sh3ef65, 18'sh3f558, 18'sh3fc67,
      18'sh00376, 18'sh0097c, 18'sh00dad, 18'sh00f8d, 18'sh00eff, 18'sh00c44, 18'sh007e9, 18'sh002af, 18'sh3fd68, 18'sh3f8de,
      18'sh3f5ad, 18'sh3f439, 18'sh3f49c, 18'sh3f6a8, 18'sh3f9f5, 18'sh3fdf2, 18'sh001fd, 18'sh0057c, 18'sh007f4, 18'sh00916,
      18'sh008cd, 18'sh0073b, 18'sh004ae, 18'sh00198, 18'sh3fe75, 18'sh3fbbd, 18'sh3f9d2, 18'sh3f8ef, 18'sh3f927, 18'sh3fa5f,
      18'sh3fc5b, 18'sh3fec2, 18'sh00134, 18'sh00351, 18'sh004d0, 18'sh00580, 18'sh00555, 18'sh00461, 18'sh002d6, 18'sh000f7,
      18'sh3ff11, 18'sh3fd6c, 18'sh3fc44, 18'sh3fbbc, 18'sh3fbde, 18'sh3fc9c, 18'sh3fdce, 18'sh3ff41, 18'sh000b9, 18'sh001fd,
      18'sh002e1, 18'sh00349, 18'sh0032d, 18'sh0029b, 18'sh001af, 18'sh00092, 18'sh3ff73, 18'sh3fe7b, 18'sh3fdce, 18'sh3fd7f,
      18'sh3fd95, 18'sh3fe06, 18'sh3feb9, 18'sh3ff91, 18'sh0006b, 18'sh00125, 18'sh001a7, 18'sh001e1, 18'sh001d0, 18'sh0017b,
      18'sh000f4, 18'sh00053, 18'sh3ffb1, 18'sh3ff26, 18'sh3fec6, 18'sh3fe9c, 18'sh3feaa, 18'sh3fee9, 18'sh3ff4d, 18'sh3ffc4,
      18'sh0003a, 18'sh0009f, 18'sh000e4, 18'sh00102, 18'sh000f7, 18'sh000c9, 18'sh00081, 18'sh0002b, 18'sh3ffd7, 18'sh3ff8f,
      18'sh3ff5e, 18'sh3ff49, 18'sh3ff51, 18'sh3ff73, 18'sh3ffa6, 18'sh3ffe2, 18'sh0001d, 18'sh0004e, 18'sh00070, 18'sh0007e,
      18'sh00078, 18'sh00061, 18'sh0003d, 18'sh00015, 18'sh3ffec, 18'sh3ffcb, 18'sh3ffb5, 18'sh3ffac, 18'sh3ffb0, 18'sh3ffc0,
      18'sh3ffd8, 18'sh3fff3, 18'sh0000d, 18'sh00022, 18'sh00030, 18'sh00036, 18'sh00033, 18'sh00029, 18'sh0001a, 18'sh00008,
      18'sh3fff8, 18'sh3ffeb, 18'sh3ffe2, 18'sh3ffdf, 18'sh3ffe1, 18'sh3ffe8, 18'sh3fff1, 18'sh3fffb, 18'sh00005, 18'sh0000c,
      18'sh00011, 18'sh00013, 18'sh00011, 18'sh0000e, 18'sh00008, 18'sh00003, 18'sh3fffd, 18'sh3fff9, 18'sh3fff7, 18'sh3fff6,
      18'sh3fff7, 18'sh3fff9, 18'sh3fffc, 18'sh3ffff, 18'sh00001, 18'sh00003, 18'sh00004, 18'sh00005, 18'sh00004, 18'sh00003,
      18'sh00002, 18'sh00001, 18'sh00000, 18'sh3ffff, 18'sh3fffe, 18'sh3fffe, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff, 18'sh00000
  };
  // END gen_snd86_filter.py interpolator

  (* ramstyle = "M10K" *) reg signed [17:0] coef [0:511];
  reg signed [17:0] coef_q;
  integer ci;
  initial begin
    for (ci = 0; ci < 512; ci = ci + 1) begin
      coef[ci] = (ci < 384) ? PROTO[ci*18 +: 18] : 18'sd0;
    end
  end

  /* verilator lint_off PROCASSINIT */
  reg        [2:0]  ph_q     = 3'd0;
  reg        [5:0]  wp       = 6'd0;
  reg               wr       = 1'b0;
  reg               start    = 1'b0;
  reg        [5:0]  saddr    = 6'd0;
  reg        [2:0]  sph      = 3'd0;
  reg signed [19:0] w_l      = 20'sd0;
  reg signed [19:0] w_r      = 20'sd0;
  reg signed [17:0] prev_l_q = 18'sd0;
  reg signed [17:0] prev_r_q = 18'sd0;
  reg signed [17:0] curr_l_q = 18'sd0;
  reg signed [17:0] curr_r_q = 18'sd0;
  /* verilator lint_on PROCASSINIT */
  wire [2:0] ph   = sub_phase;
  wire       tick = (ph != ph_q);
  wire       push = tick && (ph == 3'd0);

  wire [8:0] caddr;
  wire signed [17:0] y_l, y_r;
  always @(posedge clk) coef_q <= coef[caddr];

  always @(posedge clk) begin
    ph_q  <= ph;
    wr    <= push;
    start <= tick;
    sph   <= ph;
    w_l   <= 20'(pcm_in_l);
    w_r   <= 20'(pcm_in_r);
    if (push) wp <= wp + 6'd1;
    saddr <= push ? wp + 6'd1 : wp;
    if (tick) begin
      prev_l_q <= curr_l_q;
      prev_r_q <= curr_r_q;
      curr_l_q <= y_l;
      curr_r_q <= y_r;
    end
  end

  pc9821_audio_fir_engine #(
      .TAPS(48), .STRIDE(8), .RAM_AW(6), .CMIRROR(383), .COEF_AW(9), .SHIFT(16), .DW(20), .OW(18),
      .HOLD_OUT(1), .SAT(0), .MIRROR(0), .SERIAL(1)
  ) u_fir (
      .clk(clk),
      .wr_en(wr), .wr_addr(saddr), .wr_l(w_l), .wr_r(w_r),
      .start(start), .start_addr(saddr), .phase(sph),
      .coef_addr(caddr), .coef_data(coef_q),
      /* verilator lint_off PINCONNECTEMPTY */
      .busy(), .done(),
      /* verilator lint_on PINCONNECTEMPTY */
      .out_l(y_l), .out_r(y_r)
  );
  assign prev_l = prev_l_q;
  assign prev_r = prev_r_q;
  assign curr_l = curr_l_q;
  assign curr_r = curr_r_q;

  // synthesis translate_off
  /* verilator lint_off PROCASSINIT */
  reg       chk_started = 1'b0;
  reg [7:0] chk_dwell   = 8'd255;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (tick) begin
      if (chk_started) begin
        if ((ph != (ph_q + 3'd1)) && (ph != 3'd0))
          $fatal(1, "pc9821_pcm86_dac: non-monotonic sub_phase jump %0d -> %0d", ph_q, ph);
        if ((ph != 3'd0) && (chk_dwell < 8'd105))
          $fatal(1, "pc9821_pcm86_dac: sub_phase stepped %0d -> %0d after %0d clk (< 105)", ph_q, ph, chk_dwell);
      end
      chk_started <= 1'b1;
      chk_dwell   <= 8'd1;
    end else if (chk_dwell != 8'd255) begin
      chk_dwell <= chk_dwell + 8'd1;
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
