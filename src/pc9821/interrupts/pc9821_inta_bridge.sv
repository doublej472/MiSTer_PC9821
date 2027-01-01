// Two-cycle INTA handshake bridge between an 8259A interrupt controller and a CPU INTA bus.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-low `reset_n`. No parameters.
//    - Reset state: `state=S_IDLE`, `cpu_intr=0`, `pic_interrupt_done=0`, `cpu_inta_ready=0`,
//      `cpu_inta_din=32'h0`, `inta_responded=0`, `vec_load=0`, `vec_q=8'h0`.
// 2. Handshake:
//    - Interrupt request path: `pic_interrupt_do` is sampled every `posedge clk` into registered
//      `cpu_intr`.
//    - Two-cycle CPU INTA handshake (`cpu_inta` -> `cpu_inta_ready`, `cpu_inta_din`):
//      - `cpu_inta` is hold-tolerant: holding `cpu_inta` high across multiple cycles produces only
//        one acknowledge per assertion because `inta_responded` stays set through INTA2 completion
//        until `cpu_inta` drops low for at least 1 cycle between INTA1 and INTA2 (and after
//        INTA2's `cpu_inta_ready` pulse between consecutive interrupts).
//      - `cpu_inta_ready` is strictly a 1-cycle registered pulse per INTA cycle (never asserted in
//        two consecutive cycles; enforced by sim-only `$fatal`).
//    - PIC acknowledge path: `pic_interrupt_done` is a 1-cycle registered pulse emitted on INTA1
//      only; `pic_interrupt_vector` is latched after INTA1 into `vec_q` and held for INTA2 even
//      if `pic_interrupt_vector` subsequently changes.
// 3. Latency & Mode Asymmetry:
//    - `cpu_intr`: 1-cycle registered delay from `pic_interrupt_do`.
//    - Exact INTA1 / vector-capture pipeline:
//      - Cycle T (`S_IDLE` & rising `cpu_inta`): registers `pic_interrupt_done <= 1`,
//        `cpu_inta_ready <= 1`, `cpu_inta_din <= 32'h0` (dummy INTA1 word), `state <= S_INTA1`.
//      - Cycle T+1 (`S_INTA1`): downstream PIC samples `pic_interrupt_done == 1` and registers its
//        acknowledged vector; bridge clears `pic_interrupt_done`/`cpu_inta_ready`, sets
//        `vec_load <= 1`, `state <= S_INTA2`.
//      - Cycle T+2 (`vec_load == 1` in `S_INTA2`): bridge captures `vec_q <= pic_interrupt_vector`
//        (1 cycle after the PIC sampled `pic_interrupt_done`).
//    - INTA2 (`S_INTA2` & fresh `cpu_inta`): advances `S_INTA2 -> S_ACK -> S_XFER -> S_IDLE`,
//      driving `cpu_inta_din <= {24'h0, vec_q}` and a 1-cycle `cpu_inta_ready` pulse 2 cycles
//      after INTA2 is accepted.
// 4. Packing & Valid Ranges:
//    - `pic_interrupt_vector[7:0]`: 8-bit interrupt vector number (`0x00..0xFF`).
//    - `cpu_inta_din[31:0]`: `32'h0000_0000` on INTA1, `{24'h0, vec_q}` on INTA2 (valid only on
//      cycles with `cpu_inta_ready == 1`; holds its previous value otherwise).
`timescale 1ns / 1ps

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
        // The 8259A sets ISR on the first INTA and drives the vector on the second (Intel 8259A data sheet). MAME
        // (pic8259.cpp:98-115) and NP2kai (io/pic.c:199-208) do both in one acknowledge.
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

      // Keep inta_responded set-dominant through INTA2's S_ACK/S_XFER pipeline so a low dip
      // before completion cannot re-arm INTA1 on the S_XFER ready cycle or while cpu_inta holds.
      inta_responded <= (state == S_ACK) || (state == S_XFER) ||
                        (cpu_inta && (inta_responded | inta_arm));
    end
  end

  // synthesis translate_off
  reg inta_arm_q;
  reg ready_q;
  always @(posedge clk) begin
    if (!reset_n) begin
      inta_arm_q <= 1'b0;
      ready_q    <= 1'b0;
    end else begin
      if (inta_arm_q && cpu_inta && !inta_responded)
        $fatal(1, "pc9821_inta_bridge: the taken flag cleared while inta is still asserted - a held strobe would be answered twice (R5/R6)");
      if (ready_q && cpu_inta_ready)
        $fatal(1, "pc9821_inta_bridge: cpu_inta_ready in two consecutive cycles - one INTA strobe answered twice (R8)");
      if (vec_load && state != S_INTA2)
        $fatal(1, "pc9821_inta_bridge: the vector latch outside the first INTA's follow-on - the second INTA would hand a vector the first did not acknowledge (R8)");
      inta_arm_q <= inta_arm;
      ready_q    <= cpu_inta_ready;
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
