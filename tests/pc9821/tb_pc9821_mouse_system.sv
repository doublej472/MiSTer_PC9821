`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MOUSE_SYSTEM: the bus mouse's periodic interrupt reaches the slave 8259 as IRQ13 through pc9821_system's own wiring: with the mouse's INT# cleared by the guest's 0x7FDF bit-reset write (0x08) the slave PIC's IR5 input rises once per mouse interval, (SYS_CLOCK_HZ/120) at 0xBFDB timing 0 (NP2kai io/mouseif.c mouseint and mouseif_obfdb; the 120 Hz base qemu and MAME agree on), while no other slave input moves with it; and with INT# set again (0x7FDF 0x09) the line stays quiet for two intervals - so a pc9821_system that drops the mouse's line or moves it to another slave input fails here, not only in tools/check/check_wiring.py.

`default_nettype none

module tb_pc9821_mouse_system;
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
      .MPU_EN(1'b1)) dut (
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

  localparam integer PERIOD     = 50_000_000 / 120;
  localparam integer DIP_CYCLES = 50_000_000 / 153_600; // SYS_CLOCK_HZ * 2 / 307200 (~6.51 us)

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
        if (waited > 1_200_000) $fatal(1, "TB_PC9821_MOUSE_SYSTEM: FAIL - CPU never left reset after pack load");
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
        if (waited > 5000) $fatal(1, "TB_PC9821_MOUSE_SYSTEM: FAIL - an I/O access to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[0];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic wr(input [15:0] port, input [7:0] wdata);
    reg [7:0] ignored;
    io_byte(port, 1'b1, wdata, ignored);
  endtask

  task automatic rd(input [15:0] port, output [7:0] rdata);
    io_byte(port, 1'b0, 8'h00, rdata);
  endtask

  task automatic do_inta(output [7:0] vec);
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
        if (waited > 5000) $fatal(1, "TB_PC9821_MOUSE_SYSTEM: FAIL - INTA never completed");
      end
      vec = z486_bfm_pkg::inta_vec[0];
    end
  endtask

  integer cyc = 0;
  always @(posedge clk_sys) cyc <= cyc + 1;

  integer rises, t_first, t_second, others, bad_vec;
  task automatic watch(input integer cycles);
    integer start_cyc;
    reg [7:0] irr, vec;
    begin
      rises = 0; t_first = -1; t_second = -1; others = 0; bad_vec = 0;
      start_cyc = cyc;
      while ((cyc - start_cyc) < cycles) begin
        @(posedge clk_sys);
        if (z486_bfm_pkg::obs_intr[0] === 1'b1) begin
          if (rises == 0) t_first = cyc - start_cyc;
          else if (rises == 1) t_second = cyc - start_cyc;
          rises = rises + 1;
          rd(16'h0008, irr);
          if ((irr & 8'h5F) !== 8'h00) others = others + 1;
          do_inta(vec);
          if (vec !== 8'h15) begin
            $display("FAIL: mouse INTA returned vector 0x%02x, want 0x15 (IRQ13)", vec);
            bad_vec = bad_vec + 1;
          end
          wr(16'h0008, 8'h20);
          wr(16'h0000, 8'h20);
          while (z486_bfm_pkg::obs_intr[0] === 1'b1 && (cyc - start_cyc) < cycles)
            @(posedge clk_sys);
        end
      end
    end
  endtask

  // Poll masked slave IRR bit 5 for a high->low->high dip (docs/probes/D3-XE10-MOUI.TXT:33).
  task automatic poll_masked_dip(input integer max_cyc, output integer fall_cyc, output integer rise_cyc, output bit ok);
    integer start_cyc;
    reg [7:0] irr;
    begin
      ok = 1'b0; fall_cyc = -1; rise_cyc = -1;
      start_cyc = cyc;
      rd(16'h0008, irr);
      while (irr[5] && ((cyc - start_cyc) < max_cyc)) rd(16'h0008, irr);
      if (!irr[5]) begin
        fall_cyc = cyc;
        while (!irr[5] && ((cyc - start_cyc) < max_cyc)) rd(16'h0008, irr);
        if (irr[5]) begin
          rise_cyc = cyc;
          ok = 1'b1;
        end
      end
    end
  endtask

  reg [7:0] irr_v, pa_v;
  integer   f1, r1, f2, r2, poll_start, dip_w, low_seen;
  bit       dip_ok;

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk_sys);
    reset = 0;
    load_pack_and_wait_cpu();

    // Disable calendar 32 Hz tick (slave IR7); mask all slave IRQs first to test masked IRR (WD_MASK=8'hBA).
    wr(16'h0128, 8'h00);
    wr(16'h0002, 8'h7F);
    wr(16'h000A, 8'hFF);
    wr(16'h0008, 8'h0A); // OCW3: read slave IRR
    repeat (20) @(negedge clk_sys);

    // 1. Post-reset with INT# set: slave IRR bit 5 stays 0 (D3-XE10-MOUI.TXT:29 irr_s=10).
    rd(16'h0008, irr_v);
    if (irr_v[5] !== 1'b0)
      fail($sformatf("slave IRR bit 5 was %b out of reset (want 0)", irr_v[5]));

    // 2. Masked slave IRR bit 5 tracks the live level and 2-ARTIC-tick dips (WD_MASK bit 5).
    wr(16'hBFDB, 8'h00);
    wr(16'h7FDF, 8'h08);
    poll_start = cyc;
    rd(16'h0008, irr_v);
    while (!irr_v[5] && ((cyc - poll_start) < PERIOD + 10_000)) rd(16'h0008, irr_v);
    if (!irr_v[5])
      fail("masked slave IRR bit 5 never rose after INT# enable");

    // 2a. 0x7FD9 read does not clear slave IRR bit 5 (D3-XE10-MOUI.TXT:47).
    rd(16'h7FD9, pa_v);
    rd(16'h0008, irr_v);
    if (!irr_v[5])
      fail("0x7FD9 read cleared masked slave IRR bit 5");

    // 2b. Two consecutive masked dips: ~DIP_CYCLES wide, spaced by PERIOD.
    poll_masked_dip(PERIOD + 20_000, f1, r1, dip_ok);
    if (!dip_ok)
      fail("masked slave IRR bit 5 never dipped low (missing WD_MASK bit 5 or no dip)");
    else begin
      dip_w = r1 - f1;
      $display("  masked IRR dip 1: width %0d clk (want ~%0d)", dip_w, DIP_CYCLES);
      if (dip_w < DIP_CYCLES - 80 || dip_w > DIP_CYCLES + 80)
        fail($sformatf("masked IRR dip 1 width %0d clk, want %0d +/- 80", dip_w, DIP_CYCLES));
    end

    poll_masked_dip(PERIOD + 20_000, f2, r2, dip_ok);
    if (!dip_ok)
      fail("masked slave IRR bit 5 did not dip a second time");
    else begin
      dip_w = r2 - f2;
      $display("  masked IRR dip 2: width %0d clk, interval %0d clk (want %0d)", dip_w, r2 - r1, PERIOD);
      if (dip_w < DIP_CYCLES - 80 || dip_w > DIP_CYCLES + 80)
        fail($sformatf("masked IRR dip 2 width %0d clk, want %0d +/- 80", dip_w, DIP_CYCLES));
      if ((r2 - r1) < PERIOD - PERIOD / 100 || (r2 - r1) > PERIOD + PERIOD / 100)
        fail($sformatf("masked IRR dip interval %0d clk, want %0d +/- 1%%", r2 - r1, PERIOD));
    end

    // 2c. Disable INT#: masked IRR bit 5 stays high across >1 period (D3-XE10-MOUI.TXT:33 l0=20).
    wr(16'h7FDF, 8'h09);
    poll_start = cyc;
    low_seen = 0;
    while ((cyc - poll_start) < PERIOD + PERIOD / 4) begin
      rd(16'h0008, irr_v);
      if (!irr_v[5]) low_seen = low_seen + 1;
    end
    if (low_seen != 0)
      fail($sformatf("masked slave IRR bit 5 dropped %0d times while INT# was disabled", low_seen));

    // 3. Unmasked slave PIC: drain the held pending request once, then verify silence while disabled.
    wr(16'h000A, 8'h80);
    watch(PERIOD + PERIOD / 4);
    if (rises != 1 || bad_vec != 0 || others != 0)
      fail($sformatf("unmasking held IRR5 delivered %0d IRQs (bad_vec=%0d others=%0d), want exactly 1 IRQ13",
                    rises, bad_vec, others));

    // 4. Unmasked and enabled: delivers IRQ13 (vector 0x15) on every rising edge after EOI.
    wr(16'h7FDF, 8'h08);
    watch(2 * PERIOD + PERIOD / 2);
    $display("  INT# clear (unmasked): %0d IRQ13 rises, first at %0d, interval %0d clk (want %0d), %0d with another slave input up, %0d wrong vector",
             rises, t_first, t_second - t_first, PERIOD, others, bad_vec);
    if (rises < 2)
      fail($sformatf("the mouse interrupt reached the slave's IR5 %0d times in 2.5 intervals (want >= 2)", rises));
    else if ((t_second - t_first) < PERIOD - PERIOD / 100 || (t_second - t_first) > PERIOD + PERIOD / 100)
      fail($sformatf("IR5's interval is %0d clk, want %0d +/- 1%%", t_second - t_first, PERIOD));
    if (others != 0)
      fail("another slave input rose with the mouse's IR5: the line is not the mouse's alone");
    if (bad_vec != 0)
      fail("mouse interrupt did not acknowledge as IRQ13 (vector 0x15)");

    // 5. Disable again while unmasked: zero new IRQ13 rising edges over 2 periods.
    wr(16'h7FDF, 8'h09);
    watch(2 * PERIOD);
    if (rises != 0) fail($sformatf("IR5 rose %0d times after INT# was set again", rises));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_MOUSE_SYSTEM: FAIL - %0d check(s) failed", errors);
    $display("TB_PC9821_MOUSE_SYSTEM: PASS");
    $finish;
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_MOUSE_SYSTEM: TIMEOUT");
  end
endmodule

`default_nettype wire
