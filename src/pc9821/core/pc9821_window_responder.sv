// CPU byte-window responder for text RAM (0xA0000-0xA3FFF) and the CG byte window (0xA4000-0xA4FFF).
// Attribute half is even-only: NP2kai memtram_wr8/wr16 (mem/memtram.c:82-99, 130-161); docs/probes/VRAM.TXT row `A2000`
// wrote `00 FF 55 AA`, read back `00 FF 55 FF`, which outranks NP2kai's memtram_rd8 (:13-17).
// CG window position {offset[0], offset[4:1]}, 32-byte repeat: qemu cgwindow_set_addr/readb/writeb, NP2kai memtram.c:23-29;
// docs/probes/VRAM.TXT A4000..A400F reads 8F 00 8F 00.

`default_nettype none

module pc9821_window_responder #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input wire clk,
    input wire reset,
    input wire timing_xe10,
    input wire gfx_scan_on,
    input wire [1:0] xe10_mode,

    input  wire        route_cg,

    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [13:0] cpu_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_be,
    input  wire        cpu_line_read,
    input  wire        cpu_valid,
    input  wire        cpu_write,
    output wire [31:0] cpu_dout,
    output wire [31:0] cpu_line_word,
    output reg         cpu_ready,
    output reg         cpu_resp_valid,
    output reg         cpu_line_word_valid,

    // DMA bytes enter through the CPU's handler table: NP2kai mem/dmax86.c MEMP_WRITE8 -> memtram_wr8 (mem/memtram.c),
    // MAME pc9801.cpp dma_write_byte; the CG window takes DMA as the CPU does (docs/probes/DMAROUTE-XE10.TXT case G1).
    input  wire        dma_route_cg,
    input  wire        dma_valid,
    input  wire        dma_write,
    input  wire [13:0] dma_addr,
    input  wire  [7:0] dma_din,
    output reg         dma_ready,
    output reg         dma_resp_valid,
    output reg   [7:0] dma_dout,

    output reg  [13:0] tram_addr,
    output reg   [7:0] tram_din,
    output reg         tram_we,
    input  wire  [7:0] tram_dout,

    output wire  [4:0] byte_sel,
    output reg         byte_rd,
    input  wire  [7:0] byte_dout,
    input  wire        byte_hold,
    output reg   [7:0] byte_din,
    output reg         byte_we
);
  import pc9821_xe10_timing_pkg::*;

  localparam S_IDLE = 4'd0, S_READ_ISSUE = 4'd1, S_READ_WAIT = 4'd2,
             S_READ_CAPTURE = 4'd3, S_WRITE = 4'd4,
             S_WRITE_COMMIT = 4'd5, S_HOLD = 4'd6, S_RESP = 4'd7,
             S_DMA_WAIT = 4'd8, S_DMA_CAPTURE = 4'd9,
             S_DMA_CG_ISSUE = 4'd10, S_DMA_CG_WAIT = 4'd11, S_DMA_CG_CAPTURE = 4'd12,
             S_LATW = 4'd13;

  reg [3:0] state;
  reg [13:2] base_addr;
  reg [31:0] write_data;
  reg [3:0]  write_be;
  reg [3:0]  byte_index;
  reg [31:0] read_data;
  assign cpu_line_word = read_data;
  assign cpu_dout = read_data;
  reg line_request;
  reg route_cg_q;
  wire walk_cg = route_cg_q;
  reg posted_q;

  wire [13:0] indexed_addr = {base_addr[13:4], base_addr[3:2] | byte_index[3:2], byte_index[1:0]};

  wire attr_half_byte = (indexed_addr >= 14'h2000) && indexed_addr[0];
  assign byte_sel = {indexed_addr[0], indexed_addr[4:1]};

  wire current_write_enabled = write_be[byte_index[1:0]] &&
                               (walk_cg ? 1'b1 : !attr_half_byte);
  wire [7:0] read_lane = walk_cg ? byte_dout
                                 : (attr_half_byte ? 8'hFF : tram_dout);
  wire last_byte = line_request ? (byte_index == 4'hF) : (byte_index[1:0] == 2'b11);
  wire dma_attr_odd = dma_addr[13] && dma_addr[0];
  reg  dma_rd_odd;

  // Xe10 pricing: reads are latency-shaped, stores rate-shaped (docs/probes/XE10X-XE10-RDLAT1.TXT:274-280);
  // unpaced core text read 232.1-233.6 ns (docs/probes/core/XE10X-CORE-h6-85942c3c-s3-FAST-RDLAT1.TXT:72-78);
  // XCW_1_V 198.7 vs XAW_1_V 282.9 (docs/probes/XE10W-XE10-MIS2RUN1.TXT:386).
  localparam integer XE10_MEM_CPU_CYC = 8;
  localparam integer XE10_RD_PORT_TX = 2;
  localparam [63:0]  TX_MAX  = (64'(SYS_CLOCK_HZ) * 64'(XE10_TX_MAX_NS_X10) + 64'd5_000_000_000) /
                               64'd10_000_000_000;
  localparam integer TX_BITS = ($clog2(TX_MAX + 1) < 1) ? 1 : $clog2(TX_MAX + 1);
  reg  timing_xe10_q, gfx_scan_q;
  reg  [1:0] mode_q;
  reg  [TX_BITS-1:0] tx_left;
  wire tx_busy = (tx_left != {TX_BITS{1'b0}});
  wire [2:0] tx_sel = {mode_q, 1'b0} + {2'b00, gfx_scan_q};
  wire [4*TX_BITS-1:0] tx_ld;
  genvar tc;
  generate
    for (tc = 0; tc < 4; tc = tc + 1) begin : g_tx_row
      localparam integer BASE = XE10_TX_RD_1W + XE10_PER_CLASS * tc;
      localparam integer SUBI = (tc < 2) ? (XE10_MEM_CPU_CYC + XE10_RD_PORT_TX) : 1;
      localparam [63:0]  SUB  = 64'(SUBI);
      wire [XE10_PER_CLASS*16-1:0] e;
      genvar te;
      for (te = 0; te < XE10_PER_CLASS; te = te + 1) begin : g_e
        localparam [63:0] C = (64'(SYS_CLOCK_HZ) * {48'd0, XE10_NS_X10[16 * (BASE + te) +: 16]} + 64'd5_000_000_000) / 64'd10_000_000_000;
        assign e[16 * te +: 16] = 16'((C > SUB) ? (C - SUB) : 64'd0);
      end
      reg [TX_BITS-1:0] ld;
      always @(posedge clk) ld <= TX_BITS'(e[16 * tx_sel +: 16]);
      assign tx_ld[TX_BITS * tc +: TX_BITS] = ld;
    end
  endgenerate
  wire tx_2w   = (|cpu_be[1:0]) && (|cpu_be[3:2]);
  wire [TX_BITS-1:0] tx_load = tx_ld[TX_BITS * {cpu_write, tx_2w} +: TX_BITS];
  wire cpu_start_ok = !(timing_xe10_q && !route_cg && tx_busy);
  wire tx_priced    = timing_xe10_q && !route_cg;
  wire rd_hold      = timing_xe10_q && !walk_cg && tx_busy;

  always @(posedge clk) begin
    if (reset) begin
      timing_xe10_q <= 1'b0;
      gfx_scan_q    <= 1'b0;
      mode_q        <= 2'd0;
      tx_left       <= {TX_BITS{1'b0}};
    end else begin
      timing_xe10_q <= timing_xe10;
      gfx_scan_q    <= gfx_scan_on;
      mode_q        <= xe10_mode;
      if (state == S_IDLE && !dma_valid && cpu_valid && cpu_start_ok && tx_priced)
        tx_left <= tx_load;
      else if (tx_busy)
        tx_left <= tx_left - 1'b1;
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      base_addr <= 12'd0;
      write_data <= 32'd0;
      write_be <= 4'd0;
      byte_index <= 4'd0;
      read_data <= 32'd0;
      line_request <= 1'b0;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_line_word_valid <= 1'b0;
      dma_ready <= 1'b0;
      dma_resp_valid <= 1'b0;
      dma_dout <= 8'd0;
      dma_rd_odd <= 1'b0;
      tram_addr <= 14'd0;
      tram_din <= 8'd0;
      tram_we <= 1'b0;
      byte_rd <= 1'b0;
      byte_din <= 8'd0;
      byte_we <= 1'b0;
      route_cg_q <= 1'b0;
      posted_q <= 1'b0;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      cpu_line_word_valid <= 1'b0;
      dma_ready <= 1'b0;
      dma_resp_valid <= 1'b0;
      tram_we <= 1'b0;
      byte_rd <= 1'b0;
      byte_we <= 1'b0;

      case (state)
        S_IDLE: if (dma_valid && dma_route_cg) begin
          base_addr  <= dma_addr[13:2];
          byte_index <= {2'b00, dma_addr[1:0]};
          byte_din   <= dma_din;
          byte_we    <= dma_write;
          dma_ready  <= 1'b1;
          state <= dma_write ? S_HOLD : S_DMA_CG_ISSUE;
        end else if (dma_valid) begin
          tram_addr <= dma_addr;
          tram_din  <= dma_din;
          tram_we   <= dma_write && !dma_attr_odd;
          dma_ready <= 1'b1;
          dma_rd_odd <= dma_attr_odd;
          state <= dma_write ? S_HOLD : S_DMA_WAIT;
        end else if (cpu_valid && cpu_start_ok) begin
          base_addr <= cpu_line_read ? {cpu_addr[13:4], 2'b00}
                                     : cpu_addr[13:2];
          write_data <= cpu_din;
          write_be <= cpu_be;
          byte_index <= 4'd0;
          line_request <= cpu_line_read;
          route_cg_q <= route_cg;
          posted_q <= cpu_write && tx_priced;
          if (cpu_write && tx_priced) cpu_ready <= 1'b1;
          if (cpu_line_read) cpu_ready <= 1'b1;
          state <= cpu_write ? S_WRITE : S_READ_ISSUE;
        end

        S_READ_ISSUE: begin
          if (walk_cg) byte_rd <= 1'b1;
          else          tram_addr <= indexed_addr;
          state <= S_READ_WAIT;
        end

        S_READ_WAIT: if (walk_cg ? !byte_hold : 1'b1) state <= S_READ_CAPTURE;

        S_READ_CAPTURE: begin
          read_data[{byte_index[1:0], 3'b000} +: 8] <= read_lane;
          if (line_request && (byte_index[1:0] == 2'd3)) begin
            cpu_line_word_valid <= 1'b1;
          end
          if (last_byte) begin
            if (!line_request && rd_hold) state <= S_LATW;
            else begin
              if (!line_request) cpu_ready <= 1'b1;
              state <= S_RESP;
            end
          end else begin
            byte_index <= byte_index + 4'd1;
            state <= S_READ_ISSUE;
          end
        end

        S_LATW: if (!rd_hold) begin
          cpu_ready <= 1'b1;
          state <= S_RESP;
        end

        S_RESP: begin
          if (!line_request) cpu_resp_valid <= 1'b1;
          state <= S_HOLD;
        end

        S_WRITE: begin
          if (current_write_enabled) begin
            if (walk_cg) begin
              byte_din <= write_data[{byte_index[1:0], 3'b000} +: 8];
              byte_we  <= 1'b1;
            end else begin
              tram_addr <= indexed_addr;
              tram_din  <= write_data[{byte_index[1:0], 3'b000} +: 8];
              tram_we   <= 1'b1;
            end
            state <= S_WRITE_COMMIT;
          end else if (last_byte) begin
            if (!posted_q) cpu_ready <= 1'b1;
            state <= S_HOLD;
          end else begin
            byte_index <= byte_index + 4'd1;
          end
        end

        S_WRITE_COMMIT: begin
          if (last_byte) begin
            if (!posted_q) cpu_ready <= 1'b1;
            state <= S_HOLD;
          end else begin
            byte_index <= byte_index + 4'd1;
            state <= S_WRITE;
          end
        end

        S_DMA_WAIT: state <= S_DMA_CAPTURE;

        S_DMA_CAPTURE: begin
          dma_dout <= dma_rd_odd ? 8'hFF : tram_dout;
          dma_resp_valid <= 1'b1;
          state <= S_HOLD;
        end

        S_DMA_CG_ISSUE: begin
          byte_rd <= 1'b1;
          state <= S_DMA_CG_WAIT;
        end
        S_DMA_CG_WAIT: if (!byte_hold) state <= S_DMA_CG_CAPTURE;
        S_DMA_CG_CAPTURE: begin
          dma_dout <= byte_dout;
          dma_resp_valid <= 1'b1;
          state <= S_HOLD;
        end

        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && cpu_valid && cpu_line_read && (cpu_be != 4'hF))
      $error("pc9821_window_responder: a line read with byte enables %b (z486 presents 1111)", cpu_be);
  // synthesis translate_on

endmodule

`default_nettype wire
