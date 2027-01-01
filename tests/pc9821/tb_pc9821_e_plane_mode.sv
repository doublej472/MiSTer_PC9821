`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_E_PLANE_MODE: the intensity (E) plane at 0xE0000-0xE7FFF is a 16-colour-mode window, switched by the guest with its own OUT 0x6A through pc9821_system: in the digital (8-colour) mode the machine resets to, a dword stored at 0xE0004 reads back 0xFFFFFFFF and is not kept, exactly as the real Xe10 answers (docs/probes/DMAROUTE-XE10.TXT case P4 view V1, `ORIG=FFFFFFFF PRE=FFFFFFFF POST=FFFFFFFF` under `9A0_04/07/08/0A=00 00 00 00`; docs/probes/VRAM2.TXT `E000wrote= 00 FF 55 AA` / `got= FF FF FF FF`; NP2kai i386c/cpumem.c installs memnc over the slot while VOPBIT_ANALOG is clear); after OUT 0x6A,0x01 (FF2 num 0, the 16-colour select) the same store round-trips through the plane; OUT 0x6A,0x00 hides the plane again (0xFF, the store dropped) and OUT 0x6A,0x01 shows it with the byte the analog-mode store left, untouched by the digital-mode store. FAIL-FIRST: the core mapped the E plane in every mode, so the digital-mode store read back.

`default_nettype none

module tb_pc9821_e_plane_mode;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;

  // ==== DUT ====
  reg         ioctl_download = 1'b0;
  reg         ioctl_wr = 1'b0;
  reg  [26:0] ioctl_addr = 27'd0;
  reg  [15:0] ioctl_dout = 16'd0;
  wire        ioctl_wait;

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b0)) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .mpu_present(1'b0));

  task automatic fail(input string message);
    begin
      $display("FAIL: %s", message);
      errors = errors + 1;
    end
  endtask

  task automatic load_pack_and_wait_cpu();
    integer waited;
    begin
      @(negedge clk_sys);
      ioctl_download = 1'b1;
      repeat (4) @(negedge clk_sys);
      while (ioctl_wait) @(negedge clk_sys);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr   = 1'b1;
      @(negedge clk_sys);
      ioctl_wr   = 1'b0;
      while (ioctl_wait) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      ioctl_download = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_E_PLANE_MODE: FAIL - CPU never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic bfm_txn(input bit is_io, input bit wr, input [31:2] addr, input [3:0] be,
                         input [31:0] wdata, output [31:0] rdata);
    logic prev_rsp;
    integer waited;
    begin
      @(negedge clk_sys);
      prev_rsp = z486_bfm_pkg::rsp_tog[0];
      z486_bfm_pkg::req_io[0]    = is_io;
      z486_bfm_pkg::req_write[0] = wr;
      z486_bfm_pkg::req_line[0]  = 1'b0;
      z486_bfm_pkg::req_addr[0]  = addr;
      z486_bfm_pkg::req_be[0]    = be;
      z486_bfm_pkg::req_burst[0] = 8'd1;
      z486_bfm_pkg::req_wdata[0] = wdata;
      z486_bfm_pkg::req_tog[0]   = ~z486_bfm_pkg::req_tog[0];
      waited = 0;
      while (z486_bfm_pkg::rsp_tog[0] === prev_rsp) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_E_PLANE_MODE: FAIL - bus txn %s %08x never completed",
                                  is_io ? "IO" : "MEM", {addr, 2'b00});
      end
      rdata = z486_bfm_pkg::rsp_rdata[0];
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic out8(input [15:0] port, input [7:0] data);
    reg [31:0] wdata, ignored;
    begin
      wdata = 32'd0;
      wdata[{port[1:0], 3'b000} +: 8] = data;
      bfm_txn(1'b1, 1'b1, {16'd0, port[15:2]}, 4'b0001 << port[1:0], wdata, ignored);
    end
  endtask

  task automatic mem32(input [31:0] addr, input bit wr, input [31:0] wdata, output [31:0] rdata);
    begin
      bfm_txn(1'b0, wr, addr[31:2], 4'hF, wdata, rdata);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic expect32(input [31:0] addr, input [31:0] want, input string what);
    reg [31:0] got;
    begin
      mem32(addr, 1'b0, 32'd0, got);
      $display("  read %08x -> %08x (want %08x) %s", addr, got, want, what);
      if (got !== want) fail($sformatf("%s: %08x read %08x, want %08x", what, addr, got, want));
    end
  endtask

  task automatic store32(input [31:0] addr, input [31:0] data);
    reg [31:0] ignored;
    mem32(addr, 1'b1, data, ignored);
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk_sys);
    reset = 0;
    load_pack_and_wait_cpu();

    store32(32'h000E_0004, 32'h0000_09EB);
    expect32(32'h000E_0004, 32'hFFFF_FFFF, "(a) digital mode: 0xE0004 reads FF and keeps no store (P4 V1)");
    store32(32'h000E_0000, 32'hAA55_FF00);
    expect32(32'h000E_0000, 32'hFFFF_FFFF, "(a) digital mode: 0xE0000 `wrote 00 FF 55 AA got FF FF FF FF` (VRAM2)");

    out8(16'h006A, 8'h01);
    store32(32'h000E_0004, 32'h1234_5678);
    expect32(32'h000E_0004, 32'h1234_5678, "(b) 16-colour mode: the E plane round-trips the store");

    out8(16'h006A, 8'h00);
    expect32(32'h000E_0004, 32'hFFFF_FFFF, "(c) back in digital mode: open bus");
    store32(32'h000E_0004, 32'hCAFE_F00D);

    out8(16'h006A, 8'h01);
    expect32(32'h000E_0004, 32'h1234_5678, "(d) 16-colour mode again: the plane kept its byte, the digital store dropped");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_E_PLANE_MODE: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_E_PLANE_MODE: PASS");
    $finish;
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_E_PLANE_MODE: TIMEOUT");
  end
endmodule
