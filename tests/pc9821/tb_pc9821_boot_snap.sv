`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BOOT_SNAP:
  // The boot tier's sequence (tb_pc9821_boot.sv: the diagnostic pack through the real CPU, memory and I/O path to its result marker, then a warm reset) with no timing controls, so Verilator builds it --savable and tests/pc9821/snap_main.cpp owns the clock: a run restored from a snapshot taken when CPU_RUN is released, or in the middle of POST, ends in the same model state, byte for byte, as the uninterrupted run (tests/pc9821/run_boot_snap.sh compares the two).

module tb_pc9821_boot_snap (
    input  wire clk_sys,
    input  wire [3:0] tb_speed,
    output reg  snap_point = 1'b0
);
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

  pc9821_system #(
      .SYS_CLOCK_HZ(50_000_000), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4),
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
      .ps2_key(11'd0), .ram_size(ram_size), .cpu_speed_sel(tb_speed),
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
  // src/memory/sdram.v accepts ONE request at a time and only in IDLE (sdram.v:918 `IDLE: if (~nce) begin`),
  // and answers a single-word read several cycles later:
  // tb_pc9821_sdram_sync measures valid->data at 9 clk (8 after the accept) at the shipping 90 MHz.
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
  split_sdram_backend #(.SYS_CLOCK_HZ(50_000_000), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) u_mem_real (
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
  // ==== STIMULUS ====
  localparam integer N_WORDS = 16'h4000 + 2048 + 1;
  integer st = 0, st_n = 0, w_i = 0;
  function automatic [26:0] w_addr(input integer k);
    if (k < 16'h4000) w_addr = k * 2;
    else if (k < 16'h4000 + 2048) w_addr = 27'h0030000 + (k - 16'h4000) * 2;
    else w_addr = 27'h00F_FFFE;
  endfunction
  function automatic [15:0] w_data(input integer k);
    if (k < 16'h4000) w_data = pack_words[k];
    else if (k < 16'h4000 + 2048) w_data = pack_words[17'h18000 + (k - 16'h4000)];
    else w_data = 16'hFFFF;
  endfunction

  initial begin
    if ($test$plusargs("FAST_MEM")) fast_mem = 1'b1;
    $readmemh("diagnostic_pack.mem", pack_words);
  end

  reg rel_done = 1'b0, ld_done = 1'b0;
  always @(negedge clk_sys) begin
    if (!rel_done && st == 0 && st_n == 10) begin reset <= 0; ram_size <= 3'd2; rel_done <= 1'b1; end
    if (st == 3 && !ld_done) begin   // pack download: one word per negedge while the loader does not wait
      if (w_i < N_WORDS) begin
        if (!ioctl_wait) begin
          ioctl_addr <= w_addr(w_i); ioctl_dout <= w_data(w_i); ioctl_wr <= 1; w_i <= w_i + 1;
        end else ioctl_wr <= 0;
      end else begin
        ioctl_wr <= 0; ioctl_download <= 0; ld_done <= 1'b1;
      end
    end
  end

  // ==== CHECKS ====
  reg done_seen = 1'b0, irq_seen = 1'b0;
  integer budget = 20_000_000;
  wire [31:0] tb_cycle = tb_cycles;
  always @(posedge clk_sys) begin
    if (dut.cpu_run && !snap_point) snap_point <= 1'b1;
    case (st)
      0: if (rel_done) begin st <= 1; st_n <= 2; end else st_n <= st_n + 1;
      1: if (st_n == 4) begin
           if (dut.guest_ram_bytes !== 32'h0040_0000)
             $fatal(1, "the OSD RAM size was not taken before the pack load: guest_ram_bytes=%08x", dut.guest_ram_bytes);
           ram_size <= 3'd5; st <= 2; st_n <= 1;
         end else st_n <= st_n + 1;
      2: if (st_n == 4) begin
           if (dut.guest_ram_bytes !== 32'h0200_0000)
             $fatal(1, "the OSD RAM size did not follow the selection: guest_ram_bytes=%08x", dut.guest_ram_bytes);
           ioctl_download <= 1; st <= 3; st_n <= 0;
         end else st_n <= st_n + 1;
      3: if (ld_done) begin st <= 4; st_n <= 0; end
      4: if (debug_bios_loaded) begin
           pack_base_after_load = dut.pack_base;
           if (pack_base_after_load !== 32'h0200_0000)
             $fatal(1, "the pack was not placed at the module ceiling: pack_base=%08x", pack_base_after_load);
           $display("RAM SIZE pack base is the module ceiling: pack_base=%08x (the guest size may change below it)", pack_base_after_load);
           st <= 5; st_n <= 0;
         end else if (st_n == 2_000_000) $fatal(1, "the ROM pack was never loaded (2M cycles)");
         else st_n <= st_n + 1;
      5: begin
           if (debug_post_write && debug_post_code == 8'h5A) done_seen <= 1'b1;
           if (debug_post_write && debug_post_code == 8'h60) irq_seen <= 1'b1;
           if (done_seen && irq_seen) begin st <= 6; st_n <= 2; end
         end
      6: if (st_n == 20) begin
           if (mem_word(24'h000400 >> 2) !== 32'h5A3C0BAD) $fatal(1, "low RAM signature mismatch");
           if (dut.u_crtc.u_text_mem.u_tram.ram[0] !== 8'h5A || dut.u_crtc.u_text_mem.u_tram.ram[14'h2000] !== 8'hE1)
             $fatal(1, "TRAM banner signature mismatch");
           if (post_count < 4) $fatal(1, "missing POST milestones");
           if (!soft_reset_seen || !reset_vector_cs_seen || post_10_count !== 8'd2)
             $fatal(1, "the shutdown/re-entry sequence did not complete");
           $display("CYCLES used=%0d of 20000000 (%0d%% of the bound), backend=%s",
                    tb_cycles, tb_cycles / 200_000, fast_mem ? "FAST_MEM stub" : "real timing");
           $display("VIDEO nonblack_pixels=%0d", nonblack);
           ram_size <= 3'd4; reset <= 1; st <= 7; st_n <= 1;
         end else st_n <= st_n + 1;
      7: if (st_n == 4) begin reset <= 0; st <= 8; st_n <= 1; end else st_n <= st_n + 1;
      8: if (st_n == 4) begin
           if (dut.cfg_ram_mib !== 7'd16 || dut.guest_ram_bytes !== 32'h0100_0000 || dut.pack_base !== pack_base_after_load)
             $fatal(1, "the warm reset did not re-derive the RAM size");
           $display("RAM SIZE re-derived on a warm reset: cfg_ram_mib=%0d guest=%08x pack_base=%08x",
                    dut.cfg_ram_mib, dut.guest_ram_bytes, dut.pack_base);
  // ==== VERDICT ====
           $display("TB_PC9821_BOOT_SNAP: PASS");
           $finish;
         end else st_n <= st_n + 1;
      default: ;
    endcase
    if (!(tb_cycle < budget)) $fatal(1, "boot timeout CS:EIP=%04x:%08x", cpu_cs, cpu_eip);
  end

endmodule
