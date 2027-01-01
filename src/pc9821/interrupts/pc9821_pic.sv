// Intel 8259A programmable interrupt controller with configurable falling-edge withdraw lines.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-low `rst_n`.
//    - Parameters:
//      - `BASE_VEC` (8-bit, default `8'h08`): reset value of `icw2_vec` (upper 5 bits form base).
//      - `CASCADE_IRQ` (integer, default `-1`): `-1` for uncascaded/slave, `7` for a cascaded
//        master whose cascade input is IR7 (enables SFNM non-self-blocking on IR7); any value
//        outside `{-1, 7}` is rejected at elaboration.
//      - `WD_MASK[7:0]` (default `8'h00`): per-IR enable for falling-edge IRR withdrawal while
//        masked (`imr[i] == 1`).
//      - `WD_UNMASKED[7:0]` (default `8'h00`): per-IR enable for falling-edge IRR withdrawal even
//        while unmasked (`imr[i] == 0`).
//      - `WD_FILTER[7:0]` (default `8'h00`): per-IR 2-cycle low-filter select — bit `i == 1`
//        requires `ir_in[i]` low for 2 consecutive clocks (`~ir_in & ~ir_prev & ir_prev2`) before
//        withdrawing; bit `i == 0` withdraws on the 1st low clock (`~ir_in & ir_prev`).
//    - Reset state: `isr=0`, `imr=8'hFF`, `icw2_vec=BASE_VEC`, `read_irr=1`, `poll=0`, `ltim=0`,
//      `smm=0`, `pry=0`, `int_out=0`, `int_hold=0`, `int_vec=0`, `int_acked_irq=0`,
//      `int_acked_valid=0`, `late_oh=0`.
// 2. Handshake:
//    - Register port (`cs`, `wr`, `rd`, `a0`, `din`, `dout`): 1-cycle synchronous `cs && wr` and
//      poll-read (`poll && cs && rd && !a0`) strobes. `dout` is combinational and UNGATED by
//      `cs`/`rd` (caller muxes `dout` on `cs`).
//    - `inta`: 1-cycle synchronous acknowledge pulse per interrupt (each cycle with `inta == 1`
//      performs an acknowledge, updating `isr`, `ir_latch`, `int_vec`, `int_acked_valid`, and
//      `int_hold`; to acknowledge a single interrupt, assert `inta` for 1 cycle only).
//    - Mutual exclusion: `inta`, `poll_rd`, and `cs && wr` are pairwise mutually exclusive while
//      `rst_n == 1` (enforced by sim-only `$fatal`).
//    - `late7_ok`: gates late-withdraw recovery on IR7; tie to `1'b1` when uncascaded
//      (`CASCADE_IRQ == -1`), or connect to the slave PIC's `int_any` when cascaded on IR7.
// 3. Latency & Mode Asymmetry:
//    - Combinational outputs (0-cycle): `dout`, `int_irq` (`highest`), `int_hi7` (`ack_oh[7]`),
//      `int_any` (`ack_valid`), `dbg_imr`, `dbg_irr`, `dbg_isr`.
//    - Registered outputs (1-cycle): `int_out`, `int_vec`, `int_acked_irq`, `int_acked_valid`.
//    - 5-cycle `int_hold` gap: `inta` clears `int_out <= 0` and loads `int_hold <= 3'd4`, holding
//      `int_out` low for 5 clock cycles (`inta` cycle + 4 decrement cycles) before another pending
//      request can assert `int_out`.
//    - `int_acked_irq` hold-on-spurious: on a spurious `inta` (`ack_valid == 0`), `int_acked_valid`
//      clears to `0` and `int_vec` outputs `icw2_vec | 8'h07`, while `int_acked_irq` holds its
//      previous value — callers must qualify `int_acked_irq` with `int_acked_valid`.
//    - Late-withdraw recovery: in edge-triggered mode (`ltim == 0`), withdrawing the highest
//      pending IR arms `late_oh` for 64 cycles (cleared early by `inta` or `cs && wr`) so a racing
//      INTA still receives that vector (`docs/probes/KIT13-XE10-IRACE1.TXT`); disabled in
//      level-triggered mode (`ltim == 1`, where `IRR` tracks `ir_in` level directly;
//      `docs/probes/D3-XE10-PIR5.TXT`).
//    - Xe10 8259A command semantics:
//      - `ICW1` clears `ISR` (as well as `IRR`, `imr`, `smm`, `poll`, `pry`, `rotate_on_aeoi`;
//        `docs/probes/D3-XE10-PIR1.TXT`).
//      - `OCW2` `0x80` (`R=1, SL=0, EOI=0`) sets `rotate_on_aeoi` and leaves priority pointer
//        `pry` unchanged even with a level in service (`docs/probes/XAUTO-XE10-PICROT.TXT`).
//      - Poll mode (`OCW3` bit 2): command-port read returns `{1'b1, 4'd0, irq}` and acknowledges
//        as an `INTA`, or returns `8'h07` when nothing is pending (`docs/probes/D3-XE10-PICP.TXT`).
// 4. Packing & Valid Ranges:
//    - `a0`: `0` = command port (ICW1, OCW2, OCW3; reads IRR/ISR or poll byte `{valid, 4'd0, irq}`),
//      `1` = data port (ICW2..ICW4 while `icw_active`, else OCW1 IMR; reads IMR).
//    - `ir_in[7:0]`: 8 active-high interrupt lines (edge-triggered unless ICW1 LTIM is set).
//    - `int_vec[7:0]`: `{icw2_vec[7:3], irq_level[2:0]}` (spurious returns `icw2_vec | 8'h07`).

`timescale 1ns / 1ps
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

  generate
    if ((CASCADE_IRQ != -1) && (CASCADE_IRQ != 7)) begin : g_bad_cascade_irq
      pc9821_pic_requires_cascade_irq_neg1_or_7 u_err ();
    end
  endgenerate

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
  wire    [7:0] ir_wd_eff = ltim ? 8'h00 : (ir_wd_fall & ((WD_MASK & imr) | WD_UNMASKED));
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
    end else begin : seq_body
      reg       icw1_wr;
      reg       ocw3_wr;
      reg       ocw2_wr;
      reg       late_clr;
      reg       late_set;
      reg [7:0] isr_clr_mask;
      reg [7:0] isr_set_mask;

      icw1_wr      = cs && wr && !a0 && din[4];
      ocw3_wr      = cs && wr && !a0 && !din[4] && din[3];
      ocw2_wr      = cs && wr && !a0 && !din[4] && !din[3];
      late_clr     = inta || (cs && wr);
      late_set     = |(ir_wd_eff & highest_oh);
      isr_clr_mask = (ocw2_wr && ocw2_has && din[5]) ? (8'd1 << ocw2_lvl) : 8'h00;
      isr_set_mask = (!aeoi && poll_rd && highest_valid) ? highest_oh :
                     (!aeoi && inta && ack_valid)        ? ack_oh     : 8'h00;

      late_n  <= late_set ? 6'd63 : (late_n - 6'd1);
      late_oh <= late_clr ? 8'h00 :
                 late_set ? highest_oh :
                 (late_n == 6'd0) ? 8'h00 : late_oh;
      ir_prev  <= ir_in;
      ir_prev2 <= ir_prev;
      // Level mode: the latch follows the line (ltim ? ir_in : edges); ICW1 clears IRR.
      ir_latch <= icw1_wr ? 8'h00 :
                  ltim    ? (ir_in & ~ir_clr) : ((ir_latch & ~ir_clr_all) | ir_set);
      poll     <= icw1_wr ? 1'b0 : ocw3_wr ? din[2] : poll_rd ? 1'b0 : poll;
      // ICW1 clears the ISR, as QEMU pic_reset_common (docs/probes/D3-XE10-PIR1.TXT:8
      // `ROW IC  tr=01 irr0=-- b=-- irr=00 isr=00 pre=01`).
      isr      <= icw1_wr ? 8'h00 : ((isr & ~isr_clr_mask) | isr_set_mask);
      // QEMU pic_intack `priority_add = (irq + 1) & 7`; NP2kai io/pic.c:291-306. 0x80 leaves the pointer
      // (docs/probes/XAUTO-XE10-PICROT.TXT rows RB).
      pry      <= icw1_wr ? 3'd0 :
                  (inta && ack_valid && aeoi && rotate_on_aeoi)         ? ((ack_irq + 3'd1) & 3'd7) :
                  (poll_rd && highest_valid && aeoi && rotate_on_aeoi)  ? ((highest + 3'd1) & 3'd7) :
                  (ocw2_wr && ocw2_has && din[7] && din[6:5] != 2'b00)  ? ((ocw2_lvl + 3'd1) & 3'd7) :
                                                                          pry;

      if (cs && wr) begin
        if (!a0) begin
          if (din[4]) begin
            icw_active  <= 1'b1;
            icw_step    <= 2'd0;
            icw4_needed <= din[0];
            icw3_needed <= ~din[1];
            ltim        <= din[3];
            imr         <= 8'h00;
            read_irr    <= 1'b1;
            smm         <= 1'b0;
            rotate_on_aeoi <= 1'b0;
            // 8259A datasheet, ICW1 sequence item f; QEMU hw/intc/i8259_common.c:48,50.
            if (!din[0]) begin
              aeoi      <= 1'b0;
              icw4_sfnm <= 1'b0;
            end
          end else if (din[3]) begin
            // RIS needs RR (QEMU hw/intc/i8259.c, MAME); NP2kai io/pic.c:315-318 ignores it.
            if (din[1]) read_irr <= ~din[0];
            // NP2kai io/pic.c:319-322, QEMU hw/intc/i8259.c:252-254
            if (din[6]) smm <= din[5];
          end else if (!din[4]) begin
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

      if (inta && ack_valid) begin
        int_acked_irq <= ack_irq;
      end

      if (inta) begin
        int_out   <= 1'b0;
        int_hold  <= 3'd4;
        int_acked_valid <= ack_valid;
        // Spurious: level 7.
        int_vec   <= ack_valid ? ((icw2_vec & 8'hF8) | {5'd0, ack_irq}) : (icw2_vec | 8'h07);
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
  // The CPU's INTA cycle and I/O accesses to the PIC are separate bus cycles.
  always @(posedge clk) begin
    if (rst_n && inta && poll_rd) $fatal(1, "pc9821_pic: INTA and a poll read in one cycle");
    if (rst_n && inta && cs && wr) $fatal(1, "pc9821_pic: INTA and a write in one cycle");
    if (rst_n && poll_rd && cs && wr) $fatal(1, "pc9821_pic: poll read and write in one cycle");
  end
  // synthesis translate_on

  assign dbg_imr = imr;
  assign dbg_irr = ir_latch;
  assign dbg_isr = isr;

endmodule

`default_nettype wire
