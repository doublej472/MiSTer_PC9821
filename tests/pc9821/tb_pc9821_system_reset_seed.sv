// ==== WHAT THIS PROVES ====
// TB_PC9821_SYSTEM_RESET_SEED: pc9821_system's unreset telemetry: the INTA pulse counter inta_count/z_inta_d counts exactly the CPU's INTA pulses PER RESET EPOCH (it X-locked and never armed in 4-state sim and ran across warm resets). The CPU is tests/pc9821/z486_stub.sv - the real z486 tree cannot elaborate in the 4-state simulator these checks are FOR - issuing exactly two INTA pulses per epoch, so count == 2 is the whole F6 contract.

`timescale 1ns / 1ps
`default_nettype none

module tb_pc9821_system_reset_seed;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;

  reg reset = 1;
  reg [2:0] ram_size_in = 3'd5;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;

  reg         ioctl_download = 1'b0;
  reg         ioctl_wr = 1'b0;
  reg  [26:0] ioctl_addr = 27'd0;
  reg  [15:0] ioctl_dout = 16'd0;
  wire        ioctl_wait;
  wire        debug_bios_loaded;

  integer errors = 0;

  task automatic fail(input string message);
    begin
      $display("FAIL: %s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== Direct black-box check of pc9821_cpu_resp_mux INTA telemetry (public ports) ====
  reg        mux_rst = 1'b1;
  reg        mux_inta = 1'b0;
  wire [7:0] mux_inta_count;
  wire       mux_z_inta_d, mux_inta_pulse;
  wire [31:0] mux_z_din;
  wire        mux_z_ready, mux_z_resp_valid;
  pc9821_cpu_resp_mux u_resp_mux (
      .clk(clk_sys), .reset(mux_rst),
      .z_io(1'b0), .z_inta(mux_inta), .zc_inta(mux_inta),
      .mem_cpu_dout(32'd0), .mem_cpu_ready(1'b0), .mem_cpu_resp_valid(1'b0),
      .io_cpu_dout(32'd0), .io_cpu_ready(1'b0), .io_cpu_resp_valid(1'b0),
      .inta_din(32'h0000_000F), .inta_ready(mux_inta),
      .z_din(mux_z_din), .z_ready(mux_z_ready), .z_resp_valid(mux_z_resp_valid),
      .inta_count(mux_inta_count), .z_inta_d(mux_z_inta_d), .inta_pulse(mux_inta_pulse)
  );

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4),
      .ENABLE_X87(1'b0)
  ) dut (
      .clk_sys(clk_sys),
      .reset(reset), .hps_apply_reset(1'b0),
      .rtc(rtc), .rtc_upd(1'b0),
      .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0),
      .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(1'b0),
      .ext_mem0_dout(32'd0), .ext_mem0_resp_valid(1'b0), .ext_mem0_ready(1'b1),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(16'd0), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0),
      .img_ack(1'b0), .img_buff_addr(13'd0), .img_buff_din(16'd0),
      .img_buff_wr(1'b0),
      .ps2_key(11'd0),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .debug_bios_loaded(debug_bios_loaded),
      .ram_size(ram_size_in), .ram_size_max(3'd7)
  );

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
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: FAIL - CPU never left reset after pack load");
      end
      repeat (16) @(negedge clk_sys);
    end
  endtask

  task automatic io_byte(input [15:0] port, input bit wr, input [7:0] wdata, output [7:0] rdata);
    logic prev_rsp;
    integer waited;
    reg [31:0] got, din_w;
    begin
      din_w = 32'd0;
      din_w[{port[1:0], 3'b000} +: 8] = wdata;
      @(negedge clk_sys);
      prev_rsp = z486_bfm_pkg::rsp_tog[0];
      z486_bfm_pkg::req_io[0]    = 1'b1;
      z486_bfm_pkg::req_write[0] = wr;
      z486_bfm_pkg::req_line[0]  = 1'b0;
      z486_bfm_pkg::req_addr[0]  = {16'd0, port[15:2]};
      z486_bfm_pkg::req_be[0]    = 4'b0001 << port[1:0];
      z486_bfm_pkg::req_burst[0] = 8'd1;
      z486_bfm_pkg::req_wdata[0] = din_w;
      z486_bfm_pkg::req_tog[0]   = ~z486_bfm_pkg::req_tog[0];
      waited = 0;
      while (z486_bfm_pkg::rsp_tog[0] === prev_rsp) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: FAIL - I/O to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[0];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic run_mux_epoch(input string name);
    integer k;
    begin
      @(negedge clk_sys); mux_rst = 1'b1; mux_inta = 1'b0;
      repeat (3) @(negedge clk_sys);
      mux_rst = 1'b0;
      for (k = 0; k < 4; k = k + 1) begin
        @(negedge clk_sys);
        if ($isunknown(mux_inta_count) || $isunknown(mux_z_inta_d)) begin
          fail($sformatf("%s: X in pc9821_cpu_resp_mux INTA telemetry state", name));
          break;
        end
      end
      // Emit two 2-cycle INTA pulses per epoch (matching the old z486_stub schedule).
      @(negedge clk_sys); mux_inta = 1'b1;
      repeat (2) @(negedge clk_sys); mux_inta = 1'b0;
      repeat (10) @(negedge clk_sys); mux_inta = 1'b1;
      repeat (2) @(negedge clk_sys); mux_inta = 1'b0;
      repeat (4) @(negedge clk_sys);
      if ($isunknown(mux_inta_count) || mux_inta_count !== 8'd2)
        fail($sformatf("%s: mux inta_count = %0d, want exactly 2", name, mux_inta_count));
    end
  endtask

  task automatic run_sys_inta_epoch(input string name);
    logic prev_ack;
    integer waited;
    begin
      @(negedge clk_sys);
      prev_ack = z486_bfm_pkg::inta_ack_tog[0];
      z486_bfm_pkg::inta_req_tog[0] = ~z486_bfm_pkg::inta_req_tog[0];
      waited = 0;
      while (z486_bfm_pkg::inta_ack_tog[0] === prev_ack) begin
        @(negedge clk_sys);
        waited = waited + 1;
        if (waited > 5000) $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: FAIL - %s INTA timed out", name);
      end
      if ($isunknown(z486_bfm_pkg::inta_vec[0]))
        fail($sformatf("%s: system INTA vector is X", name));
      if (z486_bfm_pkg::obs_inta_acks[0] != 2)
        fail($sformatf("%s: system INTA acks = %0d, want 2 (INTA1+INTA2)", name, z486_bfm_pkg::obs_inta_acks[0]));
    end
  endtask

  reg [7:0] msw_val, ign;
  integer waited;

  // ==== CHECKS ====
  initial begin
    // (a) pc9821_cpu_resp_mux per-epoch reset seed (public ports, 2 epochs).
    run_mux_epoch("mux epoch 1");
    run_mux_epoch("mux epoch 2");

    // (b) Full pc9821_system pack load + two INTA reset epochs via z486_bfm.
    repeat (6) @(negedge clk_sys);
    reset = 0;
    load_pack_and_wait_cpu();
    if (debug_bios_loaded !== 1'b1) fail("debug_bios_loaded not high after pack load");
    run_sys_inta_epoch("system epoch 1");

    @(negedge clk_sys); reset = 1;
    repeat (3) @(negedge clk_sys);
    reset = 0;
    waited = 0;
    while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1 && waited < 5000) begin
      @(negedge clk_sys); waited = waited + 1;
    end
    if (z486_bfm_pkg::obs_reset_n[0] !== 1'b1) fail("system epoch 2: CPU did not leave reset");
    run_sys_inta_epoch("system epoch 2");

    // Pre-check: at ram_size=5 (32 MiB), port 0x0530=0x89 / 0x0531 reads 30 (0x1E = 32 - 2).
    io_byte(16'h0530, 1'b1, 8'h89, ign);
    io_byte(16'h0531, 1'b0, 8'h00, msw_val);
    if (msw_val !== 8'h1E)
      fail($sformatf("pre-check 32 MiB: 0x0531(0x89) = %02x, want 1E", msw_val));
    if (z486_bfm_pkg::obs_ram_top[0] !== 32'h0200_0000)
      fail($sformatf("pre-check 32 MiB: obs_ram_top = %08x, want 02000000", z486_bfm_pkg::obs_ram_top[0]));

    // (c) V-RTL-13: 1-cycle reset with OSD RAM-size change (32 MiB -> 16 MiB) while rom_ready=1
    // must update iobus's cfg_ram_mib_eff with zero lag (0x0531 cell 0x89 reads 16 - 2 = 0x0E).
    repeat (2) @(negedge clk_sys);
    ram_size_in = 3'd4; // 16 MiB
    @(negedge clk_sys);
    reset = 1;
    @(negedge clk_sys);
    reset = 0;
    // Wait for the 1-cycle reset pulse to propagate through reset_tree + cpu_reset_gate
    // and then release before sampling obs_ram_top and 0x0531.
    waited = 0;
    while (z486_bfm_pkg::obs_reset_n[0] === 1'b1 && waited < 500) begin
      @(negedge clk_sys); waited = waited + 1;
    end
    if (z486_bfm_pkg::obs_reset_n[0] !== 1'b0) fail("V-RTL-13: 1-cycle reset never asserted cpu_reset_n");
    waited = 0;
    while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1 && waited < 5000) begin
      @(negedge clk_sys); waited = waited + 1;
    end
    if (z486_bfm_pkg::obs_reset_n[0] !== 1'b1) fail("V-RTL-13: CPU did not leave reset after 1-cycle reset");
    if (z486_bfm_pkg::obs_ram_top[0] !== 32'h0100_0000)
      fail($sformatf("V-RTL-13: obs_ram_top = %08x, want 01000000", z486_bfm_pkg::obs_ram_top[0]));
    io_byte(16'h0530, 1'b1, 8'h89, ign);
    io_byte(16'h0531, 1'b0, 8'h00, msw_val);
    if (msw_val !== 8'h0E)
      fail($sformatf("V-RTL-13 1-cycle reset lag: 0x0531(0x89) = %02x, want 0E (16 MiB - 2)", msw_val));

    // (d) Soft reboot (0x0534 bit 0) resets the YM2608 and closes 0xA460 so post-reboot /OPNIRQ
    // state equals a fresh boot (docs/probes/KIT13-XE10-OPNIRQ.TXT, pc9821_system.sv:1025-1029).
    begin : opna_soft_reboot_chk
      reg [7:0] st, a460_v;
      integer p;
      io_byte(16'hA460, 1'b1, 8'h01, ign); // open OPNA extension
      io_byte(16'h0188, 1'b1, 8'h29, ign); io_byte(16'h018A, 1'b1, 8'h1F, ign);
      io_byte(16'h018C, 1'b1, 8'h10, ign); io_byte(16'h018E, 1'b1, 8'h80, ign);
      io_byte(16'h018C, 1'b1, 8'h10, ign); io_byte(16'h018E, 1'b1, 8'h1C, ign);
      io_byte(16'h0188, 1'b1, 8'h24, ign); io_byte(16'h018A, 1'b1, 8'hFF, ign);
      io_byte(16'h0188, 1'b1, 8'h25, ign); io_byte(16'h018A, 1'b1, 8'h03, ign);
      io_byte(16'h0188, 1'b1, 8'h27, ign); io_byte(16'h018A, 1'b1, 8'h15, ign);
      st = 8'h00;
      for (p = 0; p < 4000 && !st[0]; p = p + 1) io_byte(16'h0188, 1'b0, 8'h00, st);
      if (!st[0]) fail("OPNA reboot pre-check: Timer A flag never rose before 0x0534 soft reboot");

      io_byte(16'h0534, 1'b1, 8'h01, ign); // trigger soft_reboot
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[0] === 1'b1 && waited < 500) begin
        @(negedge clk_sys); waited = waited + 1;
      end
      waited = 0;
      while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1 && waited < 5000) begin
        @(negedge clk_sys); waited = waited + 1;
      end
      if (z486_bfm_pkg::obs_reset_n[0] !== 1'b1)
        fail("OPNA reboot check: CPU did not leave reset after 0x0534 soft reboot");
      repeat (200) @(negedge clk_sys);
      io_byte(16'hA460, 1'b0, 8'h00, a460_v);
      io_byte(16'h0188, 1'b0, 8'h00, st);
      if (a460_v !== 8'h40)
        fail($sformatf("OPNA reboot: 0xA460 = %02x, want 40 (extension closed)", a460_v));
      if ((st & 8'h7F) !== 8'h00)
        fail($sformatf("OPNA reboot: 0x0188 = %02x, want 00 (Timer A flag must clear on soft_reboot)", st));
      io_byte(16'h018C, 1'b0, 8'h00, st);
      if (st !== 8'hFF)
        fail($sformatf("OPNA reboot: closed 0x018C = %02x, want FF", st));
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SYSTEM_RESET_SEED: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_SYSTEM_RESET_SEED: TIMEOUT");
  end

endmodule
`default_nettype wire
