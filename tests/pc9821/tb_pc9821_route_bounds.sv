`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ROUTE_BOUNDS: text RAM and the character-generator window answer correctly at the EDGES of their regions -- the last DWORD, the last cache line and the last byte of the 16 KiB text RAM, and the last DWORD of the 4 KiB CG window -- because the existing benches drive only interior offsets (0x0123, 0x0121, 0x0037, 0x07, 0x27, 0x47, 0x11) and a base that let a transfer run off the end would pass every one of them.

module tb_pc9821_route_bounds;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  reg  [13:0] tb_addr = 0;
  reg  [31:0] tb_din = 0;
  reg  [3:0]  tb_be = 0;
  reg         tb_valid = 0, tb_write = 0, tb_line = 0;
  wire [31:0]  tb_dout;
  wire [31:0]  tb_line_dout;
  reg  [127:0] tb_line_cap;
  wire         tb_ready, tb_resp, tb_line_resp;
  wire [13:0] tram_addr;
  wire [7:0]  tram_din;
  wire        tram_we;
  reg  [7:0]  tram_dout;
  reg  [7:0]  ram [0:16383];

  reg  [11:0] cg_addr = 0;
  reg  [31:0] cg_din = 0;
  reg  [3:0]  cg_be = 0;
  reg         cg_valid = 0, cg_write = 0, cg_line = 0;
  wire [31:0]  cg_dout;
  wire [31:0]  cg_line_dout;
  reg  [127:0] cg_line_cap;
  wire         cg_ready, cg_resp, cg_line_resp;
  wire [5:0]  cg_byte_sel;
  wire        cg_byte_rd;
  wire [7:0]  cg_byte_dout;
  wire [7:0]  cg_byte_din;
  wire        cg_byte_we;

  wire [5:0]  tram_byte_sel;
  wire        tram_byte_rd, tram_byte_we;
  wire [7:0]  tram_byte_din;
  wire [13:0] cgw_tram_addr;
  wire [7:0]  cgw_tram_din;
  wire        cgw_tram_we;

  // ==== DUT ====

  wire       tram_dma_ready, tram_dma_resp, cgw_dma_ready, cgw_dma_resp;
  wire       tram_busy, cgw_busy;
  wire [7:0] tram_dma_dout, cgw_dma_dout;
  pc9821_window_responder #(.SYS_CLOCK_HZ(50_000_000)) tram (
      .clk(clk), .reset(reset), .route_cg(1'b0), .timing_xe10(1'b0), .gfx_scan_on(1'b0),
      .cpu_addr(tb_addr), .cpu_din(tb_din), .cpu_be(tb_be),
      .cpu_line_read(tb_line), .cpu_valid(tb_valid), .cpu_write(tb_write),
      .cpu_dout(tb_dout), .cpu_line_word(tb_line_dout),
      .cpu_ready(tb_ready), .cpu_resp_valid(tb_resp), .cpu_line_word_valid(tb_line_resp),
      .cpu_busy(tram_busy),
      .dma_valid(1'b0), .dma_write(1'b0), .dma_addr(14'd0), .dma_din(8'h00),
      .dma_ready(tram_dma_ready), .dma_resp_valid(tram_dma_resp), .dma_dout(tram_dma_dout),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we), .tram_dout(tram_dout),
      .byte_sel(tram_byte_sel), .byte_rd(tram_byte_rd),
      .byte_dout(8'h00), .byte_hold(1'b0),
      .byte_din(tram_byte_din), .byte_we(tram_byte_we));

  pc9821_window_responder #(.SYS_CLOCK_HZ(50_000_000)) cgw (
      .clk(clk), .reset(reset), .route_cg(1'b1), .timing_xe10(1'b0), .gfx_scan_on(1'b0),
      .cpu_addr({2'b0, cg_addr}), .cpu_din(cg_din), .cpu_be(cg_be),
      .cpu_line_read(cg_line), .cpu_valid(cg_valid), .cpu_write(cg_write),
      .cpu_dout(cg_dout), .cpu_line_word(cg_line_dout),
      .cpu_ready(cg_ready), .cpu_resp_valid(cg_resp), .cpu_line_word_valid(cg_line_resp),
      .cpu_busy(cgw_busy),
      .dma_valid(1'b0), .dma_write(1'b0), .dma_addr(14'd0), .dma_din(8'h00),
      .dma_ready(cgw_dma_ready), .dma_resp_valid(cgw_dma_resp), .dma_dout(cgw_dma_dout),
      .tram_addr(cgw_tram_addr), .tram_din(cgw_tram_din), .tram_we(cgw_tram_we),
      .tram_dout(8'h00),
      .byte_sel(cg_byte_sel), .byte_rd(cg_byte_rd),
      .byte_dout(cg_byte_dout), .byte_hold(1'b0),
      .byte_din(cg_byte_din), .byte_we(cg_byte_we));

  integer i, errors = 0;

  always @(posedge clk) begin
    if (tb_ready && (tb_resp || tb_line_resp)) $fatal(1, "tram: ready and response in the same cycle");
    if (cg_ready && (cg_resp || cg_line_resp)) $fatal(1, "cg: ready and response in the same cycle");
  end

  always @(posedge clk) begin
    if (tram_we) begin
      ram[tram_addr] <= tram_din;
      tram_dout <= (tram_addr[13] && tram_addr[0]) ? 8'hFF : tram_din;
    end else
      tram_dout <= (tram_addr[13] && tram_addr[0]) ? 8'hFF : ram[tram_addr];
  end

  reg [7:0] cg_store [0:31];
  reg [7:0] cg_byte_q = 8'h00;
  always @(posedge clk) begin
    if (cg_byte_we) cg_store[cg_byte_sel[4:0]] <= cg_byte_din;
    else if (cg_byte_rd) cg_byte_q <= cg_store[cg_byte_sel[4:0]];
  end
  assign cg_byte_dout = cg_byte_q;

  // ==== STIMULUS ====
  task automatic tram_req(input [13:0] a, input wr, input line, input [3:0] be, input [31:0] d);
    integer n;
    begin
      @(negedge clk);
      tb_addr = a; tb_din = d; tb_be = be; tb_write = wr; tb_line = line; tb_valid = 1;
      while (!tb_ready) @(negedge clk);
      if (!wr && line) begin
        n = 0; tb_line_cap = 128'd0;
        while (n < 4) begin
          @(negedge clk);
          if (tb_line_resp) begin tb_line_cap[{n[1:0], 5'b00000} +: 32] = tb_line_dout; n = n + 1; end
        end
      end
      else if (!wr) while (!tb_resp) @(negedge clk);
      #1;
    end
  endtask
  task automatic tram_end;
    begin
      @(negedge clk); tb_valid = 0; tb_write = 0; tb_line = 0; tb_be = 0;
      while (tram_busy) @(negedge clk);
      @(negedge clk);
    end
  endtask
  task automatic cg_req(input [11:0] a, input wr, input line, input [3:0] be, input [31:0] d);
    integer n;
    begin
      @(negedge clk);
      cg_addr = a; cg_din = d; cg_be = be; cg_write = wr; cg_line = line; cg_valid = 1;
      while (!cg_ready) @(negedge clk);
      if (!wr && line) begin
        n = 0; cg_line_cap = 128'd0;
        while (n < 4) begin
          @(negedge clk);
          if (cg_line_resp) begin cg_line_cap[{n[1:0], 5'b00000} +: 32] = cg_line_dout; n = n + 1; end
        end
      end
      else if (!wr) while (!cg_resp) @(negedge clk);
      #1;
    end
  endtask
  task automatic cg_end;
    begin
      @(negedge clk); cg_valid = 0; cg_write = 0; cg_line = 0; cg_be = 0;
      while (cgw_busy) @(negedge clk);
      @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    for (i = 0; i < 16384; i = i + 1) ram[i] = i[7:0];
    for (i = 0; i < 32; i = i + 1) cg_store[i] = 8'hA0 + i[7:0];
    tram_dout = 8'h00;
    repeat (3) @(posedge clk);
    @(negedge clk); reset = 0;

    tram_req(14'h3FFF, 1'b0, 1'b0, 4'hF, 32'd0);
    if (!tb_resp || tb_line_resp || tb_dout !== 32'hFF_FE_FF_FC) begin
      $display("FAIL tram last dword: got %08x want fffefffc", tb_dout);
      errors = errors + 1;
    end
    tram_end();

    tram_req(14'h3FFF, 1'b0, 1'b1, 4'hF, 32'd0);
    if (tb_line_cap !== 128'hFF_FE_FF_FC_FF_FA_FF_F8_FF_F6_FF_F4_FF_F2_FF_F0) begin
      $display("FAIL tram last line: got %032x", tb_line_cap);
      errors = errors + 1;
    end
    tram_end();

    tram_req(14'h1FFF, 1'b1, 1'b0, 4'b1000, 32'hDE_AD_BE_EF);
    if (ram[14'h1FFF] !== 8'hDE || ram[14'h1FFC] !== 8'hFC) begin
      $display("FAIL tram lane-3 write at the end: 1FFF=%02x (want de) 1FFC=%02x (want fc)",
               ram[14'h1FFF], ram[14'h1FFC]);
      errors = errors + 1;
    end
    tram_end();
    tram_req(14'h3FFF, 1'b1, 1'b0, 4'b1000, 32'hDE_AD_BE_EF);
    if (ram[14'h3FFF] !== 8'hFF || ram[14'h3FFC] !== 8'hFC) begin
      $display("FAIL tram odd attr write at the end: 3FFF=%02x (want ff) 3FFC=%02x (want fc)",
               ram[14'h3FFF], ram[14'h3FFC]);
      errors = errors + 1;
    end
    tram_end();

    cg_req(12'h000, 1'b0, 1'b0, 4'hF, 32'd0);
    if (!cg_resp || cg_line_resp || cg_dout !== 32'hB1_A1_B0_A0) begin
      $display("FAIL cg dword read at 0x000 wants B1A1B0A0 (page/row permutation), got %08x", cg_dout);
      errors = errors + 1;
    end
    cg_end();

    cg_req(12'hFE0, 1'b0, 1'b0, 4'hF, 32'd0);
    if (!cg_resp || cg_line_resp || cg_dout !== 32'hB1_A1_B0_A0) begin
      $display("FAIL cg dword read at 0xFE0 wants B1A1B0A0 (32-byte repeat of 0x000), got %08x", cg_dout);
      errors = errors + 1;
    end
    cg_end();

    cg_req(12'hFFC, 1'b0, 1'b0, 4'hF, 32'd0);
    if (!cg_resp || cg_line_resp || cg_dout !== 32'hBF_AF_BE_AE) begin
      $display("FAIL cg dword read at 0xFFC wants BFAFBEAE (last of the view), got %08x", cg_dout);
      errors = errors + 1;
    end
    cg_end();

    // Machine: A4000 and A4001 read differently (docs/probes/VRAM.TXT: 8F 00 8F 00 ...).
    if (cg_store[5'h01] === cg_store[5'h11]) begin
      $display("FAIL the bench's own page-0 and page-1 ramp bytes are equal, so test 4 cannot " +
               "distinguish the pages it claims to distinguish");
      errors = errors + 1;
    end

    cg_req(12'h002, 1'b0, 1'b0, 4'hF, 32'd0);
    if (!cg_resp || cg_line_resp || cg_dout !== 32'hB1_A1_B0_A0) begin
      $display("FAIL cg unaligned dword at 0x002 wants B1A1B0A0 (aligned to 0x000), got %08x", cg_dout);
      errors = errors + 1;
    end
    cg_end();

    cg_req(12'h00A, 1'b0, 1'b1, 4'hF, 32'd0);
    if (cg_line_cap !== 128'hB7_A7_B6_A6_B5_A5_B4_A4_B3_A3_B2_A2_B1_A1_B0_A0) begin
      $display("FAIL cg unaligned line at 0x00A wants the view from 0x000, got %032x", cg_line_cap);
      errors = errors + 1;
    end
    cg_end();

  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_ROUTE_BOUNDS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ROUTE_BOUNDS: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ROUTE_BOUNDS: TIMEOUT");
  end

endmodule
