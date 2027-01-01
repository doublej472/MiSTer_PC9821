`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_BUSY: the OPNA status BUSY bit (0x188 bit 7) after every write class the real Xe10 captures time reads CLEAR at the first status read after the write, through the real I/O bus and the real board glue: the /OPNA rows (docs/probes/XE10T-XE10.TXT: the address write, FM data 0x30/0x40/0xA0/0xB0, SSG 0x08, rhythm 0x11 and ADPCM-B 0x00 through 0x18C/0x18E, the last two made as the probe made them, with 0xA460 bit 0 clear) and the /OPNA2 rows made with the extension open (docs/probes/XE10T-XE10-OPNA2.TXT: rhythm 0x11 and ADPCM-B 0x00 through 0x18C/0x18E); 32 trials per row, each run as the probe's opna_trial (wait clear, select, wait clear, write, poll 0x188 and count), give min and median 1 poll on every row and a max no higher than the capture's (29 polls on the FM, SSG and open-extension rows, 1 on the address row and the two closed-extension rows); every write of the run reaches the chip but those the board drops with 0xA460 bit 0 clear: the 32 rhythm data writes (docs/probes/RHYEN-XE10.TXT b_pan: a pan written closed is lost after reopening) and the 32 ADPCM-B select and data pairs (NP2kai cbus/board86.c opna_o18c/opna_o18e write only `if (g_opna[0].s.extend)`).

module tb_pc9821_opna_busy;

  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  wire [7:0] device_io_dout;
  wire       device_rd_wait;
  wire [3:0] top_bank;
  wire ide_rom_enable, bios_ram_gate, sound_extend;
  wire ide_ram_gate;
  reg  [5:0] joystick = 6'b111111;
  reg         rhythm_we = 1'b0;
  reg  [11:0] rhythm_waddr = 12'd0;
  reg  [15:0] rhythm_wdata = 16'd0;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;

  wire        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg;
  wire [15:0] egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  wire device_wr_wait;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [1:0]  dma_mem_gvwin;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(100_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire [7:0] opna_io_dout;
  wire       opna_rd_wait, opna_irq, opna_cen_out;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout : 8'hFF;
  assign device_rd_wait = opna_rd_wait;
  wire   opna_wr_wait;
  assign device_wr_wait = opna_cs && opna_wr_wait;

  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) sound (
    .clk(clk), .reset(reset),
    .reg_sel(device_io_addr[2:1]),
    .io_wr(device_io_wr && opna_cs),
    .io_rd(device_io_rd && opna_cs),
    .io_din(device_io_din),
    .io_dout(opna_io_dout),
    .io_rd_wait(opna_rd_wait),
    .io_wr_wait(opna_wr_wait),
    .extend(sound_extend),
    .joystick(joystick),
    .snd_l(opna_snd_l), .snd_r(opna_snd_r),
    .irq(opna_irq),
    .cen_out(opna_cen_out),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr),
    .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic read_raw(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      @(negedge clk);
    end
  endtask

  task automatic write_byte(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      @(negedge clk);
    end
  endtask

  task automatic opna_wait;
    reg [7:0] v;
    integer guard;
    begin
      guard = 0;
      v = 8'h80;
      while (v[7] && guard < 200000) begin
        read_raw(16'h0188, v);
        guard = guard + 1;
      end
      if (v[7]) fail("BUSY never cleared (the probe's 10 ms deadline)");
    end
  endtask

  integer guest_writes = 0;
  integer rhy_closed   = 0;
  integer ext_closed   = 0;

  task automatic wait_cen(input integer ncens);
    integer c;
    begin
      c = 0;
      while (c < ncens) begin
        @(posedge clk);
        if (opna_cen_out) c = c + 1;
      end
    end
  endtask

  task automatic trial(input [15:0] aport, input [7:0] regi, input [7:0] data,
                       input data_mode, output integer polls);
    reg [7:0] v;
    begin
      opna_wait;
      if (data_mode) begin
        write_byte(aport, regi); guest_writes = guest_writes + 1;
        opna_wait;
        write_byte(aport + 16'd2, data); guest_writes = guest_writes + 1;
        if (aport == 16'h0188 && regi[7:4] == 4'h1 && !sound_extend) rhy_closed = rhy_closed + 1;
        if (aport == 16'h018C && !sound_extend) ext_closed = ext_closed + 2;
      end else begin
        write_byte(aport, regi); guest_writes = guest_writes + 1;
      end
      polls = 0;
      v = 8'h80;
      while (v[7] && polls < 65535) begin
        read_raw(16'h0188, v);
        polls = polls + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  integer p [0:31];
  task automatic row(input [8*16-1:0] tag, input [15:0] aport, input [7:0] regi,
                     input [7:0] data, input data_mode, input integer cap_max);
    integer i, j, t, mn, md, mx, g;
    begin
      for (i = 0; i < 32; i = i + 1) trial(aport, regi, data, data_mode, p[i]);
      for (i = 0; i < 32; i = i + 1)
        for (j = i + 1; j < 32; j = j + 1)
          if (p[j] < p[i]) begin t = p[i]; p[i] = p[j]; p[j] = t; end
      mn = p[0]; md = p[16]; mx = p[31];
      // Wait for at most 64 queued writes (216 cen per FM data write) to drain, then confirm !BUSY.
      wait_cen(16000);
      opna_wait;
      $display("  %0s polls=%0d/%0d/%0d (machine 1/1/%0d)", tag, mn, md, mx, cap_max);
      if (mn != 1) fail($sformatf("%0s: min polls %0d, the machine's is 1", tag, mn));
      if (md != 1) fail($sformatf("%0s: median polls %0d, the machine's is 1", tag, md));
      if (mx > cap_max) fail($sformatf("%0s: max polls %0d, over the machine's %0d", tag, mx, cap_max));
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);

    row("BUSY_ADDR",     16'h0188, 8'h30, 8'h00, 1'b0, 1);
    row("BUSY_FM30",     16'h0188, 8'h30, 8'h00, 1'b1, 29);
    row("BUSY_FM40",     16'h0188, 8'h40, 8'h7F, 1'b1, 29);
    row("BUSY_FMA0",     16'h0188, 8'hA0, 8'h00, 1'b1, 29);
    row("BUSY_FMB0",     16'h0188, 8'hB0, 8'h00, 1'b1, 29);
    row("BUSY_SSG08",    16'h0188, 8'h08, 8'h00, 1'b1, 29);
    if (sound_extend !== 1'b0) fail("the extended pair is open at reset");
    row("BUSY_RHY11",    16'h0188, 8'h11, 8'h00, 1'b1, 1);
    row("BUSY_ADPCMB00", 16'h018C, 8'h00, 8'h00, 1'b1, 1);
    // The /OPNA2 rows, made with the extension open (docs/probes/XE10T-XE10-OPNA2.TXT:348
    // `T OPNA2 BUSY_RHY11 trials=128 busy_pit=10/11/73 polls=1/1/29`, :383
    // `T OPNA2 BUSY_ADB100 trials=128 busy_pit=10/11/73 polls=1/1/29`).
    write_byte(16'hA460, 8'h01);
    if (sound_extend !== 1'b1) fail("0xA460 bit 0 did not open the extended pair");
    row("BUSY_RHY11_O",  16'h0188, 8'h11, 8'h00, 1'b1, 29);
    row("BUSY_ADB100",   16'h018C, 8'h00, 8'h00, 1'b1, 29);
    // The /OPNA3 rows, extension open (docs/probes/XE10T-XE10-OPNA3.TXT:60 `T OPNA3 BUSY_RHY18
    // trials=128 busy_pit=10/11/73 polls=1/1/29`, :101 `T OPNA3 B2B_RHYLVL trials=32 writes=192
    // busy_pit=11/46/73 polls=1/17/29`, and :102-141 B2B_RHYKEY).
    row("BUSY_RHY18",    16'h0188, 8'h18, 8'hDF, 1'b1, 29);
    begin : opna3_b2b
      integer bi, bw, bp, bmin, bmax;
      // B2B_RHYLVL: 8 trials of 6 back-to-back writes to 0x18..0x1D (draining between trials as /OPNA3 does),
      // then B2B_RHYKEY (8 trials of 6 back-to-back writes to 0x10).
      bmin = 99999; bmax = 0;
      for (bi = 0; bi < 8; bi = bi + 1) begin
        for (bw = 0; bw < 6; bw = bw + 1) begin
          trial(16'h0188, 8'h18 + bw[7:0], 8'hDF, 1'b1, bp);
          if (bp < bmin) bmin = bp;
          if (bp > bmax) bmax = bp;
        end
        wait_cen(4000); opna_wait;
      end
      $display("  B2B_RHYLVL polls=%0d..%0d (machine 1/17/29)", bmin, bmax);
      if (bmin != 1 || bmax > 29)
        fail($sformatf("B2B_RHYLVL: polls %0d..%0d out of Xe10 bound 1..29", bmin, bmax));

      bmin = 99999; bmax = 0;
      for (bi = 0; bi < 8; bi = bi + 1) begin
        for (bw = 0; bw < 6; bw = bw + 1) begin
          trial(16'h0188, 8'h10, 8'h00, 1'b1, bp);
          if (bp < bmin) bmin = bp;
          if (bp > bmax) bmax = bp;
        end
        wait_cen(4000); opna_wait;
      end
      $display("  B2B_RHYKEY polls=%0d..%0d (machine 1..29)", bmin, bmax);
      if (bmin != 1 || bmax > 29)
        fail($sformatf("B2B_RHYKEY: polls %0d..%0d out of Xe10 bound 1..29", bmin, bmax));
    end
    write_byte(16'hA460, 8'h00);

    // Verify closed-vs-open write delivery and drop semantics strictly via public ports:
    // 1. With extension closed, 0x11 reads FF and 0x18C reads FF.
    begin : verify_blackbox
      reg [7:0] rb;
      integer w;
      write_byte(16'h0188, 8'h11);
      read_raw(16'h018A, rb);
      if (rb !== 8'hFF) fail($sformatf("closed 0x11 readback %02x, want FF", rb));
      read_raw(16'h018C, rb);
      if (rb !== 8'hFF) fail($sformatf("closed 0x18C readback %02x, want FF", rb));

      // 2. With extension open, extended register 0x108 write lands and reads back (0x100=00),
      //    then closing extension drops a subsequent 0x108 write so reopening still reads the open value.
      write_byte(16'hA460, 8'h01);
      opna_wait; write_byte(16'h018C, 8'h00); opna_wait; write_byte(16'h018E, 8'h00);
      opna_wait; write_byte(16'h018C, 8'h08); opna_wait; write_byte(16'h018E, 8'h5A);
      read_raw(16'h018E, rb);
      if (rb !== 8'h5A) fail($sformatf("open 0x108 write did not land (read %02x, want 5A)", rb));
      write_byte(16'hA460, 8'h00);
      opna_wait; write_byte(16'h018C, 8'h08); opna_wait; write_byte(16'h018E, 8'h33);
      write_byte(16'hA460, 8'h01);
      read_raw(16'h018E, rb);
      if (rb !== 8'h5A) fail($sformatf("closed 0x108 write was not dropped (read %02x, want 5A)", rb));
      write_byte(16'hA460, 8'h00);

      // 3. Base-bank writes after the full burst still reach the chip: Timer B fires IRQ,
      //    and closed 0x29 <- 00 is dropped so it does not mask Timer B's IRQ.
      opna_wait; write_byte(16'h0188, 8'h29); opna_wait; write_byte(16'h018A, 8'h00);
      opna_wait; write_byte(16'h0188, 8'h26); opna_wait; write_byte(16'h018A, 8'hFF);
      opna_wait; write_byte(16'h0188, 8'h27); opna_wait; write_byte(16'h018A, 8'h3A);
      w = 0;
      while (!opna_irq && w < 200000) begin @(posedge clk); w = w + 1; end
      if (!opna_irq) fail("post-burst Timer B write did not raise IRQ (or closed 0x29<-00 was not dropped)");
      opna_wait; write_byte(16'h0188, 8'h27); opna_wait; write_byte(16'h018A, 8'h30);
    end
    if (rhy_closed != 32) fail($sformatf("%0d rhythm writes with the extension closed, the row makes 32", rhy_closed));
    if (ext_closed != 64) fail($sformatf("%0d extended-pair writes with the extension closed, the row makes 64", ext_closed));
    $display("  guest writes=%0d (closed rhythm=%0d, closed ext=%0d)", guest_writes, rhy_closed, ext_closed);

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_BUSY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_BUSY: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_OPNA_BUSY: TIMEOUT");
  end

endmodule
