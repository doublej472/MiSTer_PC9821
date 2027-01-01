`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_ADPCMB_MEM: the real Xe10's XE10T /OPNA2 ADPCM-B memory-write rows hold on the core's 86-board glue, driven with the probe's own port sequence (tools/hwprobe/xe10t/sec_opna2.inc o2_adpcmb): after 0x110 = 00, a 0x100 = 01 reset and a 0x110 = 80 flag reset, memory-write mode (0x100 = 60, 0x101 = 02, start = stop = 0000, limit FFFF) takes each of 40 bytes of 0x80 written through 0x108 with BRDY (0x18C bit 3) set after every byte, EOS (bit 2) stays clear through the 31st byte and is set from the 33rd byte on (the stop address, 32 bytes in 8-bit units, reached), the ADB_END status reads EOS and BRDY (st=0C) and the +6 read with 0x08 still selected answers the byte just written (s6=80, docs/probes/XE10T-XE10-OPNA2.TXT `ADB_W i=32 ... st=0C`, `ADB_END st=0C s6=80`), a following 0x110 = 80 flag reset clears EOS, and BRDY stays clear after a flag reset until the next 0x100 write or memory byte: the set-up's reset reads it clear at the first read (`ADB_SETUP ... st1=00 stl=00 reads=1`) and the set-up's writes set it again (`s_set=08`), and after eight resets in a row the last five each read BRDY and EOS clear at the first read (`FR_ADB i=3..7 st1=00 stl=00 reads=1`) while BRDY is back, with nothing written, by the next row 100 us later (`FR_ADB i=4..7 sb=08`).
// ==== DUT ====

module tb_pc9821_opna_adpcmb_mem;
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
  task automatic o2_xfr(output [7:0] sb, output [7:0] st1, output [7:0] stl,
                        output integer reads);
    reg [7:0] s;
    begin
      o2_wait; p_out(16'h018C, 8'h10);
      o2_wait; p_in(16'h018C, sb);
      p_out(16'h018E, 8'h80);
      reads = 0;
      do begin
        p_in(16'h018C, s);
        reads = reads + 1;
        if (reads == 1) st1 = s;
      end while ((s & 8'h0C) && reads < 4096);
      stl = s;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st0, s_rst, sb, st1, stl, s_set, st, s6;
  integer   reads, i, polls;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    // ==== ADB_SETUP ====
    p_in(16'h018C, st0);
    o2_putx(8'h10, 8'h00);
    o2_putx(8'h00, 8'h01);
    o2_wait;
    p_in(16'h018C, s_rst);
    o2_xfr(sb, st1, stl, reads);
    o2_putx(8'h00, 8'h60);
    o2_putx(8'h01, 8'h02);
    o2_putx(8'h02, 8'h00);
    o2_putx(8'h03, 8'h00);
    o2_putx(8'h04, 8'h00);
    o2_putx(8'h05, 8'h00);
    o2_putx(8'h0C, 8'hFF);
    o2_putx(8'h0D, 8'hFF);
    o2_wait;
    p_in(16'h018C, s_set);
    $display("  ADB_SETUP st0=%02x s_rst=%02x sb=%02x st1=%02x stl=%02x reads=%0d s_set=%02x",
             st0, s_rst, sb, st1, stl, reads, s_set);
    if (s_rst[3] !== 1'b1) fail("ADB_SETUP: BRDY not set after the 0x100 = 01 reset (machine s_rst=08)");
    if (st1[3:2] !== 2'b00 || stl[3:2] !== 2'b00 || reads != 1)
      fail("ADB_SETUP: the 0x110 = 80 reset did not leave BRDY clear (machine st1=00 stl=00 reads=1)");
    if (s_set[3:2] !== 2'b10) fail("ADB_SETUP: the status after the set-up is not the machine's BRDY alone (s_set=08)");

    // ==== ADB_W: 40 bytes through 0x108, each followed by a BRDY poll ====
    for (i = 0; i < 40; i = i + 1) begin
      o2_wait; p_out(16'h018C, 8'h08);
      o2_wait; p_out(16'h018E, 8'h80);
      polls = 0;
      do begin p_in(16'h018C, st); polls = polls + 1; end
      while (!st[3] && polls < 4096);
      $display("  ADB_W i=%0d reads=%0d st=%02x", i, polls, st);
      if (!st[3]) fail("ADB_W: BRDY did not follow a 0x108 byte (machine 40/40)");
      if (i <= 31 && st[2]) fail("ADB_W: EOS set before the stop address (machine st=08 to i=31)");
      if (i >= 32 && !st[2]) fail("ADB_W: EOS not set after the stop address (machine st=0C from i=32)");
    end

    // ==== ADB_END ====
    p_in(16'h018C, st);
    p_in(16'h018E, s6);
    $display("  ADB_END st=%02x s6=%02x", st, s6);
    if (st[3:2] !== 2'b11) fail("ADB_END: status is not the machine's EOS|BRDY (st=0C)");
    if (s6 !== 8'h80) fail("ADB_END: the +6 read is not the byte just written (machine s6=80)");

    // ==== FR_ADB i=0: the flag reset clears EOS ====
    o2_xfr(sb, st1, stl, reads);
    $display("  FR_ADB i=0 sb=%02x st1=%02x stl=%02x reads=%0d", sb, st1, stl, reads);
    if (sb[2] !== 1'b1) fail("FR_ADB: EOS not set before the reset (machine sb=0C)");
    if (stl[2] !== 1'b0) fail("FR_ADB: the 0x110 = 80 reset did not clear EOS (machine stl=08)");
    for (i = 1; i < 8; i = i + 1) begin
      #100_000;
      o2_xfr(sb, st1, stl, reads);
      if (i >= 4 && sb[3] !== 1'b1)
        fail("FR_ADB: BRDY did not come back between rows with the port idle (machine i=4..7 sb=08)");
      $display("  FR_ADB i=%0d sb=%02x st1=%02x stl=%02x reads=%0d", i, sb, st1, stl, reads);
      if (i >= 3 && (st1[3:2] !== 2'b00 || reads != 1))
        fail("FR_ADB: a flag reset did not leave BRDY and EOS clear (machine i=3..7 st1=00 reads=1)");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_ADPCMB_MEM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_ADPCMB_MEM: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_ADPCMB_MEM: TIMEOUT");
  end

endmodule
