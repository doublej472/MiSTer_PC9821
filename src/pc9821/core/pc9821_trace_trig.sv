// Second trace trigger: end of a GVRAM drawing burst, or a display/access page flip (0xA4/0xA6).
// Farland Story's page-to-page copy loop is at 1459:05C7.
`default_nettype none

module pc9821_trace_trig #(
    parameter [31:0] QUIET = 32'd50_000_000
) (
    input  wire clk,
    input  wire reset,
    input  wire grcg_store,
    input  wire pw_owned,
    input  wire display_page,
    input  wire access_page,
    output wire trig
);

reg [31:0] burst_quiet;
reg [31:0] flip_quiet;
reg        burst_active;
reg        disp_prev, acc_prev;
wire       burst_end = burst_active && (burst_quiet >= QUIET);
wire       store_evt = grcg_store || pw_owned;
wire       flip_evt  = (display_page != disp_prev) || (access_page != acc_prev);
wire       rate_ok   = (flip_quiet >= QUIET);
always @(posedge clk) begin
    if (reset) begin
        burst_quiet  <= 32'd0;
        flip_quiet   <= 32'd0;
        burst_active <= 1'b0;
        disp_prev    <= 1'b0;
        acc_prev     <= 1'b0;
    end else begin
        disp_prev <= display_page;
        acc_prev  <= access_page;
        // R3 set-wins: a store in a burst's ending cycle starts the next burst.
        burst_active <= store_evt || (burst_active && !burst_end);
        if (store_evt) burst_quiet <= 32'd0;
        else if (burst_quiet != QUIET) burst_quiet <= burst_quiet + 32'd1;
        if (flip_evt && rate_ok) flip_quiet <= 32'd0;
        else if (flip_quiet != QUIET) flip_quiet <= flip_quiet + 32'd1;
    end
end
wire flip_trig = flip_evt && rate_ok;
assign trig = burst_end | flip_trig;

endmodule

`default_nettype wire
