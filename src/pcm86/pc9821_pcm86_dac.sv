// PC-9801-86 PCM DAC: an 8x oversampling interpolator clocked by the board's sample clock, as the
// board's YM3433B (a 2-channel 8x oversampling digital filter) ahead of its two PCM61P DACs
// (MAME src/devices/bus/pc98_cbus/pc9801_86.cpp:104 `// 2x Burr-Brown pcm61p`). The Xe10's line out
// carries the images of a tone at fs/16 at 88-118 dB below it, and those at 8fs +- f0 at 67 dB (fs
// 4134 Hz) and 83 dB (fs 5513 Hz) below it (docs/probes/XAUD-XE10-decode.txt HF P4S10-P7S10,
// docs/probes/XAUD-XE10-HF-wide.txt).
// Each sample-clock period is cut in eight by the top three bits of pc9821_pcm86's phase; every eighth
// runs one polyphase branch of the prototype below, and the result is handed on as the pair (y[m-2],
// y[m-1]) for pc9821_snd86_analog's first-order hold, which takes the position inside the current
// eighth from the phase's low bits.
`default_nettype none

module pc9821_pcm86_dac (
    input  wire               clk,
    input  wire signed [15:0] x_l,       // pc9821_pcm86 snd_l/r
    input  wire signed [15:0] x_r,
    input  wire        [2:0]  phase,     // pc9821_pcm86 snd_phase[14:12]
    output wire signed [17:0] a_l,
    output wire signed [17:0] a_r,
    output wire signed [17:0] b_l,
    output wire signed [17:0] b_r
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
    initial for (ci = 0; ci < 512; ci = ci + 1) coef[ci] = (ci < 384) ? PROTO[ci*18 +: 18] : 18'sd0;

    /* verilator lint_off PROCASSINIT */
    reg  [2:0] ph_q  = 3'd0;
    reg  [5:0] wp    = 6'd0;
    reg        wr    = 1'b0;
    reg        start = 1'b0;
    reg  [5:0] saddr = 6'd0;
    reg  [2:0] sph   = 3'd0;
    reg signed [19:0] w_l = 20'sd0, w_r = 20'sd0;
    reg signed [17:0] a_l_q = 18'sd0, a_r_q = 18'sd0, b_l_q = 18'sd0, b_r_q = 18'sd0;
    /* verilator lint_on PROCASSINIT */
    wire [2:0] ph   = phase;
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
        w_l   <= 20'(x_l);
        w_r   <= 20'(x_r);
        if (push) wp <= wp + 6'd1;
        saddr <= push ? wp + 6'd1 : wp;
        if (tick) begin
            a_l_q <= b_l_q;
            a_r_q <= b_r_q;
            b_l_q <= y_l;
            b_r_q <= y_r;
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
    assign a_l = a_l_q;
    assign a_r = a_r_q;
    assign b_l = b_l_q;
    assign b_r = b_r_q;

endmodule

`default_nettype wire
