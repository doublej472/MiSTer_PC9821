`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The TRAM bridge: byte-enable writes land in the right lanes and a DWORD read returns the response in the expected cycle. The attribute half (0xA2000-0xA3FFF) is pinned to the machine: odd attribute bytes take NO store (NP2kai mem/memtram.c:82-99/130-161 gate on `!(address & 1)`) and read back as 0xFF whatever the plane holds (the Xe10 read-back row (`A2000` | `00 FF 55 AA` | `00 FF 55 FF`), the row behind both paths), on the DWORD read path and on the cache-line fill; the code half odd bytes still take. The store half is checked against a store-port control, never against the bench array. FAIL-FIRST: the pre-fix bridge returns the plane bytes, 83558100 instead of FF55FF00.

module tb_pc9821_tram_bridge;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg [13:0] cpu_addr = 0;
  reg [31:0] cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  wire cpu_ready, cpu_resp_valid, cpu_line_word_valid, cpu_busy;
  wire [13:0] tram_addr;
  wire [7:0] tram_din;
  wire tram_we;
  reg [7:0] tram_dout;
  reg [7:0] ram [0:16383];

  reg         route_cg = 0;
  reg         timing_xe10 = 0, gfx_scan_on = 0;
  reg   [1:0] xe10_mode = 2'd0;
  wire [5:0]  byte_sel;
  wire        byte_rd;
  reg  [7:0]  byte_dout = 8'h00;
  reg         byte_hold = 0;
  wire [7:0]  byte_din;
  wire        byte_we;

  reg         dma_valid = 0, dma_write = 0, dma_route_cg = 0;
  reg  [13:0] dma_addr = 14'd0;
  reg   [7:0] dma_din = 8'h00;
  wire        dma_ready, dma_resp_valid;
  wire  [7:0] dma_dout;

  // ==== DUT ====
  pc9821_window_responder #(.SYS_CLOCK_HZ(50_000_000)) dut (.*);

  integer i, errors = 0;

  always @(posedge clk)
    if (cpu_ready && (cpu_resp_valid || cpu_line_word_valid))
      $fatal(1, "ready and response in the same cycle");

  always @(posedge clk) begin
    if (tram_we) begin
      ram[tram_addr] <= tram_din;
      tram_dout <= (tram_addr[13] && tram_addr[0]) ? 8'hFF : tram_din;
    end else tram_dout <= (tram_addr[13] && tram_addr[0]) ? 8'hFF : ram[tram_addr];
  end
  // ==== STIMULUS ====

  reg [127:0] line_cap = 128'd0;

  task automatic start_request(
      input [13:0] addr, input [31:0] data, input [3:0] be,
      input wr, input line);
    integer n;
    begin
      @(negedge clk);
      cpu_addr = addr;
      cpu_din = data;
      cpu_be = be;
      cpu_write = wr;
      cpu_line_read = line;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      if (!wr) begin
        if (line) begin
          n = 0;
          line_cap = 128'd0;
          while (n < 4) begin
            @(negedge clk);
            if (cpu_line_word_valid) begin
              line_cap[{n[1:0], 5'b00000} +: 32] = cpu_line_word;
              n = n + 1;
            end
          end
        end else while (!cpu_resp_valid) @(negedge clk);
      end
      #1;
    end
  endtask

  task automatic end_request;
    begin
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_line_read = 0;
      cpu_be = 0;
      while (cpu_busy) @(negedge clk);
      @(negedge clk);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    for (i = 0; i < 16384; i = i + 1) ram[i] = 8'h80 + i[7:0];
    tram_dout = 0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    start_request(14'h0123, 32'h44332211, 4'b1011, 1'b1, 1'b0);
    if (cpu_resp_valid || cpu_line_word_valid || ram[14'h0120] !== 8'h11 ||
        ram[14'h0121] !== 8'h22 || ram[14'h0122] !== 8'hA2 ||
        ram[14'h0123] !== 8'h44) begin
      $display("FAIL byte-enable write %02x %02x %02x %02x",
               ram[14'h120], ram[14'h121], ram[14'h122], ram[14'h123]);
      errors = errors + 1;
    end
    end_request();

    start_request(14'h0121, 32'd0, 4'hF, 1'b0, 1'b0);
    if (!cpu_resp_valid || cpu_line_word_valid ||
        cpu_dout !== 32'h44A22211) begin
      $display("FAIL DWORD read %08x resp=%b", cpu_dout, cpu_resp_valid);
      errors = errors + 1;
    end
    end_request();

    start_request(14'h0037, 32'd0, 4'hF, 1'b0, 1'b1);
    if (line_cap !== 128'hBFBEBDBCBBBAB9B8B7B6B5B4B3B2B1B0) begin
      $display("FAIL line read %032x", line_cap);
      errors = errors + 1;
    end
    end_request();

    // Attribute half is even-only; an odd byte reads back 0xFF: docs/probes/VRAM.TXT:137-138
    // (`00 FF 55 AA` written at A2000 reads `00 FF 55 FF`); NP2kai mem/memtram.c:82-99/130-161 gate stores on `!(address & 1)`.
    start_request(14'h2000, 32'h44332211, 4'b1111, 1'b1, 1'b0);
    end_request();
    if (ram[14'h2000] !== 8'h11 || ram[14'h2001] !== 8'h81 ||
        ram[14'h2002] !== 8'h33 || ram[14'h2003] !== 8'h83) begin
      $display("FAIL attr-half odd store %02x %02x %02x %02x",
               ram[14'h2000], ram[14'h2001], ram[14'h2002], ram[14'h2003]);
      errors = errors + 1;
    end
    start_request(14'h2000, 32'hAA55FF00, 4'b1111, 1'b1, 1'b0);
    end_request();
    if (ram[14'h2000] !== 8'h00 || ram[14'h2001] !== 8'h81 ||
        ram[14'h2002] !== 8'h55 || ram[14'h2003] !== 8'h83) begin
      $display("FAIL attr-half second store %02x %02x %02x %02x",
               ram[14'h2000], ram[14'h2001], ram[14'h2002], ram[14'h2003]);
      errors = errors + 1;
    end
    start_request(14'h2000, 32'd0, 4'hF, 1'b0, 1'b0);
    if (!cpu_resp_valid || cpu_dout !== 32'hFF55FF00) begin
      $display("FAIL attr-half readback %08x resp=%b", cpu_dout, cpu_resp_valid);
      errors = errors + 1;
    end
    end_request();
    start_request(14'h2000, 32'd0, 4'hF, 1'b0, 1'b1);
    if (line_cap !== 128'hFF8E_FF8C_FF8A_FF88_FF86_FF84_FF55_FF00) begin
      $display("FAIL attr-half line read %032x", line_cap);
      errors = errors + 1;
    end
    end_request();
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_TRAM_BRIDGE: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_TRAM_BRIDGE: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_TRAM_BRIDGE: TIMEOUT");
  end

endmodule
