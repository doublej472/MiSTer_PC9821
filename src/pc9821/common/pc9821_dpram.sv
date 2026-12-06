`default_nettype none

module pc9821_dpram #(
    parameter AW = 14,
    parameter DW = 8,
    parameter integer DEPTH = 0,
    parameter         INIT_EN     = 1'b0,
    parameter [255:0] INIT_BYTES  = 256'h0,
    parameter integer INIT_LEN    = 32,
    parameter         INIT_OFFSET = 0,
    parameter         INIT2_EN     = 1'b0,
    parameter [255:0] INIT2_BYTES  = 256'h0,
    parameter integer INIT2_LEN    = 32,
    parameter         INIT2_OFFSET = 0
) (
    input  wire          clock_a,
    input  wire [AW-1:0] address_a,
    input  wire [DW-1:0] data_a,
    input  wire          wren_a,
    output reg  [DW-1:0] q_a,

    input  wire          clock_b,
    input  wire          en_b,
    input  wire [AW-1:0] address_b,
    input  wire [DW-1:0] data_b,
    input  wire          wren_b,
    output reg  [DW-1:0] q_b
);

  localparam integer RAM_DEPTH = (DEPTH == 0) ? (1 << AW) : DEPTH;
  (* ramstyle = "M10K, no_rw_check" *) reg [DW-1:0] ram[0:RAM_DEPTH-1];

  integer init_i;
  initial begin
    if (INIT_EN) begin
      for (init_i = 0; init_i < INIT_LEN; init_i = init_i + 1)
        /* verilator lint_off WIDTHEXPAND */
        ram[INIT_OFFSET + init_i] = INIT_BYTES[init_i*8 +: 8];
        /* verilator lint_on WIDTHEXPAND */
    end
    if (INIT2_EN) begin
      for (init_i = 0; init_i < INIT2_LEN; init_i = init_i + 1)
        /* verilator lint_off WIDTHEXPAND */
        ram[INIT2_OFFSET + init_i] = INIT2_BYTES[init_i*8 +: 8];
        /* verilator lint_on WIDTHEXPAND */
    end
  end

  always @(posedge clock_a) begin
    if (wren_a) begin
      ram[address_a] <= data_a;
      q_a <= data_a;
    end else begin
      q_a <= ram[address_a];
    end
  end

  always @(posedge clock_b) begin
    if (wren_b) begin
      ram[address_b] <= data_b;
      q_b <= data_b;
    end else if (en_b) begin
      q_b <= ram[address_b];
    end
  end

endmodule

`default_nettype wire
