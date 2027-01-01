`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-98 BUS MOUSE (pc9821_mouse behind pc9821_iobus's 0x7FD9-0x7FDF/0xBFDB decode) against NP2kai io/mouseif.c: the power-up read-back composes to 0xEF (buttons 0xE0 with the latch_x = -1 reset nibble, mouseif_reset:325-326), a 0x7FDF MODE WRITE resets the Port C latch to 0 (mouseif_o7fdf's setportc(0), :197-216 - unambiguous in NP2kai and identical in qemu-pc98's hw/input/pc98-mouse.c), PS/2 packets accumulate into the X/Y delta counters with Y NEGATED (PS/2 up-positive vs the PC-98 down-positive counter, sdl/mousemng.c:229-234) and portc bits 7/6/5 select latch-vs-live, axis and nibble (i7fd9:239-271), the Port C low nibble is 0x08 | three strap bits DERIVED from the live software-DIP store rather than a constant (mouseif.c:296-303 computes bit 2 from dipsw[2] bit 7 and bits 1:0 from ~dipsw[0] bits 5:4; over the measured power-up image 0x841E = 0x7C / 0x8E1E = 0x49 all three are 0, so the power-up 0x7FDD read is 0xF8 - the old hardcoded 0x03 strap answered 0xFB, a nibble no power-up bank yields), the buttons read as active-low L/M/R at bits 7/6/5 (mousemng.h + MAME's bit map; middle PRESSED is the one MAME-only behaviour and is NOTE'd, not silently claimed), the latch edge clamps to [-128,127] and arms the four-read overflow guard (setportc:142-163, i7fd9:253-266: +496 reads nibble F clamped for four reads and then nibble 0 wrapped - software ASSUMES the overflow), and IRQ13 pulses every (SYS_CLOCK_HZ/120) << timing clk with the 0xBFDB timing field (mouseint:131-140 + mouseif_obfdb:309-312; the 120 Hz base qemu and MAME agree on), silenced by INT# and re-armed by its falling edge (setportc:164-173). The R4 packet/latch coincidence merge is swept across the latch write with the same-cycle hit counted and asserted. FAIL-FIRST: the file connects no NEW port (pc9821_iobus by .*, ps2_mouse/mouse_irq joining the existing nets), so the same file builds against the pre-change pc9821_iobus.sv and every section fails there (0xE0 not 0xEF, no Port C reset, the strap nibble 0x0B where the store's bytes give 0x08, frozen deltas/buttons, no guard, mouse_irq never pulses). With Port C's upper half an input and the lower half an output, the 0x7FDD read is the latch masked to 0x1F (bit 4, INT#, survives). A reset while hps_io still holds a packet with bit 24 set comes out in mouseif_reset's state (0x7FD9 = 0xEF, the live X counter 0: no replay of the held packet, since hps_io flips bit 24 only on a new packet, sys/hps_io.sv) and the next new packet still counts. Port B as an input reads 0xFF at power-up and after the mode words 92, 82 and 9B, as the Xe10 reads it (docs/probes/KIT15-XE10-DMAMS2.TXT:26, :32), not NP2kai's 0x40 (FAIL-FIRST: 0x40).

module tb_pc9821_mouse;
  localparam [31:0] CLK_HZ = 32'd48_000_000;
  localparam integer BASE_PERIOD = CLK_HZ / 120;
  localparam integer T1_PERIOD   = BASE_PERIOD * 2;
  localparam integer T2_PERIOD   = BASE_PERIOD * 4;
  localparam integer T3_PERIOD   = BASE_PERIOD * 8;
  // docs/probes/D3-XE10-MOUI.TXT:31-43: 2 ARTIC ticks (2 / 307200 s ~= 6.51 us) low dip per tick.
  localparam integer DIP_CYCLES  = CLK_HZ / 153_600;

  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire beep_mute;
  wire [1:0] beep_vol;

  reg clk = 0;
  always #10.4167 clk = ~clk;

  reg reset = 1;
  reg triple_fault_reset = 0;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0]  cpu_be = 0;
  reg        cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg [7:0]  debug_status = 8'hA5;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  reg [7:0]  device_io_dout = 8'hC3;
  reg        device_rd_wait = 1'b0;
  reg        egc_gate = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire       sdip_seed_pulse;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  wire  [3:0] top_bank;
  wire        sound_extend;
  wire  [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire        ide_rom_enable, bios_ram_gate, a20_enable, cpu_reset_req;
  wire ide_ram_gate;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire  [7:0] post_code;
  wire        post_write;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire  [3:0] dbg_gate;
  wire  [7:0] dbg_itf_stage;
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
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;

  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;

  reg  [24:0] ps2_mouse = 25'd0;
  wire        mouse_irq;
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

  // ==== DUT ====
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SDIP_WRITES_ENABLED(1), .SYS_CLOCK_HZ(CLK_HZ)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  integer errors = 0, cases = 0;
  integer collision_hits = 0;

  // ==== CHECKS ====
  task automatic wr(input [15:0] portnum, input [7:0] data);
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

  task automatic rd1(input [15:0] portnum, output [7:0] data);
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

  task automatic rd_is(input [15:0] portnum, input [7:0] want, input [8*80-1:0] what);
    reg [7:0] got;
    begin
      cases = cases + 1;
      rd1(portnum, got);
      if (got !== want) begin
        $display("MISMATCH %0s: port %04x read %02x, expected %02x", what, portnum, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = %02x", what, got);
    end
  endtask

  // Packet layout: sys/hps_io.sv:412-414 `1: ps2_mouse[7:0]   <= io_din[7:0];`; sign bits in byte 0 per Main_MiSTer user_io_mouse.
  task automatic packet(input [7:0] dxb, input [7:0] dyb, input [2:0] btn);
    begin
      @(negedge clk);
      ps2_mouse = {~ps2_mouse[24], dyb, dxb, 2'b00, dyb[7], dxb[7], 1'b1, btn};
    end
  endtask

  task automatic fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer cyc = 0;
  always @(posedge clk) cyc = cyc + 1;

  task automatic wait_rise(input integer max_cyc, output integer at_cyc, output bit ok);
    integer guard;
    reg prev;
    begin
      guard = 0;
      ok = 1'b0;
      @(negedge clk);
      prev = mouse_irq;
      while (guard < max_cyc) begin
        @(negedge clk);
        guard = guard + 1;
        if (mouse_irq && !prev) begin
          at_cyc = cyc;
          ok = 1'b1;
          guard = max_cyc;
        end
        prev = mouse_irq;
      end
      if (!ok) at_cyc = cyc;
    end
  endtask

  task automatic wait_dip(input integer max_cyc, output integer fall_cyc, output integer rise_cyc, output bit ok);
    integer guard;
    begin
      guard = 0;
      ok = 1'b0;
      fall_cyc = -1;
      rise_cyc = -1;
      while (mouse_irq && guard < max_cyc) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (mouse_irq) begin
        ok = 1'b0;
      end else begin
        fall_cyc = cyc;
        while (!mouse_irq && guard < max_cyc) begin
          @(negedge clk);
          guard = guard + 1;
        end
        if (!mouse_irq) begin
          ok = 1'b0;
        end else begin
          rise_cyc = cyc;
          ok = 1'b1;
        end
      end
    end
  endtask

  reg ps2_tog_b = 0;
  reg pkt_seen_d = 0;
  wire pkt_seen = ps2_mouse[24] != ps2_tog_b;
  always @(posedge clk) begin
    ps2_tog_b  <= ps2_mouse[24];
    pkt_seen_d <= pkt_seen;
  end
  // dbg_last_io_stb/wr/addr register the exact byte-commit cycle, so delay pkt_seen by 1 cycle to match.
  wire collide = pkt_seen_d && dbg_last_io_stb && dbg_last_io_wr && (dbg_last_io_addr == 16'h7FDD);
  always @(posedge clk) if (collide) collision_hits = collision_hits + 1;

  integer k, a, b, p1, p2, f1, f2, r1, r2, t_en;
  integer quiet, low_cnt, rise_cnt;
  bit     ok_ev;
  reg     prev_irq;
  reg [7:0] v;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // docs/probes/D3-XE10-MOUI.TXT:29,31: IRQ13 is low out of reset before first tick.
    cases = cases + 1;
    if (mouse_irq !== 1'b0) begin
      $display("MISMATCH post-reset mouse_irq=%b, expected 0", mouse_irq);
      errors = errors + 1;
    end else $display("ok       post-reset mouse_irq = 0");

    // ==== 1. power-up read-back (mouseif_reset:317-330) ====================
    rd_is(16'h7FD9, 8'hEF, "power-up 7FD9 = buttons|nibble of latch -1");
    // docs/probes/KIT15-XE10-DMAMS2.TXT:26 `7fdb=FF` with the BIOS's mode and :32 `m92=FF m82=FF m9b=FF`:
    // with Port B an input the Xe10 reads FF, not NP2kai's 0x40 (mouseif.c:282).
    rd_is(16'h7FDB, 8'hFF, "power-up 7FDB = 0xFF (B is an input)");
    rd_is(16'h7FDD, 8'hF8, "power-up 7FDD = masked latch | 0x08 | the power-up strap 0x00");
    rd_is(16'h7FDF, 8'hFF, "0x7FDF control word reads open bus");

    // ==== 2. the mode write resets the Port C latch (mouseif_o7fdf) ========
    wr(16'h7FDD, 8'hB5);
    rd_is(16'h7FDD, 8'hB8, "7FDD round-trips the 0xB5 latch high nibble");
    wr(16'h7FDF, 8'h93);
    rd_is(16'h7FDD, 8'h08, "the mode write RESETS the Port C latch");
    wr(16'h7FDF, 8'h92); rd_is(16'h7FDB, 8'hFF, "7FDB after mode 92 (KIT15 DMAMS2 m92=FF)");
    wr(16'h7FDF, 8'h82); rd_is(16'h7FDB, 8'hFF, "7FDB after mode 82 (KIT15 DMAMS2 m82=FF)");
    wr(16'h7FDF, 8'h9B); rd_is(16'h7FDB, 8'hFF, "7FDB after mode 9B (KIT15 DMAMS2 m9b=FF)");
    wr(16'h7FDF, 8'h93);
    // With Port C's UPPER half an input (mode bit 3) and the lower half an output the read is the
    // latch masked to 0x1F - bit 4 (INT#) survives (mouseif_i7fdd, mouseif.c:296-303 as the
    // header of pc9821_mouse.sv reads it): mode 0x98, latch 0xB5 -> 0x15.
    wr(16'h7FDF, 8'h98);
    wr(16'h7FDD, 8'hB5);
    rd_is(16'h7FDD, 8'h15, "C-upper input: the Port C read is the latch masked to 0x1F");
    wr(16'h7FDF, 8'h93);
    wr(16'h7FDF, 8'h09);

    // ==== 3. deltas, the nibble mux, and the three buttons =================
    wr(16'h7FDD, 8'h10);
    packet(8'h37, 8'h25, 3'b011);
    rd_is(16'h7FD9, 8'h47, "live X low nibble + button nibble");
    wr(16'h7FDD, 8'h30);
    rd_is(16'h7FD9, 8'h43, "live X high nibble");
    wr(16'h7FDD, 8'h50);
    rd_is(16'h7FD9, 8'h4B, "live Y low nibble (PS/2 +Y -> PC-98 -Y)");
    wr(16'h7FDD, 8'h70);
    rd_is(16'h7FD9, 8'h4D, "live Y high nibble");
    wr(16'h7FDD, 8'h10);
    packet(8'h00, 8'h00, 3'b000);
    rd_is(16'h7FD9, 8'hE7, "buttons all released read 1110 (L/M/R active low)");
    packet(8'h00, 8'h00, 3'b100);
    cases = cases + 1;
    rd1(16'h7FD9, v);
    $display("NOTE     middle pressed reads %02x (bit 6 clear = MAME-sourced ONLY)", v);
    if ((v & 8'hF0) !== 8'hA0) begin
      $display("MISMATCH middle button: 7FD9 upper nibble %02x, expected A0", v[7:4]);
      errors = errors + 1;
    end
    // L and R ALONE: the L+R pair below reads the same with the two lines swapped, so
    // each is pressed by itself (NP2kai sdl/mousemng.h:1 `uPD8255A_LEFTBIT = 0x80,
    // uPD8255A_RIGHTBIT = 0x20`; hps_io [0] = left, [1] = right).
    packet(8'h00, 8'h00, 3'b001);
    rd_is(16'h7FD9, 8'h67, "left alone clears bit 7 only (LEFTBIT 0x80)");
    packet(8'h00, 8'h00, 3'b010);
    rd_is(16'h7FD9, 8'hC7, "right alone clears bit 5 only (RIGHTBIT 0x20)");
    packet(8'h00, 8'h00, 3'b011);
    rd_is(16'h7FD9, 8'h47, "buttons L+R pressed read 0100");

    // ==== 4. the latch edge: clamp, clear, read-back =======================
    packet(8'h7C, 8'h7C, 3'b011);
    packet(8'h7C, 8'h7C, 3'b011);
    wr(16'h7FDD, 8'h90);
    rd_is(16'h7FD9, 8'h4F, "latched X = 127 (clamped): low nibble");
    wr(16'h7FDD, 8'hB0);
    rd_is(16'h7FD9, 8'h47, "latched X = 127 (clamped): high nibble");
    wr(16'h7FDD, 8'hD0);
    rd_is(16'h7FD9, 8'h40, "latched Y = -128 (clamped): low nibble");
    wr(16'h7FDD, 8'hF0);
    rd_is(16'h7FD9, 8'h48, "latched Y = -128 (clamped): high nibble");
    wr(16'h7FDD, 8'h10);
    rd_is(16'h7FD9, 8'h40, "the live counters cleared at the latch edge");

    // ==== 5. the limitcounter read guard (mouseif.c:253-266) ===============
    wr(16'h7FDD, 8'h90);
    wr(16'h7FDD, 8'h10);
    packet(8'h7C, 8'h00, 3'b011);
    packet(8'h7C, 8'h00, 3'b011);
    packet(8'h7C, 8'h00, 3'b011);
    packet(8'h7C, 8'h00, 3'b011);
    rd_is(16'h7FD9, 8'h4F, "guard read 1: clamped 127, nibble F");
    rd_is(16'h7FD9, 8'h4F, "guard read 2: clamped 127, nibble F");
    rd_is(16'h7FD9, 8'h4F, "guard read 3: clamped 127, nibble F");
    rd_is(16'h7FD9, 8'h4F, "guard read 4: clamped 127, nibble F");
    rd_is(16'h7FD9, 8'h40, "guard expired: the WRAPPED 0x1F0 passes, nibble 0");

    // ==== 6. Xe10 IRQ13: free-running timer, level with 2-ARTIC-tick dips ==
    // docs/probes/D3-XE10-MOUI.TXT:29-47: low out of reset, free-running phase,
    // high level with ~6.51 us (2 ARTIC ticks) low dip at each tick, holds high
    // across disable, 0x7FD9 read does not clear IRQ13, 4 rates at 0xBFDB.
    wr(16'hBFDB, 8'h00);
    wr(16'h7FDF, 8'h09);
    // Advance 1.5 free-running 120 Hz periods while disabled so any stale arm has expired;
    // IRQ13 must remain low before the first enabled tick.
    cases = cases + 1;
    quiet = 0;
    repeat (BASE_PERIOD + BASE_PERIOD / 2) begin
      @(negedge clk);
      if (mouse_irq !== 1'b0) quiet = quiet + 1;
    end
    if (quiet != 0) begin
      $display("MISMATCH pre-first-tick irq: high for %0d cycles while INT# disabled", quiet);
      errors = errors + 1;
    end else $display("ok       pre-first-tick irq stayed 0 while INT# disabled");

    // 6a. Free-running phase: enabling mid-period produces first rise at remaining phase,
    //     not a full BASE_PERIOD after enable (D3-XE10-MOUI.TXT:31 e=1074 < 2560).
    wr(16'h7FDF, 8'h08);
    t_en = cyc;
    wait_rise(BASE_PERIOD + DIP_CYCLES + 1000, p1, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (p1 - t_en) >= (BASE_PERIOD - BASE_PERIOD / 4)) begin
      $display("MISMATCH free-running first rise: ok=%b dt=%0d (want < %0d, full period %0d)",
               ok_ev, p1 - t_en, BASE_PERIOD - BASE_PERIOD / 4, BASE_PERIOD);
      errors = errors + 1;
    end else $display("ok       free-running first rise dt=%0d clk (< %0d)", p1 - t_en, BASE_PERIOD);

    // 6b. High level between ticks + exact DIP_CYCLES low dip + exact BASE_PERIOD.
    wait_dip(BASE_PERIOD + 1000, f1, p2, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (f1 - p1) != (BASE_PERIOD - DIP_CYCLES) || (p2 - f1) != DIP_CYCLES || (p2 - p1) != BASE_PERIOD) begin
      $display("MISMATCH timing=0 level/dip: ok=%b high=%0d (want %0d), dip=%0d (want %0d), period=%0d (want %0d)",
               ok_ev, f1 - p1, BASE_PERIOD - DIP_CYCLES, p2 - f1, DIP_CYCLES, p2 - p1, BASE_PERIOD);
      errors = errors + 1;
    end else $display("ok       timing=0 high=%0d dip=%0d period=%0d clk", f1 - p1, p2 - f1, p2 - p1);

    // 6c. 0x7FD9 read does NOT clear IRQ13 (D3-XE10-MOUI.TXT:47 RD a=B0 b=B0 c=B0).
    rd1(16'h7FD9, v);
    cases = cases + 1;
    if (mouse_irq !== 1'b1) begin
      $display("MISMATCH 0x7FD9 read lowered mouse_irq (got %b, want 1)", mouse_irq);
      errors = errors + 1;
    end else $display("ok       0x7FD9 read leaves mouse_irq high");

    // 6d. Level stays high across disable (ctl[4]=1) with no dips, while timer keeps free-running
    //     (D3-XE10-MOUI.TXT:33 l0=20 across 20 ms disable, then random-phase dip).
    wr(16'h7FDF, 8'h09);
    low_cnt = 0;
    repeat (2 * BASE_PERIOD + BASE_PERIOD / 3) begin
      @(negedge clk);
      if (mouse_irq !== 1'b1) low_cnt = low_cnt + 1;
    end
    cases = cases + 1;
    if (low_cnt != 0) begin
      $display("MISMATCH irq during disable: dropped low %0d cycles (want steady high)", low_cnt);
      errors = errors + 1;
    end else $display("ok       irq held high across 2.33-period disable");

    wr(16'h7FDF, 8'h08);
    t_en = cyc;
    wait_dip(BASE_PERIOD + 1000, f1, r1, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (r1 - t_en) >= (BASE_PERIOD - BASE_PERIOD / 5) || (r1 - f1) != DIP_CYCLES) begin
      $display("MISMATCH re-enable free-running dip: ok=%b dt=%0d (want < %0d), dip=%0d (want %0d)",
               ok_ev, r1 - t_en, BASE_PERIOD - BASE_PERIOD / 5, r1 - f1, DIP_CYCLES);
      errors = errors + 1;
    end else $display("ok       re-enable free-running dip dt=%0d dip=%0d clk", r1 - t_en, r1 - f1);

    // 6e. All four 0xBFDB rates: timing=1 (60 Hz), timing=2 (30 Hz), timing=3 (15 Hz)
    //     (timing=0 120 Hz already verified in 6b).
    wr(16'hBFDB, 8'h01);
    wait_dip(T1_PERIOD + 1000, f1, r1, ok_ev);
    wait_dip(T1_PERIOD + 1000, f2, r2, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (r2 - r1) != T1_PERIOD || (r2 - f2) != DIP_CYCLES) begin
      $display("MISMATCH timing=1 (60 Hz): ok=%b period=%0d (want %0d), dip=%0d (want %0d)",
               ok_ev, r2 - r1, T1_PERIOD, r2 - f2, DIP_CYCLES);
      errors = errors + 1;
    end else $display("ok       timing=1 (60 Hz) period=%0d dip=%0d clk", r2 - r1, r2 - f2);

    wr(16'hBFDB, 8'h02);
    wait_dip(T2_PERIOD + 1000, f1, r1, ok_ev);
    wait_dip(T2_PERIOD + 1000, f2, r2, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (r2 - r1) != T2_PERIOD || (r2 - f2) != DIP_CYCLES) begin
      $display("MISMATCH timing=2 (30 Hz): ok=%b period=%0d (want %0d), dip=%0d (want %0d)",
               ok_ev, r2 - r1, T2_PERIOD, r2 - f2, DIP_CYCLES);
      errors = errors + 1;
    end else $display("ok       timing=2 (30 Hz) period=%0d dip=%0d clk", r2 - r1, r2 - f2);

    wr(16'hBFDB, 8'h03);
    wait_dip(T3_PERIOD + 1000, f1, r1, ok_ev);
    wait_dip(T3_PERIOD + 1000, f2, r2, ok_ev);
    cases = cases + 1;
    if (!ok_ev || (r2 - r1) != T3_PERIOD || (r2 - f2) != DIP_CYCLES) begin
      $display("MISMATCH timing=3 (15 Hz): ok=%b period=%0d (want %0d), dip=%0d (want %0d)",
               ok_ev, r2 - r1, T3_PERIOD, r2 - f2, DIP_CYCLES);
      errors = errors + 1;
    end else $display("ok       timing=3 (15 Hz) period=%0d dip=%0d clk", r2 - r1, r2 - f2);

    // 6f. Disabling INT# mid-dip produces no spurious rising edge while disabled.
    wr(16'hBFDB, 8'h00);
    while (mouse_irq) @(negedge clk);
    wr(16'h7FDF, 8'h09);
    rise_cnt = 0;
    @(negedge clk);
    prev_irq = mouse_irq;
    repeat (2 * BASE_PERIOD) begin
      @(negedge clk);
      if (mouse_irq && !prev_irq) rise_cnt = rise_cnt + 1;
      prev_irq = mouse_irq;
    end
    cases = cases + 1;
    if (rise_cnt != 0) begin
      $display("MISMATCH mid-dip disable produced %0d rising edge(s) while disabled", rise_cnt);
      errors = errors + 1;
    end else $display("ok       mid-dip disable produced 0 rising edges while disabled");
    wr(16'h7FDF, 8'h08);
    wait_rise(BASE_PERIOD + DIP_CYCLES + 1000, p1, ok_ev);
    cases = cases + 1;
    if (!ok_ev || mouse_irq !== 1'b1) begin
      $display("MISMATCH post-mid-dip re-enable did not recover high level (ok=%b irq=%b)", ok_ev, mouse_irq);
      errors = errors + 1;
    end else $display("ok       post-mid-dip re-enable recovered high level");
    wr(16'h7FDF, 8'h09);

    // ==== 7. the packet/latch coincidence (R4 merge) =======================
    for (k = 0; k < 9; k = k + 1) begin
      wr(16'h7FDD, 8'h90);
      wr(16'h7FDD, 8'h10);
      fork
        begin
          wr(16'h7FDD, 8'h90);
        end
        begin
          repeat (k) @(negedge clk);
          packet(8'h01, 8'h00, 3'b011);
        end
      join
      rd1(16'h7FD9, v);
      a = v & 8'h0F;
      wr(16'h7FDD, 8'h10);
      rd1(16'h7FD9, v);
      b = v & 8'h0F;
      cases = cases + 1;
      if ((a + b) != 1 || a > 1 || b > 1) begin
        $display("MISMATCH coincidence k=%0d: latch %0d + live %0d != one packet", k, a, b);
        errors = errors + 1;
      end else $display("ok       coincidence k=%0d: latch %0d + live %0d = 1", k, a, b);
    end
    cases = cases + 1;
    if (collision_hits < 1) begin
      $display("MISMATCH coincidence sweep never hit the same cycle (%0d hits)", collision_hits);
      errors = errors + 1;
    end else $display("ok       the sweep hit the edge/packet same cycle %0d time(s)", collision_hits);

    // ==== 8. the Port C DIP strap nibble (mouseif.c:296-303) ==============
    wr(16'h7FDD, 8'h00);
    rd_is(16'h7FDD, 8'h08, "power-up strap = 0x08 (the 0x7C/0x49 image gives 0x00)");
    wr(16'h8F1F, 8'h80);
    wr(16'h841E, 8'h0C);
    rd_is(16'h7FDD, 8'h0B, "a 0x841E write moves Port C bits 1:0 live");
    wr(16'h841E, 8'h3C);
    rd_is(16'h7FDD, 8'h08, "...and back: the strap is ~dipsw[0] bits 5:4");
    wr(16'h8E1E, 8'h10);
    rd_is(16'h7FDD, 8'h0C, "a 0x8E1E write moves Port C bit 2 live");
    wr(16'h8F1F, 8'hC0);
    // With bank B selected the strap stays bank A's: the Xe10 reads 0x7FDD = 18 under 0x8F1F = C0 while 0x871E
    // reads bank B's 80 (docs/probes/LNX-XE10-BEEPSTRAP.TXT:80 `O 0x18`, :88 `O 0x80`).
    rd_is(16'h7FDD, 8'h0C, "the strap does not follow the bank select: bank B keeps bank A's 0x0C");
    wr(16'h8F1F, 8'h80);
    rd_is(16'h7FDD, 8'h0C, "and bank A again reads its stored bytes");

    // ==== 9. a reset with a stale packet held (mouseif_reset:317-330) =====
    if (ps2_mouse[24] == 1'b1) packet(8'h00, 8'h00, 3'b000);
    packet(8'h37, 8'h00, 3'b001);
    if (ps2_mouse[24] !== 1'b1) fail("section 9 setup: bit 24 is not 1 for the reset");
    @(negedge clk); reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    rd_is(16'h7FD9, 8'hEF, "after reset with a held packet: buttons released, latch -1 (no replay)");
    wr(16'h7FDD, 8'h10);
    rd_is(16'h7FD9, 8'hE0, "after reset with a held packet: the live X counter is 0");
    packet(8'h05, 8'h00, 3'b000);
    rd_is(16'h7FD9, 8'hE5, "the first new packet after reset still counts");

    // ==== VERDICT ====
    $display("NOTE tb_pc9821_mouse: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_MOUSE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MOUSE: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #800_000_000;
    $fatal(1, "TB_PC9821_MOUSE: TIMEOUT");
  end

endmodule
