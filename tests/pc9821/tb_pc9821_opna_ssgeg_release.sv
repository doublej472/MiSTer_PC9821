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
  wire       io_rd_wait, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq), .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // FM sample pulse (7.9872 MHz / 144 = 55,466.67 Hz) from public cen_out.
  reg [7:0] cen_div144 = 8'd0;
  wire smp = cen_out && (cen_div144 == 8'd143);
  always @(posedge clk) begin
    if (reset) cen_div144 <= 8'd0;
    else if (cen_out) cen_div144 <= (cen_div144 == 8'd143) ? 8'd0 : (cen_div144 + 8'd1);
  end

  integer errors = 0;
  integer pending_writes = 0;
  integer n, i;

  // ==== CHECKS ====
  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      pending_writes = pending_writes + 1;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    integer need_cen;
    begin
      need_cen = (pending_writes + 2) * 230;
      n = 0;
      while (n < need_cen) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
      pending_writes = 0;
    end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
        @(posedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  task automatic measure_peak(input integer count, output integer pk);
    integer k, v;
    begin
      pk = 0; k = 0;
      while (k < count) begin
        @(posedge clk);
        if (smp) begin
          v = (snd_l < 0) ? -snd_l : snd_l;
          if (v > pk) pk = v;
          k = k + 1;
        end
      end
    end
  endtask

  // Expected FM carrier peak for attenuation A (0..1023): 4095 * 2^(-A/64).
  // One note: AR 31, SR 0, the given 0x90 and SL/RR, held for 400 samples and released.
  task automatic note(input [7:0] ssg, input [7:0] slrr, input integer held,
                      input integer exp_lo, input integer exp_hi, input bit expect_decay);
    integer held_pk, rel_max, rel_end, w, wpk;
    begin
      opw(8'h80, slrr);
      opw(8'h90, ssg);
      opw(8'h28, 8'h10);
      wait_drain;
      samples(400);
      measure_peak(64, held_pk);
      $display("0x90=%02x 0x80=%02x: held peak=%0d (att=%0d, band %0d..%0d)",
               ssg, slrr, held_pk, held, exp_lo, exp_hi);
      if (held_pk < exp_lo || held_pk > exp_hi) begin
        $display("FAIL: 0x90=%02x 0x80=%02x held peak %0d outside %0d..%0d (att %0d)",
                 ssg, slrr, held_pk, exp_lo, exp_hi, held);
        errors = errors + 1;
      end
      // Key off: monitor public snd_l across the entire release (never jump louder than held_pk!).
      opw(8'h28, 8'h00);
      rel_max = 0;
      for (w = 0; w < 32; w = w + 1) begin
        measure_peak(64, wpk);
        if (wpk > rel_max) rel_max = wpk;
        rel_end = wpk;
      end
      $display("  key-off: rel_max=%0d rel_end=%0d (held=%0d)", rel_max, rel_end, held_pk);
      if (rel_max > held_pk + 4) begin
        $display("FAIL: 0x90=%02x 0x80=%02x jumped louder on release (held=%0d, rel_max=%0d)",
                 ssg, slrr, held_pk, rel_max);
        errors = errors + 1;
      end
      if (expect_decay && rel_end * 2 >= held_pk) begin
        $display("FAIL: 0x90=%02x 0x80=%02x did not decay during release (held=%0d, rel_end=%0d)",
                 ssg, slrr, held_pk, rel_end);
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

    // High-frequency carrier (~6.9 kHz: block 7, F-number 0x400 -> 8 FM samples/period)
    // so every 64-sample window captures 8 complete carrier cycles.
    opw(8'hB0, 8'h07); opw(8'hB4, 8'hC0);
    opw(8'h30, 8'h01);
    opw(8'h40, 8'h00); opw(8'h44, 8'h7F); opw(8'h48, 8'h7F); opw(8'h4C, 8'h7F);
    opw(8'h50, 8'h1F); opw(8'h60, 8'h1F); opw(8'h70, 8'h00);
    opw(8'hA4, 8'h3C); opw(8'hA0, 8'h00);

    //   0x90   SL/RR  att  peak_lo  peak_hi  expect_decay
    opw(8'h60, 8'h00);                       // DR 0: eg stays 0, inverted output held at att=512 (peak ~16)
    note(8'h0C, 8'h08, 512,   0,   24, 1'b0);
    opw(8'h60, 8'h1F);
    note(8'h0C, 8'h48, 384,  48,   80, 1'b1);
    note(8'h0C, 8'hC8, 128, 900, 1150, 1'b1);
    note(8'h0D, 8'h48, 384,  48,   80, 1'b1);
    note(8'h08, 8'h48, 128, 900, 1150, 1'b1);
    note(8'h00, 8'h48, 128, 900, 1150, 1'b1);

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
