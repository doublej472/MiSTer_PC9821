`timescale 1ns/1ps

module sdram_backend_model #(
    parameter integer ACCEPT_TO_RESP = 5,
    parameter integer WRITE_BUSY     = 3,
    parameter integer LINE_RESP      = 0,
    parameter integer WORDS_LOG2     = 16
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        valid,
    output wire        ready,
    input  wire        write,
    input  wire [31:0] addr,
    input  wire [31:0] din,
    input  wire [31:0] din_hi,
    input  wire        gath,
    input  wire [sdram_pkg::GATH_EXTRA_W-1:0] gath_extra,
    input  wire [3:0]  be,
    input  wire [7:0]  burstcount,

    output reg  [31:0]  dout,
    output reg          resp_valid,
    output reg  [127:0] line_dout,
    output reg          line_resp_valid,

    output wire         busy,
    output reg  [31:0]  accepts,
    output reg  [31:0]  beats
);
  localparam integer WORDS = (1 << WORDS_LOG2);

  localparam [1:0] S_IDLE = 2'd0,
                   S_BUSY = 2'd1,
                   S_BEAT = 2'd2,
                   S_DONE = 2'd3;

  reg [1:0]  state;
  reg [31:0] mem [0:WORDS-1];

  reg        r_ready;
  reg        a_write;
  reg [7:0]  a_burst;
  reg [7:0]  a_n;
  reg [31:0] a_delay;
  reg [31:0] a_rd_addr;
  reg [127:0] a_line;

  assign ready = r_ready;
  assign busy  = (state != S_IDLE);

  wire accept = valid && (state == S_IDLE) && !r_ready;

  wire [WORDS_LOG2-1:0] widx = addr[WORDS_LOG2+1:2];

  integer i;
  initial begin
    for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'h0000_0000;
  end

  always @(posedge clk) begin
    if (reset) begin
      state           <= S_IDLE;
      r_ready         <= 1'b0;
      a_write         <= 1'b0;
      a_burst         <= 8'd1;
      a_n             <= 8'd0;
      a_delay         <= 32'd0;
      a_rd_addr       <= 32'd0;
      a_line          <= 128'd0;
      dout            <= 32'd0;
      resp_valid      <= 1'b0;
      line_dout       <= 128'd0;
      line_resp_valid <= 1'b0;
      accepts         <= 32'd0;
      beats           <= 32'd0;
    end else begin
      r_ready         <= 1'b0;
      resp_valid      <= 1'b0;
      line_resp_valid <= 1'b0;

      case (state)
        S_IDLE: if (accept) begin
          accepts   <= accepts + 32'd1;
          a_write   <= write;
          a_burst   <= (burstcount == 8'd0) ? 8'd1 : burstcount;
          a_n       <= 8'd0;
          a_rd_addr <= addr;
          a_line    <= 128'd0;
          r_ready   <= 1'b1;
          if (write) begin
            if (be[0]) mem[widx][7:0]   <= din[7:0];
            if (be[1]) mem[widx][15:8]  <= din[15:8];
            if (be[2]) mem[widx][23:16] <= din[23:16];
            if (be[3]) mem[widx][31:24] <= din[31:24];
            if (gath) begin : gath_apply
              integer j;
              reg [sdram_pkg::GENT_W-1:0] gent;
              reg [WORDS_LOG2-1:0] gidx;
              for (j = 1; j < sdram_pkg::GATHER_MAX; j = j + 1) begin
                if (j < ((burstcount == 8'd0) ? 8'd1 : burstcount)) begin
                  gent = gath_extra[(j-1)*sdram_pkg::GENT_W +: sdram_pkg::GENT_W];
                  gidx = gent[sdram_pkg::GENT_ADDR_LO + 2 +: WORDS_LOG2];
                  if (gent[sdram_pkg::GENT_BE_LO + 0]) mem[gidx][7:0]   <= gent[sdram_pkg::GENT_DIN_LO +  0 +: 8];
                  if (gent[sdram_pkg::GENT_BE_LO + 1]) mem[gidx][15:8]  <= gent[sdram_pkg::GENT_DIN_LO +  8 +: 8];
                  if (gent[sdram_pkg::GENT_BE_LO + 2]) mem[gidx][23:16] <= gent[sdram_pkg::GENT_DIN_LO + 16 +: 8];
                  if (gent[sdram_pkg::GENT_BE_LO + 3]) mem[gidx][31:24] <= gent[sdram_pkg::GENT_DIN_LO + 24 +: 8];
                end
              end
            end else if ((burstcount == 8'd2) && ((widx + 1) < WORDS)) begin
              if (be[0]) mem[widx + 1][7:0]   <= din_hi[7:0];
              if (be[1]) mem[widx + 1][15:8]  <= din_hi[15:8];
              if (be[2]) mem[widx + 1][23:16] <= din_hi[23:16];
              if (be[3]) mem[widx + 1][31:24] <= din_hi[31:24];
            end
            a_delay   <= WRITE_BUSY;
            state     <= (WRITE_BUSY == 0) ? S_DONE : S_BUSY;
          end else begin
            a_delay   <= ACCEPT_TO_RESP;
            state     <= (ACCEPT_TO_RESP == 0) ? S_BEAT : S_BUSY;
          end
        end

        S_BUSY: if (a_delay == 32'd0) begin
          state <= a_write ? S_DONE : S_BEAT;
        end else begin
          a_delay <= a_delay - 32'd1;
        end

        S_BEAT: begin
          dout       <= mem[a_rd_addr[WORDS_LOG2+1:2]];
          resp_valid <= 1'b1;
          beats      <= beats + 32'd1;
          a_line     <= {mem[a_rd_addr[WORDS_LOG2+1:2]], a_line[127:32]};
          a_rd_addr  <= a_rd_addr + 32'd4;
          if (a_n == (a_burst - 8'd1)) begin
            line_dout       <= {mem[a_rd_addr[WORDS_LOG2+1:2]], a_line[127:32]};
            line_resp_valid <= (LINE_RESP != 0);
            a_n             <= 8'd0;
            state           <= S_DONE;
          end else begin
            a_n   <= a_n + 8'd1;
            state <= S_BEAT;
          end
        end

        S_DONE: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  function [31:0] peek(input [31:0] a);
    begin
      peek = mem[a[WORDS_LOG2+1:2]];
    end
  endfunction
endmodule
