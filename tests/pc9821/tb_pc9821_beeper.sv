`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BEEPER: The machine's own power-on beep is audible, and each half of it is the machine's: the TONE is the PIT's CHANNEL-1 mode-3 square wave, programmed exactly as the firmware's own beep routine programs it (BANK4@0x4B2B: control 0x76 = channel 1, LSB then MSB, mode 3, then divisor 0x04CD = 1229 low and high) and measuring 2.4576 MHz divided by the divisor = 2000 Hz, and the GATE is system port C bit 3 used as a MUTE, so the 8255 bit-set/reset form on 0x37 with 0x06 makes it audible and 0x07 silences it, a whole-register write on 0x35 does the same, and the sound stops the moment the bit is set even though the counter is still running; and programming the PIT's channel 2 (the RS-232C clock) leaves channel 1's tone unmoved; the PIT is driven directly (the 0x3FDF/0x3FDB port decode is not exercised) and the speaker is this bench's one-gate copy of pc9821_system's `~beep_mute & pit_out1`, so the system-level routing is not what this bench proves. And the 0x871E software-DIP BEEPER VOLUME (bits [3:2]) actually scales the speaker amplitude: writing each code through the real I/O path yields a 0/1024/2048/3072 peak-to-peak ladder through pc9821_audio_mix's own amplitude stage at the OSD Beeper level's 0 dB, the tone's two halves symmetric about zero and the gated-off beeper at exactly zero, so the tone starts and stops with no DC step (NP2kai sound/beepg.c:105 `samp = (bp->cnt & 0x8000)?1:-1;`, and nothing added while the gate is off, :123) - linear in the code with 0 = EXACT mute (NP2kai io/dipsw.c:44-57 sets BEEP_VOL from (value>>2)&3, sound/beepg.c:113-114 scales `samp *= vol`, sound/beepg.c:166 goes silent at 0), the unit pinned so code 2 - NP2kai's default 'Mid' (pccore.c:867) - is the historical 2,048 peak-to-peak, and the exported beep_vol port carries exactly the written bits, reads code 3 at power-up (the measured 0x871E image 0x3E, (0x3E >> 2) & 3 = 3) and follows the SELECTED bank's 0x871E bits - 0x871E is bank A's sdip[3] with 0x8F1F bit 6 clear and bank B's sdip[15] with it set, so a bank-select write alone moves the volume and the two banks hold independent images, where a single mirror loaded only on the 0x871E write would answer bank A's code for both. FAIL-FIRST: the beeper that swung between 0 and vol * 1024 (its gated-off level the tone's low half) read a high half of 1024 and a low half of 0 at code 1.
//
// WHERE THE EXPECTATIONS COME FROM:
//   * The GATE POLARITY is NP2kai's board model: sound/beepc.c:170
//     `buz = (sysport.c & 8)?0:1;`, so bit 3 SET means MUTED. The firmware uses it the same way
//     round: the ITF clears bit 3 before stage 0x1F and sets it again afterwards
//     (BANK4@0x37F `out 0x37,0x06`, BANK4@0x3CB `out 0x37,0x07`) [from-a-dump].
//   * The RESET VALUE is the machine's measured 0xB8 (probes/VRAM.TXT), whose bit 3 is set: the
//     beeper powers up muted.

module tb_pc9821_beeper;
  reg clk = 0;
  always #10 clk = ~clk;

  // ==== STIMULUS ====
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
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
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
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  wire        beep_mute;
  wire [1:0]  beep_vol;

  reg        pit_sel  = 0;
  reg  [1:0] pit_addr = 0;
  reg        pit_wr   = 0, pit_rd = 0;
  reg  [7:0] pit_din  = 0;
  wire [7:0] pit_dout;
  wire       pit_out0, pit_out1, pit_out2;

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) iobus (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  pc9821_pit #(.SYS_CLOCK_HZ(50_000_000)) pit (
      .clk(clk), .rst_n(~reset), .cs(pit_sel), .addr(pit_addr),
      .wr(pit_wr), .rd(pit_rd), .din(pit_din), .dout(pit_dout),
      .out0(pit_out0), .out1(pit_out1), .out2(pit_out2)
  );

  wire speaker = ~beep_mute & pit_out1;

  wire [19:0] mix_dry_l, mix_dry_r;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        mix_valid;
  /* verilator lint_on UNUSEDSIGNAL */
  pc9821_audio_mix u_mix (
      .clk_sys(clk), .clk_audio(clk),
      .out_level(2'd0),
      .snd86_level(5'd31), .beep_level(5'd31), .vol_cd_l(5'd0), .vol_cd_r(5'd0),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31),
      .vol_spk(2'd3), .vol_en_cd(2'b11),
      .sample_86_l(20'd0), .sample_86_r(20'd0), .vol_mt32(5'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0), .cdda_l(20'd0), .cdda_r(20'd0),
      .beep_on(~beep_mute), .speaker(speaker), .beep_vol(beep_vol),
      .mix_dry_l(mix_dry_l), .mix_dry_r(mix_dry_r), .valid(mix_valid)
  );
  wire signed [19:0] spk_out = $signed(mix_dry_l);

  integer errors = 0;
  integer i;
  integer c;

  localparam real CLK_HZ   = 50_000_000.0;
  localparam real PIT_HZ   = 2_457_600.0;
  localparam real CYCLES_PER_TICK = CLK_HZ / PIT_HZ;

  task automatic fail(input [8*100-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic write_byte(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    integer guard;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      guard = 0;
      while (!cpu_ready && guard < 4096) begin @(negedge clk); guard = guard + 1; end
      if (guard >= 4096) fail("the system port never went ready for a write");
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  task automatic expect_read(input [15:0] portnum, input [7:0] expected,
                             input [8*60-1:0] what);
    reg [1:0] lane;
    integer guard;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      guard = 0;
      while (!cpu_ready && guard < 4096) begin @(negedge clk); guard = guard + 1; end
      if (guard >= 4096) fail("the system port never went ready for a read");
      #1;
      if (cpu_dout[{lane, 3'b000} +: 8] !== expected) begin
        $display("FAIL %0s: read %04x got %02x want %02x",
                 what, portnum, cpu_dout[{lane, 3'b000} +: 8], expected);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic pit_write(input [1:0] regsel, input [7:0] data);
    begin
      @(negedge clk);
      pit_sel = 1; pit_addr = regsel; pit_din = data; pit_wr = 1;
      @(negedge clk);
      pit_wr = 0; pit_sel = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  // The firmware's own sequence: control 0x76 (bits 7:6 = 01 -> CHANNEL 1, LSB then
  // MSB, mode 3, binary), divisor low, divisor high. BANK4@0x4B2B.
  task automatic program_tone(input [15:0] divisor);
    begin
      pit_write(2'b11, 8'h76);
      pit_write(2'b01, divisor[7:0]);
      pit_write(2'b01, divisor[15:8]);
      repeat (8) @(negedge clk);
    end
  endtask

  task automatic program_ch2(input [15:0] divisor);
    begin
      pit_write(2'b11, 8'hB6);
      pit_write(2'b10, divisor[7:0]);
      pit_write(2'b10, divisor[15:8]);
      repeat (8) @(negedge clk);
    end
  endtask

  task automatic measure_tone_cycles(output real cycles);
    integer t0, t1;
    begin
      @(posedge pit_out1);
      t0 = $time;
      for (i = 0; i < 4; i = i + 1) @(posedge pit_out1);
      t1 = $time;
      cycles = (t1 - t0) / (4.0 * 20.0);
    end
  endtask

  task automatic measure_out2_cycles(output real cycles);
    integer t0, t1;
    begin
      @(posedge pit_out2);
      t0 = $time;
      for (i = 0; i < 4; i = i + 1) @(posedge pit_out2);
      t1 = $time;
      cycles = (t1 - t0) / (4.0 * 20.0);
    end
  endtask

  task automatic expect_tone(input [15:0] divisor, input [8*40-1:0] what);
    real measured, expected, err_pct;
    begin
      program_tone(divisor);
      measure_tone_cycles(measured);
      expected = divisor * CYCLES_PER_TICK;
      err_pct  = 100.0 * (measured - expected) / expected;
      if (err_pct < 0.0) err_pct = -err_pct;
      $display("  %0s: divisor %0d -> %0.1f cycles, expected %0.1f (%.2f%% off)",
               what, divisor, measured, expected, err_pct);
      if (err_pct > 2.0)
        fail("tone period does not follow the divisor the firmware programs");
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ---- 1. POWER-ON IS SILENT, for two independent reasons ----
    // The port resets to the machine's measured 0xB8, whose bit 3 is set...
    expect_read(16'h0035, 8'hB8, "system port C reset value");
    if (beep_mute !== 1'b1) begin
      $display("FAIL: power-on port C must mute the beeper (bit 3 set in 0xB8)");
      errors = errors + 1;
    end
    if (pit_out1 !== 1'b0) begin
      $display("FAIL: an unprogrammed channel 1 must not produce a tone");
      errors = errors + 1;
    end
    if (speaker !== 1'b0) begin
      $display("FAIL: the beeper must be silent at power-on");
      errors = errors + 1;
    end
    // ...and the beeper VOLUME powers up at code 3: the measured 0x871E power-up image is
    // 0x3E (pc9821_iobus_harness sdip_powerup(3), the machine's bank-A image 7C 02 76 3E ...), and
    // NP2kai io/dipsw.c:44-57 takes BEEP_VOL as (value >> 2) & 3 = 3. Read before any write.
    if (beep_vol !== 2'd3) begin
      $display("FAIL: beep_vol at power-up is %0d, want 3 (0x871E image 0x3E)", beep_vol);
      errors = errors + 1;
    end

    write_byte(16'h0037, 8'h06);
    if (beep_mute !== 1'b0) begin
      $display("FAIL: 0x37 = 0x06 must CLEAR bit 3 (bit 0 of the BSR byte is 0)");
      errors = errors + 1;
    end
    if (speaker !== 1'b0) begin
      $display("FAIL: unmuted with no tone programmed must still be silent");
      errors = errors + 1;
    end

    program_tone(16'h04CD);
    repeat (64) @(posedge clk);
    if (speaker !== 1'b1) begin
      $display("FAIL: unmuted with channel 1 running must be audible");
      errors = errors + 1;
    end
    expect_tone(16'h04CD, "tone A (1229 -> 2000 Hz)");
    expect_tone(16'h03E6, "tone B (998 -> 2462 Hz, the 8 MHz strap divisor)");

    begin
      real ch1_cycles, ch2_cycles;
      program_tone(16'h04CD);
      measure_tone_cycles(ch1_cycles);
      program_ch2(16'h0010);
      measure_out2_cycles(ch2_cycles);
      measure_tone_cycles(ch1_cycles);
      $display("  ch1 beeper %0.1f cycles; ch2 (RS-232C) output %0.1f cycles",
               ch1_cycles, ch2_cycles);
      if (ch2_cycles > 400.0) begin
        $display("FAIL: channel 2 with divisor 16 must be ~325 cycles, got %0.1f",
                 ch2_cycles);
        errors = errors + 1;
      end
      if (ch1_cycles < 20000.0) begin
        $display("FAIL: the beeper must stay on channel 1's period, got %0.1f", ch1_cycles);
        errors = errors + 1;
      end
      if (speaker !== 1'b1) begin
        $display("FAIL: programming channel 2 must not disturb the channel-1 beeper");
        errors = errors + 1;
      end
    end

    write_byte(16'h0037, 8'h07);
    if (beep_mute !== 1'b1) begin
      $display("FAIL: 0x37 = 0x07 must SET bit 3 (bit 0 of the BSR byte is 1)");
      errors = errors + 1;
    end
    repeat (256) @(posedge clk);
    if (speaker !== 1'b0) begin
      $display("FAIL: a muted beeper must be silent even with the counter running");
      errors = errors + 1;
    end
    write_byte(16'h0037, 8'h06);
    repeat (64) @(posedge clk);
    if (speaker !== 1'b1) begin
      $display("FAIL: unmuting must restore the tone that was already running");
      errors = errors + 1;
    end

    write_byte(16'h0035, 8'hB0);
    expect_read(16'h0035, 8'hB0, "0x35 whole-register write");
    if (beep_mute !== 1'b0) begin
      $display("FAIL: 0x35 = 0xB0 must clear the mute bit");
      errors = errors + 1;
    end
    write_byte(16'h0035, 8'hB8);
    expect_read(16'h0035, 8'hB8, "0x35 whole-register write back");
    if (beep_mute !== 1'b1) begin
      $display("FAIL: 0x35 = 0xB8 must set the mute bit");
      errors = errors + 1;
    end

    write_byte(16'h0035, 8'h00);
    write_byte(16'h0037, 8'h02);
    if (beep_mute !== 1'b0)
      fail("0x37 = 0x02 touched the beeper's bit; the BSR index is not decoded");
    write_byte(16'h0037, 8'h03);
    if (beep_mute !== 1'b0)
      fail("0x37 = 0x03 touched the beeper's bit; the BSR index is not decoded");
    expect_read(16'h0035, 8'h02, "bit 1 set through the BSR");

    // NP2kai models a 2-bit beeper volume in software-DIP port 0x871E bits [3:2]:
    // a write sets it from (value >> 2) & 3 (io/dipsw.c:44-57) and the port reads
    // it back (io/dipsw.c:97-103). The LAW is amplitude linear in the code with
    // 0 = EXACT mute: sound/beepg.c:166 gates the generator on beepcfg.vol,
    // and the PC-98 default generator (mode 1, sound/beepc.c:75 `g_beep.mode =
    // 1`) scales `samp *= vol; samp <<= (10-2)` (sound/beepg.c:113-114), i.e. a
    // 1024*vol peak ladder; the oneshot path is the same linear law
    // (sound/beepg.c:57 `0x5000 * beepcfg.vol`); NP2kai's default "Mid" is code 2
    // (pccore.c:867, sound/beepc.c:38 `beepcfg.vol = 2`). The ABSOLUTE beeper level stays
    // AUDIO_AUDIT AU-4 (capture-pending on the real Xe10); only the register's scaling and its
    // mute are asserted here. Writes first open the machine's DIP write gate (0x8F1F bit 7) and
    // select bank A (bit 6 clear), then write the measured 0x871E power-up image's other bits
    // with each code in bits [3:2].
    write_byte(16'h8F1F, 8'h80);
    for (c = 0; c < 4; c = c + 1) begin
      reg signed [19:0] hi, lo;
      write_byte(16'h871E, 8'h32 | (c << 2));
      // the exported register must carry EXACTLY the bits the port reads back
      // (NP2kai io/dipsw.c:44-57 takes (value >> 2) & 3 on the write).
      if (beep_vol !== c[1:0]) begin
        $display("FAIL: 0x871E bits [3:2] written %0d, beep_vol output is %0d", c, beep_vol);
        errors = errors + 1;
      end
      repeat (64) @(posedge clk);       // the volume crosses to CLK_AUDIO (pc9821_audio_mix level_cdc)
      wait (speaker === 1'b1);
      repeat (30) @(posedge clk);       // settle 3 10-cycle mixer frames
      hi = spk_out;
      if (mix_dry_l !== mix_dry_r) begin
        $display("FAIL: beeper L/R mismatch on high half (%0d vs %0d)", $signed(mix_dry_l), $signed(mix_dry_r));
        errors = errors + 1;
      end
      wait (speaker === 1'b0);
      repeat (30) @(posedge clk);
      lo = spk_out;
      if (mix_dry_l !== mix_dry_r) begin
        $display("FAIL: beeper L/R mismatch on low half (%0d vs %0d)", $signed(mix_dry_l), $signed(mix_dry_r));
        errors = errors + 1;
      end
      $display("  beeper volume code %0d -> high %0d, low %0d (want a %0d peak-to-peak about zero)",
               c, hi, lo, c * 1024);
      if (hi - lo !== 20'(c * 1024) || hi + lo !== 20'sd0) begin
        $display("FAIL: 0x871E bits [3:2] = %0d must swing the beeper %0d peak-to-peak symmetrically about zero, got %0d..%0d",
                 c, c * 1024, lo, hi);
        errors = errors + 1;
      end
    end
    // The gate closed is zero, not the low half of the tone: NP2kai adds nothing while the
    // beeper is off (sound/beepg.c:103-123, `pcm += 2 * r;` when !lastenable).
    write_byte(16'h871E, 8'h3E);
    write_byte(16'h0037, 8'h07);
    repeat (64) @(posedge clk);
    if (spk_out !== 20'sd0)
      fail("the gated-off beeper must sit at exactly zero (no DC step when it starts to sound)");
    write_byte(16'h0037, 8'h06);
    // And code 0 is a TRUE mute even with the gate open and the tone running:
    // NP2kai generates exactly nothing at vol 0 (sound/beepg.c:166).
    write_byte(16'h871E, 8'h32);
    wait (speaker === 1'b1);
    repeat (30) @(posedge clk);
    if (spk_out !== 20'sd0)
      fail("beeper volume 0 must be an exact mute, not an attenuated leak");
    wait (speaker === 1'b0);
    repeat (30) @(posedge clk);
    if (spk_out !== 20'sd0)
      fail("beeper volume 0 must be an exact mute on the tone's low half too");

    write_byte(16'h8F1F, 8'hC0);
    if (beep_vol !== 2'd0)
      fail("bank B's 0x871E power-up image 0x80 is code 0, but beep_vol does not follow the bank select");
    write_byte(16'h871E, 8'h3C);
    if (beep_vol !== 2'd3)
      fail("bank B's 0x871E = 0x3C must read back as code 3 on beep_vol");
    write_byte(16'h8F1F, 8'h80);
    if (beep_vol !== 2'd0)
      fail("bank A's 0x871E still holds code 0; beep_vol must not carry bank B's");
    write_byte(16'h8F1F, 8'hC0);
    if (beep_vol !== 2'd3)
      fail("bank B's 0x871E = 0x3C must survive a trip through bank A");
    write_byte(16'h8F1F, 8'h80);

    reset = 1;
    repeat (4) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    if (beep_mute !== 1'b1)
      fail("the mute bit must return to its reset value");
    if (speaker !== 1'b0)
      fail("the beeper must be silent after a reset");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_BEEPER: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_BEEPER: %0d failure(s)", errors);
    end
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_BEEPER: timed out with no verdict");
  end

endmodule
