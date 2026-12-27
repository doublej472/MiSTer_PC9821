`timescale 1ns/1ps

// tb_pc9821_snd86_script - the snd86 tool's scripts run against the core's PC-9801-86.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_SCRIPT: tools/xe10/snd86/snd86.c, the tool that runs the sound-board scripts on the reference Xe10, runs unchanged against the core's PC-9801-86 (pc9821_iobus's 0xA460 and ARTIC, pc9821_opna, pc9821_pcm86 and the line out as pc9821_system and z486_mister.sv wire it), its clock taken from the YM2608's 7.9872 MHz enable: the self-test script reads the Xe10's as-found a460=40 a468=08 a46a=B0 (docs/probes/XUNI-XE10-BOOTC.TXT:26) and SSG register 7 = 00, the chip ID 01 at register FF and 0xA460 = 41 after a bit-0 write (docs/probes/OPNA.TXT:15-21), and the marker's 7276 frames at 22050 Hz (NP2kai sound/pcm86c.c pcm86rate8[2] = 176400 = 8 x 22050) drain in 329977 us +- 1500 by the tool's clock with every byte prefilled; the line-out WAV holds one 48 kHz frame per 512 CLK_AUDIO cycles and the marker reaches it. With +SCRIPT=<file> it runs any snd86 script (tools/xe10/snd86/snd86core.py), whose results are core runs, never evidence about the hardware.
//
// ==== DUT ====
// pc9821_iobus (the CPU side: one tool IN/OUT is one guest I/O access; OSD CPU IO port timing Xe10 unless +XE10IO=0),
// pc9821_opna (rhythm ROM from +RHYTHM=<hex>, 4096 little-endian words of the pack's 0x49000 region), pc9821_pcm86
// on a 32 KiB buffer model, pc9821_pcm86_dac, pc9821_snd86_analog, sample_86_cdc, pc9821_audio_mix (OSD defaults:
// Output level 0 dB, Board level 0 dB) and pc9821_audio_out. Nothing else answers a port: 0x0A (the slave 8259's
// mask) reads FF, every IRQ masked.
//
// ==== STIMULUS ====
// tests/pc9821/tb_pc9821_snd86_script.cpp runs snd86 as a coroutine: each port access and clock read is a request
// this bench performs. A clock read costs 8 YM2608 enables (1.0 us) of guest time; nothing else the tool does costs
// time but its port accesses.
//
// ==== CHECKS ====
// The self-test's log lines against the values above, rc=0, and the WAV's frame count and marker level.
//
// ==== VERDICT ====
// TB_PC9821_SND86_SCRIPT: PASS
module tb_pc9821_snd86_script;
  localparam integer SYS_CLOCK_HZ = 50_000_000;

  import "DPI-C" function int  snd86_sim_start(input string args, input string log_path);
  import "DPI-C" function void snd86_sim_next(input longint ans, output int kind, output int port, output int val);
  import "DPI-C" function int  snd86_wav_open(input string path);
  import "DPI-C" function void snd86_wav_put(input int l, input int r);
  import "DPI-C" function void snd86_wav_close();

  reg clk = 0;
  always #10 clk = ~clk;
  // CLK_AUDIO, 24.576 MHz
  reg clk_audio = 0;
  always #20.345 clk_audio = ~clk_audio;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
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

  wire device_rd_hold;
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
  reg  io_timing_xe10 = 1'b1;
  wire sound_spb = 1'b0;
  pc9821_iobus #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .SDIP_WRITES_ENABLED(1)) iobus (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1), .*);

  // ==== THE -86 (pc9821_system.sv) ====
  wire [7:0] opna_io_dout, pcm86_io_dout;
  wire       opna_rd_wait, opna_rd_hold, opna_wr_wait, pcm86_wr_wait, opna_irq, pcm86_irq;
  assign device_io_dout = opna_cs ? opna_io_dout : pcm_cs ? pcm86_io_dout : 8'hFF;
  assign device_rd_wait = opna_rd_wait;
  assign device_rd_hold = opna_cs && opna_rd_hold;
  assign device_wr_wait = (opna_cs && opna_wr_wait) || pcm86_wr_wait;

  wire               opna_cen;
  wire signed [19:0] opna_snd_l, opna_snd_r;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) sound (
      .clk(clk), .reset(reset || soft_reboot), .cen_out(opna_cen),
      .io_addr(device_io_addr),
      .io_wr(device_io_wr && opna_cs),
      .io_rd(device_io_rd && opna_cs),
      .io_din(device_io_din),
      .io_dout(opna_io_dout),
      .io_rd_wait(opna_rd_wait),
      .io_rd_hold(opna_rd_hold),
      .io_wr_wait(opna_wr_wait),
      .extend(sound_extend),
      .spb(1'b0),
      .ram_addr(), .ram_oe(), .ram_wr(), .ram_wdata(), .ram_rdata(8'h00), .ram_rdy(1'b0),
      .ram_wr_room(1'b1), .ram_s_cur(), .ram_s_nxt(), .ram_ready_next(1'b0), .ram_ready_start(1'b0),
      .joystick(joystick),
      .snd_l(opna_snd_l), .snd_r(opna_snd_r),
      .irq(opna_irq),
      .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata));

  wire        sd_valid, sd_ready, sd_write, sd_resp_valid;
  wire [31:0] sd_addr, sd_din, sd_dout;
  wire  [3:0] sd_be;
  wire  [7:0] sd_burstcount;
  tb_snd86_script_buf u_buf (
      .clk(clk), .reset(reset),
      .valid(sd_valid), .ready(sd_ready), .write(sd_write),
      .addr(sd_addr), .din(sd_din), .dout(sd_dout),
      .resp_valid(sd_resp_valid), .be(sd_be));

  wire signed [15:0] pcm86_snd_l, pcm86_snd_r;
  wire        [3:0]  pcm86_snd_att, pcm86_snd_att_opna;
  wire        [14:0] pcm86_snd_phase;
  pc9821_pcm86 #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) pcm86 (
      .clk(clk), .reset(reset || soft_reboot),
      .io_addr(device_io_addr),
      .io_wr(device_io_wr && pcm_cs),
      .io_rd(device_io_rd && pcm_cs),
      .io_din(device_io_din),
      .io_dout(pcm86_io_dout),
      .io_rd_wait(),
      .io_wr_wait(pcm86_wr_wait),
      .snd_l(pcm86_snd_l), .snd_r(pcm86_snd_r), .snd_att(pcm86_snd_att),
      .snd_att_opna(pcm86_snd_att_opna), .snd_phase(pcm86_snd_phase),
      .irq(pcm86_irq),
      .dbg_count(),
      .buf_base(32'd0),
      .sdram_valid(sd_valid), .sdram_ready(sd_ready), .sdram_write(sd_write),
      .sdram_addr(sd_addr), .sdram_din(sd_din), .sdram_dout(sd_dout),
      .sdram_resp_valid(sd_resp_valid), .sdram_be(sd_be),
      .sdram_burstcount(sd_burstcount));
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== THE LINE OUT (pc9821_system.sv, z486_mister.sv) ====
  wire signed [17:0] dac_a_l, dac_a_r, dac_b_l, dac_b_r;
  pc9821_pcm86_dac u_pcm86_dac (
      .clk(clk), .x_l(pcm86_snd_l), .x_r(pcm86_snd_r), .phase(pcm86_snd_phase[14:12]),
      .a_l(dac_a_l), .a_r(dac_a_r), .b_l(dac_b_l), .b_r(dac_b_r));
  wire signed [19:0] sample_86_l, sample_86_r;
  pc9821_snd86_analog u_snd86_analog (
      .clk(clk), .cen(opna_cen),
      .pcm_a_l(dac_a_l), .pcm_a_r(dac_a_r), .pcm_b_l(dac_b_l), .pcm_b_r(dac_b_r),
      .pcm_phase(pcm86_snd_phase[11:0]),
      .opna_l(opna_snd_l), .opna_r(opna_snd_r), .opna_att(pcm86_snd_att_opna), .pcm_att(pcm86_snd_att),
      .out_l(sample_86_l), .out_r(sample_86_r));
  wire [19:0] h86_l, h86_r;
  pc9821_sample_cdc #(.DATA_WIDTH(40)) sample_86_cdc (
      .clk_in(clk), .clk_out(clk_audio), .data_in({sample_86_l, sample_86_r}), .data_out({h86_l, h86_r}));
  reg  [1:0] out_level = 2'd0;
  reg  [4:0] snd86_level = 5'd31;
  wire [19:0] mix_l, mix_r;
  wire        mix_valid;
  pc9821_audio_mix u_audio_mix (
      .clk_sys(clk), .clk_audio(clk_audio),
      .out_level(out_level), .snd86_level(snd86_level), .beep_level(5'd31),
      .vol_cd_l(5'd0), .vol_cd_r(5'd0), .vol_mt32(5'd0),
      .vol_voice_l(5'd31), .vol_voice_r(5'd31), .vol_spk(2'd3), .vol_en_cd(2'b00),
      .sample_86_l(h86_l), .sample_86_r(h86_r),
      .cdda_l(20'd0), .cdda_r(20'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0),
      .beep_on(1'b0), .speaker(1'b0), .beep_vol(beep_vol),
      .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_valid));
  wire signed [15:0] out_l, out_r;
  pc9821_audio_out u_audio_out (
      .clk(clk_audio), .valid(mix_valid), .in_l(mix_l), .in_r(mix_r), .out_l(out_l), .out_r(out_r));

  // ==== THE WAV: one frame per 512 CLK_AUDIO cycles (48 kHz) ====
  reg     wav_on = 1'b0;
  integer acnt = 0;
  integer wav_frames = 0;
  integer peak = 0;
  always @(posedge clk_audio) begin
    acnt <= (acnt == 511) ? 0 : acnt + 1;
    if (acnt == 0 && wav_on) begin
      snd86_wav_put(int'(out_l), int'(out_r));
      wav_frames = wav_frames + 1;
      if (out_l > peak) peak = out_l;
      if (-out_l > peak) peak = -out_l;
    end
  end

  // ==== THE TOOL'S CLOCK: the YM2608's 7.9872 MHz enables (ns = n * 10^9 / 7987200 = n * 78125 / 624) ====
  longint cen_n = 0;
  always @(posedge clk) if (opna_cen) cen_n <= cen_n + 1;
  function automatic longint now_ns();
    now_ns = cen_n * 78125 / 624;
  endfunction

  // ==== ONE GUEST I/O ACCESS (as tb_pc9821_opna_busy) ====
  task automatic io_read(input [15:0] port, input integer width, output [15:0] data);
    reg [1:0] lane;
    begin
      lane = port[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, port[15:2], 2'b00};
      cpu_be = (width == 2 ? 4'b0011 : 4'b0001) << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = (width == 2) ? cpu_dout[{lane, 3'b000} +: 16] : {8'h00, cpu_dout[{lane, 3'b000} +: 8]};
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (iobus.state != 0) @(negedge clk);
    end
  endtask

  task automatic io_write(input [15:0] port, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = port[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, port[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (iobus.state != 0) @(negedge clk);
    end
  endtask

  integer errors = 0;
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  // ==== THE RUN ====
  string  script, log_path, wav_path, rom_path, args;
  integer first_touch, min_att, tail_ms, xe10io, i;
  reg [15:0] rom [0:4095];
  longint ans;
  int     kind, port, val, rc;
  reg [15:0] rd;
  bit     selftest;

  task automatic write_selftest(input string path);
    integer fd;
    begin
      fd = $fopen(path, "w");
      $fwrite(fd, "title the bench's self-test\nmarkcfg 6 -18\nout 0xA460 0x01\nin 0xA460\nopnr 0xFF\n");
      $fwrite(fd, "mark 5\nnote case 5 SELF\ndelay 2000\n");
      $fclose(fd);
    end
  endtask

  task automatic check_selftest(input string path);
    integer fd, n, ln, v1, v2, v3, v4, v5, v6, got_found, got_in, got_id, got_mark, got_end;
    string line, s1, s2, s3;
    begin
      got_found = 0; got_in = 0; got_id = 0; got_mark = 0; got_end = 0;
      fd = $fopen(path, "r");
      if (fd == 0) fail("no log");
      while (fd != 0 && !$feof(fd)) begin
        line = "";
        n = $fgets(line, fd);
        if (n <= 0) continue;
        $write("  %s", line);
        if ($sscanf(line, "H found imr_s=%h a460=%h a466=%h a468=%h a46a=%h st188=%h ssg=%s",
                    v1, v2, v3, v4, v5, v6, s1) == 7) begin
          got_found = 1;
          if (v2 != 'h40 || v4 != 'h08 || v5 != 'hB0)
            fail($sformatf("as found a460=%02X a468=%02X a46a=%02X, the Xe10's 40 08 B0", v2, v4, v5));
          if (s1.substr(14, 15) != "00") fail($sformatf("SSG register 7 as found %s, the Xe10's 00", s1.substr(14, 15)));
        end else if ($sscanf(line, "L %d %d %s %s %s =%h", ln, v1, s1, s2, s3, v2) == 6) begin
          if (s2 == "in" && s3 == "A460") begin
            got_in = 1;
            if (v2 != 'h41) fail($sformatf("0xA460 after 01 reads %02X, the Xe10's 41", v2));
          end
          if (s2 == "opnr" && s3 == "FF") begin
            got_id = 1;
            if (v2 != 'h01) fail($sformatf("the chip ID reads %02X, the Xe10's 01", v2));
          end
        end
        if ($sscanf(line, "L %d %d %d mark %d bytes=%d wrote=%d start_art=%s empty_us=%d",
                    ln, v1, v2, v3, v4, v5, s1, v6) == 8) begin
          got_mark = 1;
          if (v4 != 29104 || v5 != 29104) fail($sformatf("the marker wrote %0d of %0d bytes, not 29104", v5, v4));
          if (v6 < 329977 - 1500 || v6 > 329977 + 1500)
            fail($sformatf("the marker drained in %0d us, 7276 frames at 22050 Hz take 329977", v6));
        end
        if ($sscanf(line, "E rc=%d", v1) == 1) begin
          got_end = 1;
          if (v1 != 0) fail($sformatf("the tool ended rc=%0d", v1));
        end
      end
      if (fd != 0) $fclose(fd);
      if (!got_found) fail("no `H found` line");
      if (!got_in) fail("no 0xA460 read");
      if (!got_id) fail("no chip ID read");
      if (!got_mark) fail("no marker line");
      if (!got_end) fail("no `E rc=` line");
    end
  endtask

  initial begin
    selftest = !$value$plusargs("SCRIPT=%s", script);
    if (selftest) begin
      script = "snd86_selftest.snd";
      write_selftest(script);
    end
    if (!$value$plusargs("LOG=%s", log_path)) log_path = selftest ? "snd86_selftest.log" : "snd86.log";
    if (!$value$plusargs("WAV=%s", wav_path)) wav_path = selftest ? "snd86_selftest.wav" : "snd86.wav";
    if (!$value$plusargs("FIRST=%d", first_touch)) first_touch = 0;
    if (!$value$plusargs("MINATT=%d", min_att)) min_att = 4;
    if (!$value$plusargs("TAIL_MS=%d", tail_ms)) tail_ms = selftest ? 20 : 500;
    if ($value$plusargs("XE10IO=%d", xe10io)) io_timing_xe10 = (xe10io != 0);
    if ($value$plusargs("OUTLEVEL=%d", i)) out_level = 2'(i);
    if ($value$plusargs("BOARDLEVEL=%d", i)) snd86_level = 5'(i);
    args = $sformatf("%s-a %0d %s", first_touch ? "-f " : "", min_att, script);
    $display("SND86 script=%s args=%s io_timing=%s out_level=%0d snd86_level=%0d", script, args,
             io_timing_xe10 ? "xe10" : "fast", out_level, snd86_level);

    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);
    if ($value$plusargs("RHYTHM=%s", rom_path)) begin
      i = $fopen(rom_path, "r");
      if (i == 0) $fatal(1, "TB_PC9821_SND86_SCRIPT: cannot read %s", rom_path);
      $fclose(i);
      $readmemh(rom_path, rom);
      for (i = 0; i < 4096; i = i + 1) begin
        @(negedge clk);
        rhythm_we = 1'b1; rhythm_waddr = 12'(i); rhythm_wdata = rom[i];
      end
      @(negedge clk);
      rhythm_we = 1'b0;
      $display("SND86 rhythm ROM %s", rom_path);
    end else begin
      $display("SND86 rhythm ROM: none (every drum is a sawtooth)");
    end

    if (snd86_wav_open(wav_path) != 0) $fatal(1, "TB_PC9821_SND86_SCRIPT: cannot write %s", wav_path);
    if (snd86_sim_start(args, log_path) != 0) $fatal(1, "TB_PC9821_SND86_SCRIPT: cannot write %s", log_path);
    @(posedge clk_audio);
    wav_on = 1'b1;
    ans = 0;
    forever begin
      snd86_sim_next(ans, kind, port, val);
      if (kind == 4) break;
      case (kind)
        0: begin io_read(16'(port), 1, rd); ans = longint'(rd); end
        1: begin io_read(16'(port), 2, rd); ans = longint'(rd); end
        2: begin io_write(16'(port), 8'(val)); ans = 0; end
        default: begin
          repeat (8) @(posedge clk iff opna_cen);
          ans = now_ns();
        end
      endcase
    end
    rc = val;
    #(longint'(tail_ms) * 1000000);
    wav_on = 1'b0;
    snd86_wav_close();
    $display("SND86 done rc=%0d guest_s=%0.3f wav_frames=%0d peak=%0d", rc, now_ns() / 1.0e9, wav_frames, peak);

    if (selftest) begin
      check_selftest(log_path);
      if (peak < 64) fail($sformatf("the WAV's peak is %0d: the marker did not reach the line out", peak));
      if (wav_frames < int'(now_ns() / 1.0e9 * 48000.0) - 2 || wav_frames > int'(now_ns() / 1.0e9 * 48000.0) + 2)
        fail($sformatf("the WAV holds %0d frames for %0.6f s of run", wav_frames, now_ns() / 1.0e9));
    end
    if (errors == 0) begin
      $display("TB_PC9821_SND86_SCRIPT: PASS");
    end else begin
      $fatal(1, "TB_PC9821_SND86_SCRIPT: FAIL (%0d errors)", errors);
    end
    $finish;
  end

  // A run is bounded by +LIMIT_S guest seconds (default 5 for the self-test, 2000 for a script; snd86 itself stops
  // at 1800).
  integer limit_s;
  initial begin
    if (!$value$plusargs("LIMIT_S=%d", limit_s)) limit_s = $test$plusargs("SCRIPT=") ? 2000 : 5;
    #(longint'(limit_s) * 1000000000);
    $fatal(1, "TB_PC9821_SND86_SCRIPT: TIMEOUT after %0d s of guest time", limit_s);
  end
endmodule

// The -86's 32 KiB PCM buffer: tb_pc9821_pcm86's pcm86_sdram_model, under its own name.
module tb_snd86_script_buf (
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
