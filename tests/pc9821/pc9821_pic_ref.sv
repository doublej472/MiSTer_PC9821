// Golden copy of pc9821_pic.sv at 6b457f7f for tb_pc9821_pic_equiv, with the later SFNM and ICW1 ISR changes mirrored.
// Per-line request withdraw (WD_*): docs/dev/interrupts.md.
`default_nettype none

module pc9821_pic_ref #(
    parameter BASE_VEC = 8'h08,
    parameter integer CASCADE_IRQ = -1,
    parameter [7:0] WD_MASK = 8'h00
) (
    input wire clk,
    input wire rst_n,

    input  wire       cs,
    input  wire       wr,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire       rd,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire       a0,
    input  wire [7:0] din,
    output wire [7:0] dout,

    input  wire [7:0] ir_in,
    output reg        int_out,
    output reg  [7:0] int_vec,
    output wire [2:0] int_irq,
    output reg  [2:0] int_acked_irq,
    output reg        int_acked_valid,
    input  wire       inta,

    output wire [7:0] dbg_imr,
    output wire [7:0] dbg_irr,
    output wire [7:0] dbg_isr
);

  reg [7:0] isr, imr;
  reg [7:0] icw2_vec;
  reg icw_active, icw4_needed, icw3_needed;
  reg icw4_sfnm;
  reg [1:0] icw_step;
  reg aeoi, read_irr;
  // Rotate on auto-EOI: ao486 rtl/soc/pic/pic.v (`ocw2 && io_writedata[6:0] == 0`); NP2kai has no AEOI.
  reg rotate_on_aeoi;
  reg smm;
  reg [2:0] pry;
  reg     [7:0] ir_latch;
  reg     [7:0] ir_prev;
  reg     [2:0] int_hold;

  // In-service priority block: QEMU hw/intc/i8259.c get_priority/`cur_priority`.
  // SFNM: the ITF programs ICW4 = 0x1D master / 0x09 slave (BANK4@0x4BB1-0x4BC3); changed after the copy: a slave in service blocks the levels ranked below it, not itself (MAME pic8259.cpp irq_timer_tick).
  wire sfnm_cascade = icw4_sfnm && (CASCADE_IRQ >= 0);
  // Special mask mode: QEMU hw/intc/i8259.c:87-88 (`mask &= ~imr`); NP2kai io/pic.c:163 drops the whole ISR; this core follows QEMU.
  wire    [7:0] isr_eff = smm ? (isr & ~imr) : isr;
  // Priority counts from the OCW2 pointer: QEMU hw/intc/i8259.c:80-105 (priority_add).
  wire    [3:0] pry_ext = {1'b0, pry};
  wire    [7:0] isr_rot = (isr_eff >> pry_ext) |
                          (isr_eff << (4'd8 - pry_ext));
  wire    [7:0] isr_block_rot = { |isr_rot[7:0], |isr_rot[6:0], |isr_rot[5:0], |isr_rot[4:0],
                                  |isr_rot[3:0], |isr_rot[2:0], |isr_rot[1:0], isr_rot[0] };
  wire    [7:0] isr_block_full = (isr_block_rot << pry_ext) |
                                 (isr_block_rot >> (4'd8 - pry_ext));
  wire          ir7_by_others  = |(isr_rot & ~(8'hFF << (3'd7 - pry)));
  wire    [7:0] isr_block = {sfnm_cascade ? ir7_by_others : isr_block_full[7], isr_block_full[6:0]};
  wire    [7:0] pending = ir_latch & ~imr & ~isr_block;
  reg     [2:0] highest;
  reg           highest_valid;
  integer       k;

  wire    [7:0] ir_set = ir_in & ~ir_prev;
  wire    [7:0] ir_clr = (inta && highest_valid) ? (8'h01 << highest) : 8'h00;
  wire    [7:0] ir_fall   = ~ir_in & ir_prev;
  wire    [7:0] ir_wd_eff = ir_fall & WD_MASK & imr;
  wire    [7:0] ir_clr_all = ir_clr | ir_wd_eff;
  assign int_irq = highest;

  // Scan from the priority pointer, wrapping: NP2kai io/pic.c:156-166 and :295-305.
  always @(*) begin
    highest = 3'd0;
    highest_valid = 1'b0;
    for (k = 7; k >= 0; k = k - 1) begin
      if (pending[(pry + k[2:0]) & 3'd7]) begin
        highest = (pry + k[2:0]) & 3'd7;
        highest_valid = 1'b1;
      end
    end
  end

  // OCW2 level: SL field, else first in-service level from pry (NP2kai io/pic.c:295-300); SL=0 with no ISR changes nothing.
  integer m;
  reg [2:0] ocw2_lvl;
  reg       ocw2_has;
  always @(*) begin
    ocw2_has = 1'b1;
    ocw2_lvl = din[2:0];
    if (!din[6]) begin
      ocw2_has = 1'b0;
      ocw2_lvl = pry;
      for (m = 0; m < 8; m = m + 1) begin
        if (!ocw2_has && isr[(pry + m[2:0]) & 3'd7]) begin
          ocw2_lvl = (pry + m[2:0]) & 3'd7;
          ocw2_has = 1'b1;
        end
      end
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      isr           <= 8'h00;
      imr           <= 8'hFF;
      icw2_vec      <= BASE_VEC;
      icw_active    <= 1'b0;
      icw_step      <= 2'd0;
      icw4_needed   <= 1'b0;
      icw3_needed   <= 1'b0;
      aeoi          <= 1'b0;
      rotate_on_aeoi <= 1'b0;
      icw4_sfnm     <= 1'b0;
      read_irr      <= 1'b1;
      smm           <= 1'b0;
      pry           <= 3'd0;
      ir_latch      <= 8'h00;
      ir_prev       <= 8'h00;
      int_out       <= 1'b0;
      int_hold      <= 3'd0;
      int_vec       <= 8'h00;
      int_acked_irq <= 3'd0;
      int_acked_valid <= 1'b0;
    end else begin
      ir_prev  <= ir_in;
      ir_latch <= (ir_latch & ~ir_clr_all) | ir_set;

      if (cs && wr) begin
        if (!a0) begin
          if (din[4]) begin
            icw_active  <= 1'b1;
            icw_step    <= 2'd0;
            icw4_needed <= din[0];
            icw3_needed <= ~din[1];
            // Changed after the copy: ICW1 clears the ISR (docs/probes/D3-XE10-PIR1.TXT:8 `isr=00`).
            isr         <= 8'h00;
            imr         <= 8'h00;
            ir_latch    <= 8'h00;
            read_irr    <= 1'b1;
            smm         <= 1'b0;
            pry         <= 3'd0;
            rotate_on_aeoi <= 1'b0;
          end else if (din[3]) begin
            // RIS selects the ISR only when RR is set as well (QEMU hw/intc/i8259.c and
            // MAME gate it; NP2kai does NOT - io/pic.c:315-318 `if (!(dat & PIC_OCW3_RR))`
            // keeps an RIS written without RR - a divergence tb_pc9821_pic_ref waives).
            if (din[1]) read_irr <= ~din[0];
            // ESMM (D6) gates the SMM write; with ESMM=0 SMM keeps its old value
            // (NP2kai io/pic.c:319-322, QEMU hw/intc/i8259.c:252-254).
            if (din[6]) smm <= din[5];
          end else if (!din[4]) begin
            // OCW2: NP2kai io/pic.c:291-306.
            if (ocw2_has) begin
              if (din[7]) pry <= (ocw2_lvl + 3'd1) & 3'd7;
              if (din[5]) isr[ocw2_lvl] <= 1'b0;
            end
            // Rotate-on-auto-EOI arming is independent of EOI (ao486).
            if (din[6:0] == 7'd0) rotate_on_aeoi <= din[7];
          end
        end else begin
          if (icw_active) begin
            case (icw_step)
              2'd0: begin
                icw2_vec <= din;
                // ICW2 ends the sequence when nothing else is outstanding, as QEMU does.
                if (!icw3_needed && !icw4_needed) icw_active <= 1'b0;
                else if (!icw3_needed) icw_step <= 2'd2;
                else icw_step <= 2'd1;
              end
              2'd1: begin
                if (icw4_needed) icw_step <= 2'd2;
                else icw_active <= 1'b0;
              end
              2'd2: begin
                if (icw4_needed) begin
                  aeoi      <= din[1];
                  icw4_sfnm <= din[4];
                end
                icw_active <= 1'b0;
              end
              default: ;
            endcase
          end else begin
            imr <= din;
          end
        end
      end

      if (inta && highest_valid) begin
        int_acked_irq <= highest;
        int_vec       <= (icw2_vec & 8'hF8) | {5'd0, highest};
        if (!aeoi) begin
          case (highest)
            3'd0: isr[0] <= 1'b1;
            3'd1: isr[1] <= 1'b1;
            3'd2: isr[2] <= 1'b1;
            3'd3: isr[3] <= 1'b1;
            3'd4: isr[4] <= 1'b1;
            3'd5: isr[5] <= 1'b1;
            3'd6: isr[6] <= 1'b1;
            3'd7: isr[7] <= 1'b1;
          endcase
        end
        // AEOI rotate advances from the acked level: QEMU pic_intack `priority_add = (irq + 1) & 7`; ao486 pic.v.
        if (aeoi && rotate_on_aeoi) pry <= (highest + 3'd1) & 3'd7;
      end

      if (inta) begin
        int_out   <= 1'b0;
        int_hold  <= 3'd4;
        int_acked_valid <= highest_valid;
        if (!highest_valid) int_vec <= icw2_vec | 8'h07;
      end else if (int_hold != 3'd0) begin
        int_hold <= int_hold - 3'd1;
        int_out  <= 1'b0;
      end else if (!icw_active && highest_valid) begin
        // The 8259A takes only bits 7:3 of ICW2 (NP2kai masks 0xf8, QEMU sets
        // irq_base = val & 0xf8); the low three bits come from the IRQ alone.
        int_vec <= (icw2_vec & 8'hF8) | {5'd0, highest};
        int_out <= 1'b1;
      end else begin
        int_out <= 1'b0;
        // Spurious vector icw2_vec | 7: the machine and QEMU both answer it.
        int_vec <= icw2_vec | 8'h07;
      end
    end
  end

  assign dout = a0 ? imr : (read_irr ? ir_latch : isr);

  assign dbg_imr = imr;
  assign dbg_irr = ir_latch;
  assign dbg_isr = isr;

endmodule

`default_nettype wire
