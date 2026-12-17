`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// pc9821_video_cleaner inverts HSYNC and VSYNC from the first clock, the value the framework's video_cleaner polarity fixer settles to for an active-low sync whose every pulse is shorter than the inactive phases on both sides of it (the only sync the core feeds it), and is otherwise output-identical to it as z486_mister.sv wires it (HBlank/VBlank tied 0, interlace and f1 driven): VGA_R/G/B, VGA_HS, VGA_VS and DE_out match upstream on every clock once upstream has seen each sync's first leading edge and two HSYNC leading edges after VSYNC's, with arbitrarily long inactive phases, stuck syncs, ce_pix gaps, and interlace and f1 changing at random (so VSYNC passes unaligned exactly where upstream's interlaced odd field passes it); from the first clock, before the first sync pulse (where upstream passes the idle-high sync through uninverted), and for a pulse longer than the inactive phases around it (which flips upstream's output), the copy's outputs are the fixed inversion. FAIL-FIRST: the copy with upstream's polarity detectors passes the idle-high sync through uninverted until the first sync pulse.

module tb_pc9821_video_cleaner_equiv;
  reg clk = 0;
  always #5 clk = ~clk;

  localparam integer LONG = 4096;

  reg        ce_pix = 0;
  reg  [7:0] r = 0, g = 0, b = 0;
  reg        hsync = 1, vsync = 1, de = 0, il = 0, f1 = 0;

  // ==== DUT ====
  wire [7:0] ur, ug, ub, cr, cg, cb;
  wire       uhs, uvs, ude, chs, cvs, cde;

  /* verilator lint_off PINCONNECTEMPTY */
  video_cleaner upstream (
    .clk_vid(clk), .ce_pix(ce_pix), .R(r), .G(g), .B(b), .HSync(hsync), .VSync(vsync),
    .HBlank(1'b0), .VBlank(1'b0), .DE_in(de), .interlace(il), .f1(f1),
    .VGA_R(ur), .VGA_G(ug), .VGA_B(ub), .VGA_VS(uvs), .VGA_HS(uhs), .VGA_DE(),
    .HBlank_out(), .VBlank_out(), .DE_out(ude));
  /* verilator lint_on PINCONNECTEMPTY */
  pc9821_video_cleaner copy (
    .clk_vid(clk), .ce_pix(ce_pix), .R(r), .G(g), .B(b), .HSync(hsync), .VSync(vsync),
    .DE_in(de), .interlace(il), .f1(f1), .VGA_R(cr), .VGA_G(cg), .VGA_B(cb), .VGA_VS(cvs), .VGA_HS(chs), .DE_out(cde));

  // Upstream's output path (sys/video_cleaner.sv:58-77) with its fixers held at the settled pol = 1.
  reg [7:0] mr = 0, mg = 0, mb = 0;
  reg       mhs = 0, mvs = 0, mde = 0;
  always @(posedge clk) if (ce_pix) begin
    mhs <= ~hsync;
    {mr, mg, mb, mde} <= {r, g, b, de};
    if (il & f1) mvs <= ~vsync;
    else if (~mhs & ~hsync) mvs <= ~vsync;
  end

  // ==== STIMULUS ====
  int unsigned seed = 32'hC1EA_0001;
  function automatic int unsigned rnd();
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
    return seed;
  endfunction

  bit plant;
  int mism = 0, mism_model = 0, checked = 0, hs_edges = 0, vs_edges = 0, mism_plant = 0, pre = 0, pre_up = 0;

  // Each active (low) phase shorter than the inactive (high) phases on both sides of it, as every source into the cleaner drives it.
  task automatic phase_len(inout int prev, output int act, output int inact);
    case (rnd() % 8)
      0, 1, 2: begin act = 1 + rnd() % 64;   inact = 70 + rnd() % 900; end
      3, 4:    begin act = 1 + rnd() % (LONG - 1); inact = LONG + rnd() % (4 * LONG); end
      5:       begin act = LONG - 2 + rnd() % 2; inact = LONG + rnd() % (6 * LONG); end
      6:       begin act = 1 + rnd() % 200; inact = act + 1 + rnd() % 200; end
      default: begin act = 1 + rnd() % 16;  inact = 8 * LONG + rnd() % (2 * LONG); end
    endcase
    if (act >= prev) act = (prev > 1) ? prev - 1 : 1;
    if (plant) begin act = 300 + rnd() % 2000; inact = 1 + rnd() % 200; end
    prev = inact;
  endtask

  initial begin : hs_proc
    int a, i, p = 1000;
    repeat (1000) @(posedge clk);
    forever begin
      phase_len(p, a, i);
      hsync = 1'b0; repeat (a) @(posedge clk);
      hsync = 1'b1; repeat (i) @(posedge clk);
      hs_edges++;
    end
  end
  initial begin : vs_proc
    int a, i, p = 3000;
    repeat (3000) @(posedge clk);
    forever begin
      phase_len(p, a, i);
      vsync = 1'b0; repeat (a) @(posedge clk);
      vsync = 1'b1; repeat (i) @(posedge clk);
      vs_edges++;
    end
  end
  always @(posedge clk) begin
    ce_pix <= (rnd() % 5) != 0;
    r <= 8'(rnd()); g <= 8'(rnd()); b <= 8'(rnd()); de <= rnd() % 2;
    if (rnd() % 4096 == 0) il <= ~il;
    if (rnd() % 512 == 0) f1 <= ~f1;
  end

  // Upstream has settled once it has seen VSYNC's first leading edge and two HSYNC leading edges after it.
  reg hs_q = 1, vs_q = 1, vs_seen = 0;
  int hs_after_vs = 0;
  always @(posedge clk) begin
    hs_q <= hsync; vs_q <= vsync;
    if (vs_q & ~vsync) vs_seen <= 1'b1;
    if (vs_seen && hs_q && !hsync && hs_after_vs < 8) hs_after_vs++;
  end

  // ==== CHECKS ====
  int cycles = 0;
  always @(negedge clk) begin
    cycles++;
    if (cycles > 2) begin
      if ({mr, mg, mb, mhs, mvs, mde} !== {cr, cg, cb, chs, cvs, cde}) begin
        mism_model++;
        if (mism_model <= 5)
          $display("NOT THE FIXED INVERSION cycle %0d (plant %0d): hs %b vs %b, copy hs %b vs %b, expected hs %b vs %b",
                   cycles, plant, hsync, vsync, chs, cvs, mhs, mvs);
      end
      if (hs_after_vs == 0 && cycles > 8) begin
        pre++;
        if ({uhs, uvs} !== {chs, cvs}) pre_up++;
      end
    end
    if (plant) begin
      if ({ur, ug, ub, uhs, uvs, ude} !== {cr, cg, cb, chs, cvs, cde}) mism_plant++;
    end else if (hs_after_vs >= 2) begin
      checked++;
      if ({ur, ug, ub, uhs, uvs, ude} !== {cr, cg, cb, chs, cvs, cde}) begin
        mism++;
        if (mism <= 5)
          $display("MISMATCH cycle %0d: upstream rgb %h%h%h hs %b vs %b de %b / copy rgb %h%h%h hs %b vs %b de %b",
                   cycles, ur, ug, ub, uhs, uvs, ude, cr, cg, cb, chs, cvs, cde);
      end
    end
  end

  // ==== VERDICT ====
  initial begin
    plant = 1'b0;
    repeat (3_000_000) @(posedge clk);
    $display("video_cleaner_equiv: %0d clocks compared with upstream, %0d HSYNC and %0d VSYNC periods, %0d mismatches",
             checked, hs_edges, vs_edges, mism);
    $display("video_cleaner_equiv: %0d clocks before upstream settles, upstream's syncs differ on %0d of them",
             pre, pre_up);
    // The planted waveform: a pulse longer than the inactive phases around it flips upstream, not the copy.
    plant = 1'b1;
    repeat (40 * LONG) @(posedge clk);
    $display("video_cleaner_equiv: planted waveform (pulse longer than the inactive phases): upstream differs on %0d clocks",
             mism_plant);
    $display("video_cleaner_equiv: %0d clocks off the fixed inversion", mism_model);
    if (pre_up == 0)
      $fatal(1, "TB_PC9821_VIDEO_CLEANER_EQUIV: FAIL (upstream's unsettled start did not differ from the inversion)");
    if (mism_plant == 0)
      $fatal(1, "TB_PC9821_VIDEO_CLEANER_EQUIV: FAIL (the planted waveform did not flip upstream)");
    if (mism == 0 && mism_model == 0 && hs_edges > 100 && vs_edges > 100) begin
      $display("TB_PC9821_VIDEO_CLEANER_EQUIV: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_VIDEO_CLEANER_EQUIV: FAIL (%0d mismatches with upstream, %0d off the inversion)", mism, mism_model);
  end
endmodule
