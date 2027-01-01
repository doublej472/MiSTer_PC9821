`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI_LOG: pc9821_atapi_log snapshots every record's payload at start (and captures DONE checksums on ev_end) so an ev_cmd or live input mutation mid-serialization never tears an in-flight 18-byte DONE record or a coincident CMD start; log_we/log_byte hold stable under log_accept=0 backpressure; filling the 2048-byte ring past the 2000-byte headroom threshold accumulates drops into a saturating 0xFF LOST (0x09) record drained cleanly once log_accept resumes; and a warm reset mid-stream recovers with clean framing and a fresh ALIVE (0x0A) record.

module tb_pc9821_atapi_log;
  reg clk = 1'b0;
  always #10 clk = ~clk;
  reg rst_n = 1'b0;

  reg        ev_cmd = 1'b0, ev_cdb = 1'b0, ev_ctl = 1'b0, ev_mnt = 1'b0;
  reg        data_rd_hi = 1'b0;
  reg [15:0] buf_q = 16'd0;
  reg [ 7:0] io_din = 8'd0;
  reg [ 2:0] st = 3'd0;
  reg        loaded = 1'b0, is_pcd = 1'b0;
  reg [ 7:0] tracks = 8'd0;
  reg [19:0] totals = 20'd0;
  reg [39:0] img_size_lo = 40'd0;
  reg [ 7:0] status = 8'd0, error = 8'd0, sc = 8'd0;
  reg [15:0] cy = 16'd0;
  reg [ 7:0] drhd = 8'd0;
  reg        dev1 = 1'b0;
  reg [ 3:0] sk = 4'd0;
  reg [15:0] asc = 16'd0;
  reg [95:0] cdb_flat = 96'd0;
  reg [ 2:0] daflag = 3'd5;
  reg [19:0] dacurpos = 20'd0, dalength = 20'd0;
  reg        e_idle = 1'b1, e_audio_done = 1'b0;
  reg [ 2:0] e_nsec = 3'd0;
  reg        cdda_req = 1'b0;

  wire [7:0] log_byte;
  wire       log_we;
  reg        acc_en = 1'b1;
  wire       log_accept = log_we && acc_en;

  // ==== DUT ====
  pc9821_atapi_log #(.SYS_CLOCK_HZ(50_000_000), .AUDIO_EN(1'b1)) dut (
      .clk         (clk),
      .rst_n       (rst_n),
      .ev_cmd      (ev_cmd),
      .ev_cdb      (ev_cdb),
      .ev_ctl      (ev_ctl),
      .ev_mnt      (ev_mnt),
      .data_rd_hi  (data_rd_hi),
      .buf_q       (buf_q),
      .io_din      (io_din),
      .st          (st),
      .loaded      (loaded),
      .is_pcd      (is_pcd),
      .tracks      (tracks),
      .totals      (totals),
      .img_size_lo (img_size_lo),
      .status      (status),
      .error       (error),
      .sc          (sc),
      .cy          (cy),
      .drhd        (drhd),
      .dev1        (dev1),
      .sk          (sk),
      .asc         (asc),
      .cdb_flat    (cdb_flat),
      .daflag      (daflag),
      .dacurpos    (dacurpos),
      .dalength    (dalength),
      .e_idle      (e_idle),
      .e_audio_done(e_audio_done),
      .e_nsec      (e_nsec),
      .cdda_req    (cdda_req),
      .log_byte    (log_byte),
      .log_we      (log_we),
      .log_accept  (log_accept)
  );

  integer errors = 0;
  reg [7:0] cap [0:32767];
  integer ncap = 0;

  // Verify log_byte/log_we remain completely stable while stalled (!acc_en && log_we).
  reg       stall_armed = 1'b0;
  reg [7:0] stall_byte  = 8'h00;
  integer   stall_checks = 0;

  always @(posedge clk) begin
    if (!rst_n) begin
      stall_armed <= 1'b0;
    end else begin
      if (log_accept && ncap < 32768) begin
        cap[ncap] <= log_byte;
        ncap <= ncap + 1;
      end
      if (log_we && !acc_en) begin
        if (!stall_armed) begin
          stall_armed <= 1'b1;
          stall_byte  <= log_byte;
        end else begin
          stall_checks <= stall_checks + 1;
          if (log_byte !== stall_byte) begin
            $display("FAIL: log_byte drifted under backpressure (%02x -> %02x)", stall_byte, log_byte);
            errors <= errors + 1;
          end
        end
      end else begin
        if (stall_armed && !log_we) begin
          $display("FAIL: log_we dropped without log_accept under backpressure");
          errors <= errors + 1;
        end
        stall_armed <= 1'b0;
      end
    end
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_ATAPI_LOG: TIMEOUT");
  end

  // ==== CHECKS ====
  function automatic integer rec_len(input [7:0] t);
    case (t)
      8'd1:         rec_len = 8;
      8'd2:         rec_len = 16;
      8'd3:         rec_len = 12;
      8'd4:         rec_len = 18;
      8'd5, 8'd6:   rec_len = 9;
      8'd11:        rec_len = 12;
      default:      rec_len = 5;
    endcase
  endfunction

  integer rec_off [0:4095];
  reg [7:0] rec_typ [0:4095];
  integer nrec;

  task automatic parse_stream(input integer start_idx, input integer end_idx);
    integer i, l;
    begin
      nrec = 0;
      i = start_idx;
      while (i < end_idx) begin
        if (cap[i] !== 8'hA5 || i + 4 >= end_idx) begin
          $display("FAIL: framing error at byte %0d (got %02x, end=%0d)", i, cap[i], end_idx);
          errors = errors + 1;
          i = end_idx;
        end else begin
          l = rec_len(cap[i + 1]);
          if (i + l > end_idx) begin
            $display("FAIL: truncated record type %0d at byte %0d (need %0d, have %0d)",
                     cap[i + 1], i, l, end_idx - i);
            errors = errors + 1;
            i = end_idx;
          end else begin
            rec_off[nrec] = i;
            rec_typ[nrec] = cap[i + 1];
            nrec = nrec + 1;
            i = i + l;
          end
        end
      end
    end
  endtask

  task automatic fail(input string msg);
    begin
      $display("FAIL: %s", msg);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
  bit found_done, found_cmd, found_lost, found_alive;
  integer mark, idx, i, o;
  reg [15:0] got_sum, got_xor, got_n;

  initial begin
    repeat (6) @(negedge clk);
    rst_n = 1'b1;
    repeat (60) @(negedge clk);

    // 1. Check power-up/reset ALIVE record.
    parse_stream(0, ncap);
    if (nrec != 1 || rec_typ[0] != 8'd10 || cap[rec_off[0] + 4] != 8'h5A)
      fail($sformatf("expected initial ALIVE record, got nrec=%0d typ=%0d", nrec, nrec > 0 ? rec_typ[0] : -1));

    // 2. FAIL-FIRST tearing test: accumulate checksum words, enter S_DATA -> S_IDLE (DONE, 18 bytes),
    //    then fire ev_cmd + mutate live taskfile inputs 3 cycles into DONE serialization.
    mark = ncap;
    @(negedge clk);
    st = 3'd6; // S_DATA (also emits DATA record; let it drain first)
    status = 8'h58; error = 8'h00; sc = 8'h02; cy = 16'h0800; sk = 4'h0; asc = 16'h0000;
    repeat (60) @(negedge clk);

    // Feed 3 known 16-bit data words:
    //   sum = 0x1234 + 0x5678 + 0x9ABC = 0x0368 (mod 2^16)
    //   xor = 0x1234 ^ 0x5678 ^ 0x9ABC = 0xDEF0
    //   n   = 3
    @(negedge clk); data_rd_hi = 1'b1; buf_q = 16'h1234;
    @(negedge clk); buf_q = 16'h5678;
    @(negedge clk); buf_q = 16'h9ABC;
    @(negedge clk); data_rd_hi = 1'b0; buf_q = 16'h0000;

    // Transition S_DATA -> S_IDLE with known final status/error/sc/cy/sk/asc -> triggers ev_end (DONE).
    @(negedge clk);
    st = 3'd0;
    status = 8'h50; error = 8'h02; sc = 8'h03; cy = 16'hBEEF; sk = 4'h5; asc = 16'h2400;
    // Wait 3 cycles so DONE (18 bytes) has started serializing (busy=1, r_i around 1..2).
    repeat (3) @(negedge clk);
    // Now fire ev_cmd AND stomp every live taskfile input while DONE is mid-serialization!
    io_din = 8'hA0; drhd = 8'hA0; dev1 = 1'b0;
    status = 8'h80; error = 8'hFF; sc = 8'h99; cy = 16'h1122; sk = 4'hF; asc = 16'hDEAD;
    ev_cmd = 1'b1;
    @(negedge clk);
    ev_cmd = 1'b0;
    repeat (120) @(negedge clk);

    parse_stream(mark, ncap);
    found_done = 0; found_cmd = 0;
    for (idx = 0; idx < nrec; idx = idx + 1) begin
      o = rec_off[idx];
      if (rec_typ[idx] == 8'd4 && !found_done) begin
        found_done = 1;
        got_sum = {cap[o + 12], cap[o + 13]};
        got_xor = {cap[o + 14], cap[o + 15]};
        got_n   = {cap[o + 16], cap[o + 17]};
        if (cap[o + 4] !== 8'h50 || cap[o + 5] !== 8'h02 || cap[o + 6] !== 8'h03 ||
            {cap[o + 8], cap[o + 7]} !== 16'hBEEF || cap[o + 9] !== 8'h05 ||
            {cap[o + 11], cap[o + 10]} !== 16'h2400)
          fail($sformatf("DONE taskfile tore mid-serialization: st=%02x err=%02x sc=%02x cy=%04x sk=%02x asc=%04x",
                         cap[o + 4], cap[o + 5], cap[o + 6], {cap[o + 8], cap[o + 7]},
                         cap[o + 9], {cap[o + 11], cap[o + 10]}));
        if (got_sum !== 16'h0368 || got_xor !== 16'hDEF0 || got_n !== 16'h0003)
          fail($sformatf("DONE checksum tore mid-serialization: sum=%04x xor=%04x n=%04x (want 0368/DEF0/0003)",
                         got_sum, got_xor, got_n));
      end else if (rec_typ[idx] == 8'd1) begin
        found_cmd = 1;
        if (cap[o + 4] !== 8'hA0 || cap[o + 5] !== 8'hA0 || cap[o + 7] !== 8'h80)
          fail($sformatf("CMD record wrong: cmd=%02x drhd=%02x st=%02x", cap[o + 4], cap[o + 5], cap[o + 7]));
      end
    end
    if (!found_done) fail("missing DONE record in tearing test");
    if (!found_cmd)  fail("missing CMD record in tearing test");

    // 3. Coincident ev_cmd on a pending p_cmd's start cycle:
    //    Keep st != S_IDLE (3'd1) so ev_cmd does not also synthesize an instant-command ev_end.
    //    Trigger a 5-byte CTL record, queue ev_cmd(0xE1) while CTL is busy, then fire ev_cmd(0x08)
    //    on the exact cycle CTL finishes and CMD(0xE1) starts. Both 0xE1 and 0x08 must emit intact with 0 LOST.
    @(negedge clk); st = 3'd1;
    repeat (20) @(negedge clk);
    mark = ncap;
    @(negedge clk); io_din = 8'h04; ev_ctl = 1'b1;
    @(negedge clk); ev_ctl = 1'b0;
    // CTL starts on next posedge (5 bytes -> busy for 5 cycles). Queue CMD 0xE1 mid-CTL.
    repeat (2) @(negedge clk);
    io_din = 8'hE1; status = 8'h51; drhd = 8'hA0; ev_cmd = 1'b1;
    @(negedge clk); ev_cmd = 1'b0;
    // Wait until CTL's last byte finishes so next cycle is start of CMD(0xE1), and fire CMD(0x08) there.
    repeat (3) @(negedge clk);
    io_din = 8'h08; status = 8'h52; drhd = 8'hB0; ev_cmd = 1'b1;
    @(negedge clk); ev_cmd = 1'b0;
    repeat (100) @(negedge clk);
    parse_stream(mark, ncap);
    begin : chk_coinc_cmd
      integer n_cmds, n_losts;
      reg [7:0] cmds [0:3];
      n_cmds = 0; n_losts = 0;
      for (idx = 0; idx < nrec; idx = idx + 1) begin
        o = rec_off[idx];
        if (rec_typ[idx] == 8'd1 && n_cmds < 4) begin
          cmds[n_cmds] = cap[o + 4];
          n_cmds = n_cmds + 1;
        end
        if (rec_typ[idx] == 8'd9) n_losts = n_losts + 1;
      end
      if (n_cmds != 2 || cmds[0] !== 8'hE1 || cmds[1] !== 8'h08 || n_losts != 0)
        fail($sformatf("coincident ev_cmd on CMD start failed: n_cmds=%0d (%02x,%02x) n_lost=%0d",
                       n_cmds, n_cmds > 0 ? cmds[0] : 8'h00, n_cmds > 1 ? cmds[1] : 8'h00, n_losts));
    end
    @(negedge clk); st = 3'd0;
    repeat (60) @(negedge clk);

    // 4. log_accept backpressure + ring full (used >= 2000) + LOST saturation at 0xFF.
    mark = ncap;
    @(negedge clk); acc_en = 1'b0;
    // Emit 600 CMD records (each 8 bytes = 4800 bytes > 2000-byte room, dropping >300 records -> saturates 0xFF).
    for (i = 0; i < 600; i = i + 1) begin
      @(negedge clk);
      io_din = i[7:0];
      status = 8'h50;
      ev_cmd = 1'b1;
      @(negedge clk);
      ev_cmd = 1'b0;
      // Space 9 cycles so serializer runs into the ring until room drops, then drops into lost.
      repeat (9) @(negedge clk);
    end
    if (stall_checks < 100)
      fail($sformatf("backpressure stall monitor ran only %0d cycles", stall_checks));

    // Release log_accept and drain completely (alternating briefly, then continuous).
    for (i = 0; i < 20; i = i + 1) begin
      @(negedge clk); acc_en = 1'b1;
      @(negedge clk); acc_en = 1'b0;
      repeat (3) @(negedge clk);
    end
    @(negedge clk); acc_en = 1'b1;
    repeat (12000) @(negedge clk);

    parse_stream(mark, ncap);
    found_lost = 0;
    for (idx = 0; idx < nrec; idx = idx + 1) begin
      o = rec_off[idx];
      if (rec_typ[idx] == 8'd9 && cap[o + 4] == 8'hFF) found_lost = 1;
    end
    if (!found_lost)
      fail("backpressure overrun did not emit a saturated LOST (0x09, 0xFF) record");

    // 5. Warm-reset recovery mid-record: start a CDB (16-byte) record, assert rst_n=0 mid-serialization,
    //    then release rst_n=1 and verify clean framing with a fresh ALIVE (0x0A, 0x5A) record.
    @(negedge clk);
    cdb_flat = 96'hAABBCCDD_11223344_55667788;
    ev_cdb = 1'b1;
    @(negedge clk);
    ev_cdb = 1'b0;
    repeat (4) @(negedge clk);
    rst_n = 1'b0;
    repeat (6) @(negedge clk);
    mark = ncap;
    rst_n = 1'b1;
    repeat (60) @(negedge clk);

    parse_stream(mark, ncap);
    found_alive = 0;
    for (idx = 0; idx < nrec; idx = idx + 1) begin
      o = rec_off[idx];
      if (rec_typ[idx] == 8'd10 && cap[o + 4] == 8'h5A) found_alive = 1;
    end
    if (!found_alive || nrec < 1)
      fail($sformatf("warm-reset recovery did not emit clean ALIVE record (nrec=%0d)", nrec));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATAPI_LOG: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_ATAPI_LOG: FAIL (%0d error(s))", errors);
    end
  end
endmodule
