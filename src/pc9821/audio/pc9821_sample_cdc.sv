// A held word crossing that sends each new value once, req/ack toggle handshake.
`default_nettype none

module pc9821_sample_cdc #(
    parameter integer DATA_WIDTH = 40
) (
    input  wire                  clk_in,
    input  wire                  clk_out,
    input  wire [DATA_WIDTH-1:0] data_in,
    output wire [DATA_WIDTH-1:0] data_out
);
    /* verilator lint_off PROCASSINIT */
    reg [DATA_WIDTH-1:0] data_hold_clk_in = '0;
    reg                  req_clk_in       = 1'b0;
    reg [DATA_WIDTH-1:0] data_out_q       = '0;
    reg                  req_seen         = 1'b0;
    /* verilator lint_on PROCASSINIT */
    wire req_clk_out;
    wire ack_clk_in;

    synchronizer #(.DATA_WIDTH(1)) req_sync (
        .clk(clk_out),
        .in (req_clk_in),
        .out(req_clk_out)
    );

    synchronizer #(.DATA_WIDTH(1)) ack_sync (
        .clk(clk_in),
        .in (req_seen),
        .out(ack_clk_in)
    );

    always @(posedge clk_in)
        if ((req_clk_in == ack_clk_in) && (data_in != data_hold_clk_in)) begin
            data_hold_clk_in <= data_in;
            req_clk_in       <= ~req_clk_in;
        end

    always @(posedge clk_out) begin
        req_seen <= req_clk_out;
        if (req_clk_out != req_seen)
            data_out_q <= data_hold_clk_in;
    end

    assign data_out = data_out_q;
endmodule

`default_nettype wire
