// CPU debug instrument: periodic sampler, memory-bus snoop, triggered instruction trace, and byte ring.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` synchronously clears the shared millisecond/cycle timebase and all snoop,
//      sampler, trace, and serializer state (forcing ring pushes low while asserted). The
//      downstream byte ring has no reset port; pre-reset bytes already queued in the ring
//      drain cleanly via `log_byte`/`log_we`/`log_accept`. No output-port initializers.
// 2. Handshake Type:
//    - Passive observation taps:
//      * 1-cycle active-high event pulses: `inta_ready` (samples `inta_vec`), `vsync_irq`,
//        `io_wr`/`io_rd` (sample `io_addr`), `ata_block_read`, `ud_gate` (captures `cpu_cs`/
//        `cpu_eip[15:0]`), `issue` (captures `cpu_cs`/`issue_eip`/`cpu_sp`/`cpu_flags`),
//        `lio_stb` (samples `lio_wr`/`lio_addr`/`lio_data`), and `m_resp_valid` (samples
//        `m_rdata` for each returning memory read beat).
//      * Live levels sampled on events or per cycle: `cpu_cs`, `cpu_eip`, `cpu_pe`, `cpu_vm`,
//        `cpu_if`, `cpu_intr` (counted every `clk` cycle while high), `cpu_sp`, `cpu_flags`,
//        `imr`, `irr`, `isr`, `s_imr`, `s_isr`.
//      * Memory-bus tap (`m_valid`, `m_ready`, `m_write`, `m_addr`, `m_be`, `m_burst`, `m_line`,
//        `m_wdata`, `m_resp_valid`, `m_rdata`): snoops accepted transactions (`m_valid && m_ready`,
//        where `m_burst == 0` encodes 1 beat and read beats step `m_addr` by `+4` in FIFO order).
//    - Output byte stream (`log_byte`, `log_we`, `log_accept`): valid/accept handshake from
//      the internal byte ring; `log_we` and `log_byte` hold steady until `log_accept`.
// 3. Latency / Mode Asymmetry:
//    - Each subsystem (`SAMPLER_EN`, `SNOOP_EN`, `TRIG_KIND`) elaborates to zero registers
//      and zero M10Ks when disabled.
//    - Whole-record admission: records only start when the ring reports headroom >= 40 bytes
//      (`RING_MAX_REC`), so overload drops whole records rather than tearing frames.
//    - Priority: snoop LOST (`0x32`) > snoop event (`0x30`/`0x31`) > sampler (`0x20`/`0x21`) >
//      frozen trace entry (`0x43`) > trigger summary (`0x44`).
// 4. Packing / Valid Ranges:
//    - Parameters (elaboration-guarded here and in children): `SYS_CLOCK_HZ >= 1000` (default 0;
//      `MS_DIV = SYS_CLOCK_HZ / 1000`), `RING_AW` in `6..20` (`(1 << RING_AW) > RING_MAX_REC` = 40),
//      `SAMPLE_MS` in `1..256`, `TRIG_KIND` in `0..4`, `TRACE_AW` in `1..16`, `ARM_S >= 0`,
//      `POST >= 0`, `LAST_MS >= 0`, `TRIG2_LO <= TRIG2_HI`, and `POST <= (1 << TRACE_AW)` when
//      `TRIG_KIND != 0 && LAST_MS != 0`.
//    - Timebase: `ms[15:0]` wraps modulo 65536 ms; `cyc[31:0]` counts raw `clk` cycles since
//      reset and wraps modulo `2^32`.
//    - Output framing: `0xA5 <type> <big-endian payload> [0x5A]` records (`0x20`/`0x21` 34 B,
//      `0x30`/`0x31` 15 B, `0x32` 8 B, `0x43` 15 B, `0x44` 13 B).
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */ // internal register power-up values match synchronous reset
/* verilator lint_off UNSIGNED */    // parameter range guards compare integer params against 0
module pc9821_dbg_cpu #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter integer RING_AW    = 13,
    parameter integer SAMPLER_EN = 1,
    parameter integer SAMPLE_MS  = 10,
    parameter integer SNOOP_EN   = 0,
    parameter [31:0]  SNOOP_LO   = 32'h0,
    parameter [31:0]  SNOOP_HI   = 32'h0,
    parameter integer TRIG_KIND  = 0,
    parameter [31:0]  TRIG_ADDR  = 32'h0,
    parameter [15:0]  TRIG_CS    = 16'h0,
    parameter [31:0]  TRIG2_LO   = 32'h0,
    parameter [31:0]  TRIG2_HI   = 32'h0,
    parameter integer ARM_S      = 0,
    parameter integer POST       = 32,
    parameter integer TRACE_AW   = 9,
    parameter integer LAST_MS    = 0
) (
    input  wire        clk,
    input  wire        reset,
    input  wire [15:0] cpu_cs,
    input  wire [31:0] cpu_eip,
    input  wire        cpu_pe,
    input  wire        cpu_vm,
    input  wire        cpu_if,
    input  wire        cpu_intr,
    input  wire [15:0] cpu_sp,
    input  wire [15:0] cpu_flags,
    input  wire        inta_ready,
    input  wire [7:0]  inta_vec,
    input  wire        vsync_irq,
    input  wire        io_wr,
    input  wire        io_rd,
    input  wire [15:0] io_addr,
    input  wire [7:0]  imr,
    input  wire [7:0]  irr,
    input  wire [7:0]  isr,
    input  wire [7:0]  s_imr,
    input  wire [7:0]  s_isr,
    input  wire        ata_block_read,
    input  wire        ud_gate,
    input  wire        issue,
    input  wire [31:0] issue_eip,
    input  wire        lio_stb,
    input  wire        lio_wr,
    input  wire [15:0] lio_addr,
    input  wire [7:0]  lio_data,
    input  wire        m_valid,
    input  wire        m_ready,
    input  wire        m_write,
    input  wire [31:0] m_addr,
    input  wire [3:0]  m_be,
    input  wire [7:0]  m_burst,
    input  wire        m_line,
    input  wire [31:0] m_wdata,
    input  wire        m_resp_valid,
    input  wire [31:0] m_rdata,
    output wire [7:0]  log_byte,
    output wire        log_we,
    input  wire        log_accept
);
  localparam integer RING_MAX_REC = 40;
  localparam integer RING_AW_SAFE = (RING_AW >= 1 && RING_AW <= 20) ? RING_AW : 1;

  generate
    if (SYS_CLOCK_HZ < 1000) begin : g_bad_sysclk
      pc9821_dbg_cpu_requires_sys_clock_hz_ge_1000 u_err ();
    end
    if (RING_AW < 1 || RING_AW > 20 || ((1 << RING_AW_SAFE) <= RING_MAX_REC)) begin : g_bad_ring_aw
      pc9821_dbg_cpu_requires_ring_aw_ge_6 u_err ();
    end
    if (SAMPLE_MS < 1 || SAMPLE_MS > 256) begin : g_bad_sample_ms
      pc9821_dbg_cpu_requires_sample_ms_1_to_256 u_err ();
    end
    if (TRIG_KIND < 0 || TRIG_KIND > 4) begin : g_bad_trig_kind
      pc9821_dbg_cpu_requires_trig_kind_0_to_4 u_err ();
    end
    if (TRACE_AW < 1 || TRACE_AW > 16) begin : g_bad_trace_aw
      pc9821_dbg_cpu_requires_trace_aw_1_to_16 u_err ();
    end
  endgenerate

  // synthesis translate_off
  initial begin
    if (SYS_CLOCK_HZ < 1000)
      $fatal(1, "pc9821_dbg_cpu: SYS_CLOCK_HZ (%0d) must be >= 1000", SYS_CLOCK_HZ);
    if (RING_AW < 1 || RING_AW > 20 || ((1 << RING_AW_SAFE) <= RING_MAX_REC))
      $fatal(1, "pc9821_dbg_cpu: RING_AW (%0d) must satisfy (1 << RING_AW) > %0d (RING_AW >= 6)", RING_AW, RING_MAX_REC);
    if (SAMPLE_MS < 1)
      $fatal(1, "pc9821_dbg_cpu: SAMPLE_MS (%0d) must be >= 1", SAMPLE_MS);
  end
  // synthesis translate_on

  localparam integer MS_DIV       = (SYS_CLOCK_HZ >= 1000) ? (SYS_CLOCK_HZ / 1000) : 1;
  localparam integer EFF_TRACE_AW = (TRACE_AW >= 1 && TRACE_AW <= 16) ? TRACE_AW : 9;

  reg [31:0] ms_div  = 32'd0;
  reg [15:0] ms      = 16'd0;
  reg        ms_tick = 1'b0;
  always @(posedge clk) begin
    if (reset) begin
      ms_div  <= 32'd0;
      ms      <= 16'd0;
      ms_tick <= 1'b0;
    end else begin
      ms_tick <= 1'b0;
      if (ms_div == MS_DIV - 1) begin
        ms_div  <= 32'd0;
        ms      <= ms + 16'd1;
        ms_tick <= 1'b1;
      end else begin
        ms_div <= ms_div + 32'd1;
      end
    end
  end

  reg [31:0] cyc = 32'd0;
  always @(posedge clk) begin
    if (reset) cyc <= 32'd0;
    else       cyc <= cyc + 32'd1;
  end

  wire acc_wr = m_valid && m_ready && m_write;

  wire         ev_pop;
  wire         ev_empty;
  wire [100:0] ev_q;
  wire         lost_clr;
  wire [15:0]  ev_lost;
  wire [15:0]  ev_lost_nxt;
  wire [31:0]  lost_cyc;

  pc9821_dbg_cpu_snoop #(
      .SNOOP_EN(SNOOP_EN),
      .SNOOP_LO(SNOOP_LO),
      .SNOOP_HI(SNOOP_HI)
  ) u_snoop (
      .clk(clk),
      .reset(reset),
      .cyc(cyc),
      .m_valid(m_valid),
      .m_ready(m_ready),
      .m_write(m_write),
      .m_addr(m_addr),
      .m_be(m_be),
      .m_burst(m_burst),
      .m_line(m_line),
      .m_wdata(m_wdata),
      .m_resp_valid(m_resp_valid),
      .m_rdata(m_rdata),
      .ev_pop(ev_pop),
      .ev_empty(ev_empty),
      .ev_q(ev_q),
      .lost_clr(lost_clr),
      .ev_lost(ev_lost),
      .ev_lost_nxt(ev_lost_nxt),
      .lost_cyc(lost_cyc)
  );

  wire         s_busy;
  wire         take_smp;
  wire         s_pend;
  wire         s_lost;
  wire [271:0] s_vec;

  pc9821_dbg_cpu_sampler #(
      .SAMPLER_EN(SAMPLER_EN),
      .SAMPLE_MS(SAMPLE_MS)
  ) u_sampler (
      .clk(clk),
      .reset(reset),
      .ms_tick(ms_tick),
      .ms(ms),
      .cpu_cs(cpu_cs),
      .cpu_eip(cpu_eip),
      .cpu_pe(cpu_pe),
      .cpu_vm(cpu_vm),
      .cpu_if(cpu_if),
      .cpu_intr(cpu_intr),
      .inta_ready(inta_ready),
      .inta_vec(inta_vec),
      .vsync_irq(vsync_irq),
      .io_wr(io_wr),
      .io_rd(io_rd),
      .io_addr(io_addr),
      .imr(imr),
      .irr(irr),
      .isr(isr),
      .s_imr(s_imr),
      .s_isr(s_isr),
      .ata_block_read(ata_block_read),
      .ud_gate(ud_gate),
      .s_busy(s_busy),
      .take_smp(take_smp),
      .s_pend(s_pend),
      .s_lost(s_lost),
      .s_vec(s_vec)
  );

  wire                    tr_frozen;
  wire [EFF_TRACE_AW:0]   d_total;
  wire [EFF_TRACE_AW-1:0] d_start;
  wire [EFF_TRACE_AW-1:0] rd_addr;
  wire [79:0]             tr_q;
  wire [1:0]              trg_stage;
  wire [31:0]             trg_addr;
  wire [31:0]             trg_data;
  wire [3:0]              trg_be;

  pc9821_dbg_cpu_trace #(
      .TRIG_KIND(TRIG_KIND),
      .TRIG_ADDR(TRIG_ADDR),
      .TRIG_CS(TRIG_CS),
      .TRIG2_LO(TRIG2_LO),
      .TRIG2_HI(TRIG2_HI),
      .ARM_S(ARM_S),
      .POST(POST),
      .TRACE_AW(EFF_TRACE_AW),
      .LAST_MS(LAST_MS)
  ) u_trace (
      .clk(clk),
      .reset(reset),
      .ms_tick(ms_tick),
      .cpu_cs(cpu_cs),
      .cpu_sp(cpu_sp),
      .cpu_flags(cpu_flags),
      .issue(issue),
      .issue_eip(issue_eip),
      .lio_stb(lio_stb),
      .lio_wr(lio_wr),
      .lio_addr(lio_addr),
      .lio_data(lio_data),
      .acc_wr(acc_wr),
      .m_addr(m_addr),
      .m_be(m_be),
      .m_wdata(m_wdata),
      .tr_frozen(tr_frozen),
      .d_total(d_total),
      .d_start(d_start),
      .rd_addr(rd_addr),
      .tr_q(tr_q),
      .trg_stage(trg_stage),
      .trg_addr(trg_addr),
      .trg_data(trg_data),
      .trg_be(trg_be)
  );

  wire       push;
  wire [7:0] din;
  wire       room;

  pc9821_dbg_cpu_ser #(
      .SAMPLER_EN(SAMPLER_EN),
      .SNOOP_EN(SNOOP_EN),
      .TRIG_KIND(TRIG_KIND),
      .TRACE_AW(EFF_TRACE_AW),
      .LAST_MS(LAST_MS)
  ) u_ser (
      .clk(clk),
      .reset(reset),
      .ev_pop(ev_pop),
      .ev_empty(ev_empty),
      .ev_q(ev_q),
      .lost_clr(lost_clr),
      .ev_lost(ev_lost),
      .ev_lost_nxt(ev_lost_nxt),
      .lost_cyc(lost_cyc),
      .s_busy(s_busy),
      .take_smp(take_smp),
      .s_pend(s_pend),
      .s_lost(s_lost),
      .s_vec(s_vec),
      .tr_frozen(tr_frozen),
      .d_total(d_total),
      .d_start(d_start),
      .rd_addr(rd_addr),
      .tr_q(tr_q),
      .trg_stage(trg_stage),
      .trg_addr(trg_addr),
      .trg_data(trg_data),
      .trg_be(trg_be),
      .push(push),
      .din(din),
      .room(room)
  );

  pc9821_dbg_ring #(
      .AW(RING_AW),
      .MAX_REC(RING_MAX_REC)
  ) u_ring (
      .clk(clk),
      .push(push),
      .din(din),
      .room(room),
      .log_byte(log_byte),
      .log_we(log_we),
      .log_accept(log_accept)
  );
endmodule
/* verilator lint_on UNSIGNED */
/* verilator lint_on PROCASSINIT */
`default_nettype wire
