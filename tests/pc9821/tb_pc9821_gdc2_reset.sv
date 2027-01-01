`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The graphics GDC's RESET command (00, 01, 09 on 0xA2) acts at the port, ahead of the command FIFO: sent during a 4096-dot FIGD, at 60 phases of the draw engine and of a GVRAM port of varying latency, with the FIFO empty or full, it clears 0xA0 status bit 3 at once as the Xe10 does (docs/probes/gdc-conformance/xe10-2.5MHz/GDCRESET.CSV RESET_DURING_DRAW), no further dot is written, no GVRAM request is withdrawn before its grant, and a line sent straight after draws every dot. EAD and MASK are kept, the cursor one dot past the last one drawn, as kit 14 reads them (docs/probes/KIT14-XE10-GRST.TXT R00_FIGD csrr=E4 6E F0 80 00 after 71 dots, R09_IDLE csrr0=2341F00FF0; MAME clears both). The rest is MAME's upd7220.cpp:1214-1262: the queued bytes never run, 00 and 01 blank the display and 09 does not, and the next eight bytes load as SYNC, also when RESET cut a VECTW short. FAIL-FIRST: without RESET the line draws to its end with DRAWING set, the FIFO stays full, the display stays on and the SYNC bytes are lost; with MAME's clear EAD and MASK read 0, and with the cursor written back only at a draw's end they read the line's start.

`default_nettype none

module tb_pc9821_gdc2_reset;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;
  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 8'hA0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_disp;
  wire gfx_win_off;
  reg [9:0] vline = 10'd0;
  localparam [9:0] VTOTAL = 10'd520;

  wire        mem_valid, mem_write;
  wire [14:0] mem_offset;
  wire [31:0] mem_din;
  wire [3:0]  mem_be;
  reg         mem_ready = 0, mem_resp = 0;

  // ==== DUT ====
  pc9821_gdc2 #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(io_dout),
      .vline(vline), .vtotal(VTOTAL), .m_vbp(6'd25), .display_page(1'b0),
      .pegc_256(1'b0), .gdc_5m(1'b0), .stat_blank(1'b0), .stat_vsync(1'b0),
      .gfx_disp(gfx_disp), .gfx_win_off(gfx_win_off),
      /* verilator lint_off PINCONNECTEMPTY */
      .gfx_line_addr(), .gfx_walk_page(), .gfx_grph_on(),
      .mem_route_egc(), .mem_route_grcg(), .mem_page(), .mem_plane(),
      /* verilator lint_on PINCONNECTEMPTY */
      .egc_mem_gate(1'b0), .grcg_cg_gate(1'b0), .access_page(1'b0),
      .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
      .mem_offset(mem_offset), .mem_din(mem_din), .mem_be(mem_be),
      .mem_resp(mem_resp), .mem_rdata(32'd0)
  );

  // ==== GVRAM PORT: a slow one, that checks the handshake ====
  integer errors = 0, checks = 0, writes = 0, rd_wait = 0, rdy_wait = 0, lat = 0;
  reg prev_valid = 0, prev_ready = 0;
  always @(posedge clk_sys) begin
    mem_ready <= 0;
    mem_resp  <= 0;
    if (mem_valid && !mem_ready) begin
      if (rdy_wait >= lat) begin mem_ready <= 1; rdy_wait = 0; end
      else rdy_wait = rdy_wait + 1;
    end
    if (mem_valid && mem_ready) begin
      if (mem_write) writes = writes + 1;
      else begin
        if (rd_wait != 0) begin errors = errors + 1; $display("MISMATCH a read while one is outstanding"); end
        rd_wait = lat + 1;
      end
    end else if (rd_wait != 0) begin
      rd_wait = rd_wait - 1;
      if (rd_wait == 0) mem_resp <= 1;
    end
    if (prev_valid && !prev_ready && !mem_valid) begin
      errors = errors + 1;
      $display("MISMATCH a request was withdrawn before its grant @ %0t", $time);
    end
    prev_valid <= mem_valid;
    prev_ready <= mem_ready;
  end

  // ==== STIMULUS ====
  task automatic check(input bit cond, input [8*72-1:0] what);
    begin
      checks = checks + 1;
      if (!cond) begin errors = errors + 1; $display("MISMATCH %0s @ %0t", what, $time); end
    end
  endtask
  task automatic io_w(input [7:0] a, input [7:0] b);
    begin
      @(negedge clk_sys); io_addr = a; io_din = b; io_wr = 1;
      @(negedge clk_sys); io_wr = 0; io_addr = 8'hA0;
    end
  endtask
  task automatic cmd(input [7:0] b);  io_w(8'hA2, b); endtask
  task automatic par(input [7:0] b);  io_w(8'hA0, b); endtask
  task automatic status(output [7:0] v);
    begin @(negedge clk_sys); io_addr = 8'hA0; #1 v = io_dout; end
  endtask
  task automatic idle;
    reg [7:0] v;
    begin
      repeat (8) @(negedge clk_sys);
      status(v);
      while (v[3] || !v[2]) status(v);
      repeat (8) @(negedge clk_sys);
    end
  endtask
  task automatic csrr(output [39:0] v);
    reg [7:0] s;
    integer k;
    begin
      cmd(8'hE0);
      repeat (8) @(negedge clk_sys);
      for (k = 0; k < 5; k = k + 1) begin
        @(negedge clk_sys); io_addr = 8'hA2; io_rd = 1;
        @(negedge clk_sys); io_rd = 0; #1 v[39 - 8*k -: 8] = io_dout;
        io_addr = 8'hA0;
      end
    end
  endtask
  task automatic csrw(input [15:0] ead, input [7:0] hi);
    begin cmd(8'h49); par(ead[7:0]); par(ead[15:8]); par(hi); end
  endtask
  // A horizontal line of n dots, as the suite's FIGD rows write it.
  task automatic line(input integer n);
    reg [13:0] d, d2;
    begin
      d = -(n - 1); d2 = -2 * (n - 1);
      cmd(8'h78); par(8'hFF); par(8'hFF);
      cmd(8'h23);
      csrw(16'h4000, 8'h00);
      cmd(8'h4C); par(8'h0A); par(8'((n - 1) & 255)); par(8'((n - 1) >> 8));
      par(d[7:0]); par({2'd0, d[13:8]}); par(d2[7:0]); par({2'd0, d2[13:8]});
      par(8'h00); par(8'h00); par(8'hFF); par(8'h3F);
      cmd(8'h6C);
    end
  endtask

  // Measure the live ZOOM register via a 1x1 GCHRD ((zoom+1)^2 dots).
  task automatic probe_zoom_dots(output integer dots);
    integer w_start, lat_save, g;
    reg [7:0] s;
    begin
      lat_save = lat;
      lat = 0;
      w_start = writes;
      cmd(8'h23);
      cmd(8'h78); repeat (8) par(8'hFF);
      csrw(16'h4000, 8'h00);
      cmd(8'h4C); par(8'h10); par(8'h00); par(8'h00);
      par(8'h01); par(8'h00); par(8'h01); par(8'h00);
      par(8'hFF); par(8'h3F); par(8'hFF); par(8'h3F);
      cmd(8'h68);
      g = 0;
      status(s);
      while (!s[3] && g < 1000) begin status(s); g = g + 1; end
      idle;
      dots = writes - w_start;
      lat = lat_save;
    end
  endtask

  // Snapshot SYNC vertical window at w_start (vline == VTOTAL - 2) and measure active window on gfx_win_off.
  task automatic probe_sync_window(output integer active_start, output integer active_len);
    integer y;
    begin
      // Advance monotonically from current vline through VTOTAL-1 -> 0 to snapshot at VTOTAL-2.
      for (y = vline; y < VTOTAL; y = y + 1) begin
        @(negedge clk_sys); vline = y[9:0];
      end
      @(negedge clk_sys); vline = 10'd0;
      active_start = -1;
      active_len = 0;
      for (y = 0; y < VTOTAL; y = y + 1) begin
        @(negedge clk_sys); vline = y[9:0];
        #1;
        if (!gfx_win_off) begin
          if (active_start < 0) active_start = y;
          active_len = active_len + 1;
        end
      end
      @(negedge clk_sys); vline = 10'd0;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st;
  reg [39:0] cur;
  reg [7:0] rc;
  integer w0, wl, n, phase, c, zdots, astart, alen;
  reg [15:0] xe, xm;
  initial begin
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    for (c = 0; c < 3; c = c + 1) begin
      rc = (c == 0) ? 8'h00 : (c == 1) ? 8'h01 : 8'h09;

      // RESET during a FIGD with a full FIFO, at every phase of the draw engine and of the GVRAM port.
      for (phase = 0; phase < 60; phase = phase + 1) begin
        lat = phase % 7;
        cmd(8'h46); par(8'h05);
        cmd(8'h0D);
        wl = writes;
        line(4096);
        if (phase[0]) begin : fill
          integer k;
          for (k = 0; k < 8; k = k + 1) begin cmd(8'h46); par(8'h0A); end
        end
        repeat (200 + phase) @(negedge clk_sys);
        status(st);
        check(st[3], "the line draws before RESET");
        if (phase[0]) check(st[1], "the FIFO is full before RESET");
        cmd(rc);
        status(st);
        check(!st[3], "RESET clears DRAWING");
        check(st[2] && !st[1], "RESET empties the FIFO");
        repeat (40) @(negedge clk_sys);
        w0 = writes;
        repeat (2000) @(negedge clk_sys);
        check(writes == w0, "no dot is drawn after RESET");
        check(gfx_disp == (rc == 8'h09), "00 and 01 blank the display, 09 does not");
        // EAD and MASK stay where the line stopped, one dot past the last one drawn: docs/probes/KIT14-XE10-GRST.TXT:27
        // `R00_FIGD s1=04 p0=A7B5 tr=- ip=1 csrr=E4 6E F0 80 00 d=71` (CSRW 6EE0 dAD 0, 71 dots).
        n = writes - wl;
        xe = 16'h4000 + 16'(n / 16);
        xm = 16'h0001 << (n % 16);
        csrr(cur);
        check(cur == {xe[7:0], xe[15:8], 8'hF0, xm[7:0], xm[15:8]}, "RESET leaves EAD and MASK one dot past the last drawn");
        if (phase[0]) begin
          probe_zoom_dots(zdots);
          check(zdots == 36, "the bytes queued before RESET never run (zoom stays 5 -> 6x6 dots)");
        end
      end

      // RESET with nothing drawing keeps the cursor and MASK: docs/probes/KIT14-XE10-GRST.TXT:31
      // `R09_IDLE csrr0=2341F00FF0` (CSRW 23 41 00, MASK F00F, 09 and its SYNC bytes, CSRR).
      csrw(16'h4123, 8'h00);
      cmd(8'h4A); par(8'h0F); par(8'hF0);
      idle;
      cmd(rc);
      csrr(cur);
      check(cur == 40'h2341F00FF0, "an idle RESET keeps EAD and MASK");
      par(8'h02); par(8'h26); par(8'h03); par(8'h11); par(8'h83); par(8'h07); par(8'h90); par(8'h65);

      // A clean command straight after RESET.
      lat = 5;
      line(4096);
      repeat (300) @(negedge clk_sys);
      cmd(rc);
      line(9);
      @(negedge clk_sys); w0 = writes;
      idle;
      check(writes - w0 == 9, "a line sent straight after RESET draws all its dots");

      // RESET between a command's parameters: the rest load as SYNC, not into the command.
      csrw(16'h4321, 8'h00);
      cmd(8'h46); par(8'h03);
      cmd(8'h4C); par(8'h0A); par(8'h11);
      cmd(rc);
      par(8'h02); par(8'h4E); par(8'h4B); par(8'h0C); par(8'h83); par(8'h06); par(8'hE0); par(8'h95);
      idle;
      // VECTW received DC low byte 0x11 and high byte stayed 0x00 (18 units), not 0x02 (530 units).
      w0 = writes;
      cmd(8'h20); par(8'hFF); par(8'hFF);
      idle;
      check((writes - w0) == 18, "RESET ends VECTW's parameters (DC stayed 0x0011 -> 18 writes)");
      probe_sync_window(astart, alen);
      check((astart == 12) && (alen == 480), "the bytes after RESET load as SYNC (svbp=0x25, sal=0x1E0)");
      par(8'h77);
      idle;
      probe_sync_window(astart, alen);
      check((astart == 12) && (alen == 480), "a ninth byte is dropped");
      cmd(8'h0F); par(8'h02); par(8'h26); par(8'h03); par(8'h11); par(8'h83); par(8'h07); par(8'h90); par(8'h65);

      // SYNC bytes that follow a RESET in mid-draw.
      line(4096);
      repeat (300) @(negedge clk_sys);
      cmd(rc);
      par(8'h02); par(8'h4E); par(8'h4B); par(8'h0C); par(8'h83); par(8'h06); par(8'hE0); par(8'h95);
      idle;
      probe_sync_window(astart, alen);
      check((astart == 12) && (alen == 480), "SYNC bytes after a RESET in mid-draw load");
      cmd(8'h0F); par(8'h02); par(8'h26); par(8'h03); par(8'h11); par(8'h83); par(8'h07); par(8'h90); par(8'h65);
      idle;
    end

    // R1 (#44a): RESET landing on the exact final-unit completion cycle of WDAT must keep the
    // stepped cursor/mask (must not latch d_kill and overwrite CSRR backwards on the next cycle).
    begin : r1_wdat_done
      integer guard, dly;
      lat = 0;
      for (dly = 0; dly < 8; dly = dly + 1) begin
        csrw(16'h4000, 8'h00);
        cmd(8'h4A); par(8'h01); par(8'h00); // MASK = 0x0001
        cmd(8'h4C); par(8'h02); par(8'h00); par(8'h00); // dir 2 (+x), DC=0 (1 dot)
        cmd(8'h20); par(8'hFF); par(8'hFF); // WDAT word replace
        guard = 0;
        while (!(mem_valid && mem_ready && mem_write) && guard < 2000) begin
          @(negedge clk_sys); guard = guard + 1;
        end
        check(guard < 2000, "R1 setup: observed WDAT write handshake on public mem port");
        repeat (dly) @(negedge clk_sys);
        io_addr = 8'hA2; io_din = 8'h09; io_wr = 1;
        @(negedge clk_sys); io_wr = 0; io_addr = 8'hA0;
        repeat (4) @(negedge clk_sys);
        csrr(cur);
        check(cur == 40'h0040F00200, "R1 RESET on/after WDAT completion keeps stepped mask 0x0002 (no revert)");
        idle;
      end
    end

    // R2 (#44b): RESET landing on d_load_w (pend_valid==1 in D_IDLE) must not launch a GVRAM write.
    begin : r2_dload
      lat = 0;
      csrw(16'h4000, 8'h00);
      cmd(8'h4A); par(8'hFF); par(8'hFF);
      cmd(8'h4C); par(8'h02); par(8'h00); par(8'h00);
      w0 = writes;
      cmd(8'h20); par(8'hFF);
      // Last param byte sets pend_valid on posedge; put RESET on the very next cycle (d_load_w==1).
      @(negedge clk_sys); io_addr = 8'hA0; io_din = 8'hFF; io_wr = 1;
      @(negedge clk_sys);
      io_wr = 0; io_addr = 8'hA0; #1;
      check(io_dout[3] && !mem_valid, "R2 setup: DRAWING set before mem_valid on RESET cycle");
      io_addr = 8'hA2; io_din = 8'h09; io_wr = 1;
      @(negedge clk_sys); io_wr = 0; io_addr = 8'hA0;
      repeat (30) @(negedge clk_sys);
      check(writes == w0, "R2 RESET on d_load_w launches no GVRAM write");
      line(3);
      idle;
      check((writes - w0) == 3, "R2 follow-up line runs cleanly (no latched kill)");
      idle;
    end

    // R3 (#45): RESET landing on cf_pop_v==1 must not execute the flushed FIFO byte.
    begin : r3_cfpop
      integer guard, t_drain;
      lat = 3;
      // Measure exact drain latency from DRAWING drop to FIFO_EMPTY rise for 2 queued bytes.
      cmd(8'h46); par(8'h05);
      idle;
      line(2);
      cmd(8'h46); par(8'h0A);
      guard = 0;
      status(st);
      while (st[3] && guard < 2000) begin status(st); guard = guard + 1; end
      t_drain = 0;
      while (!st[2] && t_drain < 200) begin status(st); t_drain = t_drain + 1; end
      check(t_drain >= 2, "R3 setup: observed queued FIFO drain cycles after DRAWING");
      idle;
      // Now fire RESET on the final pop cycle (t_drain - 1 cycles after DRAWING drops).
      cmd(8'h46); par(8'h05); // zoom = 5
      idle;
      line(2);
      cmd(8'h46); par(8'h0A); // queued in FIFO while line draws
      guard = 0;
      status(st);
      while (st[3] && guard < 2000) begin status(st); guard = guard + 1; end
      repeat (t_drain - 1) @(negedge clk_sys);
      io_addr = 8'hA0; #1;
      check(!io_dout[2], "R3 setup: FIFO still draining final byte on RESET cycle");
      io_addr = 8'hA2; io_din = 8'h09; io_wr = 1;
      @(negedge clk_sys); io_wr = 0; io_addr = 8'hA0;
      repeat (10) @(negedge clk_sys);
      probe_zoom_dots(zdots);
      check(zdots == 36, "R3 RESET on cf_pop_v suppresses flushed FIFO zoom param 0x0A (zoom stays 5)");
      idle;
    end

    // R4 (R41): RESET landing on the exact RDAT mem_resp cycle must leave read FIFO empty.
    begin : r4_rdat_resp
      integer guard;
      lat = 2;
      csrw(16'h4000, 8'h00);
      cmd(8'h4C); par(8'h02); par(8'h01); par(8'h00); // dir 2, DC=1 (1 word; DC=0 reads nothing)
      cmd(8'hA0); // RDAT word read
      guard = 0;
      while (!mem_resp && guard < 2000) begin
        @(negedge clk_sys); guard = guard + 1;
      end
      check(mem_resp, "R4 setup: reached RDAT mem_resp cycle");
      io_addr = 8'hA2; io_din = 8'h09; io_wr = 1;
      @(negedge clk_sys); io_wr = 0; io_addr = 8'hA0;
      repeat (6) @(negedge clk_sys);
      status(st);
      check(!st[0] && st[2], "R4 RESET on RDAT mem_resp leaves read FIFO empty (DATA_READY=0, FIFO_EMPTY=1)");
      idle;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("NOTE gdc2_reset: %0d checks", checks);
      $display("TB_PC9821_GDC2_RESET: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_GDC2_RESET: FAIL (%0d errors, %0d checks)", errors, checks);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_GDC2_RESET: TIMEOUT");
  end
endmodule

`default_nettype wire
