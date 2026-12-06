`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The sound path under a dense worst case -- six full-level drums overlapping with six FM channels at maximum, the SSG at maximum and the 86-PCM voice playing at full scale, with the 0xA46C write-FIFO and the OPNA register queue (WRQ) flooded at the I/O floor cadence -- with three detections running throughout: (a) no dropped write or sample: every host write presented through the real pc9821_iobus master is accepted by the buffer and lands (WRQ entries drained to the chip, 0xA46C bytes stored in SDRAM byte-exact) now that both buffers back-pressure through io_wr_wait instead of silently dropping on full (the pre-fix WRQ lost 94/160 at this cadence and the 0xA46C FIFO dropped past 4 deep under SDRAM contention), with the stall itself counted so the no-drop result cannot be vacuous; (b) the die's drum bus: the six-drum sum is recomputed from jt08_adpcm_acc's per-drum slot inputs as the die's 16-bit two's-complement WRAP (YM2608-LLE fmopna_impl.c:5370) and compared with the DUT accumulator every slot; (c) no clipped-vs-expected sample: jt08_adpcm_acc's pcm_out must equal that wrapped round sum, never a clamped one (the pre-fix 16-bit clamp there flat-topped dense overlaps before the FM mix -- audible as drums clipping) and the OPNA output of BOTH channels (pc9821_opna mix_l/mix_r and snd_l/snd_r) must equal the single-clamp saturating model of the wide FM+ADPCM junction (the ymfm clamp16 / NP2kai _saturation_s16 point) followed by the AC-coupled (zero-mean) SSG and a WIDE join with NO intermediate saturation (the pre-fix tree flat-topped there even when the FM+SSG sum fit in 16 bits), the over-16 stimulus kept non-vacuous on each channel; the 86-PCM join and the final clamp past the OPNA output are tb_pc9821_snd86_join's and tb_pc9821_audio_mix_equiv's, this bench only requires the 86-PCM leg to be alive. Phase 1 holds the 0 dB single-drum output to the same model and under the reference ADPCM-A ceiling (15360).
//       jt08_adpcm_acc's per-drum slot inputs, wrapping at 16 bits exactly as the die
//       does (YM2608-LLE fmopna_impl.c:5370 F1), and
//       compared with the DUT's accumulator and its sign-extended round capture.
//       16 bits, which is the audible "drums clipping" -
//       and the FM+ADPCM junction must clamp to the 16-bit rail (ymfm's
//       m_last_fm.clamp16, ymfm_opn.cpp:1411 `m_last_fm.clamp16();`) BEFORE the SSG is added, with
// WHERE THE EXPECTED VALUES COME FROM. Every constant the models below compare
// against is sourced from the reference hierarchy (NP2kai = PRIMARY software
// reference; ymfm = the YM2608 die model) and is cited at its use - never from
//   * the FM+ADPCM value and its ONE clamp16 - ymfm ym2608::clock_fm_and_adpcm
//     (ymfm_opn.cpp:1405-1411, `// mix in the ADPCM and clamp`) and NP2kai's single DAC saturation
//     (_saturation_s16, sdl/soundmng.c:787);
//     takes it as given and checks only WHERE it joins; its level is pinned
//     against the captures by tb_pc9821_opna_ssg_level / _opna_sndtest_balance;
//   * the single-drum amplitude ceiling - ymfm adpcm_a_channel::output
//     (ymfm_adpcm.cpp:226-239, `int8_t mul = 15 - (vol & 7);` ... `& ~3;`).
// clipping", adds ADPCM-A/B to the same int32, and clamps ONCE
// (ymfm ym2608::clock_fm_and_adpcm: m_last_fm.clamp16()), then adds the SSG
// AFTER that clamp; NP2kai sums SINT32 and saturates once at the DAC

module tb_pc9821_audio_clip;
  reg [3:0]  bios_set = 4'd0;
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

  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire [7:0] opna_io_dout;
  wire       opna_rd_wait, opna_wr_wait, opna_irq;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout :
                          pcm_cs  ? pcm_io_dout  : 8'hFF;
  assign device_rd_wait = opna_rd_wait;
  assign device_wr_wait = (opna_cs && opna_wr_wait) || (pcm_cs && pcm86_wr_wait);

  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) sound (
    .clk(clk), .reset(reset),
    .io_addr(device_io_addr),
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
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr),
    .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;

  // ==== CHECKS ====
  task automatic fail(input [8*170-1:0] message);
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

  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      write_byte(16'h0188, reg_index);
      write_byte(16'h018A, data);
    end
  endtask

  // The extended bank's register/data pair (0x18C/0x18E), the port pair the
  // card puts FM channels 4-6 behind: jt12_mmr decodes the chip address's high
  // bit as the channel's high bit (jt12_mmr.v:558, `up_ch <= {part, selected_register[1:0]};`), and the glue reaches it only
  task automatic sound_x(input [7:0] reg_index, input [7:0] data);
    begin
      write_byte(16'h018C, reg_index);
      write_byte(16'h018E, data);
    end
  endtask

  // ==== THE 86-PCM BLOCK (the card's other device) =====================
  wire [7:0] pcm_io_dout;
  wire       pcm_irq, pcm86_wr_wait;
  wire signed [15:0] pcm_snd_l, pcm_snd_r;
  wire [15:0] pcm_dbg_count;
  wire        sdram_valid, sdram_write, sdram_resp_valid;
  wire [31:0] sdram_addr, sdram_din;
  wire  [3:0] sdram_be;
  wire  [7:0] sdram_burstcount;
  reg  [31:0] sdram_dout = 32'd0;
  localparam [31:0] BUF_BASE = 32'h0040_0000;

  integer stub_hold   = 0;
  integer stub_writes = 0;
  integer stub_reads  = 0;
  reg [7:0] stub_mem [0:4095];
  reg       stub_ready;
  reg       stub_resp = 0;
  always @* stub_ready = (stub_hold == 0);

  function automatic [7:0] stub_byte(input [31:0] din, input [3:0] be);
    stub_byte = be[0] ? din[7:0] : be[1] ? din[15:8] : be[2] ? din[23:16] : din[31:24];
  endfunction

  wire [11:0] stub_off = sdram_addr[11:0] - BUF_BASE[11:0];
  always @(posedge clk) begin
    stub_resp <= 1'b0;
    if (stub_hold > 0) stub_hold = stub_hold - 1;
    if (sdram_valid && stub_ready) begin
      if (sdram_write) begin
        stub_mem[stub_off] <= stub_byte(sdram_din, sdram_be);
        stub_writes = stub_writes + 1;
      end else begin
        sdram_dout <= { stub_mem[{stub_off[11:2], 2'b11}], stub_mem[{stub_off[11:2], 2'b10}],
                        stub_mem[{stub_off[11:2], 2'b01}], stub_mem[{stub_off[11:2], 2'b00}] };
        stub_resp  <= 1'b1;
        stub_reads = stub_reads + 1;
      end
    end
  end
  assign sdram_resp_valid = stub_resp;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(100_000_000)) pcm86 (
    .clk(clk), .reset(reset),
    .io_addr(device_io_addr),
    .io_wr(device_io_wr && pcm_cs),
    .io_rd(device_io_rd && pcm_cs),
    .io_din(device_io_din),
    .io_dout(pcm_io_dout),
    /* verilator lint_off PINCONNECTEMPTY */
    .io_rd_wait(),
    /* verilator lint_on PINCONNECTEMPTY */
    .io_wr_wait(pcm86_wr_wait),
    .snd_l(pcm_snd_l), .snd_r(pcm_snd_r),
    .irq(pcm_irq),
    /* verilator lint_off PINCONNECTEMPTY */
    .dbg_count(),
    /* verilator lint_on PINCONNECTEMPTY */
    .buf_base(BUF_BASE),
    .sdram_valid(sdram_valid), .sdram_ready(stub_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be),
    .sdram_burstcount(sdram_burstcount)
  );

  // ==== THE DETECTION TAPS =============================================
  // die's 16-bit wrap and compares it against the DUT's accumulator and its
  // sign-extended round capture every slot. SCOPE: because it
  // FIRST (both sides at the same state) and updates second, and captures BEFORE
  wire        dr_cen    = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.cen;
  wire        dr_match  = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.match;
  wire        dr_en_sum = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.en_sum;
  wire [5:0]  dr_cur_ch = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.cur_ch;
  wire [5:0]  dr_en_ch  = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.en_ch;
  wire [2:0]  dr_gain   = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.gain_shift;
  wire signed [15:0] dr_pcm_in = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.pcm_in;
  wire signed [19:0] drumacc = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.acc;
  wire signed [19:0] presum   = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.pcm_out;
  wire signed [19:0] fmsnd    = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_acc.u_left.snd;
  wire signed [19:0] fmsnd_r  = sound.u_opna.u_jt08.u_jt12.gen_adpcm.u_acc.u_right.snd;

  wire signed [19:0] ssg_term = sound.ssg_ac;
  // The 16-bit rail of the junction clamp16 (ymfm ymfm_opn.cpp:1411 `m_last_fm.clamp16();`). The
  // FM+ADPCM sum is clamped to it here; the SSG is added AFTER (ymfm_opn.cpp:
  // 1323 `m_ssg_resampler.resample(output - numsamples, numsamples);`), which is why the join itself can still ride past 16 bits.
  localparam integer CLAMP16_MAX =  32767;
  localparam integer CLAMP16_MIN = -32768;
  // A full-level drum's ceiling: ymfm adpcm_a_channel::output (ymfm_adpcm.cpp:
  localparam integer P1_DRUM_MAX = 15360;

  integer model_acc, model_raw, model_expected, model_started;
  integer clip_events, wrap_events, chain_events, bp_stall_events, join_over16, drum_wrapped;
  integer join_over16_r;
  initial begin
    model_acc = 0; model_raw = 0; model_expected = 0; model_started = 0;
    clip_events = 0; wrap_events = 0; chain_events = 0; bp_stall_events = 0;
    join_over16 = 0; drum_wrapped = 0; join_over16_r = 0;
  end

  // The die's six-drum bus WRAPS at 16 bits (fmopna_impl.c:5367-5382,
  function automatic integer wrap16(input integer v);
    integer t;
    begin
      t = v & 16'hFFFF;
      wrap16 = (t >= 32768) ? t - 65536 : t;
    end
  endfunction

  // The (b) per-drum term: the DUT's decoded sample through its RHYTHM shift.
  // `rhythm_gain_shift` is hardwired to 0 (jtopna.v:98 `.rhythm_gain_shift ( 3'd0 ),`), so this is a no-op in the
  // core; (b)'s scope note above stands (it cannot see a wrong decode/gain).
  wire signed [15:0] dr_term = dr_en_sum ? (dr_pcm_in >>> dr_gain) : 16'sd0;

  integer io_strobes_opna, io_strobes_pcm, wrq_pushes, wrq_lands, pcm_pushes;
  initial begin
    io_strobes_opna = 0; io_strobes_pcm = 0;
    wrq_pushes = 0; wrq_lands = 0; pcm_pushes = 0;
  end

  integer exp_mix, exp_fm, exp_mix_r, exp_fm_r;
  always @(posedge clk) begin
    if (!reset) begin
      if (model_started) begin
        if (presum !== model_expected) clip_events = clip_events + 1;
        if (drumacc !== model_acc)     wrap_events = wrap_events + 1;
      end
      if (dr_cen && !$isunknown({dr_match, dr_en_sum, dr_cur_ch, dr_en_ch, dr_gain})) begin
        if (dr_en_ch[0] && dr_cur_ch[0]) begin
          model_expected = model_acc;
          model_started  = 1;
        end
        if (dr_match) begin
          model_raw = dr_cur_ch[0] ? dr_term : model_raw + dr_term;
          model_acc = wrap16(model_raw);
          if (model_raw != model_acc) drum_wrapped = drum_wrapped + 1;
        end
      end

      // ---- (c) the output chain, re-sourced to the reference arithmetic ----
      // ymfm ym2608::clock_fm_and_adpcm (ymfm_opn.cpp:1405-1411) sums FM +
      exp_fm  = ($signed(fmsnd) > CLAMP16_MAX) ? CLAMP16_MAX :
                ($signed(fmsnd) < CLAMP16_MIN) ? CLAMP16_MIN : $signed(fmsnd);
      exp_mix = exp_fm + ssg_term;
      if ((exp_mix > CLAMP16_MAX) || (exp_mix < CLAMP16_MIN)) join_over16 = join_over16 + 1;
      if (!$isunknown({fmsnd, sound.ssg_ac, sound.mix_l, opna_snd_l})) begin
        if ((sound.mix_l !== $signed(exp_mix[19:0])) || (opna_snd_l !== $signed(exp_mix[19:0])))
          chain_events = chain_events + 1;
      end
      exp_fm_r  = ($signed(fmsnd_r) > CLAMP16_MAX) ? CLAMP16_MAX :
                  ($signed(fmsnd_r) < CLAMP16_MIN) ? CLAMP16_MIN : $signed(fmsnd_r);
      exp_mix_r = exp_fm_r + ssg_term;
      if ((exp_mix_r > CLAMP16_MAX) || (exp_mix_r < CLAMP16_MIN)) join_over16_r = join_over16_r + 1;
      if (!$isunknown({fmsnd_r, sound.ssg_ac, sound.mix_r, opna_snd_r})) begin
        if ((sound.mix_r !== $signed(exp_mix_r[19:0])) || (opna_snd_r !== $signed(exp_mix_r[19:0])))
          chain_events = chain_events + 1;
      end

      if (device_io_wr && opna_cs) io_strobes_opna = io_strobes_opna + 1;
      if (device_io_wr && pcm_cs)  io_strobes_pcm  = io_strobes_pcm  + 1;
      if (sound.wrq_push)          wrq_pushes      = wrq_pushes      + 1;
      if (sound.dr_go)             wrq_lands       = wrq_lands       + 1;
      if (pcm86.u_buf.fifo_push)   pcm_pushes      = pcm_pushes      + 1;
      if (device_wr_wait && (dut.state == pc9821_ports_pkg::S_BYTE) && dut.lane_wr_wait)
        bp_stall_events = bp_stall_events + 1;
    end
  end

  // ==== STIMULUS (register sequences, through the real bus) ============
  // Key-on through the BASE bank (jt12_mmr gates up_keyon on !part && !addr[1]);
  task automatic key_on(input [2:0] chcode);
    begin
      sound_o(8'h28, {4'hF, 1'b0, chcode});
    end
  endtask

  task automatic key_off;
    begin
      sound_o(8'h28, 8'h00); sound_o(8'h28, 8'h01); sound_o(8'h28, 8'h02);
      sound_o(8'h28, 8'h04); sound_o(8'h28, 8'h05); sound_o(8'h28, 8'h06);
    end
  endtask

  task automatic fm_channel(input bank, input [1:0] sel, input [7:0] fnumlo);
    begin
      if (bank) sound_x(8'h28, 8'h00); else sound_o(8'h28, 8'h00);
      begin : ops
        integer op;
        for (op = 0; op < 4; op = op + 1) begin
          if (bank) begin
            sound_x(8'h30 + 8'(op*4) + {6'b0, sel}, 8'h01);
            sound_x(8'h40 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_x(8'h50 + 8'(op*4) + {6'b0, sel}, 8'h1F);
            sound_x(8'h60 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_x(8'h70 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_x(8'h80 + 8'(op*4) + {6'b0, sel}, 8'h0F);
            sound_x(8'h90 + 8'(op*4) + {6'b0, sel}, 8'h00);
          end else begin
            sound_o(8'h30 + 8'(op*4) + {6'b0, sel}, 8'h01);
            sound_o(8'h40 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_o(8'h50 + 8'(op*4) + {6'b0, sel}, 8'h1F);
            sound_o(8'h60 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_o(8'h70 + 8'(op*4) + {6'b0, sel}, 8'h00);
            sound_o(8'h80 + 8'(op*4) + {6'b0, sel}, 8'h0F);
            sound_o(8'h90 + 8'(op*4) + {6'b0, sel}, 8'h00);
          end
        end
      end
      if (bank) begin
        sound_x(8'hB0 + {6'b0, sel}, 8'h07);
        sound_x(8'hB4 + {6'b0, sel}, 8'hC0);
        sound_x(8'hA4 + {6'b0, sel}, 8'h22);
        sound_x(8'hA0 + {6'b0, sel}, fnumlo);
      end else begin
        sound_o(8'hB0 + {6'b0, sel}, 8'h07);
        sound_o(8'hB4 + {6'b0, sel}, 8'hC0);
        sound_o(8'hA4 + {6'b0, sel}, 8'h22);
        sound_o(8'hA0 + {6'b0, sel}, fnumlo);
      end
    end
  endtask

  task automatic ssg_max;
    begin
      sound_o(8'h07, 8'h38);
      sound_o(8'h00, 8'h40); sound_o(8'h01, 8'h01);
      sound_o(8'h02, 8'h55); sound_o(8'h03, 8'h01);
      sound_o(8'h04, 8'h6A); sound_o(8'h05, 8'h01);
      sound_o(8'h08, 8'h0F); sound_o(8'h09, 8'h0F); sound_o(8'h0A, 8'h0F);
    end
  endtask

  task automatic ssg_off;
    begin
      sound_o(8'h08, 8'h00); sound_o(8'h09, 8'h00); sound_o(8'h0A, 8'h00);
    end
  endtask

  task automatic rhythm_full;
    begin
      sound_o(8'h11, 8'h3F);
      sound_o(8'h18, 8'hDF); repeat (2000) @(posedge clk);
      sound_o(8'h19, 8'hDF); repeat (2000) @(posedge clk);
      sound_o(8'h1A, 8'hDF); repeat (2000) @(posedge clk);
      sound_o(8'h1B, 8'hDF); repeat (2000) @(posedge clk);
      sound_o(8'h1C, 8'hDF); repeat (2000) @(posedge clk);
      sound_o(8'h1D, 8'hDF); repeat (2000) @(posedge clk);
    end
  endtask

  // ==== PHASE WINDOWS ==================================================
  reg [7:0] v;
  integer n, lo, peak, clip0, wrap0, chain0, pcm_peak;
  integer wr_base;
  integer p1_peak;

  task automatic window(input integer cycles);
    begin
      peak = 0; pcm_peak = 0;
      for (n = 0; n < cycles; n = n + 1) begin
        @(posedge clk);
        lo = (opna_snd_l < 0) ? -opna_snd_l : opna_snd_l;
        if (lo > peak) peak = lo;
        lo = (pcm_snd_l < 0) ? -pcm_snd_l : pcm_snd_l;
        if (lo > pcm_peak) pcm_peak = lo;
      end
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);

    for (n = 0; n < 4096; n = n + 1) begin
      @(negedge clk);
      rhythm_we    = 1'b1;
      rhythm_waddr = n[11:0];
      rhythm_wdata = 16'h5555;
    end
    @(negedge clk);
    rhythm_we = 1'b0;

    // Open the -86 extension first, as a driver does (PMD sets 0xA460 bit 0): with it closed the
    // board takes no rhythm write (docs/probes/PCMVOL3-XE10.TXT, the snare silent until
    // 0xA460 <- 01) and no 0x18C/0x18E write.
    write_byte(16'h0A460, 8'h01);
    if (sound_extend !== 1'b1) fail("0xA460 bit 0 did not open the extension");
    // And 0x29 bit 7 (SCH), as PMD writes 0x29 = 83 at start-up: with it clear a key naming
    // channels 4-6 keys channels 1-3 (docs/probes/RHYEN-XE10.TXT f_off, f_on).
    sound_o(8'h29, 8'h80);

    // =================================================================
    // PHASE 1: ONE drum at full level, alone - the 0 dB reference pin. The
    // single-drum output is bounded by the ymfm ADPCM-A amplitude:
    // adpcm_a_channel::output (ymfm_adpcm.cpp:226-239) turns the 12-bit
    // =================================================================
    rhythm_full;
    sound_o(8'h10, 8'h01);
    repeat (6000) @(posedge clk);
    window(300_000);
    p1_peak = peak;
    $display("  P1 one drum full, alone: peak L=%0d, model clip events=%0d, wrap=%0d",
             p1_peak, clip_events, wrap_events);
    if (p1_peak <= 0)
      fail("the single full-level drum produced nothing: trigger, ROM or path is dead");
    if (p1_peak > P1_DRUM_MAX)
      fail("P1: one full-level drum exceeds the reference ADPCM-A ceiling (15360): the drum gain is scaled up");
    if (clip_events != 0)
      fail("P1: the drum bus is not the die's 16-bit sum even for a single drum");
    if (wrap_events != 0)
      fail("P1: the drum accumulator diverged from the die's 16-bit wrapping model");

    // =================================================================
    // =================================================================
    // reaches the window, because a starved card now outputs SILENCE - the
    // reference behaviour (NP2kai sound/pcm86g.c:105-109 etc., qemu
    write_byte(16'h0A466, 8'hA0);
    write_byte(16'h0A468, 8'h80);
    for (n = 0; n < 4096; n = n + 1)
      write_byte(16'h0A46C, n[0] ? 8'hFF : 8'h7F);

    fm_channel(1'b0, 2'd0, 8'h40); fm_channel(1'b0, 2'd1, 8'h55); fm_channel(1'b0, 2'd2, 8'h69);
    fm_channel(1'b1, 2'd0, 8'h7D); fm_channel(1'b1, 2'd1, 8'h90); fm_channel(1'b1, 2'd2, 8'hA5);
    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    ssg_max;
    rhythm_full;
    sound_o(8'h10, 8'h3F);
    repeat (6000) @(posedge clk);
    clip0 = clip_events; wrap0 = wrap_events; chain0 = chain_events;
    window(500_000);
    $display("  P2 dense mix (FM6+SSG3+drums6+PCM): peak L=%0d, 86-PCM peak=%0d", peak, pcm_peak);
    $display("     model: clip events=%0d, wrap events=%0d, chain mismatches=%0d",
             clip_events - clip0, wrap_events - wrap0, chain_events - chain0);
    if (pcm_peak == 0)
      fail("P2: the 86-PCM voice at full volume produced nothing: the PCM leg of the dense mix is dead");
    if ((clip_events - clip0) != 0)
      fail("P2: the drum bus is not the die's 16-bit WRAPPED sum under the dense overlap (the audible clip)");
    if ((wrap_events - wrap0) != 0)
      fail("P2: the drum accumulator is not the die's 16-bit wrapping sum under the dense overlap");
    if ((chain_events - chain0) != 0)
      fail("P2: the FM+ADPCM + SSG join does not match the clamp16-then-add-SSG model");
    $display("     drum bus passed the 16-bit range (wrap exercised) %0d slots", drum_wrapped);
    if (drum_wrapped == 0)
      fail("P2: the six-drum sum never left 16 bits: the die's 16-bit WRAP leg would be vacuous");
    if (join_over16 == 0)
      fail("P2: the join never passed 16 bits: the no-clamp check would be vacuous");
    if (join_over16_r == 0)
      fail("P2: the right join never passed 16 bits: its no-clamp check would be vacuous");

    // =================================================================
    // =================================================================
    key_off; ssg_off;
    for (n = 0; n < 2000000 && (sound.wrq_cnt != 0 || sound.dr_state != 0); n = n + 1) @(posedge clk);
    if (sound.wrq_cnt != 0 || sound.dr_state != 0)
      fail("P3: the queue never drained before the flood");
    io_strobes_opna = 0; wrq_pushes = 0; wrq_lands = 0;
    for (n = 0; n < 96; n = n + 1)
      sound_o(8'h30 + 8'(n[2:0]), 8'(8'h40 + n));
    for (n = 0; n < 4000000 && (sound.wrq_cnt != 0 || sound.dr_state != 0); n = n + 1) @(posedge clk);
    repeat (4000) @(posedge clk);
    $display("  P3 WRQ flood: presented=%0d accepted=%0d landed=%0d, back-pressure stall cycles=%0d",
             io_strobes_opna, wrq_pushes, wrq_lands, bp_stall_events);
    if (io_strobes_opna != 192)
      fail("P3: the flood did not present all 192 writes");
    if (wrq_pushes != io_strobes_opna)
      fail("P3: the register queue DROPPED writes under the flood: the S2 overrun is back");
    if (wrq_lands != io_strobes_opna)
      fail("P3: accepted writes did not all reach the chip");
    if (bp_stall_events == 0)
      fail("P3: the flood never hit the back-pressure: the no-drop result is vacuous");

    // =================================================================
    // =================================================================
    io_strobes_pcm = 0; pcm_pushes = 0; stub_writes = 0;
    wr_base = pcm86.wrptr;
    stub_hold = 400;
    for (n = 0; n < 32; n = n + 1)
      write_byte(16'h0A46C, 8'(8'h10 + n));
    stub_hold = 0;
    for (n = 0; n < 4000 && stub_writes < 32; n = n + 1) @(posedge clk);
    $display("  P4 0xA46C flood: presented=%0d accepted=%0d stored=%0d",
             io_strobes_pcm, pcm_pushes, stub_writes);
    if (io_strobes_pcm != 32)
      fail("P4: the flood did not present all 32 bytes");
    if (pcm_pushes != io_strobes_pcm)
      fail("P4: the 0xA46C write FIFO DROPPED bytes under contention: the S6 overrun is back");
    if (stub_writes != io_strobes_pcm)
      fail("P4: accepted bytes did not all reach SDRAM");
    for (n = 0; n < 32; n = n + 1)
      if (stub_mem[wr_base + n] !== 8'(8'h10 + n))
        fail("P4: a stored byte is not the byte written: the FIFO corrupted the stream");

    // ==== FINAL CROSS-CHECKS ====
    if (wrap_events != 0)
      fail("the drum accumulator diverged from the die's 16-bit wrapping model somewhere in the run");
    if (clip_events != 0)
      fail("the drum bus diverged from the die's 16-bit wrapping model somewhere in the run");
    if (chain_events != 0)
      fail("the FM+ADPCM + SSG join deviated from the clamp16-then-add-SSG model somewhere in the run");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_AUDIO_CLIP: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_AUDIO_CLIP: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_AUDIO_CLIP: TIMEOUT");
  end

endmodule
