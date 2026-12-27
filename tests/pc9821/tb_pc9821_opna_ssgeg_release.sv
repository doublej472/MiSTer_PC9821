`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608's SSG-EG release starts from the level that was sounding, through the -86 board's ports: when a key-off finds the operator's SSG-EG output inverted, the attenuation continues from the inverted level (512 - eg) instead of jumping to the uninverted one (YM2608-LLE fmopna_impl.c:1578 `int level = (okon && !kon) ? chip->eg_level_ssg[1] : chip->eg_level[1][21];`). FAIL-FIRST: before the LOCAL FIX (SSG-EG release) in jt12_eg the release of an inverted envelope held at 512 (inaudible) jumped to 0, full volume.
//
// EXPECTED VALUES. The numbers are the die model's own: the same register writes run through
// YM2608-LLE (`FMOPNA_2608`), its `eg_out` (the attenuation after TL and AM) read once a sample for
// the one keyed operator. `held` is the level before the key-off and `first` the first new one
// after it. jt12 takes one envelope step of 2 (8 with SSG-EG) where the die takes two of 1 (4),
// so the first new level may pass the die's by one die step. From 512 up the die also mutes an SSG-EG
// release at once (first = 1023); the core fades it from there, so that row asks only for a
// level that is not louder than the held one. Rows 08 and 00 are controls that are not inverted.


module tb_pc9821_opna_ssgeg_release;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  wire       smp = dut.u_opna.u_jt08.u_jt12.clk_en && dut.u_opna.u_jt08.u_jt12.zero;
  wire       cen = dut.u_opna.u_jt08.u_jt12.clk_en;
  wire [9:0] att = dut.u_opna.u_jt08.u_jt12.u_eg.u_comb.u_final.eg_limited;

  integer errors = 0;
  integer n, i;

  // ==== CHECKS ====
  // The least attenuation of the 24 slots in each sample: the one keyed operator's, as the
  // others have TL 7F and a released envelope. A new level is recorded while `rec` is set.
  reg [9:0] low = 10'h3FF, level = 10'h3FF;
  reg       rec = 0;
  integer   nlev = 0;
  reg [9:0] lev [0:3];
  always @(posedge clk) if (cen) begin
    if (smp) begin
      level <= low;
      low   <= att;
      if (rec && low != level && nlev < 4) begin
        lev[nlev] <= low;
        nlev      <= nlev + 1;
      end
    end
    else if (att < low) low <= att;
  end

  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    begin
      n = 0;
      while ((dut.wrq_cnt != 0 || dut.dr_state != 2'd0) && n < 2_000_000) begin
        @(posedge clk); n = n + 1;
      end
      if (n >= 2_000_000) begin
        $display("FAIL: the OPNA write queue never drained @ %0t", $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
        @(negedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  // One note: AR 31, SR 0, the given 0x90 and SL/RR, held for 400 samples and released.
  task automatic note(input [7:0] ssg, input [7:0] slrr, input integer held,
                      input integer first, input integer step);
    begin
      opw(8'h80, slrr);
      opw(8'h90, ssg);
      opw(8'h28, 8'h10);
      wait_drain;
      samples(400);
      $display("0x90=%02x 0x80=%02x: held at %0d", ssg, slrr, level);
      if (level != held) begin
        $display("FAIL: 0x90=%02x 0x80=%02x holds at %0d, the die at %0d", ssg, slrr, level, held);
        errors = errors + 1;
      end
      nlev = 0; rec = 1;
      opw(8'h28, 8'h00);
      wait_drain;
      samples(80);
      rec = 0;
      $display("  key-off: %0d new levels, first %0d (the die's %0d)", nlev, lev[0], first);
      if (nlev < 1 || (first == 1023 ? (lev[0] < held) : (lev[0] < first || lev[0] > first + step))) begin
        $display("FAIL: 0x90=%02x 0x80=%02x releases %0d -> %0d, the die %0d -> %0d",
                 ssg, slrr, held, lev[0], held, first);
        errors = errors + 1;
      end
      opw(8'h90, 8'h00);                     // silence it before the next note
      opw(8'h80, 8'h0F);
      wait_drain;
      samples(200);
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    opw(8'hB0, 8'h07); opw(8'hB4, 8'hC0);
    opw(8'h30, 8'h01);
    opw(8'h40, 8'h00); opw(8'h44, 8'h7F); opw(8'h48, 8'h7F); opw(8'h4C, 8'h7F);
    opw(8'h50, 8'h1F); opw(8'h60, 8'h1F); opw(8'h70, 8'h00);
    opw(8'hA4, 8'h22); opw(8'hA0, 8'h69);

    //   0x90   SL/RR  held  first  die step
    opw(8'h60, 8'h00);                       // DR 0: eg stays 0, the inverted output is silent
    note(8'h0C, 8'h08, 512, 1023, 4);
    opw(8'h60, 8'h1F);
    note(8'h0C, 8'h48, 384,  388, 4);
    note(8'h0C, 8'hC8, 128,  132, 4);
    note(8'h0D, 8'h48, 384,  388, 4);
    note(8'h08, 8'h48, 128,  132, 4);
    note(8'h00, 8'h48, 128,  129, 1);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_SSGEG_RELEASE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_SSGEG_RELEASE: FAIL (%0d errors)", errors);
  end

  initial begin
    #1_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_SSGEG_RELEASE: TIMEOUT");
  end
endmodule
