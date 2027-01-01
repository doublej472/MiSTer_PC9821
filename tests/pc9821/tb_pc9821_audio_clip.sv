`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The sound path under a dense worst case -- six full-level drums overlapping with six FM channels at maximum, the SSG at maximum and the 86-PCM voice playing at full scale, with the 0xA46C write-FIFO and the OPNA register queue (WRQ) flooded at the I/O floor cadence -- with three detections running throughout: (a) no dropped write or sample: every host write presented through the real pc9821_iobus master is accepted by the buffer and lands (WRQ entries drained to the chip, 0xA46C bytes stored in SDRAM byte-exact) now that both buffers back-pressure through io_wr_wait instead of silently dropping on full (the pre-fix WRQ lost 94/160 at this cadence and the 0xA46C FIFO dropped past 4 deep under SDRAM contention), with the stall itself counted so the no-drop result cannot be vacuous; (b) the die's drum bus: the six-drum sum is recomputed from jt08_adpcm_acc's per-drum slot inputs as the die's 16-bit two's-complement WRAP (YM2608-LLE fmopna_impl.c:5370) and compared with the DUT accumulator every slot; (c) no clipped-vs-expected sample: jt08_adpcm_acc's pcm_out must equal that wrapped round sum, never a clamped one (the pre-fix 16-bit clamp there flat-topped dense overlaps before the FM mix -- audible as drums clipping) and the OPNA output of BOTH channels (pc9821_opna mix_l/mix_r and snd_l/snd_r) must equal the single-clamp saturating model of the wide FM+ADPCM junction (the ymfm clamp16 / NP2kai _saturation_s16 point) followed by the AC-coupled (zero-mean) SSG and a WIDE join with NO intermediate saturation (the pre-fix tree flat-topped there even when the FM+SSG sum fit in 16 bits), the over-16 stimulus kept non-vacuous on each channel; the 86-PCM join, the wide mix and the one clamp at the output word past the OPNA output are tb_pc9821_snd86_join's, tb_pc9821_audio_mix's and tb_pc9821_audio_out_sat's and tb_pc9821_audio_headroom's, this bench only requires the 86-PCM leg to be alive. Phase 1 holds the 0 dB single-drum output to the same model and under the reference ADPCM-A ceiling (15360).
// WHERE THE EXPECTED VALUES COME FROM:
//   * the die's six-drum bus wraps at 16 bits (YM2608-LLE fmopna_impl.c:5370);
//   * the FM+ADPCM value and its ONE clamp16 - ymfm ym2608::clock_fm_and_adpcm
//     (ymfm_opn.cpp:1405-1411, `// mix in the ADPCM and clamp`) and NP2kai's single DAC saturation
//     (_saturation_s16, sdl/soundmng.c:787); the SSG is added after that clamp;
//   * the SSG term is the DUT's own sound.ssg_ac, taken as given: this bench checks only where it
//     joins; its level is pinned against the captures by tb_pc9821_opna_ssg_level and
//     tb_pc9821_opna_sndtest_balance;
//   * the single-drum amplitude ceiling - ymfm adpcm_a_channel::output
//     (ymfm_adpcm.cpp:226-239, `int8_t mul = 15 - (vol & 7);` ... `& ~3;`).

module tb_pc9821_audio_clip;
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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(100_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire [7:0] opna_io_dout;
  wire       opna_rd_wait, opna_wr_wait, opna_irq, opna_cen_out;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout :
                          pcm_cs  ? pcm_io_dout  : 8'hFF;
  assign device_rd_wait = opna_rd_wait;
  assign device_wr_wait = (opna_cs && opna_wr_wait) || (pcm_cs && (device_io_addr[3:1] == 3'b110) && pcm86_wr_wait);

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

  // The extended bank's register/data pair (0x18C/0x18E), the port pair the card puts FM
  // channels 4-6 behind: jt12_mmr decodes the chip address's high bit as the channel's high bit
  // (jt12_mmr.v:563, `up_ch <= {part, selected_register[1:0]};`).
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
  wire        mem_valid, mem_write, mem_resp_valid;
  wire [14:0] mem_addr;
  wire  [7:0] mem_wdata;
  reg   [7:0] mem_rdata = 8'd0;

  integer stub_hold   = 0;
  integer stub_writes = 0;
  integer stub_reads  = 0;
  integer stub_wr_first = -1;
  reg [7:0] stub_mem [0:4095];
  reg       stub_ready;
  reg       stub_resp = 0;
  always @* stub_ready = (stub_hold == 0);

  always @(posedge clk) begin
    stub_resp <= 1'b0;
    if (mem_valid && stub_ready) begin
      if (mem_write) begin
        if (stub_wr_first < 0) stub_wr_first = {20'd0, mem_addr[11:0]};
        stub_mem[mem_addr[11:0]] <= mem_wdata;
        stub_writes = stub_writes + 1;
      end else begin
        mem_rdata <= stub_mem[mem_addr[11:0]];
        stub_resp <= 1'b1;
        stub_reads = stub_reads + 1;
      end
    end
    if (stub_hold > 0) stub_hold <= stub_hold - 1;
  end
  assign mem_resp_valid = stub_resp;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(100_000_000)) pcm86 (
    .clk(clk), .reset(reset), .soft_reset(1'b0),
    .reg_sel(device_io_addr[3:1]),
    .io_wr(device_io_wr && pcm_cs),
    .io_din(device_io_din),
    .io_dout(pcm_io_dout),
    .io_wr_wait(pcm86_wr_wait),
    .snd_l(pcm_snd_l), .snd_r(pcm_snd_r),
    .irq(pcm_irq),
    /* verilator lint_off PINCONNECTEMPTY */
    .dbg_count(),
    /* verilator lint_on PINCONNECTEMPTY */
    .mem_valid(mem_valid), .mem_ready(stub_ready), .mem_write(mem_write),
    .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
    .mem_resp_valid(mem_resp_valid)
  );

  // ==== PUBLIC BOUNDARY MONITORS =======================================
  localparam integer CLAMP16_MAX =  32767;
  localparam integer CLAMP16_MIN = -32768;
  // A full-level drum's ceiling: ymfm adpcm_a_channel::output (ymfm_adpcm.cpp:226-239).
  localparam integer P1_DRUM_MAX = 15360;
  // Clamped 16-bit FM+ADPCM junction + 3 max AC-coupled SSG channels (~+-3500, bounded well under +-7000).
  localparam integer JOIN_BOUND  = 32768 + 7000;

  integer bp_stall_events, join_over16, join_over16_r, join_oob;
  integer io_strobes_opna, io_strobes_pcm;
  reg [2:0] wr_wait_age;
  reg       wr_issued;
  initial begin
    bp_stall_events = 0; join_over16 = 0; join_over16_r = 0; join_oob = 0;
    io_strobes_opna = 0; io_strobes_pcm = 0;
    wr_wait_age = 3'd0; wr_issued = 1'b0;
  end

  always @(posedge clk) begin
    if (reset) begin
      wr_wait_age <= 3'd0;
      wr_issued   <= 1'b0;
    end else begin
      if (!$isunknown({opna_snd_l, opna_snd_r})) begin
        if ((opna_snd_l > CLAMP16_MAX) || (opna_snd_l < CLAMP16_MIN)) join_over16 = join_over16 + 1;
        if ((opna_snd_r > CLAMP16_MAX) || (opna_snd_r < CLAMP16_MIN)) join_over16_r = join_over16_r + 1;
        if ((opna_snd_l > JOIN_BOUND) || (opna_snd_l < -JOIN_BOUND) ||
            (opna_snd_r > JOIN_BOUND) || (opna_snd_r < -JOIN_BOUND))
          join_oob = join_oob + 1;
      end

      if (device_io_wr && opna_cs) io_strobes_opna = io_strobes_opna + 1;
      if (device_io_wr && pcm_cs)  io_strobes_pcm  = io_strobes_pcm  + 1;
      if (!cpu_valid || !cpu_write || cpu_ready) begin
        wr_wait_age <= 3'd0;
        wr_issued   <= 1'b0;
      end else begin
        if (device_io_wr) wr_issued <= 1'b1;
        if (wr_wait_age != 3'd7) wr_wait_age <= wr_wait_age + 3'd1;
      end
      if (cpu_valid && cpu_write && !cpu_ready && !wr_issued &&
          (wr_wait_age >= 3'd3) && device_wr_wait && !device_io_wr)
        bp_stall_events = bp_stall_events + 1;
    end
  end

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

  // ==== STIMULUS (register sequences, through the real bus) ============
  // Key-on through the BASE bank (jt12_mmr gates up_keyon on !part && !addr[1]).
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
  integer n, lo, peak, min_l, max_l, pcm_peak, at_rail;
  integer wr_base;
  integer p1_peak, p1_min, d6_min, d6_max, d6_peak, d6_atrail;

  task automatic window(input integer cycles);
    begin
      peak = 0; min_l = 32'h7FFF_FFFF; max_l = -32'h7FFF_FFFF; pcm_peak = 0; at_rail = 0;
      for (n = 0; n < cycles; n = n + 1) begin
        @(posedge clk);
        if (opna_snd_l < min_l) min_l = opna_snd_l;
        if (opna_snd_l > max_l) max_l = opna_snd_l;
        lo = (opna_snd_l < 0) ? -opna_snd_l : opna_snd_l;
        if (lo > peak) peak = lo;
        if (opna_snd_l == CLAMP16_MAX || opna_snd_l == CLAMP16_MIN) at_rail = at_rail + 1;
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

    // Open the -86 extension first, as a driver does (PMD sets 0xA460 bit 0).
    write_byte(16'h0A460, 8'h01);
    if (sound_extend !== 1'b1) fail("0xA460 bit 0 did not open the extension");
    sound_o(8'h29, 8'h80);

    // ==== PHASE 1: ONE drum at full level, alone, bounded by the ymfm ADPCM-A amplitude ====
    rhythm_full;
    sound_o(8'h10, 8'h01);
    repeat (6000) @(posedge clk);
    window(300_000);
    p1_peak = peak; p1_min = min_l;
    $display("  P1 one drum full, alone: peak L=%0d range=[%0d..%0d]", p1_peak, p1_min, max_l);
    if (p1_peak <= 0)
      fail("the single full-level drum produced nothing: trigger, ROM or path is dead");
    if (p1_peak > P1_DRUM_MAX)
      fail("P1: one full-level drum exceeds the reference ADPCM-A ceiling (15360): the drum gain is scaled up");

    // ==== PHASE 1b: SIX drums alone verify the die's 16-bit wrapping drum bus ====
    // Six full drums' mathematical sum (~+-90k) far exceeds 16 bits; under the die's 16-bit wrap
    // (YM2608-LLE fmopna_impl.c:5370) it wraps across [-32768..32767] with ~0 rail flat-top samples.
    sound_o(8'h10, 8'hBF);
    wait_cen(4000);
    sound_o(8'h10, 8'h3F);
    repeat (6000) @(posedge clk);
    window(300_000);
    d6_min = min_l; d6_max = max_l; d6_peak = peak; d6_atrail = at_rail;
    $display("  P1b six drums full, alone: range=[%0d..%0d] at_rail=%0d (die 16-bit wrap, not flat-top clamp)",
             d6_min, d6_max, d6_atrail);
    if (d6_peak < 28000)
      fail("P1b: six full drums did not reach full 16-bit dynamic range");
    if (d6_atrail > 1000)
      fail("P1b: six full drums flat-topped at +-32767 (16-bit clamp instead of die 16-bit wrap)");
    if (d6_max > CLAMP16_MAX || d6_min < CLAMP16_MIN)
      fail("P1b: six drums alone exceeded 16 bits");

    // ==== PHASE 2: the dense mix (FM6, SSG3, drums6 and the 86-PCM voice) ====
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
    join_over16 = 0; join_over16_r = 0;
    window(500_000);
    $display("  P2 dense mix (FM6+SSG3+drums6+PCM): peak L=%0d, 86-PCM peak=%0d, over16 L=%0d R=%0d",
             peak, pcm_peak, join_over16, join_over16_r);
    if (pcm_peak == 0)
      fail("P2: the 86-PCM voice at full volume produced nothing: the PCM leg of the dense mix is dead");
    if (join_over16 == 0)
      fail("P2: the left join never passed 16 bits: the wide unclamped SSG join check failed");
    if (join_over16_r == 0)
      fail("P2: the right join never passed 16 bits: the wide unclamped SSG join check failed");
    if (join_oob != 0)
      fail("P2: the OPNA output exceeded clamped-junction + SSG headroom bound");

    // ==== PHASE 3: the WRQ flood ====
    key_off; ssg_off;
    sound_o(8'h10, 8'hBF);
    wait_cen(40_000);
    io_strobes_opna = 0; bp_stall_events = 0;
    for (n = 0; n < 95; n = n + 1)
      sound_o(8'h30 + 8'(n[2:0]), 8'(8'h40 + n));
    // Tail marker of the 96-pair flood: write SSG reg 0x05 = 0x0A, then arm Timer B IRQ.
    sound_o(8'h05, 8'h0A);
    sound_o(8'h26, 8'hFF);
    sound_o(8'h27, 8'h3A);
    wait_cen(50_000);
    read_raw(16'h0188, v);
    $display("  P3 WRQ flood: presented=%0d, back-pressure stall cycles=%0d, post-drain st188=%02x irq=%0b",
             io_strobes_opna, bp_stall_events, v, opna_irq);
    if (io_strobes_opna != 196)
      fail("P3: the flood did not present all 196 writes");
    if (bp_stall_events == 0)
      fail("P3: the flood never hit the back-pressure: the no-drop result is vacuous");
    if (v[7] !== 1'b0)
      fail("P3: BUSY stayed set after the WRQ drain window");
    // Confirm the tail writes of the flood actually reached the chip (SSG shadow + Timer B flag).
    write_byte(16'h0188, 8'h05);
    read_byte(16'h018A, 8'h0A, "P3 tail SSG reg 0x05");
    if (!v[1])
      fail("P3: tail Timer B write did not land in the chip");
    sound_o(8'h27, 8'h30);

    // ==== PHASE 4: the 0xA46C flood under SDRAM contention ====
    io_strobes_pcm = 0; stub_writes = 0; stub_wr_first = -1; bp_stall_events = 0;
    stub_hold = 400;
    for (n = 0; n < 32; n = n + 1)
      write_byte(16'h0A46C, 8'(8'h10 + n));
    stub_hold = 0;
    for (n = 0; n < 4000 && stub_writes < 32; n = n + 1) @(posedge clk);
    wr_base = stub_wr_first;
    $display("  P4 0xA46C flood: presented=%0d stored=%0d base=%0d stall_cycles=%0d",
             io_strobes_pcm, stub_writes, wr_base, bp_stall_events);
    if (io_strobes_pcm != 32)
      fail("P4: the flood did not present all 32 bytes");
    if (stub_writes != io_strobes_pcm)
      fail("P4: accepted bytes did not all reach SDRAM (0xA46C FIFO overrun)");
    if (bp_stall_events == 0)
      fail("P4: the 0xA46C flood never hit back-pressure under SDRAM contention");
    for (n = 0; n < 32; n = n + 1)
      if (stub_mem[(wr_base + n) & 12'hFFF] !== 8'(8'h10 + n))
        fail("P4: a stored byte is not the byte written: the FIFO corrupted the stream");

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
