`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA:
// The PC-9801-86's own port behaviour through the real I/O bus: the games' SOUND_O/SOUND_I/WAITREADY sequence, SSG register 7 reading back what was written, register 0x0E answering the joystick, the 0xFF chip ID, and 0x188's BUSY bit clearing within a bounded number of accesses -- which is the property the games' WAITREADY loop hangs on. It also pins the 0xA460 extension gate on 0x18C/0x18E. It asserts the chip's OWN audio output three ways: a programmed SSG tone moves snd_l, a keyed FM channel SWINGS BOTH WAYS (so a slowly drifting, block-0 channel - a silent FM that still moves the output - is a failure), and a triggered ADPCM-A rhythm instrument plays a supplied ROM image. It keys the FM a second time with the key-on first and a register write immediately behind it, and requires the board's timer IRQ line to rise, because a driver clocks the FM from that interrupt. It also keys a channel written through the extended port pair, which is the only path to FM channels 4-6. The FM register bank is written through the vendored core's sample-rate operator scan and was silent under the same back-to-back register writes the SSG tolerates. It also reads the RIGHT channel and the 0xB4 pan bits: with 0xA460 bit 0 clear a 0xB4 write is dropped, so a left-only pan written then leaves the both-sides pan written before it (docs/probes/RHYEN-XE10.TXT e_cw), and with the extension open 0xC0 sounds on both, 0x80 on the left only and 0x40 on the right only, the muted side never crossing +-2048. It does not cover ADPCM-B.

module tb_pc9821_opna;
  localparam integer FM_SETTLE    = 300_000;
  localparam integer FM_MIN_SWING = 2048;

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
  pc9821_iobus #(.SYS_CLOCK_HZ(100_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire [7:0] opna_io_dout;
  wire       opna_rd_wait, opna_irq;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout : 8'hFF;
  assign device_rd_wait = opna_rd_wait;

  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) sound (
    .clk(clk), .reset(reset),
    .io_addr(device_io_addr),
    .io_wr(device_io_wr && opna_cs),
    .io_rd(device_io_rd && opna_cs),
    .io_din(device_io_din),
    .io_dout(opna_io_dout),
    .io_rd_wait(opna_rd_wait),
    .extend(sound_extend),
    .joystick(joystick),
    .snd_l(opna_snd_l), .snd_r(opna_snd_r),
    .irq(opna_irq),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr),
    .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;

  task automatic fail(input [8*90-1:0] message);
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

  task automatic read_byte(input [15:0] portnum, input [7:0] expected,
                           input [8*60-1:0] what);
    reg [7:0] got;
    begin
      read_raw(portnum, got);
      if (got !== expected) begin
        $display("FAIL %0s: read %04x got=%02x expected=%02x",
                 what, portnum, got, expected);
        errors = errors + 1;
      end
    end
  endtask

  // The games' own sequence (rec98 libs/master.lib/soundio.asm:52-56,
  // js_sense.asm:56-69): write the register index to 0x188, the data to 0x18A.
  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      write_byte(16'h0188, reg_index);
      write_byte(16'h018A, data);
    end
  endtask

  // Extended bank: jt12_mmr.v:558 `up_ch <= {part, selected_register[1:0]};` (chip address high bit = channel high bit).
  task automatic sound_x(input [7:0] reg_index, input [7:0] data);
    begin
      write_byte(16'h018C, reg_index);
      write_byte(16'h018E, data);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0]  v;
  reg [7:0]  readback;
  reg        ready;
  integer    n;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    repeat (2000) @(posedge clk);

    read_raw(16'h0188, v);
    if (v[7] !== 1'b0)
      fail("0x188 BUSY set with no access in flight");

    // SSG reg 7 fresh reads 00: docs/probes/OPNA.TXT CHIPID; NP2kai sound/opna.c:137 resets to 0xbf.
    write_byte(16'h0188, 8'h07);
    read_byte(16'h018A, 8'h00, "SSG reg 7 fresh");
    sound_o(8'h07, 8'h5A);
    read_byte(16'h018A, 8'h5A, "SSG reg 7 read-back");
    read_raw(16'h018A, readback);
    sound_o(8'h07, (readback & 8'h3F) | 8'h80);
    read_byte(16'h018A, (readback & 8'h3F) | 8'h80, "SSG reg 7 RMW");

    // Register 0x0E: NP2kai cbus/board86.c:55-62; fmboard_getjoy (sound/fmboard.c) reads the pad only with reg 0x0F bit 6 clear.
    sound_o(8'h0F, 8'h80);
    write_byte(16'h0188, 8'h0E);
    read_byte(16'h018A, 8'hFF, "joystick at register 0x0E");
    joystick = 6'b111110;
    read_byte(16'h018A, 8'hFE, "the game port's up switch at register 0x0E");
    joystick = 6'b101111;
    read_byte(16'h018A, 8'hEF, "the game port's button 1 at register 0x0E");
    joystick = 6'b111111;
    read_byte(16'h018A, 8'hFF, "the release at register 0x0E");

    write_byte(16'h018A, 8'h80);
    ready = 1'b0;
    for (n = 0; n < 512 && !ready; n = n + 1) begin
      read_raw(16'h0188, v);
      if (v[7] === 1'b0) ready = 1'b1;
    end
    if (!ready)
      fail("0x188 BUSY did not clear within 512 reads (WAITREADY would hang)");

    // ---- 5. the -86 chip ID ---------------------------------------------
    // NP2kai cbus/board86.c:73-76: register 0xFF reads back 1.
    write_byte(16'h0188, 8'hFF);
    read_byte(16'h018A, 8'h01, "register 0xFF chip ID");

    // ---- 6. the 0xA460 extension gate on 0x18C/0x18E --------------------
    // Before the gate, the extension bank is absent (NP2kai returns 0xFF).
    read_byte(16'h018C, 8'hFF, "0x18C closed");
    read_byte(16'h018E, 8'hFF, "0x18E closed");
    if (sound_extend !== 1'b0)
      fail("the extension enable was already set before any 0xA460 write");
    // The ITF writes 0xA460 = 0x73 on this machine's 86 path (BANK4@0x2A5E);
    // bit 0 alone is the extension enable (np2kai cbus/pcm86io.c:45-51).
    write_byte(16'h0A460, 8'h73);
    if (sound_extend !== 1'b1)
      fail("0xA460 bit 0 did not set the extension enable");
    ready = 1'b0;
    for (n = 0; n < 512 && !ready; n = n + 1) begin
      read_raw(16'h018C, v);
      if ((v !== 8'hFF) && (v[7] === 1'b0)) ready = 1'b1;
    end
    if (!ready)
      fail("0x18C never answered as the extended status register");
    write_byte(16'h018C, 8'h08);
    write_byte(16'h018E, 8'h00);
    ready = 1'b0;
    for (n = 0; n < 512 && !ready; n = n + 1) begin
      read_raw(16'h018C, v);
      if ((v !== 8'hFF) && (v[7] === 1'b0)) ready = 1'b1;
    end
    if (!ready)
      fail("0x18C busy never cleared after an extended write");

    if (last_unmapped_port == 16'h0188 || last_unmapped_port == 16'h018A ||
        last_unmapped_port == 16'h018C || last_unmapped_port == 16'h018E ||
        last_unmapped_port == 16'h0A460)
      fail("a decoded sound port is still the last unmapped port");

    if (opna_irq !== 1'b0)
      fail("the OPNA raised IRQ with both timers masked at reset");

    begin
      integer lo, hi;
      sound_o(8'h00, 8'h00);
      sound_o(8'h01, 8'h01);
      sound_o(8'h07, 8'h3E);
      sound_o(8'h08, 8'h0F);
      lo = 0; hi = 0;
      for (n = 0; n < 300_000; n = n + 1) begin
        @(posedge clk);
        if (opna_snd_l > hi) hi = opna_snd_l;
        if (opna_snd_l < lo) lo = opna_snd_l;
      end
      if (hi === 0 && lo === 0)
        fail("the OPNA's audio output never moved: a programmed SSG tone stays silent");
      $display("  OPNA snd_l swing: %0d .. %0d", lo, hi);
    end

    // ONGCHK.COM (ReC98 libs/kaja/ongchk.com, 86 branch 0x1c8-0x222) is the detection probe run below.
    begin
      reg [7:0] d460, d18a, d18c, d18e;
      read_raw(16'h0A460, d460);
      if (d460 === 8'hFF)
        fail("the 86 probe's first read (0xA460) is open bus: no board is seen");
      write_byte(16'h0A460, d460 & 8'hFC);
      write_byte(16'h0188, 8'hFF);
      read_raw(16'h018A, d18a);
      if (d18a !== 8'h01)
        fail("the 86 probe read register 0xFF as not-1: the chip ID is wrong");
      read_raw(16'h018C, d18c);
      read_raw(16'h018E, d18e);
      if ((d18c & d18e) !== 8'hFF)
        fail("the 86 probe's closed-extension reads (0x18C/0x18E) did not both answer 0xFF");
      $display("  86 detection probe: 0xA460=%02x 0x18A=%02x 0x18C=%02x 0x18E=%02x -> board seen",
               d460, d18a, d18c, d18e);
    end

    // jt12_reg.v/jt12_csr.v operator scan holds FM register writes until their slot.
    begin
      integer fm_lo, fm_hi;
      sound_o(8'h08, 8'h00);
      sound_o(8'h28, 8'h00);
      sound_o(8'h30, 8'h01);
      sound_o(8'h40, 8'h00);
      sound_o(8'h50, 8'h1F);
      sound_o(8'h60, 8'h00);
      sound_o(8'h70, 8'h00);
      sound_o(8'h80, 8'h0F);
      sound_o(8'h90, 8'h00);
      sound_o(8'hB0, 8'h07);
      sound_o(8'hB4, 8'hC0);
      sound_o(8'hA4, 8'h22);
      sound_o(8'hA0, 8'h69);
      sound_o(8'h28, 8'hF0);
      fm_lo = 0; fm_hi = 0;
      for (n = 0; n < 600_000; n = n + 1) begin
        @(posedge clk);
        if (opna_snd_l > fm_hi) fm_hi = opna_snd_l;
        if (opna_snd_l < fm_lo) fm_lo = opna_snd_l;
      end
      $display("  OPNA FM snd_l swing: %0d .. %0d", fm_lo, fm_hi);
      if (fm_hi === 0 && fm_lo === 0)
        fail("the six FM channels stay silent: a keyed FM channel emits nothing");
      if (fm_lo >= 0)
        fail("the keyed FM channel never swings negative: it is drifting, not sounding");
      // One TL=0 carrier is +-4096 in this junction's units: qemu fmopn.c:3023-3025.
      if (fm_hi < FM_MIN_SWING || fm_lo > -FM_MIN_SWING)
        fail("the keyed FM channel never swings past +-2048: what moves is a tail, not the FM");

    // Pan bits: NP2kai sound/opngenc.c:607-608, :218-225; a 0xB4 write with 0xA460 bit 0 clear is dropped (docs/probes/RHYEN-XE10.TXT e_cw).
      begin : pan
        integer l_lo, l_hi, r_lo, r_hi, k;
        integer pan_val [0:3];
        pan_val[0] = 8'h1C0; pan_val[1] = 8'hC0; pan_val[2] = 8'h80; pan_val[3] = 8'h40;
        for (k = 0; k < 4; k = k + 1) begin
          if (k == 0) sound_o(8'hB4, 8'h80);
          else begin
            if (k == 1) write_byte(16'h0A460, 8'h73);
            sound_o(8'hB4, pan_val[k][7:0]);
          end
          repeat (20_000) @(posedge clk);
          l_lo = 0; l_hi = 0; r_lo = 0; r_hi = 0;
          for (n = 0; n < 300_000; n = n + 1) begin
            @(posedge clk);
            if (opna_snd_l > l_hi) l_hi = opna_snd_l;
            if (opna_snd_l < l_lo) l_lo = opna_snd_l;
            if (opna_snd_r > r_hi) r_hi = opna_snd_r;
            if (opna_snd_r < r_lo) r_lo = opna_snd_r;
          end
          $display("  OPNA FM pan %02x, extension %0s: snd_l %0d .. %0d, snd_r %0d .. %0d",
                   (k == 0) ? 8'h80 : pan_val[k][7:0], (k == 0) ? "closed (dropped)" : "open",
                   l_lo, l_hi, r_lo, r_hi);
          if (pan_val[k][7] && (l_hi < FM_MIN_SWING || l_lo > -FM_MIN_SWING))
            begin $display("FAIL: pan %02x: the left channel does not carry the note (+-2048)", (k == 0) ? 8'h80 : pan_val[k][7:0]); errors = errors + 1; end
          if (pan_val[k][6] && (r_hi < FM_MIN_SWING || r_lo > -FM_MIN_SWING))
            begin $display("FAIL: pan %02x: the right channel does not carry the note (+-2048)", (k == 0) ? 8'h80 : pan_val[k][7:0]); errors = errors + 1; end
          if (!pan_val[k][7] && (l_hi >= FM_MIN_SWING || l_lo <= -FM_MIN_SWING))
            begin $display("FAIL: pan %02x: the note leaks onto the muted left channel", (k == 0) ? 8'h80 : pan_val[k][7:0]); errors = errors + 1; end
          if (!pan_val[k][6] && (r_hi >= FM_MIN_SWING || r_lo <= -FM_MIN_SWING))
            begin $display("FAIL: pan %02x: the note leaks onto the muted right channel", (k == 0) ? 8'h80 : pan_val[k][7:0]); errors = errors + 1; end
        end
        sound_o(8'hB4, 8'hC0);
        write_byte(16'h0A460, 8'h70);
      end

      // up_keyon: jt12_mmr.v:359-360 (`up_keyon <= 1;`); jt12_kon.v:70-78 (`always @(posedge clk) if( clk_en ) begin`).
      sound_o(8'h28, 8'h00);
      repeat (4000) @(posedge clk);
      sound_o(8'h28, 8'hF0);
      sound_o(8'hA4, 8'h22);
      sound_o(8'hA0, 8'h69);
      fm_lo = 0; fm_hi = 0;
      for (n = 0; n < 600_000; n = n + 1) begin
        @(posedge clk);
        if (n >= FM_SETTLE && opna_snd_l > fm_hi) fm_hi = opna_snd_l;
        if (n >= FM_SETTLE && opna_snd_l < fm_lo) fm_lo = opna_snd_l;
      end
      $display("  OPNA key-on+write snd_l swing: %0d .. %0d", fm_lo, fm_hi);
      if (fm_hi === 0 && fm_lo === 0)
        fail("a key-on immediately followed by a write stayed silent: the key-on was dropped");
      if (fm_lo >= 0)
        fail("the key-on immediately followed by a write did not sound: drifting, not a tone");
      if (fm_hi < FM_MIN_SWING || fm_lo > -FM_MIN_SWING)
        fail("key-on+write: no +-2048 swing after the old note's release (key-on dropped)");

      // Extended pair: jt12_mmr.v:558 (`up_ch <= {part, selected_register[1:0]};`), :359 (`!addr[1]`).
      write_byte(16'h0A460, 8'h73);
      sound_o(8'h28, 8'h00);
      repeat (4000) @(posedge clk);
      sound_x(8'h30, 8'h01);
      sound_x(8'h40, 8'h00);
      sound_x(8'h50, 8'h1F);
      sound_x(8'h60, 8'h00);
      sound_x(8'h70, 8'h00);
      sound_x(8'h80, 8'h0F);
      sound_x(8'h90, 8'h00);
      sound_x(8'hB0, 8'h07);
      sound_x(8'hB4, 8'hC0);
      sound_x(8'hA4, 8'h22);
      sound_x(8'hA0, 8'h69);
      // 0x29 bit 7 (SCH) lets a key name channels 4-6 (YM2608-LLE fmopna_impl.c:940-944;
      // docs/probes/RHYEN-XE10.TXT f_on); PMD writes 0x29 = 83 at start-up (PMD.COM 4.3e),
      // whose bits 1:0 keep the timer IRQs open (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT tagate GATE).
      sound_o(8'h29, 8'h83);
      sound_o(8'h28, 8'hF4);
      fm_lo = 0; fm_hi = 0;
      for (n = 0; n < 600_000; n = n + 1) begin
        @(posedge clk);
        if (n >= FM_SETTLE && opna_snd_l > fm_hi) fm_hi = opna_snd_l;
        if (n >= FM_SETTLE && opna_snd_l < fm_lo) fm_lo = opna_snd_l;
      end
      $display("  OPNA ext-bank FM (ch4) snd_l swing: %0d .. %0d", fm_lo, fm_hi);
      if (fm_hi === 0 && fm_lo === 0)
        fail("the extended-bank FM channels stay silent: channels 4-6 reach the chip only at 0x18C/0x18E");
      if (fm_lo >= 0)
        fail("the extended-bank FM channel did not sound: drifting, not a tone");
      if (fm_hi < FM_MIN_SWING || fm_lo > -FM_MIN_SWING)
        fail("ext-bank FM ch4: no +-2048 swing after channel 1's release");
    end

    // ADPCM-A registers: NP2kai sound/opna.c writeRegister 0x10-0x1D -> rhythm_setreg.
    begin
      integer rh_lo, rh_hi;
      for (n = 0; n < 4096; n = n + 1) begin
        @(negedge clk);
        rhythm_we = 1'b1;
        rhythm_waddr = n[11:0];
        rhythm_wdata = 16'h5555;
      end
      @(negedge clk);
      rhythm_we = 1'b0;
      sound_o(8'h28, 8'h00);
      sound_o(8'h28, 8'h04);
      repeat (FM_SETTLE) @(posedge clk);
      sound_o(8'h11, 8'h3F);
      sound_o(8'h18, 8'hDF);
      sound_o(8'h10, 8'h01);
      rh_lo = 0; rh_hi = 0;
      for (n = 0; n < 600_000; n = n + 1) begin
        @(posedge clk);
        if (opna_snd_l > rh_hi) rh_hi = opna_snd_l;
        if (opna_snd_l < rh_lo) rh_lo = opna_snd_l;
      end
      $display("  OPNA rhythm snd_l swing: %0d .. %0d", rh_lo, rh_hi);
      if (rh_hi === 0 && rh_lo === 0)
        fail("the rhythm channel stays silent: a triggered ADPCM-A instrument emits nothing");
      if (rh_hi < FM_MIN_SWING && rh_lo > -FM_MIN_SWING)
        fail("the rhythm channel never moved past +-2048: what moved is a tail, not the drum");
    end

    // Timer interrupt: rec98 PMD documentation, AH=13h Timer B user interrupt.
    begin
      reg [7:0] st_t;
      sound_o(8'h27, 8'h30);
      sound_o(8'h26, 8'hFF);
      sound_o(8'h27, 8'h0A);
      n = 0;
      while (!opna_irq && n < 400_000) begin
        @(posedge clk); n = n + 1;
      end
      if (!opna_irq)
        fail("the OPNA timer IRQ (IRQ5) never rose: a driver clocks the FM from this line");
      else
        $display("  OPNA timer IRQ rose after %0d clk", n);
      read_raw(16'h0188, st_t);
      if (st_t[1] !== 1'b1)
        fail("Timer B's overflow flag is not in the 0x188 status read");
      sound_o(8'h27, 8'h30);
      repeat (60) @(posedge clk);
      if (opna_irq !== 1'b0)
        fail("the OPNA timer IRQ stayed up after its flag was cleared");
    end

  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_OPNA: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA: FAIL (%0d errors)", errors);
  end

  initial begin
    #60_000_000;
    $fatal(1, "TB_PC9821_OPNA: TIMEOUT");
  end

endmodule
