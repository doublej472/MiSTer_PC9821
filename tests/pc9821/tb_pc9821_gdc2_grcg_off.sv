`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A graphics-GDC draw started with the GRCG armed takes, unit by unit, the route the GRCG has when the unit is written, as the Xe10 does (docs/probes/XAUTO2-XE10-GDCRUN.TXT GCH_D104US: the GRCG turned off 104 us into a GCHRD draw leaves planes R and G with 14 of the character's 28 words, the dots drawn before the off write; GCH_D1MS, off after the draw, all 28; NP2kai's once-per-draw choice, io/gdc_pset.c:130-137, is refuted): a 64-unit dir-0 WRITE under GRCG RMW mode 0xC0 (tiles B=FF R=00 G=FF E=00) over words pre-filled F0F0, with the off write landing while the engine is mid-walk (asserted, so the case is not vacuous), finishes (DRAWING drops) and its words split into a non-empty prefix that reads NP2kai withrmw's (old & ~data) | (tile & data) on all four planes - B and G F0F1, R and E F0F0 (io/gdc_pset.c:63-77) - and a non-empty suffix that reads the plain store on the CSRW plane only (R F0F1, B, G and E F0F0); the same for a TDW draw (mode 0x80, tiles 33/55/00/00: the prefix the tile word on every plane, io/gdc_pset.c:51-61); and a 64-dot direction-0 FIGD line under GRCG RMW splits the same way, dot by dot; and a CPU GVRAM store after the draws is answered. A unit already issued when the off write lands is still accepted: with the GRCG's store accept gated by its live mode bit 7 (the pre-fix pc9821_grcg) the GVRAM port share holds that visit forever and the bench times out. And a GCHRD starts 2.24 us after its command, DRAWING held clear until then: XE10L /GDCRUN's GCH_D0 and GCH_IDLE rows replayed at the probe's own I/O times (XE10T's 639 ns a 0xA0 read, 317 ns a 0x7C write; each idle wait polls until (status & 0C) = 04) leave gdcfig's last character on plane B only, word for word as docs/probes/XAUTO2-XE10-GDCRUN.TXT:260-266 and :287-293 read it, with nothing on R or G, every idle wait through 1.60 us after the command returns at its first poll with the engine not yet drawing, and the IDLE row's st read at 2.88 us reads DRAWING; FAIL-FIRST: the core raised DRAWING at the command, so GCH_IDLE's idle wait ran to the end of the draw and the character landed through the GRCG on R and G too.

module tb_pc9821_gdc2_grcg_off;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;

  reg rst_n_sys = 0;
  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire [15:0] gfx_line_addr;
  wire gfx_disp;

  reg grcg_we = 0;
  reg [7:0] grcg_addr = 0, grcg_din = 0;
  wire grcg_expand;

  reg        egc_mem_gate_b = 0;
  wire [15:0] egc_access_v = 16'h0000;
  wire [15:0] egc_fgbg_v   = 16'h0000;
  wire [15:0] egc_ope_v    = 16'h0000;
  wire [15:0] egc_fg_v     = 16'hFFFF;
  wire [15:0] egc_mask_v   = 16'hFFFF;
  wire [15:0] egc_bg_v     = 16'h0000;
  wire [15:0] egc_sft_v    = 16'h0000;
  wire [15:0] egc_leng_v   = 16'hFFFF;
  wire       egc_shift_we_v = 1'b0;

  reg  [1:0]  win_plane = 0;
  reg  [14:0] win_offset = 0;
  reg  [31:0] cpu_din = 0;
  reg  [3:0]  cpu_be = 0;
  reg         cpu_valid = 0, cpu_write = 0, cpu_line_read = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire        gdc_mem_valid, gdc_mem_ready, gdc_mem_write;
  wire        gdc_mem_route_egc, gdc_mem_route_grcg, gdc_mem_page;
  wire [1:0]  gdc_mem_plane;
  wire [14:0] gdc_mem_offset;
  wire [31:0] gdc_mem_din, gdc_mem_rdata;
  wire [3:0]  gdc_mem_be;
  wire        gdc_mem_resp;

  integer errors = 0;
  integer checks = 0;

  // ==== DUT ====
  pc9821_gdc2 #(.SYS_CLOCK_HZ(50_000_000)) dut_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .frame_end(1'b0), .cfg_snap(1'b0), .cfg_pending(1'b0),
      .vline(10'd0), .vtotal(10'd0), .m_vbp(6'd25), .display_page(1'b0),
      .stat_blank(1'b0), .stat_vsync(1'b0),
      .egc_mem_gate(egc_mem_gate_b), .grcg_cg_gate(grcg_expand),
      .access_page(1'b0),
      .mem_valid(gdc_mem_valid), .mem_ready(gdc_mem_ready),
      .mem_write(gdc_mem_write),
      .mem_route_egc(gdc_mem_route_egc), .mem_route_grcg(gdc_mem_route_grcg),
      .mem_page(gdc_mem_page), .mem_plane(gdc_mem_plane),
      .mem_offset(gdc_mem_offset), .mem_din(gdc_mem_din), .mem_be(gdc_mem_be),
      .mem_resp(gdc_mem_resp), .mem_rdata(gdc_mem_rdata),
      .gfx_line_addr(gfx_line_addr), .gfx_disp(gfx_disp), .pegc_256(1'b0), .gdc_5m(1'b0)
  );

  pc9821_gvram_dut dut (
      .clk(clk_sys), .reset(!rst_n_sys),
      .access_page(1'b0),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand),
      .egc_gate(egc_mem_gate_b),
      .egc_access(egc_access_v), .egc_fgbg(egc_fgbg_v), .egc_ope(egc_ope_v),
      .egc_fg(egc_fg_v), .egc_mask(egc_mask_v), .egc_bg(egc_bg_v),
      .egc_sft(egc_sft_v), .egc_leng(egc_leng_v), .egc_shift_we(egc_shift_we_v),
      .gdc_mem_valid(gdc_mem_valid), .gdc_mem_ready(gdc_mem_ready),
      .gdc_mem_write(gdc_mem_write),
      .gdc_mem_route_egc(gdc_mem_route_egc), .gdc_mem_route_grcg(gdc_mem_route_grcg),
      .gdc_mem_page(gdc_mem_page), .gdc_mem_plane(gdc_mem_plane),
      .gdc_mem_offset(gdc_mem_offset), .gdc_mem_din(gdc_mem_din),
      .gdc_mem_be(gdc_mem_be),
      .gdc_mem_resp(gdc_mem_resp), .gdc_mem_rdata(gdc_mem_rdata),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .gfx_odd_line(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0)
  );

  // ==== STIMULUS ====
  task automatic fail(input [1023:0] what);
    begin
      $display("FAIL: %0s @ %0t", what, $time);
      errors = errors + 1;
    end
  endtask

  task automatic check16(input [15:0] got, input [15:0] exp, input [1023:0] what);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        $display("MISMATCH %0s: got %04x expected %04x @ %0t", what, got, exp, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic io_a2(input [7:0] b);
    begin
      @(negedge clk_sys);
      io_addr = 8'hA2; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic io_a0(input [7:0] b);
    begin
      @(negedge clk_sys);
      io_addr = 8'hA0; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic grcg_wr(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys);
      grcg_addr = a; grcg_din = d; grcg_we = 1'b1;
      @(negedge clk_sys);
      grcg_we = 1'b0;
      @(negedge clk_sys);
    end
  endtask

  task automatic cpu_wr_word(input [1:0] plane, input [14:0] off, input [15:0] data);
    begin
      @(negedge clk_sys);
      win_plane = plane; win_offset = off;
      cpu_be   = off[1] ? 4'b1100 : 4'b0011;
      cpu_din  = off[1] ? {data, 16'h0000} : {16'h0000, data};
      cpu_write = 1'b1; cpu_valid = 1'b1;
      @(negedge clk_sys);
      while (cpu_ready !== 1'b1) @(negedge clk_sys);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic cpu_rd_word(input [1:0] plane, input [14:0] off, output [15:0] data);
    begin
      @(negedge clk_sys);
      win_plane = plane; win_offset = off;
      cpu_be   = off[1] ? 4'b1100 : 4'b0011;
      cpu_din  = 32'd0;
      cpu_write = 1'b0; cpu_valid = 1'b1;
      @(negedge clk_sys);
      while (cpu_ready !== 1'b1) @(negedge clk_sys);
      cpu_valid = 1'b0;
      @(negedge clk_sys);
      while (cpu_resp_valid !== 1'b1) @(negedge clk_sys);
      data = off[1] ? cpu_dout[31:16] : cpu_dout[15:0];
      @(negedge clk_sys);
    end
  endtask

  // The GDC command shapes this slice executes (NP2kai io/gdc_cmd.tbl):
  task automatic gdc_vectw(input [2:0] dir, input [15:0] dc);
    integer k;
    begin
      io_a2(8'h4C);
      io_a0({5'd0, dir});
      io_a0(dc[7:0]); io_a0(dc[15:8]);
      for (k = 0; k < 8; k = k + 1) io_a0(8'h00);
    end
  endtask
  task automatic gdc_mask(input [15:0] m);
    begin
      io_a2(8'h4A); io_a0(m[7:0]); io_a0(m[15:8]);
    end
  endtask
  task automatic gdc_csrw(input [15:0] ead, input [7:0] b2);
    begin
      // ead's bits 15:14 are the GDC plane (NP2kai gdcplaneseg[] = {E,B,R,G}), its low 14 bits the
      // word in the plane; b2 bit 3 is CURS.WG.
      io_a2(8'h49); io_a0(ead[7:0]); io_a0(ead[15:8]); io_a0(b2);
    end
  endtask
  task automatic gdc_write2(input [7:0] cmd, input [7:0] d0, input [7:0] d1);
    begin
      io_a2(cmd); io_a0(d0); io_a0(d1);
    end
  endtask
  task automatic gdc_write1(input [7:0] cmd, input [7:0] d0);
    begin
      io_a2(cmd); io_a0(d0);
    end
  endtask
  task automatic gdc_wait_idle;
    begin
      @(negedge clk_sys);
      while ((dut_gdc2.d_state !== 3'd0) || (dut_gdc2.pend_valid !== 1'b0) ||
             (dut_gdc2.cf_cnt !== 5'd0) || (dut_gdc2.cf_pop_v !== 1'b0))
        @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic wait_idle_bounded(input [1023:0] what);
    integer n;
    begin
      n = 0;
      @(negedge clk_sys);
      while (((dut_gdc2.d_state !== 3'd0) || (dut_gdc2.pend_valid !== 1'b0) || (dut_gdc2.fig_pend !== 1'b0) ||
              (dut_gdc2.cf_cnt !== 5'd0) || (dut_gdc2.cf_pop_v !== 1'b0)) && (n < 200000)) begin
        @(negedge clk_sys);
        n = n + 1;
      end
      if (n >= 200000)
        $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: FAIL (%0s: the draw never finished - GVRAM port hung)", what);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  // One 64-unit dir-0 WRITE started with the GRCG on, the GRCG turned off mid-walk. Each unit takes
  // the route the GRCG has when it is written: the words before the off write read the GRCG
  // function on every plane, every word after it the plain store to the CSRW plane (R, EAD 0x8800).
  task automatic off_case(input [1023:0] name, input fig, input [7:0] mode,
                          input [7:0] tb, input [7:0] tr, input [7:0] tg, input [7:0] te,
                          input [15:0] eb, input [15:0] er, input [15:0] eg, input [15:0] ee);
    integer k, p, split;
    reg [15:0] w [0:3];
    reg        is_grcg, is_plain;
    begin
      for (k = 0; k < 64; k = k + 1)
        for (p = 0; p < 4; p = p + 1)
          cpu_wr_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], 16'hF0F0);
      grcg_wr(8'h7C, mode);
      grcg_wr(8'h7E, tb);
      grcg_wr(8'h7E, tr);
      grcg_wr(8'h7E, tg);
      grcg_wr(8'h7E, te);
      io_a2(8'h47); io_a0(8'd40);
      if (!fig) begin
        gdc_csrw(16'h8800, 8'h00);
        gdc_mask(16'h0080);
        gdc_vectw(3'd0, 16'd63);
        gdc_write2(8'h20, 8'hFF, 8'hFF);
      end else begin
        // FIGD line, direction 0, 64 dots (FIGS L=1 dir 0, DC 63, D -63, D2 -126, D1 0, DM 3FFF), pattern
        // FFFF (PRAM bytes 8-9), REPLACE, CSRW dAD 7 for the MASK 0080 dot.
        io_a2(8'h20);
        io_a2(8'h78); io_a0(8'hFF); io_a0(8'hFF);
        gdc_csrw(16'h8800, 8'h70);
        io_a2(8'h4C);
        io_a0(8'h08); io_a0(8'h3F); io_a0(8'h00); io_a0(8'hC1); io_a0(8'h3F); io_a0(8'h82); io_a0(8'h3F);
        io_a0(8'h00); io_a0(8'h00); io_a0(8'hFF); io_a0(8'h3F);
        io_a2(8'h6C);
      end
      grcg_wr(8'h7C, 8'h00);
      checks = checks + 1;
      if ((dut_gdc2.d_state === 3'd0) || (dut_gdc2.d_left == 16'd0))
        fail("the GRCG-off write did not land mid-walk (vacuous case)");
      wait_idle_bounded(name);
      split = -1;
      for (k = 0; k < 64; k = k + 1) begin
        for (p = 0; p < 4; p = p + 1)
          cpu_rd_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], w[p]);
        is_grcg  = (w[0] === eb) && (w[1] === er) && (w[2] === eg) && (w[3] === ee);
        // Plain WRITE, REPLACE, WG 0: the 7220 replicates data bit 0 (GDCWG.CSV WG0 rows) into the
        // MASK 0080 pixel, CPU bit 0x0001 (GDCCURS MASK_0001 expected-cpu=0080), on plane R only.
        is_plain = (w[0] === 16'hF0F0) && (w[1] === 16'hF0F1) && (w[2] === 16'hF0F0) && (w[3] === 16'hF0F0);
        checks = checks + 1;
        if (split < 0) begin
          if (!is_grcg) begin
            split = k;
            if (!is_plain) begin
              $display("MISMATCH %0s word %0d: %04x %04x %04x %04x is neither the GRCG nor the plain store",
                       name, k, w[0], w[1], w[2], w[3]);
              errors = errors + 1;
            end
          end
        end else if (!is_plain) begin
          $display("MISMATCH %0s word %0d after the switch: %04x %04x %04x %04x, want the plain store",
                   name, k, w[0], w[1], w[2], w[3]);
          errors = errors + 1;
        end
      end
      checks = checks + 1;
      if (split == 0) fail("no word was drawn through the GRCG before the off write");
      checks = checks + 1;
      if (split < 0) fail("every word went through the GRCG after it was turned off (route latched per draw)");
      $display("NOTE %0s: %0d words through the GRCG, %0d plain", name, (split < 0) ? 64 : split,
               (split < 0) ? 0 : 64 - split);
    end
  endtask

  // XE10L /GDCRUN GCH_D0 and GCH_IDLE (tools/hwprobe/xe10t/sec_gdcrs.inc gr_s44, gr_s47; sec_gdcrun.inc
  // gr_row): gdcfig's last character, GCHRD zoom 2 direction 0 under GRCG RMW (tiles FF FF FF 00), replayed at
  // the probe's own I/O times, XE10T's 639 ns a 0xA0 read and 317 ns a 0x7C write
  // (docs/probes/XE10T-XE10.TXT:312, :396), each idle wait (vc_gidle) polling 0xA0 until (status & 0C) = 04.
  // D0: the GRCG off, two idle waits, the st read; IDLE: an idle wait, the GRCG off, two idle waits, the st
  // read. Both rows leave the whole character on plane B and nothing on R or G
  // (docs/probes/XAUTO2-XE10-GDCRUN.TXT:260-266, :287-293). Asserted: every wait through 1.60 us after the
  // command reads idle at its first poll, and the IDLE row's st read (2.88 us) reads DRAWING (st=4C). The D0
  // st read and the IDLE row's third poll both fall 2.24 us after the command and read 4C and idle: a fixed
  // start delay meets one of them, so neither is asserted.
  localparam integer GCH_N = 28;
  reg [14:0] gch_off [0:GCH_N-1];
  reg [15:0] gch_b   [0:GCH_N-1];
  initial begin : gch_words
    integer r;
    for (r = 0; r < 14; r = r + 1) begin
      gch_off[2*r] = 15'h746C + 15'd80 * r[14:0];
      gch_off[2*r+1] = 15'h746E + 15'd80 * r[14:0];
      gch_b[2*r] = (r < 2 || r > 11) ? 16'h0F00 : 16'h3000;
      gch_b[2*r+1] = (r < 2) ? 16'h00FC : (r < 6) ? 16'h0003 : (r < 12) ? 16'h00C3 : 16'h00CC;
    end
  end

  task automatic status_at(input realtime t, input want, input [1023:0] what);
    begin
      #(t - $realtime);
      io_addr = 8'hA0;
      #1;
      checks = checks + 1;
      if (io_dout[3] !== want) begin
        $display("MISMATCH %0s: status %02x, DRAWING %0d expected %0d @ %0t", what, io_dout, io_dout[3], want, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic gidle(inout realtime t, input [1023:0] what);
    integer n;
    begin
      n = 0;
      do begin
        t = t + 639.0;
        #(t - $realtime);
        io_addr = 8'hA0;
        #1;
        n = n + 1;
        checks = checks + 1;
        // No capture backs this check: the Xe10 read DRAWING clear during a running GCHRD (GCH_D104US
        // st=0C after two idle waits, 14 of 28 words on R and G, docs/probes/XAUTO2-XE10-GDCRUN.TXT:268,
        // :272-275); it holds the core's steady DRAWING bit.
        if (((io_dout & 8'h0C) === 8'h04) && (dut_gdc2.d_state !== 3'd0)) begin
          $display("MISMATCH %0s: the status reads idle while the engine draws @ %0t", what, $time);
          errors = errors + 1;
        end
      end while (((io_dout & 8'h0C) !== 8'h04) && (n < 100000));
      if (n >= 100000) $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: FAIL (%0s: the status never read idle)", what);
      checks = checks + 1;
      if ((t <= t_cmd + 1600.0) && (n != 1)) begin
        $display("MISMATCH %0s: the idle wait took %0d polls, the Xe10 returns at the first @ %0t", what, n, $time);
        errors = errors + 1;
      end
    end
  endtask

  realtime t_cmd;
  task automatic gch_row(input [1023:0] name, input idle);
    integer k, p, ln;
    realtime t0, t;
    reg [15:0] w;
    begin
      for (p = 0; p < 4; p = p + 1)
        for (ln = 0; ln < 70; ln = ln + 1)
          for (k = 0; k < 8; k = k + 1)
            cpu_wr_word(p[1:0], 15'h6748 + 15'd80 * ln[14:0] + 15'd2 * k[14:0], 16'h0000);
      io_a2(8'h23);
      grcg_wr(8'h7C, 8'hC0);
      grcg_wr(8'h7E, 8'hFF); grcg_wr(8'h7E, 8'hFF); grcg_wr(8'h7E, 8'hFF); grcg_wr(8'h7E, 8'h00);
      io_a2(8'h78);
      io_a0(8'h3E); io_a0(8'h41); io_a0(8'h01); io_a0(8'h79);
      io_a0(8'h41); io_a0(8'h41); io_a0(8'h3E); io_a0(8'h00);
      io_a2(8'h46); io_a0(8'h01);
      io_a2(8'h49); io_a0(8'h36); io_a0(8'h7A); io_a0(8'h80);
      io_a2(8'h4C);
      io_a0(8'h10); io_a0(8'h07); io_a0(8'h00); io_a0(8'h08); io_a0(8'h00); io_a0(8'h08);
      io_a0(8'h00); io_a0(8'hFF); io_a0(8'h3F); io_a0(8'hFF); io_a0(8'h3F);
      @(negedge clk_sys);
      io_addr = 8'hA2; io_din = 8'h68; io_wr = 1'b1;
      @(posedge clk_sys);
      t0 = $realtime;
      t_cmd = t0;
      t = t0;
      @(negedge clk_sys);
      io_wr = 1'b0;
      if (idle) gidle(t, {name, " wait 1"});
      t = t + 317.0;
      #(t - $realtime);
      grcg_wr(8'h7C, 8'h00);
      gidle(t, {name, " wait 2"});
      gidle(t, {name, " wait 3"});
      if (idle) status_at(t + 639.0, 1'b1, {name, " st"});
      wait_idle_bounded(name);
      for (k = 0; k < GCH_N; k = k + 1) begin
        cpu_rd_word(2'd0, gch_off[k], w);
        check16(w, gch_b[k], {name, " plane B"});
        cpu_rd_word(2'd1, gch_off[k], w);
        check16(w, 16'h0000, {name, " plane R"});
        cpu_rd_word(2'd2, gch_off[k], w);
        check16(w, 16'h0000, {name, " plane G"});
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    reg [15:0] w;

    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    // NP2kai withrmw (io/gdc_pset.c:63-77): data = the unit's pixel (CPU word bit 0x0001 for MASK 0x0080), each plane (old & ~data) | (tile & data).
    $display("CHECK 1: GRCG RMW draw, GRCG turned off mid-walk");
    off_case("RMW draw, GRCG off mid-walk", 1'b0, 8'hC0, 8'hFF, 8'h00, 8'hFF, 8'h00, 16'hF0F1, 16'hF0F0, 16'hF0F1, 16'hF0F0);

    // NP2kai withtdw (io/gdc_pset.c:51-61): the tile word to every plane, whatever the pixel.
    $display("CHECK 2: GRCG TDW draw, GRCG turned off mid-walk");
    off_case("TDW draw, GRCG off mid-walk", 1'b0, 8'h80, 8'h33, 8'h55, 8'h00, 8'h00, 16'h3333, 16'h5555, 16'h0000, 16'h0000);

    // A figure draws its dots on the same rule (GCH_D104US is a GCHRD character).
    $display("CHECK 3: GRCG RMW FIGD line, GRCG turned off mid-figure");
    off_case("RMW line, GRCG off mid-figure", 1'b1, 8'hC0, 8'hFF, 8'h00, 8'hFF, 8'h00, 16'hF0F1, 16'hF0F0, 16'hF0F1, 16'hF0F0);

    $display("CHECK 5: GCH_D0, the GRCG off straight after the GCHRD command");
    gch_row("GCH_D0", 1'b0);
    $display("CHECK 6: GCH_IDLE, the GRCG off after the idle wait");
    gch_row("GCH_IDLE", 1'b1);

    $display("CHECK 4: the CPU's GVRAM port still answers, plain");
    cpu_wr_word(2'd2, 15'h0200, 16'hA55A);
    cpu_rd_word(2'd2, 15'h0200, w);
    check16(w, 16'hA55A, "plain CPU store after the draws");

    // Multi-unit WDAT CLEAR started with GRCG on, GRCG turned off mid-walk: prefix units write
    // nothing (CLEAR through GRCG leaves every plane untouched, W_C0_CLR), suffix units after GRCG
    // off clear bit 0 on plane R only (F0F1 -> F0F0). FAIL-FIRST: d_color latched 0000 at launch.
    $display("CHECK 7: GRCG RMW WDAT CLEAR, GRCG turned off mid-walk");
    begin : wdat_clear_off
      integer k, p, split;
      reg [15:0] cw [0:3];
      reg        is_grcg, is_plain;
      for (k = 0; k < 64; k = k + 1)
        for (p = 0; p < 4; p = p + 1)
          cpu_wr_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], 16'hF0F1);
      grcg_wr(8'h7C, 8'hC0);
      grcg_wr(8'h7E, 8'hFF); grcg_wr(8'h7E, 8'h00); grcg_wr(8'h7E, 8'hFF); grcg_wr(8'h7E, 8'h00);
      io_a2(8'h47); io_a0(8'd40);
      gdc_csrw(16'h8800, 8'h00);
      gdc_mask(16'h0080);
      gdc_vectw(3'd0, 16'd63);
      gdc_write2(8'h22, 8'hFF, 8'hFF);
      grcg_wr(8'h7C, 8'h00);
      checks = checks + 1;
      if ((dut_gdc2.d_state === 3'd0) || (dut_gdc2.d_left == 16'd0))
        fail("WDAT CLEAR GRCG-off write did not land mid-walk (vacuous case)");
      wait_idle_bounded("WDAT CLEAR, GRCG off mid-walk");
      split = -1;
      for (k = 0; k < 64; k = k + 1) begin
        for (p = 0; p < 4; p = p + 1)
          cpu_rd_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], cw[p]);
        is_grcg  = (cw[0] === 16'hF0F1) && (cw[1] === 16'hF0F1) && (cw[2] === 16'hF0F1) && (cw[3] === 16'hF0F1);
        is_plain = (cw[0] === 16'hF0F1) && (cw[1] === 16'hF0F0) && (cw[2] === 16'hF0F1) && (cw[3] === 16'hF0F1);
        checks = checks + 1;
        if (split < 0) begin
          if (!is_grcg) begin
            split = k;
            if (!is_plain) begin
              $display("MISMATCH WDAT CLEAR word %0d: %04x %04x %04x %04x", k, cw[0], cw[1], cw[2], cw[3]);
              errors = errors + 1;
            end
          end
        end else if (!is_plain) begin
          $display("MISMATCH WDAT CLEAR word %0d after switch: %04x %04x %04x %04x", k, cw[0], cw[1], cw[2], cw[3]);
          errors = errors + 1;
        end
      end
      checks = checks + 1;
      if (split == 0) fail("WDAT CLEAR: no prefix unit stayed untouched under GRCG");
      checks = checks + 1;
      if (split < 0) fail("WDAT CLEAR: no suffix unit cleared bit 0 after GRCG off");
    end

    // ==== VERDICT ====
    $display("NOTE gdc2_grcg_off: %0d checks, %0d errors", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_GRCG_OFF: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: FAIL (%0d errors over %0d checks)", errors, checks);
    end
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: TIMEOUT");
  end

endmodule
