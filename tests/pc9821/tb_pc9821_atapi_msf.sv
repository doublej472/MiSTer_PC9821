
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI_MSF: pc9821_atapi_msf_seq, the serial form of PLAY AUDIO MSF's arithmetic (pc9821_atapi MSF_SERIAL = 1), returns NP2kai's start position and length for every input it is given (cbus/atapicmd.c atapi_cmd_playaudiomsf: pos = (((M * 60) + S) * 75) + F per triple, BCD2HEX(bcd) = (((bcd>>4)&0xf)*10)+((bcd)&0xf) in NEC mode, leng = leng > pos ? leng - pos : 0, pos = pos >= 150 ? pos - 150 : 0), each frame count held in the drive's 20-bit position field as the staged form's frames() holds it: EXHAUSTIVELY over every valid start M:S:F (M 0-99, S 0-59, F 0-74) in both the binary and the BCD form, each paired with an end of start - 1, start, start + 1 or a scattered M:S:F in turn (the 150-frame lead-in and both clamps' edges included); every byte value 0-255 at each of the six CDB positions in both forms (BCD nibbles A-F, binary minutes 233-255 whose frame count wraps past 2^20); and 400000 random six-byte CDBs in both forms; and the walk's length is exactly the six bytes' nibble sum plus 6 clk_sys, at most 186.

// ==== DUT ====
module tb_pc9821_atapi_msf;
  reg clk = 0;
  always #5 clk = ~clk;

  reg         rst_n = 1;
  reg         start = 0;
  reg         bcd = 0;
  reg  [47:0] bytes = 0;
  wire        busy;
  wire [19:0] pos, len;
  reg         chk = 0;

  pc9821_atapi_msf_seq dut (
      .clk(clk), .rst_n(rst_n), .start(start), .bcd(bcd), .bytes(bytes),
      .busy(busy), .pos(pos), .len(len), .chk_en(chk));

  // ==== CHECKS ====
  function automatic integer val(input bit b, input [7:0] x);
    val = b ? ((x >> 4) & 15) * 10 + (x & 15) : x;
  endfunction
  function automatic [19:0] frames20(input bit b, input [7:0] m, input [7:0] s, input [7:0] f);
    integer t;
    begin
      t = (((val(b, m) * 60) + val(b, s)) * 75) + val(b, f);
      frames20 = t[19:0];
    end
  endfunction
  function automatic integer nib(input [7:0] x);
    nib = (x >> 4) + (x & 15);
  endfunction

  integer errors = 0, runs = 0, maxcyc = 0;
  task automatic run(input bit b, input [47:0] by);
    reg [19:0] st, en, epos, elen;
    integer cyc, want;
    begin
      st = frames20(b, by[7:0],   by[15:8],  by[23:16]);
      en = frames20(b, by[31:24], by[39:32], by[47:40]);
      elen = (en > st) ? en - st : 20'd0;
      epos = (st >= 20'd150) ? st - 20'd150 : 20'd0;
      want = nib(by[7:0]) + nib(by[15:8]) + nib(by[23:16]) + nib(by[31:24]) + nib(by[39:32]) +
             nib(by[47:40]) + 6;
      @(negedge clk); bcd = b; bytes = by; start = 1;
      @(negedge clk); start = 0;
      cyc = 0;
      while (busy) begin @(negedge clk); cyc = cyc + 1; if (cyc > 1000) break; end
      chk = 1; @(negedge clk); chk = 0;
      runs = runs + 1;
      if (cyc > maxcyc) maxcyc = cyc;
      if (pos !== epos || len !== elen || cyc != want) begin
        errors = errors + 1;
        if (errors <= 20)
          $display("  MISMATCH bcd=%0d bytes=%012h: pos %0d len %0d in %0d cycles, NP2kai pos %0d len %0d, want %0d cycles",
                   b, by, pos, len, cyc, epos, elen, want);
      end
    end
  endtask

  function automatic [7:0] bcd8(input integer v);
    bcd8 = {4'(v / 10), 4'(v % 10)};
  endfunction
  function automatic [23:0] msf(input bit b, input integer fr);
    integer m, s, f;
    begin
      m = fr / 4500; s = (fr / 75) % 60; f = fr % 75;
      msf = b ? {bcd8(f), bcd8(s), bcd8(m)} : {8'(f), 8'(s), 8'(m)};
    end
  endfunction

  reg [31:0] rs = 32'h1234ABCD;
  function automatic [31:0] rnd(input integer dummy);
    begin rs = rs ^ (rs << 13); rs = rs ^ (rs >> 17); rs = rs ^ (rs << 5); rnd = rs; end
  endfunction

  // ==== STIMULUS ====
  integer fr, e, p, v, n;
  bit b;
  initial begin
    repeat (3) @(negedge clk);
    for (int bi = 0; bi < 2; bi++) begin
      b = bi[0];
      for (fr = 0; fr < 100 * 4500; fr = fr + 1) begin
        case (fr % 4)
          0: e = fr - 1;
          1: e = fr;
          2: e = fr + 1;
          default: e = (fr * 7919 + 12345) % (100 * 4500);
        endcase
        if (e < 0) e = 0;
        if (e >= 100 * 4500) e = 100 * 4500 - 1;
        run(b, {msf(b, e), msf(b, fr)});
      end
      $display("  form %0d: every valid start M:S:F walked (%0d runs so far, %0d errors)", bi, runs, errors);
    end
    for (int bi = 0; bi < 2; bi++)
      for (p = 0; p < 6; p = p + 1)
        for (v = 0; v < 256; v = v + 1) begin
          reg [47:0] by;
          by = {rnd(0), rnd(0)};
          by[p * 8 +: 8] = v[7:0];
          run(bi[0], by);
        end
    for (n = 0; n < 400000; n = n + 1) run(n[0], {rnd(0), rnd(0)});
    run(0, 48'hFFFFFFFFFFFF); run(1, 48'hFFFFFFFFFFFF);
    run(0, 48'h0); run(1, 48'h0);
    run(0, {8'd0, 8'd0, 8'd233, 8'd0, 8'd0, 8'd232});
    run(0, {8'd74, 8'd59, 8'd255, 8'd74, 8'd59, 8'd255});

    // Reset mid-walk: busy drops cleanly on !rst_n and a subsequent walk completes normally.
    @(negedge clk); bcd = 0; bytes = 48'hFFFFFFFFFFFF; start = 1;
    @(negedge clk); start = 0;
    repeat (5) @(negedge clk);
    if (!busy) begin
      errors = errors + 1;
      $display("  reset-mid-walk setup: busy was 0 after 5 cycles of longest walk");
    end
    rst_n = 0;
    @(negedge clk);
    if (busy || pos !== 20'd0 || len !== 20'd0) begin
      errors = errors + 1;
      $display("  reset-mid-walk: busy=%0b pos=%0d len=%0d after !rst_n, want 0/0/0", busy, pos, len);
    end
    rst_n = 1;
    @(negedge clk);
    run(1, {msf(1, 5000), msf(1, 200)});

    // ==== VERDICT ====
    $display("  %0d walks, longest %0d clk_sys", runs, maxcyc);
    if (maxcyc != 186) begin
      errors = errors + 1;
      $display("  the longest walk is %0d clk_sys, not 6 * 30 + 6 = 186", maxcyc);
    end
    if (errors == 0) begin
      $display("TB_PC9821_ATAPI_MSF: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATAPI_MSF: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_ATAPI_MSF: TIMEOUT");
  end
endmodule
