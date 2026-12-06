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
    input  wire  [4:0] snd86_level,
    input  wire  [4:0] beep_level,
    input  wire  [4:0] vol_cd_l,
    input  wire  [4:0] vol_cd_r,
    input  wire  [4:0] vol_mt32,
    input  wire  [4:0] vol_master_l,
    input  wire  [4:0] vol_master_r,
    input  wire  [4:0] vol_voice_l,
    input  wire  [4:0] vol_voice_r,
    input  wire  [4:0] vol_midi_l,
    input  wire  [4:0] vol_midi_r,
    input  wire  [1:0] vol_spk,
    input  wire  [1:0] vol_en_cd,
    input  wire [19:0] sample_86_l,
    input  wire [19:0] sample_86_r,
    input  wire [15:0] cdda_l,
    input  wire [15:0] cdda_r,
    input  wire [15:0] mt32_in_l,
    input  wire [15:0] mt32_in_r,
    input  wire        speaker,
    input  wire  [1:0] beep_vol,
    output reg  [15:0] mix_dry_l,
    output reg  [15:0] mix_dry_r,
    output wire        valid
);

wire [26:0] level_audio;
cdc_vector_handshake_continuous #(.DATA_WIDTH(27)) level_cdc (
    .clk_in  (clk_sys),
    .clk_out (clk_audio),
    .data_in ({vol_mt32, beep_vol, ~snd86_level, vol_cd_l, vol_cd_r, ~beep_level}),
    .data_out(level_audio)
);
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

function automatic [16:0] beep_gain_q16(input [4:0] code);
    case (code)
        5'd31:   beep_gain_q16 = 17'h10000; //   0 dB (exact unity)
        5'd30:   beep_gain_q16 = 17'h0CB59; //  -2 dB
        5'd29:   beep_gain_q16 = 17'h0A186; //  -4 dB
        5'd28:   beep_gain_q16 = 17'h0804E; //  -6 dB
        5'd27:   beep_gain_q16 = 17'h065EA; //  -8 dB
        5'd26:   beep_gain_q16 = 17'h050F4; // -10 dB
        5'd25:   beep_gain_q16 = 17'h0404E; // -12 dB
        5'd24:   beep_gain_q16 = 17'h03314; // -14 dB
        5'd23:   beep_gain_q16 = 17'h02893; // -16 dB
        5'd22:   beep_gain_q16 = 17'h0203A; // -18 dB
        5'd21:   beep_gain_q16 = 17'h0199A; // -20 dB
        5'd20:   beep_gain_q16 = 17'h01456; // -22 dB
        5'd19:   beep_gain_q16 = 17'h01027; // -24 dB
        5'd18:   beep_gain_q16 = 17'h00CD5; // -26 dB
        5'd17:   beep_gain_q16 = 17'h00A31; // -28 dB
        5'd16:   beep_gain_q16 = 17'h00818; // -30 dB
        5'd15:   beep_gain_q16 = 17'h0066E; // -32 dB
        5'd14:   beep_gain_q16 = 17'h0051C; // -34 dB
        5'd13:   beep_gain_q16 = 17'h0040F; // -36 dB
        5'd12:   beep_gain_q16 = 17'h00339; // -38 dB
        5'd11:   beep_gain_q16 = 17'h0028F; // -40 dB
        5'd10:   beep_gain_q16 = 17'h00209; // -42 dB
        5'd9:    beep_gain_q16 = 17'h0019E; // -44 dB
        5'd8:    beep_gain_q16 = 17'h00148; // -46 dB
        5'd7:    beep_gain_q16 = 17'h00105; // -48 dB
        5'd6:    beep_gain_q16 = 17'h000CF; // -50 dB
        5'd5:    beep_gain_q16 = 17'h000A5; // -52 dB
        5'd4:    beep_gain_q16 = 17'h00083; // -54 dB
        5'd3:    beep_gain_q16 = 17'h00068; // -56 dB
        5'd2:    beep_gain_q16 = 17'h00053; // -58 dB
        5'd1:    beep_gain_q16 = 17'h00042; // -60 dB
        default: beep_gain_q16 = 17'h00000; // Off (code 0): exact silence
    endcase
endfunction

// Beeper amplitude is beep_vol * 1024, linear, 0 = mute: NP2kai io/dipsw.c:44-57 (0x871E >> 2 & 3),
// sound/beepg.c:113-114 and :161-163; default 2 'Mid' pccore.c:847.
wire [16:0] beep_gain = beep_gain_q16(beep_level_a);
wire [17:0] beep_vg   = (beep_vol_a[0] ? {1'b0, beep_gain} : 18'd0)
                      + (beep_vol_a[1] ? {beep_gain, 1'b0} : 18'd0);
wire [16:0] beep_amp  = {5'd0, beep_vg[17:6]};
/* verilator lint_off UNUSEDSIGNAL */
wire [5:0]  beep_frac = beep_vg[5:0];
/* verilator lint_on UNUSEDSIGNAL */

reg  [16:0] spk_out;
always @(posedge clk_audio) begin
    reg [16:0] spk;
    spk <= speaker ? beep_amp : 17'd0;
    spk_out <= spk >> ~vol_spk;
end

// Master scales the wide sum before the single clamp: NP2kai sound/fmboard.c:103-133; ymfm clamp16.
wire signed [19:0] master_l;
wire signed [19:0] master_r;
wire signed [19:0] snd86_l;
wire signed [19:0] snd86_r;
wire signed [19:0] cd_l;
wire signed [19:0] cd_r;
/* verilator lint_off UNUSEDSIGNAL */
wire signed [19:0] opl_l;
wire signed [19:0] opl_r;
/* verilator lint_on UNUSEDSIGNAL */
wire signed [19:0] mt32_l;
wire signed [19:0] mt32_r;
reg  signed [19:0] mix_tmp_l;
reg  signed [19:0] mix_tmp_r;

pc9821_audio_volume #(.NUM_CH(10), .SAMPLE_WIDTH(20), .USED(10'h3CF)) audio_volume_inst (
    .clk(clk_audio),
    .volumes_in({vol_master_l, vol_master_r,
                 vol_86_l,     vol_86_r,
                 vol_midi_l,   vol_midi_r,
                 vol_cd_l_a,   vol_cd_r_a,
                 vol_mt32_a,   vol_mt32_a}),
    .samples_in({mix_tmp_l,          mix_tmp_r,
                 sample_86_l,        sample_86_r,
                 20'd0,              20'd0,
                 {4{cdda_l[15]}},    cdda_l,     {4{cdda_r[15]}},    cdda_r,
                 {4{mt32_in_l[15]}}, mt32_in_l,  {4{mt32_in_r[15]}}, mt32_in_r}),
    .samples_out({master_l, master_r,
                  snd86_l,  snd86_r,
                  opl_l,    opl_r,
                  cd_l,     cd_r,
                  mt32_l,   mt32_r}),
    .valid(valid)
);

always @(posedge clk_audio) begin
    if (valid) begin
        mix_tmp_l <= $signed({3'b0, spk_out})
                   + snd86_l
                   + (vol_en_cd[1] ? cd_l : 20'sd0)
                   + mt32_l;
        mix_tmp_r <= $signed({3'b0, spk_out})
                   + snd86_r
                   + (vol_en_cd[0] ? cd_r : 20'sd0)
                   + mt32_r;

        mix_dry_l <= (master_l >  20'sd32767) ? 16'h7FFF :
                 (master_l < -20'sd32768) ? 16'h8000 : master_l[15:0];
        mix_dry_r <= (master_r >  20'sd32767) ? 16'h7FFF :
                 (master_r < -20'sd32768) ? 16'h8000 : master_r[15:0];
    end
end

endmodule

`default_nettype wire
