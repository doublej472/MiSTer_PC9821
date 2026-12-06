`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PAL256_EQUIV: the PEGC 256-colour palette held ONCE, as three true dual-port 256x8 lanes in pc9821_gfx_palette (port A the CPU write and the 0xAA/0xAC/0xAE read-back at the 0xA8 index, port B the dot read), is cycle-for-cycle identical to the two copies it replaces - pc9821_gfx_palette as of 8c2bb1f2 (pc9821_gfx_palette_ref.sv, the dot-path copy) beside pc9821_crtc's read-back copy as of 8c2bb1f2 (transcribed below) - on every output (colour, colour256 and the read-back) over 200,000 clk_sys of random palette traffic in which a 256-colour write never follows a palette-port write or an index change on the very next clk_sys (the guest's shape, which pc9821_crtc asserts: its 0xA8 index moves only on its own I/O write and two palette-port I/O writes are never on consecutive clk_sys), with the dot index forced onto the written entry half the time. It also PINS the read-during-write behaviour by value (the owner's decision, the pre-change behaviour): a dot that reads the entry the CPU writes in the same clk_sys gets the PRE-WRITE byte and the next dot the new one, and the read-back register taken in the write's own clk_sys holds the pre-write byte; a new-data read on either port fails it.
//
module tb_pc9821_pal256_equiv;
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg  [7:0]  idx = 8'd0;
  reg         mode16 = 1'b1;
  reg  [31:0] dig = 32'h3715_2604;
  reg         we = 1'b0;
  reg  [3:0]  widx = 4'd0;
  reg  [1:0]  wchan = 2'd0;
  reg  [3:0]  wdata = 4'd0;
  reg         p256_we = 1'b0;
  reg  [7:0]  p256_widx = 8'd0;
  reg  [1:0]  p256_wchan = 2'd0;
  reg  [7:0]  p256_wdata = 8'd0;
  reg  [7:0]  idx256 = 8'd0;

  // ==== DUT ====
  wire [11:0] d_colour;
  wire [23:0] d_colour256, d_rdata;
  pc9821_gfx_palette dut (
      .clk(clk), .idx(idx), .mode16(mode16), .dig(dig),
      .we(we), .widx(widx), .wchan(wchan), .wdata(wdata), .colour(d_colour),
      .p256_we(p256_we), .p256_widx(p256_widx), .p256_wchan(p256_wchan),
      .p256_wdata(p256_wdata), .idx256(idx256), .colour256(d_colour256),
      .p256_rdata(d_rdata));

  wire [11:0] r_colour;
  wire [23:0] r_colour256;
  pc9821_gfx_palette_ref ref0 (
      .clk(clk), .idx(idx), .mode16(mode16), .dig(dig),
      .we(we), .widx(widx), .wchan(wchan), .wdata(wdata), .colour(r_colour),
      .p256_we(p256_we), .p256_widx(p256_widx), .p256_wchan(p256_wchan),
      .p256_wdata(p256_wdata), .idx256(idx256), .colour256(r_colour256));
  reg [7:0] pal256_g [0:255];
  reg [7:0] pal256_r [0:255];
  reg [7:0] pal256_b [0:255];
  reg [7:0] pal256_g_q, pal256_r_q, pal256_b_q;
  wire [23:0] r_rdata = {pal256_b_q, pal256_r_q, pal256_g_q};
  integer pal256_i;
  initial begin
    for (pal256_i = 0; pal256_i < 256; pal256_i = pal256_i + 1) begin
      pal256_g[pal256_i] = 8'h00;
      pal256_r[pal256_i] = 8'h00;
      pal256_b[pal256_i] = 8'h00;
    end
    pal256_g_q = 8'h00;
    pal256_r_q = 8'h00;
    pal256_b_q = 8'h00;
  end
  always @(posedge clk) begin
    if (p256_we && p256_wchan == 2'd0) pal256_g[p256_widx] <= p256_wdata;
    if (p256_we && p256_wchan == 2'd1) pal256_r[p256_widx] <= p256_wdata;
    if (p256_we && p256_wchan == 2'd2) pal256_b[p256_widx] <= p256_wdata;
  end
  always @(posedge clk) begin
    pal256_g_q <= pal256_g[p256_widx];
    pal256_r_q <= pal256_r[p256_widx];
    pal256_b_q <= pal256_b[p256_widx];
  end

  // ==== CHECKS ====
  integer errors = 0;
  integer cycles = 0;
  integer wr_hits = 0;
  always @(negedge clk) begin
    cycles = cycles + 1;
    if ({d_colour, d_colour256, d_rdata} !== {r_colour, r_colour256, r_rdata}) begin
      errors = errors + 1;
      if (errors <= 10)
        $display("MISMATCH @%0t: colour %03x/%03x colour256 %06x/%06x read-back %06x/%06x",
                 $time, d_colour, r_colour, d_colour256, r_colour256, d_rdata, r_rdata);
    end
  end

  // ==== STIMULUS ====
  integer seed = 32'h0A5E_256C;
  integer n;
  reg     prev_wr;
  reg [7:0] hot [0:3];
  task automatic pin(input [23:0] got, input [23:0] want, input [8*72-1:0] what);
    begin
      if (got !== want) begin
        errors = errors + 1;
        $display("FAIL %0s: %06x, want %06x", what, got, want);
      end else
        $display("ok   %0s: %06x", what, got);
    end
  endtask

  initial begin
    hot[0] = 8'h00; hot[1] = 8'h5C; hot[2] = 8'hA3; hot[3] = 8'hFF;
    repeat (4) @(negedge clk);

    p256_widx = 8'h5C; @(negedge clk);
    p256_we = 1'b1; p256_wchan = 2'd0; p256_wdata = 8'h11; @(negedge clk); p256_we = 1'b0; @(negedge clk);
    p256_we = 1'b1; p256_wchan = 2'd1; p256_wdata = 8'h22; @(negedge clk); p256_we = 1'b0; @(negedge clk);
    p256_we = 1'b1; p256_wchan = 2'd2; p256_wdata = 8'h33; @(negedge clk); p256_we = 1'b0;
    idx256 = 8'h5C;
    repeat (3) @(negedge clk);
    pin(d_colour256, 24'h221133, "entry 5C before the rewrite (dot)");
    pin(d_rdata,     24'h332211, "entry 5C before the rewrite (read-back)");
    p256_we = 1'b1; p256_wchan = 2'd0; p256_wdata = 8'h99;
    @(negedge clk);
    p256_we = 1'b0;
    pin(d_colour256, 24'h221133, "dot read in the write's own clk_sys: the pre-write byte");
    pin(d_rdata,     24'h332211, "read-back taken in the write's own clk_sys: the pre-write byte");
    @(negedge clk);
    pin(d_colour256, 24'h229933, "the next dot: the new byte");
    pin(d_rdata,     24'h332299, "the read-back one clk_sys later: the new byte");

    prev_wr = 1'b0;
    for (n = 0; n < 200000; n = n + 1) begin
      @(negedge clk);
      p256_we = 1'b0;
      we = 1'b0;
      if (!prev_wr && (($random(seed) & 3) == 0)) begin
        p256_we = 1'b1;
        p256_wchan = {$random(seed)} % 3;
        p256_wdata = $random(seed);
        prev_wr = 1'b1;
      end else begin
        prev_wr = 1'b0;
        if (($random(seed) & 7) == 0) begin
          p256_widx = (($random(seed) & 1) != 0) ? hot[$random(seed) & 3] : $random(seed);
          prev_wr = 1'b1;
        end
      end
      idx256 = (($random(seed) & 1) != 0) ? p256_widx : $random(seed);
      if (p256_we && (idx256 == p256_widx)) wr_hits = wr_hits + 1;
      idx = $random(seed);
      if (($random(seed) & 15) == 0) begin
        we = 1'b1; widx = $random(seed); wchan = {$random(seed)} % 3; wdata = $random(seed);
      end
      if (($random(seed) & 255) == 0) mode16 = ~mode16;
      if (($random(seed) & 1023) == 0) dig = $random(seed);
    end
    @(negedge clk);
    p256_we = 1'b0; we = 1'b0;
    repeat (4) @(negedge clk);

    // ==== VERDICT ====
    $display("NOTE pal256_equiv: %0d cycles compared, %0d writes read by the dot in their own clk_sys",
             cycles, wr_hits);
    if (wr_hits < 1000) begin
      errors = errors + 1;
      $display("FAIL: only %0d same-entry write/dot collisions; the stimulus does not cover them", wr_hits);
    end
    if (errors == 0) begin
      $display("TB_PC9821_PAL256_EQUIV: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_PAL256_EQUIV: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_PAL256_EQUIV: TIMEOUT");
  end
endmodule
