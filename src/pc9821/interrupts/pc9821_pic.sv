// 8259A. Per-line request withdraw (WD_*): docs/dev/interrupts.md.

`default_nettype none

module pc9821_pic #(
    parameter BASE_VEC = 8'h08,
    parameter integer CASCADE_IRQ = -1,
    parameter [7:0] WD_MASK = 8'h00,
    parameter [7:0] WD_UNMASKED = 8'h00,
    parameter [7:0] WD_FILTER = 8'h00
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
    output wire       int_hi7,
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
  reg     [7:0] ir_prev2;
  reg     [2:0] int_hold;

  // SFNM: the ITF programs the master ICW4 = 0x1D and the slave 0x09 (BANK4@0x4BB1-0x4BC3);
  // QEMU exempts the cascade input from the priority block (`mask &= ~(1 << 7)`).
  wire sfnm_cascade = icw4_sfnm && (CASCADE_IRQ >= 0);
  // Special mask mode: QEMU hw/intc/i8259.c:87-88 (`mask = isr; if (special_mask) mask &= ~imr;`);
  // NP2kai io/pic.c:163 drops the whole ISR instead.
  wire    [7:0] isr_eff = smm ? (isr & ~imr) : isr;
  wire    [7:0] isr_blk_src = sfnm_cascade ? (isr_eff & 8'h7F) : isr_eff;
  // Priority counts from the OCW2 pointer: QEMU hw/intc/i8259.c:80-105 (priority_add).
  wire    [7:0] isr_ge    = isr_blk_src & (8'hFF << pry);
  wire          isr_any_ge = |isr_ge;
  reg     [7:0] isr_block;
  always @(*) begin : blk
    integer p;
    reg pre_ge, pre_all;
    pre_ge = 1'b0; pre_all = 1'b0;
    for (p = 0; p < 8; p = p + 1) begin
      pre_ge  = pre_ge  | isr_ge[p];
      pre_all = pre_all | isr_blk_src[p];
      isr_block[p] = (p[2:0] >= pry) ? pre_ge : (isr_any_ge | pre_all);
    end
  end
  wire    [7:0] pending = ir_latch & ~imr & ~isr_block;
  reg     [2:0] highest;
  reg           highest_valid;
  reg     [7:0] highest_oh;

  wire    [7:0] ir_set = ir_in & ~ir_prev;
  wire    [7:0] ir_clr = inta ? highest_oh : 8'h00;
  wire    [7:0] ir_fall   = ~ir_in & ir_prev;
  // NP2kai has no withdraw on a second event while pending: io/pic.c:238 `pi[0].irr |= bit;` (master), :262 `pi[1].irr |= bit;` (slave).
  wire    [7:0] ir_fall_held = ~ir_in & ~ir_prev & ir_prev2;
  wire    [7:0] ir_wd_fall   = (ir_fall & ~WD_FILTER) | (ir_fall_held & WD_FILTER);
  wire    [7:0] ir_wd_eff = ir_wd_fall & ((WD_MASK & imr) | WD_UNMASKED);
  wire    [7:0] ir_clr_all = ir_clr | ir_wd_eff;
  assign int_irq = highest;
  assign int_hi7 = highest_oh[7];

  // Scan from the priority pointer, wrapping: NP2kai io/pic.c:156-166, :295-305.
  function automatic [3:0] low_enc(input [7:0] x);
    begin
      low_enc = x[0] ? 4'b1000 : x[1] ? 4'b1001 : x[2] ? 4'b1010 : x[3] ? 4'b1011 :
                x[4] ? 4'b1100 : x[5] ? 4'b1101 : x[6] ? 4'b1110 : x[7] ? 4'b1111 : 4'b0000;
    end
  endfunction
  function automatic [3:0] first_from(input [7:0] x, input [2:0] from);
    reg [3:0] e_ge;
    begin
      e_ge = low_enc(x & (8'hFF << from));
      first_from = e_ge[3] ? e_ge : low_enc(x);
    end
  endfunction
  wire    [7:0] pend_ge     = pending & (8'hFF << pry);
  wire    [7:0] pend_ge_oh  = pend_ge & (~pend_ge + 8'd1);
  wire    [7:0] pend_all_oh = pending & (~pending + 8'd1);
  always @(*) begin
    highest_oh    = (|pend_ge) ? pend_ge_oh : pend_all_oh;
    highest_valid = |pending;
    highest       = {|highest_oh[7:4], highest_oh[7] | highest_oh[6] | highest_oh[3] | highest_oh[2],
                     highest_oh[7] | highest_oh[5] | highest_oh[3] | highest_oh[1]};
  end

  // OCW2 level: NP2kai io/pic.c:295-300 (SL=0 with no ISR bit changes nothing).
  wire [3:0] isr_first = first_from(isr, pry);
  reg [2:0] ocw2_lvl;
  reg       ocw2_has;
  always @(*) begin
    ocw2_has = 1'b1;
    ocw2_lvl = din[2:0];
    if (!din[6]) begin
      ocw2_has = isr_first[3];
      ocw2_lvl = isr_first[3] ? isr_first[2:0] : pry;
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
      ir_prev2      <= 8'h00;
      int_out       <= 1'b0;
      int_hold      <= 3'd0;
      int_vec       <= 8'h00;
      int_acked_irq <= 3'd0;
      int_acked_valid <= 1'b0;
    end else begin
      ir_prev  <= ir_in;
      ir_prev2 <= ir_prev;
      ir_latch <= (ir_latch & ~ir_clr_all) | ir_set;

      if (cs && wr) begin
        if (!a0) begin
          if (din[4]) begin
            icw_active  <= 1'b1;
            icw_step    <= 2'd0;
            icw4_needed <= din[0];
            icw3_needed <= ~din[1];
            // ICW1 keeps the ISR: NP2kai io/pic.c:326-337 (the clear is under `#if 0`);
            // QEMU pic_reset_common clears it.
            imr         <= 8'h00;
            ir_latch    <= 8'h00;
            read_irr    <= 1'b1;
            smm         <= 1'b0;
            pry         <= 3'd0;
            rotate_on_aeoi <= 1'b0;
            // IC4=0 zeroes the ICW4 functions: 8259A datasheet, ICW1 sequence item f;
            // QEMU hw/intc/i8259_common.c:48,50.
            if (!din[0]) begin
              aeoi      <= 1'b0;
              icw4_sfnm <= 1'b0;
            end
          end else if (din[3]) begin
            // RIS needs RR: QEMU hw/intc/i8259.c, MAME; NP2kai io/pic.c:315-318 does not
            // (a divergence tb_pc9821_pic_ref waives).
            if (din[1]) read_irr <= ~din[0];
            // ESMM gates SMM: NP2kai io/pic.c:319-322, QEMU hw/intc/i8259.c:252-254.
            if (din[6]) smm <= din[5];
          end else if (!din[4]) begin
            // OCW2 (EOI, rotate): NP2kai io/pic.c:291-306. 80h (R=1, SL=0, EOI=0) leaves the pointer
            // with a level in service: the Xe10, docs/probes/XAUTO-XE10-PICROT.TXT rows RB.
            if (ocw2_has) begin
              if (din[7] && din[6:5] != 2'b00) pry <= (ocw2_lvl + 3'd1) & 3'd7;
              if (din[5]) isr[ocw2_lvl] <= 1'b0;
            end
            // Rotate-in-AEOI set/clear decodes R, SL, EOI only (8259A data sheet OCW2 table; QEMU
            // hw/intc/i8259.c `cmd = val >> 5`; MAME pic8259.cpp `switch (data & 0xe0)`).
            if (din[6:5] == 2'b00) rotate_on_aeoi <= din[7];
          end
        end else begin
          if (icw_active) begin
            case (icw_step)
              2'd0: begin
                icw2_vec <= din;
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
          for (int k = 0; k < 8; k = k + 1)
            if (highest_oh[k]) isr[k] <= 1'b1;
        end
        // AEOI rotate: ao486 pic.v; QEMU pic_intack `priority_add = (irq + 1) & 7`.
        if (aeoi && rotate_on_aeoi) pry <= (highest + 3'd1) & 3'd7;
      end

      if (inta) begin
        int_out   <= 1'b0;
        int_hold  <= 3'd4;
        int_acked_valid <= highest_valid;
        // Spurious vector icw2 | 7: 8259 convention, the machine and QEMU.
        if (!highest_valid) int_vec <= icw2_vec | 8'h07;
      end else if (int_hold != 3'd0) begin
        int_hold <= int_hold - 3'd1;
        int_out  <= 1'b0;
      end else if (!icw_active && highest_valid) begin
        // The 8259A takes ICW2 bits 7:3 only: NP2kai masks 0xf8, QEMU `irq_base = val & 0xf8`.
        int_vec <= (icw2_vec & 8'hF8) | {5'd0, highest};
        int_out <= 1'b1;
      end else begin
        int_out <= 1'b0;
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
