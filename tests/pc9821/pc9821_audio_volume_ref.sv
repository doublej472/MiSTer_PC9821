// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov.
// Derived from ao486_MiSTer rtl/soc/sound/sound.v, module sb_volume
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

`default_nettype none

module pc9821_audio_volume_ref
#(
    parameter integer NUM_CH       = 10,
    parameter integer SAMPLE_WIDTH = 16
)(
    input                                clk,
    input                 [NUM_CH*5-1:0] volumes_in,
    input      [NUM_CH*SAMPLE_WIDTH-1:0] samples_in,
    output reg [NUM_CH*SAMPLE_WIDTH-1:0] samples_out,
    output reg                           valid
);

// 2 dB steps. Code 0 is exact silence because NP2kai's volume-0 paths are exact
// zeros - sound/beepg.c:161-163 gates the beeper generator on beepcfg.vol and
// every OSD volume is a linear multiplier (sound/beepg.c:57/113,
// cbus/ideio.c:1737-1745) - so 0 can never leak.
localparam [511:0] gain_lut = {
    16'hFFFF,
    16'hCB59,
    16'hA186,
    16'h804E,
    16'h65EA,
    16'h50F4,
    16'h404E,
    16'h3314,
    16'h2893,
    16'h203A,
    16'h199A,
    16'h1456,
    16'h1027,
    16'h0CD5,
    16'h0A31,
    16'h0818,
    16'h066E,
    16'h051C,
    16'h040F,
    16'h0339,
    16'h028F,
    16'h0209,
    16'h019E,
    16'h0148,
    16'h0105,
    16'h00CF,
    16'h00A5,
    16'h0083,
    16'h0068,
    16'h0053,
    16'h0042,
    16'h0000
};

localparam [3:0] CH_LAST = 4'(NUM_CH-1);
/* verilator lint_off PROCASSINIT */
reg [3:0] ch = 4'd0;

wire [4:0] volume_5bit = volumes_in[5*ch +: 5];

reg signed [SAMPLE_WIDTH-1:0] sample = '0;
reg         gain_valid = 1'b0;
/* verilator lint_on PROCASSINIT */

// The synchronous read's capture register `gain_q` carries NO power-up value - a
// seed or reset on the read-capture register makes Quartus refuse the RAM and
// wire instead, exactly as pc9821_kbd's `rom_valid` does. Unlike pc9821_kbd's ROM
// the original `gain` was already a register captured one clk after `ch`, so the
// Measured module-alone (tools/res_exp_map.py): the M10K form is 128 ALMs /
(* ramstyle = "M10K" *) reg [16:0] gain_mem [0:31];
reg  [16:0] gain_q;
wire [16:0] gain = gain_valid ? gain_q : 17'd0;
integer gi;
initial begin
    for (gi = 0; gi < 32; gi = gi + 1)
        gain_mem[gi] = (gi == 31) ? 17'h10000 : {1'b0, gain_lut[gi*16 +: 16]};
end
always @(posedge clk) begin
    gain_q     <= gain_mem[volume_5bit];
    gain_valid <= 1'b1;
    sample     <= samples_in[SAMPLE_WIDTH*ch +: SAMPLE_WIDTH];
end

/* verilator lint_off UNUSEDSIGNAL */
wire signed [SAMPLE_WIDTH+16:0] gain_product = $signed({1'b0, gain}) * sample;
/* verilator lint_on UNUSEDSIGNAL */

always @(posedge clk) begin
    samples_out       <= {gain_product[SAMPLE_WIDTH+15:16], samples_out[NUM_CH*SAMPLE_WIDTH-1:SAMPLE_WIDTH]};
    valid             <= (ch == 0);
    ch                <= (ch == CH_LAST) ? 4'd0 : ch + 4'd1;
end

/* verilator lint_off PROCASSINIT */
initial begin
    samples_out = '0;
    valid       = 1'b0;
end
/* verilator lint_on PROCASSINIT */

endmodule

`default_nettype wire
