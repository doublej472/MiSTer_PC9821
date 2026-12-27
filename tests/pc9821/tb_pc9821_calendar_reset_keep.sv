// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_RESET_KEEP: the calendar of the real pc9821_system keeps its time through every reset, as the Xe10's battery-backed uPD4990A does: the host time hps_io receives before the guest first runs (the RTC update Main_MiSTer sends at core load, RTC[64] toggling) is loaded when it arrives, a later update is loaded while the guest has still not run, and from then on - through the first firmware load raising cpu_run, platform reset pulses of 1 to 40 clocks, a host update once the guest has run, and a second pack download that drops and raises cpu_run - the date and time stay that update's and the one-second divider keeps counting clock for clock, never restarted - FAIL-FIRST, every platform reset (and every cpu_run rise) reloaded the host's last snapshot, which hps_io refreshes once a minute, so the guest clock jumped back by up to 59 s.

`timescale 1ns / 1ps

module tb_pc9821_calendar_reset_keep;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;

  reg  [55:0] rtc = 56'h00_00_00_00_00_00_00;
  reg         rtc_upd = 1'b0;

  integer errors = 0;
  task automatic fail(input string message);
    begin
      if (errors < 20) $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== THE RESET THIS BENCH DRIVES (pc9821_system's `reset` port) ====
  reg reset = 1'b1;
  wire pack_load_hold;

  // ==== THE BACKEND (the loader writes the pack through it) ====
  wire [31:0] mem0_addr, mem0_din, mem0_din_hi;
  wire [3:0]  mem0_be;
  wire [7:0]  mem0_burstcount;
  wire        mem0_valid, mem0_write, mem0_gath;
  wire [440:0] mem0_gath_extra;
  wire [31:0] mem0_dout;
  wire        mem0_resp_valid, mem0_ready;
  wire        model_busy;
  wire [127:0] unused_line;
  wire        unused_line_valid;
  wire [31:0] model_accepts, model_beats;
  wire [0:0] rst_top;
  pc9821_reset_tree #(.N(1)) u_top_tree (.clk(clk_sys), .reset(reset), .q(rst_top));
  wire backend_reset = rst_top[0] && !pack_load_hold;

  sdram_backend_model #(
      .ACCEPT_TO_RESP(5), .WRITE_BUSY(3), .LINE_RESP(0), .WORDS_LOG2(16)
  ) backend (
      .clk(clk_sys), .reset(backend_reset),
      .valid(mem0_valid), .ready(mem0_ready),
      .write(mem0_write), .addr(mem0_addr), .din(mem0_din), .din_hi(mem0_din_hi),
      .gath(mem0_gath), .gath_extra(mem0_gath_extra),
      .be(mem0_be), .burstcount(mem0_burstcount),
      .dout(mem0_dout), .resp_valid(mem0_resp_valid),
      .line_dout(unused_line), .line_resp_valid(unused_line_valid),
      .busy(model_busy), .accepts(model_accepts), .beats(model_beats)
  );

  reg         ioctl_download = 1'b0;
  reg  [15:0] ioctl_index = 16'd0;
  reg         ioctl_wr = 1'b0;
  reg  [26:0] ioctl_addr = 27'd0;
  reg  [15:0] ioctl_dout = 16'd0;
  wire        ioctl_wait;

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b0), .MPU_EN(1'b1), .SDRAM_PHASE_DYN(1'b1),
      .PERF_LOG_EN(1'b1)
  ) dut (
      .clk_sys(clk_sys),
      .reset(reset), .hps_apply_reset(1'b0),
      .rtc(rtc), .rtc_upd(rtc_upd),
      .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0),
      .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(backend_reset || model_busy),
      .ext_mem0_addr(mem0_addr), .ext_mem0_din(mem0_din), .ext_mem0_din_hi(mem0_din_hi),
      .ext_mem0_gath(mem0_gath), .ext_mem0_gath_extra(mem0_gath_extra),
      .ext_mem0_be(mem0_be), .ext_mem0_burstcount(mem0_burstcount),
      .ext_mem0_valid(mem0_valid), .ext_mem0_write(mem0_write),
      .ext_mem0_dout(mem0_dout), .ext_mem0_resp_valid(mem0_resp_valid),
      .ext_mem0_ready(mem0_ready),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index), .ioctl_wr(ioctl_wr),
      .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .pack_load_hold(pack_load_hold),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0),
      .img_ack(1'b0), .img_buff_addr(13'd0), .img_buff_din(16'd0),
      .img_buff_wr(1'b0),
      .cd_mounted(1'b0), .cd_size(64'd0), .cd_ack(1'b0), .cdda_req(1'b0), .cdda_req4(1'b0),
      .cdda_played(1'b0), .cdda_flush(),
      .ps2_kbclk_in(1'b1), .ps2_kbdat_in(1'b1), .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1),
      .mpu_present(1'b1),
      .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .ram_size(3'd0), .ram_size_max(3'd0)
  );

  // ==== CHECKS ====
  wire [55:0] cal_time = {dut.calendar.c_wday, dut.calendar.c_year, dut.calendar.c_month,
                          dut.calendar.c_day, dut.calendar.c_hour, dut.calendar.c_min,
                          dut.calendar.c_sec};
  integer cyc = 0;
  always @(posedge clk_sys) cyc <= cyc + 1;
  wire cpu_run = dut.cpu_run;

  reg [55:0] want_time;
  integer    mark_cyc, mark_div;
  task automatic mark;
    begin
      @(negedge clk_sys);
      mark_cyc = cyc;
      mark_div = dut.calendar.hz_cnt * dut.calendar.HZ_PRE_N + dut.calendar.hz_pre;
    end
  endtask
  task automatic expect_kept(input string what);
    integer d;
    begin
      @(negedge clk_sys);
      d = dut.calendar.hz_cnt * dut.calendar.HZ_PRE_N + dut.calendar.hz_pre;
      if (cal_time !== want_time) begin
        $display("  %0s: time %014x, want %014x", what, cal_time, want_time);
        fail({what, ": the calendar's date and time changed"});
      end
      if (d - mark_div != cyc - mark_cyc) begin
        $display("  %0s: the divider moved %0d in %0d clocks", what, d - mark_div, cyc - mark_cyc);
        fail({what, ": the one-second divider was restarted"});
      end
    end
  endtask

  task automatic host_update(input [55:0] t);
    begin
      @(negedge clk_sys);
      rtc = t;
      rtc_upd = ~rtc_upd;
    end
  endtask

  task automatic wait_run;
    integer n;
    begin
      n = 0;
      while (cpu_run !== 1'b1 && n < 2_000_000) begin @(negedge clk_sys); n = n + 1; end
      repeat (40) @(negedge clk_sys);
      if (cpu_run !== 1'b1) fail("the pack did not load (cpu_run low)");
    end
  endtask

  // ==== STIMULUS ====
  localparam integer WORDS = 64;
  task automatic download(input integer pass);
    integer i;
    begin
      @(negedge clk_sys);
      ioctl_index = 16'd0;
      repeat (4) @(negedge clk_sys);
      ioctl_download = 1'b1;
      repeat (12) @(negedge clk_sys);
      for (i = 0; i < WORDS; i = i + 1) begin
        while (ioctl_wait) @(negedge clk_sys);
        ioctl_addr = 27'(i * 2);
        ioctl_dout = 16'hA500 ^ 16'(i * 37) ^ 16'(pass << 12);
        ioctl_wr   = 1'b1;
        @(negedge clk_sys);
        ioctl_wr   = 1'b0;
        repeat (3) @(negedge clk_sys);
      end
      while (ioctl_wait) @(negedge clk_sys);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr   = 1'b1;
      @(negedge clk_sys);
      ioctl_wr   = 1'b0;
      while (ioctl_wait) @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
      ioctl_download = 1'b0;
    end
  endtask

  reg [15:0] lfsr = 16'hACE1;
  task automatic pulses(input integer n);
    integer k, w, g;
    begin
      for (k = 0; k < n; k = k + 1) begin
        lfsr = {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        w = 1 + (lfsr % 40);
        lfsr = {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        g = 1 + (lfsr % 60);
        @(negedge clk_sys) reset = 1'b1;
        repeat (w) @(negedge clk_sys);
        reset = 1'b0;
        repeat (g) @(negedge clk_sys);
      end
    end
  endtask

  initial begin
    repeat (20) @(negedge clk_sys);
    reset = 1'b0;
    repeat (20) @(negedge clk_sys);

    // The host time at core load, then a second update before the guest runs.
    host_update(56'h05_26_09_12_12_34_56);
    repeat (4) @(negedge clk_sys);
    if (cal_time !== 56'h05_26_09_12_12_34_56) fail("the host's update at core load was not loaded");
    pulses(10);
    host_update(56'h05_26_09_12_12_35_56);
    repeat (4) @(negedge clk_sys);
    want_time = 56'h05_26_09_12_12_35_56;
    if (cal_time !== want_time) fail("a host update before the guest ran was not loaded");
    mark;
    pulses(10);
    expect_kept("resets before the first pack");

    download(1);
    wait_run;
    expect_kept("the first pack load (cpu_run rises)");

    pulses(60);
    expect_kept("platform resets with the guest running");

    host_update(56'h05_26_09_12_12_36_56);
    repeat (40) @(negedge clk_sys);
    rtc = 56'h05_26_09_12_12_37_00;
    pulses(10);
    expect_kept("a host update after the guest ran, then resets");

    download(2);
    wait_run;
    pulses(20);
    expect_kept("a second pack download (cpu_run drops and rises)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_RESET_KEEP: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CALENDAR_RESET_KEEP: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_RESET_KEEP: TIMEOUT");
  end

endmodule
