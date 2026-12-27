`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A READ ID that finds its header answers only once the ID field has passed the head, as the uPD765A reads it off the spinning medium (MAME src/devices/machine/upd765.cpp read_id_continue, the result only at COMMAND_DONE): back-to-back READ IDs complete one sector period of the track apart - REV / sectors at 360 rpm on the 1 MB interface and at 300 rpm once port 0x04BE selects it, the Xe10's periods between neighbouring headers within 1 % and its index crossing (R = last to R = 1) within 3 % (docs/probes/XE10FD-XE10-F2A.TXT `RIDRUN`, 8 x 1024: 5917 and 9816 ARTIC ticks of a 51200-tick turn; -F2B.TXT `RIDRUN`, 26 x 256: 1832 and 5434), and at 300 rpm, which no capture measures, neighbours within [0.85, 1.05] of REV / sectors and the crossing no shorter (printed UNMEASURED) - no answer ever comes within the 160 us an MFM ID field takes to read, the MSR shows CB alone (no RQM, no DIO) while the field is searched, and the seven-byte answer {hd<<2|us, 0, 0, C, H, R, N} still carries the track register and the header's R/N, so a driver that sets its "interrupt expected" bit after the last command byte (Windows 95 HSFLOP.PDR's media check, obj3 0x3015E8 `mov al,0x4a` .. 0x3015FD `or byte [0x100980],0x2`) cannot lose the interrupt to an instant answer.
// EXPECTED VALUES. The chip: READ ID reads "the first ID field it can find" (NEC uPD765A data
// sheet), MAME upd765.cpp read_id_continue (SEARCH_ADDRESS_MARK_HEADER, then COMMAND_DONE) and
// msr_r (PHASE_EXEC: CB, RQM only for a data byte). The machine: twenty back-to-back READ IDs on
// a 1.2 MB track complete 5910 ARTIC ticks (19.2 ms) apart, one sector of the 166.7 ms
// revolution (XE10T-XE10-FDC.TXT). An MFM ID field is at least 10 bytes (A1 A1 A1 FE C H R N
// CRC CRC) at 500 kbit/s = 160 us. The answer bytes: NP2kai fdcsend_success7 (io/fdc.c) with C
// from the track register and R/N from the header (fdd_readid_d88). NP2kai answers at once and
// defers only the interrupt by 512 CPU clocks; the chip and the capture are followed.

// ==== DUT ====

module tb_pc9821_fdc_readid_wait;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam integer HZ      = 1_200_000;
  localparam integer REV_360 = HZ / 6;
  localparam integer REV_300 = HZ / 5;
  localparam integer ID_MIN  = HZ / 6250;

  reg        cs = 0, wr = 0, rd = 0;
  reg  [2:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire       irq;
  wire       strap_2hd;

  wire       media_req, media_req_hdr, media_adv;
  wire [1:0] media_unit;
  wire [7:0] media_c, media_h, media_r, media_n, media_idx;
  wire       media_dma_drq;
  wire [7:0] media_dma_dout;
  reg        sim_hdrv = 1'b0;
  reg  [7:0] sim_hr = 8'h00;
  reg  [7:0] sim_hs = 8'd8;

  pc9821_fdc #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .win_2dd(1'b0), .strap_2hd(strap_2hd),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present(4'b0001), .writeprotect(4'b0001),
      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(media_req), .media_req_hdr(media_req_hdr), .media_unit(media_unit),
      .media_c(media_c), .media_h(media_h), .media_tc(), .media_hd(), .media_mf(), .media_2hd(),
      .media_rpm(), .media_r(media_r), .media_n(media_n),
      .media_idx(media_idx),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(sim_hdrv),
      .media_err(1'b0), .media_dout(8'h00),
      .media_hr(sim_hr), .media_hn(8'h02), .media_hs(sim_hs),
      .media_adv(media_adv),
      .dma_drq(media_dma_drq), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0),
      .dma_dout(media_dma_dout)
  );

  always @(posedge clk)
    if (reset) sim_hdrv <= 1'b0;
    else if (media_req) begin
      sim_hdrv <= media_req_hdr;
      sim_hr   <= media_idx + 8'd1;
    end

// ==== CHECKS ====
  integer fails = 0;
  integer i, n, t;

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_FDC_READID_WAIT: watchdog timeout (no verdict reached)");
  end

  task automatic wr8(input [2:0] a, input [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 1; rd = 0; din = d;
      @(posedge clk);
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask

  reg [7:0] rd_val;
  task automatic rd8(input [2:0] a);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 0; rd = 1;
      #1 rd_val = dout;
      @(posedge clk);
      @(negedge clk); cs = 0; rd = 0;
    end
  endtask

  task automatic expect8(input [7:0] got, input [7:0] want, input [8*56-1:0] what);
    if (got !== want) begin
      $display("  FAIL: %0s: got %02x, expected %02x", what, got, want);
      fails = fails + 1;
    end
  endtask

  reg [7:0] g_rs [0:7];
  integer   g_rlen;
  task automatic get_result;
    begin
      g_rlen = 0;
      for (i = 0; i < 8; i = i + 1) g_rs[i] = 8'hFF;
      rd8(3'd0);
      while (((rd_val & 8'h40) != 0) && (g_rlen < 8)) begin
        rd8(3'd1);
        g_rs[g_rlen] = rd_val;
        g_rlen = g_rlen + 1;
        rd8(3'd0);
      end
    end
  endtask

  integer msr_ok;
  task automatic readid(input [7:0] want_r, input [8*40-1:0] what);
    begin
      wr8(3'd1, 8'h4A); wr8(3'd1, 8'h00);
      t = 0; msr_ok = 1;
      while (!irq && t < 2 * REV_300) begin
        @(negedge clk); t = t + 1;
        if (t == ID_MIN / 2) begin
          #1;
          cs = 1; addr = 3'd0; rd = 1; #1;
          if ((dout & 8'hD0) !== 8'h10) msr_ok = 0;
          @(posedge clk); @(negedge clk); cs = 0; rd = 0; t = t + 1;
        end
      end
      if (msr_ok == 0) begin
        $display("  FAIL: %0s: the MSR while the ID field is searched is not CB alone (RQM/DIO set, or no CB)", what);
        fails = fails + 1;
      end
      if (t < ID_MIN) begin
        $display("  FAIL: %0s: the answer came %0d clocks after the command, before an ID field could be read (%0d)",
                 what, t, ID_MIN);
        fails = fails + 1;
      end
      get_result;
      if (g_rlen !== 7) begin
        $display("  FAIL: %0s: result length %0d, expected 7", what, g_rlen);
        fails = fails + 1;
      end
      expect8(g_rs[0], 8'h00, {what, ": ST0 = hd<<2|us"});
      expect8(g_rs[1], 8'h00, {what, ": ST1"});
      expect8(g_rs[2], 8'h00, {what, ": ST2"});
      expect8(g_rs[3], 8'h00, {what, ": C = the track register"});
      expect8(g_rs[4], 8'h00, {what, ": H"});
      expect8(g_rs[5], want_r, {what, ": R = the header's"});
      expect8(g_rs[6], 8'h02, {what, ": N = the header's"});
      if (irq) begin
        $display("  FAIL: %0s: the interrupt outlived the result phase", what);
        fails = fails + 1;
      end
    end
  endtask

  task automatic recal;
    begin
      wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
      t = 0;
      while (!irq && t < 100000) begin @(negedge clk); t = t + 1; end
      wr8(3'd1, 8'h08);
      get_result;
      expect8(g_rs[0], 8'h20, "RECALIBRATE: SENSE INT ST0 = SE|us");
    end
  endtask

  // The Xe10's READ ID runs, in ARTIC ticks of a 51200-tick turn at 360 rpm: 8 x 1024, neighbours 5913-5922 and
  // 9814-9818 across the index (docs/probes/XE10FD-XE10-F2A.TXT `RIDRUN`); 26 x 256, neighbours 1827-1835 and
  // 5434-5435 (-F2B.TXT `RIDRUN`). Neighbours are held to 1 % of 5917 and 1832, the index crossing to 3 % of 9816 and
  // 5434 (the core keeps one gap for both formats). 300 rpm is not measured: there the neighbours are held to
  // [0.85, 1.05] x rev / spt and the crossing to at least that, printed UNMEASURED.
  integer per, lo, hi, glo, ghi, cyc, last_done, c2c;
  always @(posedge clk) cyc <= reset ? 0 : cyc + 1;
  task automatic run(input integer rev, input integer spt, input integer per_art, input integer gap_art,
                     input [8*40-1:0] what);
    begin
      if (per_art != 0) begin
        per = (rev * per_art) / 51200;
        lo  = (per * 99) / 100;
        hi  = (per * 101) / 100;
        glo = ((rev * gap_art) / 51200 * 97) / 100;
        ghi = ((rev * gap_art) / 51200 * 103) / 100;
      end else begin
        per = rev / spt;
        lo  = (per * 85) / 100;
        hi  = (per * 105) / 100;
        glo = lo;
        ghi = rev;
      end
      recal;
      for (n = 0; n < spt + 2; n = n + 1) begin
        readid(8'(((n % spt) + 1)), what);
        c2c = cyc - last_done;
        last_done = cyc;
        if (n != 0 && ((n % spt) == 0)) begin
          $display("  %0s: %0s #%0d: %0d clocks across the index (%0d.%02d periods), want [%0d, %0d]",
                   (per_art != 0) ? "checked" : "UNMEASURED", what, n, c2c, c2c / per, ((c2c % per) * 100) / per,
                   glo, ghi);
          if (c2c < glo || c2c > ghi) begin
            $display("  FAIL: %0s #%0d: %0d clocks across the index, outside [%0d, %0d]", what, n, c2c, glo, ghi);
            fails = fails + 1;
          end
        end else if (n != 0 && (c2c < lo || c2c > hi)) begin
          $display("  FAIL: %0s #%0d: %0d clocks between neighbouring answers, outside one sector period [%0d, %0d]",
                   what, n, c2c, lo, hi);
          fails = fails + 1;
        end
      end
    end
  endtask

  initial begin
    reset = 1; repeat (4) @(negedge clk);
    reset = 0; repeat (2) @(negedge clk);
    last_done = 0;
    if (strap_2hd !== 1'b1) begin
      $display("  FAIL: the controller must come up on the 1 MB interface (chgreg = 3)");
      fails = fails + 1;
    end

    sim_hs = 8'd8;
    run(REV_360, 8, 5917, 9816, "360 rpm, 8 sectors");

    sim_hs = 8'd26;
    run(REV_360, 26, 1832, 5434, "360 rpm, 26 sectors");

    wr8(3'd3, 8'h11);
    sim_hs = 8'd18;
    run(REV_300, 18, 0, 0, "300 rpm, 18 sectors");

    // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_FDC_READID_WAIT: FAIL (%0d errors)", fails);
    $display("TB_PC9821_FDC_READID_WAIT: PASS");
    $finish;
  end

endmodule
