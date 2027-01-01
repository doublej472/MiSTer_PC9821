`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_THROTTLE:
// The OSD CPU Speed throttle slows the CPU and only the CPU, through the real CPU, bridge, memory and I/O path: at 33, 25, 16, 12, 8, 6, 4, 1 and 0.5 MHz a 4096-iteration INC/DEC/JNZ takes the clock ratio times its full-speed time (within 3%), a 12288-dword REP STOSD takes at least one throttled CPU edge per dword (the throttle acts inside the REP, which an instruction-boundary throttle cannot), every timed interval (the REP STOSD, a DEC/JNZ and the INC/DEC/JNZ) is its CPU-edge count at the rate the OSD label names (hard-coded from CONF_STR, not read from pc9821_cpu_throttle's rate table), and the guest's architectural results - a data-dependent checksum over the region re-read after a whole-L1 flush, and the region itself - are identical at every setting, with a CPU reset, an I/O read, burst line fills (their first beat in the CPU clock that accepts the read, once a CPU clock is longer than the memory's latency), the 0x043F flush, an INTA and a code fetch from the absent ROM area (its #UD taken at DC00:0000) all crossing the gated-clock bridge on the way; and at every setting an IRQ0 the 8259 raises a few platform cycles after it acknowledges IRQ2 (its INT low for less than one throttled CPU clock) is still taken once the IRQ2 handler's IRET sets IF (a 486 samples INTR as a level, so INTR need not be seen low between two requests).

module tb_pc9821_throttle;
  localparam integer SYS_HZ  = 50_000_000;
  localparam integer SYS_KHZ = SYS_HZ / 1000;
  localparam integer N_DWORDS = 12288;
  localparam integer N_LOOP   = 4096;

  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  integer tb_cycles = 0;
  always @(posedge clk_sys) tb_cycles = tb_cycles + 1;

  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait;
  wire [31:0] ext_mem0_addr, ext_mem0_din, ext_mem0_dout;
  wire [3:0] ext_mem0_be;
  wire [7:0] ext_mem0_burstcount;
  wire ext_mem0_valid, ext_mem0_write, ext_mem0_ready, ext_mem0_resp_valid;
  wire [7:0] debug_post_code;
  wire debug_post_write, debug_bios_loaded;
  wire [15:0] cpu_cs;
  wire [31:0] cpu_eip, cpu_cs_base;
  wire [7:0] video_r, video_g, video_b;
  wire video_ce, video_blank_n, video_hsync, video_vsync;
  reg [2:0] ram_size = 3'd5, ram_size_max = 3'd5;
  reg [3:0] cpu_speed_sel = 4'd0;
  reg [15:0] pack_words [0:17'h187ff];

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(SYS_HZ), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b1)
  ) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0),
      .ext_mem_busy(1'b0),
      .ext_mem0_addr(ext_mem0_addr), .ext_mem0_din(ext_mem0_din),
      .ext_mem0_dout(ext_mem0_dout), .ext_mem0_resp_valid(ext_mem0_resp_valid),
      .ext_mem0_be(ext_mem0_be), .ext_mem0_burst(ext_mem0_burstcount),
      .ext_mem0_ready(ext_mem0_ready),
      .ext_mem0_valid(ext_mem0_valid), .ext_mem0_write(ext_mem0_write),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
      .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .ps2_key(11'd0), .ram_size(ram_size), .ram_size_max(ram_size_max),
      .cpu_speed_sel(cpu_speed_sel),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .debug_post_code(debug_post_code), .debug_post_write(debug_post_write),
      .debug_bios_loaded(debug_bios_loaded), .cpu_cs(cpu_cs),
      .cpu_eip(cpu_eip), .cpu_cs_base(cpu_cs_base),
      .video_ce(video_ce), .video_blank_n(video_blank_n),
      .video_hsync(video_hsync), .video_vsync(video_vsync),
      .video_r(video_r), .video_g(video_g), .video_b(video_b)
  );
  sdram_backend_model #(
      .ACCEPT_TO_RESP(4), .WRITE_BUSY(3), .LINE_RESP(0), .WORDS_LOG2(24)
  ) u_mem (
      .clk(clk_sys), .reset(reset),
      .valid(ext_mem0_valid), .ready(ext_mem0_ready), .write(ext_mem0_write),
      .addr(ext_mem0_addr), .din(ext_mem0_din), .din_hi(32'd0), .be(ext_mem0_be),
      .burstcount(ext_mem0_burstcount),
      .dout(ext_mem0_dout), .resp_valid(ext_mem0_resp_valid),
      .busy(), .accepts(), .beats()
  );

  // ==== STIMULUS ====
  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk_sys);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk_sys);
      ioctl_wr = 0;
    end
  endtask

  integer t_c0, t_c1, t_c2, t_ca;
  reg seen_c8, seen_c7, seen_c4, seen_c6, seen_c5, seen_cf;
  always @(posedge clk_sys) if (debug_post_write) begin
    case (debug_post_code)
      8'hC8: seen_c8 = 1'b1;
      8'hC0: t_c0 = tb_cycles;
      8'hC1: t_c1 = tb_cycles;
      8'hC2: t_c2 = tb_cycles;
      8'hCA: t_ca = tb_cycles;
      8'hC7: seen_c7 = 1'b1;
      8'hC4: seen_c4 = 1'b1;
      8'hC6: seen_c6 = 1'b1;
      8'hC5: seen_c5 = 1'b1;
      8'hCF: seen_cf = 1'b1;
      8'hEF: $fatal(1, "speed %0d: the VSYNC interrupt never reached the CPU (no INTA through the bridge)", cpu_speed_sel);
      default: ;
    endcase
  end

  function automatic integer rate_khz(input [3:0] sel);
    case (sel)
      4'd1:    rate_khz = 33000;
      4'd2:    rate_khz = 25000;
      4'd3:    rate_khz = 16000;
      4'd4:    rate_khz = 12000;
      4'd5:    rate_khz = 8000;
      4'd6:    rate_khz = 6000;
      4'd7:    rate_khz = 4000;
      4'd11:   rate_khz = 1000;
      4'd13:   rate_khz = 500;
      default: rate_khz = SYS_KHZ;
    endcase
  endfunction

  localparam integer N_RUNS = 10;
  localparam [4*N_RUNS-1:0] SELS = {4'd13, 4'd11, 4'd7, 4'd6, 4'd5, 4'd4, 4'd3, 4'd2, 4'd1, 4'd0};
  reg [31:0] checksum [0:N_RUNS-1];
  reg [31:0] region_hash [0:N_RUNS-1];
  integer rep_t [0:N_RUNS-1], loop_t [0:N_RUNS-1], body_t [0:N_RUNS-1];
  reg [3:0] sel_of [0:N_RUNS-1];
  integer run_i, k;
  reg [31:0] h;

  task automatic do_run(input integer idx, input [3:0] sel);
    integer budget, budget_max;
    reg [31:0] irq_counts;
    begin
      sel_of[idx] = sel;
      cpu_speed_sel = sel;
      seen_c8 = 0; seen_c7 = 0; seen_c4 = 0; seen_c6 = 0; seen_c5 = 0; seen_cf = 0;
      t_c0 = -1; t_c1 = -1; t_c2 = -1; t_ca = -1;
      reset = 1;
      repeat (8) @(posedge clk_sys);
      @(negedge clk_sys);
      reset = 0;
      budget = 0;
      budget_max = 60_000_000;
      if ($value$plusargs("BUDGET=%d", budget_max)) ;
      while (!seen_cf && budget < budget_max) begin
        @(posedge clk_sys);
        budget = budget + 1;
      end
      if (!seen_cf)
        $fatal(1, "speed %0d: the guest did not finish in %0d cycles (CS:EIP=%04x:%08x, C6=%0d C5=%0d)",
               sel, budget_max, cpu_cs, cpu_eip, seen_c6, seen_c5);
      if (!seen_c8) $fatal(1, "speed %0d: the guest skipped its CPU-reset leg", sel);
      if (!seen_c7) $fatal(1, "speed %0d: the absent-area fetch raised no #UD", sel);
      if (!seen_c4) $fatal(1, "speed %0d: no interrupt was taken", sel);
      if (!seen_c6 || !seen_c5)
        $fatal(1, "speed %0d: the re-request leg did not complete (C6=%0d C5=%0d)", sel, seen_c6, seen_c5);
      if (t_c0 < 0 || t_c1 < 0 || t_c2 < 0 || t_ca < 0) $fatal(1, "speed %0d: a timing marker is missing", sel);
      repeat (2000) @(posedge clk_sys);
      irq_counts = u_mem.mem[32'h0500 >> 2];
      if (irq_counts[23:16] == 8'd0 || irq_counts[31:24] == 8'd0)
        $fatal(1, "speed %0d: re-request leg handlers missing (irq0=%0d vsync_rr=%0d)",
               sel, irq_counts[23:16], irq_counts[31:24]);
      rep_t[idx]  = t_c1 - t_c0;
      loop_t[idx] = t_c2 - t_c1;
      body_t[idx] = t_ca - t_c2;
      checksum[idx] = u_mem.mem[32'h0610 >> 2];
      h = 32'h811c9dc5;
      for (k = 32'h10000 >> 2; k < (32'h10000 + N_DWORDS * 4) >> 2; k = k + 1)
        h = (h ^ u_mem.mem[k]) * 32'h01000193;
      region_hash[idx] = h;
      $display("RUN speed=%0d (%0d kHz): REP STOSD x%0d %0d clk, DEC/JNZ x%0d %0d clk, INC/DEC/JNZ %0d clk, checksum %08x region %08x",
               sel, rate_khz(sel), N_DWORDS, rep_t[idx], N_LOOP, loop_t[idx],
               body_t[idx], checksum[idx], region_hash[idx]);
    end
  endtask

  reg bustrace = 1'b0;
  integer bustrace_sel = 11, bustrace_n = 0;
  always @(posedge clk_sys)
    if (bustrace && !reset && cpu_speed_sel == bustrace_sel[3:0] && bustrace_n < 200000 &&
        ((ext_mem0_valid && ext_mem0_ready) || ext_mem0_resp_valid)) begin
      bustrace_n = bustrace_n + 1;
      $display("BT %0d m0v=%0d rdy=%0d rv=%0d wr=%0d a=%08x bc=%0d din=%08x dout=%08x eip=%04x:%08x",
               tb_cycles, ext_mem0_valid, ext_mem0_ready, ext_mem0_resp_valid, ext_mem0_write,
               ext_mem0_addr, ext_mem0_burstcount, ext_mem0_din, ext_mem0_dout, cpu_cs, cpu_eip);
    end

  // ==== CHECKS ====
  integer errors = 0;
  integer k_run;
  real ratio, want;
  initial begin
    if ($test$plusargs("BUSTRACE")) bustrace = 1'b1;
    if ($value$plusargs("BUSTRACE_SEL=%d", bustrace_sel)) ;
    $readmemh("throttle_pack.mem", pack_words);
    repeat (10) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;
    repeat (2) @(negedge clk_sys);
    ioctl_download = 1;
    for (run_i = 0; run_i < 16'h4000; run_i = run_i + 1)
      send_word(run_i * 2, pack_words[run_i]);
    for (run_i = 0; run_i < 2048; run_i = run_i + 1)
      send_word(27'h0030000 + run_i * 2, pack_words[17'h18000 + run_i]);
    send_word(27'h00F_FFFE, 16'hFFFF);
    ioctl_download = 0;
    begin : wait_for_pack
      integer pack_poll = 0;
      while (!debug_bios_loaded && pack_poll < 2_000_000) begin
        @(posedge clk_sys);
        pack_poll = pack_poll + 1;
      end
      if (!debug_bios_loaded) $fatal(1, "the pack was never loaded (2M cycles)");
    end

    if ($test$plusargs("ONLY_SLOW")) begin
      do_run(N_RUNS - 2, 4'd11);
      $fatal(1, "+ONLY_SLOW is a debug run, not a verdict");
    end
    for (k_run = 0; k_run < N_RUNS; k_run = k_run + 1)
      do_run(k_run, SELS[4*k_run +: 4]);

    if (body_t[0] <= 0 || rep_t[0] < N_DWORDS || loop_t[0] < 2 * N_LOOP) begin
      $display("FAIL: Full speed baseline timings implausible (rep=%0d loop=%0d body=%0d)",
               rep_t[0], loop_t[0], body_t[0]);
      errors = errors + 1;
    end
    for (run_i = 1; run_i < N_RUNS; run_i = run_i + 1) begin
      want = real'(SYS_KHZ) / real'(rate_khz(sel_of[run_i]));
      ratio = real'(body_t[run_i]) / real'(body_t[0]);
      $display("speed %0d: INC/DEC/JNZ ratio %0.3f (requested %0.3f), REP STOSD ratio %0.3f, REP needs >= %0d clk at one edge per dword",
               sel_of[run_i], ratio, want, real'(rep_t[run_i]) / real'(rep_t[0]),
               $rtoi(N_DWORDS * want));
      if (ratio < want * 0.97 || ratio > want * 1.03) begin
        $display("FAIL: speed %0d: the cached INC/DEC/JNZ ran %0.3fx its full-speed time, want %0.3fx", sel_of[run_i], ratio, want);
        errors = errors + 1;
      end
      if (real'(rep_t[run_i]) < real'(N_DWORDS) * want) begin
        $display("FAIL: speed %0d: the REP STOSD took %0d clk, under one throttled CPU edge per dword (%0d): the REP ran unthrottled",
                 sel_of[run_i], rep_t[run_i], $rtoi(N_DWORDS * want));
        errors = errors + 1;
      end
      if (real'(loop_t[run_i]) < real'(2 * N_LOOP) * want * 0.95) begin
        $display("FAIL: speed %0d: the DEC/JNZ took %0d clk, under 2 throttled CPU edges per iteration (%0d)",
                 sel_of[run_i], loop_t[run_i], $rtoi(2 * N_LOOP * want));
        errors = errors + 1;
      end
      if (checksum[run_i] !== checksum[0] || region_hash[run_i] !== region_hash[0]) begin
        $display("FAIL: speed %0d: the architectural results differ from full speed (checksum %08x vs %08x, region %08x vs %08x)",
                 sel_of[run_i], checksum[run_i], checksum[0], region_hash[run_i], region_hash[0]);
        errors = errors + 1;
      end
    end
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_THROTTLE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_THROTTLE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    repeat (250_000_000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_THROTTLE: watchdog expired");
  end
endmodule
