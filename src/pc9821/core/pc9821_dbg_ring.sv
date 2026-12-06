`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_dbg_ring #(
    parameter integer AW = 11,
    parameter integer MAX_REC = 40
) (
    input  wire       clk,
    input  wire       push,
    input  wire [7:0] din,
    output wire       room,
    output wire [7:0] log_byte,
    output wire       log_we,
    input  wire       log_accept
);
  localparam integer DEPTH = 1 << AW;
  (* ramstyle = "M10K" *) reg [7:0] mem [0:DEPTH-1];
  reg [AW:0] wp = {(AW+1){1'b0}};
  reg [AW:0] rp = {(AW+1){1'b0}};
  wire [AW:0] used = wp - rp;
  localparam [AW:0] ROOM_MAX = (AW+1)'(DEPTH - MAX_REC);
  assign room = used <= ROOM_MAX;

  always @(posedge clk) if (push) begin
    mem[wp[AW-1:0]] <= din;
    wp <= wp + 1'b1;
  end

  reg [7:0] q;
  reg       qv = 1'b0;
  always @(posedge clk) begin
    if (!qv && rp != wp) begin q <= mem[rp[AW-1:0]]; rp <= rp + 1'b1; qv <= 1'b1; end
    else if (qv && log_accept) qv <= 1'b0;
  end
  assign log_byte = q;
  assign log_we   = qv;
endmodule
/* verilator lint_on PROCASSINIT */
`default_nettype wire
