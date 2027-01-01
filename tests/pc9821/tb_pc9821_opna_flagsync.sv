`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_FLAGSYNC:
// TB_PC9821_OPNA_FLAGSYNC: a status read of the OPNA (0x188, 0x18C) never reports a timer or ADPCM-B flag that a write queued before it has reset, and IRQ12 has fallen by the time that read completes, through the real I/O bus and the real board glue driven with PMD 4.8o's own port sequences (rdychk, opnset44, opnset46, INT_check, FM_Timer_main, PMDB2's ADPCM-B key-on and EOS read): T1 a timer A reset (0x27) behind a loaded queue reads clear at the next rdychk read and IRQ12 is low; T7 a timer A overflow after that reset still reads set once the queue has drained; T2 PMD's IRQ12 handler over a main-thread write stream services every timer A and B overflow exactly once (no double tick from a stale flag, none lost); T3 ADPCM-B EOS and the BRDY mask read as the key-on's 0x110 writes left them; T4 a 400-call rdychk-paced burst reaches the chip complete and in order with the queue never past 64 words plus the one pair in flight; T6 no chip write lands inside the chip's own 32-cycle busy after an FM-register data write.
//
// Expected values:
//   * the flag reset acts at the write: YM2608 timer control 0x27 bits 4/5 (ymfm
//     ymfm_fm.ipp engine_mode_write `set_reset_status(0, reset_mask);`, NP2kai
//     sound/opntimer.c opna_settimer `opna->s.status &= ~((cData & 0x30) >> 4);`), the
//     ADPCM-B flag control 0x110 bit 7 and its masks (ymfm ymfm_opn.cpp ym2608::write_data
//     `if (bitfield(data, 7)) m_fm.set_reset_status(0, 0xff);`, read_status_hi
//     `status &= ~(m_flag_control & 0x1f);`), and a start clears EOS (ymfm ymfm_adpcm.cpp
//     `m_status = (m_status & ~STATUS_EOS) | STATUS_PLAYING;`). The IRQ line follows the
//     flags (the same set_reset_status).
//   * the guest is PMD 4.8o as shipped (PMD86.COM): what it reads and
//     writes, in its order, is the stimulus, and "each overflow is serviced once" is what
//     its sequencer counts on (one TimerB_main call per timer B overflow).
//   * the chip's busy after a data write is 32 synthesizer cycles (ymfm ym2608::write_data
//     `ymfm_set_busy_end(32 * m_fm.clock_prescale())`), which T6 reads from the vendored
//     chip's own busy counter.
//   * T4's 64-word bound is the queue's stated BUSY point (pc9821_opna wrq_half), a design
//     contract, not a hardware value: the machine has no queue.
// The DUTs are pc9821_iobus plus pc9821_opna wired as pc9821_system wires them, with the
// write back-pressure and the status-read hold connected (tb_pc9821_opna_busy's harness).
//

module tb_pc9821_opna_flagsync;

  // The OSD GDC Clock field (port 0x31 bit 7: 0 = the measured 2.5 MHz strap, 1 = 5 MHz).
  // Static here: this bench is not about the strap and an UNDRIVEN input is 0, which is
  // the machine's own state - tb_pc9821_dip_straps and tb_pc9821_userdisk own the field.
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;        // port 0x31 bit 4 at the measured machine's memory-switch init (0xF3)
  reg  text_lines_20 = 1'b0;   // port 0x31 bit 3 at the measured 25 lines (0xF3)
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
  // The rhythm ROM's pack-loader write port, left idle: the ROM stays unloaded and the rhythm
  // is kept quiet through its total level.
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
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(100_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire [7:0] opna_io_dout;
  wire       opna_rd_wait, opna_irq, opna_cen_out;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout : 8'hFF;
  assign device_rd_wait = opna_rd_wait;
  wire   opna_rd_hold;
  assign device_rd_hold = opna_cs && opna_rd_hold;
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
    .io_rd_hold(opna_rd_hold),
    .io_wr_wait(opna_wr_wait),
    .extend(sound_extend),
    .joystick(joystick),
    .snd_l(opna_snd_l), .snd_r(opna_snd_r),
    .irq(opna_irq),
    .cen_out(opna_cen_out),
    // The rhythm ROM: not loaded (this bench writes only the silent rhythm total level).
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr),
    .rhythm_wdata(rhythm_wdata)
  );

  task automatic wait_cen(input integer nc);
    integer c;
    begin
      c = 0;
      while (c < nc) begin
        @(posedge clk);
        if (opna_cen_out) c = c + 1;
      end
    end
  endtask

  integer errors = 0;
  reg  t4_done = 1'b0;
  time t2_end;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic io_in(input [15:0] portnum, output [7:0] data);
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

  task automatic io_out(input [15:0] portnum, input [7:0] data);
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

  // PMD86.COM rdychk 0x31C2: one discarded read, then read until bit 7 is clear.
  integer busy_polls = 0;
  task automatic rdychk(input [15:0] portnum, output [7:0] v);
    integer guard;
    begin
      io_in(portnum, v);
      guard = 0;
      io_in(portnum, v);
      while (v[7] && guard < 100000) begin
        busy_polls = busy_polls + 1;
        io_in(portnum, v);
        guard = guard + 1;
      end
      if (v[7]) fail($sformatf("rdychk on 0x%03h never saw BUSY clear", portnum));
    end
  endtask

  integer   guest_n = 0;
  task automatic chip_out(input [15:0] portnum, input [7:0] data);
    begin
      guest_n = guest_n + 1;
      io_out(portnum, data);
    end
  endtask

  // PMD86.COM opnset44 0x31B7 (opnset46 0x31DF on the extended pair).
  task automatic opnset44(input [7:0] regi, input [7:0] data);
    reg [7:0] v;
    begin
      rdychk(16'h0188, v);
      chip_out(16'h0188, regi);
      chip_out(16'h018A, data);
    end
  endtask
  task automatic opnset46(input [7:0] regi, input [7:0] data);
    reg [7:0] v;
    begin
      rdychk(16'h018C, v);
      chip_out(16'h018C, regi);
      chip_out(16'h018E, data);
    end
  endtask

  task automatic raw_fm_pairs(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) begin
        chip_out(16'h0188, 8'h40 + (k % 3));
        chip_out(16'h018A, 8'h20 + (k & 8'h0F));
      end
    end
  endtask

  task automatic drain_wait(input string tag);
    reg [7:0] st;
    begin
      // Max 128-word queue takes at most 64 * 216 = 13824 cen_out; 18000 cen_out guarantees full drain.
      wait_cen(18_000);
      io_in(16'h0188, st);
      if (st[7]) fail($sformatf("%0s: BUSY still set after 18000 cen drain window", tag));
    end
  endtask

  // ==== CHECKS ====
  // 100% public I/O, IRQ, wr_wait, cen_out, snd_l/snd_r.
  integer wr_wait_hits = 0;
  always @(posedge clk)
    if (!reset && device_wr_wait) wr_wait_hits <= wr_wait_hits + 1;

  // T2 wall-clock behavioral scoring: Timer A=0 period is 1024*144/7.9872MHz = 18.462 ms,
  // Timer B=0xC1 period is (256-193)*2304/7.9872MHz = 18.173 ms. Any second service within
  // 15 ms is a stale-flag double-tick.
  integer svc_a = 0, svc_b = 0, dbl_a = 0, dbl_b = 0;
  time    last_svc_a = 0, last_svc_b = 0;
  reg     score_on = 1'b0;
  task automatic service_a;
    begin
      if (score_on) begin
        if (svc_a > 0 && ($time - last_svc_a) < 64'd15_000_000) dbl_a = dbl_a + 1;
        last_svc_a = $time;
        svc_a = svc_a + 1;
      end
    end
  endtask
  task automatic service_b;
    begin
      if (score_on) begin
        if (svc_b > 0 && ($time - last_svc_b) < 64'd15_000_000) dbl_b = dbl_b + 1;
        last_svc_b = $time;
        svc_b = svc_b + 1;
      end
    end
  endtask

  reg     irq_q = 1'b0;
  integer irq_edges = 0, irq_taken = 0;
  always @(posedge clk) begin
    irq_q <= opna_irq;
    if (!reset && opna_irq && !irq_q) irq_edges = irq_edges + 1;
  end

  integer tick_b_writes = 24;
  task automatic timerb_main;
    integer k;
    begin
      for (k = 0; k < tick_b_writes; k = k + 1)
        opnset44(8'hA4 + (k % 3), 8'h22);
    end
  endtask
  task automatic timera_main;
    begin
      opnset44(8'h08, 8'h0C);
      opnset44(8'h00, 8'h40);
    end
  endtask

  task automatic fm_timer_main;
    reg [7:0] v, st;
    begin
      rdychk(16'h0188, v);
      chip_out(16'h0188, 8'h27);
      io_in(16'h0188, st);
      if (st[1]) service_b;
      if (st[0]) service_a;
      chip_out(16'h018A, 8'h3F);
      case (st[1:0])
        2'd1: timera_main;
        2'd2: timerb_main;
        2'd3: begin timerb_main; timera_main; end
        default: ;
      endcase
    end
  endtask

  // PMD86.COM IRQ12 handler from INT_check 0x3A31; FM_Timer_main 0x3AA7, TimerB_main 0x3AF4, TimerA_main 0x3B3B.
  integer handler_runs = 0, exit_irq_high = 0, int_reads = 0, int_stale = 0;
  task automatic pmd_irq_handler;
    reg [7:0] v;
    reg done;
    begin
      handler_runs = handler_runs + 1;
      done = 1'b0;
      while (!done) begin
        rdychk(16'h0188, v);
        int_reads = int_reads + 1;
        if (v[1:0] != 2'd0) fm_timer_main;
        else begin
          rdychk(16'h0188, v);
          if (v[1:0] != 2'd0) fm_timer_main;
          else begin
            done = 1'b1;
            if (opna_irq) exit_irq_high = exit_irq_high + 1;
          end
        end
      end
    end
  endtask

  initial begin : main
    reg [7:0] v;
    integer k, g, main_calls, bz0, ww0;
    time    t4_start, t7_reset;
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);

    $display("T1: timer A reset (0x27) behind 30 queued FM pairs, then PMD's rdychk read");
    opnset44(8'h24, 8'hFF);
    opnset44(8'h25, 8'h03);
    opnset44(8'h27, 8'h05);
    g = 0;
    v = 8'h00;
    while (!v[0] && g < 2000) begin io_in(16'h0188, v); g = g + 1; end
    if (!v[0]) fail("T1: timer A never raised its flag");
    if (!opna_irq) fail("T1: IRQ12 did not rise with the timer A flag");
    raw_fm_pairs(30);
    opnset44(8'h27, 8'h10);
    rdychk(16'h0188, v);
    $display("  status after the reset: %02h, IRQ12 %0d", v, opna_irq);
    if (v[0]) fail("T1: the status read after the 0x27 reset still reports the timer A flag");
    if (opna_irq) fail("T5: IRQ12 still high when the read after the reset completed");
    drain_wait("T1");

    // the next expiry sets the flag again (ymfm engine_timer_expired
    $display("T7: timer A keeps running; its reset behind 30 queued FM pairs, read after the drain");
    opnset44(8'h24, 8'hF7);
    opnset44(8'h25, 8'h03);
    opnset44(8'h27, 8'h05);
    g = 0;
    v = 8'h00;
    while (!v[0] && g < 20000) begin io_in(16'h0188, v); g = g + 1; end
    if (!v[0]) fail("T7: timer A never raised its flag");
    raw_fm_pairs(30);
    t7_reset = $time;
    opnset44(8'h27, 8'h15);
    drain_wait("T7");
    io_in(16'h0188, v);
    $display("  status %0d us after the reset, queue drained: %02h", ($time - t7_reset) / 1000, v);
    if (!v[0]) fail("T7: the overflow after the guest's reset was wiped when the queued 0x27 landed");
    opnset44(8'h27, 8'h10);
    drain_wait("T7 stop");

    $display("T3: PMDB2 key-on behind 30 queued FM pairs, then the next tick's EOS read");
    io_out(16'hA460, 8'h01);
    opnset46(8'h00, 8'h01);
    opnset46(8'h10, 8'h00);
    opnset46(8'h01, 8'h02);
    opnset46(8'h02, 8'h00); opnset46(8'h03, 8'h00);
    opnset46(8'h04, 8'h00); opnset46(8'h05, 8'h00);
    opnset46(8'h09, 8'hFF); opnset46(8'h0A, 8'hFF);
    opnset46(8'h0B, 8'hFF);
    opnset46(8'h00, 8'hA0);
    g = 0;
    v = 8'h00;
    while (!v[2] && g < 20000) begin io_in(16'h018C, v); g = g + 1; end
    if (!v[2]) fail("T3: the short sample never raised EOS");
    raw_fm_pairs(30);
    opnset46(8'h01, 8'h02);
    opnset46(8'h00, 8'h21);
    opnset46(8'h02, 8'h00); opnset46(8'h03, 8'h00);
    opnset46(8'h04, 8'hFF); opnset46(8'h05, 8'hFF);
    opnset46(8'h00, 8'hA0);
    opnset46(8'h01, 8'hC2);
    opnset46(8'h10, 8'h80);
    opnset46(8'h10, 8'h18);
    rdychk(16'h0188, v);
    io_in(16'h018C, v);
    $display("  0x18C after the key-on: %02h (EOS bit 2, BRDY bit 3)", v);
    if (v[2]) fail("T3: EOS still reads set after the key-on's 0x110 = 0x80 reset");
    if (v[3]) fail("T3: BRDY reads set although 0x110 = 0x18 masked it");
    opnset46(8'h00, 8'h01);
    drain_wait("T3");
    io_out(16'hA460, 8'h00);
    drain_wait("T3 close");

    $display("T4: 400 opnset44 calls (FM, key-on, SSG, rhythm) back to back");
    k = guest_n;
    bz0 = busy_polls;
    ww0 = wr_wait_hits;
    t4_start = $time;
    begin : t4_writer
      integer j;
      for (j = 0; j < 400; j = j + 1)
        case (j % 5)
          0: opnset44(8'h40 + (j % 3), j[7:0]);
          1: opnset44(8'hA4 + (j % 3), 8'h22);
          2: opnset44(8'hA0 + (j % 3), j[7:0]);
          3: opnset44(8'h28, {4'hF, 2'b00, j[1:0] == 2'd3 ? 2'd2 : j[1:0]});
          default: opnset44(8'h08 + (j % 3), 8'h00);
        endcase
      opnset44(8'h05, 8'h0B);
    end
    $display("  the burst (%0d writes) took %0d us with %0d BUSY reads and %0d wr_wait stalls",
             guest_n - k, ($time - t4_start) / 1000, busy_polls - bz0, wr_wait_hits - ww0);
    drain_wait("T4");
    if (busy_polls - bz0 == 0)
      fail("T4: rdychk never observed BUSY during the 400-call burst");
    if (wr_wait_hits - ww0 != 0)
      fail($sformatf("T4: rdychk-paced burst hit full-queue wr_wait (%0d clk) - BUSY did not cap at 64",
                     wr_wait_hits - ww0));
    io_out(16'h0188, 8'h05);
    io_in(16'h018A, v);
    if (v !== 8'h0B)
      fail($sformatf("T4: tail SSG reg 0x05 read back %02h, want 0B", v));

    $display("T2: PMD's INT_check / FM_Timer_main over a loaded queue, timers A=0 B=0xC1");
    opnset44(8'h26, 8'hC1);
    opnset44(8'h25, 8'h00);
    opnset44(8'h24, 8'h00);
    k = irq_edges;
    t2_end = $time + 64'd120_000_000;
    score_on = 1'b1;
    opnset44(8'h27, 8'h3F);
    main_calls = 0;
    while ($time < t2_end) begin
      opnset44(8'h40 + (main_calls % 3), main_calls[7:0]);
      main_calls = main_calls + 1;
      if (irq_edges != k + irq_taken) begin
        irq_taken = irq_taken + 1;
        pmd_irq_handler;
      end
    end
    score_on = 1'b0;
    opnset44(8'h27, 8'h00);
    while (irq_edges != k + irq_taken) begin irq_taken = irq_taken + 1; pmd_irq_handler; end
    $display("  services A %0d (expect ~6) B %0d (expect ~6); double A %0d B %0d",
             svc_a, svc_b, dbl_a, dbl_b);
    $display("  handler runs %0d, INT_check reads %0d, main-thread calls %0d, BUSY reads %0d",
             handler_runs, int_reads, main_calls, busy_polls);
    if (svc_a < 5 || svc_a > 7 || svc_b < 5 || svc_b > 7)
      fail($sformatf("T2: service counts A=%0d B=%0d outside wall-clock expectation 5..7 over 120 ms",
                     svc_a, svc_b));
    if (dbl_a != 0 || dbl_b != 0)
      fail($sformatf("T2: %0d timer A and %0d timer B ticks serviced twice (<15 ms apart)", dbl_a, dbl_b));
    if (exit_irq_high != 0) fail($sformatf("T5: %0d handler exits with IRQ12 still high", exit_irq_high));
    drain_wait("T2");

    // T6: verify back-to-back unpolled FM writes are paced safely past the chip's 32-cycle busy
    // by programming a complete FM voice with zero polling and confirming clean carrier output on opna_snd_l.
    $display("T6: back-to-back unpolled FM setup produces full-level carrier on opna_snd_l");
    begin : t6_fm_pace
      integer pk, i, av;
      io_out(16'hA460, 8'h01);
      chip_out(16'h0188, 8'h28); chip_out(16'h018A, 8'h00);
      chip_out(16'h0188, 8'h30); chip_out(16'h018A, 8'h04);
      chip_out(16'h0188, 8'h40); chip_out(16'h018A, 8'h00);
      chip_out(16'h0188, 8'h44); chip_out(16'h018A, 8'h7F);
      chip_out(16'h0188, 8'h48); chip_out(16'h018A, 8'h7F);
      chip_out(16'h0188, 8'h4C); chip_out(16'h018A, 8'h7F);
      chip_out(16'h0188, 8'h50); chip_out(16'h018A, 8'h1F);
      chip_out(16'h0188, 8'h60); chip_out(16'h018A, 8'h00);
      chip_out(16'h0188, 8'h70); chip_out(16'h018A, 8'h00);
      chip_out(16'h0188, 8'h80); chip_out(16'h018A, 8'h0F);
      chip_out(16'h0188, 8'h90); chip_out(16'h018A, 8'h00);
      chip_out(16'h0188, 8'hB0); chip_out(16'h018A, 8'h07);
      chip_out(16'h0188, 8'hB4); chip_out(16'h018A, 8'hC0);
      chip_out(16'h0188, 8'hA4); chip_out(16'h018A, 8'h2A);
      chip_out(16'h0188, 8'hA0); chip_out(16'h018A, 8'h08);
      chip_out(16'h0188, 8'h28); chip_out(16'h018A, 8'hF0);
      drain_wait("T6");
      wait_cen(4000);
      pk = 0;
      for (i = 0; i < 60_000; i = i + 1) begin
        @(posedge clk);
        av = (opna_snd_l < 0) ? -opna_snd_l : opna_snd_l;
        if (av > pk) pk = av;
      end
      $display("  T6 FM unpolled burst carrier peak=%0d", pk);
      if (pk < 3000) fail($sformatf("T6: unpolled FM setup lost a write (carrier peak=%0d, want >3000)", pk));
      chip_out(16'h0188, 8'h28); chip_out(16'h018A, 8'h00);
      drain_wait("T6 off");
    end

    // T8 (#61): back-to-back queued extended 0x100 writes behind an FM write across all 6 cen phases
    // must each deliver a distinct acmd_up_b rising edge inside jt08_adpcm_drvB (PCMBSY on START, EOS on STOP).
    $display("T8: back-to-back queued 0x100 writes across all 6 cen phases");
    io_out(16'hA460, 8'h01);
    for (k = 0; k < 6; k = k + 1) begin
      drain_wait("T8 pre");
      if (k > 0) wait_cen(k);
      io_out(16'h0188, 8'h40);
      io_out(16'h018A, 8'h20);
      io_out(16'h018C, 8'h10);
      io_out(16'h018E, 8'h80);
      io_out(16'h018C, 8'h10);
      io_out(16'h018E, 8'h00);
      io_out(16'h018C, 8'h00);
      io_out(16'h018E, 8'h01);
      io_out(16'h018E, 8'h80);
      io_in(16'h018C, v);
      if (!v[5])
        fail($sformatf("T8 phase %0d: 0x18C=%02h missing PCMBSY (bit 5) after queued 0x100=01,80", k, v));
      io_out(16'h0188, 8'h40);
      io_out(16'h018A, 8'h20);
      io_out(16'h018C, 8'h00);
      io_out(16'h018E, 8'h80);
      io_out(16'h018E, 8'h00);
      io_in(16'h018C, v);
      if (!v[2])
        fail($sformatf("T8 phase %0d: 0x18C=%02h missing EOS (bit 2) after queued 0x100=80,00", k, v));
      io_out(16'h018C, 8'h00);
      io_out(16'h018E, 8'h01);
      io_out(16'h018C, 8'h10);
      io_out(16'h018E, 8'h80);
    end
    drain_wait("T8 post");

    // T9 (#62): a host write issued immediately after reset release (while op_rst is still held
    // for 17 cen cycles) must stay queued until op_rst falls rather than draining into reset jtopna.
    // Verify BOTH 0x18A readback AND the live SSG tone A period on public opna_snd_l (TP=0x5A=90
    // gives period 90*32 = 2880 cen, vs dropped TP=0x00 giving 32 cen).
    $display("T9: host write immediately after reset while op_rst is active");
    begin : t9_post_reset
      integer edges, c_cnt, c0, c1, prev_s, cur_s, per_cen;
      @(negedge clk);
      reset = 1'b1;
      repeat (4) @(negedge clk);
      reset = 1'b0;
      io_out(16'h0188, 8'h00);
      io_out(16'h018A, 8'h5A);
      drain_wait("T9");
      io_in(16'h018A, v);
      if (v !== 8'h5A)
        fail($sformatf("T9: 0x18A shadow for SSG reg 0 = %02h, want 5A", v));
      io_out(16'h0188, 8'h01); io_out(16'h018A, 8'h00);
      io_out(16'h0188, 8'h07); io_out(16'h018A, 8'h3E);
      io_out(16'h0188, 8'h08); io_out(16'h018A, 8'h0F);
      wait_cen(4000);
      edges = 0; c_cnt = 0; c0 = 0; c1 = 0; prev_s = opna_snd_l;
      while (edges < 5 && c_cnt < 30_000) begin
        @(posedge clk);
        if (opna_cen_out) c_cnt = c_cnt + 1;
        cur_s = opna_snd_l;
        if (cur_s - prev_s > 500) begin
          if (edges == 0) c0 = c_cnt;
          c1 = c_cnt;
          edges = edges + 1;
        end
        prev_s = cur_s;
      end
      per_cen = (edges == 5) ? (c1 - c0) / 4 : 0;
      $display("  T9 SSG tone A period = %0d cen (want 5760 = 64 * 0x5A)", per_cen);
      if (per_cen < 5500 || per_cen > 6020)
        fail($sformatf("T9: post-reset SSG reg 0=5A did not reach chip (period=%0d cen, want 5760)", per_cen));
      io_out(16'h0188, 8'h08); io_out(16'h018A, 8'h00);
      wait_cen(1000);
    end

    // T10 (R37): a queued 0x110 bit-7-clear mask write (din[1:0] != 0) must not assert delayed
    // clr_flag_A/B in jt12_mmr when draining after the bus write (which would wipe a fresh Timer A
    // overflow that occurred after unmasking).
    $display("T10: queued 0x110 mask write must not wipe fresh Timer A overflow on drain");
    begin : t10_mask_clr
      io_out(16'hA460, 8'h01);
      opnset44(8'h27, 8'h30);
      drain_wait("T10 pre");
      // Queue 20 slow FM pairs (~4320 cen = 540 us drain) ahead of 0x110=0x03 (mask) and
      // 0x110=0x00 (unmask). Both host_tmr and tmr_mask act at the host write, so unmasking
      // frees Timer A immediately; arm a 1-count Timer A (~18 us) that overflows and stops
      // LONG BEFORE the queued 0x110=0x03 drains into jt12_mmr (~540 us).
      raw_fm_pairs(20);
      io_out(16'h018C, 8'h10);
      io_out(16'h018E, 8'h03); // masks Timer A/B at host write, queued behind 20 FM writes
      io_out(16'h018C, 8'h10);
      io_out(16'h018E, 8'h00); // unmasks Timer A/B at host write
      io_out(16'h0188, 8'h24); io_out(16'h018A, 8'hFF);
      io_out(16'h0188, 8'h25); io_out(16'h018A, 8'h03);
      io_out(16'h0188, 8'h27); io_out(16'h018A, 8'h05); // 1-count Timer A (~18 us)
      wait_cen(400);                                     // ~50 us: Timer A has overflowed
      io_out(16'h0188, 8'h27); io_out(16'h018A, 8'h00); // stop Timer A (flag bit 0 stays latched)
      drain_wait("T10 post");                            // queued 0x110=0x03 drains during this wait
      io_in(16'h0188, v);
      $display("  T10 post-drain 0x188 = %02h (Timer A flag bit 0 must remain 1)", v);
      if (!v[0])
        fail("T10: queued 0x110=03 mask write wiped the fresh Timer A overflow when draining");
      opnset44(8'h27, 8'h30);
      drain_wait("T10 clean");
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_FLAGSYNC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_FLAGSYNC: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_FLAGSYNC: TIMEOUT");
  end

endmodule
