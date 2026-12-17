// The core's CPU debug taps from the z486 hardware-debug port (hw_dbg_*).
// Pulses pass straight through; the register values come from a selector
// sweep (EFLAGS, 0x19 = {#PF error code, SP}, EFLAGS, CR2) held in shadows,
// so EFLAGS is at most two CPU clocks old and the others four.
module pc9821_cpu_dbg_adapter (
    input  wire        clk,
    input  wire        reset_n,

    output wire  [4:0] hw_dbg_sel,
    input  wire [31:0] hw_dbg_data,
    input  wire        hw_dbg_issue_valid,
    input  wire [31:0] hw_dbg_issue_eip,
    input  wire        hw_dbg_event_valid,
    input  wire  [7:0] hw_dbg_event_vector,
    input  wire        hw_dbg_exc_valid,
    input  wire  [7:0] hw_dbg_exc_vector,

    output wire        issue,
    output wire [31:0] issue_eip,
    output wire        page_fault,
    output wire        ud_gate,      // a vector-6 exception or INT 6
    output reg  [31:0] eflags,
    output reg  [15:0] sp,
    output reg   [2:0] pf_code,
    output reg  [31:0] pf_addr
);

localparam [4:0] SEL_EFLAGS = 5'h09;
localparam [4:0] SEL_PF_SP  = 5'h19;
localparam [4:0] SEL_CR2    = 5'h0F;

reg [1:0] slot;
assign hw_dbg_sel = slot[0] ? (slot[1] ? SEL_CR2 : SEL_PF_SP) : SEL_EFLAGS;

always @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
        slot    <= 2'd0;
        eflags  <= 32'h0000_0002;
        sp      <= 16'd0;
        pf_code <= 3'd0;
        pf_addr <= 32'd0;
    end else begin
        slot <= slot + 2'd1;
        case (hw_dbg_sel)
            SEL_EFLAGS: eflags <= hw_dbg_data;
            SEL_PF_SP:  {pf_code, sp} <= hw_dbg_data[18:0];
            default:    pf_addr <= hw_dbg_data;
        endcase
    end
end

assign issue      = hw_dbg_issue_valid;
assign issue_eip  = hw_dbg_issue_eip;
assign page_fault = hw_dbg_exc_valid && (hw_dbg_exc_vector == 8'd14);
assign ud_gate    = (hw_dbg_exc_valid && (hw_dbg_exc_vector == 8'd6)) ||
                    (hw_dbg_event_valid && (hw_dbg_event_vector == 8'd6));

endmodule
