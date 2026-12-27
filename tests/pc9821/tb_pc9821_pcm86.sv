`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9801-86's 86-PCM block through the real I/O bus: 0xA460 answering the board sound ID 0x40 with the extension latch in bit 0, bit 1 stored and read back (docs/probes/XAUD-XE10-A460.TXT A460W rb=42,43,40), and the ID nibble read-only, 0xA468 reading back what was written and 0xA46A multiplexed between the IRQ threshold and the DAC control, the DAC control taking every value written (a low nibble of F included) and reading back (v | 80) & F7 as the Xe10 does (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB), the reset values 0x08 and 0x30 (read 08 and B0, docs/probes/XUNI-XE10-BOOTC.TXT), a DAC-control write while playing not taken at all, mute bit, format and bits 2:1 alike (docs/probes/XUNI-XE10-PSTOP.TXT PDCMU rb=B0; docs/probes/LNX-XE10-SND-PCMUND-decode.txt) and taken while stopped, 0xA466 full/empty/phase status whose full bit only a real 32 KiB buffer can set (and that reads 1 at exactly 32768 bytes, a byte past full counting on with bit 5 set in its place, docs/probes/XAUTO2-XE10-PCMOVF.TXT LAT/DEEP) and whose empty bit clears at the first whole sample word, the 2nd byte in every 16-bit format and the 1st in every 8-bit one (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF), the drain stopping while playback is disabled and then consuming one sample frame per sample period at the selected rate, the 16-bit big-endian (mono and the reset format's stereo, left word first) and 8-bit left-justified sample decode as the exact DAC word, the 0xA466 attenuation nibble presented on snd_att for a select-101 write (bit 4 ignored, the DAC word unchanged by it) with a 0xA466 write whose top bits are not 101 ignored, and the buffer-low interrupt at 0xA468 bit 4 as a LATCH, gated by the IRQ enable (bit 5), that sets while playing when the draining count passes threshold-1 (not at the threshold itself) and that a bit-4-clear write clears even with the buffer still below the threshold (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX L c0=A0, THR). It does NOT cover DMA, which neither reference models, and it does not assert the analogue output.

module tb_pc9821_pcm86;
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
  reg  [7:0] device_io_dout;
  reg        device_rd_wait;
  wire [3:0] top_bank;
  wire ide_rom_enable, bios_ram_gate, sound_extend;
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

  wire [7:0] pcm_io_dout;
  wire       pcm_irq;
  wire signed [15:0] pcm_snd_l, pcm_snd_r;
  wire        [3:0]  pcm_att;
  wire [15:0] count;

  always @* begin
    device_io_dout = pcm_cs ? pcm_io_dout : 8'hFF;
    device_rd_wait = 1'b0;
  end

wire        sdram_valid, sdram_ready, sdram_write, sdram_resp_valid;
wire [31:0] sdram_addr, sdram_din, sdram_dout;
wire  [3:0] sdram_be;
wire  [7:0] sdram_burstcount;
pcm86_sdram_model u_sdram (
  .clk(clk), .reset(reset),
  .valid(sdram_valid), .ready(sdram_ready), .write(sdram_write),
  .addr(sdram_addr), .din(sdram_din), .dout(sdram_dout),
  .resp_valid(sdram_resp_valid), .be(sdram_be)
);

pc9821_pcm86 #(.SYS_CLOCK_HZ(100_000_000)) pcm86 (
    .clk(clk), .reset(reset),
    .io_addr(device_io_addr),
    .io_wr(device_io_wr && pcm_cs),
    .io_rd(device_io_rd && pcm_cs),
    .io_din(device_io_din),
    .io_dout(pcm_io_dout),
    .io_rd_wait(),
    .snd_l(pcm_snd_l), .snd_r(pcm_snd_r), .snd_att(pcm_att),
    .irq(pcm_irq),
    .dbg_count(count),
    .buf_base(32'd0),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  integer errors = 0;
  integer cyc    = 0;
  always @(posedge clk) cyc = cyc + 1;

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
      // a settled read: 0xA466 bits 7:5 lag a 0xA46C write on the Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT LAT `st=00 80`)
      if (portnum == 16'h0A466) repeat (200) @(negedge clk);   // 2 us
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

  task automatic fill(input integer nbytes, input [7:0] first);
    integer k;
    begin
      for (k = 0; k < nbytes; k = k + 1)
        write_byte(16'h0A46C, first + k[7:0]);
    end
  endtask

  // The DAC word is the decoded sample; the 0xA466 attenuation is applied past it, at the board's
  // join (tb_pc9821_snd86_att_law).
  function automatic signed [15:0] dac_scale(input signed [15:0] sample);
    dac_scale = sample;
  endfunction

  // ==== CHECKS ====
  reg [7:0]  v;
  reg [7:0]  rb;
  integer    n, t0, t1, period;
  integer    k;
  reg        seen;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (50) @(posedge clk);

    // 0x40 is the board ID both references give: NP2kai pcm86io_setopt default DIP (cbus/pcm86io.c), qemu-pc98 PC98_OPNA_SOUND_ID (hw/audio/pc98-opna.c). Bit 0: the ITF's write of 0x73 at BANK4@0x2A5E.
    read_byte(16'h0A460, 8'h40, "0xA460 sound ID at reset");
    write_byte(16'h0A460, 8'h73);
    if (sound_extend !== 1'b1)
      fail("0xA460 bit 0 did not set the extension enable");
    read_byte(16'h0A460, 8'h43, "0xA460 after the ITF write-back");   // bits 1:0 stored (docs/probes/XAUD-XE10-A460.TXT A460W rb=42,43,40)

    // The Xe10 reads 08 and B0 cold (docs/probes/XUNI-XE10-BOOTC.TXT a468=08 a46a=B0).
    read_byte(16'h0A468, 8'h08, "0xA468 reset");
    read_byte(16'h0A46A, 8'hB0, "0xA46A reset dactrl");
    read_raw(16'h0A466, v);
    if ((v & 8'hFE) !== 8'h40)
      fail("0xA466 reset status is not the empty bit alone");

    // ---- 3. 0xA46A: threshold vs DAC control, and the Xe10's read-back ---
    // 0xA468 bit 5 chooses which register 0xA46A is (pcm86_oa46a). With it set
    // the port writes (val + 1) << 7 and 0xA46A keeps reading the DAC control.
    write_byte(16'h0A468, 8'h20);
    write_byte(16'h0A46A, 8'h07);
    read_byte(16'h0A46A, 8'hB0, "0xA46A reads dactrl after a threshold write");
    // With bit 5 clear the port is the DAC control register: every value is taken, a
    // low nibble of F included, and reads back (v | 80) & F7
    // (docs/probes/XAUTO2-XE10-PCMK.TXT DACRB, v=00/40/80/C0 rows of 64).
    write_byte(16'h0A468, 8'h00);
    for (k = 0; k < 256; k = k + 1) begin
      write_byte(16'h0A46A, k[7:0]);
      read_raw(16'h0A46A, v);
      if (v !== ((k[7:0] | 8'h80) & 8'hF7)) begin
        $display("FAIL 0xA46A DACRB: wrote %02x read %02x, the Xe10's %02x", k[7:0], v, (k[7:0] | 8'h80) & 8'hF7);
        errors = errors + 1;
      end
    end
    write_byte(16'h0A46A, 8'h6F);
    read_byte(16'h0A46A, 8'hE7, "0xA46A takes 0x6F (DACRB)");
    if (pcm86.fmt_sel !== 3'd6)
      fail("a 0xA46A write of 0x6F did not select format 6");
    // While playing, the mute bit of a DAC-control write is not taken (docs/probes/XUNI-XE10-PSTOP.TXT
    // PDCMU: 0xA46A <- 31 with 0xA468 bit 7 set reads back B0); stopped, it is.
    write_byte(16'h0A46A, 8'h30);
    write_byte(16'h0A468, 8'h80);
    write_byte(16'h0A46A, 8'h31);
    read_byte(16'h0A46A, 8'hB0, "0xA46A <- 31 while playing: the mute bit is not taken (PSTOP PDCMU rb=B0)");
    // Nor is any other bit: the Xe10 reads back the playing value, and plays on unchanged, after A0, 90, F0
    // and B6 over B0, and after B0 over A0 (docs/probes/LNX-XE10-SND-PCMUND-decode.txt U_B0_A0 .. U_A0_B0
    // a46a_readback, each phase's tone); a write while stopped is taken (STOPPED_B0_A0 a46a_readback=A0).
    write_byte(16'h0A46A, 8'hA0);
    read_byte(16'h0A46A, 8'hB0, "0xA46A <- A0 while playing is not taken (PCMUND U_B0_A0)");
    write_byte(16'h0A46A, 8'h90);
    read_byte(16'h0A46A, 8'hB0, "0xA46A <- 90 while playing is not taken (PCMUND U_B0_90)");
    write_byte(16'h0A46A, 8'hF0);
    read_byte(16'h0A46A, 8'hB0, "0xA46A <- F0 while playing is not taken (PCMUND U_B0_F0)");
    if (pcm86.fmt_sel !== 3'd3)
      fail("a 0xA46A write while playing changed the playing format (PCMUND: 16-bit stereo plays on)");
    write_byte(16'h0A46A, 8'hB6);
    read_byte(16'h0A46A, 8'hB0, "0xA46A <- B6 while playing is not taken (PCMUND U_B0_B6)");
    write_byte(16'h0A468, 8'h00);
    write_byte(16'h0A46A, 8'hA0);
    write_byte(16'h0A468, 8'h80);
    write_byte(16'h0A46A, 8'hB0);
    read_byte(16'h0A46A, 8'hA0, "0xA46A <- B0 while playing A0 is not taken (PCMUND U_A0_B0)");
    write_byte(16'h0A468, 8'h00);
    write_byte(16'h0A46A, 8'h31);
    read_byte(16'h0A46A, 8'hB1, "0xA46A <- 31 while stopped is taken");
    // The empty flag counts sample words, not frames: stopped and reset, 0xA466 bit 6 clears at the 2nd byte in
    // the 16-bit formats (bits 6:4 = 0-3) and at the 1st in the 8-bit ones (4-7), stereo or not
    // (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF a46a=00..F0 first_not_empty_n, 3 trials each).
    for (k = 0; k < 16; k = k + 1) begin
      write_byte(16'h0A468, 8'h08);
      write_byte(16'h0A468, 8'h00);
      write_byte(16'h0A46A, {k[3:0], 4'h0});
      write_byte(16'h0A46C, 8'h00);
      read_raw(16'h0A466, v);
      if (v[6] !== (k[2] ? 1'b0 : 1'b1)) begin
        $display("FAIL FILLF 0xA46A=%02x: after 1 byte 0xA466 bit 6 = %0d, the Xe10's %0d", {k[3:0], 4'h0},
                 v[6], k[2] ? 0 : 1);
        errors = errors + 1;
      end
      write_byte(16'h0A46C, 8'h00);
      read_raw(16'h0A466, v);
      if (v[6] !== 1'b0) begin
        $display("FAIL FILLF 0xA46A=%02x: after 2 bytes 0xA466 bit 6 = 1, the Xe10's 0", {k[3:0], 4'h0});
        errors = errors + 1;
      end
    end
    write_byte(16'h0A468, 8'h08);
    write_byte(16'h0A468, 8'h00);
    write_byte(16'h0A46A, 8'h60);
    read_byte(16'h0A46A, 8'hE0, "0xA46A dactrl read-back");

    fill(4, 8'h7F);
    if (count !== 16'd4) begin
      $display("FAIL: count after four writes is %0d, expected 4", count);
      errors = errors + 1;
    end
    read_raw(16'h0A466, v);
    if ((v & 8'hC0) !== 8'h00)
      fail("0xA466 reports full/empty with four bytes buffered");
    for (n = 0; n < 4000; n = n + 1) @(posedge clk);
    if (count !== 16'd4)
      fail("the buffer drained with 0xA468 bit 7 clear");

    // ---- 5. the volume, and the sample decode --------------------------
    // 0xA466 is the attenuation when (val & 0xE0) == 0xA0 (NP2kai pcm86_oa466), bits 3:0.
    write_byte(16'h0A466, 8'hA0);
    write_byte(16'h0A468, 8'h80);
    seen = 1'b0;
    for (n = 0; n < 20000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd3) begin t0 = cyc; seen = 1'b1; end
    end
    if (!seen) fail("the drain never consumed the first sample");
    else begin
      if (pcm_snd_l !== dac_scale(16'sh7F00)) begin
        $display("FAIL: left channel is %04x, expected %04x",
                 pcm_snd_l, dac_scale(16'sh7F00));
        errors = errors + 1;
      end
      if (pcm_snd_r !== 16'sd0)
        fail("the right channel is not silent in 8-bit-left mode");
    end

    seen = 1'b0;
    for (n = 0; n < 20000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd2) begin t1 = cyc; seen = 1'b1; end
    end
    if (!seen) fail("the drain did not consume a second sample");
    else begin
      period = t1 - t0;
      if (period < 2250 || period > 2290) begin
        $display("FAIL: sample period is %0d clk, expected ~2268", period);
        errors = errors + 1;
      end
    end
    // Drain the rest and check the empty bit, which is NP2kai's
    // virbuf <= stepmask widening: fewer bytes than one sample frame.
    seen = 1'b0;
    for (n = 0; n < 40000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd0) seen = 1'b1;
    end
    if (!seen) fail("the buffer never emptied");
    read_raw(16'h0A466, v);
    if ((v & 8'hC0) !== 8'h40)
      fail("0xA466 does not report empty with an empty buffer");

    // 16-bit samples are signed, high byte first: NP2kai PCM86GET16, qemu opna_pcm_pop_16.
    write_byte(16'h0A468, 8'h08);
    write_byte(16'h0A46A, 8'h70);
    write_byte(16'h0A468, 8'h88);
    write_byte(16'h0A46C, 8'h40);
    write_byte(16'h0A46C, 8'hC0);
    seen = 1'b0;
    for (n = 0; n < 20000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd0) seen = 1'b1;
    end
    if (!seen) fail("the 8-bit stereo pair never drained");
    else begin
      if (pcm_snd_l !== dac_scale(16'sh4000)) begin
        $display("FAIL: 8-bit stereo left is %04x, expected %04x",
                 pcm_snd_l, dac_scale(16'sh4000));
        errors = errors + 1;
      end
      if (pcm_snd_r !== dac_scale(16'shC000)) begin
        $display("FAIL: 8-bit stereo right is %04x, expected %04x",
                 pcm_snd_r, dac_scale(16'shC000));
        errors = errors + 1;
      end
    end
    write_byte(16'h0A468, 8'h08);
    write_byte(16'h0A46A, 8'h20);
    write_byte(16'h0A468, 8'h88);
    if (count !== 16'd0)
      fail("the buffer is not empty before the 16-bit frame");
    write_byte(16'h0A46C, 8'h12);
    write_byte(16'h0A46C, 8'h34);
    seen = 1'b0;
    for (n = 0; n < 20000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd0) seen = 1'b1;
    end
    if (!seen) fail("the 16-bit frame never drained");
    else if (pcm_snd_l !== dac_scale(16'sh1234)) begin
      $display("FAIL: 16-bit left is %04x, expected %04x (byte order)",
               pcm_snd_l, dac_scale(16'sh1234));
      errors = errors + 1;
    end
    // The attenuation nibble: NP2kai pcm86io.c:50-53 (only when (val & 0xE0) == 0xA0); bit 4 has no
    // effect on the Xe10 (docs/probes/PCMVOL-steps-XE10.txt, B0/B8).
    begin : vol_law
      integer vi, want, got;
      reg [7:0] vw [0:4];
      reg [3:0] vv [0:4];
      vw[0] = 8'hAE; vv[0] = 4'hE;
      vw[1] = 8'hA8; vv[1] = 4'h8;
      vw[2] = 8'h8F; vv[2] = 4'h8;
      vw[3] = 8'hC1; vv[3] = 4'h8;
      vw[4] = 8'hB3; vv[4] = 4'h3;
      for (vi = 0; vi < 5; vi = vi + 1) begin
        write_byte(16'h0A466, vw[vi]);
        write_byte(16'h0A46C, 8'h40);
        write_byte(16'h0A46C, 8'h00);
        seen = 1'b0;
        for (n = 0; n < 20000 && !seen; n = n + 1) begin
          @(posedge clk);
          if (count == 16'd0) seen = 1'b1;
        end
        repeat (4) @(posedge clk);
        want = 16384;
        got  = pcm_snd_l;
        if (!seen) fail("a volume-law frame never drained");
        else if (got != want || pcm_att !== vv[vi]) begin
          $display("FAIL: 0xA466 <- %02x: a 0x4000 frame came out at %0d attenuation %x, expected %0d attenuation %x",
                   vw[vi], got, pcm_att, want, vv[vi]);
          errors = errors + 1;
        end
      end
      write_byte(16'h0A466, 8'hA0);
    end
    // 16-bit stereo: left word then right word, each high byte first: NP2kai pcm86stereo16 (sound/pcm86g.c:127-133).
    write_byte(16'h0A468, 8'h08);
    write_byte(16'h0A46A, 8'h30);
    write_byte(16'h0A468, 8'h88);
    if (count !== 16'd0)
      fail("the buffer is not empty before the 16-bit stereo frame");
    write_byte(16'h0A46C, 8'h12);
    write_byte(16'h0A46C, 8'h34);
    write_byte(16'h0A46C, 8'hAB);
    write_byte(16'h0A46C, 8'hCD);
    seen = 1'b0;
    for (n = 0; n < 20000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'd0) seen = 1'b1;
    end
    if (!seen) fail("the 16-bit stereo frame never drained");
    else begin
      if (pcm_snd_l !== dac_scale(16'sh1234)) begin
        $display("FAIL: 16-bit stereo left is %04x, expected %04x",
                 pcm_snd_l, dac_scale(16'sh1234));
        errors = errors + 1;
      end
      if (pcm_snd_r !== dac_scale(16'shABCD)) begin
        $display("FAIL: 16-bit stereo right is %04x, expected %04x",
                 pcm_snd_r, dac_scale(16'shABCD));
        errors = errors + 1;
      end
    end
    write_byte(16'h0A468, 8'h08);
    write_byte(16'h0A46A, 8'h60);

    write_byte(16'h0A468, 8'h00);
    write_byte(16'h0A46C, 8'h11);
    write_byte(16'h0A46C, 8'h22);
    if (count !== 16'd2)
      fail("two bytes written with playback off did not leave the count at 2");
    write_byte(16'h0A468, 8'h08);
    if (count !== 16'd0)
      fail("the 0xA468 bit-3 buffer reset did not empty the count");
    write_byte(16'h0A468, 8'h00);
    fill(16'h8000, 8'h00);
    if (count !== 16'h8000) begin
      $display("FAIL: after 0x8000 writes the count is %04x (the buffer is not 32 KiB)",
               count);
      errors = errors + 1;
    end
    read_raw(16'h0A466, v);
    if ((v & 8'hC0) !== 8'h80)
      fail("0xA466 does not report full with 0x8000 bytes buffered");
    // XAUTO2-XE10-PCMOVF.TXT DEEP: 32768 + d bytes held; LAT n=32769/32770: 0xA466 = 20.
    fill(4, 8'hA5);
    if (count !== 16'h8004)
      fail("four writes past full did not leave the count at 0x8004");
    read_raw(16'h0A466, v);
    if ((v & 8'hE0) !== 8'h20)
      fail("0xA466 past full is not bit 5 alone");

    write_byte(16'h0A468, 8'h20);
    write_byte(16'h0A46A, 8'hFF);
    write_byte(16'h0A468, 8'hA0);
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("the interrupt rose before the threshold was crossed");
    if (pcm_irq !== 1'b0)
      fail("the interrupt line is high before the threshold was crossed");
    for (k = 0; k < 2; k = k + 1) begin
      seen = 1'b0;
      for (n = 0; n < 20000 && !seen; n = n + 1) begin
        @(posedge clk);
        if (count == 16'h8000 - 1 - k) seen = 1'b1;
      end
      if (!seen) fail("the drain stopped while draining a full buffer");
    end
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("the interrupt rose two sample frames after the threshold test began");
    seen = 1'b0;
    for (n = 0; n < 40000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'h7FFC) seen = 1'b1;
    end
    if (!seen) fail("the buffer never reached the 0x7FFC threshold");
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("0xA468 bit 4 set at the threshold count itself, not at threshold-1");
    seen = 1'b0;
    for (n = 0; n < 40000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count == 16'h7FFB) seen = 1'b1;
    end
    if (!seen) fail("the buffer never crossed the 0x7FFC threshold");
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b1)
      fail("0xA468 bit 4 does not report the interrupt at the threshold");
    if (pcm_irq !== 1'b1)
      fail("the interrupt line is low with the interrupt pending");
    // XAUTO2-XE10-PCMOVF.TXT IRQX L: c0=A0 c100=A0 c1ms=A0 after the clear, below the threshold.
    write_byte(16'h0A468, 8'hA0);
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("0xA468 bit 4 re-asserted on a clear while the buffer is below threshold");
    if (pcm_irq !== 1'b0)
      fail("the interrupt line stayed high on a clear while the buffer is below threshold");

    // NP2kai pcm86gen_intrq returns FALSE when !(fifo & 0x20) (pcm86c.c:472).
    write_byte(16'h0A468, 8'h90);
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("0xA468 bit 4 read 1 with the IRQ enable (bit 5) clear");
    if (pcm_irq !== 1'b0)
      fail("the irq wire stayed high with the IRQ enable (bit 5) clear");

    write_byte(16'h0A468, 8'h28);
    fill(16'h8000, 8'h00);
    write_byte(16'h0A468, 8'h20);
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("0xA468 bit 4 did not stay clear when cleared above the threshold");
    if (pcm_irq !== 1'b0)
      fail("the interrupt line stayed high after a clear above the threshold");

    write_byte(16'h0A468, 8'h28);
    write_byte(16'h0A46A, 8'h01);
    write_byte(16'h0A468, 8'h08);
    fill(16'h0140, 8'h20);
    if (count !== 16'h0140)
      fail("the second fill did not land in the buffer");
    write_byte(16'h0A468, 8'h20);
    write_byte(16'h0A468, 8'hA0);
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b0)
      fail("the interrupt rose above the programmed threshold");
    seen = 1'b0;
    for (n = 0; n < 300000 && !seen; n = n + 1) begin
      @(posedge clk);
      if (count <= 16'h00FF) seen = 1'b1;
    end
    if (!seen) fail("the second fill never drained to its threshold");
    read_raw(16'h0A468, rb);
    if (rb[4] !== 1'b1)
      fail("the threshold interrupt did not fire at the programmed value");

    if (last_unmapped_port == 16'h0A460 ||
        last_unmapped_port == 16'h0A462 ||
        last_unmapped_port == 16'h0A464 ||
        last_unmapped_port == 16'h0A466 ||
        last_unmapped_port == 16'h0A468 ||
        last_unmapped_port == 16'h0A46A ||
        last_unmapped_port == 16'h0A46C ||
        last_unmapped_port == 16'h0A46E)
      fail("a decoded PCM port is still the last unmapped port");

    // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_PCM86: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86: FAIL (%0d errors)", errors);
  end

  initial begin
    #120_000_000;
    $fatal(1, "TB_PC9821_PCM86: TIMEOUT");
  end

endmodule

module pcm86_sdram_model (
  input  wire        clk, reset,
  input  wire        valid,
  output reg         ready,
  input  wire        write,
  input  wire [31:0] addr,
  input  wire [31:0] din,
  output reg  [31:0] dout,
  output reg         resp_valid,
  input  wire  [3:0] be
);
  reg [7:0]  mem [0:32767];
  reg [1:0]  st;
  reg [31:0] lat_addr;
  reg        lat_wr;
  integer    i;
  wire [14:0] wbase = {lat_addr[14:2], 2'b00};
  always @(posedge clk) begin
    ready      <= 1'b0;
    resp_valid <= 1'b0;
    if (reset) begin
      st <= 2'd0;
      for (i = 0; i < 32768; i = i + 1) mem[i] <= 8'h00;
    end else case (st)
      2'd0: if (valid) begin
              ready    <= 1'b1;
              lat_addr <= addr;
              lat_wr   <= write;
              st       <= 2'd1;
            end
      2'd1: begin
              if (lat_wr) begin
                if (be[0]) mem[wbase]     <= din[7:0];
                if (be[1]) mem[wbase + 1] <= din[15:8];
                if (be[2]) mem[wbase + 2] <= din[23:16];
                if (be[3]) mem[wbase + 3] <= din[31:24];
                st <= 2'd0;
              end else begin
                dout <= {mem[wbase + 3], mem[wbase + 2], mem[wbase + 1], mem[wbase]};
                st   <= 2'd2;
              end
            end
      default: begin
              resp_valid <= 1'b1;
              st         <= 2'd0;
            end
    endcase
  end
endmodule
