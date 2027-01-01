`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_VRAM_CODE: Code the CPU runs from a graphics window executes the bytes the window holds now, through the REAL pc9821_system (real z486, gated cpu_clk, bus bridge, memory map, GVRAM arbiter, GRCG, graphics GDC and PEGC) at a 90 MHz clk_sys with the production cache sizes: a routine called far, then changed behind the CPU by an 0xA6 access-page write, a GDC WRITE, a GRCG TDW store that fans its tiles into planes R and E, or a PEGC bank write in 256-colour mode, returns the new bytes' value on the next call, and a routine at the PEGC linear window 0xF00000 called far in protected mode returns the bytes last stored through the packed bank at A800, also across a close and reopen of the window at 0xE0102 bit 0, while byte reads there return the same bytes, FF with the window closed, and a store there with it closed is dropped (NP2kai mem/memvga.c memvgaf_rd8 and memvgaf_wr8) (NP2kai fetches through the same window functions as a data read and has no code cache, i386c/cpumem.c memp_read8_codefetch), at Full, 33, 25 and 16 MHz under both OSD CPU IO port timing modes; the data reads across those changes - the GDC's painted word, reads alternating between the pages, a GRCG TCR read-compare-write loop and its re-read, REP MOVSW, REPE CMPSW, REPNE SCASW and unaligned and dword-split reads after a page change - return the values NP2kai's window model gives; a 256-pass K7L loop and the 512-byte K7 run from A800:0000 never take longer than the Xe10's fastest capture of the same binaries (docs/probes/XAUTO2-XE10-IOK.TXT rows K7L_A8 and K7_A8, net of their control rows); and at Full and 33 MHz 512 word loads at 0xF00100 and 512 at A800:0100 never take longer than the Xe10's PAR_2PA and PKRS rows (docs/probes/XE10Y-XE10-RUN3-APER2.TXT, docs/probes/XE10Y-XE10-PKAB_N.TXT).

`default_nettype none

module tb_pc9821_vram_code;
  localparam integer SYS_HZ = 90_000_000;

  reg clk_sys = 0;
  always #5.5556 clk_sys = ~clk_sys;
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
  reg       io_timing_xe10 = 1'b0;
  reg [15:0] pack_words [0:17'h187ff];

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(SYS_HZ), .DCACHE_SET_BITS(6), .ICACHE_SET_BITS(6), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b0), .CDROM_AUDIO_EN(1'b0)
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
      .cpu_speed_sel(cpu_speed_sel), .io_timing_xe10(io_timing_xe10),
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

  // The timed legs: D0..DB, three trials each (start code even, end code odd).
  localparam integer LEGS = 6;
  integer t_start [0:LEGS-1];
  integer t_len [0:LEGS-1][0:2];
  integer n_len [0:LEGS-1];
  reg seen_cf, seen_ef;
  wire [2:0] post_leg = 3'(debug_post_code[3:1]);
  always @(posedge clk_sys) if (debug_post_write) begin
    case (debug_post_code)
      8'hCF: seen_cf = 1'b1;
      8'hEF: seen_ef = 1'b1;
      8'hD0, 8'hD2, 8'hD4, 8'hD6, 8'hD8, 8'hDA: t_start[post_leg] = tb_cycles;
      8'hD1, 8'hD3, 8'hD5, 8'hD7, 8'hD9, 8'hDB: begin
        if (n_len[post_leg] < 3)
          t_len[post_leg][n_len[post_leg]] = tb_cycles - t_start[post_leg];
        n_len[post_leg] = n_len[post_leg] + 1;
      end
      default: ;
    endcase
  end

  function automatic [7:0] ram8(input [31:0] a);
    reg [31:0] w;
    begin
      w = u_mem.mem[a >> 2];
      ram8 = w[{a[1:0], 3'b000} +: 8];
    end
  endfunction
  function automatic [15:0] ram16(input [31:0] a);
    ram16 = {ram8(a + 1), ram8(a)};
  endfunction
  function automatic [31:0] ram32(input [31:0] a);
    ram32 = {ram16(a + 2), ram16(a)};
  endfunction

  // NP2kai's window model for the patterns the guest writes (tests/pc9821/vram_code_guest.s).
  function automatic [15:0] page_word(input integer page, input integer k);
    page_word = (page == 0) ? 16'(16'hA000 + k * 16'h0111) : 16'(16'h5000 + k * 16'h0F0F);
  endfunction
  function automatic [7:0] page_byte(input integer page, input integer off);
    reg [15:0] w;
    begin
      w = page_word(page, off / 2);
      page_byte = (off % 2) ? w[15:8] : w[7:0];
    end
  endfunction
  function automatic [31:0] page_dword(input integer page, input integer off);
    page_dword = {page_byte(page, off + 3), page_byte(page, off + 2), page_byte(page, off + 1), page_byte(page, off)};
  endfunction
  // GRCG TCR (NP2kai io/grcg.c grcg_tcr: a bit is set where every enabled plane equals its tile; E is disabled).
  function automatic [7:0] tcr_expect(input integer i);
    reg [7:0] b, r, g;
    begin
      b = 8'(i * 8'h11);
      r = 8'(i) ^ 8'h5A;
      g = 8'hF0 - 8'(i);
      tcr_expect = ~((b ^ 8'h33) | (r ^ 8'h5A) | (g ^ 8'hE0));
    end
  endfunction

  integer errors = 0;
  task automatic chk(input string what, input [31:0] got, input [31:0] want);
    begin
      if (got !== want) begin
        $display("FAIL: %s: got %08x, want %08x", what, got, want);
        errors = errors + 1;
      end
    end
  endtask

  // The Xe10's fastest K7L_A8 and K7_A8 rows net of their slowest control rows
  // (docs/probes/XAUTO2-XE10-IOK.TXT:171 `K7L_A8 trials=5 art=250/251/253 pit=1984/1992/2003 ctl_art=3/3/4
  // ctl_pit=11/12/14`, :167 `K7_A8 trials=5 art=34/35/36 pit=260/263/275 ctl_art=3/3/4 ctl_pit=11/11/14`), in
  // PIT ticks at 2.4576 MHz (the same capture's CAL rows: pit = 8 x art at 307.2 kHz).
  localparam real PIT_HZ = 2_457_600.0;
  localparam real XE10_K7L_A8_US = (1984.0 - 14.0) * 1.0e6 / PIT_HZ;
  localparam real XE10_K7_A8_US  = (260.0 - 14.0) * 1.0e6 / PIT_HZ;
  // 512 word loads at 0xF00000 + EDI (docs/probes/XE10Y-XE10-RUN3-APER2.TXT:40 `R CELLS PAR_2PA unit=w n=512
  // nop=0 rep=5 art=122/123/125 pit=959/964/976 ctl_art=7/8/9 ctl_pit=43/44/52`) and 512 at one A8000 address
  // (docs/probes/XE10Y-XE10-PKAB_N.TXT:43 `R PKAB PKRS_C1 unit=w n=512 nop=0 rep=5 art=120/122/123
  // pit=950/961/966 ctl_art=4/5/6 ctl_pit=18/19/28`), fastest net of the slowest control. Checked at Full and 33 MHz.
  localparam real XE10_PAR_US  = (959.0 - 52.0) * 1.0e6 / PIT_HZ;
  localparam real XE10_PKRS_US = (950.0 - 28.0) * 1.0e6 / PIT_HZ;

  function automatic integer rate_khz(input [3:0] sel);
    case (sel)
      4'd1:    rate_khz = 33000;
      4'd2:    rate_khz = 25000;
      4'd3:    rate_khz = 16000;
      default: rate_khz = SYS_HZ / 1000;
    endcase
  endfunction

  task automatic do_run(input [3:0] sel, input xe10);
    integer budget, k, leg;
    real us [0:LEGS-1];
    real worst;
    string tag;
    begin
      cpu_speed_sel = sel;
      io_timing_xe10 = xe10;
      tag = $sformatf("%0d kHz %s", rate_khz(sel), xe10 ? "Xe10" : "Fast");
      seen_cf = 0; seen_ef = 0;
      for (k = 0; k < LEGS; k = k + 1) n_len[k] = 0;
      for (k = 32'h800 >> 2; k < 32'h980 >> 2; k = k + 1) u_mem.mem[k] = 32'hDEAD_BEEF;
      reset = 1;
      repeat (8) @(posedge clk_sys);
      @(negedge clk_sys);
      reset = 0;
      budget = 0;
      while (!seen_cf && !seen_ef && budget < 40_000_000) begin
        @(posedge clk_sys);
        budget = budget + 1;
      end
      if (seen_ef) $fatal(1, "%s: the graphics GDC never went idle after its WRITE", tag);
      if (!seen_cf) $fatal(1, "%s: the guest did not finish (CS:EIP=%04x:%08x)", tag, cpu_cs, cpu_eip);
      for (k = 0; k < LEGS; k = k + 1)
        if (n_len[k] != 3) $fatal(1, "%s: timed leg %0d ran %0d times, want 3", tag, k, n_len[k]);

      // Code fetched after the window changed behind the CPU.
      chk({tag, ": A800:0000 page 0"}, ram8(32'h800), 8'h11);
      chk({tag, ": A800:0000 after out 0xA6 = 1 (page 1's B0 22 CB)"}, ram8(32'h801), 8'h22);
      chk({tag, ": A800:0000 before the GDC WRITE"}, ram8(32'h802), 8'h33);
      chk({tag, ": A800:0000 after the GDC WRITE (90 90 CB)"}, ram8(32'h803), 8'h44);
      chk({tag, ": B000:0010 before the GRCG store"}, ram8(32'h804), 8'h55);
      chk({tag, ": B000:0010 after the GRCG TDW store's plane-R tile (90 90 CB)"}, ram8(32'h805), 8'h66);
      chk({tag, ": E000:0010 before the GRCG store"}, ram8(32'h806), 8'h99);
      chk({tag, ": E000:0010 after the GRCG TDW store's plane-E tile (90 90 CB)"}, ram8(32'h807), 8'hAA);
      chk({tag, ": A800:0020 PEGC bank 0"}, ram8(32'h808), 8'h77);
      chk({tag, ": A800:0020 after the PEGC bank-A write of 1 (B0 88 CB)"}, ram8(32'h809), 8'h88);

      // The PEGC linear window 0xF00000 and the packed bank are one VRAM (NP2kai mem/memvga.c memvgaf_rd8,
      // memvgaf_wr8; with 0xE0102 bit 0 clear a read returns FF and a store is dropped).
      chk({tag, ": 0xF00041 read after A800:0041 <- A1"}, ram8(32'h870), 8'hA1);
      chk({tag, ": 0xF00040 called (B0 A1 CB)"}, ram8(32'h871), 8'hA1);
      chk({tag, ": 0xF00041 read after A800:0041 <- A2"}, ram8(32'h872), 8'hA2);
      chk({tag, ": 0xF00040 called after A800:0041 <- A2"}, ram8(32'h873), 8'hA2);
      chk({tag, ": 0xF00080 called (B0 B1 CB)"}, ram8(32'h874), 8'hB1);
      chk({tag, ": 0xF00081 read with 0xE0102 bit 0 clear"}, ram8(32'h875), 8'hFF);
      chk({tag, ": 0xF00081 read after A800:0081 <- B2 and 0xE0102 <- 0, 1"}, ram8(32'h876), 8'hB2);
      chk({tag, ": 0xF00080 called after A800:0081 <- B2 and 0xE0102 <- 0, 1"}, ram8(32'h877), 8'hB2);
      chk({tag, ": A800:00C1 after a store to 0xF000C1 with 0xE0102 bit 0 clear"}, ram8(32'h878), 8'h5C);

      // Data reads across the same changes.
      chk({tag, ": the GDC-painted word (GRCG TDW tile 90, NP2kai io/gdc_pset.c withtdw)"}, ram16(32'h820), 16'h9090);
      for (k = 0; k < 8; k = k + 1)
        chk($sformatf("%s: read %0d alternating pages", tag, k), ram16(32'h830 + 2 * k), (k % 2) ? 16'h2222 : 16'h1111);
      for (k = 0; k < 16; k = k + 1) begin
        chk($sformatf("%s: TCR compare of byte %0d", tag, k), ram8(32'h840 + k), tcr_expect(k));
        chk($sformatf("%s: TCR re-read of byte %0d after its RMW", tag, k), ram8(32'h850 + k), 8'hFF);
      end
      for (k = 0; k < 16; k = k + 1) begin
        chk($sformatf("%s: REP MOVSW page 0 word %0d", tag, k), ram16(32'h900 + 2 * k), page_word(0, k));
        chk($sformatf("%s: REP MOVSW page 1 word %0d", tag, k), ram16(32'h920 + 2 * k), page_word(1, k));
      end
      chk({tag, ": REPE CMPSW page 1 against its copy, CX"}, ram16(32'h940), 16'd0);
      chk({tag, ": REPE CMPSW page 1 against its copy, ZF"}, {31'd0, ram8(32'h942) >> 6 & 8'h01}, 32'd1);
      chk({tag, ": REPE CMPSW page 1 against the page-0 copy, CX"}, ram16(32'h944), 16'd15);
      chk({tag, ": REPE CMPSW page 1 against the page-0 copy, ZF"}, {31'd0, ram8(32'h946) >> 6 & 8'h01}, 32'd0);
      chk({tag, ": REPNE SCASW for page-1 word 5, CX"}, ram16(32'h948), 16'd10);
      chk({tag, ": REPNE SCASW for page-1 word 5, DI"}, ram16(32'h94A), 16'h030C);
      chk({tag, ": page-1 dword at 0x301"}, ram32(32'h950), page_dword(1, 32'h001));
      chk({tag, ": page-1 dword at 0x303 (split)"}, ram32(32'h954), page_dword(1, 32'h003));
      chk({tag, ": page-0 dword at 0x301"}, ram32(32'h958), page_dword(0, 32'h001));
      chk({tag, ": page-0 dword at 0x303 (split)"}, ram32(32'h95C), page_dword(0, 32'h003));

      for (leg = 0; leg < LEGS; leg = leg + 1) begin
        worst = 0.0;
        for (k = 0; k < 3; k = k + 1)
          if (real'(t_len[leg][k]) > worst) worst = real'(t_len[leg][k]);
        us[leg] = worst * 1.0e6 / real'(SYS_HZ);
      end
      $display("RUN %s: K7L RAM %0.1f us, K7L A800 %0.1f us (Xe10 %0.1f), K7 RAM %0.1f us, K7 A800 %0.1f us (Xe10 %0.1f); trials K7L A800 %0d/%0d/%0d clk, K7 A800 %0d/%0d/%0d clk",
               tag, us[0], us[1], XE10_K7L_A8_US, us[2], us[3], XE10_K7_A8_US,
               t_len[1][0], t_len[1][1], t_len[1][2], t_len[3][0], t_len[3][1], t_len[3][2]);
      if (us[1] > XE10_K7L_A8_US) begin
        $display("FAIL: %s: K7L from A800:0000 took %0.1f us, slower than the Xe10's %0.1f us", tag, us[1], XE10_K7L_A8_US);
        errors = errors + 1;
      end
      if (us[3] > XE10_K7_A8_US) begin
        $display("FAIL: %s: K7 from A800:0000 took %0.1f us, slower than the Xe10's %0.1f us", tag, us[3], XE10_K7_A8_US);
        errors = errors + 1;
      end
      $display("RUN %s: 512 word loads at 0xF00100 %0.1f us (%0.0f ns each; Xe10 PAR %0.1f), at A800:0100 %0.1f us (%0.0f ns each; Xe10 PKRS %0.1f)",
               tag, us[4], us[4] * 1000.0 / 512.0, XE10_PAR_US, us[5], us[5] * 1000.0 / 512.0, XE10_PKRS_US);
      if (sel <= 4'd1 && us[4] > XE10_PAR_US) begin
        $display("FAIL: %s: 512 loads at 0xF00100 took %0.1f us, slower than the Xe10's %0.1f us", tag, us[4], XE10_PAR_US);
        errors = errors + 1;
      end
      if (sel <= 4'd1 && us[5] > XE10_PKRS_US) begin
        $display("FAIL: %s: 512 loads at A800:0100 took %0.1f us, slower than the Xe10's %0.1f us", tag, us[5], XE10_PKRS_US);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  integer i;
  initial begin
    $readmemh("vram_code_pack.mem", pack_words);
    repeat (10) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;
    repeat (2) @(negedge clk_sys);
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
      if (!debug_bios_loaded) $fatal(1, "the pack was never loaded (2M cycles)");
    end

    do_run(4'd0, 1'b0);
    do_run(4'd1, 1'b0);
    do_run(4'd2, 1'b0);
    do_run(4'd3, 1'b0);
    do_run(4'd0, 1'b1);
    do_run(4'd1, 1'b1);
    do_run(4'd2, 1'b1);
    do_run(4'd3, 1'b1);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_VRAM_CODE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_VRAM_CODE: FAIL (%0d errors)", errors);
    end
  end
endmodule

`default_nettype wire
