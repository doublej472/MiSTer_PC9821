`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PEGC: the PEGC register file at 0xE0000 answers as NP2kai's memvgaio byte store does, except where the machine's read-back differs - bank A at 0xE0004 and bank B at 0xE0006 keep bits 5-0 of the written byte (bits 7-6 read 0) and 0xE0005/0xE0007 read 0x00 whatever is written, as the real Xe10 answers (docs/probes/DMAROUTE-XE10.TXT case P4: B1 53 5A 5A reads back 31 00 1A 00 and EB 09 00 00 reads back 2B 00 00 00; NP2kai round-trips the whole byte), while the exported bank value is the low nibble, 0xE0100 keeps bit 0 only (the packed/plane mode select) while 0xE0102 keeps the whole written byte with bit 0 exported as the flat-aperture VRAM enable, the plane engine's control registers 0xE0104-0xE011F round-trip as plain bytes with no engine consuming them, every other offset in the 32 KiB window reads 0x00 with its stores dropped, a dword read composes the four byte answers in little-endian lane order, and the responder never accepts and answers in one cycle. FAIL-FIRST: the full-byte round-trip read 0xB1/0x53 and 0xEB/0x09 back where the machine reads 0x31/0x00 and 0x2B/0x00.

// ==== DUT ====
// Expected values: NP2kai memvgaio (mem/memvga.c), io/pegc.h; docs/probes/PEGC.TXT (PPM bank A8 = 0xE0004, bank B0 = 0xE0006).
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
    store_byte(15'h0004, 8'hAB);
    store_byte(15'h0006, 8'h05);
    expect_byte(15'h0004, 8'h2B, "bank A keeps bits 5-0 (0xAB -> 0x2B)");
    expect_byte(15'h0006, 8'h05, "bank B keeps bits 5-0");
    if (bank_a !== 4'hB) begin
      $display("FAIL: bank_a exported %x, want b (the nibble NP2kai banks on)", bank_a);
      errors = errors + 1;
    end
    if (bank_b !== 4'h5) begin
      $display("FAIL: bank_b exported %x, want 5", bank_b);
      errors = errors + 1;
    end
    // The capture's own values: DOOM set 0xE0006 = 01 and left 0xE0004 at 00
    // (docs/probes/PEGC.TXT PLREG rows).
    store_byte(15'h0004, 8'h00);
    store_byte(15'h0006, 8'h01);
    if (bank_a !== 4'h0 || bank_b !== 4'h1) begin
      $display("FAIL: DOOM's bank values exported %x/%x, want 0/1", bank_a, bank_b);
      errors = errors + 1;
    end

    // ---- 2. mode 0xE0100: bit 0 ONLY (NP2kai memvgaio_wr8 `value &= 0x1`) ----
    store_byte(15'h0100, 8'hFF);
    expect_byte(15'h0100, 8'h01, "0xE0100 keeps bit 0 only");
    if (plane_mode !== 1'b1) begin
      $display("FAIL: plane_mode not set by [0xE0100] = FF");
      errors = errors + 1;
    end
    store_byte(15'h0100, 8'h00);
    expect_byte(15'h0100, 8'h00, "0xE0100 clears");
    if (plane_mode !== 1'b0) begin
      $display("FAIL: plane_mode stuck after [0xE0100] = 0");
      errors = errors + 1;
    end

    // ---- 3. VRAM enable 0xE0102: the whole byte stores (NP2kai), bit 0 gates ----
    store_byte(15'h0102, 8'hFF);
    expect_byte(15'h0102, 8'hFF, "0xE0102 round-trips the full byte (NP2kai)");
    if (vram_en !== 1'b1) begin
      $display("FAIL: vram_en not set by [0xE0102] = FF");
      errors = errors + 1;
    end
    store_byte(15'h0102, 8'h00);
    if (vram_en !== 1'b0) begin
      $display("FAIL: vram_en stuck after [0xE0102] = 0");
      errors = errors + 1;
    end

    store_byte(15'h0104, 8'h5A);
    store_byte(15'h0118, 8'hA5);
    expect_byte(15'h0104, 8'h5A, "0xE0104 (plane inhibit) round-trips");
    expect_byte(15'h0118, 8'hA5, "0xE0118 (palette2) round-trips");
    cpu_store(15'h010C, 32'h1122_3344, 4'hF);
    expect_rd(15'h010C, 32'h1122_3344, "0xE010C (pixel mask) stores four lanes");
    cpu_store(15'h010C, 32'h0000_00EE, 4'b0001);
    expect_rd(15'h010C, 32'h1122_33EE, "byte-lane write touches one byte");

    store_byte(15'h0004, 8'hAB);
    store_byte(15'h0005, 8'hCD);
    store_byte(15'h0006, 8'h05);
    expect_rd(15'h0004, 32'h0005_002B, "dword at 0xE0004 = {0, bank B, 0, bank A}");

    // 0xE0120-0xE019F answers 0x00 (NP2kai's uncovered-position answer); NP2kai memvgaio returns a pattern view there, not asserted.
    cpu_store(15'h0120, 32'h0000_0077, 4'h1);
    expect_rd(15'h0120, 32'h0000_0000, "pattern block is not built (L3, recorded gap)");
    // Every other offset: 0x00 reads, stores dropped (NP2kai memvgaio_rd8's
    // `return 0x00`, memvgaio_wr8's fall-through).
    store_byte(15'h0000, 8'h99);
    expect_byte(15'h0000, 8'h00, "0xE0000 reads 0x00");
    store_byte(15'h0008, 8'h99);
    expect_byte(15'h0008, 8'h00, "0xE0008 (no register) reads 0x00");
    store_byte(15'h01A0, 8'h99);
    expect_byte(15'h01A0, 8'h00, "0xE01A0 (past the pattern) reads 0x00");

    @(negedge clk);
    cpu_addr = 15'h0004; cpu_be = 4'hF; cpu_write = 0; cpu_line_read = 1; cpu_valid = 1;
    begin : line_probe
      integer g, beats;
      reg seen_ready;
      seen_ready = 0; beats = 0;
      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (cpu_ready) seen_ready = 1;
        if (cpu_resp_valid) begin
          beats = beats + 1;
          if (cpu_dout !== 32'h0005_002B) begin
            $display("FAIL: line beat %0d answered %08x, want the dword repeated x4",
                     beats, cpu_dout);
            errors = errors + 1;
          end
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
