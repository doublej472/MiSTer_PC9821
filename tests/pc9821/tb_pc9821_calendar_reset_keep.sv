// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_RESET_KEEP: the calendar of the real pc9821_system keeps its time through every reset, as the Xe10's battery-backed uPD4990A does: the host time hps_io receives before the guest first runs (the RTC update Main_MiSTer sends at core load, RTC[64] toggling) is loaded when it arrives, a later update is loaded while the guest has still not run, and from then on - through the first firmware load raising cpu_run, platform reset pulses of 1 to 40 clocks, a host update once the guest has run, and a second pack download that drops and raises cpu_run - the date and time stay that update's and the one-second divider keeps counting clock for clock, never restarted - FAIL-FIRST, every platform reset (and every cpu_run rise) reloaded the host's last snapshot, which hps_io refreshes once a minute, so the guest clock jumped back by up to 59 s.

`timescale 1ns / 1ps
`default_nettype none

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

  // ==== FAST-CLOCK BLACK-BOX DIVIDER-CONTINUITY RIG (pc9821_rtc_load + pc9821_calendar) ====
  // Verifies clock-for-clock 1 Hz divider continuity via CMD_HOLD's public cdat wave (0->1 at 64 clk, 1->0 at 128 clk).
  reg         f_cal_rst = 1'b1;
  reg  [55:0] f_rtc     = 56'h05_26_09_12_12_35_56;
  reg         f_rtc_upd = 1'b0;
  reg         f_cmd_we  = 1'b0;
  reg   [7:0] f_cmd_din = 8'h00;
  wire        f_timeset, f_rtc_load, f_cdat, f_irq;
  wire  [7:0] f_mode_dout, f_tick_dout;
  pc9821_rtc_load u_fast_rtc_load (
      .clk(clk_sys), .cal_rst(f_cal_rst),
      .rtc(f_rtc), .rtc_upd(f_rtc_upd),
      .cal_timeset(f_timeset), .rtc_load(f_rtc_load)
  );
  pc9821_calendar #(.SYS_CLOCK_HZ(128)) /* time-scaled instance */ u_fast_cal (
      .clk(clk_sys), .rst_n(!f_cal_rst),
      .rtc_bcd(f_rtc), .rtc_load(f_rtc_load),
      .cmd_we(f_cmd_we), .cmd_din(f_cmd_din),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(f_mode_dout),
      .tick_we(1'b0), .tick_rd(1'b0), .tick_din(8'h00), .tick_dout(f_tick_dout),
      .cdat(f_cdat), .irq(f_irq), .timeset_stb(f_timeset)
  );

  // ==== THE RESET THIS BENCH DRIVES (pc9821_system's `reset` port) ====
  reg reset = 1'b1;
  wire pack_load_hold;

  // ==== THE BACKEND (the loader writes the pack through it) ====
  wire [26:0] mem0_addr;
  wire [31:0] mem0_din, mem0_din_hi;
  wire [3:0]  mem0_be;
  wire [3:0]  mem0_burstcount;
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
      .write(mem0_write), .addr({5'd0, mem0_addr}), .din(mem0_din), .din_hi(mem0_din_hi),
      .gath(mem0_gath), .gath_extra(mem0_gath_extra),
      .be(mem0_be), .burstcount({4'd0, mem0_burstcount}),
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
      .ext_mem0_be(mem0_be), .ext_mem0_burst(mem0_burstcount),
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
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1),
      .mpu_present(1'b1),
      .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .ram_size(3'd0), .ram_size_max(3'd0)
  );

  // ==== SECOND DUT FOR LATE-HPS RTC ARRIVAL (V-RTL-11) ====
  reg  [55:0] late_rtc = 56'd0;
  reg         late_rtc_upd = 1'b0;
  reg         late_reset = 1'b1;
  wire        late_pack_hold;
  wire [26:0] lm0_addr;
  wire [31:0] lm0_din, lm0_din_hi, lm0_dout;
  wire [3:0]  lm0_be;
  wire [3:0]  lm0_burst;
  wire        lm0_valid, lm0_write, lm0_gath, lm0_resp, lm0_ready, lm_busy;
  wire [440:0] lm0_gath_extra;
  wire [127:0] lm_uline;
  wire        lm_uline_v;
  wire [31:0] lm_acc, lm_beats;
  wire [0:0]  lrst_top;
  pc9821_reset_tree #(.N(1)) u_late_tree (.clk(clk_sys), .reset(late_reset), .q(lrst_top));
  wire late_be_rst = lrst_top[0] && !late_pack_hold;
  sdram_backend_model #(
      .ACCEPT_TO_RESP(5), .WRITE_BUSY(3), .LINE_RESP(0), .WORDS_LOG2(16)
  ) late_backend (
      .clk(clk_sys), .reset(late_be_rst),
      .valid(lm0_valid), .ready(lm0_ready),
      .write(lm0_write), .addr({5'd0, lm0_addr}), .din(lm0_din), .din_hi(lm0_din_hi),
      .gath(lm0_gath), .gath_extra(lm0_gath_extra),
      .be(lm0_be), .burstcount({4'd0, lm0_burst}),
      .dout(lm0_dout), .resp_valid(lm0_resp),
      .line_dout(lm_uline), .line_resp_valid(lm_uline_v),
      .busy(lm_busy), .accepts(lm_acc), .beats(lm_beats)
  );
  reg         late_dl = 1'b0, late_wr = 1'b0;
  reg  [26:0] late_addr = 27'd0;
  reg  [15:0] late_dout = 16'd0;
  wire        late_wait;
  pc9821_system #(
      .SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b0), .MPU_EN(1'b1), .SDRAM_PHASE_DYN(1'b1),
      .PERF_LOG_EN(1'b1)
  ) dut_late (
      .clk_sys(clk_sys),
      .reset(late_reset), .hps_apply_reset(1'b0),
      .rtc(late_rtc), .rtc_upd(late_rtc_upd),
      .software_reset(),
      .joystick_dis(2'd0), .joystick_dig_1(14'd0), .joystick_dig_2(14'd0),
      .joystick_ana_1(16'd0), .joystick_ana_2(16'd0),
      .joystick_mode(2'd0), .joystick_timed(2'd0),
      .ext_mem_busy(late_be_rst || lm_busy),
      .ext_mem0_addr(lm0_addr), .ext_mem0_din(lm0_din), .ext_mem0_din_hi(lm0_din_hi),
      .ext_mem0_gath(lm0_gath), .ext_mem0_gath_extra(lm0_gath_extra),
      .ext_mem0_be(lm0_be), .ext_mem0_burst(lm0_burst),
      .ext_mem0_valid(lm0_valid), .ext_mem0_write(lm0_write),
      .ext_mem0_dout(lm0_dout), .ext_mem0_resp_valid(lm0_resp),
      .ext_mem0_ready(lm0_ready),
      .ext_mem1_dout(32'd0), .ext_mem1_resp_valid(1'b0), .ext_mem1_ready(1'b1),
      .ext_mem2_dout(32'd0), .ext_mem2_resp_valid(1'b0), .ext_mem2_ready(1'b1),
      .ioctl_download(late_dl), .ioctl_index(16'd0), .ioctl_wr(late_wr),
      .ioctl_addr(late_addr), .ioctl_dout(late_dout), .ioctl_wait(late_wait),
      .pack_load_hold(late_pack_hold),
      .img_mounted(1'b0), .img_readonly(1'b0), .img_size(64'd0),
      .img_ack(1'b0), .img_buff_addr(13'd0), .img_buff_din(16'd0),
      .img_buff_wr(1'b0),
      .cd_mounted(1'b0), .cd_size(64'd0), .cd_ack(1'b0), .cdda_req(1'b0), .cdda_req4(1'b0),
      .cdda_played(1'b0), .cdda_flush(),
      .ps2_key(11'd0),
      .dbg_uart_byte(), .dbg_uart_we(), .dbg_uart_accept(1'b1),
      .mpu_present(1'b1),
      .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .ram_size(3'd0), .ram_size_max(3'd0)
  );

  int id_main, id_late;

  task automatic io_byte(input int id, input [15:0] port, input bit wr, input [7:0] wdata,
                         output [7:0] rdata);
    logic prev_rsp;
    integer waited;
    reg [31:0] got, din_w;
    begin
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
        if (waited > 5000) $fatal(1, "TB_PC9821_CALENDAR_RESET_KEEP: FAIL - I/O to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[id];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (2) @(negedge clk_sys);
    end
  endtask

  // Read all 48 bits of uPD4990A time via guest ports 0x20 (TIMEREAD/SHIFT/CLK) and 0x33 bit 0 (CDAT),
  // returning canonical 56-bit {wday, year, month_bcd, day, hour, min, sec} matching rtc[55:0].
  task automatic read_calendar(input int id, output [55:0] out_rtc);
    reg [47:0] raw;
    reg  [7:0] p33, ign, mon_bcd;
    reg  [3:0] mon_dec, wday;
    integer b;
    begin
      // CMD_TIMEREAD (3): STB 0 -> 1 -> 0
      io_byte(id, 16'h0020, 1'b1, 8'h03, ign);
      io_byte(id, 16'h0020, 1'b1, 8'h0B, ign);
      io_byte(id, 16'h0020, 1'b1, 8'h03, ign);
      // CMD_SHIFT (1): STB 0 -> 1 -> 0
      io_byte(id, 16'h0020, 1'b1, 8'h01, ign);
      io_byte(id, 16'h0020, 1'b1, 8'h09, ign);
      io_byte(id, 16'h0020, 1'b1, 8'h01, ign);
      raw = 48'd0;
      for (b = 0; b < 48; b = b + 1) begin
        io_byte(id, 16'h0033, 1'b0, 8'h00, p33);
        raw[b] = p33[0];
        // CLK pulse (bit 4) while keeping CMD_SHIFT
        io_byte(id, 16'h0020, 1'b1, 8'h11, ign);
        io_byte(id, 16'h0020, 1'b1, 8'h01, ign);
      end
      // raw = {c_year[47:40], month_dec[39:36], wday[35:32], c_day[31:24], c_hour[23:16], c_min[15:8], c_sec[7:0]}
      mon_dec = raw[39:36];
      wday    = raw[35:32];
      mon_bcd = (mon_dec >= 4'd10) ? (8'h10 | {4'h0, mon_dec - 4'd10}) : {4'h0, mon_dec};
      out_rtc = {{4'h0, wday}, raw[47:40], mon_bcd, raw[31:24], raw[23:16], raw[15:8], raw[7:0]};
    end
  endtask

  task automatic host_update(input [55:0] t);
    begin
      @(negedge clk_sys);
      rtc = t;
      rtc_upd = ~rtc_upd;
    end
  endtask

  task automatic wait_run(input int id, input string tag);
    integer n;
    begin
      n = 0;
      while (z486_bfm_pkg::obs_reset_n[id] !== 1'b1 && n < 2_000_000) begin
        @(negedge clk_sys);
        n = n + 1;
      end
      repeat (40) @(negedge clk_sys);
      if (z486_bfm_pkg::obs_reset_n[id] !== 1'b1)
        fail($sformatf("%s: the pack did not load (obs_reset_n low)", tag));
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

  task automatic expect_cal_time(input int id, input [55:0] want, input string what);
    reg [55:0] got;
    begin
      read_calendar(id, got);
      if (got !== want) begin
        $display("  %0s: calendar read %014x, want %014x", what, got, want);
        fail({what, ": the calendar's date and time changed"});
      end
    end
  endtask

  // Fast-clock (128 Hz) divider continuity check via CMD_HOLD's public 1 Hz wave on cdat.
  task automatic check_fast_divider_continuity();
    integer c, rise_c, fall_c;
    reg prev_cdat;
    begin
      @(negedge clk_sys);
      f_cal_rst = 1'b1;
      f_rtc     = 56'h05_26_09_12_12_35_56;
      f_rtc_upd = ~f_rtc_upd;
      @(negedge clk_sys);
      // Release cal_rst so guest starts running (locks out further host rtc_load).
      f_cal_rst = 1'b0;
      // Enter CMD_HOLD (0x00 -> 0x08 -> 0x00) to expose 1 Hz hz_half wave on public cdat.
      @(negedge clk_sys); f_cmd_din = 8'h00; f_cmd_we = 1'b1;
      @(negedge clk_sys); f_cmd_din = 8'h08; f_cmd_we = 1'b1;
      @(negedge clk_sys); f_cmd_din = 8'h00; f_cmd_we = 1'b1;
      @(negedge clk_sys); f_cmd_we = 1'b0;

      // Wait for a clean 0->1 edge on cdat (half-second boundary).
      prev_cdat = f_cdat;
      c = 0;
      while (!(f_cdat && !prev_cdat) && c < 200) begin
        prev_cdat = f_cdat;
        @(negedge clk_sys);
        c = c + 1;
      end
      if (!(f_cdat && !prev_cdat)) fail("fast divider: never observed initial cdat 1 Hz rising edge");

      // Now pulse cal_rst AND toggle f_rtc_upd while cdat is high (must NOT restart the 128-cycle divider!).
      c = 0;
      fall_c = -1;
      rise_c = -1;
      for (c = 1; c <= 140; c = c + 1) begin
        @(negedge clk_sys);
        if (c == 10) f_cal_rst = 1'b1;
        if (c == 16) begin
          f_cal_rst = 1'b0;
          f_rtc = 56'h05_26_09_12_12_36_00;
          f_rtc_upd = ~f_rtc_upd;
        end
        // Re-assert CMD_HOLD after cal_rst cleared wave.
        if (c == 18) begin f_cmd_din = 8'h00; f_cmd_we = 1'b1; end
        if (c == 19) begin f_cmd_din = 8'h08; f_cmd_we = 1'b1; end
        if (c == 20) begin f_cmd_din = 8'h00; f_cmd_we = 1'b1; end
        if (c == 21) begin f_cmd_we = 1'b0; end
        if (c > 22 && fall_c < 0 && !f_cdat) fall_c = c;
        if (fall_c > 0 && rise_c < 0 && f_cdat) rise_c = c;
      end
      if (fall_c != 64 || rise_c != 128)
        fail($sformatf("fast divider: cdat fell at %0d (want 64) and rose at %0d (want 128) across cal_rst + rtc_upd",
                       fall_c, rise_c));
    end
  endtask

  // ==== CHECKS ====
  reg [55:0] want_time, got_late;
  initial begin
    repeat (20) @(negedge clk_sys);
    id_main = z486_bfm_pkg::find_inst("dut.");
    id_late = z486_bfm_pkg::find_inst("dut_late");
    check_fast_divider_continuity();

    reset = 1'b0;
    repeat (20) @(negedge clk_sys);

    // The host time at core load, then a second update before the guest runs.
    host_update(56'h05_26_09_12_12_34_56);
    repeat (4) @(negedge clk_sys);
    pulses(10);
    host_update(56'h05_26_09_12_12_35_56);
    repeat (4) @(negedge clk_sys);
    want_time = 56'h05_26_09_12_12_35_56;
    pulses(10);

    download(1);
    wait_run(id_main, "first pack load");
    expect_cal_time(id_main, want_time, "the first pack load (cpu_run rises)");

    pulses(60);
    wait_run(id_main, "after 60 platform resets");
    expect_cal_time(id_main, want_time, "platform resets with the guest running");

    host_update(56'h05_26_09_12_12_36_56);
    repeat (40) @(negedge clk_sys);
    rtc = 56'h05_26_09_12_12_37_00;
    pulses(10);
    wait_run(id_main, "after host update and resets");
    expect_cal_time(id_main, want_time, "a host update after the guest ran, then resets");

    download(2);
    wait_run(id_main, "second pack download");
    pulses(20);
    wait_run(id_main, "after second pack resets");
    expect_cal_time(id_main, want_time, "a second pack download (cpu_run drops and rises)");

    // ---- V-RTL-11: Late HPS RTC arrival after cpu_run with zero initial rtc ----
    begin : late_hps_rtc_test
      integer li;
      late_reset = 1'b0;
      repeat (10) @(negedge clk_sys);
      late_dl = 1'b1;
      repeat (8) @(negedge clk_sys);
      for (li = 0; li < 4; li = li + 1) begin
        while (late_wait) @(negedge clk_sys);
        late_addr = 27'(li * 2);
        late_dout = 16'h1234;
        late_wr   = 1'b1;
        @(negedge clk_sys);
        late_wr   = 1'b0;
        repeat (2) @(negedge clk_sys);
      end
      while (late_wait) @(negedge clk_sys);
      late_addr = 27'h00F_FFFE;
      late_dout = 16'hFFFF;
      late_wr   = 1'b1;
      @(negedge clk_sys);
      late_wr   = 1'b0;
      while (late_wait) @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
      late_dl = 1'b0;
      wait_run(id_late, "V-RTL-11 dut_late");

      // Calendar must NOT have been clobbered to invalid 00/00/00!
      read_calendar(id_late, got_late);
      if (got_late[39:24] !== 16'h0101) begin
        $display("  V-RTL-11: month/day=%04x, want 0101 (clobbered by zero rtc)", got_late[39:24]);
        fail("V-RTL-11: zero rtc clobbered calendar default date to 00/00");
      end
      // Now late HPS RTC arrives: must load!
      @(negedge clk_sys);
      late_rtc     = 56'h05_26_09_12_14_15_16;
      late_rtc_upd = ~late_rtc_upd;
      repeat (6) @(negedge clk_sys);
      expect_cal_time(id_late, 56'h05_26_09_12_14_15_16, "V-RTL-11: late HPS rtc_upd");
      // A subsequent HPS RTC toggle must be ignored (calendar now running freely).
      @(negedge clk_sys);
      late_rtc     = 56'h05_26_09_12_14_16_16;
      late_rtc_upd = ~late_rtc_upd;
      repeat (6) @(negedge clk_sys);
      expect_cal_time(id_late, 56'h05_26_09_12_14_15_16, "V-RTL-11: second late_rtc_upd ignored");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_RESET_KEEP: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_CALENDAR_RESET_KEEP: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_RESET_KEEP: TIMEOUT");
  end

endmodule
`default_nettype wire
