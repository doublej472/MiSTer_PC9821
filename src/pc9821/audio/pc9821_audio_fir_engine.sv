`default_nettype none

module pc9821_audio_fir_engine #(
    parameter integer TAPS    = 19,
    parameter integer STRIDE  = 1,
    parameter integer RAM_AW  = 5,
    parameter integer CMIRROR = 9,
    parameter integer COEF_AW = 4,
    parameter integer SHIFT   = 17,
    parameter integer DW      = 20,
    parameter integer OW      = 20,
    parameter integer HOLD_OUT = 1,
    parameter integer SAT      = 1,
    parameter integer MIRROR   = 1,
    parameter integer SERIAL   = 0     // 1: one multiplier, the left run then the right (HOLD_OUT 1)
)(
    input  wire                    clk,

    input  wire                    wr_en,
    input  wire [RAM_AW-1:0]       wr_addr,
    input  wire signed [DW-1:0]    wr_l,
    input  wire signed [DW-1:0]    wr_r,

    input  wire                    start,
    input  wire [RAM_AW-1:0]       start_addr,
    input  wire [2:0]              phase,

    output wire [COEF_AW-1:0]      coef_addr,
    input  wire signed [17:0]      coef_data,

    output reg                     busy,
    output reg                     done,
    output wire signed [OW-1:0]    out_l,
    output wire signed [OW-1:0]    out_r
);

    (* ramstyle = "M10K" *) reg [2*DW-1:0] ram [0:(1<<RAM_AW)-1];

    integer i;
    initial begin
        for (i = 0; i < (1<<RAM_AW); i = i + 1) begin
            ram[i] = '0;
        end
    end

    /* verilator lint_off PROCASSINIT */
    reg [RAM_AW-1:0] base = 0;
    reg [1:0]        st   = 0;
    reg [7:0]        cyc  = 0;
    reg [2:0]        ph   = 0;

    reg              ch        = 0;
    reg              pend      = 0;
    reg [RAM_AW-1:0] pend_addr = 0;
    reg [2:0]        pend_ph   = 0;
    /* verilator lint_on PROCASSINIT */

    wire [RAM_AW-1:0] tap_addr = base - (cyc[RAM_AW-1:0] - 1'b1);

    localparam [11:0] STRIDE_W = 12'(STRIDE);
    localparam [11:0] MID_W    = 12'(CMIRROR);
    wire [11:0] kk   = {4'b0, cyc} - 12'd1;
    wire [11:0] idx  = (STRIDE_W * kk) + {9'b0, ph};
    /* verilator lint_off UNUSEDSIGNAL */
    wire [11:0] midx = (MIRROR != 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;
    /* verilator lint_on UNUSEDSIGNAL */
    assign coef_addr = midx[COEF_AW-1:0];

    reg signed [DW-1:0] q_l, q_r;
    localparam integer ACCW = DW + 18;

    generate if (SERIAL != 0 && HOLD_OUT == 0) begin : g_serial_hold
        pc9821_audio_fir_engine_serial_needs_hold_out serial_hold ();
    end endgenerate
    generate if (MIRROR == 0 && (STRIDE * (TAPS - 1) + (STRIDE - 1)) > CMIRROR) begin : g_no_mirror
        pc9821_audio_fir_engine_mirror0_needs_every_tap_below_cmirror no_mirror ();
    end endgenerate
`ifdef VERILATOR
    always @(posedge clk)
        if (MIRROR == 0 && start && ({29'd0, phase} >= STRIDE))
            $fatal(1, "pc9821_audio_fir_engine: MIRROR=0 run started at phase %0d, STRIDE %0d", phase, STRIDE);
`endif
    reg signed [ACCW-1:0] acc_l, acc_r;

    localparam integer OSB = SHIFT + OW - 1;
    localparam integer OVW = ACCW - 1 - OSB;
    localparam signed [OW-1:0] RAIL_HI = {1'b0, {(OW-1){1'b1}}};
    localparam signed [OW-1:0] RAIL_LO = {1'b1, {(OW-1){1'b0}}};
    localparam [ACCW-1:0] ROUND = ACCW'(1) << (SHIFT - 1);
    /* verilator lint_off UNUSEDSIGNAL */  // read only where SAT is set
    wire ovf_l = (acc_l[ACCW-1:OSB+1] != {OVW{acc_l[OSB]}});
    wire ovf_r = (acc_r[ACCW-1:OSB+1] != {OVW{acc_r[OSB]}});
    /* verilator lint_on UNUSEDSIGNAL */
    wire signed [OW-1:0] y_l = (SAT != 0 && ovf_l) ? (acc_l[ACCW-1] ? RAIL_LO : RAIL_HI) : acc_l[OSB -: OW];
    wire signed [OW-1:0] y_r = (SAT != 0 && ovf_r) ? (acc_r[ACCW-1] ? RAIL_LO : RAIL_HI) : acc_r[OSB -: OW];

    // synthesis translate_off
    // Every partial sum within ACCW, and (SAT 0) every output word within OW: each instance's
    // coefficients and accepted input range keep them there (tools/formal/check_fir_acc_bound.py).
    localparam longint ACC_LIM = 64'sd1 <<< (ACCW - 1);
    wire signed [63:0] acc_nl = (acc_ld ? $signed(64'(ROUND)) : 64'(acc_l)) + 64'(pm_l);
    wire signed [63:0] acc_nr = (acc_ld ? $signed(64'(ROUND)) : 64'(acc_r)) + 64'(pm_r);
    always @(posedge clk) begin
        if (acc_go && (acc_nl >= ACC_LIM || acc_nl < -ACC_LIM || acc_nr >= ACC_LIM || acc_nr < -ACC_LIM))
            $fatal(1, "pc9821_audio_fir_engine: accumulator %0d/%0d past %0d bits", acc_nl, acc_nr, ACCW);
        if (SAT == 0 && st == 2'd1 && cyc == 8'(TAPS + 3) && (ovf_l || (SERIAL == 0 && ovf_r)))
            $fatal(1, "pc9821_audio_fir_engine: output word past %0d bits", OW);
    end
    // synthesis translate_on

    reg signed [OW-1:0] out_l_q, out_r_q;
    assign out_l = (HOLD_OUT != 0) ? out_l_q : y_l;
    assign out_r = (HOLD_OUT != 0) ? out_r_q : y_r;

    wire signed [DW-1:0]  q_m  = (SERIAL != 0 && ch) ? q_r : q_l;
    wire signed [DW+17:0] pm_l = q_m * coef_data;
    wire signed [DW+17:0] pm_r = q_r * coef_data;

    wire acc_go = (st == 2'd1) && (cyc >= 8'd2) && (cyc <= 8'(TAPS + 1));
    wire acc_ld = (cyc == 8'd2);
    always @(posedge clk)
        if (acc_go) begin
            acc_l <= (acc_ld ? ROUND : acc_l) + ACCW'(pm_l);
            acc_r <= (acc_ld ? ROUND : acc_r) + ACCW'(pm_r);
        end

    always @(posedge clk) begin
        done <= 1'b0;

        if (wr_en)
            ram[wr_addr] <= {wr_r, wr_l};

        {q_r, q_l} <= ram[tap_addr];

        case (st)
            2'd0: begin
                      if (pend) begin
                          base  <= pend_addr;
                          ph    <= pend_ph;
                          cyc   <= 8'd1;
                          st    <= 2'd1;
                          busy  <= 1'b1;
                          pend  <= 1'b0;
                      end
                      if (start) begin
                          pend      <= 1'b1;
                          pend_addr <= start_addr;
                          pend_ph   <= phase;
                      end
                  end
            2'd1: begin
                      if (start) begin
                          pend      <= 1'b1;
                          pend_addr <= start_addr;
                          pend_ph   <= phase;
                      end
                      if (cyc == 8'(TAPS + 3) && SERIAL != 0 && !ch) begin
                          out_l_q <= y_l;
                          ch      <= 1'b1;
                          cyc     <= 8'd1;
                      end
                      else if (cyc == 8'(TAPS + 3)) begin
                          if (SERIAL != 0) begin
                              out_r_q <= y_l;
                              ch      <= 1'b0;
                          end
                          else if (HOLD_OUT != 0) begin
                              out_l_q <= y_l;
                              out_r_q <= y_r;
                          end
                          done  <= 1'b1;
                          busy  <= 1'b0;
                          st    <= 2'd0;
                      end
                      else cyc <= cyc + 8'd1;
                  end
            default: st <= 2'd0;
        endcase
    end

endmodule

`default_nettype wire
