// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov.
// Derived from ao486_MiSTer rtl/soc/sound/sound.v, module sb_volume
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

// Code 0 is exact zero, 1..31 are -60..0 dB in 2 dB steps: NP2kai volume-0 paths are exact zeros (sound/beepg.c:161-163, cbus/ideio.c:1737-1745).
`default_nettype none

module pc9821_audio_volume
#(
    parameter integer NUM_CH       = 10,
    parameter integer SAMPLE_WIDTH = 16,
    parameter [NUM_CH-1:0] USED    = {NUM_CH{1'b1}}
)(
    input                                clk,
    input                 [NUM_CH*5-1:0] volumes_in,
    input      [NUM_CH*SAMPLE_WIDTH-1:0] samples_in,
    output wire [NUM_CH*SAMPLE_WIDTH-1:0] samples_out,
    output reg                           valid
);

localparam [511:0] gain_lut = {
    16'hFFFF, //   0 dB (17'h10000 will be used for unity gain)
    16'hCB59, //  -2 dB
    16'hA186, //  -4 dB
    16'h804E, //  -6 dB
    16'h65EA, //  -8 dB
    16'h50F4, // -10 dB
    16'h404E, // -12 dB
    16'h3314, // -14 dB
    16'h2893, // -16 dB
    16'h203A, // -18 dB
    16'h199A, // -20 dB
    16'h1456, // -22 dB
    16'h1027, // -24 dB
    16'h0CD5, // -26 dB
    16'h0A31, // -28 dB
    16'h0818, // -30 dB
    16'h066E, // -32 dB
    16'h051C, // -34 dB
    16'h040F, // -36 dB
    16'h0339, // -38 dB
    16'h028F, // -40 dB
    16'h0209, // -42 dB
    16'h019E, // -44 dB
    16'h0148, // -46 dB
    16'h0105, // -48 dB
    16'h00CF, // -50 dB
    16'h00A5, // -52 dB
    16'h0083, // -54 dB
    16'h0068, // -56 dB
    16'h0053, // -58 dB
    16'h0042, // -60 dB
    16'h0000  // mute
};

localparam [3:0] CH_LAST = 4'(NUM_CH-1);
/* verilator lint_off PROCASSINIT */
reg [3:0] ch = 4'd0;

reg [4:0] volume_5bit;
reg signed [SAMPLE_WIDTH-1:0] sample_sel;
integer ci;
always @* begin
    volume_5bit = 5'd0;
    sample_sel  = '0;
    for (ci = 0; ci < NUM_CH; ci = ci + 1)
        if (USED[ci] && (ch == 4'(ci))) begin
            volume_5bit = volumes_in[5*ci +: 5];
            sample_sel  = samples_in[SAMPLE_WIDTH*ci +: SAMPLE_WIDTH];
        end
end

reg signed [SAMPLE_WIDTH-1:0] sample = '0;
reg         gain_valid = 1'b0;
/* verilator lint_on PROCASSINIT */

// No power-up value on gain_q: a seed on the read register makes Quartus drop the M10K ROM for LUTs (Info 276007).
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
    sample     <= sample_sel;
end

/* verilator lint_off UNUSEDSIGNAL */
wire signed [SAMPLE_WIDTH+16:0] gain_product = $signed({1'b0, gain}) * sample;
/* verilator lint_on UNUSEDSIGNAL */

reg [NUM_CH*SAMPLE_WIDTH-1:0] out_q;
assign samples_out = out_q;
integer oc;
always @(posedge clk) begin
    for (oc = 0; oc < NUM_CH; oc = oc + 1)
        if (USED[oc] && (ch == 4'((oc + 1) % NUM_CH)))
            out_q[SAMPLE_WIDTH*oc +: SAMPLE_WIDTH] <= gain_product[SAMPLE_WIDTH+15:16];
    valid             <= (ch == 0);
    ch                <= (ch == CH_LAST) ? 4'd0 : ch + 4'd1;
end

/* verilator lint_off PROCASSINIT */
initial begin
    out_q = '0;
    valid = 1'b0;
end
/* verilator lint_on PROCASSINIT */

endmodule

`default_nettype wire
