// ==== WHAT THIS PROVES ====
// The GDC status byte's resample family comes up at its reset state: the first two port-0x60 status reads after a reset return the reset raster's BLANK (bit 6) / NO-VSYNC (bit 5) values with bit 2 set and bit 0 RESOLVED - stat_dr <= ~stat_dr is the same self-fed X-lock shape as audio_volume's channel counter and was X forever in 4-state sim - bit 0 holds over 8 clk_sys with no read and flips exactly once per one-clk_sys 0x60 read strobe (the Xe10 toggles it once per IN 0x60: docs/probes/XAUTO2-XE10-RAST2.TXT DRS), and the steady-state byte never goes X. The X-lock half is proven only under iverilog (tools/testing/check_4state_xlock.py, run by hand): Verilator is 2-state, so the battery's run of this bench cannot see bit 0 go X and asserts the reset values alone.
// ==== THE 4-STATE RUN ====
// tools/bench.py --all runs Verilator, which is 2-STATE and zero-initialised, so the
// self-fed-toggle half of the claim above is NOT part of what the gate proves. The backing
// run is `python3 tools/testing/check_4state_xlock.py crtc_stat_seed` (iverilog, 4-state, by
// hand, outside the build path); its `--selftest` drops stat_dr's `= 1'b0` and REQUIRES the
// run to FAIL ("stat_dr (status bit 0) is X: the self-fed toggle never resolves in
// 4-state"). The resample flops' half needs no 4-state and is already in the gate:
// resetting vs_sync_ff/de_ff to 2'b11 instead of 2'b00 fails the bit-6/bit-5 checks.

`timescale 1ns / 1ps

module tb_pc9821_crtc_stat_seed;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;

  reg        io_wr = 0;
  reg        io_rd = 0;
  reg  [7:0] io_addr = 8'h60;
  reg  [7:0] io_din = 0;
  wire [7:0] io_dout;

  // ==== DUT ====
  pc9821_crtc dut (
      .crt31k(1'b0),
      .gfx_win_on(1'b0),
      .clk_sys(clk_sys),
      .rst_n_sys(rst_n_sys),
      .rst_n_vid(rst_n_sys),
      .pixel_ce(1'b1),
      .io_wr(io_wr),
      .io_rd(io_rd),
      .io_addr(io_addr),
      .io_din(io_din),
      .io_dout(io_dout)
  );

  integer errors = 0;
  reg [7:0] first_byte, second_byte;

  // ==== CHECKS ====
  task fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer i;

  initial begin
    repeat (4) @(negedge clk_sys);
    @(negedge clk_sys);
    rst_n_sys = 1;
    #1;

    // ==== THE FIRST TWO READS AFTER RESET ====
    first_byte = io_dout;
    @(negedge clk_sys);
    second_byte = io_dout;
    if ($isunknown(first_byte) || $isunknown(second_byte)) begin
      $display("FAIL: the first status reads after reset are X: %02x %02x", first_byte, second_byte);
      errors = errors + 1;
    end
    if (first_byte[6] !== 1'b1 || first_byte[5] !== 1'b0 || first_byte[2] !== 1'b1) begin
      $display("FAIL: first status read %02x want bit6 blank / bit5 no-vsync / bit2 set", first_byte);
      errors = errors + 1;
    end
    if (second_byte[6] !== 1'b1 || second_byte[5] !== 1'b0 || second_byte[2] !== 1'b1) begin
      $display("FAIL: second status read %02x want bit6 blank / bit5 no-vsync / bit2 set", second_byte);
      errors = errors + 1;
    end

    // ==== bit 0: resolved, held without a read, one flip per read strobe ====
    begin : toggle_watch
      reg prev;
      prev = io_dout[0];
      if ($isunknown(prev)) fail("stat_dr (status bit 0) is X: the self-fed toggle never resolves in 4-state");
      for (i = 0; i < 8; i = i + 1) begin
        @(negedge clk_sys);
        if (io_dout[0] !== prev) begin
          fail("status bit 0 moved with no 0x60 read");
          i = 8;
        end
      end
      for (i = 0; i < 4; i = i + 1) begin
        @(negedge clk_sys); io_rd = 1;
        @(negedge clk_sys); io_rd = 0;
        #1;
        if ($isunknown(io_dout[0])) begin
          fail("stat_dr (status bit 0) is X: the self-fed toggle never resolves in 4-state");
          i = 4;
        end else if (io_dout[0] !== ~prev) begin
          fail("status bit 0 did not flip exactly once on a one-clk_sys 0x60 read strobe");
          i = 4;
        end
        prev = io_dout[0];
      end
    end

    // ==== the steady-state byte has no X either ====
    for (i = 0; i < 8; i = i + 1) begin
      @(negedge clk_sys);
      if ($isunknown(io_dout)) begin
        fail("status byte went X while running");
        i = 8;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CRTC_STAT_SEED: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CRTC_STAT_SEED: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_CRTC_STAT_SEED: TIMEOUT");
  end

endmodule
