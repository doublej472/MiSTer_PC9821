`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_SYSTEM: The MPU-PC98II reaches the guest through pc9821_system when the build carries it AND the OSD's UART mode is MIDI (mpu_present): with MPU_EN 1 (the base preset) and the card present an I/O read of its status port 0xE0D2 walks the real pc9821_iobus and device select to the card and answers 0x80 (response queue empty, not busy), its data port 0xE0D0 answers the reset latch 0xFE, a command written to 0xE0D2 queues an ACK that clears status bit 7 (0x00) and raises the card's IRQ6 into the master PIC, the data read returns that ACK 0xFE, and status returns to 0x80; with MPU_EN 0, and with MPU_EN 1 in any other UART mode, both ports read open bus 0xFF in the same bus time, a command raises no IRQ6 and is not ACKed; and a mode flip mid-session (H.CLK running, then UART mode entered) drops the card at once and brings it back in its power-on state: status 0x80, no H.CLK byte 12 ms later, and a command ACKed in intelligent mode.
// Expected values: NP2kai cbus/mpu98ii.c, the card in its mpu98ii_reset state (:1169) at its default ports.

`default_nettype none

module tb_pc9821_mpu_system;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  integer errors = 0;
  integer t_absent = 0;

  // ==== DUT ====
  reg         dl_off = 1'b0, dl_on = 1'b0;
  reg         wr_off = 1'b0, wr_on = 1'b0;
  reg  [26:0] addr_off = 27'd0, addr_on = 27'd0;
  reg  [15:0] dout_off = 16'd0, dout_on = 16'd0;
  wire        wait_off, wait_on;
  reg         present_on = 1'b1;

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b0)) dut_off (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(dl_off), .ioctl_index(16'd0), .ioctl_wr(wr_off),
      .ioctl_addr(addr_off), .ioctl_dout(dout_off), .ioctl_wait(wait_off),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .mpu_present(1'b1));

  pc9821_system #(.SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .MPU_EN(1'b1)) dut_on (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0), .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0), .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(dl_on), .ioctl_index(16'd0), .ioctl_wr(wr_on),
      .ioctl_addr(addr_on), .ioctl_dout(dout_on), .ioctl_wait(wait_on),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0), .img_ack(1'b0), .img_buff_addr(13'd0),
      .img_buff_din(16'd0), .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .ram_size(3'd5), .ram_size_max(3'd7),
      .mpu_present(present_on));

  int id_off, id_on;

  task automatic fail(input string message);
    begin
      $display("FAIL: %s", message);
      errors = errors + 1;
    end
  endtask

  task automatic load_packs_both();
    integer waited;
    begin
      @(negedge clk_sys);
      dl_off = 1'b1; dl_on = 1'b1;
      repeat (4) @(negedge clk_sys);
      while (wait_off || wait_on) @(negedge clk_sys);
      addr_off = 27'h00F_FFFE; dout_off = 16'hFFFF; wr_off = 1'b1;
      addr_on  = 27'h00F_FFFE; dout_on  = 16'hFFFF; wr_on  = 1'b1;
      @(negedge clk_sys);
      wr_off = 1'b0; wr_on = 1'b0;
      while (wait_off || wait_on) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      dl_off = 1'b0; dl_on = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[id_off] !== 1'b1 ||
             z486_bfm_pkg::obs_reset_n[id_on]  !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_MPU_SYSTEM: FAIL - CPUs never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic reload_pack_on();
    integer waited;
    begin
      @(negedge clk_sys);
      dl_on = 1'b1;
      repeat (6) @(negedge clk_sys);
      if (z486_bfm_pkg::obs_reset_n[id_on] !== 1'b0)
        fail("(f) firmware-pack reload did not drop CPU reset_n");
      while (wait_on) @(negedge clk_sys);
      addr_on = 27'h00F_FFFE; dout_on = 16'hFFFF; wr_on = 1'b1;
      @(negedge clk_sys);
      wr_on = 1'b0;
      while (wait_on) @(negedge clk_sys);
      repeat (2) @(negedge clk_sys);
      dl_on = 1'b0;
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[id_on] !== 1'b1) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_MPU_SYSTEM: FAIL - dut_on CPU never left reset after pack reload");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  integer last_wait = 0;
  task automatic io_byte(input bit on, input [15:0] port, input bit wr, input [7:0] wdata,
                         output [7:0] rdata);
    int id;
    logic prev_rsp;
    integer waited;
    reg [31:0] got, din_w;
    begin
      id = on ? id_on : id_off;
      din_w = 32'd0;
      din_w[{port[1:0], 3'b000} +: 8] = wdata;
      @(negedge clk_sys);
      prev_rsp = z486_bfm_pkg::rsp_tog[id];
      z486_bfm_pkg::req_io[id]    = 1'b1;
      z486_bfm_pkg::req_write[id] = wr;
      z486_bfm_pkg::req_line[id]  = 1'b0;
      z486_bfm_pkg::req_addr[id]  = {16'd0, port[15:2]};
      z486_bfm_pkg::req_be[id]    = 4'b0001 << port[1:0];
      z486_bfm_pkg::req_burst[id] = 8'd1;
      z486_bfm_pkg::req_wdata[id] = din_w;
      z486_bfm_pkg::req_tog[id]   = ~z486_bfm_pkg::req_tog[id];
      waited = 0;
      while (z486_bfm_pkg::rsp_tog[id] === prev_rsp) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_MPU_SYSTEM: FAIL - an I/O access to %04x never completed", port);
      end
      last_wait = z486_bfm_pkg::rsp_wait_cycles[id];
      got = z486_bfm_pkg::rsp_rdata[id];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic wr(input bit on, input [15:0] port, input [7:0] data);
    reg [7:0] ignored;
    io_byte(on, port, 1'b1, data, ignored);
  endtask

  task automatic expect8(input bit on, input [15:0] port, input [7:0] want, input string what);
    reg [7:0] got;
    begin
      io_byte(on, port, 1'b0, 8'h00, got);
      $display("  [%s] in %04x -> %02x (want %02x) %s", on ? "MPU_EN 1" : "MPU_EN 0", port, got, want, what);
      if (got !== want)
        fail($sformatf("[%s] %s: port %04x read %02x, want %02x", on ? "MPU_EN 1" : "MPU_EN 0",
                       what, port, got, want));
    end
  endtask

  // Master PIC IR6 carries mpu_irq (WD_MASK/WD_UNMASKED/WD_FILTER bit 6 all set -> IRR bit 6 tracks live level).
  task automatic expect_irq6(input bit on, input bit want, input string what);
    reg [7:0] irr;
    int id;
    begin
      id = on ? id_on : id_off;
      repeat (6) @(negedge clk_sys);
      io_byte(on, 16'h0000, 1'b0, 8'h00, irr);
      if (irr[6] !== want)
        fail($sformatf("[%s] %s: master PIC IRR bit 6 (IRQ6) = %b, want %b (IRR=%02x)",
                       on ? "MPU_EN 1" : "MPU_EN 0", what, irr[6], want, irr));
      if (z486_bfm_pkg::obs_intr[id] !== want)
        fail($sformatf("[%s] %s: CPU INTR = %b, want %b",
                       on ? "MPU_EN 1" : "MPU_EN 0", what, z486_bfm_pkg::obs_intr[id], want));
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk_sys);
    id_off = z486_bfm_pkg::find_inst("dut_off");
    id_on  = z486_bfm_pkg::find_inst("dut_on");
    reset = 0;
    load_packs_both();

    // Unmask ONLY master IR6 (MPU IRQ6) on both DUTs so CPU INTR tracks IRQ6 directly too.
    wr(0, 16'h0002, 8'hBF);
    wr(1, 16'h0002, 8'hBF);

    expect8(0, 16'hE0D2, 8'hFF, "(a) no card: status port is open bus");
    expect8(0, 16'hE0D0, 8'hFF, "(a) no card: data port is open bus");
    wr(0, 16'hE0D2, 8'h94);
    expect_irq6(0, 1'b0, "(a) no card: IRQ6 must stay low after a write to 0xE0D2");
    expect8(0, 16'hE0D2, 8'hFF, "(a) no card: status port after a command write");

    expect_irq6(1, 1'b0, "(b) the card's IRQ6 must be low with nothing queued");
    expect8(1, 16'hE0D2, 8'h80, "(b) idle status: response queue empty, not busy");
    expect8(1, 16'hE0D0, 8'hFE, "(b) data port of an empty queue: the reset latch MPUMSG_ACK");

    wr(1, 16'hE0D2, 8'h94);
    expect_irq6(1, 1'b1, "(c) IRQ6 must rise with the command's ACK queued");
    expect8(1, 16'hE0D2, 8'h00, "(c) status with the ACK queued");
    expect8(1, 16'hE0D0, 8'hFE, "(c) the queued ACK");
    expect_irq6(1, 1'b0, "(c) IRQ6 must drop after the queue drained");
    expect8(1, 16'hE0D2, 8'h80, "(c) status after the queue drained");

    @(negedge clk_sys); present_on = 1'b0; repeat (4) @(negedge clk_sys);
    expect8(1, 16'hE0D2, 8'hFF, "(d) not MIDI: status port is open bus");
    t_absent = last_wait;
    expect8(0, 16'hE0D2, 8'hFF, "(d) reference: the MPU_EN 0 read of the same port");
    if (last_wait != t_absent)
      fail($sformatf("(d) the absent card's read took %0d clk_sys, the MPU_EN 0 open-bus read %0d",
                     t_absent, last_wait));
    expect8(1, 16'hE0D0, 8'hFF, "(d) not MIDI: data port is open bus");
    wr(1, 16'hE0D2, 8'h94);
    expect_irq6(1, 1'b0, "(d) not MIDI: IRQ6 must stay low after a command write");
    expect8(1, 16'hE0D2, 8'hFF, "(d) not MIDI: status after a command write");
    expect8(1, 16'hE0D0, 8'hFF, "(d) not MIDI: no ACK on the data port");
    @(negedge clk_sys); present_on = 1'b1; repeat (4) @(negedge clk_sys);
    expect8(1, 16'hE0D2, 8'h80, "(d) back in MIDI: no ACK left over from the absent write");

    wr(1, 16'hE0D2, 8'h95);
    expect8(1, 16'hE0D0, 8'hFE, "(e) 0x95's ACK");
    expect_irq6(1, 1'b1, "(e) IRQ6 must be up with the H.CLK byte queued");
    @(negedge clk_sys); present_on = 1'b0; repeat (4) @(negedge clk_sys);
    expect_irq6(1, 1'b0, "(e) IRQ6 must drop after the card disappeared");
    expect8(1, 16'hE0D2, 8'hFF, "(e) gone: status port is open bus");
    @(negedge clk_sys); present_on = 1'b1; repeat (4) @(negedge clk_sys);
    expect_irq6(1, 1'b0, "(e) IRQ6 must stay low when the card came back (queue emptied)");
    expect8(1, 16'hE0D2, 8'h80, "(e) back: the power-on status, queue empty");
    repeat (600_000) @(negedge clk_sys);
    expect8(1, 16'hE0D2, 8'h80, "(e) back: no H.CLK byte (clock-to-host off at power-on)");
    expect_irq6(1, 1'b0, "(e) IRQ6 must stay low (H.CLK did not survive removal)");
    wr(1, 16'hE0D2, 8'h3F);
    expect8(1, 16'hE0D0, 8'hFE, "(e) 0x3F's ACK");
    @(negedge clk_sys); present_on = 1'b0; repeat (4) @(negedge clk_sys);
    @(negedge clk_sys); present_on = 1'b1; repeat (4) @(negedge clk_sys);
    wr(1, 16'hE0D2, 8'h94);
    expect8(1, 16'hE0D2, 8'h00, "(e) back: a command is ACKed (intelligent mode, not UART mode)");
    expect8(1, 16'hE0D0, 8'hFE, "(e) back: that ACK");

    // (f) Real firmware-pack reload drops cpu_run without asserting reset: MPU must still reset.
    wr(1, 16'hE0D2, 8'h95);
    expect8(1, 16'hE0D0, 8'hFE, "(f) 0x95 ACK before pack reload");
    expect_irq6(1, 1'b1, "(f) setup: IRQ6 must be up before pack reload");
    wr(1, 16'hE0D2, 8'h3F); // enter UART mode
    reload_pack_on();
    wr(1, 16'h0002, 8'hBF); // re-unmask master IR6 after cpu_run reload reset PIC
    expect_irq6(1, 1'b0, "(f) pack reload must clear MPU IRQ6 / queue");
    expect8(1, 16'hE0D2, 8'h80, "(f) after pack reload: idle status 0x80");
    wr(1, 16'hE0D2, 8'h94);
    expect8(1, 16'hE0D2, 8'h00, "(f) after pack reload: command ACKed (intelligent mode, not UART)");
    expect8(1, 16'hE0D0, 8'hFE, "(f) after pack reload: ACK byte 0xFE");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_MPU_SYSTEM: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_MPU_SYSTEM: PASS");
    $finish;
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_MPU_SYSTEM: TIMEOUT");
  end
endmodule
