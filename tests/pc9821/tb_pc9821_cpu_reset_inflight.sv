`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_RESET_INFLIGHT: dropping cpu_reset_n via hps_apply_reset or a 1-cycle cpu_reset_req while a CPU passthrough request is stalled on SDRAM Port 0 (pres_locked && pres_pass in pc9821_pegc_storebuf) or while a CPU SDRAM or paced TVRAM read is in flight never mutates mem0_* under held mem0_valid (sdram_backend.sv:150), never launches a spurious read of 0x0, and never leaks a stale cpu_resp_valid beat to the CPU after cpu_reset_n rises, while leaving post-reset CPU fetches byte-exact.

`default_nettype none

module tb_pc9821_cpu_reset_inflight;
  localparam integer CLK_HZ = 90_000_000;
  localparam real    TCK_NS = 1e9 / CLK_HZ;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  reg reset = 1'b1;
  reg hps_apply_reset = 1'b0;
  reg cpu_reset_req   = 1'b0;

  // ==== DUT ====
  // Simulated ROM loader download so rom_ready & cpu_run come up cleanly.
  reg         ioctl_download = 1'b0;
  reg  [15:0] ioctl_index    = 16'd0;
  reg         ioctl_wr       = 1'b0;
  reg  [26:0] ioctl_addr     = 27'd0;
  reg  [15:0] ioctl_dout     = 16'd0;
  wire        ioctl_wait, rom_ready, load_error, cpu_run, pack_load_hold;

  // Mock z486 bus unit: zeroes ext_addr/write/be/burstcount/valid on !cpu_reset_n (src/z486/bus_unit.sv:238-249).
  wire        cpu_reset_n;
  reg         c_valid = 1'b0;
  reg         c_write = 1'b0;
  reg  [31:0] c_addr  = 32'd0;
  reg  [31:0] c_din   = 32'd0;
  reg   [3:0] c_be    = 4'd0;
  reg   [7:0] c_bc    = 8'd0;
  reg         c_line  = 1'b0;

  wire        p_valid, p_inta, c_ready, c_resp_valid;
  wire [31:0] c_dout;
  wire        mem_cpu_ready, mem_cpu_resp_valid;
  wire [31:0] mem_cpu_dout;

  // Effective signals presented to memory_subsystem (mimicking z486 bus_unit reset on !cpu_reset_n).
  wire [31:0] z_addr = cpu_reset_n ? c_addr : 32'd0;
  wire [31:0] z_din  = cpu_reset_n ? c_din  : 32'd0;
  wire  [3:0] z_be   = cpu_reset_n ? c_be   : 4'd0;
  wire  [7:0] z_bc   = cpu_reset_n ? c_bc   : 8'd0;
  wire        z_wr   = cpu_reset_n ? c_write : 1'b0;
  wire        z_line = cpu_reset_n ? c_line : 1'b0;

  pc9821_cpu_bus_bridge u_bridge (
      .clk(clk), .reset_n(cpu_reset_n), .cpu_ce(1'b1),
      .c_valid(c_valid && cpu_reset_n), .c_inta(1'b0),
      .p_valid(p_valid), .p_inta(p_inta),
      .p_ready(mem_cpu_ready), .c_ready(c_ready),
      .p_resp_valid(mem_cpu_resp_valid), .p_din(mem_cpu_dout),
      .c_resp_valid(c_resp_valid), .c_din(c_dout),
      .p_flush_req(1'b0), .c_flush_req(), .c_flush_busy(1'b0), .p_flush_busy(),
      .c_flush_done(1'b0), .p_flush_done(),
      .p_snoop_valid(1'b0), .p_snoop_addr(32'd0), .c_snoop_valid(), .c_snoop_addr(),
      .p_snoop_busy(),
      .c_triple_fault(1'b0), .p_triple_fault(),
      .c_dbg_pulse(3'd0), .p_dbg_pulse()
  );

  // SDRAM backend Port 0 (memory_subsystem) + Port 3 contender (stalls Port 0).
  wire [31:0] sub_mem_addr, sub_mem_din, sub_mem_din_hi, sub_mem_dout;
  wire  [3:0] sub_mem_be;
  wire  [7:0] sub_mem_burstcount;
  wire        sub_mem_valid, sub_mem_write, sub_mem_gath, sub_mem_ready, sub_mem_resp_valid;
  wire [440:0] sub_mem_gath_extra;

  reg         p3_stall = 1'b0;
  reg         p3_valid = 1'b0;
  wire        p3_ready, p3_resp_valid;
  wire [31:0] p3_dout;
  reg         p1_stall = 1'b0;
  reg         p1_valid = 1'b0;
  wire        p1_ready, p1_resp_valid;
  wire [31:0] p1_dout;

  wire        sdram_busy;
  wire [15:0] dq;
  wire [12:0] sa;
  wire  [1:0] sba, sdqm;
  wire        nwe, nras, ncas, ncs, cke;

  sdram_backend #(
      .SYS_CLOCK_HZ(CLK_HZ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)
  ) u_sdram (
      .clk(clk), .reset(reset), .warm_reset(1'b0), .refresh_allowed(1'b1),
      .sdram_size(2'd2), .busy(sdram_busy),
      .mem0_valid(sub_mem_valid), .mem0_ready(sub_mem_ready), .mem0_write(sub_mem_write),
      .mem0_addr(sub_mem_addr[26:0]), .mem0_din(sub_mem_din), .mem0_din_hi(sub_mem_din_hi),
      .mem0_gath(sub_mem_gath), .mem0_gath_extra(sub_mem_gath_extra),
      .mem0_dout(sub_mem_dout), .mem0_resp_valid(sub_mem_resp_valid),
      .mem0_be(sub_mem_be), .mem0_burst(sub_mem_burstcount[3:0]),
      .mem1_valid(p1_valid), .mem1_ready(p1_ready), .mem1_addr(27'h0001_0000),
      .mem1_dout(p1_dout), .mem1_resp_valid(p1_resp_valid), .mem1_burst(4'd15),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0),
      .mem2_addr(27'd0), .mem2_din(32'd0), .mem2_dout(),
      .mem2_resp_valid(), .mem2_be(4'hF),
      .mem3_valid(p3_valid), .mem3_ready(p3_ready), .mem3_addr(27'h0002_0000),
      .mem3_dout(p3_dout), .mem3_resp_valid(p3_resp_valid), .mem3_burst(4'd15),
      .sdram_dq(dq), .sdram_a(sa), .sdram_ba(sba), .sdram_dqm(sdqm),
      .sdram_nwe(nwe), .sdram_nras(nras), .sdram_ncas(ncas), .sdram_ncs(ncs),
      .sdram_cke(cke)
  );

  sdram_chip_model #(.CAS(2), .FREQ_HZ(CLK_HZ), .GRADE(7)) u_chip (
      .clk(clk), .DQ(dq), .A(sa), .BA(sba), .nRAS(nras), .nCAS(ncas), .nWE(nwe), .nCS(ncs)
  );

  wire cpu_mem_busy;
  pc9821_cpu_reset_gate #(.HOLD_CYCLES(4'hF)) u_gate (
      .clk(clk), .reset(reset),
      .cpu_run(cpu_run), .hps_apply_reset(hps_apply_reset),
      .cpu_reset_req(cpu_reset_req), .mem_busy(sdram_busy),
      .cpu_drain_busy(cpu_mem_busy),
      .cpu_reset_n(cpu_reset_n)
  );

  wire [13:0] tram_addr;
  wire  [7:0] tram_din;
  wire        tram_we;
  reg   [7:0] tram_mem [0:16383];
  reg   [7:0] tram_dout = 8'h00;
  always @(posedge clk) begin
    if (tram_we) tram_mem[tram_addr] <= tram_din;
    tram_dout <= tram_mem[tram_addr];
  end

  reg gvram_timing_xe10 = 1'b0;

  pc9821_memory_subsystem #(
      .SYS_CLOCK_HZ(CLK_HZ)
  ) dut (
      .clk(clk), .reset(reset), .hps_apply_reset(hps_apply_reset),
      .cpu_reset_n(cpu_reset_n), .cpu_mem_busy(cpu_mem_busy),
      .top_bank(4'd0), .sound_spb(1'b0), .ems_state(2'd0),
      .ide_rom_enable(1'b0), .d8_bank(2'd0), .ide_ram_gate(1'b0),
      .bios_ram_gate(1'b0), .top_shadow_en(1'b0), .soft_reboot(1'b0),
      .win0_sel(8'd0), .win0_sel_moved(1'b0), .sys16m_en(1'b1),
      .pegc_256(1'b0), .pegc_256e(1'b0), .mode2_16color(1'b1),
      .scan_dot(3'd0), .scan_dot_ce(1'b0), .scan_dot_act(1'b0),
      .pack_base(32'h0200_0000), .guest_ram_bytes(32'h0100_0000),
      .gvram_access_page(1'b0),
      .grcg_we(1'b0), .grcg_addr(8'd0), .grcg_din(8'd0),
      .grcg_expand(), .grcg_expand_nx(),
      .egc_enable(1'b0), .egc_access(16'd0), .egc_fgbg(16'd0), .egc_ope(16'd0),
      .egc_fg(16'd0), .egc_mask(16'd0), .egc_bg(16'd0), .egc_sft(16'd0),
      .egc_leng(16'd0), .egc_shift_we(1'b0),
      .gdc_mem_valid(1'b0), .gdc_mem_ready(), .gdc_mem_write(1'b0),
      .gdc_mem_route_egc(1'b0), .gdc_mem_route_grcg(1'b0), .gdc_mem_page(1'b0),
      .gdc_mem_plane(2'd0), .gdc_mem_offset(15'd0), .gdc_mem_din(32'd0),
      .gdc_mem_be(4'd0), .gdc_mem_resp(), .gdc_mem_rdata(),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
      .ioctl_wait(ioctl_wait), .rom_ready(rom_ready), .load_error(load_error),
      .cpu_run(cpu_run), .pack_load_hold(pack_load_hold),
      .scan_enable(1'b0), .gvram_timing_xe10(gvram_timing_xe10),
      .gvram_gfx_scan_on(1'b0), .gvram_crt31k(1'b1),
      .scan_line_tick(1'b0), .scan_page(1'b0), .scan_line_base(15'd0),
      .scan_walk_page(1'b0), .gfx_odd_line(1'b0), .gfx_line_double(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0),
      .line_data(), .line_sel(), .line_ready(),
      .peg_packed_idx(), .peg_line_sel(), .peg_line_ready(),
      .font_addr(), .font_data(), .font_we(),
      .cpu_addr(z_addr), .cpu_din(z_din), .cpu_dout(mem_cpu_dout),
      .cpu_be(z_be), .cpu_burstcount(z_bc), .cpu_line_read(z_line),
      .cpu_valid(p_valid), .cpu_write(z_wr), .cpu_ready(mem_cpu_ready),
      .cpu_resp_valid(mem_cpu_resp_valid),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we), .tram_dout(tram_dout),
      .cg_win_byte_sel(), .cg_win_rd(), .cg_win_dout(8'h00), .cg_win_din(), .cg_win_we(),
      .cg_win_byte_hold(1'b0),
      .font_req_addr(19'd0), .font_req(1'b0), .font_word_valid(), .font_word_data(),
      .fmem_addr(), .fmem_valid(), .fmem_burst(), .fmem_ready(1'b0),
      .fmem_dout(32'd0), .fmem_resp_valid(1'b0),
      .pmem_addr(), .pmem_valid(), .pmem_burst(), .pmem_ready(1'b0),
      .pmem_dout(32'd0), .pmem_resp_valid(1'b0),
      .dma_addr(32'd0), .dma_addr_nx(32'd0), .dma_load(1'b0), .dma_load_write(1'b0),
      .dma_din(32'd0), .dma_be(4'd0), .dma_valid(1'b0), .dma_write(1'b0),
      .dma_ready(), .dma_dout(), .dma_resp_valid(), .dma_snoop_addr(),
      .sdram_size(2'd2),
      .mem_addr(sub_mem_addr), .mem_din(sub_mem_din), .mem_din_hi(sub_mem_din_hi),
      .mem_gath(sub_mem_gath), .mem_gath_extra(sub_mem_gath_extra),
      .mem_dout(sub_mem_dout), .mem_be(sub_mem_be), .mem_burstcount(sub_mem_burstcount),
      .mem_valid(sub_mem_valid), .mem_write(sub_mem_write),
      .mem_ready(sub_mem_ready), .mem_resp_valid(sub_mem_resp_valid),
      .dbg_gfx_stats(), .dbg_walk_start(), .dbg_walk_cycle(),
      .dbg_egc_txn(), .dbg_egc_unit(), .dbg_grcg_store(),
      .dbg_gr_owned(), .dbg_eg_owned(), .dbg_pw_owned(),
      .dbg_access_page(), .dbg_scan_page_q()
  );

  // Contenders on Ports 1 and 3.
  always @(posedge clk) begin
    if (reset) begin
      p3_valid <= 1'b0;
      p1_valid <= 1'b0;
    end else begin
      if (p3_stall) begin
        if (!p3_valid) p3_valid <= 1'b1;
        else if (p3_ready) p3_valid <= 1'b0;
      end else if (p3_ready) p3_valid <= 1'b0;

      if (p1_stall) begin
        if (!p1_valid) p1_valid <= 1'b1;
        else if (p1_ready) p1_valid <= 1'b0;
      end else if (p1_ready) p1_valid <= 1'b0;
    end
  end

  integer errors = 0;
  task automatic fail(input string msg);
    begin
      $display("FAIL cpu_reset_inflight: %s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  // Watch for any stale c_resp_valid while CPU has issued no post-reset read.
  reg expect_resp = 1'b0;
  integer stale_resps = 0;
  always @(posedge clk) begin
    if (cpu_reset_n && c_resp_valid && !expect_resp) begin
      stale_resps = stale_resps + 1;
      $display("FAIL cpu_reset_inflight: stale cpu_resp_valid (dout=%08x) leaked after cpu_reset_n rose @ %0t",
               c_dout, $time);
      errors = errors + 1;
    end
  end

  task automatic load_tiny_pack();
    begin
      @(negedge clk); ioctl_download = 1'b1; ioctl_index = 16'd0;
      @(negedge clk);
      while (ioctl_wait) @(negedge clk);
      ioctl_addr = 27'h000_0000; ioctl_dout = 16'h9090; ioctl_wr = 1'b1;
      @(posedge clk); #1; ioctl_wr = 1'b0;
      @(negedge clk);
      while (ioctl_wait) @(negedge clk);
      ioctl_addr = 27'h00F_FFFE; ioctl_dout = 16'hFFFF; ioctl_wr = 1'b1;
      @(posedge clk); #1; ioctl_wr = 1'b0;
      @(negedge clk);
      while (ioctl_wait) @(negedge clk);
      repeat (2) @(posedge clk);
      @(negedge clk); ioctl_download = 1'b0;
    end
  endtask

  task automatic cpu_write32(input [31:0] a, input [31:0] d);
    integer g;
    begin
      @(negedge clk);
      c_valid = 1'b1; c_write = 1'b1; c_addr = a; c_din = d; c_be = 4'hF; c_bc = 8'd1; c_line = 1'b0;
      g = 0;
      forever begin
        @(posedge clk);
        if (c_ready) break;
        g = g + 1;
        if (g > 500) begin fail("cpu_write32 timeout"); break; end
      end
      @(negedge clk); c_valid = 1'b0; c_write = 1'b0;
    end
  endtask

  task automatic cpu_read32(input [31:0] a, output [31:0] d);
    integer g;
    begin
      @(negedge clk);
      expect_resp = 1'b1;
      c_valid = 1'b1; c_write = 1'b0; c_addr = a; c_din = 32'd0; c_be = 4'hF; c_bc = 8'd1; c_line = 1'b0;
      g = 0;
      forever begin
        @(posedge clk);
        if (c_ready) break;
        g = g + 1;
        if (g > 500) begin fail("cpu_read32 ready timeout"); break; end
      end
      @(negedge clk); c_valid = 1'b0;
      g = 0; d = 32'hXXXX_XXXX;
      forever begin
        @(posedge clk);
        if (c_resp_valid) begin d = c_dout; break; end
        g = g + 1;
        if (g > 500) begin fail("cpu_read32 resp timeout"); break; end
      end
      @(negedge clk); expect_resp = 1'b0;
    end
  endtask

  integer guard;
  reg [31:0] got;

  // ==== CHECKS ====
  initial begin
    for (int k = 0; k < 16384; k = k + 1) tram_mem[k] = 8'h5A;
    repeat (6) @(posedge clk);
    reset = 1'b0;
    guard = 0;
    while (sdram_busy && guard < 40000) begin @(posedge clk); guard = guard + 1; end
    if (sdram_busy) $fatal(1, "TB_PC9821_CPU_RESET_INFLIGHT: SDRAM never left init");
    load_tiny_pack();
    guard = 0;
    while (!cpu_reset_n && guard < 5000) begin @(posedge clk); guard = guard + 1; end
    if (!cpu_reset_n) $fatal(1, "TB_PC9821_CPU_RESET_INFLIGHT: cpu_reset_n never rose");

    // Seed RAM words.
    cpu_write32(32'h0000_0000, 32'hDEAD_0000);
    cpu_write32(32'h0000_4000, 32'h1234_5678);
    cpu_write32(32'h0000_4004, 32'h9ABC_DEF0);
    cpu_write32(32'h0000_4008, 32'hCAFE_BABE);
    cpu_write32(32'h0000_400C, 32'hFEED_FACE);
    cpu_write32(32'h0000_5000, 32'hAAAA_5555);
    repeat (30) @(posedge clk);

    // Case 1: hps_apply_reset drops cpu_reset_n while a passthrough WRITE is locked in u_storebuf (stalled on Port 0).
    // Pre-fix: u_storebuf drives mem0_* from zeroed z_* while mem0_valid=1 -> sdram_backend $fatal!
    @(negedge clk); p3_stall = 1'b1; p1_stall = 1'b1;
    while (!p3_ready) @(posedge clk);
    @(negedge clk);
    c_valid = 1'b1; c_write = 1'b1; c_addr = 32'h0000_5000; c_din = 32'h55AA_1122; c_be = 4'hF; c_bc = 8'd1; c_line = 1'b0;
    // Wait until Port 0 presents the CPU passthrough write and holds it stalled (!sub_mem_ready) for 2 clocks.
    guard = 0;
    while (!(sub_mem_valid && !sub_mem_ready && (sub_mem_addr == 32'h0000_5000)) && guard < 100) begin
      @(negedge clk); guard = guard + 1;
    end
    @(negedge clk);
    if (!(sub_mem_valid && !sub_mem_ready && (sub_mem_addr == 32'h0000_5000)))
      fail("Case 1 setup: Port 0 did not hold stalled CPU passthrough write");
    // Drop cpu_reset_n via hps_apply_reset while Port 0 is stalled!
    hps_apply_reset = 1'b1;
    repeat (4) @(posedge clk);
    @(negedge clk); c_valid = 1'b0; p3_stall = 1'b0; p1_stall = 1'b0;
    repeat (60) @(posedge clk);
    @(negedge clk); hps_apply_reset = 1'b0;
    guard = 0;
    while (!cpu_reset_n && guard < 200) begin @(posedge clk); guard = guard + 1; end
    if (!cpu_reset_n) fail("Case 1: cpu_reset_n never released after hps_apply_reset");
    repeat (40) @(posedge clk);
    // Verify the locked write completed intact (and did NOT morph into a spurious read of 0x0).
    cpu_read32(32'h0000_5000, got);
    if (got !== 32'h55AA_1122) fail($sformatf("Case 1: 0x5000=%08x want 55AA1122", got));

    // Case 2: 1-cycle cpu_reset_req while a 4-dword CPU READ is stalled on Port 0 (behind Port 3 + Port 1 bursts).
    // Pre-fix: payload mutates under held mem0_valid AND/OR stale read responses leak after the 17-cycle pulse!
    @(negedge clk); p3_stall = 1'b1; p1_stall = 1'b1;
    while (!p3_ready) @(posedge clk);
    @(negedge clk);
    c_valid = 1'b1; c_write = 1'b0; c_addr = 32'h0000_4000; c_din = 32'd0; c_be = 4'hF; c_bc = 8'd4; c_line = 1'b1;
    guard = 0;
    while (!(sub_mem_valid && !sub_mem_ready && (sub_mem_addr == 32'h0000_4000)) && guard < 100) begin
      @(negedge clk); guard = guard + 1;
    end
    @(negedge clk);
    if (!(sub_mem_valid && !sub_mem_ready && (sub_mem_addr == 32'h0000_4000)))
      fail("Case 2 setup: Port 0 did not hold stalled CPU passthrough read");
    cpu_reset_req = 1'b1;
    @(posedge clk); #1;
    cpu_reset_req = 1'b0;
    c_valid = 1'b0;
    // Keep contenders busy for 25 cycles (past 17-cycle hold) then release so the old read completes AFTER 17 cycles.
    repeat (25) @(posedge clk);
    @(negedge clk); p3_stall = 1'b0; p1_stall = 1'b0;
    repeat (120) @(posedge clk);
    if (!cpu_reset_n) fail("Case 2: cpu_reset_n never released after stalled read drained");
    cpu_read32(32'h0000_4000, got);
    if (got !== 32'h1234_5678) fail($sformatf("Case 2: post-reset read 0x4000=%08x want 12345678", got));

    // Case 3: 1-cycle cpu_reset_req while a paced Xe10 TVRAM read (~65 cycles) is in flight.
    // Pre-fix: cpu_reset_n rises after 17 cycles and stale TVRAM cpu_resp_valid arrives at ~65 cycles!
    @(negedge clk); gvram_timing_xe10 = 1'b1;
    repeat (4) @(posedge clk);
    @(negedge clk);
    c_valid = 1'b1; c_write = 1'b0; c_addr = 32'h000A_0000; c_din = 32'd0; c_be = 4'hF; c_bc = 8'd1; c_line = 1'b0;
    repeat (4) @(posedge clk); // u_window has entered S_READ_ISSUE / S_READ_WAIT with tx_left ~ 60
    @(negedge clk);
    cpu_reset_req = 1'b1;
    @(posedge clk); #1;
    cpu_reset_req = 1'b0;
    c_valid = 1'b0;
    repeat (120) @(posedge clk);
    if (!cpu_reset_n) fail("Case 3: cpu_reset_n never released after paced TVRAM read drained");
    @(negedge clk); gvram_timing_xe10 = 1'b0;
    cpu_read32(32'h0000_4008, got);
    if (got !== 32'hCAFE_BABE) fail($sformatf("Case 3: post-reset read 0x4008=%08x want CAFEBABE", got));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CPU_RESET_INFLIGHT: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_CPU_RESET_INFLIGHT: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_CPU_RESET_INFLIGHT: watchdog expired");
  end
endmodule

`default_nettype wire
