`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ASPECT: the OSD "Aspect ratio" field reaches video_freak with square dots: with pc9821_aspect fed the picture video_freak receives, "Original" (option 0) gives ARX:ARY equal in ratio to 640 : the displayed lines - 640:400 (16:10) for a 640x400 picture (the 24 kHz 848 x 440 raster, which is also the 200-line mode's raster, and the 31 kHz 800 x 449 one), 640:480 (4:3) for a 640x480 picture, 640:448 for a 640x448 picture, 640:480 for an interlaced picture of 240-line fields whose VS rises once every two fields (pc9821_hdmi_ce's vs_frame: two fields make the 480-line frame) and 640:200 for a 200-row raster (NEC display sheets: PC-KD854 d077 640x400 表示面積 240*150; PC-KD1522 d059 400 lines 260*163, 480 lines 260*195; PC-KD871 d087 200/400 lines 240*150 - square dots in every mode), including a 480-line frame whose last line ends on the very pixel enable VS rises on; the shape moves only within two clocks of a VS rising edge, one frame cut short (a relock flush) does not flip it, and frames with no DE line or more lines than 12 bits hold keep the previous shape; options 1-3 stay 3:0, 1:0 and 2:0 in every mode; power-up is 640:400; and through the framework's own video_freak (1920x1080 HDMI) Scale 0 passes the ratio through, while V-Integer, Narrower and Wider HV-Integer give 1280x800 for 400 lines, 1280x960 for 480 lines and 1280x896 for 448 lines, the exact 2x of square dots. FAIL-FIRST: the previous 480-line threshold rule gives 640x448 the 16:10 shape, so Original is 16:10 instead of 640:448, V-Integer gives 1433x896 and Wider HV-Integer 1920x896.
//
// THE EXPECTED VALUES are square dots, never read out of the DUT: NEC's display sheets give the
// 640x400 area as 240*150 (d077, d087) or 260*163 (d059) and the 640x480 area as 260*195 (d059),
// i.e. one dot pitch both ways in every mode, so a 640-dot picture of N lines has the shape
// 640:N. Option 0 is checked as a RATIO (ARX*N == ARY*640, ARY non-zero), so the check holds
// whether or not the module reduces the fraction. The integer sizes are the framework's own
// arithmetic worked by hand for a 1920x1080 output and a 640-dot line: V-Integer takes
// 1080 / N whole (2 for 400, 448 and 480), so the height is 2N, and the width is that height
// times 640/N = 1280, which is exactly 2 x 640 = 2 x hsize, so Narrower and Wider HV-Integer
// land on 1280 as well (sys/video_freak.sv:301 `wres <= hinteger == htarget ? hinteger :
// wideres;`). The old threshold rule's 640x448 values (16:10: htarget 896 * 16 / 10 = 1433,
// Wider 2 x 640 + 640 = 1920) are the FAIL-FIRST side. The option 1-3 values are the
// framework's encodings z486_mister.sv documents (3:0 full screen, ARX 1/2 with ARY 0 the
// ARC1/ARC2 slots sys_top substitutes).
//
// THE RASTERS: 848 x 440 / 640 x 400 is NP2kai's defsyncm24 (bios/bios18.c gdcmastersync[1]),
// and it is also the 200-line mode's raster: INT 18h AH=42h's 200-line setting writes only the
// slave's CSRFORM line repeat and MODE FF1 bit 4 (NP2kai bios/bios18.c:685-686 `gdc.mode1 |=
// 0x10; gdc.s.para[GDC_CSRFORM] = 1;`), and the slave's 24 kHz SYNC rows end `0x90,0x65`, 400
// lines, like the master's, so the picture is 400 raster lines with each GDC line shown twice.
// The 640 x 448 raster is a 24 kHz block with 448 active lines in a 488-line frame (the
// software that draws 448 lines was measured only by its 640x448 screenshot; its porches are
// not known and do not enter the shape). The 200-ROW raster is a block whose lf is 200, which
// no BIOS mode programs; it checks that a short raster is still square dots.
//
// WHAT IT IS BLIND TO: sys_top's ARC1/ARC2 substitution and the ascal scaler itself (the bench stops
// at video_freak's VIDEO_ARX/ARY), and how the real cleaner/gamma chain delays the syncs (the
// raster here is already in the active-high form video_freak takes).

module tb_pc9821_aspect;
  reg clk = 1'b0;
  always #10 clk = ~clk;
  reg ce = 1'b0;
  always @(posedge clk) ce <= ~ce;

  reg [12:0] HT = 13'd848, HA = 13'd640, VT = 13'd440, VA = 13'd400, VFP = 13'd7, VSW = 13'd8;
  reg [12:0] nHT = 13'd848, nHA = 13'd640, nVT = 13'd440, nVA = 13'd400, nVFP = 13'd7, nVSW = 13'd8;
  reg        coinc = 1'b0, ncoinc = 1'b0;
  reg        cut = 1'b0, ncut = 1'b0;
  reg        blank = 1'b0, nblank = 1'b0;
  reg        il = 1'b0;
  reg [12:0] hx = '0, vy = '0;
  always @(posedge clk) if (ce) begin
    if (hx == HT - 1) begin
      hx <= '0;
      if (vy == VT - 1) begin
        vy <= '0;
        HT <= nHT; HA <= nHA; VT <= nVT; VA <= nVA; VFP <= nVFP; VSW <= nVSW;
        coinc <= ncoinc; cut <= ncut; blank <= nblank;
      end else vy <= vy + 1'd1;
    end else hx <= hx + 1'd1;
  end
  wire de = (hx < HA) && (vy < VA) && !(cut && vy >= 13'd100) && !blank;
  wire vs_f = coinc ? (((vy == VA - 1) && (hx >= HA)) || ((vy >= VA) && (vy < VA + VSW)))
                    : ((vy >= VA + VFP) && (vy < VA + VFP + VSW));
  // il: VS rises once every two fields, as pc9821_hdmi_ce's vs_frame
  reg  vs_fq = 1'b0, fld = 1'b0;
  always @(posedge clk) if (ce) begin
    vs_fq <= vs_f;
    if (vs_fq && !vs_f) fld <= ~fld;
  end
  wire vs = vs_f & ~(il & fld);

  // ==== DUT ====
  reg  [2:0]  ar = 3'd0;
  reg  [2:0]  scale = 3'd0;
  wire [11:0] arx, ary;
  pc9821_aspect dut (.clk(clk), .ce(ce), .vs(vs), .de(de), .ar(ar), .arx(arx), .ary(ary));
  wire [12:0] varx, vary;
  /* verilator lint_off PINCONNECTEMPTY */
  video_freak vf (
    .CLK_VIDEO(clk), .CE_PIXEL(ce), .VGA_VS(vs), .HDMI_WIDTH(12'd1920), .HDMI_HEIGHT(12'd1080),
    .VGA_DE(), .VIDEO_ARX(varx), .VIDEO_ARY(vary), .VGA_DE_IN(de), .ARX(arx), .ARY(ary),
    .CROP_SIZE(12'd0), .CROP_OFF(5'd0), .SCALE(scale)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  initial begin
    #(2.0e9);
    $fatal(1, "TB_PC9821_ASPECT: watchdog (2 s simulated)");
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin $display("FAIL: %0s", what); errors++; end
    else $display("  ok   %0s", what);
  endtask
  function automatic bit square(input [11:0] x, input [11:0] y, input integer n);
    return (y != 12'd0) && (32'(x) * n == 32'(y) * 640);
  endfunction

  reg        vs_q = 1'b0;
  integer    since_vs = 1000, since_ar = 1000;
  reg [11:0] arx_q = 12'd0, ary_q = 12'd0;
  reg [2:0]  ar_q = 3'd0;
  integer    midframe = 0;
  integer    age = 0;
  always @(posedge clk) begin
    if (ce) vs_q <= vs;
    since_vs <= (ce && vs && !vs_q) ? 0 : since_vs + 1;
    since_ar <= (ar != ar_q) ? 0 : since_ar + 1;
    ar_q  <= ar;
    arx_q <= arx;
    ary_q <= ary;
    age   <= age + 1;
    if ((arx != arx_q || ary != ary_q) && age > 2 && since_ar > 3 && since_vs > 2) begin
      midframe++;
      $display("FAIL: ARX:ARY moved to %0d:%0d %0d clocks after VS rose", arx, ary, since_vs);
    end
  end

  reg     watch = 1'b0;
  integer flips = 0;
  always @(posedge clk) if (watch && !square(arx, ary, 480)) flips++;

  task automatic frames(input integer n);
    integer i;
    for (i = 0; i < n; i++) begin
      @(posedge clk iff (ce && vs && !vs_q));
    end
    @(posedge clk);
  endtask
  task automatic mode(input [12:0] ht, input [12:0] ha, input [12:0] vt, input [12:0] va,
                      input [12:0] vfp, input [12:0] vsw, input bit c);
    nHT = ht; nHA = ha; nVT = vt; nVA = va; nVFP = vfp; nVSW = vsw; ncoinc = c;
    frames(4);
  endtask
  task automatic options(input string m, input integer n);
    integer k;
    ar = 3'd0;
    repeat (4) @(posedge clk);
    check(square(arx, ary, n), $sformatf("%0s: Original gives %0d:%0d (want the ratio 640:%0d)", m, arx, ary, n));
    for (k = 1; k <= 3; k++) begin
      ar = 3'(k);
      repeat (4) @(posedge clk);
      check(arx == ((k == 1) ? 12'd3 : 12'(k - 1)) && ary == 12'd0,
            $sformatf("%0s: option %0d gives %0d:%0d (want %0d:0)", m, k, arx, ary, (k == 1) ? 3 : k - 1));
    end
    ar = 3'd0;
    repeat (4) @(posedge clk);
  endtask
  task automatic freak0(input string m, input integer n);
    frames(2);
    check(!varx[12] && !vary[12] && square(varx[11:0], vary[11:0], n),
          $sformatf("%0s: video_freak Scale 0 gives %0d:%0d (want the ratio 640:%0d passed through)",
                    m, varx[11:0], vary[11:0], n));
  endtask
  task automatic freak(input string m, input [2:0] s, input [11:0] wx, input [11:0] wy);
    scale = s;
    frames(2);
    check(varx == {1'b1, wx} && vary == {1'b1, wy},
          $sformatf("%0s: video_freak Scale %0d gives %0d:%0d%0s (want %0dx%0d integer)", m, s,
                    varx[11:0], vary[11:0], varx[12] ? " (integer)" : "", wx, wy));
    scale = 3'd0;
  endtask

  initial begin
    repeat (3) @(posedge clk);
    check(ar == 3'd0 && square(arx, ary, 400), $sformatf("power-up: %0d:%0d (want the ratio 640:400)", arx, ary));

    // ---- 640x400 at 24 kHz (848 x 440; NP2kai bios/bios18.c gdcmastersync[1]) ----
    // also the 200-line mode, whose raster is this one (see the header)
    frames(4);
    options("640x400 24 kHz (and the 200-line mode)", 400);
    freak0("640x400 24 kHz", 400);
    freak("640x400 24 kHz", 3'd1, 12'd1280, 12'd800);
    freak("640x400 24 kHz", 3'd2, 12'd1280, 12'd800);
    freak("640x400 24 kHz", 3'd3, 12'd1280, 12'd800);

    mode(13'd800, 13'd640, 13'd525, 13'd480, 13'd10, 13'd2, 1'b0);
    options("640x480", 480);
    freak0("640x480", 480);
    freak("640x480", 3'd1, 12'd1280, 12'd960);
    freak("640x480", 3'd2, 12'd1280, 12'd960);
    freak("640x480", 3'd3, 12'd1280, 12'd960);

    watch = 1'b1;
    ncut = 1'b1;
    frames(1);
    ncut = 1'b0;
    frames(3);
    watch = 1'b0;
    check(flips == 0, $sformatf("640x480 around a cut frame: left 640:480 on %0d clock(s)", flips));

    flips = 0;
    watch = 1'b1;
    nblank = 1'b1;
    frames(4);
    nblank = 1'b0;
    frames(3);
    watch = 1'b0;
    check(flips == 0, $sformatf("640x480 around 4 frames with no DE line: left 640:480 on %0d clock(s)", flips));

    mode(13'd800, 13'd640, 13'd525, 13'd480, 13'd0, 13'd2, 1'b1);
    check(square(arx, ary, 480), $sformatf("640x480, coincident VS: %0d:%0d (want the ratio 640:480)", arx, ary));

    mode(13'd848, 13'd640, 13'd488, 13'd448, 13'd7, 13'd8, 1'b0);
    options("640x448", 448);
    freak0("640x448", 448);
    freak("640x448", 3'd1, 12'd1280, 12'd896);
    freak("640x448", 3'd2, 12'd1280, 12'd896);
    freak("640x448", 3'd3, 12'd1280, 12'd896);

    il = 1'b1;
    mode(13'd785, 13'd640, 13'd278, 13'd240, 13'd20, 13'd3, 1'b0);
    options("480i, 240-line fields", 480);
    freak0("480i, 240-line fields", 480);
    il = 1'b0;

    mode(13'd800, 13'd640, 13'd449, 13'd400, 13'd13, 13'd2, 1'b0);
    options("640x400 31 kHz", 400);

    mode(13'd848, 13'd640, 13'd440, 13'd200, 13'd7, 13'd8, 1'b0);
    options("640x200 rows", 200);

    mode(13'd800, 13'd640, 13'd525, 13'd480, 13'd10, 13'd2, 1'b0);
    check(square(arx, ary, 480), $sformatf("640x480 again: %0d:%0d (want the ratio 640:480)", arx, ary));
    flips = 0;
    watch = 1'b1;
    mode(13'd8, 13'd4, 13'd4200, 13'd4150, 13'd10, 13'd4, 1'b0);
    watch = 1'b0;
    check(flips == 0, $sformatf("a 4150-line raster: left 640:480 on %0d clock(s)", flips));

    check(midframe == 0, $sformatf("ARX:ARY moved away from a frame boundary %0d time(s)", midframe));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_ASPECT: %0d check(s) failed", errors);
    $display("TB_PC9821_ASPECT: PASS");
    $finish;
  end
endmodule
