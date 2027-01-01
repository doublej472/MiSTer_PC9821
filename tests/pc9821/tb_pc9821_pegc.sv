`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC: the PEGC register file at 0xE0000 answers as NP2kai's memvgaio byte store does, except where the machine's read-back differs - bank A at 0xE0004 and bank B at 0xE0006 keep bits 5-0 of the written byte (bits 7-6 read 0) and 0xE0005/0xE0007 read 0x00 whatever is written, as the real Xe10 answers (docs/probes/DMAROUTE-XE10.TXT case P4: B1 53 5A 5A reads back 31 00 1A 00 and EB 09 00 00 reads back 2B 00 00 00; kit 14's PEGCB rows store 20, 21, 3F, FF, 80 and 01 to each bank alone and read 20, 21, 3F, 3F, 00 and 01 with the other bank untouched, docs/probes/KIT14-XE10-PEGCB.TXT; NP2kai round-trips the whole byte), while the exported bank value is the low nibble, 0xE0100's bit 0 selects plane mode but the register reads 00, 0xE0102's bit 0 is the flat-aperture VRAM enable and the only bit that reads back (FF reads 01, 80 reads 00), and 0xE0104-0xE019F read 00 after byte and dword stores, as the Xe10 answers (docs/probes/XAUTO2-XE10-PEGCR.TXT:43-50 WR rows, :58-82 DUMP rows; NP2kai returns the stored bytes), every other offset in the 32 KiB window reads 0x00 with its stores dropped, a dword read composes the four byte answers in little-endian lane order, and the responder never accepts and answers in one cycle. FAIL-FIRST: the full-byte round-trip read 0xB1/0x53 and 0xEB/0x09 back where the machine reads 0x31/0x00 and 0x2B/0x00; the stored-byte 0xE0100-0xE019F read side read 01, FF, 5A and 11223344 back where the machine reads 00 and 01.

// ==== DUT ====
// Expected values: NP2kai memvgaio (mem/memvga.c), io/pegc.h; the bank round-trip and masking from docs/probes/DMAROUTE-XE10.TXT case P4.
// MAME masks the bank write to 4 bits (pc9821.cpp pegc_mmio_map `data & 0xf`) and maps 0xE0100/0xE0102 write-only: capture-pending, not asserted.

// ==== STIMULUS ====

module tb_pc9821_pegc;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg         cpu_valid = 0, cpu_write = 0, cpu_line_read = 0;
  reg  [14:0] cpu_addr = 0;
  reg  [31:0] cpu_din = 0;
  reg  [3:0]  cpu_be = 4'hF;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  wire [3:0]  bank_a, bank_b;
  wire        plane_mode, vram_en;

  pc9821_pegc dut (
      .clk(clk), .reset(reset),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_addr(cpu_addr), .cpu_din(cpu_din), .cpu_be(cpu_be),
      .cpu_dout(cpu_dout),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .bank_a(bank_a), .bank_b(bank_b),
      .plane_mode(plane_mode), .vram_en(vram_en), .idle()
  );

  integer errors = 0;

  initial begin
    #200_000;
    $fatal(1, "TB_PC9821_PEGC: FAIL watchdog (the stimulus did not finish)");
  end

  always @(posedge clk) begin
    if (!reset && cpu_ready && cpu_resp_valid)
      $fatal(1, "TB_PC9821_PEGC: accept and response in one cycle");
  end

  task automatic cpu_store(input [14:0] a, input [31:0] d, input [3:0] be);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = d; cpu_be = be; cpu_write = 1; cpu_line_read = 0;
      cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 40) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_PEGC: no accept for write %04x", a);
      @(negedge clk); cpu_valid = 0; cpu_write = 0;
    end
  endtask

  task automatic cpu_load(input [14:0] a, output [31:0] d);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_din = 32'd0; cpu_be = 4'hF; cpu_write = 0; cpu_line_read = 0;
      cpu_valid = 1;
      g = 0; while (!cpu_ready && g < 40) begin @(negedge clk); g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_PEGC: no accept for read %04x", a);
      g = 0; while (!cpu_resp_valid && g < 40) begin @(negedge clk); g = g + 1; end
      if (!cpu_resp_valid) $fatal(1, "TB_PC9821_PEGC: no response for read %04x", a);
      d = cpu_dout;
      @(negedge clk); cpu_valid = 0;
    end
  endtask

  task automatic store_byte(input [14:0] off, input [7:0] dat);
    begin
      cpu_store(off & 15'h7FFC, {24'd0, dat} << (8 * (off & 2'd3)),
                4'b0001 << (off & 2'd3));
    end
  endtask

  task automatic load_byte(input [14:0] off, output [7:0] dat);
    reg [31:0] word;
    begin
      cpu_load(off & 15'h7FFC, word);
      dat = word[8 * (off & 2'd3) +: 8];
    end
  endtask

  task automatic expect_byte(input [14:0] off, input [7:0] want,
                             input [8*96-1:0] what);
    reg [7:0] got;
    begin
      load_byte(off, got);
      if (got !== want) begin
        $display("FAIL: %0s: [%04x] read %02x, want %02x", what, off, got, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_rd(input [14:0] a, input [31:0] want, input [8*96-1:0] what);
    reg [31:0] got;
    begin
      cpu_load(a, got);
      if (got !== want) begin
        $display("FAIL: %0s: [%04x] read %08x, want %08x", what, a, got, want);
        errors = errors + 1;
      end
    end
  endtask

  reg [31:0] rd;

  // ==== CHECKS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    // NP2kai memvga.h PPM_BANK_A8/B0, VGARD8 `& 15`. Machine read-back (docs/probes/DMAROUTE-XE10.TXT case P4): bits 5-0 of 0xE0004/0xE0006 return, bits 7-6 and 0xE0005/0xE0007 read 0 (PRE=31001A00, POST=2B000000); it outranks NP2kai and MAME.
    cpu_store(15'h0004, 32'h5A5A_53B1, 4'hF);
    expect_rd(15'h0004, 32'h001A_0031, "P4 PRE: B1 53 5A 5A reads back 31 00 1A 00 (DMAROUTE-XE10)");
    cpu_store(15'h0004, 32'h0000_09EB, 4'hF);
    expect_rd(15'h0004, 32'h0000_002B, "P4 POST: EB 09 00 00 reads back 2B 00 00 00 (DMAROUTE-XE10)");
    // Kit 1 P4 vectors (docs/probes/KIT1-XE10-DMAROUTE.TXT:163-165): PRE B1 66 CA 14 -> 31 00 0A 00,
    // POST EB 3C 90 4E -> 2B 00 10 00 (bits 5-4 kept on readback, odd bytes 00, exported banks use low nibble).
    cpu_store(15'h0004, 32'h14CA_66B1, 4'hF);
    expect_rd(15'h0004, 32'h000A_0031, "Kit1 P4 PRE: B1 66 CA 14 reads back 31 00 0A 00 (KIT1-XE10-DMAROUTE)");
    cpu_store(15'h0004, 32'h4E90_3CEB, 4'hF);
    expect_rd(15'h0004, 32'h0010_002B, "Kit1 P4 POST: EB 3C 90 4E reads back 2B 00 10 00 (KIT1-XE10-DMAROUTE)");
    if (bank_a !== 4'hB || bank_b !== 4'h0) begin
      $display("FAIL: Kit1 P4 POST exported banks %x/%x, want b/0 (bits 5-4 do not bank)", bank_a, bank_b);
      errors = errors + 1;
    end
    store_byte(15'h0004, 8'hAB);
    store_byte(15'h0006, 8'h05);
    expect_byte(15'h0004, 8'h2B, "bank A keeps bits 5-0 (0xAB -> 0x2B)");
    expect_byte(15'h0006, 8'h05, "bank B keeps bits 5-0");
    // Bank B alone, then bank A alone, for each kit 14 marker:
    // docs/probes/KIT14-XE10-PEGCB.TXT:29 `X PEGCB W3F b_b=3F b_w=003F b_a=00 a_a=3F a_b=00`
    // docs/probes/KIT14-XE10-PEGCB.TXT:30 `X PEGCB WFF b_b=3F b_w=003F b_a=00 a_a=3F a_b=00`
    begin : pegcb
      integer m;
      reg [7:0] mk [0:5];
      mk[0] = 8'h20; mk[1] = 8'h21; mk[2] = 8'h3F; mk[3] = 8'hFF; mk[4] = 8'h80; mk[5] = 8'h01;
      for (m = 0; m < 6; m = m + 1) begin
        store_byte(15'h0004, 8'h00);
        store_byte(15'h0006, mk[m]);
        expect_byte(15'h0006, mk[m] & 8'h3F, "PEGCB: bank B reads bits 5-0 of its marker");
        expect_byte(15'h0004, 8'h00, "PEGCB: a bank B store leaves bank A");
        store_byte(15'h0006, 8'h00);
        store_byte(15'h0004, mk[m]);
        expect_byte(15'h0004, mk[m] & 8'h3F, "PEGCB: bank A reads bits 5-0 of its marker");
        expect_byte(15'h0006, 8'h00, "PEGCB: a bank A store leaves bank B");
      end
      store_byte(15'h0004, 8'hAB);
      store_byte(15'h0006, 8'h05);
    end
    if (bank_a !== 4'hB) begin
      $display("FAIL: bank_a exported %x, want b (the nibble NP2kai banks on)", bank_a);
      errors = errors + 1;
    end
    if (bank_b !== 4'h5) begin
      $display("FAIL: bank_b exported %x, want 5", bank_b);
      errors = errors + 1;
    end
    // docs/probes/PEGC.TXT reads 0xE0006 = 01 and 0xE0004 = 00 once, at one INT 1Ch call.
    store_byte(15'h0004, 8'h00);
    store_byte(15'h0006, 8'h01);
    if (bank_a !== 4'h0 || bank_b !== 4'h1) begin
      $display("FAIL: DOOM's bank values exported %x/%x, want 0/1", bank_a, bank_b);
      errors = errors + 1;
    end

    // ---- 2. mode 0xE0100: the write selects plane mode by bit 0 (NP2kai memvgaio_wr8
    // `value &= 0x1`), the read answers 00 whatever was written: docs/probes/XAUTO2-XE10-PEGCR.TXT:43-46
    // (`WR 0100 v=01 b=00 w=0000 d=00000000`, the same for 00, FF and 80).
    store_byte(15'h0100, 8'hFF);
    expect_byte(15'h0100, 8'h00, "0xE0100 = FF reads 00 (PEGCR :45)");
    if (plane_mode !== 1'b1) begin
      $display("FAIL: plane_mode not set by [0xE0100] = FF");
      errors = errors + 1;
    end
    store_byte(15'h0100, 8'h01);
    expect_byte(15'h0100, 8'h00, "0xE0100 = 01 reads 00 (PEGCR :44)");
    store_byte(15'h0100, 8'h00);
    expect_byte(15'h0100, 8'h00, "0xE0100 = 00 reads 00 (PEGCR :43)");
    if (plane_mode !== 1'b0) begin
      $display("FAIL: plane_mode stuck after [0xE0100] = 0");
      errors = errors + 1;
    end

    // ---- 3. VRAM enable 0xE0102: bit 0 gates the aperture and is all that reads back:
    // docs/probes/XAUTO2-XE10-PEGCR.TXT:47-50 (`v=01 b=01 w=0001`, `v=FF b=01`, `v=80 b=00`).
    store_byte(15'h0102, 8'hFF);
    expect_byte(15'h0102, 8'h01, "0xE0102 = FF reads 01 (PEGCR :49)");
    if (vram_en !== 1'b1) begin
      $display("FAIL: vram_en not set by [0xE0102] = FF");
      errors = errors + 1;
    end
    store_byte(15'h0100, 8'h01);
    expect_rd(15'h0100, 32'h0001_0000, "dword 0xE0100 with mode 1, enable FF: 00 00 01 00 (inferred: PEGCR :44 and :49 each set one register alone)");
    store_byte(15'h0100, 8'h00);
    store_byte(15'h0102, 8'h80);
    expect_byte(15'h0102, 8'h00, "0xE0102 = 80 reads 00 (PEGCR :50)");
    if (vram_en !== 1'b0) begin
      $display("FAIL: vram_en set by [0xE0102] = 80");
      errors = errors + 1;
    end
    store_byte(15'h0102, 8'h00);
    if (vram_en !== 1'b0) begin
      $display("FAIL: vram_en stuck after [0xE0102] = 0");
      errors = errors + 1;
    end

    // 0xE0104-0xE019F keep nothing a read returns: byte 5A/A5, word and dword passes all dump 00
    // (docs/probes/XAUTO2-XE10-PEGCR.TXT:58-82, DUMP B5A, BA5, BIX, W, D).
    store_byte(15'h0104, 8'h5A);
    store_byte(15'h0118, 8'hA5);
    expect_byte(15'h0104, 8'h00, "0xE0104 = 5A reads 00 (PEGCR DUMP B5A)");
    expect_byte(15'h0118, 8'h00, "0xE0118 = A5 reads 00 (PEGCR DUMP BA5)");
    cpu_store(15'h010C, 32'h1122_3344, 4'hF);
    expect_rd(15'h010C, 32'h0000_0000, "0xE010C dword store reads 00 (PEGCR DUMP D)");
    cpu_store(15'h019C, 32'h89AB_CDEF, 4'hF);
    expect_rd(15'h019C, 32'h0000_0000, "0xE019C dword store reads 00 (PEGCR DUMP D 0180)");

    store_byte(15'h0004, 8'hAB);
    store_byte(15'h0005, 8'hCD);
    store_byte(15'h0006, 8'h05);
    expect_rd(15'h0004, 32'h0005_002B, "dword at 0xE0004 = {0, bank B, 0, bank A}");

    cpu_store(15'h0120, 32'h0000_0077, 4'h1);
    expect_rd(15'h0120, 32'h0000_0000, "0xE0120 byte store reads 00 (PEGCR DUMP BIX)");
    // Every other offset: 0x00 reads, stores dropped (NP2kai memvgaio_rd8's
    // `return 0x00`, memvgaio_wr8's fall-through).
    store_byte(15'h0000, 8'h99);
    expect_byte(15'h0000, 8'h00, "0xE0000 reads 0x00");
    store_byte(15'h0008, 8'h99);
    expect_byte(15'h0008, 8'h00, "0xE0008 (no register) reads 0x00");
    store_byte(15'h01A0, 8'h99);
    expect_byte(15'h01A0, 8'h00, "0xE01A0 (past the pattern) reads 0x00");

    // Line read over 0xE0000..0xE000F returns each beat's register-map dword (0xE0004 holds mio1; others read 0).
    @(negedge clk);
    cpu_addr = 15'h0004; cpu_be = 4'hF; cpu_write = 0; cpu_line_read = 1; cpu_valid = 1;
    begin : line_probe
      integer g, beats;
      reg seen_ready;
      reg [31:0] want_w;
      seen_ready = 0; beats = 0;
      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (cpu_ready) begin
          seen_ready = 1;
          // Drive a different address immediately after accept to prove req_addr is latched across S_LINE.
          cpu_addr = 15'h0100;
        end
        if (cpu_resp_valid) begin
          want_w = (beats == 1) ? 32'h0005_002B : 32'h0000_0000;
          if (cpu_dout !== want_w) begin
            $display("FAIL: line beat %0d answered %08x, want %08x",
                     beats, cpu_dout, want_w);
            errors = errors + 1;
          end
          beats = beats + 1;
        end
        if (seen_ready && beats == 4) g = 40;
        if (g == 0) cpu_valid = 0;
      end
      if (!seen_ready || beats != 4) begin
        $display("FAIL: line read delivered ready=%b beats=%0d", seen_ready, beats);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PEGC: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_PEGC: FAIL (%0d errors)", errors);
  end

endmodule
