`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_STATUS_PAN: the YM2608 glue's Speak Board reads and pan hold against NP2kai cbus/boardspb.c, the board's highest-ranked software reference, and the Xe10 for the -86, with MAME bus/pc98_cbus/speakboard.cpp and ymfm (rank 5) named where they disagree: (1) 0x188 reads the merged status, the timer flags OR the ADPCM flags, the same byte as 0x18C (boardspb.c spb_i188 `return opna_readExtendedStatus(...)` for both 0x188 and 0x18C, sound/opna.c opna_readExtendedStatus `adpcm_status(&opna->adpcm) | opna->s.status`; the Xe10's own status shows BRDY with A1 = 0 too, docs/probes/KIT1-XE10-OPNA.TXT STATUS3 `A0 ... 0188=0A 018C=0A`; MAME maps 0x188 to ym2608 read, whose A1 = 0 status is the timer flags and BUSY alone, ymfm_opn.cpp ym2608::read_status): BRDY (bit 3) idle and EOS (bit 2) after a memory write to the stop address show at 0x188, and the Timer A flag shows at both, and after a 0x110 <- 80 flag reset 0x188 no longer shows EOS (sound/adpcmc.c `if (value & 0x80) { ad->status = 0; }`); with the -86 0x188 is the timer flags and, in bits 3:2, the EOS and BRDY bits of the last 0x18C read made with the extension open, not the live ADPCM flags, before and after that reset (docs/probes/KIT1-XE10-OPNA.TXT `C0 0188=00 018C=08` after B1's 018C=00; docs/probes/XAUTO2-XE10-OPNIRQ1.TXT; NP2kai cbus/board86.c opna_i188 `return g_opna[0].s.status;` has the timer flags alone); (2) the pan reaches the chip as the guest wrote it, with the Speak Board as with the -86, so the net stereo is not reversed: NP2kai's OPNA_HAS_VR register swap (sound/opna.c `case 0x40: case 0x80: cData ^= 0xc0;`) is undone by its default output reverse (sound/fmboard.c `cross ^= pConfig->spb_x;` with pccore.c's spb_x = 1, `soundmng_setreverse((pConfig->snd_x ^ cross) & 0x1);`) and MAME routes the chip's outputs 1 and 2 to left and right: data writes of 0x40, 0x80, 0xC0 and 0x00 to FM 0xB4-0xB7 in either bank, rhythm 0x18-0x1D and ADPCM-B control 2 (extended 0x01) reach the chip unchanged, and a keyed FM note panned left (0xB4 = 0x80) sounds on snd_l alone and panned right (0x40) on snd_r alone; (3) with the Speak Board 0x18A reads back the base-bank register file (spb_i18a, opna_readRegister `return opna->s.reg[nAddress];`): after reset 0x30 reads FF, 0xB5 C0, 0x20 00 and 0xFF 01 (opna_reset's image), a written register reads its own byte after another register was selected and written and opna_reset's byte again after a reset (a select written as the reset lifts waits out the shadow's reset sweep), and a 0x18E read with an extended select other than 0x08 and 0x0F answers the entry the BASE select names (spb_i18e `return g_opna[opna_idx].s.reg[g_opna[opna_idx].s.addrl];`); ymfm answers 0 there (ym2608::read_data); with the -86 0x18A for select 0x30 echoes the select (docs/probes/KIT2-XE10-OPNA4.TXT RMAP_O). FAIL-FIRST: the glue swapped pan bits 7 and 6 with the Speak Board, and answered its reads with the -86's select echo.
// ==== DUT ====

module tb_pc9821_spb_status_pan;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg        spb = 1'b1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr;
  wire  [7:0] ram_wdata;
  reg         rhythm_we = 1'b0;
  reg  [11:0] rhythm_waddr = 12'd0;
  reg  [15:0] rhythm_wdata = 16'd0;

  // The RAM side answers at once: this bench reads no memory.
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .spb(spb),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(8'h00), .ram_rdy(1'b1), .ram_wr_room(1'b1),
    .ram_ready_next(1'b1), .ram_ready_start(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic load_rhythm_rom;
    integer a;
    begin
      for (a = 0; a < 4096; a = a + 1) begin
        @(negedge clk);
        rhythm_we = 1'b1; rhythm_waddr = a[11:0]; rhythm_wdata = 16'h7777;
      end
      @(negedge clk);
      rhythm_we = 1'b0;
    end
  endtask

  task automatic wait_cen(input integer nc);
    integer c;
    begin
      c = 0;
      while (c < nc) begin
        @(posedge clk);
        if (cen_out) c = c + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data;
      while (io_wr_wait) @(negedge clk);
      io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic drain;
    begin
      wait_cen(300);
    end
  endtask
  task automatic put(input ext, input [7:0] r, input [7:0] d);
    begin
      p_out(ext ? 16'h018C : 16'h0188, r);
      p_out(ext ? 16'h018E : 16'h018A, d);
      drain;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] s188, s18c, rb, prev18c;
  integer   i;

  // One data write: verify read-back of the register just written
  // (0x18A: the register's own byte on both boards; 0x18E: the -86's data echo).
  reg is_spb = 1'b1;
  task automatic pan_row(input ext, input [7:0] r, input [7:0] d);
    begin
      put(ext, r, d);
      p_in(ext ? 16'h018E : 16'h018A, rb);
      if (!ext && r != 8'h0E && r != 8'hFF && rb !== d) begin
        $display("  %02x read back %02x, want the guest's %02x", r, rb, d);
        fail("the 0x18A read-back is not the guest's byte");
      end
      if (ext && !is_spb && rb !== d) begin
        $display("  ext %02x read back %02x, want the guest's %02x", r, rb, d);
        fail("the -86 0x18E read-back is not the guest's byte");
      end
    end
  endtask

  // A read of 0x18A (or 0x18E) with a select, against the reference's byte.
  task automatic rd_row(input ext, input [7:0] r, input [7:0] want, input [8*80-1:0] what);
    begin
      p_out(ext ? 16'h018C : 16'h0188, r);
      p_in(ext ? 16'h018E : 16'h018A, rb);
      $display("  %s %s%02x reads %02x (want %02x)", is_spb ? "SPB" : "-86", ext ? "ext " : "", r,
               rb, want);
      if (rb !== want) fail(what);
    end
  endtask

  // The FM arm of SNDTEST SEG 01 (tb_pc9821_opna_sndtest_balance): bank 0 ch1 or bank 1 ch4.
  integer pk_l, pk_r;
  task automatic fm_note(input ext_bank, input [7:0] pan);
    integer k;
    reg [7:0] kon_ch;
    begin
      kon_ch = ext_bank ? 8'h04 : 8'h00;
      put(0, 8'h29, ext_bank ? 8'h80 : 8'h00);
      put(0, 8'h22, 8'h00); put(0, 8'h27, 8'h00); put(0, 8'h28, kon_ch);
      for (k = 0; k < 4; k = k + 1) begin
        put(ext_bank, 8'h30 + k * 4, 8'h01);
        put(ext_bank, 8'h40 + k * 4, (k == 0) ? 8'h00 : 8'h7F);
        put(ext_bank, 8'h50 + k * 4, 8'h1F);
        put(ext_bank, 8'h60 + k * 4, 8'h00);
        put(ext_bank, 8'h70 + k * 4, 8'h00);
        put(ext_bank, 8'h80 + k * 4, 8'h0F);
        put(ext_bank, 8'h90 + k * 4, 8'h00);
      end
      put(ext_bank, 8'hB0, 8'h07); put(ext_bank, 8'hB4, pan);
      put(ext_bank, 8'hA4, 8'h2A); put(ext_bank, 8'hA0, 8'h08);
      put(0, 8'h28, 8'hF0 | kon_ch);
      repeat (50_000) @(negedge clk);
      pk_l = 0; pk_r = 0;
      for (k = 0; k < 200_000; k = k + 1) begin
        @(negedge clk);
        if (snd_l > pk_l) pk_l = snd_l; if (-snd_l > pk_l) pk_l = -snd_l;
        if (snd_r > pk_r) pk_r = snd_r; if (-snd_r > pk_r) pk_r = -snd_r;
      end
      put(0, 8'h28, kon_ch);
      repeat (400_000) @(negedge clk);
      $display("  %s FM bank%0d pan %02x: peak L %0d, R %0d", is_spb ? "SPB" : "-86", ext_bank, pan, pk_l, pk_r);
    end
  endtask

  task automatic rhythm_pan_note(input [7:0] pan_lvl);
    integer k;
    begin
      put(0, 8'h11, 8'h3F);
      put(0, 8'h18, pan_lvl);
      put(0, 8'h10, 8'h01);
      repeat (20_000) @(negedge clk);
      pk_l = 0; pk_r = 0;
      for (k = 0; k < 80_000; k = k + 1) begin
        @(negedge clk);
        if (snd_l > pk_l) pk_l = snd_l; if (-snd_l > pk_l) pk_l = -snd_l;
        if (snd_r > pk_r) pk_r = snd_r; if (-snd_r > pk_r) pk_r = -snd_r;
      end
      put(0, 8'h10, 8'h81);
      repeat (20_000) @(negedge clk);
      $display("  %s rhythm pan %02x: peak L %0d, R %0d", is_spb ? "SPB" : "-86", pan_lvl, pk_l, pk_r);
    end
  endtask

  task automatic adpcmb_pan_note(input [7:0] ctrl2);
    integer k, m;
    begin
      put(1, 8'h00, 8'h01); put(1, 8'h00, 8'h00);
      put(1, 8'h01, ctrl2);
      put(1, 8'h09, 8'h00); put(1, 8'h0A, 8'h80);
      put(1, 8'h0B, 8'hFF);
      put(1, 8'h08, 8'h77);
      put(1, 8'h00, 8'h80);
      pk_l = 0; pk_r = 0;
      for (m = 0; m < 4; m = m + 1) begin
        if (m > 0) put(1, 8'h08, 8'h77);
        for (k = 0; k < 25_000; k = k + 1) begin
          @(negedge clk);
          if (snd_l > pk_l) pk_l = snd_l; if (-snd_l > pk_l) pk_l = -snd_l;
          if (snd_r > pk_r) pk_r = snd_r; if (-snd_r > pk_r) pk_r = -snd_r;
        end
      end
      put(1, 8'h00, 8'h01); put(1, 8'h00, 8'h00);
      repeat (20_000) @(negedge clk);
      $display("  %s ADPCM-B pan %02x: peak L %0d, R %0d", is_spb ? "SPB" : "-86", ctrl2, pk_l, pk_r);
    end
  endtask

  task automatic status_rows(input is_spb);
    begin
      // Unmask the ADPCM flags; the idle unit sets BRDY (tb_pc9821_opna_kit1).
      put(1, 8'h10, 8'h00);
      repeat (2000) @(negedge clk);
      p_in(16'h0188, s188); p_in(16'h018C, s18c);
      $display("  %s idle: 0188=%02x 018C=%02x", is_spb ? "SPB" : "-86", s188, s18c);
      if (s18c[3] !== 1'b1) fail("0x18C does not read BRDY with the unit idle");
      if (is_spb ? (s188 !== s18c) : (s188[3:2] !== 2'b00))
        fail(is_spb ? "Speak Board: 0x188 is not the merged status 0x18C reads"
                    : "-86: 0x188 shows an ADPCM flag (the machine reads 0188=00)");
      // EOS: memory-write mode with start = stop = 0, 33 bytes (XE10T /OPNA2 ADB_W).
      put(1, 8'h00, 8'h01); put(1, 8'h10, 8'h80);
      put(1, 8'h00, 8'h60); put(1, 8'h01, 8'h02);
      put(1, 8'h02, 8'h00); put(1, 8'h03, 8'h00); put(1, 8'h04, 8'h00); put(1, 8'h05, 8'h00);
      p_out(16'h018C, 8'h08);
      for (i = 0; i < 33; i = i + 1) begin p_out(16'h018E, 8'h80); drain; repeat (200) @(negedge clk); end
      prev18c = s18c;
      p_in(16'h0188, s188); p_in(16'h018C, s18c);
      $display("  %s EOS: 0188=%02x 018C=%02x", is_spb ? "SPB" : "-86", s188, s18c);
      if (s18c[2] !== 1'b1) fail("0x18C does not read EOS after the stop address");
      // -86: bits 3:2 are the idle row's 0x18C read (BRDY), not the live EOS.
      if (is_spb ? (s188[3:2] !== 2'b11) : (s188[3:2] !== prev18c[3:2]))
        fail(is_spb ? "Speak Board: 0x188 does not show EOS and BRDY"
                    : "-86: 0x188 bits 3:2 are not the last 0x18C read's");
      put(1, 8'h00, 8'h01);
      // Timer A: NA = 0x3FF (the shortest period), loaded and its flag enabled.
      put(0, 8'h24, 8'hFF); put(0, 8'h25, 8'h03); put(0, 8'h27, 8'h05);
      repeat (4000) @(negedge clk);
      p_in(16'h0188, s188); p_in(16'h018C, s18c);
      $display("  %s timer A: 0188=%02x 018C=%02x", is_spb ? "SPB" : "-86", s188, s18c);
      if (s188[0] !== 1'b1 || s18c[0] !== 1'b1) fail("the Timer A flag does not show at 0x188 and 0x18C");
      if (s18c[2] !== 1'b1 || (is_spb && s188[2] !== 1'b1))
        fail("EOS is not set just before the flag reset: the flag-reset check would be vacuous");
      // The flag reset clears EOS (NP2kai sound/adpcmc.c `if (value & 0x80) { ad->status = 0; }`):
      // with the Speak Board 0x188 reads it cleared; with the -86 bits 3:2 stay the timer A
      // row's 0x18C read's (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT).
      put(1, 8'h10, 8'h80);
      prev18c = s18c;
      p_in(16'h0188, s188);
      $display("  %s flag reset: 0188=%02x", is_spb ? "SPB" : "-86", s188);
      if (is_spb ? (s188[2] !== 1'b0) : (s188[3:2] !== prev18c[3:2]))
        fail(is_spb ? "Speak Board: 0x188 still shows EOS after the flag reset"
                    : "-86: 0x188 bits 3:2 are not the last 0x18C read's after the flag reset");
      put(0, 8'h27, 8'h30);
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    load_rhythm_rom;
    repeat (400) @(negedge clk);

    // ==== the Speak Board ====
    // (3) the register file's reset image, before anything is written to it.
    rd_row(0, 8'h30, 8'hFF, "Speak Board: 0x18A of 0x30 is not opna_reset's FF");
    rd_row(0, 8'hB5, 8'hC0, "Speak Board: 0x18A of 0xB5 is not opna_reset's C0");
    rd_row(0, 8'h20, 8'h00, "Speak Board: 0x18A of 0x20 is not opna_reset's 00");
    rd_row(0, 8'hFF, 8'h01, "Speak Board: 0x18A of 0xFF is not 01");
    status_rows(1'b1);
    // (2) the pan reaches the chip unchanged: read-back checks + audible L/R checks across
    // FM bank 0, FM bank 1, rhythm, and ADPCM-B.
    pan_row(0, 8'hB4, 8'h80);
    pan_row(0, 8'hB5, 8'h40);
    pan_row(0, 8'hB6, 8'hC0);
    pan_row(0, 8'hB7, 8'h40);
    pan_row(0, 8'hB4, 8'h95);
    pan_row(1, 8'hB4, 8'h40);
    pan_row(1, 8'hB6, 8'hBF);
    pan_row(0, 8'h18, 8'h9F);
    pan_row(0, 8'h1D, 8'h5F);
    pan_row(0, 8'h1A, 8'hDF);
    pan_row(1, 8'h01, 8'h82);
    pan_row(1, 8'h01, 8'h42);
    pan_row(1, 8'h01, 8'hC2);
    fm_note(1'b0, 8'h80);
    if (pk_l < 1000 || pk_r != 0) fail("Speak Board: FM bank 0 panned left does not sound on snd_l alone");
    fm_note(1'b0, 8'h40);
    if (pk_r < 1000 || pk_l != 0) fail("Speak Board: FM bank 0 panned right does not sound on snd_r alone");
    fm_note(1'b1, 8'h80);
    if (pk_l < 1000 || pk_r != 0) fail("Speak Board: FM bank 1 panned left does not sound on snd_l alone");
    fm_note(1'b1, 8'h40);
    if (pk_r < 1000 || pk_l != 0) fail("Speak Board: FM bank 1 panned right does not sound on snd_r alone");
    rhythm_pan_note(8'h9F);
    if (pk_l < 500 || pk_r != 0) fail("Speak Board: rhythm panned left does not sound on snd_l alone");
    rhythm_pan_note(8'h5F);
    if (pk_r < 500 || pk_l != 0) fail("Speak Board: rhythm panned right does not sound on snd_r alone");
    rhythm_pan_note(8'hDF);
    if (pk_l < 500 || pk_r < 500) fail("Speak Board: rhythm panned L+R does not sound on both channels");
    adpcmb_pan_note(8'h80);
    if (pk_l < 300 || pk_r != 0) fail("Speak Board: ADPCM-B panned left does not sound on snd_l alone");
    adpcmb_pan_note(8'h40);
    if (pk_r < 300 || pk_l != 0) fail("Speak Board: ADPCM-B panned right does not sound on snd_r alone");
    adpcmb_pan_note(8'hC0);
    if (pk_l < 300 || pk_r < 300) fail("Speak Board: ADPCM-B panned L+R does not sound on both channels");
    // (3) a written register reads its own byte; 0x18E answers the base select's entry.
    put(0, 8'h31, 8'h12);
    put(0, 8'h32, 8'h34);
    rd_row(0, 8'h31, 8'h12, "Speak Board: 0x18A of 0x31 is not the byte written to it (s.reg)");
    rd_row(0, 8'h32, 8'h34, "Speak Board: 0x18A of 0x32 is not the byte written to it (s.reg)");
    p_out(16'h0188, 8'h31);
    rd_row(1, 8'h02, 8'h12, "Speak Board: 0x18E of ext 02 is not s.reg[addrl] (spb_i18e)");
    p_out(16'h0188, 8'hB5);
    rd_row(1, 8'h0C, 8'h40, "Speak Board: 0x18E of ext 0C is not s.reg[addrl] (spb_i18e)");

    // ==== the Speak Board after a second reset: the register file is back to its image ====
    // The select is written at once: it waits out the shadow's reset sweep.
    @(negedge clk); reset = 1;
    repeat (8) @(negedge clk); reset = 0;
    rd_row(0, 8'h31, 8'hFF, "Speak Board: 0x18A of 0x31 after a reset is not opna_reset's FF");
    rd_row(0, 8'h32, 8'hFF, "Speak Board: 0x18A of 0x32 after a reset is not opna_reset's FF");
    repeat (400) @(negedge clk);

    // ==== the PC-9801-86 ====
    @(negedge clk); reset = 1; spb = 1'b0; is_spb = 1'b0;
    repeat (8) @(negedge clk); reset = 0;
    repeat (400) @(negedge clk);
    rd_row(0, 8'h30, 8'h30, "-86: 0x18A of 0x30 does not echo the select (kit 2 RMAP)");
    status_rows(1'b0);
    pan_row(0, 8'hB4, 8'h80);
    pan_row(1, 8'hB5, 8'h40);
    pan_row(0, 8'h18, 8'h9F);
    pan_row(1, 8'h01, 8'h82);
    fm_note(1'b0, 8'h80);
    if (pk_l < 1000 || pk_r != 0) fail("-86: FM bank 0 panned left does not sound on snd_l alone");
    fm_note(1'b1, 8'h40);
    if (pk_r < 1000 || pk_l != 0) fail("-86: FM bank 1 panned right does not sound on snd_r alone");
    rhythm_pan_note(8'h9F);
    if (pk_l < 500 || pk_r != 0) fail("-86: rhythm panned left does not sound on snd_l alone");
    adpcmb_pan_note(8'h80);
    if (pk_l < 300 || pk_r != 0) fail("-86: ADPCM-B panned left does not sound on snd_l alone");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_STATUS_PAN: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_STATUS_PAN: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_SPB_STATUS_PAN: TIMEOUT");
  end

endmodule
