// The 8259A. WD_* select the lines that withdraw a request (docs/dev/interrupts.md).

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
    input  wire       rd,
    input  wire       a0,
    input  wire [7:0] din,
    output wire [7:0] dout,

    input  wire [7:0] ir_in,
    output reg        int_out,
    output reg  [7:0] int_vec,
    output wire [2:0] int_irq,
    output wire       int_hi7,
    output wire       int_any,
    input  wire       late7_ok,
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
  // OCW3 P: the next command-port read is an acknowledge (8259A data sheet, the poll command).
  reg poll;
  // ICW1 LTIM: the IRR follows the input level (docs/probes/D3-XE10-PIR5.TXT:8 `ROW LT  tr=01 ... n0=40 ... storm=01`).
  reg ltim;
  // Rotate on auto-EOI: ao486 rtl/soc/pic/pic.v (`ocw2 && io_writedata[6:0] == 0`); NP2kai has no AEOI.
  reg rotate_on_aeoi;
  reg smm;
  reg [2:0] pry;
  reg     [7:0] ir_latch;
  reg     [7:0] ir_prev;
  reg     [7:0] ir_prev2;
  reg     [2:0] int_hold;

  // The ITF programs ICW4 = 0x1D, 0x09 (BANK4@0x4BB1-0x4BC3). Under SFNM a slave in service does not block itself, only
  // the levels ranked below it (MAME pic8259.cpp irq_timer_tick; NP2kai io/pic.c:169-173).
  wire sfnm_cascade = icw4_sfnm && (CASCADE_IRQ >= 0);
  // QEMU hw/intc/i8259.c:87-88; NP2kai io/pic.c:163 drops the whole ISR.
  wire    [7:0] isr_eff = smm ? (isr & ~imr) : isr;
  // QEMU hw/intc/i8259.c:80-105
  wire    [7:0] isr_ge    = isr_eff & (8'hFF << pry);
  wire          isr_any_ge = |isr_ge;
  reg     [7:0] isr_block;
  always @(*) begin : blk
    integer p;
    reg pre_ge, pre_all;
    pre_ge = 1'b0; pre_all = 1'b0;
    for (p = 0; p < 8; p = p + 1) begin
      pre_ge  = pre_ge  | isr_ge[p];
      pre_all = pre_all | isr_eff[p];
      isr_block[p] = (p[2:0] >= pry) ? pre_ge : (isr_any_ge | pre_all);
    end
    if (sfnm_cascade) isr_block[7] = |isr_ge[6:0];
  end
  wire    [7:0] pending = ir_latch & ~imr & ~isr_block;
  reg     [2:0] highest;
  reg           highest_valid;
  reg     [7:0] highest_oh;

  // The poll read is answered as an INTA: 80 | level, and 07 with nothing pending
  // (docs/probes/D3-XE10-PICP.TXT:11 `ROW PL2 tr=01 irr0=05 b=800401010782 irr=00 isr=00`; :8 `b=0785`).
  wire          poll_rd = poll && cs && rd && !a0;
  wire          ack_ev  = inta || poll_rd;
  wire    [7:0] ir_set = ltim ? ir_in : (ir_in & ~ir_prev);
  wire    [7:0] ir_clr = ack_ev ? highest_oh : 8'h00;
  wire    [7:0] ir_fall   = ~ir_in & ir_prev;
  // NP2kai has no withdraw: io/pic.c:238 `pi[0].irr |= bit;`, :262 `pi[1].irr |= bit;`.
  wire    [7:0] ir_fall_held = ~ir_in & ~ir_prev & ir_prev2;
  wire    [7:0] ir_wd_fall   = (ir_fall & ~WD_FILTER) | (ir_fall_held & WD_FILTER);
  wire    [7:0] ir_wd_eff = ir_wd_fall & ((WD_MASK & imr) | WD_UNMASKED);
  wire    [7:0] ir_clr_all = ir_clr | ir_wd_eff;
  assign int_irq = highest;

  // An INTA just after a withdraw gets the withdrawn request's vector (docs/probes/KIT13-XE10-IRACE1.TXT:27 `late=61`);
  // IR7, the slave's, only while the slave still has one (late7_ok).
  reg     [7:0] late_oh;
  reg     [5:0] late_n;
  wire          late_v    = (|late_oh[6:0]) || (late_oh[7] && late7_ok);
  wire          take_late = !highest_valid && late_v;
  wire    [7:0] ack_oh    = take_late ? late_oh : highest_oh;
  wire          ack_valid = highest_valid || late_v;
  wire    [2:0] ack_irq   = take_late ? {|late_oh[7:4], |{late_oh[7:6], late_oh[3:2]},
                                         late_oh[7] | late_oh[5] | late_oh[3] | late_oh[1]} : highest;
  assign int_hi7 = ack_oh[7];
  assign int_any = ack_valid;

  // NP2kai io/pic.c:156-166, :295-305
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

  // With no ISR bit, SL=0 changes nothing (NP2kai io/pic.c:295-300).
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
      poll          <= 1'b0;
      ltim          <= 1'b0;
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
      late_oh       <= 8'h00;
      late_n        <= 6'd0;
    end else begin
      late_n <= late_n - 6'd1;
      if (|(ir_wd_eff & highest_oh)) begin
        late_oh <= highest_oh;
        late_n  <= 6'd63;
      end else if (late_n == 6'd0) late_oh <= 8'h00;
      if (inta || (cs && wr)) late_oh <= 8'h00;
      ir_prev  <= ir_in;
      ir_prev2 <= ir_prev;
      // Level mode: the latch follows the line (ltim ? ir_in : edges).
      ir_latch <= ltim ? (ir_in & ~ir_clr) : ((ir_latch & ~ir_clr_all) | ir_set);
      if (poll_rd) poll <= 1'b0;

      if (cs && wr) begin
        if (!a0) begin
          if (din[4]) begin
            icw_active  <= 1'b1;
            icw_step    <= 2'd0;
            icw4_needed <= din[0];
            icw3_needed <= ~din[1];
            ltim        <= din[3];
            // ICW1 clears the ISR, as QEMU pic_reset_common (docs/probes/D3-XE10-PIR1.TXT:8
            // `ROW IC  tr=01 irr0=-- b=-- irr=00 isr=00 pre=01`).
            isr         <= 8'h00;
            imr         <= 8'h00;
            ir_latch    <= 8'h00;
            read_irr    <= 1'b1;
            poll        <= 1'b0;
            smm         <= 1'b0;
            pry         <= 3'd0;
            rotate_on_aeoi <= 1'b0;
            // 8259A datasheet, ICW1 sequence item f; QEMU hw/intc/i8259_common.c:48,50.
            if (!din[0]) begin
              aeoi      <= 1'b0;
              icw4_sfnm <= 1'b0;
            end
          end else if (din[3]) begin
            // RIS needs RR (QEMU hw/intc/i8259.c, MAME); NP2kai io/pic.c:315-318 ignores it.
            if (din[1]) read_irr <= ~din[0];
            poll <= din[2];
            // NP2kai io/pic.c:319-322, QEMU hw/intc/i8259.c:252-254
            if (din[6]) smm <= din[5];
          end else if (!din[4]) begin
            // NP2kai io/pic.c:291-306. 0x80 leaves the pointer (docs/probes/XAUTO-XE10-PICROT.TXT rows RB).
            if (ocw2_has) begin
              if (din[7] && din[6:5] != 2'b00) pry <= (ocw2_lvl + 3'd1) & 3'd7;
              if (din[5]) isr[ocw2_lvl] <= 1'b0;
            end
            // Only R, SL and EOI decode (8259A data sheet, OCW2; MAME pic8259.cpp `switch (data & 0xe0)`).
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

      if (poll_rd && highest_valid && !aeoi) begin
        for (int k = 0; k < 8; k = k + 1)
          if (highest_oh[k]) isr[k] <= 1'b1;
      end
      if (inta && ack_valid) begin
        int_acked_irq <= ack_irq;
        int_vec       <= (icw2_vec & 8'hF8) | {5'd0, ack_irq};
        if (!aeoi) begin
          for (int k = 0; k < 8; k = k + 1)
            if (ack_oh[k]) isr[k] <= 1'b1;
        end
        // QEMU pic_intack `priority_add = (irq + 1) & 7`.
        if (aeoi && rotate_on_aeoi) pry <= (ack_irq + 3'd1) & 3'd7;
      end

      if (inta) begin
        int_out   <= 1'b0;
        int_hold  <= 3'd4;
        int_acked_valid <= ack_valid;
        // Spurious: level 7.
        if (!ack_valid) int_vec <= icw2_vec | 8'h07;
      end else if (int_hold != 3'd0) begin
        int_hold <= int_hold - 3'd1;
        int_out  <= 1'b0;
      end else if (!icw_active && highest_valid) begin
        // Bits 7:3 only (NP2kai, QEMU).
        int_vec <= (icw2_vec & 8'hF8) | {5'd0, highest};
        int_out <= 1'b1;
      end else begin
        int_out <= 1'b0;
        int_vec <= icw2_vec | 8'h07;
      end
    end
  end

  wire [7:0] poll_byte = {highest_valid, 4'd0, highest_valid ? highest : 3'd7};
  assign dout = a0 ? imr : poll ? poll_byte : (read_irr ? ir_latch : isr);

  // synthesis translate_off
  // The CPU's INTA cycle and an I/O read of the command port are separate bus cycles.
  always @(posedge clk)
    if (rst_n && inta && poll_rd) $fatal(1, "pc9821_pic: INTA and a poll read in one cycle");
  // synthesis translate_on

  assign dbg_imr = imr;
  assign dbg_irr = ir_latch;
  assign dbg_isr = isr;

endmodule

`default_nettype wire
