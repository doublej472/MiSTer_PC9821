`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608's EOS flag is held clear while 0x110 bit 2 masks it, through the -86 board's ports: an end of sample reached under the mask does not show when the mask is lifted, and masking a raised EOS clears it (YM2608-LLE fmopna_impl.c:5554-5557 `if (chip->irq_mask_eos) chip->eos_flag = 0;`, the mask a level at :1043 `chip->irq_mask_eos = (chip->reg_mask[1] & 4) != 0 || chip->irq_eos_l || irq_rst;`). FAIL-FIRST: before the LOCAL FIX (EOS mask) in jt12_top the mask only hid the flag, so EOS appeared as soon as it was lifted.
//
// EXPECTED VALUES. The status bytes are the die model's own: the same register writes run through
// YM2608-LLE (`FMOPNA_2608`), memory-write mode with stop = 0000 and 40 bytes written, which
// passes the stop address after 32. The Xe10 reads the unmasked row alike
// (docs/probes/XE10T-XE10-OPNA2.TXT `ADB_END st=0C`).

// ==== DUT ====

module tb_pc9821_opna_eos_mask;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 1'b1;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait;
  wire       irq;
  wire signed [19:0] snd_l, snd_r;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(extend), .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS: the probe's port helpers ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic o2_wait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  task automatic o2_putx(input [7:0] r, input [7:0] d);
    begin
      o2_wait; p_out(16'h018C, r);
      o2_wait; p_out(16'h018E, d);
    end
  endtask
  // ==== CHECKS ====
  task automatic check(input [7:0] want, input [8*48-1:0] what);
    reg [7:0] s;
    begin
      o2_wait;
      #40_000;
      p_in(16'h018C, s);
      $display("  %0s: st=%02x (the die's %02x)", what, s, want);
      if (s[3:2] !== want[3:2]) fail(what);
    end
  endtask

  // Memory-write mode with the mask byte in 0x110, and 40 bytes written past the stop address.
  task automatic write40(input [7:0] mask);
    integer i;
    begin
      o2_putx(8'h00, 8'h01);
      o2_putx(8'h10, 8'h80);
      o2_putx(8'h10, mask);
      o2_putx(8'h00, 8'h60);
      o2_putx(8'h01, 8'h02);
      for (i = 2; i < 6; i = i + 1) o2_putx(i[7:0], 8'h00);
      o2_putx(8'h0C, 8'hFF);
      o2_putx(8'h0D, 8'hFF);
      for (i = 0; i < 40; i = i + 1) o2_putx(8'h08, 8'h80);
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    write40(8'h00);
    check(8'h0C, "unmasked, after the stop address");
    o2_putx(8'h10, 8'h04);
    check(8'h08, "EOS up, then masked");
    o2_putx(8'h10, 8'h00);
    check(8'h08, "EOS up, masked, then unmasked");

    write40(8'h04);
    check(8'h08, "EOS masked, after the stop address");
    o2_putx(8'h10, 8'h00);
    check(8'h08, "EOS reached under the mask, unmasked");

    write40(8'h1C);
    check(8'h00, "all masked, after the stop address");
    o2_putx(8'h10, 8'h00);
    check(8'h08, "all masked, then unmasked");

    write40(8'h00);
    check(8'h0C, "unmasked again");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_EOS_MASK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_EOS_MASK: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_EOS_MASK: TIMEOUT");
  end

endmodule
