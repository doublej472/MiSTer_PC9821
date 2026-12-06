// PC-9801-86 analog join: the YM2608 output and the 86-PCM DAC, each through its 0xA466 attenuator,
// registered, summed wide and unclamped.
`default_nettype none

module pc9821_snd86_join (
    input  wire               clk,
    input  wire signed [19:0] opna_l,   // pc9821_opna snd_l/r
    input  wire signed [19:0] opna_r,
    input  wire        [3:0]  opna_att, // pc9821_pcm86 snd_att_opna
    input  wire signed [15:0] pcm_l,    // pc9821_pcm86 snd_l/r, snd_att
    input  wire signed [15:0] pcm_r,
    input  wire        [3:0]  pcm_att,
    output wire signed [19:0] sum_l,
    output wire signed [19:0] sum_r
);

// The PCM's gain at each 0xA466 attenuation (select 101), in units of 2^-17: the Xe10's line out with
// two PC-9801-86 boards, each step against A0 at the mean of the two boards' L/R means
// (docs/probes/PCMVOL-steps-XE10.txt and PCMVOL-steps-XE10-board2.txt, from
// docs/probes/PCMVOL-XE10.TXT), times the board's PCM:FM level at A0, PCM86(peak 7FFF)/FM(TL 0)
// = +15.31 dB (docs/probes/SNDTEST-balance-XE10-PCM.txt), which this core's unit-gain PCM read
// +18.08 dB (docs/probes/core/README.md, SNDTEST-CORE-r6-c3ef0e7b-s5): A0 = 93/128.
localparam integer PCM_GAIN_SHIFT = 17;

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
        4'hE:    pcm_gain = 17'd60;     //  -63.942 dB
        default: pcm_gain = 17'd4;      //  -88.653 dB
    endcase
endfunction

// The YM2608 output's gain at each select-000 attenuation, in units of 2^-17: the same steps as the
// PCM's (the Xe10's select 000 attenuates the FM and the SSG identically, on select 101's law on the
// same board, within each step's tolerance: docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt), at
// unit gain at 0.
function automatic [17:0] opna_gain(input [3:0] att);
    case (att)
        4'h0:    opna_gain = 18'd131072; //    0.000 dB
        4'h1:    opna_gain = 18'd117994; //   -0.913 dB
        4'h2:    opna_gain = 18'd103350; //   -2.064 dB
        4'h3:    opna_gain = 18'd87601;  //   -3.500 dB
        4'h4:    opna_gain = 18'd71369;  //   -5.280 dB
        4'h5:    opna_gain = 18'd56067;  //   -7.376 dB
        4'h6:    opna_gain = 18'd42802;  //   -9.721 dB
        4'h7:    opna_gain = 18'd31744;  //  -12.317 dB
        4'h8:    opna_gain = 18'd22686;  //  -15.235 dB
        4'h9:    opna_gain = 18'd15924;  //  -18.309 dB
        4'hA:    opna_gain = 18'd11092;  //  -21.450 dB
        4'hB:    opna_gain = 18'd7638;   //  -24.691 dB
        4'hC:    opna_gain = 18'd5173;   //  -28.075 dB
        4'hD:    opna_gain = 18'd1982;   //  -36.407 dB
        4'hE:    opna_gain = 18'd83;     //  -63.942 dB
        default: opna_gain = 18'd5;      //  -88.653 dB
    endcase
endfunction

/* verilator lint_off PROCASSINIT */
reg signed [19:0] opna_l_q = 20'sd0;
reg signed [19:0] opna_r_q = 20'sd0;
reg signed [15:0] pcm_l_q  = 16'sd0;
reg signed [15:0] pcm_r_q  = 16'sd0;
reg        [16:0] pcm_g_q  = 17'd0;
reg        [17:0] opna_g_q = 18'd131072;
reg signed [19:0] sum_l_q  = 20'sd0;
reg signed [19:0] sum_r_q  = 20'sd0;
/* verilator lint_on PROCASSINIT */

wire signed [18:0] opna_g_s = $signed({1'b0, opna_g_q});
wire signed [38:0] opna_l_x = opna_l_q * opna_g_s;
wire signed [38:0] opna_r_x = opna_r_q * opna_g_s;
wire signed [19:0] opna_l_j = 20'(opna_l_x >>> PCM_GAIN_SHIFT);
wire signed [19:0] opna_r_j = 20'(opna_r_x >>> PCM_GAIN_SHIFT);
wire signed [17:0] pcm_g_s = $signed({1'b0, pcm_g_q});
wire signed [33:0] pcm_l_x = pcm_l_q * pcm_g_s;
wire signed [33:0] pcm_r_x = pcm_r_q * pcm_g_s;
wire signed [19:0] pcm_l_j = 20'(pcm_l_x >>> PCM_GAIN_SHIFT);
wire signed [19:0] pcm_r_j = 20'(pcm_r_x >>> PCM_GAIN_SHIFT);

always @(posedge clk) begin
    opna_l_q <= opna_l;
    opna_r_q <= opna_r;
    pcm_l_q  <= pcm_l;
    pcm_r_q  <= pcm_r;
    pcm_g_q  <= pcm_gain(pcm_att);
    opna_g_q <= opna_gain(opna_att);
    sum_l_q  <= opna_l_j + pcm_l_j;
    sum_r_q  <= opna_r_j + pcm_r_j;
end

assign sum_l = sum_l_q;
assign sum_r = sum_r_q;

endmodule

`default_nettype wire
