`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Every rhythm write a BUSY-polling driver makes reaches the chip, at the bus's own rate and behind a loaded write queue: MDRV2 3.4F's rhythm set-up (Touhou 1's title music, 0x11 then the six instrument levels 0x18-0x1D written back to back) leaves each drum at the level and pan written to it, and two rhythm key-on writes (0x10) back to back start both drums, as NP2kai sound/rhythmc.c rhythm_setreg and ymfm adpcm_a_engine::write apply every write; the vendored rhythm unit holds one pending level and one pending key word and takes each only when its slot comes round, so the board's queue must not present the next one sooner.
//
// WHY. The vendored ADPCM-A unit keeps ONE pending instrument-level word (jt12_mmr
// `lracl <= din; up_lracl <= selected_register[2:0];`) that its gain ring copies into the
// channel's slot only when the ring reaches it (jt08_adpcm_gain `lracl2 <= up_ch_dec ==
// cur_ch ? lracl : lracl1;`, once per six 666 kHz enables, 9 us), and ONE pending key word
// (jt08_adpcm_drvA `if( up_aon ) aon_cmd_cpy <= aon_cmd;`) taken once per the same 9 us
// (`aon_sr <= ~{6{aon_cmd_cpy[7]}} & aon_cmd_cpy[5:0];` at cur_ch[5]). A second level
// (key) write inside that window replaces the first before its slot took it, and that
// drum keeps its old level (is never keyed). The chip covers this with its write busy
// (32 cycles after a data write, ymfm ym2608::write_data `ymfm_set_busy_end(32 *
// m_fm.clock_prescale())`); the board's queue hides the chip's BUSY from the guest
// (pc9821_opna.sv wrq_busy), so the queue's own drain gap after these writes has to.
//
// GUEST: MDRV98.COM (MDRV2 3.4F) polls 0x188 bit 7 (0x20BC), outs select, delay, outs data (0x1ED0-0x1EF1).
//
// EXPECTED VALUES come from the references, not this RTL: NP2kai sound/rhythmc.c
// rhythm_setreg sets each track's flag and volume from every 0x18-0x1D write
// (`trk->flag = ((value & 0x80) >> 7) + ((value & 0x40) >> 5);`, `rhy->trkvol[reg - 0x18]
// = (UINT8)value;`) and starts every drum whose bit a 0x10 write sets with bit 7 clear;
// ymfm ymfm_adpcm.cpp adpcm_a_engine::write stores every register (`m_regs.write(regnum,
// data);`) and keys each channel a 0x00 (0x10 on the YM2608) write names. The internal taps
// only let the bench see the chip state those writes produce.
//

module tb_pc9821_opna_rhythm_level;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg        extend = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;
  reg        rhythm_we = 1'b0;
  reg [11:0] rhythm_waddr = 12'd0;
  reg [15:0] rhythm_wdata = 16'd0;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(extend),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq), .cen_out(cen_out),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;
  integer pending_writes = 0;
  integer n, k;

  // ==== CHECKS ====

  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer gap = 0;
  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      pending_writes = pending_writes + 1;
      repeat (gap) @(negedge clk);
    end
  endtask
  reg [7:0] st;
  task automatic bus_in(input [15:0] portnum);
    begin
      @(negedge clk); io_addr = portnum; io_rd = 1;
      @(posedge clk); #1 st = io_dout;
      @(negedge clk); io_rd = 0;
      repeat (gap) @(negedge clk);
    end
  endtask

  task automatic mdrv2_write(input [7:0] reg_index, input [7:0] data);
    begin
      n = 0;
      bus_in(16'h0188);
      while (st[7] && n < 100000) begin bus_in(16'h0188); n = n + 1; end
      if (n >= 100000) fail("BUSY never cleared");
      bus_out(16'h0188, reg_index);
      bus_out(16'h018A, data);
    end
  endtask

  task automatic wait_drain;
    integer need_cen;
    begin
      need_cen = (pending_writes + 2) * 230 + 200;
      n = 0;
      while (n < need_cen) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
      pending_writes = 0;
    end
  endtask

  task automatic fm_backlog(input integer words);
    begin
      for (k = 0; k < words; k = k + 1)
        mdrv2_write(8'h40 + (k % 4), 8'h7F);
    end
  endtask

  task automatic measure_lr(input integer clks, output integer pk_l, output integer pk_r);
    integer i, vl, vr;
    begin
      pk_l = 0; pk_r = 0;
      for (i = 0; i < clks; i = i + 1) begin
        @(posedge clk);
        vl = (snd_l < 0) ? -snd_l : snd_l;
        vr = (snd_r < 0) ? -snd_r : snd_r;
        if (vl > pk_l) pk_l = vl;
        if (vr > pk_r) pk_r = vr;
      end
    end
  endtask

  // Pre-mute all 6 drums (spaced writes), then write 0x11 + 0x18..0x1D back-to-back with
  // distinct pan (L-only, R-only, L+R) and level (full 0x1F vs -6 dB 0x17) per drum, and
  // verify each drum 0..5 via public snd_l / snd_r.
  reg [7:0] lv [0:5];
  task automatic level_setup(input [8*24-1:0] tag, input [2:0] rot, input rev);
    integer pk_l, pk_r, pk_hi, pk_lo, idx;
    begin
      // Clear all drums to silent (pan=00, IL=00) first so any dropped write stays silent.
      mdrv2_write(8'h10, 8'hBF);
      for (k = 0; k < 6; k = k + 1) begin
        mdrv2_write(8'h18 + k[7:0], 8'h00);
        wait_drain;
      end
      // Assign distinct pan (L/R/LR) and level (1F vs 17) across the 6 drums.
      for (k = 0; k < 6; k = k + 1) begin
        idx = (k + rot) % 6;
        case (idx)
          0: lv[k] = 8'h9F;  // L only, max
          1: lv[k] = 8'h5F;  // R only, max
          2: lv[k] = 8'hDF;  // L+R,    max
          3: lv[k] = 8'h97;  // L only, -6 dB
          4: lv[k] = 8'h57;  // R only, -6 dB
          default: lv[k] = 8'hD7;  // L+R, -6 dB
        endcase
      end
      // Back-to-back MDRV2 burst (the actual test stimulus under `gap` and optional FM backlog).
      mdrv2_write(8'h11, 8'h3F);
      for (k = 0; k < 6; k = k + 1)
        if (rev) mdrv2_write(8'h1D - k[7:0], lv[5 - k]);
        else     mdrv2_write(8'h18 + k[7:0], lv[k]);
      wait_drain;

      // Key each drum individually and check its pan and level on snd_l / snd_r.
      pk_hi = 0; pk_lo = 0;
      for (k = 0; k < 6; k = k + 1) begin
        mdrv2_write(8'h10, 8'hBF);
        wait_drain;
        mdrv2_write(8'h10, 8'h01 << k);
        wait_drain;
        measure_lr(60_000, pk_l, pk_r);
        mdrv2_write(8'h10, 8'hBF);
        wait_drain;
        if (lv[k][7] ? (pk_l < 500) : (pk_l != 0)) begin
          $display("FAIL: %0s: drum %0d (lv=%02x) left peak=%0d @ %0t", tag, k, lv[k], pk_l, $time);
          errors = errors + 1;
        end
        if (lv[k][6] ? (pk_r < 500) : (pk_r != 0)) begin
          $display("FAIL: %0s: drum %0d (lv=%02x) right peak=%0d @ %0t", tag, k, lv[k], pk_r, $time);
          errors = errors + 1;
        end
        if (lv[k][4:0] == 5'h1F) begin
          if (pk_l > pk_hi) pk_hi = pk_l;
          if (pk_r > pk_hi) pk_hi = pk_r;
        end else begin
          if (pk_l > pk_lo) pk_lo = pk_l;
          if (pk_r > pk_lo) pk_lo = pk_r;
        end
      end
      // -6 dB (IL 0x17 vs 0x1F) must be distinctly quieter than max (roughly 0.5x).
      if (pk_hi < 1000 || pk_lo == 0 || pk_lo * 10 > pk_hi * 7) begin
        $display("FAIL: %0s: drum IL contrast bad (max=%0d, -6dB=%0d) @ %0t", tag, pk_hi, pk_lo, $time);
        errors = errors + 1;
      end
    end
  endtask

  // Pan drum 0 L-only and drum 3 R-only, then issue two back-to-back key-ons (0x01, 0x08);
  // BOTH snd_l and snd_r must sound!
  task automatic key_pair(input [8*24-1:0] tag);
    integer pk_l, pk_r;
    begin
      mdrv2_write(8'h10, 8'hBF);
      mdrv2_write(8'h11, 8'h3F);
      mdrv2_write(8'h18, 8'h9F);   // drum 0: L only
      mdrv2_write(8'h1B, 8'h5F);   // drum 3: R only
      wait_drain;
      mdrv2_write(8'h10, 8'h01);
      mdrv2_write(8'h10, 8'h08);
      wait_drain;
      measure_lr(60_000, pk_l, pk_r);
      $display("  key_pair %0s: pk_l=%0d (drum 0) pk_r=%0d (drum 3)", tag, pk_l, pk_r);
      if (pk_l < 500 || pk_r < 500) begin
        $display("FAIL: %0s: back-to-back key-on lost a drum (pk_l=%0d pk_r=%0d) @ %0t",
                 tag, pk_l, pk_r, $time);
        errors = errors + 1;
      end
      mdrv2_write(8'h10, 8'hBF);
      wait_drain;
    end
  endtask

  // ==== STIMULUS ====
  integer rom_a;
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    for (rom_a = 0; rom_a < 4096; rom_a = rom_a + 1) begin
      @(negedge clk);
      rhythm_we = 1'b1; rhythm_waddr = rom_a[11:0]; rhythm_wdata = 16'h7777;
    end
    @(negedge clk);
    rhythm_we = 1'b0;
    repeat (2000) @(posedge clk);

    gap = 0;
    level_setup("bus rate", 3'd0, 1'b0);
    level_setup("bus rate, 1D first", 3'd1, 1'b1);
    key_pair("bus rate");

    gap = 50;
    level_setup("1 us accesses", 3'd2, 1'b0);
    key_pair("1 us accesses");

    gap = 0;
    fm_backlog(40);
    level_setup("behind an FM backlog", 3'd3, 1'b0);
    fm_backlog(40);
    key_pair("behind an FM backlog");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_RHYTHM_LEVEL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_RHYTHM_LEVEL: FAIL (%0d errors)", errors);
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_OPNA_RHYTHM_LEVEL: TIMEOUT");
  end
endmodule
