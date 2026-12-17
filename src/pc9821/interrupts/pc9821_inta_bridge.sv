// PIC INTA bridge: PC-9821 PIC handshake to z486 INTA bus cycles.
`timescale 1ns/1ns

`default_nettype none

module pc9821_inta_bridge (
    input              clk,
    input              reset_n,

    input              pic_interrupt_do,
    input       [7:0]  pic_interrupt_vector,
    output reg         pic_interrupt_done,

    output reg         cpu_intr,
    input              cpu_inta,
    output reg [31:0]  cpu_inta_din,
    output reg         cpu_inta_ready
);

localparam S_IDLE  = 3'd0;
localparam S_INTA1 = 3'd1;
localparam S_INTA2 = 3'd2;
localparam S_ACK   = 3'd3;
localparam S_XFER  = 3'd4;

reg [2:0] state;
reg inta_responded;
reg       vec_load;
reg [7:0] vec_q;

wire inta_gate    = (state == S_IDLE) || (state == S_INTA2);
wire inta_present = cpu_inta && inta_gate;
wire inta_arm     = inta_present && !inta_responded;

always @(posedge clk) begin
    if (!reset_n) begin
        state <= S_IDLE;
        cpu_intr <= 1'b0;
        pic_interrupt_done <= 1'b0;
        cpu_inta_ready <= 1'b0;
        cpu_inta_din <= 32'h0;
        inta_responded <= 1'b0;
        vec_load <= 1'b0;
        vec_q <= 8'h0;
    end else begin
        pic_interrupt_done <= 1'b0;
        cpu_inta_ready <= 1'b0;
        vec_load <= 1'b0;
        if (vec_load) vec_q <= pic_interrupt_vector;

        cpu_intr <= pic_interrupt_do;

        case (state)
            // 8086 mode: the 8259A sets ISR and resets IRR on the first INTA and drives the
            // vector on the second (Intel 8259A data sheet, interrupt sequence). MAME
            // pic8259.cpp:98-115 (`m_irr &= ~mask;`, `return m_current_level + m_base;`) and
            // NP2kai io/pic.c:199-208 (`p->pi[0].isr |= bit;`) do both in one acknowledge.
            S_IDLE: begin
                if (inta_arm) begin
                    pic_interrupt_done <= 1'b1;
                    cpu_inta_din <= 32'h0;
                    cpu_inta_ready <= 1'b1;
                    state <= S_INTA1;
                end
            end

            S_INTA1: begin
                vec_load <= 1'b1;
                state <= S_INTA2;
            end

            S_INTA2: begin
                if (inta_arm) state <= S_ACK;
            end

            S_ACK: begin
                state <= S_XFER;
            end

            S_XFER: begin
                cpu_inta_din <= {24'h0, vec_q};
                cpu_inta_ready <= 1'b1;
                state <= S_IDLE;
            end

            default: state <= S_IDLE;
        endcase

        inta_responded <= cpu_inta && (inta_responded | inta_arm);
    end
end

`ifdef VERILATOR
  reg inta_arm_q;
  reg ready_q;
  always @(posedge clk) begin
    if (!reset_n) begin
      inta_arm_q <= 1'b0;
      ready_q    <= 1'b0;
    end else begin
      if (inta_arm_q && cpu_inta && !inta_responded)
        $error("pc9821_inta_bridge: the taken flag cleared while inta is still asserted - a held strobe would be answered twice (R5/R6)");
      if (ready_q && cpu_inta_ready)
        $error("pc9821_inta_bridge: cpu_inta_ready in two consecutive cycles - one INTA strobe answered twice (R8)");
      if (vec_load && state != S_INTA2)
        $error("pc9821_inta_bridge: the vector latch outside the first INTA's follow-on - the second INTA would hand a vector the first did not acknowledge (R8)");
      inta_arm_q <= inta_arm;
      ready_q    <= cpu_inta_ready;
    end
  end
`endif

endmodule

`default_nettype wire
