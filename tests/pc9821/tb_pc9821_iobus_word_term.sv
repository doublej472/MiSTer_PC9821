`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_IOBUS_WORD_TERM: a 16- or 32-bit IN at a byte port answers as the real Xe10 does (docs/probes/XE10T-XE10-AUDIT.TXT, the W/P/D rows of XE10T /AUDIT), through the real pc9821_iobus: at an even port of the terminated set (0x30-0x36/0x40-0x46 even and 0x7C with high byte 0xFF; 0x26, 0x60, 0x62, 0x64, 0x68, 0x6A, 0x6C, 0x70-0x76 even, 0x7A and 0xA0-0xA8 even and 0xAC with high byte 0x00 - every one of them asserted against its capture row's high byte, with P+1 never strobed - while 0x24 splits: docs/probes/KIT2-XE10-AUDIT2.TXT W0024 `b0=FF b1=0E w1=0EFF`) port P is read and P+1 is never fetched (`in ax,40h` does not read the keyboard's 0x41, `in ax,70h` leaves the PIT's 0x71 alone, `in ax,7Ch` answers 0xFF:P, `in ax,0A4h` answers 0x00:P, `in eax,70h` is two terminated words); every other word read is two byte reads P and P+1 with their side effects (`in ax,01h` and `in ax,00h` each toggle the DMAC byte flip-flop, `in ax,71h` reads 0x71 and 0x72, `in ax,0F6h`, `in ax,0D0h` and `in ax,0ADh` answer their two bytes), and the capture's split even ports (W0090, W00F0, W00F2, W00F6, W00D0, W0188, W018A, AUDIT2 W0024, and kit 14's WS0020 rows for 0x20 and 0x22 with the DMA bank latches 0x21/0x23 at 05: docs/probes/KIT14-XE10-WIO.TXT `w20=05FF w22=05EF d20=05EF05FF`) answer P+1's own byte (FAIL-FIRST: 0x20 and 0x22 were terminated, 00FF/00EF); the set applies only when port bits 11:10 are clear, which is NP2kai's decode (`in ax,1070h` is terminated, `in ax,0470h` byte-splits) and which the machine's WA460 row supports (low byte 0x60, bit 10 set, `w1=FF40`: not the 0x00 term), as do kit 14's W0860, W0870 (bit 11 alone) and W0C60 rows (`w=FFFF`); and byte reads are never terminated.

module tb_pc9821_iobus_word_term;
  reg clk = 0;
  always #10 clk = ~clk;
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
  reg [7:0] device_io_dout = 8'hC3;
  reg       device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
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
  reg        cal_cdat = 0;
  reg [6:0] cfg_ram_mib = 7'd0;
  reg       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  integer     egc_shift_pulses = 0;

  // ==== DUT ====
  wire [1:0] ems_state;

  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;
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
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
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
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  reg  gate_cpu_run = 1'b1, gate_hps_apply_reset = 1'b0, gate_mem_busy = 1'b0;
  wire gate_cpu_reset_n;
  pc9821_cpu_reset_gate u_reset_gate (
    .clk(clk), .reset(reset), .cpu_run(gate_cpu_run), .hps_apply_reset(gate_hps_apply_reset),
    .cpu_reset_req(cpu_reset_req), .mem_busy(gate_mem_busy), .cpu_reset_n(gate_cpu_reset_n)
  );
  reg gate_high_while_seeding = 1'b0;
  reg seed_monitor_armed = 1'b0;
  always @(posedge clk)
    if (seed_monitor_armed && dut.sdip_seq_active && gate_cpu_reset_n) gate_high_while_seeding <= 1'b1;

  integer errors = 0;
  integer flush_pulses = 0;
  integer gdc_writes = 0;
  integer post_writes = 0;
  integer reset_pulses = 0;
  reg [7:0] value;
  // ==== STIMULUS ====
  task automatic fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask
  reg [7:0] last_post_code;
  reg [7:0] last_gdc_addr, last_gdc_data;
  reg [7:0] sdip_powerup_shadow [0:23];
  reg        saw_dev_rd = 1'b0;
  reg [15:0] last_dev_rd_addr = 16'd0;
  always @(posedge clk) begin
    if (device_io_rd) begin
      saw_dev_rd <= 1'b1;
      last_dev_rd_addr <= device_io_addr;
    end
  end
  always @(posedge clk) begin
    if (post_write) begin
      post_writes = post_writes + 1;
      last_post_code = post_code;
    end
    if (cpu_reset_req) reset_pulses = reset_pulses + 1;
    if (egc_shift_we) egc_shift_pulses = egc_shift_pulses + 1;
    if (device_io_wr) begin
      gdc_writes = gdc_writes + 1;
      last_gdc_addr = device_io_addr[7:0];
      last_gdc_data = device_io_din;
    end
    if (cache_flush_req) flush_pulses = flush_pulses + 1;
  end

  task automatic clear_flush_log;
    begin
      @(negedge clk);
      flush_pulses = 0;
    end
  endtask

  task automatic check_flush_once(input string description);
    begin
      if (flush_pulses != 1) begin
        $display("FAIL %0s count=%0d, want exactly 1 flush request", description,
                 flush_pulses);
        errors = errors + 1;
      end
    end
  endtask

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
      while (dut.state != 0) @(negedge clk);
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
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  // A 16-bit port write. The authentic EGC sequences are all `out dx,ax`
  // (master.lib egc.asm, ReC98 egc.hpp), so the engine only ever sees this form
  // from the firmware and the games; the byte form is covered beside it.
  task automatic write_word(input [15:0] portnum, input [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_din = {16'd0, data} << (portnum[1:0] * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic read_byte(input [15:0] portnum, input [7:0] expected);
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
      if (!cpu_resp_valid || cpu_dout[{lane, 3'b000} +: 8] !== expected) begin
        $display("FAIL read %04x got=%08x resp=%b", portnum, cpu_dout, cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic read_word(input [15:0] portnum, input [15:0] expected);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      if (!cpu_resp_valid ||
          cpu_dout[{portnum[1:0], 3'b000} +: 16] !== expected) begin
        $display("FAIL read16 %04x got=%08x resp=%b", portnum, cpu_dout,
                 cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  localparam integer PIT_TICK_CYCLES = (50_000_000 + 2_457_600 - 1) / 2_457_600;
  task automatic measure_access_cycles(input [15:0] portnum, input is_write,
                                       output integer cycles);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = 32'd0;
      cpu_write = is_write;
      cpu_valid = 1;
      cycles = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        cycles = cycles + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  integer    dev_rd_n = 0;
  reg [15:0] dev_rd_log [0:1023];
  always @(posedge clk) begin
    if (device_io_rd) begin
      if (dev_rd_n < 1024) dev_rd_log[dev_rd_n] <= device_io_addr;
      dev_rd_n <= dev_rd_n + 1;
    end
  end

  task automatic chk(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL %0s", msg);
        errors = errors + 1;
      end
    end
  endtask

  task automatic read_dword(input [15:0] portnum, input [31:0] expected);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b1111;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      if (!cpu_resp_valid || cpu_dout !== expected) begin
        $display("FAIL read32 %04x got=%08x want=%08x", portnum, cpu_dout, expected);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  integer n0;
  integer u0;
  reg [7:0] b_lo, b_hi;

  task automatic read_word_get(input [15:0] portnum, output [15:0] got);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      got = cpu_dout[{portnum[1:0], 3'b000} +: 16];
      if (!cpu_resp_valid) begin
        $display("FAIL read16 %04x: no response", portnum);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  function automatic bit fetched_since(input integer from, input [15:0] p);
    integer k;
    begin
      fetched_since = 1'b0;
      for (k = from; k < dev_rd_n && k < 1024; k = k + 1)
        if (dev_rd_log[k] == p) fetched_since = 1'b1;
    end
  endfunction

  integer term_disc = 0, split_disc = 0;
  task automatic term_case(input [15:0] p, input [7:0] cap_hi, input string row);
    reg [15:0] w;
    reg [7:0]  nb;
    begin
      n0 = dev_rd_n;
      read_word_get(p, w);
      if (w[15:8] !== cap_hi) begin
        $display("FAIL %0s: in ax,%04xh high byte %02x, the machine's %02x (terminated)", row, p, w[15:8], cap_hi);
        errors = errors + 1;
      end
      if (fetched_since(n0, p + 16'd1)) begin
        $display("FAIL %0s: in ax,%04xh strobed port %04x (terminated: P+1 is never fetched)", row, p, p + 16'd1);
        errors = errors + 1;
      end
      read_raw(p + 16'd1, nb);
      if (nb !== cap_hi) term_disc = term_disc + 1;
    end
  endtask

  task automatic split_case(input [15:0] p, input string row);
    reg [15:0] w;
    reg [7:0]  nb;
    begin
      read_raw(p + 16'd1, nb);
      read_word_get(p, w);
      if (w[15:8] !== nb) begin
        $display("FAIL %0s: in ax,%04xh high byte %02x, but port %04x reads %02x (the machine splits it)", row, p, w[15:8], p + 16'd1, nb);
        errors = errors + 1;
      end
      if (nb !== 8'hFF && nb !== 8'h00) split_disc = split_disc + 1;
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    write_byte(16'h0001, 8'h34);
    write_byte(16'h0001, 8'h12);
    n0 = dev_rd_n;
    read_word(16'h0001, 16'hC334);
    chk(dev_rd_n == n0 + 1 && dev_rd_log[n0] == 16'h0002, "in ax,01h did not read the PIC's 0x02");
    read_byte(16'h0001, 8'h12);
    n0 = dev_rd_n;
    read_word(16'h0000, 16'h34C3);
    chk(dev_rd_n == n0 + 1 && dev_rd_log[n0] == 16'h0000, "in ax,00h did not read the PIC's 0x00");
    read_byte(16'h0001, 8'h12);
    n0 = dev_rd_n;
    read_word(16'h0071, 16'hC3C3);
    chk(dev_rd_n == n0 + 2 && dev_rd_log[n0] == 16'h0071 && dev_rd_log[n0 + 1] == 16'h0072,
        "in ax,71h did not read 0x71 and then 0x72");
    read_raw(16'h00F6, b_lo); read_raw(16'h00F7, b_hi); read_word(16'h00F6, {b_hi, b_lo});
    read_raw(16'h00F2, b_lo); read_raw(16'h00F3, b_hi); read_word(16'h00F2, {b_hi, b_lo});
    read_raw(16'h00D0, b_lo); read_raw(16'h00D1, b_hi); read_word(16'h00D0, {b_hi, b_lo});
    read_raw(16'h00AD, b_lo); read_raw(16'h00AE, b_hi); read_word(16'h00AD, {b_hi, b_lo});
    read_raw(16'h0021, b_lo); read_raw(16'h0022, b_hi); read_word(16'h0021, {b_hi, b_lo});
    // AUDIT2 W0024 (docs/probes/KIT2-XE10-AUDIT2.TXT:54, `b0=FF b1=0E w1=0EFF`): 0x24 splits,
    // 0x25 read above it. 0x25 (a DMA bank latch, internal to the bus) is given the machine's 0E
    // so the high byte can tell a split from the 00 term.
    write_byte(16'h0025, 8'h0E);
    read_raw(16'h0024, b_lo); read_raw(16'h0025, b_hi);
    chk(b_hi == 8'h0E, "0x25 does not read back the 0E written to it");
    read_word(16'h0024, {b_hi, b_lo});
    begin : f0dword
      reg [7:0] f0, f1, f2, f3;
      read_raw(16'h00F0, f0); read_raw(16'h00F1, f1); read_raw(16'h00F2, f2); read_raw(16'h00F3, f3);
      read_dword(16'h00F0, {f3, f2, f1, f0});
    end

    // ---- TERMINATED, high byte 0xFF ------------------------------------------------------
    // W0040: 0x40 is the printer data latch, 0x00 out of reset (PORTS.TXT `0040 00`).
    n0 = dev_rd_n;
    read_word(16'h0040, 16'hFF00);
    chk(dev_rd_n == n0, "in ax,40h read the keyboard's 0x41");
    n0 = dev_rd_n;
    read_word(16'h007C, 16'hFFC3);
    chk(dev_rd_n == n0 + 1 && dev_rd_log[n0] == 16'h007C, "in ax,7Ch did not read exactly 0x7C");

    n0 = dev_rd_n;
    read_word(16'h0070, 16'h00C3);
    chk(dev_rd_n == n0 + 1 && dev_rd_log[n0] == 16'h0070,
        "in ax,70h did not read exactly 0x70 (the PIT's 0x71 must not be fetched)");
    n0 = dev_rd_n;
    read_dword(16'h0060, 32'h00C3_00C3);
    chk(dev_rd_n == n0 + 2 && dev_rd_log[n0] == 16'h0060 && dev_rd_log[n0 + 1] == 16'h0062,
        "in eax,60h did not read exactly 0x60 and 0x62");
    n0 = dev_rd_n;
    read_dword(16'h0070, 32'h00C3_00C3);
    chk(dev_rd_n == n0 + 2 && dev_rd_log[n0] == 16'h0070 && dev_rd_log[n0 + 1] == 16'h0072,
        "in eax,70h did not read exactly 0x70 and 0x72");
    n0 = dev_rd_n;
    read_word(16'h00A4, 16'h00C3);
    chk(dev_rd_n == n0 + 1 && dev_rd_log[n0] == 16'h00A4, "in ax,0A4h did not read exactly 0xA4");

    u0 = unmapped_reads;
    read_word(16'h1070, 16'h00FF);
    chk(unmapped_reads == u0 + 1, "in ax,1070h fetched its terminated lane");
    u0 = unmapped_reads;
    read_word(16'h0470, 16'hFFFF);
    chk(unmapped_reads == u0 + 2, "in ax,0470h did not split into two byte reads");

    // ---- every captured even port, table-driven ------------------------------------------
    // docs/probes/XE10T-XE10-AUDIT.TXT (X AUDIT rows) and docs/probes/KIT2-XE10-AUDIT2.TXT
    // (X AUDIT2 rows): `in ax,P`'s w1 high byte. A terminated port answers it whatever P+1 holds
    // (W0032 `b1=F9 w1=FF45`, W0042 `b1=85 w1=FF94`, AUDIT2 W0034 `b1=B8 w1=FFFF`, W0072 `b1=CC
    // w1=000F`, W0074 `b1=74 w1=0010`, W00A0 `b1=2F w1=0004`, AUDIT2 W00A2 `b1=57 w1=00FF`, and
    // every 0x6x/0x7x/0xAx row whose b1=FF reads AH=00).
    term_case(16'h0030, 8'hFF, "W0030");  term_case(16'h0032, 8'hFF, "W0032");
    term_case(16'h0034, 8'hFF, "AUDIT2 W0034");  term_case(16'h0036, 8'hFF, "AUDIT2 W0036");
    term_case(16'h0040, 8'hFF, "W0040");  term_case(16'h0042, 8'hFF, "W0042");
    term_case(16'h0044, 8'hFF, "AUDIT2 W0044");  term_case(16'h0046, 8'hFF, "AUDIT2 W0046");
    term_case(16'h007C, 8'hFF, "W007C");
    term_case(16'h0026, 8'h00, "AUDIT2 W0026");
    term_case(16'h0060, 8'h00, "W0060");  term_case(16'h0062, 8'h00, "W0060 d (0x62)");
    term_case(16'h0064, 8'h00, "W0064");  term_case(16'h0068, 8'h00, "W0068");
    term_case(16'h006A, 8'h00, "W006A");  term_case(16'h006C, 8'h00, "W006C");
    term_case(16'h0070, 8'h00, "P0070");  term_case(16'h0072, 8'h00, "AUDIT2 W0072");
    term_case(16'h0074, 8'h00, "AUDIT2 W0074");  term_case(16'h0076, 8'h00, "AUDIT2 W0076");
    term_case(16'h007A, 8'h00, "W007A");
    term_case(16'h00A0, 8'h00, "W00A0");  term_case(16'h00A2, 8'h00, "AUDIT2 W00A2");
    term_case(16'h00A4, 8'h00, "W00A4");  term_case(16'h00A6, 8'h00, "W00A6");
    term_case(16'h00A8, 8'h00, "W00A8");  term_case(16'h00AC, 8'h00, "W00AC");
    split_case(16'h0090, "W0090");  split_case(16'h00F0, "W00F0");  split_case(16'h00F2, "W00F2");
    split_case(16'h00F6, "W00F6");  split_case(16'h00D0, "W00D0");  split_case(16'h0188, "W0188");
    split_case(16'h018A, "W018A");  split_case(16'h0024, "AUDIT2 W0024");
    split_case(16'hA460, "WA460");
    // Kit 14 WS0020 (docs/probes/KIT14-XE10-WIO.TXT:27 `X WIO WS0020 af21=00 af23=00 b20_23=FF05EF05 w20=05FF
    // w22=05EF d20=05EF05FF`): with the DMA bank latches 0x21 and 0x23 at 05, 0x20 and 0x22 split.
    write_byte(16'h0021, 8'h05);
    write_byte(16'h0023, 8'h05);
    split_case(16'h0020, "K14 WS0020 w20");  split_case(16'h0022, "K14 WS0020 w22");
    // Bit 11 alone or with bit 10 lifts the 0x00 term: docs/probes/KIT14-XE10-WIO.TXT:31 `X WIO W0860 b0=FF b1=FF
    // w=FFFF d=FFFFFFFF` docs/probes/KIT14-XE10-WIO.TXT:35 `X WIO W0C60 b0=FF b1=FF w=FFFF d=FFFFFFFF`
    split_case(16'h0860, "K14 W0860");  split_case(16'h0870, "K14 W0870");  split_case(16'h0C60, "K14 W0C60");
    begin : ws20dword
      reg [7:0] g0, g1, g2, g3;
      read_raw(16'h0020, g0); read_raw(16'h0021, g1); read_raw(16'h0022, g2); read_raw(16'h0023, g3);
      chk(g1 == 8'h05 && g3 == 8'h05, "0x21 / 0x23 do not read back the 05 written to them");
      read_dword(16'h0020, {g3, g2, g1, g0});
    end
    $display("  word terms: %0d terminated rows tell a split apart here, %0d split rows tell a term apart",
             term_disc, split_disc);

    n0 = dev_rd_n;
    read_byte(16'h0071, 8'hC3);
    read_byte(16'h0041, 8'hC3);
    chk(dev_rd_n == n0 + 2 && dev_rd_log[n0] == 16'h0071 && dev_rd_log[n0 + 1] == 16'h0041,
        "a byte read at 0x71 / 0x41 was not fetched");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_IOBUS_WORD_TERM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_IOBUS_WORD_TERM: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_IOBUS_WORD_TERM: TIMEOUT");
  end

endmodule
