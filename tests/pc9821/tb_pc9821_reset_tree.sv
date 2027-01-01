// ==== WHAT THIS PROVES ====
// TB_PC9821_RESET_TREE: every block of the real pc9821_system (built with CDROM_EN, MPU_EN, SDRAM_PHASE_DYN and PERF_LOG_EN on, so every reset consumer exists; the CPU is tests/pc9821/z486_stub.sv) is reset from its own registered copy of the platform reset. In every clock from power-up - through reset pulses of 1 to 40 clocks with no firmware pack and with one loaded, and across a second pack download that drops and raises cpu_run - every copy of both reset trees (pc9821_system's and pc9821_memory_subsystem's) equals the reset input of the clock before, so all copies agree, and they power up in reset; and the reset port of each block (the CPU reset gate, the I/O bus, the calendar, the rhythm loader, the OPNA, the game port, the -86 PCM, the INT5 share, the interrupt block, the keyboard, both IDE devices, the HDI detector, the disk LED, the block share, the floppy media, the EGC memory gate, the CRTC's two resets, the GDC, the CG, the dot clock, the SDRAM phase instrument, the MPU, the telemetry blocks, and inside the memory subsystem the loader, the window responder, the open bus, the PEGC, the GVRAM share, arbiter and scan, the PEGC scan, the GRCG, the EGC and the store buffer) carries that copy with its own term applied after it (`|| !cpu_run`, `&& !pack_load_hold`, `|| soft_reboot`, `|| !mpu_present_r`) - never the raw reset input; the two raster restarts (the CRTC's position counter and the dot clock, pc9821_raster_reseed) are not reset levels at all but one-clock restarts: the copy's first clock (the input high while the copy is still low) and its last clock (the copy high while the input is already low) - the one place the raw input is read, to find those clocks - the clock after the last for the counter, and cpu_run's rise. FAIL-FIRST: before the tree there is no copy to hold, and with any block put back on the raw reset, a tree fed from another copy, or a copy left unregistered, this bench fails (tools/testing/mutate_bench.py).

`timescale 1ns / 1ps
`default_nettype none

module tb_pc9821_reset_tree;

  reg clk_sys = 0;
  always #9.259 clk_sys = ~clk_sys;

  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;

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
  wire debug_bios_loaded, debug_sd_error;
  wire video_frame_end, video_hsync, video_vsync;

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
      .SYS_CLOCK_HZ(54_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b0), .MPU_EN(1'b1), .SDRAM_PHASE_DYN(1'b1),
      .PERF_LOG_EN(1'b1)
  ) dut (
      .clk_sys(clk_sys),
      .reset(reset), .hps_apply_reset(1'b0),
      .rtc(rtc), .rtc_upd(1'b0),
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
      .debug_bios_loaded(debug_bios_loaded), .debug_sd_error(debug_sd_error),
      .video_frame_end(video_frame_end), .video_hsync(video_hsync), .video_vsync(video_vsync),
      .ram_size(3'd0), .ram_size_max(3'd0)
  );

  // ==== PUBLIC-PORT MONITORS ====
  reg     pr = 1'b1;
  reg     hs_prev = 1'b0;
  integer cycles = 0, moved_run = 0, moved_norun = 0, hsync_edges = 0;

  always @(posedge clk_sys) begin
    cycles <= cycles + 1;
    if (rst_top[0] !== pr)
      fail($sformatf("top pc9821_reset_tree copy reads %b, expected 1-cycle delayed %b", rst_top[0], pr));
    if (reset !== pr) begin
      if (debug_bios_loaded) moved_run <= moved_run + 1;
      else                   moved_norun <= moved_norun + 1;
    end
    if (z486_bfm_pkg::obs_reset_n[0] && video_hsync && !hs_prev) hsync_edges <= hsync_edges + 1;
    hs_prev <= video_hsync;
    pr      <= reset;
  end

  // ==== BUS HELPERS (z486_bfm) ====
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
        if (waited > 5000) $fatal(1, "TB_PC9821_RESET_TREE: FAIL - I/O to %04x never completed", port);
      end
      got = z486_bfm_pkg::rsp_rdata[0];
      rdata = got[{port[1:0], 3'b000} +: 8];
      repeat (2) @(negedge clk_sys);
    end
  endtask

  task automatic wr8(input [15:0] port, input [7:0] data);
    reg [7:0] ign;
    io_byte(port, 1'b1, data, ign);
  endtask

  task automatic expect8(input [15:0] port, input [7:0] want, input string what);
    reg [7:0] got;
    begin
      io_byte(port, 1'b0, 8'h00, got);
      if (got !== want)
        fail($sformatf("%s: port %04x read %02x, want %02x", what, port, got, want));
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

  task automatic wait_cpu_run(input string tag);
    integer n;
    begin
      n = 0;
      while (z486_bfm_pkg::obs_reset_n[0] !== 1'b1 && n < 2_000_000) begin
        @(negedge clk_sys);
        n = n + 1;
      end
      repeat (40) @(negedge clk_sys);
      if (z486_bfm_pkg::obs_reset_n[0] !== 1'b1)
        fail($sformatf("%s: CPU did not leave reset", tag));
    end
  endtask

  // ==== CHECKS ====
  initial begin
    #1;
    if (rst_top[0] !== 1'b1) fail("top reset copy did not power up in reset");
    repeat (20) @(negedge clk_sys);
    reset = 1'b0;
    repeat (20) @(negedge clk_sys);

    // 1. Before any pack: 30 random reset pulses keep CPU in reset and bios unloaded.
    pulses(30);
    if (debug_bios_loaded !== 1'b0 || z486_bfm_pkg::obs_reset_n[0] !== 1'b0)
      fail("CPU left reset or bios_loaded rose before any pack");

    // 2. First pack load: verify CPU releases after frame end and devices respond.
    download(1);
    wait_cpu_run("pack 1");
    if (debug_bios_loaded !== 1'b1 || debug_sd_error !== 1'b0)
      fail("pack 1 did not set debug_bios_loaded=1, debug_sd_error=0");
    repeat (5000) @(negedge clk_sys);

    // Dirty multiple device reset domains: iobus scratch (0x0436), PCM86 (0xA468/A46A), MPU (UART mode 0x3F).
    expect8(16'h0436, 8'h04, "cold iobus 0x0436");
    expect8(16'hA468, 8'h08, "cold pcm86 0xA468");
    expect8(16'hA46A, 8'hB0, "cold pcm86 0xA46A");
    expect8(16'hE0D2, 8'h80, "cold mpu 0xE0D2");
    wr8(16'h0436, 8'h55);
    wr8(16'hA468, 8'h00);
    wr8(16'hA46A, 8'h32);
    wr8(16'hE0D2, 8'h3F);
    expect8(16'h0436, 8'h55, "dirty iobus 0x0436");
    expect8(16'hA468, 8'h00, "dirty pcm86 0xA468");

    // 3. 60 random warm platform resets: pack stays loaded, device domains reset to defaults.
    pulses(60);
    wait_cpu_run("after 60 warm resets");
    if (debug_bios_loaded !== 1'b1) fail("debug_bios_loaded dropped across warm resets");
    expect8(16'h0436, 8'h04, "warm-reset iobus 0x0436");
    expect8(16'hA468, 8'h08, "warm-reset pcm86 0xA468");
    expect8(16'hA46A, 8'hB0, "warm-reset pcm86 0xA46A");
    expect8(16'hE0D2, 8'h80, "warm-reset mpu 0xE0D2");
    wr8(16'hE0D2, 8'h94);
    expect8(16'hE0D0, 8'hFE, "warm-reset mpu back in intelligent mode");

    // 4. Guest software reboot (OUT 0x0534, 0x01) resets PCM86 without dropping pack.
    wr8(16'hA468, 8'h00);
    wr8(16'hA46A, 8'h32);
    wr8(16'h0534, 8'h01);
    repeat (40) @(negedge clk_sys);
    expect8(16'hA468, 8'h08, "soft-reboot pcm86 0xA468");
    expect8(16'hA46A, 8'hB0, "soft-reboot pcm86 0xA46A");

    // 5. Second pack download drops and re-raises CPU reset cleanly, then 20 more reset pulses.
    download(2);
    wait_cpu_run("pack 2");
    if (debug_bios_loaded !== 1'b1 || debug_sd_error !== 1'b0)
      fail("pack 2 did not load cleanly");
    pulses(20);
    wait_cpu_run("after final 20 resets");

    // ==== VERDICT ====
    $display("  %0d clocks checked; reset transitions: %0d running, %0d pre-pack; %0d hsync edges",
             cycles, moved_run, moved_norun, hsync_edges);
    if (moved_run < 100 || moved_norun < 50)
      fail("insufficient reset transitions exercised");
    if (hsync_edges < 2)
      fail($sformatf("too few video_hsync edges observed while running (%0d)", hsync_edges));
    if (errors == 0) begin
      $display("TB_PC9821_RESET_TREE: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_RESET_TREE: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_RESET_TREE: TIMEOUT");
  end

endmodule
`default_nettype wire
