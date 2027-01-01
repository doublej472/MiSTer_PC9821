// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov.
// The ten-channel volume concat, vol_en and the speaker shift follow ao486_MiSTer
// rtl/soc/sound/sound.v (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE,
// part 4.

// Wide unclamped audio mixer on `clk_audio` with CDC-crossed per-source volume controls from `clk_sys`.
//
// Port-group contract:
//   1. Clock / reset / parameters: two independent clock domains — `clk_sys` (volume/control
//      inputs, crossed into `clk_audio` via a continuous vector handshake) and `clk_audio`
//      (audio sample inputs, beeper gate/wave, and mixed outputs). Resetless: internal registers
//      and output latches power up to `0`. No parameters.
//   2. Handshake:
//      - `clk_sys` controls: free-running level inputs (no strobe/backpressure); updated
//        coherently across the CDC handshake.
//      - `clk_audio` sample inputs: free-running; `cdda_l/r` and `mt32_in_l/r` follow the `ONCE`
//        contract (each may change at most once per 10 `clk_audio` cycles, checked by sim-only
//        `$fatal`); `sample_86_l/r` and `beep_on`/`speaker` are averaged across each 10-cycle frame.
//      - Outputs (`mix_dry_l`, `mix_dry_r`, `valid`): `valid` pulses 1 `clk_audio` cycle every
//        10 cycles; `mix_dry_l`/`mix_dry_r` latch the new unclamped frame sums on `valid` and
//        hold them steady for the entire 10-cycle frame.
//   3. Latency / mode asymmetry:
//      - Control changes take one `clk_sys` -> `clk_audio` handshake round-trip plus one 10-cycle
//        mixer frame to appear on `mix_dry_l`/`mix_dry_r`.
//      - `vol_voice_l/r` and `snd86_level` cascade in series via `gain_series(a, b)` (dB steps add,
//        clamping at mute `5'd0`).
//   4. Packing / valid ranges:
//      - `sample_86_l/r`, `cdda_l/r`, `mt32_in_l/r`, `mix_dry_l/r`: signed 20-bit two's-complement
//        samples. Enforced input peak bounds (checked by sim-only `$fatal` in the volume stage):
//        `|sample_86_l/r| <= 163840`, `|cdda_l/r| <= 81920`, `|mt32_in_l/r| <= 81920`, internal
//        beeper `|beep_s| <= 1536` (worst-case output sum stays unclamped within `<= 329216`).
//      - `out_level[1:0]`: `0` = 0 dB, `1` = -6 dB, `2`/`3` = -12 dB.
//      - 5-bit volume codes (`snd86_level`, `beep_level`, `vol_cd_l/r`, `vol_mt32`, `vol_voice_l/r`):
//        `0` = exact mute, `1..31` = `-60..0 dB` in 2 dB steps.
//      - `vol_en_cd[1:0]`: `{left_en, right_en}` active-high CD channel enable bits.
//      - `beep_vol[1:0]`: linear amplitude `0..3` (0 = mute); `vol_spk[1:0]`: `3` = 0 dB .. `0` = -18 dB
//        (`>> ~vol_spk`); `beep_on` gates the symmetric `+/-beep_half` square wave selected by `speaker`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_audio_mix (
    // clk_sys domain: volume & level controls
    input  wire        clk_sys,
    input  wire  [1:0] out_level,
    input  wire  [4:0] snd86_level,
    input  wire  [4:0] beep_level,
    input  wire  [4:0] vol_cd_l,
    input  wire  [4:0] vol_cd_r,
    input  wire  [4:0] vol_mt32,
    input  wire  [4:0] vol_voice_l,
    input  wire  [4:0] vol_voice_r,
    input  wire  [1:0] vol_spk,
    input  wire  [1:0] vol_en_cd,
    input  wire  [1:0] beep_vol,

    // clk_audio domain: signed 20-bit sample streams, beeper state, and mixed outputs
    input  wire        clk_audio,
    input  wire [19:0] sample_86_l,
    input  wire [19:0] sample_86_r,
    input  wire [19:0] cdda_l,
    input  wire [19:0] cdda_r,
    input  wire [19:0] mt32_in_l,
    input  wire [19:0] mt32_in_r,
    input  wire        beep_on,
    input  wire        speaker,
    output wire [19:0] mix_dry_l,
    output wire [19:0] mix_dry_r,
    output wire        valid
);

  wire [42:0] level_audio;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(43)) level_cdc (
      .clk_in  (clk_sys),
      .clk_out (clk_audio),
      .data_in ({~vol_voice_l, ~vol_voice_r, vol_spk, ~vol_en_cd,
                 out_level, vol_mt32, beep_vol, ~snd86_level, vol_cd_l, vol_cd_r, ~beep_level}),
      .data_out(level_audio)
  );
  wire [4:0] vol_voice_l_a = ~level_audio[42:38];
  wire [4:0] vol_voice_r_a = ~level_audio[37:33];
  wire [1:0] vol_spk_a     =  level_audio[32:31];
  wire [1:0] vol_en_cd_a   = ~level_audio[30:29];
  wire [1:0] out_level_a   =  level_audio[28:27];
  wire [4:0] vol_mt32_a    =  level_audio[26:22];
  wire [1:0] beep_vol_a    =  level_audio[21:20];
  wire [4:0] snd86_level_a = ~level_audio[19:15];
  wire [4:0] vol_cd_l_a    =  level_audio[14:10];
  wire [4:0] vol_cd_r_a    =  level_audio[9:5];
  wire [4:0] beep_level_a  = ~level_audio[4:0];

  function automatic [4:0] gain_series(input [4:0] a, input [4:0] b);
    reg [5:0] s;
    begin
      s = {1'b0, a} + {1'b0, b};
      gain_series = (s <= 6'd31) ? 5'd0 : 5'(s - 6'd31);
    end
  endfunction

  wire [4:0] vol_86_l = gain_series(vol_voice_l_a, snd86_level_a);
  wire [4:0] vol_86_r = gain_series(vol_voice_r_a, snd86_level_a);

  // Linear, 0 = mute (NP2kai io/dipsw.c:44-57, sound/beepg.c:103-123, :166). Its level against FM is open:
  // todo/capture-pending/beeper-level.md.
  wire [19:0] beep_half = 20'({beep_vol_a, 9'd0}) >> ~vol_spk_a;
  wire [19:0] beep_s    = !beep_on ? 20'd0 : speaker ? beep_half : -beep_half;

  wire signed [19:0] sum_l;
  wire signed [19:0] sum_r;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [199:0] slots_out;
  /* verilator lint_on UNUSEDSIGNAL */

  // Accepted input peak ranges (checked in simulation so sums stay wide and unclamped).
  localparam [19:0] PEAK_86   = 20'd163840;   // sample_86_l/r
  localparam [19:0] PEAK_INTP = 20'd81920;    // cdda_l/r, mt32_in_l/r
  localparam [19:0] PEAK_BEEP = 20'd1536;     // beep_s
  pc9821_audio_volume #(.NUM_CH(10), .SAMPLE_WIDTH(20), .USED(10'h2CF), .SUM_A(10'h28A), .SUM_B(10'h245),
                        .ONCE(10'h00F),
                        .PEAK({PEAK_BEEP, 20'd0, PEAK_86, PEAK_86, 20'd0, 20'd0,
                               PEAK_INTP, PEAK_INTP, PEAK_INTP, PEAK_INTP}))
      audio_volume_inst (
          .clk(clk_audio),
          .out_level(out_level_a),
          .volumes_in({beep_level_a, 5'd0,
                       vol_86_l,     vol_86_r,
                       5'd0,         5'd0,
                       vol_en_cd_a[1] ? vol_cd_l_a : 5'd0,
                       vol_en_cd_a[0] ? vol_cd_r_a : 5'd0,
                       vol_mt32_a,   vol_mt32_a}),
          .samples_in({beep_s,             20'd0,
                       sample_86_l,        sample_86_r,
                       20'd0,              20'd0,
                       cdda_l,             cdda_r,
                       mt32_in_l,          mt32_in_r}),
          .samples_out(slots_out),
          .sum_a(sum_l),
          .sum_b(sum_r),
          .valid(valid)
      );

  /* verilator lint_off PROCASSINIT */
  reg [19:0] mix_l_q = 20'd0;
  reg [19:0] mix_r_q = 20'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_audio) begin
    if (valid) begin
      mix_l_q <= sum_l;
      mix_r_q <= sum_r;
    end
  end
  assign mix_dry_l = mix_l_q;
  assign mix_dry_r = mix_r_q;

endmodule

`default_nettype wire
