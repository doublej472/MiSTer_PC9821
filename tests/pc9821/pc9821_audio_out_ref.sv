// (48 kHz) and has no resampler; sys/iir_filter.v is a +5 dB shaper, not an anti-alias
// filter (measured: -0.7 dB at 24 kHz, -16.3 dB at 45.5 kHz). Sampling the staircase bare
// 45 467 Hz image at 2 533 Hz, measured at -13.2 dB relative to the tone.
// The three were designed (and the tables below generated) by a filter-design script that
// also checked the worst in-band alias over the WHOLE input band. Measured
`default_nettype none

module pc9821_audio_out_ref (
    input  wire               clk,
    input  wire               valid,
    input  wire signed [15:0] in_l,
    input  wire signed [15:0] in_r,
    output reg  signed [15:0] out_l,
    output reg  signed [15:0] out_r
);

    wire               cic_valid;
    wire signed [15:0] cic_l, cic_r;

    pc9821_audio_cic4_ref u_cic (
        .clk(clk), .valid(valid), .in_l(in_l), .in_r(in_r),
        .out_valid(cic_valid), .out_l(cic_l), .out_r(cic_r)
    );

    /* verilator lint_off PROCASSINIT */
    reg  [4:0]  b_wptr  = 0;
    reg         b_par   = 0;
    reg         b_wr    = 0;
    reg  [4:0]  b_waddr = 0;
    reg         b_start = 0;
    reg  [4:0]  b_saddr = 0;
    wire        b_done;
    wire signed [15:0] b_l, b_r;
    wire [3:0]  b_caddr;

    always @(posedge clk) begin
        b_wr    <= 1'b0;
        b_start <= 1'b0;
        if (cic_valid) begin
            b_wr    <= 1'b1;
            b_waddr <= b_wptr;
            b_wptr  <= b_wptr + 5'd1;
            if (b_par) begin
                b_start <= 1'b1;
                b_saddr <= b_wptr;
            end
            b_par <= ~b_par;
        end
    end

    // accumulator produces both. The ratio must be EXACT or some presentations fall between
    // two C outputs and repeat a sample: with the 16/5 (96 kHz) ratio this bench measured
    reg  [7:0]  c_wptr   = 0;
    reg         c_wr     = 0;
    reg  [7:0]  c_waddr  = 0;
    reg         c_start  = 0;
    reg  [7:0]  c_saddr  = 0;
    reg  [2:0]  c_phase  = 0;
    reg  [2:0]  c_frac   = 0;
    reg  [7:0]  c_q      = 0;
    reg  [7:0]  c_idx    = 0;
    /* verilator lint_on PROCASSINIT */
    wire signed [15:0] c_l, c_r;
    wire [9:0]  c_caddr;

    always @(posedge clk) begin
        c_wr    <= 1'b0;
        c_start <= 1'b0;
        if (b_done) begin
            c_wr    <= 1'b1;
            c_waddr <= c_wptr;
            c_wptr  <= c_wptr + 8'd1;
            c_idx   <= c_idx + 8'd1;
            if (c_idx == c_q) begin
                c_start <= 1'b1;
                c_saddr <= c_wptr;
                c_phase <= c_frac;
                if (c_frac >= 3'd3) begin
                    c_frac <= c_frac - 3'd3;
                    c_q    <= c_q + 8'd7;
                end else begin
                    c_frac <= c_frac + 3'd2;
                    c_q    <= c_q + 8'd6;
                end
            end
        end
    end

    reg signed [17:0] coeff_b [0:15];
    (* ramstyle = "M10K" *) reg signed [17:0] coeff_c [0:1023];
    reg signed [17:0] b_coef_q;
    reg signed [17:0] c_coef_q;

    localparam [18*10-1:0] COEFF_B = {
        18'sh0ffff, 18'sh09aa2, 18'sh00000, 18'sh3de88, 18'sh00000, 18'sh007df, 18'sh00000, 18'sh3fef4, 18'sh00000, 18'sh00004
    };
    localparam [18*618-1:0] COEFF_C = {
        18'sh05000, 18'sh04fdf, 18'sh04f7c, 18'sh04ed7, 18'sh04df2, 18'sh04ccd, 18'sh04b6b, 18'sh049ce, 18'sh047f8, 18'sh045eb,
        18'sh043ab, 18'sh0413c, 18'sh03ea0, 18'sh03bdb, 18'sh038f3, 18'sh035e9, 18'sh032c4, 18'sh02f88, 18'sh02c39, 18'sh028db,
        18'sh02574, 18'sh02209, 18'sh01e9d, 18'sh01b35, 18'sh017d6, 18'sh01484, 18'sh01144, 18'sh00e19, 18'sh00b07, 18'sh00812,
        18'sh0053d, 18'sh0028c, 18'sh00000, 18'sh3fd9d, 18'sh3fb64, 18'sh3f958, 18'sh3f77a, 18'sh3f5cb, 18'sh3f44d, 18'sh3f2fe,
        18'sh3f1e1, 18'sh3f0f5, 18'sh3f038, 18'sh3efab, 18'sh3ef4c, 18'sh3ef1b, 18'sh3ef14, 18'sh3ef37, 18'sh3ef81, 18'sh3eff0,
        18'sh3f082, 18'sh3f133, 18'sh3f201, 18'sh3f2e8, 18'sh3f3e7, 18'sh3f4f9, 18'sh3f61b, 18'sh3f74b, 18'sh3f884, 18'sh3f9c4,
        18'sh3fb08, 18'sh3fc4c, 18'sh3fd8e, 18'sh3fecb, 18'sh00000, 18'sh0012a, 18'sh00248, 18'sh00357, 18'sh00454, 18'sh0053f,
        18'sh00615, 18'sh006d6, 18'sh00780, 18'sh00813, 18'sh0088d, 18'sh008ee, 18'sh00937, 18'sh00967, 18'sh0097f, 18'sh0097f,
        18'sh00967, 18'sh00939, 18'sh008f6, 18'sh0089e, 18'sh00834, 18'sh007b9, 18'sh0072f, 18'sh00696, 18'sh005f1, 18'sh00543,
        18'sh0048c, 18'sh003ce, 18'sh0030c, 18'sh00248, 18'sh00184, 18'sh000c0, 18'sh00000, 18'sh3ff45, 18'sh3fe90, 18'sh3fde3,
        18'sh3fd40, 18'sh3fca7, 18'sh3fc1b, 18'sh3fb9b, 18'sh3fb2a, 18'sh3fac7, 18'sh3fa73, 18'sh3fa2f, 18'sh3f9fa, 18'sh3f9d6,
        18'sh3f9c2, 18'sh3f9be, 18'sh3f9c9, 18'sh3f9e3, 18'sh3fa0c, 18'sh3fa42, 18'sh3fa85, 18'sh3fad4, 18'sh3fb2e, 18'sh3fb92,
        18'sh3fbfe, 18'sh3fc72, 18'sh3fcec, 18'sh3fd6b, 18'sh3fded, 18'sh3fe72, 18'sh3fef7, 18'sh3ff7d, 18'sh00000, 18'sh00081,
        18'sh000fd, 18'sh00174, 18'sh001e6, 18'sh00250, 18'sh002b2, 18'sh0030b, 18'sh0035b, 18'sh003a1, 18'sh003dd, 18'sh0040d,
        18'sh00433, 18'sh0044e, 18'sh0045d, 18'sh00462, 18'sh0045b, 18'sh0044a, 18'sh0042f, 18'sh0040a, 18'sh003db, 18'sh003a5,
        18'sh00366, 18'sh00321, 18'sh002d5, 18'sh00283, 18'sh0022e, 18'sh001d4, 18'sh00178, 18'sh0011a, 18'sh000bc, 18'sh0005d,
        18'sh00000, 18'sh3ffa5, 18'sh3ff4c, 18'sh3fef7, 18'sh3fea6, 18'sh3fe5a, 18'sh3fe14, 18'sh3fdd4, 18'sh3fd9a, 18'sh3fd68,
        18'sh3fd3d, 18'sh3fd1a, 18'sh3fcfe, 18'sh3fceb, 18'sh3fce0, 18'sh3fcdc, 18'sh3fce0, 18'sh3fcec, 18'sh3fd00, 18'sh3fd1a,
        18'sh3fd3b, 18'sh3fd62, 18'sh3fd8f, 18'sh3fdc1, 18'sh3fdf7, 18'sh3fe31, 18'sh3fe6f, 18'sh3feaf, 18'sh3fef1, 18'sh3ff35,
        18'sh3ff79, 18'sh3ffbd, 18'sh00000, 18'sh00042, 18'sh00082, 18'sh000bf, 18'sh000f9, 18'sh00130, 18'sh00163, 18'sh00191,
        18'sh001ba, 18'sh001df, 18'sh001fe, 18'sh00217, 18'sh0022b, 18'sh00239, 18'sh00241, 18'sh00243, 18'sh00240, 18'sh00237,
        18'sh0022a, 18'sh00217, 18'sh001ff, 18'sh001e3, 18'sh001c2, 18'sh0019e, 18'sh00177, 18'sh0014d, 18'sh00121, 18'sh000f2,
        18'sh000c3, 18'sh00092, 18'sh00061, 18'sh00030, 18'sh00000, 18'sh3ffd1, 18'sh3ffa3, 18'sh3ff77, 18'sh3ff4d, 18'sh3ff26,
        18'sh3ff01, 18'sh3fee0, 18'sh3fec3, 18'sh3fea9, 18'sh3fe93, 18'sh3fe80, 18'sh3fe72, 18'sh3fe68, 18'sh3fe63, 18'sh3fe61,
        18'sh3fe63, 18'sh3fe6a, 18'sh3fe74, 18'sh3fe82, 18'sh3fe93, 18'sh3fea7, 18'sh3febe, 18'sh3fed8, 18'sh3fef4, 18'sh3ff12,
        18'sh3ff32, 18'sh3ff53, 18'sh3ff75, 18'sh3ff98, 18'sh3ffbb, 18'sh3ffde, 18'sh00000, 18'sh00022, 18'sh00042, 18'sh00062,
        18'sh0007f, 18'sh0009b, 18'sh000b5, 18'sh000cc, 18'sh000e1, 18'sh000f3, 18'sh00103, 18'sh0010f, 18'sh00119, 18'sh00120,
        18'sh00124, 18'sh00125, 18'sh00123, 18'sh0011f, 18'sh00117, 18'sh0010d, 18'sh00101, 18'sh000f3, 18'sh000e2, 18'sh000d0,
        18'sh000bc, 18'sh000a7, 18'sh00091, 18'sh00079, 18'sh00061, 18'sh00049, 18'sh00030, 18'sh00018, 18'sh00000, 18'sh3ffe8,
        18'sh3ffd2, 18'sh3ffbc, 18'sh3ffa7, 18'sh3ff94, 18'sh3ff82, 18'sh3ff72, 18'sh3ff64, 18'sh3ff57, 18'sh3ff4c, 18'sh3ff44,
        18'sh3ff3d, 18'sh3ff38, 18'sh3ff36, 18'sh3ff35, 18'sh3ff37, 18'sh3ff3a, 18'sh3ff3f, 18'sh3ff46, 18'sh3ff4f, 18'sh3ff59,
        18'sh3ff64, 18'sh3ff71, 18'sh3ff7f, 18'sh3ff8d, 18'sh3ff9d, 18'sh3ffad, 18'sh3ffbd, 18'sh3ffce, 18'sh3ffdf, 18'sh3fff0,
        18'sh00000, 18'sh00010, 18'sh00020, 18'sh0002e, 18'sh0003c, 18'sh00049, 18'sh00055, 18'sh00060, 18'sh0006a, 18'sh00073,
        18'sh0007a, 18'sh0007f, 18'sh00084, 18'sh00087, 18'sh00088, 18'sh00089, 18'sh00087, 18'sh00085, 18'sh00082, 18'sh0007d,
        18'sh00077, 18'sh00070, 18'sh00068, 18'sh00060, 18'sh00056, 18'sh0004c, 18'sh00042, 18'sh00037, 18'sh0002c, 18'sh00021,
        18'sh00016, 18'sh0000b, 18'sh00000, 18'sh3fff5, 18'sh3ffeb, 18'sh3ffe1, 18'sh3ffd8, 18'sh3ffd0, 18'sh3ffc8, 18'sh3ffc1,
        18'sh3ffba, 18'sh3ffb5, 18'sh3ffb0, 18'sh3ffad, 18'sh3ffaa, 18'sh3ffa8, 18'sh3ffa7, 18'sh3ffa7, 18'sh3ffa8, 18'sh3ffa9,
        18'sh3ffac, 18'sh3ffaf, 18'sh3ffb3, 18'sh3ffb7, 18'sh3ffbd, 18'sh3ffc2, 18'sh3ffc8, 18'sh3ffcf, 18'sh3ffd5, 18'sh3ffdc,
        18'sh3ffe4, 18'sh3ffeb, 18'sh3fff2, 18'sh3fff9, 18'sh00000, 18'sh00007, 18'sh0000d, 18'sh00013, 18'sh00019, 18'sh0001f,
        18'sh00024, 18'sh00028, 18'sh0002c, 18'sh0002f, 18'sh00032, 18'sh00035, 18'sh00036, 18'sh00037, 18'sh00038, 18'sh00038,
        18'sh00037, 18'sh00036, 18'sh00035, 18'sh00032, 18'sh00030, 18'sh0002d, 18'sh0002a, 18'sh00026, 18'sh00022, 18'sh0001e,
        18'sh0001a, 18'sh00016, 18'sh00012, 18'sh0000d, 18'sh00009, 18'sh00004, 18'sh00000, 18'sh3fffc, 18'sh3fff8, 18'sh3fff4,
        18'sh3fff1, 18'sh3ffed, 18'sh3ffea, 18'sh3ffe8, 18'sh3ffe5, 18'sh3ffe3, 18'sh3ffe2, 18'sh3ffe0, 18'sh3ffdf, 18'sh3ffdf,
        18'sh3ffdf, 18'sh3ffdf, 18'sh3ffdf, 18'sh3ffe0, 18'sh3ffe1, 18'sh3ffe2, 18'sh3ffe4, 18'sh3ffe5, 18'sh3ffe7, 18'sh3ffe9,
        18'sh3ffec, 18'sh3ffee, 18'sh3fff1, 18'sh3fff3, 18'sh3fff6, 18'sh3fff8, 18'sh3fffb, 18'sh3fffe, 18'sh00000, 18'sh00002,
        18'sh00005, 18'sh00007, 18'sh00009, 18'sh0000b, 18'sh0000c, 18'sh0000e, 18'sh0000f, 18'sh00010, 18'sh00011, 18'sh00012,
        18'sh00012, 18'sh00013, 18'sh00013, 18'sh00013, 18'sh00012, 18'sh00012, 18'sh00011, 18'sh00011, 18'sh00010, 18'sh0000f,
        18'sh0000e, 18'sh0000c, 18'sh0000b, 18'sh0000a, 18'sh00008, 18'sh00007, 18'sh00006, 18'sh00004, 18'sh00003, 18'sh00001,
        18'sh00000, 18'sh3ffff, 18'sh3fffd, 18'sh3fffc, 18'sh3fffb, 18'sh3fffa, 18'sh3fff9, 18'sh3fff9, 18'sh3fff8, 18'sh3fff7,
        18'sh3fff7, 18'sh3fff7, 18'sh3fff6, 18'sh3fff6, 18'sh3fff6, 18'sh3fff6, 18'sh3fff6, 18'sh3fff7, 18'sh3fff7, 18'sh3fff7,
        18'sh3fff8, 18'sh3fff8, 18'sh3fff9, 18'sh3fffa, 18'sh3fffa, 18'sh3fffb, 18'sh3fffc, 18'sh3fffc, 18'sh3fffd, 18'sh3fffe,
        18'sh3ffff, 18'sh3ffff, 18'sh00000, 18'sh00001, 18'sh00001, 18'sh00002, 18'sh00002, 18'sh00003, 18'sh00003, 18'sh00004,
        18'sh00004, 18'sh00004, 18'sh00004, 18'sh00004, 18'sh00005, 18'sh00005, 18'sh00005, 18'sh00005, 18'sh00004, 18'sh00004,
        18'sh00004, 18'sh00004, 18'sh00004, 18'sh00003, 18'sh00003, 18'sh00003, 18'sh00003, 18'sh00002, 18'sh00002, 18'sh00002,
        18'sh00001, 18'sh00001, 18'sh00001, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff,
        18'sh3ffff, 18'sh3ffff, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe,
        18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3fffe, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff, 18'sh3ffff,
        18'sh3ffff, 18'sh3ffff, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000,
        18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00001, 18'sh00001, 18'sh00001, 18'sh00001, 18'sh00001, 18'sh00001,
        18'sh00001, 18'sh00001, 18'sh00001, 18'sh00001, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000,
        18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000,
        18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000, 18'sh00000
    };

    integer ci;
    initial begin
        for (ci = 0; ci < 10; ci = ci + 1) coeff_b[ci] = COEFF_B[ci*18 +: 18];
        for (ci = 10; ci < 16; ci = ci + 1) coeff_b[ci] = 18'sd0;
        for (ci = 0; ci < 618; ci = ci + 1) coeff_c[ci] = COEFF_C[ci*18 +: 18];
        for (ci = 618; ci < 1024; ci = ci + 1) coeff_c[ci] = 18'sd0;
    end

    always @(posedge clk) begin
        b_coef_q <= coeff_b[b_caddr];
        c_coef_q <= coeff_c[c_caddr];
    end

    pc9821_audio_fir_engine_ref #(
        .TAPS(19), .STRIDE(1), .RAM_AW(5), .CMIRROR(9), .COEF_AW(4), .SHIFT(17)
    ) u_fir_b (
        .clk(clk),
        .wr_en(b_wr), .wr_addr(b_waddr), .wr_l(cic_l), .wr_r(cic_r),
        .start(b_start), .start_addr(b_saddr), .phase(3'd0),
        .coef_addr(b_caddr), .coef_data(b_coef_q),
        /* verilator lint_off PINCONNECTEMPTY */
        .busy(),
        /* verilator lint_on PINCONNECTEMPTY */
        .done(b_done), .out_l(b_l), .out_r(b_r)
    );

    pc9821_audio_fir_engine_ref #(
        .TAPS(247), .STRIDE(5), .RAM_AW(8), .CMIRROR(617), .COEF_AW(10), .SHIFT(17)
    ) u_fir_c (
        .clk(clk),
        .wr_en(c_wr), .wr_addr(c_waddr), .wr_l(b_l), .wr_r(b_r),
        .start(c_start), .start_addr(c_saddr), .phase(c_phase),
        .coef_addr(c_caddr), .coef_data(c_coef_q),
        /* verilator lint_off PINCONNECTEMPTY */
        .busy(), .done(),
        /* verilator lint_on PINCONNECTEMPTY */
        .out_l(c_l), .out_r(c_r)
    );

    /* verilator lint_off PROCASSINIT */
    reg [8:0] pr = 0;
    /* verilator lint_on PROCASSINIT */

    always @(posedge clk) begin
        pr <= pr + 9'd1;
        if (pr == 9'd511) begin
            out_l <= c_l;
            out_r <= c_r;
        end
    end

endmodule

`default_nettype wire
// ==== LOCAL CHANGE (resaudit-audioio P0, 2026-09-27) ================================
//   coeff[7] (155<<7 where the response wants 135<<7), a plausible-but-wrong filter that
//   only sample-exact comparison catches (measured: the co-sim fails from output 0).
// ==== end LOCAL CHANGE ==============================================================
`default_nettype none

module pc9821_audio_cic4_ref (
    input  wire               clk,
    input  wire               valid,
    input  wire signed [15:0] in_l,
    input  wire signed [15:0] in_r,
    output wire               out_valid,
    output wire signed [15:0] out_l,
    output wire signed [15:0] out_r
);

    /* verilator lint_off PROCASSINIT */
    reg [4:0] wptr = 0;
    reg [1:0] vcnt = 0;
    reg       start = 0;
    reg [4:0] saddr = 0;
    reg       wr_pend = 0;
    reg [4:0] waddr_q = 0;
    reg signed [15:0] in_l_q = 0;
    /* verilator lint_on PROCASSINIT */

    always @(posedge clk) begin
        start   <= 1'b0;
        wr_pend <= 1'b0;
        if (valid) begin
            wr_pend <= 1'b1;
            waddr_q <= wptr;
            in_l_q  <= in_l;
            wptr    <= wptr + 5'd1;
            vcnt    <= vcnt + 2'd1;
            if (vcnt == 2'd3) begin
                start <= 1'b1;
                saddr <= wptr;
            end
        end
    end

    reg signed [17:0] coeff [0:15];
    /* verilator lint_off PROCASSINIT */
    reg signed [17:0] coef_q;
    /* verilator lint_on PROCASSINIT */
    initial begin
        coeff[0]  = 18'sd128;
        coeff[1]  = 18'sd640;
        coeff[2]  = 18'sd1920;
        coeff[3]  = 18'sd4480;
        coeff[4]  = 18'sd8320;
        coeff[5]  = 18'sd12928;
        coeff[6]  = 18'sd17280;
        coeff[7]  = 18'sd19840;
        coeff[8]  = 18'sd19840;
        coeff[9]  = 18'sd17280;
        coeff[10] = 18'sd12928;
        coeff[11] = 18'sd8320;
        coeff[12] = 18'sd4480;
        coeff[13] = 18'sd1920;
        coeff[14] = 18'sd640;
        coeff[15] = 18'sd128;
    end

    wire [3:0] coef_addr;
    always @(posedge clk) coef_q <= coeff[coef_addr];

    pc9821_audio_fir_engine_ref #(
        .TAPS(16), .STRIDE(1), .RAM_AW(5), .CMIRROR(15), .COEF_AW(4), .SHIFT(17)
    ) u_fir_a (
        .clk(clk),
        .wr_en(wr_pend), .wr_addr(waddr_q), .wr_l(in_l_q), .wr_r(in_r),
        .start(start), .start_addr(saddr), .phase(3'd0),
        .coef_addr(coef_addr), .coef_data(coef_q),
        /* verilator lint_off PINCONNECTEMPTY */
        .busy(),
        /* verilator lint_on PINCONNECTEMPTY */
        .done(out_valid), .out_l(out_l), .out_r(out_r)
    );

endmodule

`default_nettype wire
`default_nettype none

module pc9821_audio_fir_engine_ref #(
    parameter integer TAPS    = 19,
    parameter integer STRIDE  = 1,
    parameter integer RAM_AW  = 5,
    parameter integer CMIRROR = 9,
    parameter integer COEF_AW = 4,
    parameter integer SHIFT   = 17
)(
    input  wire                    clk,

    input  wire                    wr_en,
    input  wire [RAM_AW-1:0]       wr_addr,
    input  wire signed [15:0]      wr_l,
    input  wire signed [15:0]      wr_r,

    input  wire                    start,
    input  wire [RAM_AW-1:0]       start_addr,
    input  wire [2:0]              phase,

    output wire [COEF_AW-1:0]      coef_addr,
    input  wire signed [17:0]      coef_data,

    output reg                     busy,
    output reg                     done,
    output reg  signed [15:0]      out_l,
    output reg  signed [15:0]      out_r
);

    (* ramstyle = "M10K" *) reg signed [15:0] ram_l [0:(1<<RAM_AW)-1];
    (* ramstyle = "M10K" *) reg signed [15:0] ram_r [0:(1<<RAM_AW)-1];

    integer i;
    initial begin
        for (i = 0; i < (1<<RAM_AW); i = i + 1) begin
            ram_l[i] = 16'sd0;
            ram_r[i] = 16'sd0;
        end
    end

    /* verilator lint_off PROCASSINIT */
    reg [RAM_AW-1:0] base = 0;
    reg [1:0]        st   = 0;
    reg [7:0]        cyc  = 0;
    reg [2:0]        ph   = 0;

    reg              pend      = 0;
    reg [RAM_AW-1:0] pend_addr = 0;
    reg [2:0]        pend_ph   = 0;
    /* verilator lint_on PROCASSINIT */

    wire [RAM_AW-1:0] tap_addr = base - (cyc[RAM_AW-1:0] - 1'b1);

    localparam [11:0] STRIDE_W = 12'(STRIDE);
    localparam [11:0] MID_W    = 12'(CMIRROR);
    wire [11:0] kk   = {4'b0, cyc} - 12'd1;
    wire [11:0] idx  = (STRIDE_W * kk) + {9'b0, ph};
    /* verilator lint_off UNUSEDSIGNAL */
    wire [11:0] midx = (idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;
    /* verilator lint_on UNUSEDSIGNAL */
    assign coef_addr = midx[COEF_AW-1:0];

    // q_l/q_r carry NO power-up value and NO reset, and that is a hardware rule, not a
    // style one: a seed or a reset on the register that captures a memory read makes Quartus
    reg signed [15:0] q_l, q_r;
    reg signed [33:0] prod_l, prod_r;
    reg signed [41:0] acc_l, acc_r;

    localparam integer OSB = SHIFT + 15;
    localparam integer OVW = 41 - OSB;
    wire ovf_l = (acc_l[41:OSB+1] != {OVW{acc_l[OSB]}});
    wire ovf_r = (acc_r[41:OSB+1] != {OVW{acc_r[OSB]}});
    wire signed [15:0] y_l = ovf_l ? (acc_l[41] ? 16'sh8000 : 16'sh7FFF) : acc_l[OSB -: 16];
    wire signed [15:0] y_r = ovf_r ? (acc_r[41] ? 16'sh8000 : 16'sh7FFF) : acc_r[OSB -: 16];

    always @(posedge clk) begin
        done <= 1'b0;

        if (wr_en) begin
            ram_l[wr_addr] <= wr_l;
            ram_r[wr_addr] <= wr_r;
        end

        q_l <= ram_l[tap_addr];
        q_r <= ram_r[tap_addr];
        prod_l <= q_l * coef_data;
        prod_r <= q_r * coef_data;

        case (st)
            2'd0: begin
                      // Consume a buffered request first, then take this cycle's start. The
                      // order matters: a start arriving exactly now must survive, so it is
                      // captured (last write wins) rather than lost to the consume.
                      if (pend) begin
                          base  <= pend_addr;
                          ph    <= pend_ph;
                          cyc   <= 8'd1;
                          acc_l <= 42'sd0;
                          acc_r <= 42'sd0;
                          st    <= 2'd1;
                          busy  <= 1'b1;
                          pend  <= 1'b0;
                      end
                      if (start) begin
                          pend      <= 1'b1;
                          pend_addr <= start_addr;
                          pend_ph   <= phase;
                      end
                  end
            2'd1: begin
                      if (start) begin
                          pend      <= 1'b1;
                          pend_addr <= start_addr;
                          pend_ph   <= phase;
                      end
                      if ((cyc >= 8'd3) && (cyc <= 8'(TAPS + 2))) begin
                          acc_l <= acc_l + {{8{prod_l[33]}}, prod_l};
                          acc_r <= acc_r + {{8{prod_r[33]}}, prod_r};
                      end
                      if (cyc == 8'(TAPS + 3)) begin
                          out_l <= y_l;
                          out_r <= y_r;
                          done  <= 1'b1;
                          busy  <= 1'b0;
                          st    <= 2'd0;
                      end
                      else cyc <= cyc + 8'd1;
                  end
            default: st <= 2'd0;
        endcase
    end

endmodule

`default_nettype wire
