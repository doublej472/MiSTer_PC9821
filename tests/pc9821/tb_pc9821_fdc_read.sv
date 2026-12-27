`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// pc9821_fdc's Phase-1 data path against NP2kai io/fdc.c: with media mounted, READ DATA (0x02/0x06/0x0C and their MF variants) takes its eight parameters, walks R..EOT, and is ended either by the DMA engine's TERMINAL COUNT, whose result carries the uPD765's end-of-sector step of the last sector (the real Xe10 answers C=01 H=00 R=01 for a C0 READ DATA whose count ends on R = EOT, both R1 with EOT=1 and R1..R8 with EOT=8, docs/probes/XE10T-XE10-FDC.TXT READ1/READ8, where NP2kai forces R=1 with C unchanged; a count ending before EOT answers R+1, and with MT a count ending at side 0's EOT answers H flipped with C unchanged and at side 1's EOT H flipped with C+1, the datasheet's table and MAME upd765.cpp), or at EOT with no terminal count, which the real Xe10 ends ABNORMALLY - ST0 IC=01 with the last sector's head, ST1 EN, C/H/R the last sector's (docs/probes/XE10T-XE10-FDC2A.TXT EOT_NT/EOT_MT), where NP2kai advances C - always answering the seven-byte result {ST0,ST1,ST2,C,H,R,N}; with MT the head flips and the other side of the SAME cylinder is read; a missing sector answers ST0 IC0 with ST1 ND; a write against a write-protected medium answers IC0 with ST1 NW; READ ID reports the crcn-th header of the track with its C, H, R and N (this model's headers name the track register's cylinder and the head); in DMA mode the MSR reads CB alone (10: RQM low, no drive-busy bit) through the transfer and D0 in the result phase, the Xe10's DMA_MSR row where NP2kai shows D1, and returns to idle at the result drain; and a data command on a drive with NO media answers the seven-byte result with its interrupt, ST0 = IC0|NR|hd|us (0x48|u, READ ID too, where NP2kai's READ ID has no NR), C/H/R/N the command's (READ ID: what the previous command left), SENSE INTERRUPT STATUS then 80, inside the Xe10's timing windows (its NRRD/NRID/NRID_U2 rows), and that answer is its ONE command's: a later SEEK or RECALIBRATE of the ready unit still ends through SENSE INTERRUPT STATUS with SE|us and its PCN, no result phase (the Windows 95 floppy driver's RECALIBRATE after the BIOS's READ ID of an empty drive had replayed the stale not-ready result: device not ready on B:). The DMA model strobes one byte per DRQ with TC coincident with the final strobe, exactly pc9821_dmac's S_DEV. A non-DMA (ND) READ DATA read by polling MSR delivers exactly the medium's bytes even when each sector's bytes arrive after a fetch delay: RQM is shown only while a byte is there (NP2kai fdc_dataread drops RQM between sectors). While RQM is dropped between a PIO read's bytes the MSR keeps CB beside DIO (0x50, never DIO alone: NP2kai fdc_dataread clears only RQM and NDM). A READ DATA with N = 9 moves one 32768-byte sector (every byte compared), as do N = 8, 15, 16, 128 and 255, while N = 7 moves 16384: NP2kai's 128 << N below 8 and 128 << 8 for every N >= 8 (diskimage/fd/fdd_d88.c `if (fdc.N < 8) size = 128 << fdc.N; else size = 128 << 8;`).
// ==== DUT ====
// ==== DUT ====

module tb_pc9821_fdc_read;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  reg        cs = 0, wr = 0, rd = 0;
  reg  [2:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire       irq;
  wire       strap_2hd;

  reg        media_present = 2'b01;
  wire       media_req, media_req_hdr, media_adv;
  wire [1:0] media_unit;
  wire [7:0] media_c, media_h, media_r, media_n, media_idx;
  wire       media_ready, media_rdy, media_hdrv, media_err;
  wire [7:0] media_dout, media_hr, media_hn, media_hs;

  wire       dma_drq;
  reg        dma_dack = 0, dma_stb = 0, dma_tc = 0;
  wire [7:0] dma_dout;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .win_2dd(1'b0), .strap_2hd(strap_2hd),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present(media_present), .writeprotect(4'b0001),
      .media_chg(4'd0), .frame_tick(1'b0),
      .media_req(media_req), .media_req_hdr(media_req_hdr), .media_unit(media_unit),
      .media_c(media_c), .media_h(media_h), .media_tc(), .media_hd(), .media_mf(), .media_2hd(), .media_rpm(), .media_r(media_r), .media_n(media_n),
      .media_idx(media_idx),
      .media_ready(media_ready), .media_rdy(media_rdy), .media_hdrv(media_hdrv),
      .media_err(media_err), .media_dout(media_dout),
      .media_hr(media_hr), .media_hn(media_hn), .media_hs(media_hs),
      .media_hc(media_c), .media_hh(media_h),
      .media_adv(media_adv),
      .dma_drq(dma_drq), .dma_dack(dma_dack), .dma_stb(dma_stb), .dma_tc(dma_tc),
      .dma_dout(dma_dout)
  );

  reg        sim_xfer, sim_err, sim_hdrv;
  reg [15:0] sim_ptr;
  reg  [7:0] sim_last_r;
  integer    nrec;
  reg        rc_hdr  [0:15];
  reg  [1:0] rc_unit [0:15];
  reg  [7:0] rc_c    [0:15];
  reg  [7:0] rc_h    [0:15];
  reg  [7:0] rc_r    [0:15];
  reg  [7:0] rc_n    [0:15];

  assign media_ready = !sim_xfer;
  assign media_rdy   = sim_xfer;
  assign media_err   = sim_err;
  assign media_hdrv  = sim_hdrv;
  assign media_dout  = sim_xfer ? (sim_last_r ^ sim_ptr[7:0]) : 8'h00;
  assign media_hr    = media_idx + 8'd1;
  assign media_hn    = 8'd3;
  assign media_hs    = 8'd2;

  reg miss_en = 0;
  // N = 9 sector: NP2kai clamps 128 << 8 = 32768 bytes (fdd_d88.c fdd_read_d88).
  integer sec_last = 1023;
  integer rdy_delay = 0;
  integer rdy_cnt = 0;

  always @(posedge clk) begin
    if (reset) begin
      sim_xfer <= 1'b0; sim_err <= 1'b0; sim_hdrv <= 1'b0; sim_ptr <= 16'd0;
      sim_last_r <= 8'h00; nrec = 0;
    end else begin
      if (media_req) begin
        sim_err  <= 1'b0;
        sim_hdrv <= 1'b0;
        if (nrec < 16) begin
          rc_hdr[nrec]  = media_req_hdr;
          rc_unit[nrec] = media_unit;
          rc_c[nrec]    = media_c;
          rc_h[nrec]    = media_h;
          rc_r[nrec]    = media_r;
          rc_n[nrec]    = media_n;
        end
        nrec = nrec + 1;
        if (media_req_hdr) begin
          sim_hdrv <= 1'b1;
        end else if (miss_en) begin
          sim_err <= 1'b1;
        end else begin
          if (rdy_delay == 0) sim_xfer <= 1'b1;
          else rdy_cnt = rdy_delay;
          sim_ptr    <= 16'd0;
          sim_last_r <= media_r;
        end
      end else if (rdy_cnt != 0) begin
        rdy_cnt = rdy_cnt - 1;
        if (rdy_cnt == 0) sim_xfer <= 1'b1;
      end
      if (sim_xfer && media_adv) begin
        if (sim_ptr == sec_last[15:0]) sim_xfer <= 1'b0;
        sim_ptr <= sim_ptr + 16'd1;
      end
    end
  end

  reg [15:0] dm_left;
  reg        dm_run;
  integer    dm_n;
  reg  [7:0] dm_bytes [0:32767];

  reg armed;
  always @(posedge clk) begin
    dma_dack <= 1'b0;
    dma_stb  <= 1'b0;
    dma_tc   <= 1'b0;
    if (reset) begin
      dm_left <= 16'd0; dm_run <= 1'b0; dm_n = 0; armed <= 1'b0;
    end else if (armed) begin
      if (dm_n < 32768) dm_bytes[dm_n] = dma_dout;
      dm_n     = dm_n + 1;
      dm_left <= dm_left - 16'd1;
      if (dm_left == 16'd1) dm_run <= 1'b0;
      armed <= 1'b0;
    end else if (dm_run && dma_drq && (dm_left != 16'd0)) begin
      dma_dack <= 1'b1;
      dma_stb  <= 1'b1;
      dma_tc   <= (dm_left == 16'd1);
      armed    <= 1'b1;
    end
  end

// ==== CHECKS ====
  integer fails = 0;
  integer i, n;
  initial begin
    #1_000_000_000;
    $fatal(1, "TB_PC9821_FDC_READ: watchdog timeout (no verdict reached)");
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

  task automatic reset_dut;
    begin
      reset = 1; repeat (4) @(negedge clk);
      reset = 0; repeat (2) @(negedge clk);
      dma_dack = 0; dma_stb = 0; dma_tc = 0;
      miss_en = 0;
    end
  endtask

  task automatic expect8(input [7:0] got, input [7:0] want, input [8*80-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %02x, the reference says %02x", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  task automatic expecti(input integer got, input integer want, input [8*80-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %0d, expected %0d", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  reg [7:0] g_rs [0:6];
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

  localparam integer ND_WAIT = 2 * (50_000_000 / 5) + 100_000;
  localparam integer RID_WAIT = (50_000_000 / 5) / 2 + 100_000;
  task automatic wait_irq(input integer maxc);
    begin
      n = 0;
      while (!irq && n < maxc) begin @(negedge clk); n = n + 1; end
      if (!irq) begin
        $display("  FAIL: interrupt never came");
        fails = fails + 1;
      end
    end
  endtask

  task automatic read_cmd(input [7:0] op, input [7:0] ushd,
                          input [7:0] c, input [7:0] h, input [7:0] r,
                          input [7:0] nn, input [7:0] eot);
    begin
      wr8(3'd1, op);
      wr8(3'd1, ushd); wr8(3'd1, c); wr8(3'd1, h); wr8(3'd1, r);
      wr8(3'd1, nn); wr8(3'd1, eot); wr8(3'd1, 8'h1B); wr8(3'd1, 8'hFF);
    end
  endtask

  function automatic [7:0] pat(input [7:0] r, input integer j);
    pat = r ^ j[7:0];
  endfunction

  task automatic check_sector(input integer base, input [7:0] r);
    begin
      for (i = 0; i < 1024; i = i + 1)
        if (dm_bytes[base + i] !== pat(r, i)) begin
          $display("  FAIL: sector R=%0d byte %0d is %02x, the medium's pattern is %02x",
                   r, i, dm_bytes[base + i], pat(r, i));
          fails = fails + 1;
        end
    end
  endtask

  task automatic check_req(input integer k, input integer hdr, input integer unit,
                           input integer c, input integer h, input integer r, input integer nn,
                           input [8*40-1:0] what);
    begin
      if (rc_hdr[k] !== hdr[0] || rc_unit[k] !== unit[1:0] || rc_c[k] !== c[7:0] ||
          rc_h[k] !== h[7:0] || rc_r[k] !== r[7:0] || rc_n[k] !== nn[7:0]) begin
        $display("  FAIL: %0s: request %0d was hdr=%b unit=%0d C=%02x H=%02x R=%02x N=%02x",
                 what, k, rc_hdr[k], rc_unit[k], rc_c[k], rc_h[k], rc_r[k], rc_n[k]);
        fails = fails + 1;
      end
    end
  endtask

  task automatic arm_dma(input integer bytes);
    begin
      dm_left = bytes[15:0]; dm_n = 0; dm_run = 1;
    end
  endtask

  initial begin
    // Terminal count below EOT: R+1, C/H unchanged (uPD765 datasheet, MAME upd765.cpp command[4]++; docs/probes/XE10T-XE10-FDC2A.TXT TC_R3 r=04). NP2kai answers R = 1.
    reset_dut();
    arm_dma(1024);
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h08);
    wait_irq(200000);
    get_result;
    expecti(g_rlen, 7, "T1 result length");
    expect8(g_rs[0], 8'h00, "T1 ST0 (hd<<2|us)");
    expect8(g_rs[1], 8'h00, "T1 ST1");
    expect8(g_rs[2], 8'h00, "T1 ST2");
    expect8(g_rs[3], 8'h00, "T1 C unchanged below EOT");
    expect8(g_rs[4], 8'h00, "T1 H");
    expect8(g_rs[5], 8'h02, "T1 R+1 below EOT (uPD765 table)");
    expect8(g_rs[6], 8'h03, "T1 N");
    expecti(dm_n, 1024, "T1 bytes moved (N+1)");
    check_sector(0, 8'h01);
    expecti(nrec, 1, "T1 one sector request");
    check_req(0, 0, 0, 8'h00, 8'h00, 8'h01, 8'h03, "T1 request");
    if (irq) begin $display("  FAIL: T1 the interrupt must clear with the result drain"); fails = fails + 1; end

    // EOT_NT: C/H/R stay the last sector's, docs/probes/XE10T-XE10-FDC2A.TXT:43 `st0=40 st1=80 st2=00 c=00 h=00 r=08` (-FDC2C.TXT st0=41), uPD765A EN, MAME upd765.cpp. NP2kai (FDC_ReadData :555-575) steps C+1, R=1; the capture outranks it.
    reset_dut();
    arm_dma(4096);
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h01);
    wait_irq(200000);
    get_result;
    expecti(g_rlen, 7, "T2 result length");
    expect8(g_rs[0], 8'h40, "T2 ST0 IC=01 at EOT without TC (EOT_NT)");
    expect8(g_rs[1], 8'h80, "T2 ST1 EN at EOT without TC (EOT_NT)");
    expect8(g_rs[3], 8'h00, "T2 C unchanged (EOT_NT c=00)");
    expect8(g_rs[4], 8'h00, "T2 H (EOT_NT h=00)");
    expect8(g_rs[5], 8'h01, "T2 R = the last sector (EOT_NT r=EOT)");
    expect8(g_rs[6], 8'h03, "T2 N");
    expecti(dm_n, 1024, "T2 exactly one sector moved");
    expecti(nrec, 1, "T2 one sector request");

    // EOT_NT shape: XE10T-XE10-FDC2A.TXT:43.
    reset_dut();
    arm_dma(4096);
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h03);
    wait_irq(400000);
    get_result;
    expecti(g_rlen, 7, "T3 result length");
    expect8(g_rs[0], 8'h40, "T3 ST0 IC=01 (EOT_NT)");
    expect8(g_rs[1], 8'h80, "T3 ST1 EN (EOT_NT)");
    expect8(g_rs[3], 8'h00, "T3 C unchanged (EOT_NT)");
    expect8(g_rs[5], 8'h03, "T3 R = EOT, the last sector (EOT_NT)");
    expect8(g_rs[6], 8'h03, "T3 N");
    expecti(dm_n, 3072, "T3 three sectors moved");
    expecti(nrec, 3, "T3 three sector requests");
    check_req(0, 0, 0, 0, 0, 1, 3, "T3 req0");
    check_req(1, 0, 0, 0, 0, 2, 3, "T3 req1");
    check_req(2, 0, 0, 0, 0, 3, 3, "T3 req2");
    check_sector(0, 8'h01);
    check_sector(1024, 8'h02);
    check_sector(2048, 8'h03);

    // MT count ends abnormally on side 1: docs/probes/XE10T-XE10-FDC2A.TXT:45.
    reset_dut();
    arm_dma(8192);
    read_cmd(8'h86, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h02);
    wait_irq(600000);
    get_result;
    expecti(g_rlen, 7, "T4 result length");
    expect8(g_rs[0], 8'h44, "T4 ST0 IC=01|HD on side 1 (EOT_MT st0=44)");
    expect8(g_rs[1], 8'h80, "T4 ST1 EN (EOT_MT st1=80)");
    expect8(g_rs[3], 8'h00, "T4 C unchanged (EOT_MT c=00)");
    expect8(g_rs[4], 8'h01, "T4 H = side 1 (EOT_MT h=01)");
    expect8(g_rs[5], 8'h02, "T4 R = EOT (EOT_MT r=EOT)");
    expect8(g_rs[6], 8'h03, "T4 N");
    expecti(dm_n, 4096, "T4 four sectors moved (two sides)");
    expecti(nrec, 4, "T4 four sector requests");
    check_req(0, 0, 0, 0, 0, 1, 3, "T4 req0 C0 H0 R1");
    check_req(1, 0, 0, 0, 0, 2, 3, "T4 req1 C0 H0 R2");
    check_req(2, 0, 0, 0, 1, 1, 3, "T4 req2 C0 H1 R1");
    check_req(3, 0, 0, 0, 1, 2, 3, "T4 req3 C0 H1 R2");

    reset_dut();
    miss_en = 1;
    arm_dma(4096);
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h08);
    wait_irq(ND_WAIT);
    get_result;
    expecti(g_rlen, 7, "T5 result length");
    expect8(g_rs[0], 8'h40, "T5 ST0 = IC0 (readsector :498-508)");
    expect8(g_rs[1], 8'h04, "T5 ST1 = ND");
    expect8(g_rs[3], 8'h00, "T5 C");
    expect8(g_rs[5], 8'h01, "T5 R");
    expect8(g_rs[6], 8'h03, "T5 N");
    expecti(dm_n, 0, "T5 no byte moves on a failed sector");
    expecti(nrec, 1, "T5 one request");

    reset_dut();
    wr8(3'd1, 8'h0A); wr8(3'd1, 8'h00);
    wait_irq(RID_WAIT);
    get_result;
    expecti(g_rlen, 7, "T6 result length");
    expect8(g_rs[0], 8'h00, "T6 ST0 (hd<<2|us)");
    expect8(g_rs[1], 8'h00, "T6 ST1");
    expect8(g_rs[3], 8'h00, "T6 C = the track register");
    expect8(g_rs[4], 8'h00, "T6 H = the head");
    expect8(g_rs[5], 8'h01, "T6 R = header 1");
    expect8(g_rs[6], 8'h03, "T6 N = 3");
    expecti(nrec, 1, "T6 one header request");
    if (rc_hdr[0] !== 1'b1)
      begin $display("  FAIL: T6 the request must be a HEADER request"); fails = fails + 1; end
    wr8(3'd1, 8'h0A); wr8(3'd1, 8'h00);
    wait_irq(RID_WAIT);
    get_result;
    expect8(g_rs[5], 8'h02, "T6b R = header 2");
    expecti(nrec, 2, "T6b two header requests");

    reset_dut();
    wr8(3'd1, 8'h05);
    wr8(3'd1, 8'h00); wr8(3'd1, 8'h00); wr8(3'd1, 8'h00); wr8(3'd1, 8'h01);
    wr8(3'd1, 8'h03); wr8(3'd1, 8'h08); wr8(3'd1, 8'h1B); wr8(3'd1, 8'hFF);
    wait_irq(4000);
    get_result;
    expecti(g_rlen, 7, "T7 result length");
    expect8(g_rs[0], 8'h40, "T7 ST0 = IC0 (FDC_DriveCheck(TRUE))");
    expect8(g_rs[1], 8'h02, "T7 ST1 = NW (the medium is write-protected)");
    expect8(g_rs[5], 8'h01, "T7 R");
    expecti(nrec, 0, "T7 no media request at all");

    // MSR in DMA execution: docs/probes/XE10T-XE10-FDC2A.TXT:53 `msr=10:18698:6,D0:65535:98835` (DMA_MSR, drive 1) and -FDC2C.TXT drive 2; no busy bit (uPD765A datasheet: seek only). NP2kai (readsector :450-454) sets it; the capture outranks it.
    reset_dut();
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h08);
    repeat (40) @(negedge clk);
    rd8(3'd0);
    expect8(rd_val, 8'h10, "T8 DMA data phase MSR = CB alone (DMA_MSR 10)");
    arm_dma(1024);
    repeat (1000) @(negedge clk);
    rd8(3'd0);
    expect8(rd_val, 8'h10, "T8 DMA data phase MSR mid-sector (DMA_MSR 10)");
    if (dm_n == 0 || dm_n >= 1024) begin
      $display("  FAIL: T8 the mid-sector MSR sample was not mid-sector (%0d bytes moved)", dm_n);
      fails = fails + 1;
    end
    wait_irq(200000);
    rd8(3'd0);
    expect8(rd_val, 8'hD0, "T8 result phase MSR, no busy bit (DMA_MSR D0)");
    get_result;
    expecti(g_rlen, 7, "T8 result length");
    rd8(3'd0);
    expect8(rd_val, 8'h80, "T8 MSR back to idle after the drain");

    // Not-ready read: docs/probes/XE10T-XE10-FDC2A.TXT:59 (NRRD) and -FDC2B.TXT NRID (st0=48). NP2kai gives the same seven bytes but ST0 40|u for READ ID (FDC_ReadID).
    reset_dut();
    arm_dma(1024);
    read_cmd(8'h06, 8'h01, 8'h00, 8'h00, 8'h01, 8'h03, 8'h08);
    rd8(3'd0);
    expect8(rd_val, 8'h10, "T9 MSR straight after the command = CB, no busy bit (NRRD msr0=10)");
    wait_irq(200000);
    if (n + 3 > 1140) begin
      $display("  FAIL: T9 not-ready READ DATA result after %0d cycles, the machine's within 1140", n + 3);
      fails = fails + 1;
    end
    rd8(3'd0);
    expect8(rd_val, 8'hD0, "T9 MSR with the result = D0 (NRRD msr_end=D0)");
    get_result;
    expecti(g_rlen, 7, "T9 seven-byte result (NRRD nres=7)");
    expect8(g_rs[0], 8'h49, "T9 ST0 = IC0|NR|unit 1 (NRRD st0=49)");
    expect8(g_rs[1], 8'h00, "T9 ST1 (NRRD st1=00)");
    expect8(g_rs[2], 8'h00, "T9 ST2 (NRRD st2=00)");
    expect8(g_rs[3], 8'h00, "T9 C = the command's (NRRD c=00)");
    expect8(g_rs[4], 8'h00, "T9 H = the command's (NRRD h=00)");
    expect8(g_rs[5], 8'h01, "T9 R = the command's (NRRD r=01)");
    expect8(g_rs[6], 8'h03, "T9 N = the command's (NRRD n=03)");
    if (irq) begin $display("  FAIL: T9 the interrupt must clear with the result drain"); fails = fails + 1; end
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 1, "T9 SENSE INTERRUPT STATUS then answers one byte (NRRD sis=80)");
    expect8(g_rs[0], 8'h80, "T9 SENSE INTERRUPT STATUS = 80 (NRRD sis=80)");
    expecti(dm_n, 0, "T9 no byte moves without media (NRRD dmacnt=03FF)");

    wr8(3'd1, 8'h4A); wr8(3'd1, 8'h01);
    rd8(3'd0);
    expect8(rd_val, 8'h10, "T9b READ ID MSR straight after = CB, no busy bit (NRID msr0=10)");
    wait_irq(200000);
    if ((n + 3 < 815) || (n + 3 > 1630)) begin
      $display("  FAIL: T9b not-ready READ ID result after %0d cycles, the machine's 815..1630", n + 3);
      fails = fails + 1;
    end
    get_result;
    expecti(g_rlen, 7, "T9b seven-byte result (NRID nres=7)");
    expect8(g_rs[0], 8'h49, "T9b ST0 = IC0|NR|unit 1 (NRID st0=48|u)");
    expect8(g_rs[1], 8'h00, "T9b ST1 (NRID st1=00)");
    expect8(g_rs[3], 8'h00, "T9b C as the last command left it (NRID_U2 c=00)");
    expect8(g_rs[5], 8'h01, "T9b R as the last command left it (NRID_U2 r=01)");
    expect8(g_rs[6], 8'h03, "T9b N as the last command left it (NRID_U2 n=03)");
    wr8(3'd1, 8'h08);
    get_result;
    expect8(g_rs[0], 8'h80, "T9b SENSE INTERRUPT STATUS = 80 (NRID sis=80)");

    wr8(3'd1, 8'h4A); wr8(3'd1, 8'h02);
    wait_irq(200000);
    get_result;
    expecti(g_rlen, 7, "T9c seven-byte result (NRID_U2 nres=7)");
    expect8(g_rs[0], 8'h4A, "T9c ST0 = IC0|NR|unit 2 (NRID_U2 st0=4A)");
    wr8(3'd1, 8'h08);
    get_result;
    expect8(g_rs[0], 8'h80, "T9c SENSE INTERRUPT STATUS = 80 (NRID_U2 sis=80)");

    // SEEK/RECALIBRATE end with an interrupt (uPD765A datasheet; NP2kai FDC_Recalibrate/FDC_Seek stat[us] = us|FDCRLT_SE; docs/probes/XE10T-XE10-FDC2A.TXT UNIT recal_st0=20 pcn=00).
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
    wait_irq(200000);
    rd8(3'd0);
    if ((rd_val & 8'h50) != 8'h00) begin
      $display("  FAIL: T9d RECALIBRATE after a not-ready answer opened a result phase: MSR %02x", rd_val);
      fails = fails + 1;
    end
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 2, "T9d SENSE INTERRUPT STATUS after RECALIBRATE answers ST0, PCN");
    expect8(g_rs[0], 8'h20, "T9d RECALIBRATE unit 0 ST0 = SE|0 (UNIT recal_st0=20)");
    expect8(g_rs[1], 8'h00, "T9d RECALIBRATE PCN = 0 (UNIT pcn=00)");
    wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h05);
    wait_irq(200000);
    rd8(3'd0);
    if ((rd_val & 8'h50) != 8'h00) begin
      $display("  FAIL: T9d SEEK after a not-ready answer opened a result phase: MSR %02x", rd_val);
      fails = fails + 1;
    end
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 2, "T9d SENSE INTERRUPT STATUS after SEEK answers ST0, PCN");
    expect8(g_rs[0], 8'h20, "T9d SEEK unit 0 ST0 = SE|0");
    expect8(g_rs[1], 8'h05, "T9d SEEK PCN = the NCN");
    wr8(3'd1, 8'h08);
    get_result;
    expect8(g_rs[0], 8'h80, "T9d then nothing pending");

    // NP2kai FDC_Seek (io/fdc.c:822-855) on a ready drive sets treg := NCN.
    reset_dut();
    wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h07);
    wait_irq(200000);
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 2, "T10 SIS result length");
    expect8(g_rs[0], 8'h20, "T10 ST0 = SE|us (not the no-media 0x68)");
    expect8(g_rs[1], 8'h07, "T10 SIS PCN = the track register SEEK just set");
    wr8(3'd1, 8'h0A); wr8(3'd1, 8'h00);
    wait_irq(RID_WAIT);
    get_result;
    expect8(g_rs[3], 8'h07, "T10 READ ID C = the SEEKed track register");
    expecti(nrec, 1, "T10 one header request");
    if (rc_c[0] !== 8'h07) begin
      $display("  FAIL: T10 the header request's track is %02x, expected 07", rc_c[0]);
      fails = fails + 1;
    end

    // NP2kai FDC_Recalibrate (io/fdc.c:600-644) on a ready drive sets treg := 0.
    reset_dut();
    wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h0B);
    wait_irq(200000);
    wr8(3'd1, 8'h08); get_result;
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
    wait_irq(200000);
    wr8(3'd1, 8'h08); get_result;
    expecti(g_rlen, 2, "T11 SIS result length");
    expect8(g_rs[0], 8'h20, "T11 ST0 = SE|us");
    expect8(g_rs[1], 8'h00, "T11 PCN = 0 after the recalibrate");

    // NP2kai fdc_o94 (io/fdc.c:1078-1121): a bit-4 change or 0->1 raises 0x98 (BANK7@0x7467).
    reset_dut();
    wr8(3'd1, 8'h0F); wr8(3'd1, 8'h00); wr8(3'd1, 8'h03);
    repeat (20) @(negedge clk);
    wr8(3'd2, 8'h98);
    repeat (4000) @(negedge clk);
    if (irq) begin $display("  FAIL: T12 the aborted SEEK must not interrupt"); fails = fails + 1; end
    rd8(3'd0);
    expect8(rd_val, 8'h80, "T12 the drive-busy bit is cleared by the reset");
    wr8(3'd1, 8'h08);
    get_result;
    expecti(g_rlen, 1, "T12 SIS after a reset answers only the empty 0x80");
    expect8(g_rs[0], 8'h80, "T12 the aborted completion never queued");

    // SPECIFY ND=1: NP2kai FDC_Specify fdc.nd = fdc.cmds[1] & 1.
    begin
      integer got, polls, npoll_bad;
      reg [7:0] m, b;
      wr8(3'd1, 8'h03); wr8(3'd1, 8'hDF); wr8(3'd1, 8'h03);
      rdy_delay = 40;
      dm_n = 0;
      read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h02);
      got = 0; polls = 0; npoll_bad = 0;
      begin rd8(3'd0); m = rd_val; end
      while (polls < 200000 && !(((m & 8'hC0) == 8'hC0) && ((m & 8'h20) == 0))) begin
        // NP2kai fdc_dataread (io/fdc.c) clears only RQM|NDM: a reading drive keeps CB, MSR 0x50.
        if (((m & 8'h80) == 0) && ((m & 8'h40) != 0) && (m & 8'h10) == 0) begin
          npoll_bad = npoll_bad + 1;
        end
        if (((m & 8'hC0) == 8'hC0) && ((m & 8'h20) != 0)) begin
          begin rd8(3'd1); b = rd_val; end
          if (got < 4096) dm_bytes[got] = b;
          got = got + 1;
        end
        begin rd8(3'd0); m = rd_val; end
        polls = polls + 1;
      end
      expecti(npoll_bad, 0, "T13 MSR with RQM dropped mid-transfer keeps CB beside DIO (0x50)");
      expecti(got, 2048, "T13 a PIO reader polling RQM collects exactly the two sectors' bytes");
      if (got == 2048) begin
        check_sector(0, 8'h01);
        check_sector(1024, 8'h02);
      end
      get_result;
      expecti(g_rlen, 7, "T13 the result phase follows the data");
      rdy_delay = 0;
      wr8(3'd1, 8'h03); wr8(3'd1, 8'hDF); wr8(3'd1, 8'h02);
    end

    // Xe10 /FDC run: docs/probes/XE10T-XE10-FDC.TXT `X READ1` (unit 1, st0=01, EOT=1); this medium is unit 0 so ST0 = 00.
    reset_dut();
    arm_dma(1024);
    read_cmd(8'h46, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h01);
    wait_irq(200000);
    get_result;
    expecti(g_rlen, 7, "T14a result length");
    expect8(g_rs[0], 8'h00, "T14a ST0");
    expect8(g_rs[1], 8'h00, "T14a ST1");
    expect8(g_rs[3], 8'h01, "T14a READ1 C=01 (XE10T-XE10-FDC)");
    expect8(g_rs[4], 8'h00, "T14a READ1 H=00 (XE10T-XE10-FDC)");
    expect8(g_rs[5], 8'h01, "T14a READ1 R=01 (XE10T-XE10-FDC)");
    expect8(g_rs[6], 8'h03, "T14a READ1 N=03");
    expecti(dm_n, 1024, "T14a one sector moved");

    reset_dut();
    arm_dma(8192);
    read_cmd(8'h46, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h08);
    wait_irq(1000000);
    get_result;
    expecti(g_rlen, 7, "T14b result length");
    expect8(g_rs[0], 8'h00, "T14b ST0");
    expect8(g_rs[3], 8'h01, "T14b READ8 C=01 (XE10T-XE10-FDC)");
    expect8(g_rs[4], 8'h00, "T14b READ8 H=00 (XE10T-XE10-FDC)");
    expect8(g_rs[5], 8'h01, "T14b READ8 R=01 (XE10T-XE10-FDC)");
    expect8(g_rs[6], 8'h03, "T14b READ8 N=03");
    expecti(dm_n, 8192, "T14b eight sectors moved");
    expecti(nrec, 8, "T14b eight sector requests");

    // MT terminal count at side 1's R=2: H flips back, R=1, C+1 (MAME upd765.cpp `fi.st0 |= 4`; docs/probes/XE10T-XE10-FDC2A.TXT TC_MT0 h=01 r=01, TC_MT1 st0=04 c=01 h=00 r=01). NP2kai never flips hd.
    reset_dut();
    arm_dma(2048);
    read_cmd(8'h86, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h02);
    wait_irq(400000);
    get_result;
    expect8(g_rs[0], 8'h00, "T15a ST0 HD = the side read");
    expect8(g_rs[3], 8'h00, "T15a MT side-0 EOT + TC: C unchanged");
    expect8(g_rs[4], 8'h01, "T15a MT side-0 EOT + TC: H flipped");
    expect8(g_rs[5], 8'h01, "T15a MT side-0 EOT + TC: R = 1");
    expecti(dm_n, 2048, "T15a two sectors moved");

    reset_dut();
    arm_dma(4096);
    read_cmd(8'h86, 8'h00, 8'h00, 8'h00, 8'h01, 8'h03, 8'h02);
    wait_irq(600000);
    get_result;
    expect8(g_rs[0], 8'h04, "T15b ST0 HD = side 1, the side read");
    expect8(g_rs[3], 8'h01, "T15b MT side-1 EOT + TC: C+1");
    expect8(g_rs[4], 8'h00, "T15b MT side-1 EOT + TC: H flipped back");
    expect8(g_rs[5], 8'h01, "T15b MT side-1 EOT + TC: R = 1");
    expecti(dm_n, 4096, "T15b four sectors moved");

    // N >= 8: NP2kai fdd_d88.c fdd_read_d88 `if (fdc.N < 8) size = 128 << fdc.N; else size = 128 << 8;`.
    reset_dut();
    sec_last = 32767;
    arm_dma(40000);
    read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, 8'h09, 8'h01);
    wait_irq(400000);
    get_result;
    expecti(g_rlen, 7, "T16 result length");
    expect8(g_rs[0], 8'h40, "T16 ST0 IC=01 at EOT without TC");
    expect8(g_rs[1], 8'h80, "T16 ST1 EN");
    expect8(g_rs[5], 8'h01, "T16 R = the last sector");
    expect8(g_rs[6], 8'h09, "T16 N");
    expecti(dm_n, 32768, "T16 an N=9 sector is 32768 bytes (fdd_d88.c 128 << 8)");
    expecti(nrec, 1, "T16 one sector request");
    for (i = 0; i < 32768; i = i + 1)
      if (dm_bytes[i] !== pat(8'h01, i)) begin
        $display("  FAIL: T16 byte %0d is %02x, the medium's pattern is %02x", i, dm_bytes[i], pat(8'h01, i));
        fails = fails + 1;
        i = 32768;
      end

    begin : t16b
      integer k, want;
      reg [7:0] nn;
      for (k = 0; k < 6; k = k + 1) begin
        nn = (k == 0) ? 8'd7 : (k == 1) ? 8'd8 : (k == 2) ? 8'd15 : (k == 3) ? 8'd16 :
             (k == 4) ? 8'd128 : 8'd255;
        want = (nn < 8) ? (128 << nn) : 32768;
        reset_dut();
        sec_last = 32767;
        arm_dma(40000);
        read_cmd(8'h06, 8'h00, 8'h00, 8'h00, 8'h01, nn, 8'h01);
        wait_irq(400000);
        get_result;
        expecti(g_rlen, 7, "T16b result length");
        expect8(g_rs[0], 8'h40, "T16b ST0 IC=01 at EOT without TC");
        expect8(g_rs[6], nn, "T16b N");
        if (dm_n != want) begin
          $display("  FAIL: T16b N=%0d moved %0d bytes, want %0d (fdd_d88.c)", nn, dm_n, want);
          fails = fails + 1;
        end
        for (i = 0; i < want && i < dm_n; i = i + 1)
          if (dm_bytes[i] !== pat(8'h01, i)) begin
            $display("  FAIL: T16b N=%0d byte %0d is %02x, the medium's pattern is %02x", nn, i, dm_bytes[i], pat(8'h01, i));
            fails = fails + 1;
            i = want;
          end
      end
    end
    sec_last = 1023;

  // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDC_READ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_READ: FAIL (%0d errors)", fails);
  end

endmodule
