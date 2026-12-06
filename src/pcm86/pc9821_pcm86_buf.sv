`default_nettype none

module pc9821_pcm86_buf (
    input  wire        clk,
    input  wire        reset,

    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [31:0] buf_base,
    /* verilator lint_on UNUSEDSIGNAL */

    input  wire        wr_en,
    input  wire [14:0] wr_addr,
    input  wire  [7:0] wr_data,
    output wire        wr_wait,

    input  wire        rd_req,
    input  wire [14:0] rd_addr,
    output reg   [7:0] rd_data,
    output reg         rd_valid,

    output reg         sdram_valid,
    input  wire        sdram_ready,
    output reg         sdram_write,
    output reg  [31:0] sdram_addr,
    output reg  [31:0] sdram_din,
    input  wire [31:0] sdram_dout,
    input  wire        sdram_resp_valid,
    output reg   [3:0] sdram_be,
    output wire  [7:0] sdram_burstcount
);

    assign sdram_burstcount = 8'd1;

    localparam integer FW = 4;

    reg  [22:0] fifo [0:FW-1];
    reg  [1:0]  fhead;
    reg  [2:0]  wcnt;

    wire        fifo_full  = (wcnt == 3'(FW));
    wire [22:0] fifo_head  = fifo[fhead];
    wire        fifo_empty = (wcnt == 3'd0);
    wire [1:0]  fifo_tail  = fhead + wcnt[1:0];

    wire        fifo_push = wr_en && !fifo_full;
    wire        fifo_pop  = (bstate == B_WR) && sdram_ready;
    wire [2:0]  wcnt_next = wcnt + (fifo_push ? 3'd1 : 3'd0) - (fifo_pop ? 3'd1 : 3'd0);
    assign      wr_wait = fifo_full;

    localparam [1:0] B_IDLE  = 2'd0,
                     B_WR    = 2'd1,
                     B_RD    = 2'd2,
                     B_RWAIT = 2'd3;

    reg  [1:0]  bstate;
    reg         rd_pending;
    reg  [14:0] rd_lat;

    wire [1:0] rd_lane = rd_lat[1:0];

    always @(posedge clk) begin
        if (reset) begin
            wcnt        <= 3'd0;
            bstate      <= B_IDLE;
            rd_pending  <= 1'b0;
            rd_lat      <= 15'd0;
            fhead       <= 2'd0;
            rd_data     <= 8'd0;
            rd_valid    <= 1'b0;
            sdram_valid <= 1'b0;
            sdram_write <= 1'b0;
            sdram_addr  <= 32'd0;
            sdram_din   <= 32'd0;
            sdram_be    <= 4'd0;
        end else begin
            rd_valid <= 1'b0;

            if (fifo_push) begin
                fifo[fifo_tail] <= {wr_addr, wr_data};
            end
            wcnt <= wcnt_next;

            if (rd_req && !rd_pending) begin
                rd_lat     <= rd_addr;
                rd_pending <= 1'b1;
            end

            case (bstate)
                B_IDLE: begin
                    sdram_valid <= 1'b0;
                    if (!fifo_empty) begin
                        sdram_valid <= 1'b1;
                        sdram_write <= 1'b1;
                        sdram_addr  <= {buf_base[31:15], fifo_head[22:8]};
                        sdram_din   <= {4{fifo_head[7:0]}};
                        sdram_be    <= 4'b0001 << fifo_head[9:8];
                        bstate      <= B_WR;
                    end else if (rd_pending) begin
                        sdram_valid <= 1'b1;
                        sdram_write <= 1'b0;
                        sdram_addr  <= {buf_base[31:15], rd_lat};
                        sdram_be    <= 4'b1111;
                        bstate      <= B_RD;
                    end
                end

                B_WR: begin
                    if (sdram_ready) begin
                        sdram_valid <= 1'b0;
                        fhead  <= fhead + 2'd1;
                        bstate <= B_IDLE;
                    end
                end

                B_RD: begin
                    if (sdram_ready) begin
                        sdram_valid <= 1'b0;
                        bstate      <= B_RWAIT;
                    end
                end

                B_RWAIT: begin
                    if (sdram_resp_valid) begin
                        rd_data    <= sdram_dout[{rd_lane, 3'b000} +: 8];
                        rd_valid   <= 1'b1;
                        rd_pending <= 1'b0;
                        bstate     <= B_IDLE;
                    end
                end

                default: bstate <= B_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
