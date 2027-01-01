// Testbench helper macros decoding a 16-bit PC-98 IDE bus address into the narrowed
// task-file, control, and aux selects used by pc9821_ata and pc9821_atapi.

`ifndef PC9821_IDE_ADDR_DECODE_SVH
`define PC9821_IDE_ADDR_DECODE_SVH

`define PC9821_ATA_ADDR_DECODE(P, A) \
  wire [15:0] P``_addr_w   = (A); \
  wire        P``_tf_sel   = (P``_addr_w[15:4] == 12'h064) && (!P``_addr_w[0] || (P``_addr_w[3:0] == 4'h1)); \
  wire [ 3:0] P``_tf_reg   = P``_addr_w[3:0]; \
  wire        P``_ctl_sel  = (P``_addr_w[15:4] == 12'h074) && !P``_addr_w[0]; \
  wire [ 1:0] P``_ctl_addr = (&P``_addr_w[3:2]) ? {1'b0, P``_addr_w[1]} : 2'd2; \
  wire        P``_aux_sel  = (P``_addr_w == 16'h0430) || (P``_addr_w == 16'h0432) || \
                             (P``_addr_w == 16'h0433) || (P``_addr_w == 16'h0435); \
  wire [ 1:0] P``_aux_reg  = (P``_addr_w[2:0] == 3'd0) ? 2'd0 : \
                             (P``_addr_w[2:0] == 3'd2) ? 2'd1 : \
                             (P``_addr_w[2:0] == 3'd3) ? 2'd2 : 2'd3;

`define PC9821_ATAPI_ADDR_DECODE(P, A) \
  wire [15:0] P``_addr_w   = (A); \
  wire        P``_tf_sel   = (P``_addr_w[15:4] == 12'h064) && (!P``_addr_w[0] || (P``_addr_w[3:0] == 4'h1)); \
  wire [ 3:0] P``_tf_reg   = P``_addr_w[3:0]; \
  wire        P``_ctl_sel  = (P``_addr_w == 16'h074C) || (P``_addr_w == 16'h074E); \
  wire        P``_ctl_addr = P``_addr_w[1];

`define PC9821_ATAPI_BANK_LATCH(P, CLK, RST_N, WR, A, DIN) \
  wire [7:0] P``_din_w = (DIN); \
  reg P``_bank1   = 1'b0; \
  reg P``_bank_b2 = 1'b0; \
  always @(posedge (CLK)) begin \
    if (!(RST_N)) begin \
      P``_bank1   <= 1'b0; \
      P``_bank_b2 <= 1'b0; \
    end else if ((WR) && ((A) == 16'h0432) && !P``_din_w[7]) begin \
      P``_bank1   <= P``_din_w[0]; \
      P``_bank_b2 <= P``_din_w[2]; \
    end \
  end

`endif
