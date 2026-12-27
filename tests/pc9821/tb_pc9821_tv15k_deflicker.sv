`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// The 15 kHz interlacer's vertical deflicker (pc9821_interlacer deflicker input) removes 28.2 Hz interline flicker on 2x2 and 3x3 PC-98 dithering without adding ring latency or affecting 240p: Off reproduces raw 480i bit-exact; Low (causal 2-tap [1,1]/2) eliminates 2x2 field difference and clamps y=0 cleanly; High (causal 3-tap [1,2,1]/4) eliminates 2x2 field difference, cuts 3x3 dot swing by 73%, and clamps y=0/y=1 cleanly; 240p (prog=1) auto-bypasses deflicker so 200-line graphics keep full brightness; and a mid-frame change applies only at the next frame start.

module tb_pc9821_tv15k_deflicker;
  initial begin
    #5_000_000_000_000;
    $fatal(1, "TB_PC9821_TV15K_DEFLICKER: watchdog timeout");
  end
  reg clk = 1'b0;
  always #10133 clk = ~clk; // ~49.342 MHz

  // 32-of-75 source dot enable (matches pc9821_video_out 15 kHz)
  reg [6:0] vacc = 7'd0;
  wire [7:0] vsum = {1'b0, vacc} + 8'd32;
  wire ce = (vsum >= 8'd75);
  always @(posedge clk) vacc <= ce ? 7'(vsum - 8'd75) : vsum[6:0];

  // BIOS 24 kHz 848x440 (640x400 active)
  localparam [9:0] HT = 10'd848, HA = 10'd640, VT = 10'd440, VA = 10'd400;
  localparam [9:0] VFP = 10'd7, VSW = 10'd8;
  reg [9:0] hx = 10'd0, vy = 10'd0;
  reg [3:0] fr = 4'd0;
  reg       r_vs = 1'b1, r_de = 1'b0;
  reg [3:0] r_r = 4'd0, r_g = 4'd0, r_b = 4'd0;
  reg       mode_200 = 1'b0;

  // Deterministic pattern bands:
  //   y = 0..19   : solid distinct colors per line (tests y=0, y=1 top-edge clamp against bottom-of-frame=15!)
  //   y = 20..79  : 2x2 50% checkerboard (0 and 15)
  //   y = 80..139 : 2x2 25% dot (15 at y%2==0 && x%2==0, else 0)
  //   y = 140..259: 3x3 1/9 dot (15 at y%3==0 && x%3==0, else 0)
  //   y = 260..399: solid bright 15 (so bottom of frame is 15, catching any un-clamped y=0/y=1 wrap!)
  function automatic [11:0] pix_at(input [9:0] x, input [9:0] y, input bit m200);
    reg [3:0] v;
    if (m200) begin
      v = y[0] ? 4'd0 : 4'd15;
      pix_at = {v, v, v};
    end else if (y < 10'd20) begin
      v = (y == 10'd0) ? 4'd2 : (y == 10'd1) ? 4'd10 : 4'd6;
      pix_at = {v, 4'd15 - v, y[3:0]};
    end else if (y < 10'd80) begin
      v = (x[0] ^ y[0]) ? 4'd15 : 4'd0;
      pix_at = {v, 4'd15 - v, v};
    end else if (y < 10'd140) begin
      v = (!x[0] && !y[0]) ? 4'd15 : 4'd0;
      pix_at = {v, v, 4'd0};
    end else if (y < 10'd260) begin
      v = ((x % 10'd3 == 10'd0) && (y % 10'd3 == 10'd0)) ? 4'd15 : 4'd0;
      pix_at = {4'd0, v, v};
    end else begin
      pix_at = 12'hFFF;
    end
  endfunction

  reg [11:0] c_now;
  always @(posedge clk) if (ce) begin
    hx <= (hx == HT - 10'd1) ? 10'd0 : hx + 10'd1;
    if (hx == HT - 10'd1) begin
      vy <= (vy == VT - 10'd1) ? 10'd0 : vy + 10'd1;
      if (vy == VT - 10'd1) fr <= fr + 4'd1;
    end
    c_now = pix_at(hx, vy, mode_200);
    r_vs <= ~((vy >= VA + VFP) && (vy < VA + VFP + VSW));
    r_de <= (hx < HA) && (vy < VA);
    r_r  <= c_now[11:8];
    r_g  <= c_now[7:4];
    r_b  <= c_now[3:0];
  end

  // ==== DUT ====
  reg       prog = 1'b0;
  reg [1:0] deflicker = 2'd0;
  wire      ce_out, hs_out, vs_out, de_out, field, prog_out;
  wire [7:0] r_out, g_out, b_out;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_interlacer #(.POOL(1'b0)) dut (
    .clk(clk), .ce(ce), .r_in(r_r), .g_in(r_g), .b_in(r_b),
    .vs_in(r_vs), .de_in(r_de), .prog(prog), .deflicker(deflicker),
    .h_off(4'd0), .v_off(4'd0),
    .prog_out(prog_out), .ce_out(ce_out),
    .r_out(r_out), .g_out(g_out), .b_out(b_out),
    .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out), .field(field),
    .pool_own(1'b0), .pool_we(1'b0), .pool_waddr(11'd0), .pool_wdata(27'd0),
    .pool_raddr(11'd0), .pool_q()
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // Capture two consecutive fields into fbuf[0] (field=0, odd lines) and fbuf[1] (field=1, even lines)
  reg [11:0] fbuf [0:1][0:199][0:639];
  reg        vs_q = 1'b1, de_q = 1'b0;
  integer    de_ln = 0, de_x = 0, cap_f = 0;
  reg        capturing = 1'b0;
  integer    fields_done = 0;

  always @(posedge clk) if (ce_out) begin
    if (vs_q && !vs_out) begin // VSYNC fall (active-low)
      de_ln <= 0;
      de_x  <= 0;
      cap_f <= field ? 1 : 0;
    end
    if (de_out) begin
      if (capturing && de_ln >= 20 && de_ln < 220 && de_x < 640)
        fbuf[cap_f][de_ln - 20][de_x] <= {r_out[7:4], g_out[7:4], b_out[7:4]};
      de_x <= de_x + 1;
    end
    if (!de_out && de_q) begin
      de_x <= 0;
      if (de_ln == 239 && capturing) fields_done <= fields_done + 1;
      de_ln <= de_ln + 1;
    end
    vs_q <= vs_out;
    de_q <= de_out;
  end

  function automatic [3:0] df_ch(input [3:0] p2, input [3:0] p1, input [3:0] c, input [1:0] df);
    case (df)
      2'd1: df_ch = 4'(({1'b0, p1} + {1'b0, c} + 5'd1) >> 1);
      2'd2: df_ch = 4'(({2'b0, p2} + {1'b0, p1, 1'b0} + {2'b0, c} + 6'd2) >> 2);
      default: df_ch = c;
    endcase
  endfunction

  function automatic [11:0] expect_pix(input integer x, input integer y, input [1:0] df, input bit m200);
    reg [11:0] c0, c1, c2;
    reg [1:0] eff;
    eff = m200 ? 2'd0 : df;
    c0 = pix_at(10'(x), 10'(y), m200);
    c1 = (y == 0) ? c0 : pix_at(10'(x), 10'(y - 1), m200);
    c2 = (y == 0) ? c0 : (y == 1) ? c1 : pix_at(10'(x), 10'(y - 2), m200);
    expect_pix = {
      df_ch(c2[11:8], c1[11:8], c0[11:8], eff),
      df_ch(c2[7:4],  c1[7:4],  c0[7:4],  eff),
      df_ch(c2[3:0],  c1[3:0],  c0[3:0],  eff)
    };
  endfunction

  // ==== CHECKS ====
  integer errors = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin $display("FAIL: %0s", what); errors++; end
    else $display("  ok   %0s", what);
  endtask

  task automatic capture_pair;
    begin
      repeat (3) @(negedge vs_out);
      fields_done = 0;
      capturing = 1'b1;
      while (fields_done < 2) @(posedge clk);
      capturing = 1'b0;
    end
  endtask

  integer f, k, x, y, bad, diff_2x2, max_3x3, min_3x3;
  reg [11:0] w, g0, g1;

  initial begin
    // 1) Off (2'd0): raw 480i exact
    prog = 1'b0; mode_200 = 1'b0; deflicker = 2'd0;
    capture_pair();
    bad = 0;
    for (f = 0; f < 2; f++)
      for (k = 0; k < 200; k++)
        for (x = 0; x < 640; x++) begin
          y = 2 * k + (f == 1 ? 0 : 1);
          w = expect_pix(x, y, 2'd0, 1'b0);
          if (fbuf[f][k][x] !== w) bad++;
        end
    check(bad == 0, $sformatf("Off: all 256000 pixels across both fields match raw 480i (%0d bad)", bad));

    // 2) Low (2'd1, [1,1]/2): exact + zero field difference on 2x2 patterns + y=0 clamp
    deflicker = 2'd1;
    capture_pair();
    bad = 0; diff_2x2 = 0;
    for (f = 0; f < 2; f++)
      for (k = 0; k < 200; k++)
        for (x = 0; x < 640; x++) begin
          y = 2 * k + (f == 1 ? 0 : 1);
          w = expect_pix(x, y, 2'd1, 1'b0);
          if (fbuf[f][k][x] !== w) begin
            if (bad < 5) $display("  Low mismatch f=%0d k=%0d x=%0d (y=%0d): got %03x want %03x", f, k, x, y, fbuf[f][k][x], w);
            bad++;
          end
        end
    for (k = 12; k < 68; k++)
      if (k != 40)
        for (x = 0; x < 640; x++)
          if (fbuf[0][k][x] !== fbuf[1][k][x]) diff_2x2++;
    check(bad == 0, $sformatf("Low [1,1]/2: all 256000 pixels exact including y=0 clamp (%0d bad)", bad));
    check(diff_2x2 == 0, $sformatf("Low [1,1]/2: zero field-to-field flicker on 2x2 checkerboard & 25%% dot (%0d diffs)", diff_2x2));

    // 3) High (2'd2, [1,2,1]/4): exact + zero 2x2 flicker + 73% swing reduction on 3x3 dot (peak 8, min 4 vs 15)
    deflicker = 2'd2;
    capture_pair();
    bad = 0; diff_2x2 = 0; max_3x3 = 0; min_3x3 = 15;
    for (f = 0; f < 2; f++)
      for (k = 0; k < 200; k++)
        for (x = 0; x < 640; x++) begin
          y = 2 * k + (f == 1 ? 0 : 1);
          w = expect_pix(x, y, 2'd2, 1'b0);
          if (fbuf[f][k][x] !== w) begin
            if (bad < 5) $display("  High mismatch f=%0d k=%0d x=%0d (y=%0d): got %03x want %03x", f, k, x, y, fbuf[f][k][x], w);
            bad++;
          end
        end
    for (k = 12; k < 68; k++)
      if (k != 40)
        for (x = 0; x < 640; x++)
          if (fbuf[0][k][x] !== fbuf[1][k][x]) diff_2x2++;
    for (k = 72; k < 128; k++)
      for (x = 0; x < 640; x++) begin
        g0 = fbuf[0][k][x]; g1 = fbuf[1][k][x];
        if (integer'(g0[7:4]) > max_3x3) max_3x3 = integer'(g0[7:4]);
        if (integer'(g1[7:4]) > max_3x3) max_3x3 = integer'(g1[7:4]);
        if (x % 3 == 0) begin
          if (integer'(g0[7:4]) > 0 && integer'(g0[7:4]) < min_3x3) min_3x3 = integer'(g0[7:4]);
          if (integer'(g1[7:4]) > 0 && integer'(g1[7:4]) < min_3x3) min_3x3 = integer'(g1[7:4]);
        end
      end
    check(bad == 0, $sformatf("High [1,2,1]/4: all 256000 pixels exact including y=0/y=1 clamp (%0d bad)", bad));
    check(diff_2x2 == 0, $sformatf("High [1,2,1]/4: zero field-to-field flicker on 2x2 patterns (%0d diffs)", diff_2x2));
    check(max_3x3 == 8 && min_3x3 == 4, $sformatf("High [1,2,1]/4: 3x3 1/9 dot attenuated 15 -> [4..8] (got [%0d..%0d], swing 4 vs 15 = -73%%)", min_3x3, max_3x3));

    // 3b) Unused code 2'd3 acts as Off (raw 480i exact)
    deflicker = 2'd3;
    capture_pair();
    bad = 0;
    for (f = 0; f < 2; f++)
      for (k = 0; k < 200; k++)
        for (x = 0; x < 640; x++) begin
          y = 2 * k + (f == 1 ? 0 : 1);
          if (fbuf[f][k][x] !== expect_pix(x, y, 2'd0, 1'b0)) bad++;
        end
    check(bad == 0, $sformatf("Unused code 2'd3: matches Off raw 480i bit-exact (%0d bad)", bad));

    // 4) 240p (prog=1) with 200-line graphics (even=15, odd=0) and deflicker=High: MUST auto-bypass!
    prog = 1'b1; mode_200 = 1'b1; deflicker = 2'd2;
    capture_pair();
    bad = 0;
    for (k = 0; k < 200; k++)
      for (x = 0; x < 640; x++)
        if (fbuf[0][k][x] !== 12'hFFF) bad++;
    check(prog_out && !field && bad == 0, $sformatf("240p auto-bypass: prog_out=1 field=0 and even lines keep full FFF with deflicker=High (%0d bad)", bad));

    // 5) Mid-frame switch (Off -> High at vy==200): in-progress frame finishes tear-free with Off, next frame is High
    prog = 1'b0; mode_200 = 1'b0; deflicker = 2'd0;
    repeat (3) @(negedge vs_out);
    fields_done = 0; capturing = 1'b1;
    while (vy != 10'd200) @(posedge clk);
    deflicker = 2'd2;
    while (fields_done < 1) @(posedge clk);
    capturing = 1'b0;
    bad = 0;
    for (k = 0; k < 200; k++)
      for (x = 0; x < 640; x++) begin
        y = 2 * k + (cap_f == 1 ? 0 : 1);
        if (fbuf[cap_f][k][x] !== expect_pix(x, y, 2'd0, 1'b0)) bad++;
      end
    check(bad == 0, $sformatf("Mid-frame switch Off->High: in-progress frame finishes tear-free with Off (%0d bad)", bad));
    fields_done = 0; capturing = 1'b1;
    while (fields_done < 1) @(posedge clk);
    capturing = 1'b0;
    bad = 0;
    for (k = 0; k < 200; k++)
      for (x = 0; x < 640; x++) begin
        y = 2 * k + (cap_f == 1 ? 0 : 1);
        if (fbuf[cap_f][k][x] !== expect_pix(x, y, 2'd2, 1'b0)) bad++;
      end
    check(bad == 0, $sformatf("Mid-frame switch Off->High: next frame cleanly takes High (%0d bad)", bad));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_TV15K_DEFLICKER: %0d check(s) failed", errors);
    $display("TB_PC9821_TV15K_DEFLICKER: PASS");
    $finish;
  end
endmodule
