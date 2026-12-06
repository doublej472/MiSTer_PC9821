`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BOOT:
  // The diagnostic pack boots through the real CPU, memory and I/O path and reaches its own result marker. The cycle count is ASSERTED, not printed: the real backend must reach the marker at exactly 1706091 clk_sys (or 1706074 with the deliberately-selected +FAST_MEM stub), so a timing regression fails the tier instead of moving a line nothing reads. REGRESSION PIN, NOT CONFORMANCE: the two counts are tripwires fitted to this tree's own runs - non-regression evidence, never correctness evidence - and a DELIBERATE timing change is blessed by re-running with +REBASE_CYCLES (which prints the new measured count instead of asserting the old one) and editing the two constants once in the same change, so a timing change cannot be laundered through by re-measuring silently (review benches N9).

module tb_pc9821_boot;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  integer tb_cycles = 0;
  always @(posedge clk_sys) tb_cycles = tb_cycles + 1;
  integer run_ld_at = -1, run_at = -1;
  always @(posedge clk_sys) begin
    if (run_ld_at < 0 && dut.cpu_run_ld) begin run_ld_at = tb_cycles; $display("CPU_RUN loader at %0d", tb_cycles); end
    if (run_at < 0 && dut.cpu_run) begin
      run_at = tb_cycles;
      $display("CPU_RUN released at %0d (the frame-end wait %0d clk_sys)", tb_cycles, run_at - run_ld_at);
    end
  end
    localparam integer BOOT_CYCLES_REAL = 1706091;
    localparam integer BOOT_CYCLES_FAST = 1706074;
    // The REAL-CONTROLLER variant (`BOOT_REAL_SDRAM, tests/pc9821/run_boot_real.sh): the same boot with the
    // core's SDRAM backend (split_sdram_backend over sdram_sync_bridge over sdram.v, ADQM=1, FAST_GRADE=0, at
    // this tier's 50 MHz clk_sys) and sdram_chip_model with every protocol, -7 AC and tREFI check on.
    localparam integer BOOT_CYCLES_REAL_SDRAM = 1706106;
    reg rebase_cycles = 1'b0;
  reg reset = 1;
  reg hps_apply_reset = 0;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;

  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait;

  wire [31:0] ext_mem0_addr, ext_mem0_din;
  wire [31:0] ext_mem0_dout;
  wire [3:0] ext_mem0_be;
  wire [7:0] ext_mem0_burstcount;
  wire ext_mem0_valid, ext_mem0_write;
  wire ext_mem0_ready;
  wire ext_mem0_resp_valid;
  reg  fast_mem = 1'b0;

  wire [7:0] debug_post_code;
  wire debug_post_write, debug_bios_loaded;
  wire [15:0] cpu_cs;
  wire [31:0] cpu_eip, cpu_cs_base;
  wire [7:0] video_r, video_g, video_b;
  wire video_ce, video_blank_n, video_hsync, video_vsync;

  wire cpu_reset_req = dut.cpu_reset_req;
  wire soft_reset_req = dut.software_reset;
  reg  soft_reset_seen = 1'b0;
  integer soft_reset_wait = 0;
  reg  reset_req_seen = 1'b0;
  reg  reset_released = 1'b0;
  reg  post_reset_read_seen = 1'b0;
  reg [31:0] post_reset_read_addr = 32'h0000_0000;
  reg [15:0] post_reset_read_cs   = 16'h0000;
  reg  reset_vector_cs_seen = 1'b0;
  reg [7:0]  post_10_count = 8'd0;
  reg  post_reset_returned = 1'b0;
  always @(posedge clk_sys) begin
    if (cpu_reset_req) reset_req_seen <= 1'b1;
    if (soft_reset_req) soft_reset_seen <= 1'b1;
    if (soft_reset_seen && !reset_released) begin
      soft_reset_wait = soft_reset_wait + 1;
      if (soft_reset_wait > 100_000)
        $fatal(1, "the CPU's shutdown did not reset the CPU: software_reset pulsed but the reset gate hold never re-armed");
    end
    if (reset_req_seen && (dut.cpu_reset_gate.hold == 4'd0)) reset_released <= 1'b1;
    if (reset_released && !post_reset_read_seen &&
        dut.z_valid && !dut.z_io && !dut.z_write) begin
      post_reset_read_seen <= 1'b1;
      post_reset_read_addr <= {dut.z_addr, 2'b00};
      post_reset_read_cs   <= cpu_cs;
      $display("POSTRESETFETCH cyc=%0d addr=%08x cs=%04x eip=%08x top_bank=%0d a20=%0d",
               $time, {dut.z_addr, 2'b00}, cpu_cs, cpu_eip,
               dut.iobus.top_bank, dut.iobus.a20_enable);
      // The CPU-mode reset leaves A20 masked, and the PC-98 gate clears physical bit 20 only (Xe10 A20MAP:
      // BIT20-ONLY, docs/probes/A20MAP-XE10.TXT), so the reset fetch goes out at FFEFFFF0; the platform answers
      // it from the BIOS through the FFEE8000-FFEFFFFF window (MAME pc9821.cpp:688-689).
      if ({dut.z_addr, 2'b00} !== 32'hFFEF_FFF0)
        $fatal(1, "the first fetch after the CPU-mode reset was not the bit-20-masked reset vector: addr=%08x (bit-20 clear gives ffeffff0, a 1 MiB wrap gives 000ffff0)",
               {dut.z_addr, 2'b00});
    end
    if (post_reset_read_seen && (cpu_cs == 16'hF800)) reset_vector_cs_seen <= 1'b1;
    if (debug_post_write) begin
      if (debug_post_code == 8'h10) post_10_count <= post_10_count + 8'd1;
      if (debug_post_code == 8'h70) post_reset_returned <= 1'b1;
    end
  end

  integer nonblack = 0;
  always @(posedge clk_sys)
    if (video_ce && video_blank_n && (video_r || video_g || video_b))
      nonblack <= nonblack + 1;

  reg [15:0] pack_words [0:17'h187ff];
  localparam integer BACKEND_WORDS_LOG2 = 24;
  reg [2:0] ram_size = 3'd5;
  reg [2:0] ram_size_max = 3'd5;
  reg [31:0] pack_base_after_load;

  reg [3:0] bios_set = 4'd0;

  pc9821_system #(
      .SYS_FREQ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4),
      .ENABLE_X87(1'b0),
      .CDROM_EN(1'b1), .CDROM_AUDIO_EN(1'b1)
  // ==== DUT ====
  ) dut (
      .clk_sys(clk_sys),
      .reset(reset), .hps_apply_reset(hps_apply_reset),
      .rtc(rtc), .rtc_upd(1'b0),
      .ext_mem_busy(1'b0),
      .ext_mem0_addr(ext_mem0_addr), .ext_mem0_din(ext_mem0_din),
      .ext_mem0_dout(ext_mem0_dout),
      .ext_mem0_resp_valid(ext_mem0_resp_valid),
      .ext_mem0_be(ext_mem0_be), .ext_mem0_burstcount(ext_mem0_burstcount),
      .ext_mem0_ready(ext_mem0_ready),
      .ext_mem0_valid(ext_mem0_valid), .ext_mem0_write(ext_mem0_write),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
      .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .ps2_key(11'd0), .ram_size(ram_size),
      .bios_set(bios_set),
      .ram_size_max(ram_size_max),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0),
      .trace_trig(),
      .debug_post_code(debug_post_code), .debug_post_write(debug_post_write),
      .debug_bios_loaded(debug_bios_loaded), .cpu_cs(cpu_cs),
      .cpu_eip(cpu_eip), .cpu_cs_base(cpu_cs_base),
      .video_ce(video_ce), .video_blank_n(video_blank_n),
      .video_hsync(video_hsync), .video_vsync(video_vsync),
      .video_r(video_r), .video_g(video_g), .video_b(video_b)
  );

  // ==== BACKEND ====
  // That is not the machine. src/memory/sdram.v accepts ONE request at a time and only in IDLE
  // (sdram.v:1193, `IDLE: if (~nce) begin`), and answers a single-word read several cycles later: SIX when
  // this backend was chosen; today tests/pc9821/tb_pc9821_sdram.sv prints "a 1-word read was answered 7
  // cycles after the accept" at its 50 MHz, and tb_pc9821_sdram_sync MEASUREs valid->data 9 clk (8 after the
  // accept) at the shipping 90 MHz.
  wire         fast_ready, fast_resp_valid;
  wire [31:0]  fast_dout;
  wire         slow_ready, slow_resp_valid;
  wire [31:0]  slow_dout;

  assign ext_mem0_ready           = fast_mem ? fast_ready           : slow_ready;
  assign ext_mem0_dout            = fast_mem ? fast_dout            : slow_dout;
  assign ext_mem0_resp_valid      = fast_mem ? fast_resp_valid      : slow_resp_valid;

  sdram_backend_model #(
      .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(0),
      .WORDS_LOG2(BACKEND_WORDS_LOG2)
  ) u_mem_fast (
      .clk(clk_sys), .reset(reset),
      .valid(ext_mem0_valid), .ready(fast_ready), .write(ext_mem0_write),
      .addr(ext_mem0_addr), .din(ext_mem0_din), .din_hi(32'd0), .be(ext_mem0_be),
      .burstcount(ext_mem0_burstcount),
      .dout(fast_dout), .resp_valid(fast_resp_valid),
      .busy(), .accepts(), .beats()
  );

`ifdef BOOT_REAL_SDRAM
  wire [15:0] rs_dq; wire [12:0] rs_a; wire [1:0] rs_ba, rs_dqm;
  wire rs_nwe, rs_nras, rs_ncas, rs_ncs, rs_cke, rs_busy;
  split_sdram_backend #(.FREQ(50_000_000), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) u_mem_real (
      .clk(clk_sys), .reset(reset), .refresh_allowed(1'b1), .sdram_size(2'd2), .busy(rs_busy),
      .mem0_valid(ext_mem0_valid), .mem0_ready(slow_ready), .mem0_write(ext_mem0_write),
      .mem0_addr(ext_mem0_addr), .mem0_din(ext_mem0_din), .mem0_din_hi(32'd0),
      .mem0_gath(1'b0), .mem0_gath_extra(441'd0),
      .mem0_dout(slow_dout), .mem0_resp_valid(slow_resp_valid), .mem0_be(ext_mem0_be),
      .mem0_burstcount(ext_mem0_burstcount),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_write(1'b0), .mem1_addr(32'd0), .mem1_din(32'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_be(4'hF), .mem1_burstcount(8'd1),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0), .mem2_addr(32'd0), .mem2_din(32'd0),
      .mem2_dout(), .mem2_resp_valid(), .mem2_be(4'hF), .mem2_burstcount(8'd1),
      .mem3_valid(1'b0), .mem3_ready(), .mem3_write(1'b0), .mem3_addr(32'd0), .mem3_din(32'd0),
      .mem3_dout(), .mem3_resp_valid(), .mem3_be(4'hF), .mem3_burstcount(8'd1),
      .sdram_dq(rs_dq), .sdram_a(rs_a), .sdram_ba(rs_ba), .sdram_dqm(rs_dqm), .sdram_nwe(rs_nwe),
      .sdram_nras(rs_nras), .sdram_ncas(rs_ncas), .sdram_ncs(rs_ncs), .sdram_cke(rs_cke));
  sdram_chip_model #(.CAS(2), .FREQ_HZ(50_000_000), .GRADE(7), .REFRESH_INTERVAL(50_000_000 / 128_000)) u_rs_chip (
      .clk(clk_sys), .DQ(rs_dq), .A(rs_a), .BA(rs_ba), .nRAS(rs_nras), .nCAS(rs_ncas), .nWE(rs_nwe), .nCS(rs_ncs));
  function automatic [31:0] mem_word(input [31:0] w);
    reg [26:0] b;
    begin
      b = {w[24:0], 2'b00};
      mem_word = {u_rs_chip.mem[{b[25:24], b[23:11], b[10:2], 1'b1}],
                  u_rs_chip.mem[{b[25:24], b[23:11], b[10:2], 1'b0}]};
    end
  endfunction
`else
  sdram_backend_model #(
      .ACCEPT_TO_RESP(4), .WRITE_BUSY(3), .LINE_RESP(0),
      .WORDS_LOG2(BACKEND_WORDS_LOG2)
  ) u_mem_slow (
      .clk(clk_sys), .reset(reset),
      .valid(ext_mem0_valid), .ready(slow_ready), .write(ext_mem0_write),
      .addr(ext_mem0_addr), .din(ext_mem0_din), .din_hi(32'd0), .be(ext_mem0_be),
      .burstcount(ext_mem0_burstcount),
      .dout(slow_dout), .resp_valid(slow_resp_valid),
      .busy(), .accepts(), .beats()
  );
  function automatic [31:0] mem_word(input [31:0] w);
    mem_word = u_mem_slow.mem[w];
  endfunction
`endif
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

  integer i;
  integer post_count = 0;
  reg reached_done = 0;
  reg irq_ok = 0;
  always @(posedge clk_sys) if (debug_post_write) begin
    $display("POST %02x CS:EIP=%04x:%08x", debug_post_code, cpu_cs, cpu_eip);
    post_count = post_count + 1;
    if (debug_post_code == 8'h5A) reached_done = 1;
    if (debug_post_code == 8'h60) irq_ok = 1;
    if (debug_post_code == 8'hE1)
      $fatal(1, "diagnostic RAM test failed");
    if (debug_post_code == 8'hE2)
      $fatal(1, "VSYNC interrupt never reached the CPU: the PIC did not " +
                "deliver IRQ2 to vector 0Ah");
    if (debug_post_code == 8'hE3)
      $fatal(1, "A20 masked did not alias 1 MiB onto physical 0 (the ITF's own BANK4@0xF8358 check)");
    if (debug_post_code == 8'hE5)
      $fatal(1, "0x9894 bit 3 set after out 0xF0,0: the ITF's 0xFCAED gate would divert");
    if (debug_post_code == 8'hE6)
      $fatal(1, "the CPU's shutdown left it running: the triple-fault reset was not consumed locally");
  end
  // ==== CHECKS ====

  initial begin
    if ($test$plusargs("FAST_MEM")) fast_mem = 1'b1;
    if ($test$plusargs("REBASE_CYCLES")) rebase_cycles = 1'b1;
    $readmemh("diagnostic_pack.mem", pack_words);
    repeat (10) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;
    ram_size = 3'd2;
    repeat (4) @(posedge clk_sys);
    if (dut.guest_ram_bytes !== 32'h0040_0000)
      $fatal(1, "the OSD RAM size was not taken before the pack load: guest_ram_bytes=%08x",
             dut.guest_ram_bytes);
    ram_size = 3'd5;
    repeat (4) @(posedge clk_sys);
    if (dut.guest_ram_bytes !== 32'h0200_0000)
      $fatal(1, "the OSD RAM size did not follow the selection: guest_ram_bytes=%08x",
             dut.guest_ram_bytes);
    ioctl_download = 1;

    for (i = 0; i < 16'h4000; i = i + 1)
      send_word(i * 2, pack_words[i]);
    for (i = 0; i < 2048; i = i + 1)
      send_word(27'h0030000 + i * 2, pack_words[17'h18000 + i]);
    send_word(27'h00F_FFFE, 16'hFFFF);

    ioctl_download = 0;
    begin : wait_for_pack
      integer pack_poll = 0;
      while (!debug_bios_loaded && pack_poll < 2_000_000) begin
        @(posedge clk_sys);
        pack_poll = pack_poll + 1;
      end
      if (!debug_bios_loaded)
        $fatal(1, "the ROM pack was never loaded (2M cycles)");
    end
    pack_base_after_load = dut.pack_base;
    if (pack_base_after_load !== 32'h0200_0000)
      $fatal(1, "the pack was not placed at the module ceiling: pack_base=%08x", pack_base_after_load);
    $display("RAM SIZE pack base is the module ceiling: pack_base=%08x (the guest size may change below it)",
             pack_base_after_load);
    ram_size = 3'd5;

    fork
      begin
        wait (reached_done);
        wait (irq_ok);
        repeat (20) @(posedge clk_sys);
        if (mem_word(24'h000400 >> 2) !== 32'h5A3C0BAD)
          $fatal(1, "low RAM signature mismatch: %08x", mem_word(24'h100));
        if (dut.u_crtc.u_text_mem.u_tram.ram[0] !== 8'h5A ||
            dut.u_crtc.u_text_mem.u_tram.ram[1] !== 8'h00 ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2000] !== 8'hE1)
          $fatal(1, "TRAM banner signature mismatch");
        // The machine's battery-backed memory switches sit at 0xA3FE2 + i*4 in the tail of text VRAM -- measured
        // on a real PC-9821Xe10 and the model NP2kai uses.
        if (dut.u_crtc.u_text_mem.u_tram.ram[14'h2FF1] !== 8'h48 ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2FF3] !== 8'h05 ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2FF5] !== 8'h0c ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2FF7] !== 8'h00 ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2FF9] !== 8'h01 ||
            dut.u_crtc.u_text_mem.u_tram.ram[14'h2FFF] !== 8'h81)
          $fatal(1, "memory switches missing from the text VRAM tail");
        if (post_count < 4) $fatal(1, "missing POST milestones");
        if (!soft_reset_seen)
          $fatal(1, "the pack's shutdown phase never raised the CPU's triple-fault request");
        $display("SHUTDOWN-CONSUMED software_reset pulsed; the CPU restarted locally");
        if (post_reset_read_cs != 16'hF000)
          $fatal(1, "the reset vector was fetched with CS=%04x, not the reset CS F000",
                 post_reset_read_cs);
        if (!reset_vector_cs_seen)
          $fatal(1, "the reset vector's ljmp did not change CS to F800: the CPU did not re-enter the pack");
        $display("POST-RESET FETCH addr=%08x cs=%04x -> CS=F800 (the masked reset vector re-entered the pack)",
                 post_reset_read_addr, post_reset_read_cs);
  // ==== VERDICT ====
        if (!irq_ok)
          $fatal(1, "the interrupt self-test never passed (no POST 60)");
        if (post_10_count !== 8'd2)
          $fatal(1, "POST 0x10 was emitted %0d times, want exactly 2 (after the triple-fault re-entry and after the out 0xF0 re-entry)",
                 post_10_count);
        $display("POST10 count=%0d (the triple-fault and out-0xF0 re-entries each emitted one)",
                 post_10_count);
`ifdef BOOT_REAL_SDRAM
        $display("CYCLES used=%0d of 20000000 (%0d%% of the bound), backend=real controller",
                 tb_cycles, tb_cycles / 200_000);
        if (BOOT_CYCLES_REAL_SDRAM == 0)
          $display("CYCLES UNPINNED: the real-controller boot measured %0d clk_sys (BOOT_CYCLES_REAL_SDRAM is not pinned)",
                   tb_cycles);
        else if (tb_cycles !== BOOT_CYCLES_REAL_SDRAM && !rebase_cycles)
          $fatal(1, "CYCLES used=%0d: the real-controller boot must be exactly %0d",
                 tb_cycles, BOOT_CYCLES_REAL_SDRAM);
        else
          $display("CYCLES ASSERTED: the real-controller boot is exactly %0d clk_sys", BOOT_CYCLES_REAL_SDRAM);
        if (0) begin
`else
        $display("CYCLES used=%0d of 20000000 (%0d%% of the bound), backend=%s",
                 tb_cycles, tb_cycles / 200_000, fast_mem ? "FAST_MEM stub" : "real timing");
        begin
`endif
        if (rebase_cycles) begin
          $display("REBASE_CYCLES: measured %0d (%s) - bless by editing BOOT_CYCLES_%s to this value in the same change",
                   tb_cycles, fast_mem ? "FAST_MEM stub" : "real timing", fast_mem ? "FAST" : "REAL");
        end else if (fast_mem) begin
          if (tb_cycles !== BOOT_CYCLES_FAST)
            $fatal(1, "CYCLES used=%0d: the +FAST_MEM immediate-stub boot must be exactly %0d",
                   tb_cycles, BOOT_CYCLES_FAST);
          $display("CYCLES ASSERTED: the +FAST_MEM immediate-stub boot is exactly %0d clk_sys (deliberate alternative; the production path is %0d)",
                   BOOT_CYCLES_FAST, BOOT_CYCLES_REAL);
        end else begin
          if (tb_cycles !== BOOT_CYCLES_REAL)
            $fatal(1, "CYCLES used=%0d: the real-backend boot must be exactly %0d (a timing regression moved it)",
                   tb_cycles, BOOT_CYCLES_REAL);
          $display("CYCLES ASSERTED: the real-backend boot is exactly %0d clk_sys",
                   BOOT_CYCLES_REAL);
        end
        end
        $display("VIDEO nonblack_pixels=%0d", nonblack);
        // ==== the OSD RAM size re-applies on a WARM (OSD) RESET ====
        begin : ram_size_warm_reset
          reg [31:0] pack_word_before, pack_word_after;
          pack_word_before = mem_word(pack_base_after_load >> 2);
          ram_size = 3'd4;
          reset = 1;
          repeat (4) @(posedge clk_sys);
          reset = 0;
          repeat (4) @(posedge clk_sys);
          if (dut.cfg_ram_mib !== 7'd16)
            $fatal(1, "the OSD RAM size did not re-derive on the reset: cfg_ram_mib=%0d",
                   dut.cfg_ram_mib);
          if (dut.guest_ram_bytes !== 32'h0100_0000)
            $fatal(1, "guest_ram_bytes did not follow the OSD on the reset: %08x",
                   dut.guest_ram_bytes);
          if (dut.pack_base !== pack_base_after_load)
            $fatal(1, "the warm reset moved the pack: pack_base %08x -> %08x",
                   pack_base_after_load, dut.pack_base);
          pack_word_after = mem_word(pack_base_after_load >> 2);
          if (pack_word_after !== pack_word_before)
            $fatal(1, "the pack at the fixed base changed across the reset: %08x -> %08x",
                   pack_word_before, pack_word_after);
          $display("RAM SIZE re-derived on a warm reset: cfg_ram_mib=%0d guest=%08x pack_base=%08x (fixed, pack dword %08x readable)",
                   dut.cfg_ram_mib, dut.guest_ram_bytes, dut.pack_base, pack_word_after);
        end
        $display("TB_PC9821_BOOT: PASS");
        $finish;
      end
      begin
        repeat (20_000_000) @(posedge clk_sys);
        $fatal(1, "boot timeout CS:EIP=%04x:%08x", cpu_cs, cpu_eip);
      end
    join
  end

endmodule
