
`default_nettype none

module pc9821_dbg_record (
    input  wire       clk_sys,
    input  wire       reset,
    input  wire       dbg_uart_accept,
    input  wire       wdg_start,
    input  wire [7:0] wdg_path,
    input  wire [7:0] wdg_char,
    input  wire [7:0] prf_char,
    input  wire [7:0] gfx_char,
    output reg  [7:0] dbg_byte,
    output reg        dbg_we,
    output reg [ 8:0] wdg_idx,
    output reg  [8:0] prf_idx,
    output reg  [6:0] gfx_idx,
    output wire       report_active
);

localparam [15:0] WDG_TRIG_IDX = 16'd349;
localparam [15:0] WDG_MSG_LAST = 16'd350;

reg        wdg_active;
reg        prf_active;
reg        gfx_active;

assign report_active = wdg_active || prf_active || gfx_active;

always @(*) begin
    if (wdg_active) begin
        dbg_byte = (wdg_idx == WDG_TRIG_IDX) ? wdg_path : wdg_char;
        dbg_we   = 1'b1;
    end else if (prf_active) begin
        dbg_byte = prf_char;
        dbg_we   = 1'b1;
    end else if (gfx_active) begin
        dbg_byte = gfx_char;
        dbg_we   = 1'b1;
    end else begin
        dbg_byte = 8'd0;
        dbg_we   = 1'b0;
    end
end

always @(posedge clk_sys) begin
    if (reset) begin
        wdg_active <= 1'b0; wdg_idx <= 9'd0;
        prf_active <= 1'b0; prf_idx <= 9'd0;
        gfx_active <= 1'b0; gfx_idx <= 7'd0;
    end else begin
        if (wdg_active) begin
            if (dbg_uart_accept) begin
                if (wdg_idx == WDG_MSG_LAST) begin
                    wdg_active <= 1'b0;
                    prf_active <= 1'b1;
                    prf_idx <= 9'd0;
                end else begin
                    wdg_idx <= wdg_idx + 9'd1;
                end
            end
        end else if (prf_active) begin
            if (dbg_uart_accept) begin
                if (prf_idx == 9'd255) begin
                    prf_active <= 1'b0;
                    gfx_active <= 1'b1;
                    gfx_idx <= 7'd0;
                end else begin
                    prf_idx <= prf_idx + 9'd1;
                end
            end
        end else if (gfx_active) begin
            if (dbg_uart_accept) begin
                if (gfx_idx == 7'd99) gfx_active <= 1'b0;
                else gfx_idx <= gfx_idx + 7'd1;
            end
        end else if (wdg_start) begin
            wdg_active <= 1'b1;
            wdg_idx <= 9'd0;
        end
    end
end

endmodule

`default_nettype wire
