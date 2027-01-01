// Periodic CPU/IRQ/IO event counter sampler and 34-byte snapshot formatter.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - All counters, snapshot registers, and pending/lost flags initialize to 0 via internal
//      register initializers and reset synchronously to 0 when `reset` is asserted. No
//      output-port initializers.
//    - When `SAMPLER_EN == 0`, no registers are instantiated (`s_pend`, `s_lost`, and `s_vec`
//      are tied 0).
// 2. Handshake Type:
//    - Timebase input: 1-cycle `ms_tick` strobe and current 16-bit millisecond stamp `ms`.
//    - Event inputs (`inta_ready`/`inta_vec`, `vsync_irq`, `io_wr`/`io_rd`/`io_addr`,
//      `ata_block_read`, `ud_gate`): 1-cycle pulses per event; `cpu_intr` is a level counted
//      per clock cycle. PC-98 tap precondition: `inta_vec` carries PC-98 PIC vectors (`0x08..0x0F`
//      master, `0x10..0x17` slave; `0x00` ignored) and `io_addr` carries raw 16-bit PC-98 I/O port
//      numbers (specifically matching `0x0064` GDC VSYNC ACK writes and `0x00A0` GDC status reads).
//    - Consumer handshake (`s_pend`, `s_lost`, `s_vec`, `s_busy`, `take_smp`): `s_pend` rises
//      when a 34-byte snapshot is ready in `s_vec`. Consumer MUST assert `take_smp` for 1 cycle
//      only while `s_pend` is high (clearing both `s_pend` and `s_lost` unless overridden by a
//      coincident `sample`), and hold `s_busy` high while serializing `s_vec` (so a new snapshot
//      never overwrites `s_vec` mid-readout).
// 3. Latency / Mode Asymmetry:
//    - Every `SAMPLE_MS` `ms_tick` pulses fires `sample`. If `!(s_pend || s_busy)`, the
//      window counters snapshot into `s_vec`, `s_pend` sets, and any event on the snapshot
//      cycle itself is counted into the next window (`inc2`). If `s_pend || s_busy`, the
//      sample is skipped, `s_lost` sets, and `s_seq` still advances (producing a visible
//      sequence gap).
//    - `s_pend`/`s_lost` merge coincident `sample` and `take_smp` explicitly (R3/R4).
// 4. Packing / Valid Ranges:
//    - Parameters: `SAMPLER_EN` (0 = disabled, non-zero = enabled), `SAMPLE_MS` in `1..256`
//      (elaboration-guarded).
//    - `s_vec[271:0]` packs the 34-byte big-endian `0xA5 0x20 ... 0x5A` sample record (byte 0 =
//      `s_vec[271:264]`, byte 33 = `s_vec[7:0]`; byte 1 may be overridden to `0x21` by the
//      serializer when `s_lost` is set):
//        [0]      `8'hA5` sync           [1]      `8'h20` type (`0x21` if overrun)
//        [2..3]   `ms[15:0]`             [4..5]   `cpu_cs[15:0]`
//        [6..7]   `cpu_eip[15:0]`        [8]      `c0`  (INTA `0x08` / IRQ0)
//        [9]      `c1`  (INTA `0x09`)    [10]     `c2`  (INTA `0x0A` / IRQ2 VSYNC)
//        [11]     `cm`  (INTA `0x0B..0x0F`, master IRQ3..7)
//        [12]     `c9`  (INTA `0x11`)    [13]     `c13` (INTA `0x15` / mouse IRQ13)
//        [14]     `cs`  (INTA `0x10..0x17` excluding `0x11`, `0x14`, `0x15`)
//        [15]     `cv`  (`vsync_irq`)    [16]     `c64` (`io_wr && io_addr == 16'h0064`)
//        [17]     `imr`                  [18]     `irr`
//        [19]     `isr`                  [20]     `cata` (`ata_block_read`)
//        [21]     `{cpu_pe, cpu_vm, cpu_if, cpu_intr, 4'b0000}`
//        [22]     `ca0` (`io_rd && io_addr == 16'h00A0`)
//        [23]     `chi[20] ? 8'hFF : chi[19:12]` (INTR-high cycles / 4096)
//        [24]     `c12` (INTA `0x14`)    [25]     `s_imr`
//        [26]     `s_isr`                [27]     `c6`  (`ud_gate`)
//        [28..29] `ud_cs[15:0]`          [30..31] `ud_ip[15:0]` (last `ud_gate` CS:IP)
//        [32]     `s_seq[7:0]`           [33]     `8'h5A` trailer
//    - All 8-bit event counters saturate at `0xFF`; `chi` (21-bit INTR-high cycle counter)
//      reports `chi[19:12]` and saturates at `0xFF` once `chi[20]` sets.
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */  // internal register power-up values match synchronous reset
/* verilator lint_off UNUSEDSIGNAL */ // inputs/bits unused when SAMPLER_EN == 0 or cpu_eip[31:16]
/* verilator lint_off UNUSEDPARAM */  // SAMPLE_MS unused when SAMPLER_EN == 0
module pc9821_dbg_cpu_sampler #(
    parameter integer SAMPLER_EN = 1,
    parameter integer SAMPLE_MS  = 10
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         ms_tick,
    input  wire [15:0]  ms,
    input  wire [15:0]  cpu_cs,
    input  wire [31:0]  cpu_eip,
    input  wire         cpu_pe,
    input  wire         cpu_vm,
    input  wire         cpu_if,
    input  wire         cpu_intr,
    input  wire         inta_ready,
    input  wire [7:0]   inta_vec,
    input  wire         vsync_irq,
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire [15:0]  io_addr,
    input  wire [7:0]   imr,
    input  wire [7:0]   irr,
    input  wire [7:0]   isr,
    input  wire [7:0]   s_imr,
    input  wire [7:0]   s_isr,
    input  wire         ata_block_read,
    input  wire         ud_gate,
    input  wire         s_busy,
    input  wire         take_smp,
    output wire         s_pend,
    output wire         s_lost,
    output wire [271:0] s_vec
);
  generate if (SAMPLE_MS < 1 || SAMPLE_MS > 256) begin : g_bad_sample_ms
    pc9821_dbg_cpu_sampler_requires_sample_ms_1_to_256 u_err ();
  end endgenerate

  localparam [7:0] WIN_LAST = (SAMPLE_MS >= 1 && SAMPLE_MS <= 256) ? 8'(SAMPLE_MS - 1) : 8'd0;

  function automatic [7:0] inc2(input [7:0] c, input e, input clr);
    inc2 = (clr ? 8'd0 : c) + ((e && (clr || c != 8'hFF)) ? 8'd1 : 8'd0);
  endfunction

  generate if (SAMPLER_EN != 0) begin : g_sampler
    reg [7:0]   win_ms = 8'd0;
    wire        sample = ms_tick && (win_ms == WIN_LAST);
    wire        vec_ok = inta_ready && (inta_vec != 8'h00);
    wire        vec6   = ud_gate;

    reg [7:0]   c0   = 8'd0;
    reg [7:0]   c1   = 8'd0;
    reg [7:0]   c2   = 8'd0;
    reg [7:0]   cm   = 8'd0;
    reg [7:0]   c9   = 8'd0;
    reg [7:0]   c13  = 8'd0;
    reg [7:0]   cs   = 8'd0;
    reg [7:0]   c12  = 8'd0;
    reg [7:0]   c6   = 8'd0;
    reg [7:0]   cv   = 8'd0;
    reg [7:0]   c64  = 8'd0;
    reg [7:0]   cata = 8'd0;
    reg [7:0]   ca0  = 8'd0;
    reg [20:0]  chi  = 21'd0;
    reg [15:0]  ud_cs = 16'd0;
    reg [15:0]  ud_ip = 16'd0;

    reg [271:0] s_vec_r  = 272'd0;
    reg         s_pend_r = 1'b0;
    reg         s_lost_r = 1'b0;
    reg [7:0]   s_seq    = 8'd0;

    wire [271:0] s_new = {8'hA5, 8'h20, ms, cpu_cs, cpu_eip[15:0],
        c0, c1, c2, cm, c9, c13, cs, cv, c64, imr, irr, isr, cata,
        cpu_pe, cpu_vm, cpu_if, cpu_intr, 4'b0000, ca0,
        chi[20] ? 8'hFF : chi[19:12],
        c12, s_imr, s_isr, c6, ud_cs, ud_ip, s_seq, 8'h5A};
    wire snap = sample && !(s_pend_r || s_busy);

    always @(posedge clk) begin
      if (reset) begin
        win_ms   <= 8'd0;
        ud_cs    <= 16'd0;
        ud_ip    <= 16'd0;
        s_pend_r <= 1'b0;
        s_lost_r <= 1'b0;
        s_seq    <= 8'd0;
        s_vec_r  <= 272'd0;
        c0       <= 8'd0;
        c1       <= 8'd0;
        c2       <= 8'd0;
        cm       <= 8'd0;
        c9       <= 8'd0;
        c13      <= 8'd0;
        cs       <= 8'd0;
        c12      <= 8'd0;
        c6       <= 8'd0;
        cv       <= 8'd0;
        c64      <= 8'd0;
        cata     <= 8'd0;
        ca0      <= 8'd0;
        chi      <= 21'd0;
      end else begin
        if (ms_tick) win_ms <= (win_ms == WIN_LAST) ? 8'd0 : win_ms + 8'd1;
        if (vec6) begin
          ud_cs <= cpu_cs;
          ud_ip <= cpu_eip[15:0];
        end
        s_pend_r <= (sample && !(s_pend_r || s_busy)) ? 1'b1 : take_smp ? 1'b0 : s_pend_r;
        s_lost_r <= (sample && (s_pend_r || s_busy))  ? 1'b1 : take_smp ? 1'b0 : s_lost_r;
        if (sample) begin
          s_seq <= s_seq + 8'd1;
          if (!(s_pend_r || s_busy)) s_vec_r <= s_new;
        end
        c0   <= inc2(c0,   vec_ok && inta_vec == 8'h08, snap);
        c1   <= inc2(c1,   vec_ok && inta_vec == 8'h09, snap);
        c2   <= inc2(c2,   vec_ok && inta_vec == 8'h0A, snap);
        cm   <= inc2(cm,   vec_ok && inta_vec[7:3] == 5'b00001 && inta_vec[2:0] > 3'd2, snap);
        c9   <= inc2(c9,   vec_ok && inta_vec == 8'h11, snap);
        c13  <= inc2(c13,  vec_ok && inta_vec == 8'h15, snap);
        cs   <= inc2(cs,   vec_ok && inta_vec[7:3] == 5'b00010 && inta_vec != 8'h11 && inta_vec != 8'h15 && inta_vec != 8'h14, snap);
        c12  <= inc2(c12,  vec_ok && inta_vec == 8'h14, snap);
        c6   <= inc2(c6,   vec6, snap);
        cv   <= inc2(cv,   vsync_irq, snap);
        c64  <= inc2(c64,  io_wr && io_addr == 16'h0064, snap);
        cata <= inc2(cata, ata_block_read, snap);
        ca0  <= inc2(ca0,  io_rd && io_addr == 16'h00A0, snap);
        if (snap) chi <= {20'd0, cpu_intr};
        else if (cpu_intr && !chi[20]) chi <= chi + 21'd1;
      end
    end

    assign s_pend = s_pend_r;
    assign s_lost = s_lost_r;
    assign s_vec  = s_vec_r;
  end else begin : g_no_sampler
    assign s_pend = 1'b0;
    assign s_lost = 1'b0;
    assign s_vec  = 272'd0;
  end endgenerate
endmodule
/* verilator lint_on UNUSEDPARAM */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on PROCASSINIT */
`default_nettype wire
