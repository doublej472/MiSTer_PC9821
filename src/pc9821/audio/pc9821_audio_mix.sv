// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov.
// The ten-channel volume concat, vol_en and the speaker shift follow ao486_MiSTer
// rtl/soc/sound/sound.v (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE,
// part 4.

// The machine's audio mix on CLK_AUDIO, with the OSD Audio page's per-source levels.
`default_nettype none

module pc9821_audio_mix (
    input  wire        clk_sys,
    input  wire        clk_audio,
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
    input  wire [19:0] sample_86_l,
    input  wire [19:0] sample_86_r,
    input  wire [19:0] cdda_l,
    input  wire [19:0] cdda_r,
    input  wire [19:0] mt32_in_l,
    input  wire [19:0] mt32_in_r,
    input  wire        beep_on,
    input  wire        speaker,
    input  wire  [1:0] beep_vol,
    output wire [19:0] mix_dry_l,
    output wire [19:0] mix_dry_r,
    output wire        valid
);

wire [28:0] level_audio;
cdc_vector_handshake_continuous #(.DATA_WIDTH(29)) level_cdc (
    .clk_in  (clk_sys),
    .clk_out (clk_audio),
    .data_in ({out_level, vol_mt32, beep_vol, ~snd86_level, vol_cd_l, vol_cd_r, ~beep_level}),
    .data_out(level_audio)
);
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

wire [4:0] vol_86_l = gain_series(vol_voice_l, snd86_level_a);
wire [4:0] vol_86_r = gain_series(vol_voice_r, snd86_level_a);

// beep_vol is linear, 0 = mute: NP2kai io/dipsw.c:44-57 (0x871E >> 2 & 3), sound/beepg.c:166
// `if ((count) && (beepcfg.vol))`; default 2 'Mid' pccore.c:867. The tone is zero while gated off
// and symmetric about zero while on (sound/beepg.c:103-123, `samp = (bp->cnt & 0x8000)?1:-1;`);
// NP2kai's swing is +-vol * 1024 (`samp <<= (10 - 2);`), the level against FM is
// todo/capture-pending/beeper-level.md.
wire [19:0] beep_half = 20'({beep_vol_a, 9'd0}) >> ~vol_spk;
wire [19:0] beep_s    = !beep_on ? 20'd0 : speaker ? beep_half : -beep_half;

wire signed [19:0] sum_l;
wire signed [19:0] sum_r;
/* verilator lint_off UNUSEDSIGNAL */
wire [199:0] slots_out;
/* verilator lint_on UNUSEDSIGNAL */

// The accepted range of each source's word (tools/formal/check_fir_acc_bound.py proves each producer inside).
localparam [19:0] PEAK_86   = 20'd163840;   // sample_86_l/r: pc9821_snd86_analog out_l/r
localparam [19:0] PEAK_INTP = 20'd81920;    // cdda_l/r, mt32_in_l/r: pc9821_audio_interp y_*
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
                 vol_en_cd[1] ? vol_cd_l_a : 5'd0,
                 vol_en_cd[0] ? vol_cd_r_a : 5'd0,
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
