// TB_PC9821_FDC -- READ DATA / READ ID 5-bit opcode masking and 0x04BE 1.44M/RPM register.

module tb_pc9821_fdc;
  // ==== WHAT THIS PROVES ====
// The FDC model masks the MF/MT/SK option bits (low five bits) on transfer/ID commands such as READ DATA and READ ID, so READ DATA with MF=1 (0x46) completes like 0x06 (eight parameters, running state, interrupt at the end) and READ ID with MF=1 (0x4A) completes like 0x0A, while unimplemented opcodes still answer their one-byte invalid result with no interrupt (control commands 0x03/0x04/0x07/0x08/0x0F use full 8-bit decode as tested in tb_pc9821_fdc_conform). Decoding 0x46 as a whole byte sent it to the invalid arm, raised no interrupt, and left the BIOS FDC interrupt wait (BANK7 0x7D0A) spinning forever. It also pins the 0x04BE 1.44M/RPM register against NP2kai io/fdc.c:1205-1222: the write stores reg144 and, with bit 4 set, one RPM bit of the drive reg144[6:5] names, and the read answers rpm[reg144[6:5]] in bit 0 over 0xEE with bit 4 following the 0x00BE strap's bit 0 (the machine: 04BE=EE with 00BE=F4/F0, FE with 00BE=FB, docs/probes/FDMODE-XE10-FDMF0.TXT:8, where NP2kai answers | 0xFE); this bench runs at the reset strap, where that is 0xFE.

  // ==== DUT ====
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg cs = 0, wr = 0, rd = 0;
  reg [1:0] addr = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  wire       strap_2hd;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),

      .win_2dd(1'b0), .strap_2hd(strap_2hd),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present(2'b00), .writeprotect(4'b0000),

      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(), .media_req_hdr(), .media_unit(),
      .media_c(), .media_h(), .media_tc(), .media_hd(), .media_mf(), .media_2hd(), .media_rpm(), .media_r(), .media_n(), .media_idx(),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(1'b0), .media_err(1'b0),
      .media_dout(8'h00), .media_hr(8'h00), .media_hn(8'h00), .media_hs(8'h00),
      .media_adv(), .dma_drq(), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0),
      .dma_dout()
  );

  integer fails = 0;
  integer i;


  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_FDC: watchdog timeout (no verdict reached)");
  end

  // ==== CHECKS ====
  task wr8(input [1:0] a, input [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 1; rd = 0; din = d;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask

  reg [7:0] rd_val;
  task rd8(input [1:0] a);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 0; rd = 1;
      @(negedge clk); rd_val = dout;
      cs = 0; rd = 0;
    end
  endtask

  task expect8(input [7:0] exp, input [8*80-1:0] what);
    begin
      if (rd_val !== exp) begin
        $display("  FAIL: %0s: read %02x expected %02x", what, rd_val, exp);
        fails = fails + 1;
      end
    end
  endtask

  task expect_irq(input exp);
    begin
      if (irq !== exp) begin
        $display("  FAIL: irq=%b expected %b", irq, exp);
        fails = fails + 1;
      end else begin
        $display("  ok:   irq=%b", irq);
      end
    end
  endtask

  task reset_dut;
    begin
      reset = 1; repeat (4) @(negedge clk);
      reset = 0; repeat (2) @(negedge clk);
    end
  endtask

  initial begin

    reset_dut();
    wr8(2'd1, 8'h06);
    for (i = 0; i < 8; i = i + 1) wr8(2'd1, i[7:0]);
    repeat (1200) @(negedge clk);
    $display("0x06 READ DATA MF=0 ->");
    expect_irq(1'b1);


    reset_dut();
    wr8(2'd1, 8'h46);
    for (i = 0; i < 8; i = i + 1) wr8(2'd1, i[7:0]);
    repeat (1200) @(negedge clk);
    $display("0x46 READ DATA MF=1 ->");
    expect_irq(1'b1);


    reset_dut();
    wr8(2'd1, 8'h4A);
    wr8(2'd1, 8'h00);
    // NR_RID_CYCLES: a not-ready READ ID interrupts about 29 us after its byte on the machine.
    repeat (1700) @(negedge clk);
    $display("0x4A READ ID MF=1 ->");
    expect_irq(1'b1);


    reset_dut();
    wr8(2'd1, 8'h11);
    repeat (1200) @(negedge clk);
    $display("0x11 (unimplemented) ->");
    expect_irq(1'b0);

    // 0x04BE (NP2kai io/fdc.c:1205-1222): the machine reads 04BE=EE with 00BE=F4 and FE with 00BE=FB (docs/probes/FDMODE-XE10-FDMF0.TXT:8, FDMODE-XE10-FDMF3.TXT:8); NP2kai's | 0xFE is the reset strap's answer.
    reset_dut();
    rd8(2'd3);
    expect8(8'hFE, "0x04BE power-up: rpm[0] | 0xFE");
    wr8(2'd3, 8'h51);
    rd8(2'd3);
    expect8(8'hFF, "0x04BE drive 2's RPM bit reads back");
    wr8(2'd3, 8'h00);
    rd8(2'd3);
    expect8(8'hFE, "0x04BE drive 0's RPM is still clear");
    wr8(2'd3, 8'h21);
    rd8(2'd3);
    expect8(8'hFE, "0x04BE a bit-4-clear write must not move the RPM bits");

  // ==== VERDICT ====
    if (fails != 0) begin
      $fatal(1, "TB_PC9821_FDC: FAIL (%0d)", fails);
    end
    $display("TB_PC9821_FDC: PASS");
    $finish;
  end
endmodule
