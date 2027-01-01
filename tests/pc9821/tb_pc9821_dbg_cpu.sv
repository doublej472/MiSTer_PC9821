`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DBG_CPU: The CPU debug instrument (pc9821_dbg_cpu) puts out the record format tools/debug/decode_dbglog.py reads, every record whole: the sampler's per-window counters sum to exactly the events driven (the event in the snapshot cycle included) with its flags, PIC and CS:EIP fields and a sequence number that gaps on a skipped sample, and its INTR-high byte counts a window past 2^19 cycles unsaturated; the memory snoop reports every CPU write and every read-response beat inside its window and none outside it (bursts, overlapping reads, a write and a beat in one cycle), and with the queue overrun, the UART stalled and then draining under the flood, the delivered events plus the 0x32 LOST counts equal the events driven (the losses of a LOST record's own start cycle included); the frozen trace fires on the PC, WRITE and RELOAD (zero-then-nonzero) triggers and on the second-stage window only after the first, honours the ARM_S delay and a POST count above 63, and dumps the last 2^TRACE_AW issues oldest first through several ring wraps followed by the trigger record; a ring too small for the offered load drops whole records, never a part of one; and asserting synchronous reset clears all in-flight timebase, snoop, sampler, trace (single- and double-bank), and serializer state so post-reset output matches a fresh instance byte-for-byte.

`default_nettype none

module tb_pc9821_dbg_cpu;
  // ==== DUT ====
  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg [15:0] cpu_cs = 16'h0000;
  reg [31:0] cpu_eip = 32'h0;
  reg cpu_pe = 1'b0, cpu_vm = 1'b0, cpu_if = 1'b0, cpu_intr = 1'b0;
  reg [15:0] cpu_sp = 16'h0, cpu_flags = 16'h0;
  reg inta_ready = 1'b0;
  reg [7:0] inta_vec = 8'h00;
  reg vsync_irq = 1'b0, io_wr = 1'b0, io_rd = 1'b0;
  reg [15:0] io_addr = 16'h0;
  reg [7:0] imr = 8'h5A, irr = 8'h3C, isr = 8'h81, s_imr = 8'hE7, s_isr = 8'h18;
  reg ata_block_read = 1'b0, ud_gate = 1'b0;
  reg issue = 1'b0;
  reg [31:0] issue_eip = 32'h0;
  reg lio_stb = 1'b0, lio_wr = 1'b0;
  reg [15:0] lio_addr = 16'h0;
  reg [7:0] lio_data = 8'h0;
  reg m_valid = 1'b0, m_ready = 1'b0, m_write = 1'b0, m_line = 1'b0, m_resp_valid = 1'b0;
  reg [31:0] m_addr = 32'h0, m_wdata = 32'h0, m_rdata = 32'h0;
  reg [3:0] m_be = 4'h0;
  reg [7:0] m_burst = 8'h0;
  reg rst_dirty = 1'b0;
  reg rst_fresh = 1'b1;

  localparam integer NI = 11;
  wire [NI-1:0] lw;
  wire [7:0]    lb [0:NI-1];
  reg  [NI-1:0] en = 11'b1_1111_110111;
  wire [NI-1:0] acc = lw & en;

  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(100_000), .RING_AW(11), .SAMPLER_EN(1), .SAMPLE_MS(5), .SNOOP_EN(1),
      .SNOOP_LO(32'h0002_FA00), .SNOOP_HI(32'h0002_FC00), .TRIG_KIND(3), .TRIG_ADDR(32'h0002_FB20),
      .TRIG2_LO(32'h0003_D900), .TRIG2_HI(32'h0003_DA00), .ARM_S(0), .POST(32), .TRACE_AW(4)) /* time-scaled instance */
    ua (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[0]), .log_we(lw[0]), .log_accept(acc[0]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(9), .SAMPLER_EN(0), .SNOOP_EN(0), .TRIG_KIND(1),
      .TRIG_CS(16'h1234), .TRIG_ADDR(32'h0000_5678), .ARM_S(0), .POST(100), .TRACE_AW(3)) /* time-scaled instance */
    ub (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[1]), .log_we(lw[1]), .log_accept(acc[1]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(9), .SAMPLER_EN(0), .SNOOP_EN(0), .TRIG_KIND(2),
      .TRIG_ADDR(32'h0000_1002), .ARM_S(1), .POST(0), .TRACE_AW(3)) /* time-scaled instance */
    uc (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[2]), .log_we(lw[2]), .log_accept(acc[2]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(7), .SAMPLER_EN(1), .SAMPLE_MS(1), .SNOOP_EN(1),
      .SNOOP_LO(32'h0000_8000), .SNOOP_HI(32'h0000_9000), .TRIG_KIND(0)) /* time-scaled instance */
    ud (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[3]), .log_we(lw[3]), .log_accept(acc[3]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(100_000), .RING_AW(9), .SAMPLER_EN(1), .SAMPLE_MS(100), .SNOOP_EN(0), .TRIG_KIND(0)) /* time-scaled instance */
    ue (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[4]), .log_we(lw[4]), .log_accept(acc[4]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(6_000_000), .RING_AW(9), .SAMPLER_EN(1), .SAMPLE_MS(100), .SNOOP_EN(0), .TRIG_KIND(0)) /* time-scaled instance */
    uf (.clk(clk), .reset(1'b0), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[5]), .log_we(lw[5]), .log_accept(acc[5]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(10), .SAMPLER_EN(1), .SAMPLE_MS(2), .SNOOP_EN(1),
      .SNOOP_LO(32'h0002_FA00), .SNOOP_HI(32'h0002_FC00), .TRIG_KIND(1), .TRIG_CS(16'h1234),
      .TRIG_ADDR(32'h0000_5678), .ARM_S(0), .POST(4), .TRACE_AW(3)) /* time-scaled instance */
    ug_dirty (.clk(clk), .reset(rst_dirty), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[6]), .log_we(lw[6]), .log_accept(acc[6]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(10), .SAMPLER_EN(1), .SAMPLE_MS(2), .SNOOP_EN(1),
      .SNOOP_LO(32'h0002_FA00), .SNOOP_HI(32'h0002_FC00), .TRIG_KIND(1), .TRIG_CS(16'h1234),
      .TRIG_ADDR(32'h0000_5678), .ARM_S(0), .POST(4), .TRACE_AW(3)) /* time-scaled instance */
    ug_fresh (.clk(clk), .reset(rst_fresh), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(1'b0), .lio_wr(1'b0), .lio_addr(16'h0000), .lio_data(8'h00), .m_valid(m_valid), .m_ready(m_ready), .m_write(m_write),
        .m_addr(m_addr), .m_be(m_be), .m_burst(m_burst), .m_line(m_line), .m_wdata(m_wdata),
        .m_resp_valid(m_resp_valid), .m_rdata(m_rdata), .log_byte(lb[7]), .log_we(lw[7]), .log_accept(acc[7]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(10), .SAMPLER_EN(0), .SNOOP_EN(0), .TRIG_KIND(4),
      .TRIG_ADDR(32'h0100_9200), .ARM_S(0), .POST(2), .TRACE_AW(3), .LAST_MS(10)) /* time-scaled instance */
    uh_dirty (.clk(clk), .reset(rst_dirty), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(lio_stb), .lio_wr(lio_wr), .lio_addr(lio_addr), .lio_data(lio_data), .m_valid(1'b0), .m_ready(1'b0), .m_write(1'b0),
        .m_addr(32'h0), .m_be(4'h0), .m_burst(8'h0), .m_line(1'b0), .m_wdata(32'h0),
        .m_resp_valid(1'b0), .m_rdata(32'h0), .log_byte(lb[8]), .log_we(lw[8]), .log_accept(acc[8]));
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(10), .SAMPLER_EN(0), .SNOOP_EN(0), .TRIG_KIND(4),
      .TRIG_ADDR(32'h0100_9200), .ARM_S(0), .POST(2), .TRACE_AW(3), .LAST_MS(10)) /* time-scaled instance */
    uh_fresh (.clk(clk), .reset(rst_fresh), .cpu_cs(cpu_cs), .cpu_eip(cpu_eip), .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_if(cpu_if),
        .cpu_intr(cpu_intr), .cpu_sp(cpu_sp), .cpu_flags(cpu_flags), .inta_ready(inta_ready), .inta_vec(inta_vec),
        .vsync_irq(vsync_irq), .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .imr(imr), .irr(irr), .isr(isr),
        .s_imr(s_imr), .s_isr(s_isr), .ata_block_read(ata_block_read), .ud_gate(ud_gate),
        .issue(issue), .issue_eip(issue_eip),
        .lio_stb(lio_stb), .lio_wr(lio_wr), .lio_addr(lio_addr), .lio_data(lio_data), .m_valid(1'b0), .m_ready(1'b0), .m_write(1'b0),
        .m_addr(32'h0), .m_be(4'h0), .m_burst(8'h0), .m_line(1'b0), .m_wdata(32'h0),
        .m_resp_valid(1'b0), .m_rdata(32'h0), .log_byte(lb[9]), .log_we(lw[9]), .log_accept(acc[9]));

  // Dedicated LAST_MS != 0 with POST == 0 instance (must dump 0 post-trigger 0x43 entries).
  reg        l0_rst = 1'b1;
  reg        l0_issue = 1'b0;
  reg [15:0] l0_cs = 16'h0, l0_sp = 16'h0, l0_flags = 16'h0;
  reg [31:0] l0_eip = 32'h0;
  reg        l0_lio_stb = 1'b0, l0_lio_wr = 1'b0;
  reg [15:0] l0_lio_addr = 16'h0;
  reg [7:0]  l0_lio_data = 8'h0;
  pc9821_dbg_cpu #(.SYS_CLOCK_HZ(10_000), .RING_AW(10), .SAMPLER_EN(0), .SNOOP_EN(0), .TRIG_KIND(4),
      .TRIG_ADDR(32'h0100_9200), .ARM_S(0), .POST(0), .TRACE_AW(3), .LAST_MS(5)) /* time-scaled instance */
    ui_last0 (.clk(clk), .reset(l0_rst), .cpu_cs(l0_cs), .cpu_eip(32'h0), .cpu_pe(1'b0), .cpu_vm(1'b0), .cpu_if(1'b0),
        .cpu_intr(1'b0), .cpu_sp(l0_sp), .cpu_flags(l0_flags), .inta_ready(1'b0), .inta_vec(8'h00),
        .vsync_irq(1'b0), .io_wr(1'b0), .io_rd(1'b0), .io_addr(16'h0), .imr(8'h0), .irr(8'h0), .isr(8'h0),
        .s_imr(8'h0), .s_isr(8'h0), .ata_block_read(1'b0), .ud_gate(1'b0),
        .issue(l0_issue), .issue_eip(l0_eip),
        .lio_stb(l0_lio_stb), .lio_wr(l0_lio_wr), .lio_addr(l0_lio_addr), .lio_data(l0_lio_data),
        .m_valid(1'b0), .m_ready(1'b0), .m_write(1'b0),
        .m_addr(32'h0), .m_be(4'h0), .m_burst(8'h0), .m_line(1'b0), .m_wdata(32'h0),
        .m_resp_valid(1'b0), .m_rdata(32'h0), .log_byte(lb[10]), .log_we(lw[10]), .log_accept(acc[10]));

  // Direct black-box snoop unit for consecutive ev_pop, coincident full-queue accept+response,
  // >8 outstanding bursty read overflow beat accounting, and post-drain resync.
  reg         sn_rst = 1'b1;
  reg  [31:0] sn_cyc = 32'd0;
  reg         sn_m_valid = 1'b0, sn_m_ready = 1'b0, sn_m_write = 1'b0, sn_m_line = 1'b0;
  reg  [31:0] sn_m_addr = 32'd0, sn_m_wdata = 32'd0, sn_m_rdata = 32'd0;
  reg  [3:0]  sn_m_be = 4'h0;
  reg  [7:0]  sn_m_burst = 8'd0;
  reg         sn_m_resp_valid = 1'b0;
  reg         sn_ev_pop = 1'b0;
  reg         sn_lost_clr = 1'b0;
  wire        sn_ev_empty;
  wire [100:0] sn_ev_q;
  wire [15:0] sn_ev_lost;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] sn_ev_lost_nxt;
  wire [31:0] sn_lost_cyc;
  /* verilator lint_on UNUSEDSIGNAL */
  pc9821_dbg_cpu_snoop #(.SNOOP_EN(1), .SNOOP_LO(32'h0002_FA00), .SNOOP_HI(32'h0002_FC00)) u_snoop_dir (
      .clk(clk), .reset(sn_rst), .cyc(sn_cyc),
      .m_valid(sn_m_valid), .m_ready(sn_m_ready), .m_write(sn_m_write),
      .m_addr(sn_m_addr), .m_be(sn_m_be), .m_burst(sn_m_burst), .m_line(sn_m_line),
      .m_wdata(sn_m_wdata), .m_resp_valid(sn_m_resp_valid), .m_rdata(sn_m_rdata),
      .ev_pop(sn_ev_pop), .ev_empty(sn_ev_empty), .ev_q(sn_ev_q),
      .lost_clr(sn_lost_clr), .ev_lost(sn_ev_lost), .ev_lost_nxt(sn_ev_lost_nxt),
      .lost_cyc(sn_lost_cyc)
  );

  // ==== STIMULUS ====
  reg [31:0] lfsr = 32'hD00DF00D;
  function automatic [31:0] rnd();
    begin
      lfsr = lfsr ^ (lfsr << 13); lfsr = lfsr ^ (lfsr >> 17); lfsr = lfsr ^ (lfsr << 5);
      rnd = lfsr;
    end
  endfunction
  integer errors = 0;
  task automatic fail(input string m);
    begin if (errors < 30) $display("FAIL: %0s", m); errors = errors + 1; end
  endtask

  localparam integer CAPN = 40000;
  reg [7:0] cap [0:NI-1][0:CAPN-1];
  integer   ncap [0:NI-1];
  integer   ci;
  initial for (ci = 0; ci < NI; ci = ci + 1) ncap[ci] = 0;
  always @(posedge clk) for (ci = 0; ci < NI; ci = ci + 1) if (acc[ci] && ncap[ci] < CAPN) begin
    cap[ci][ncap[ci]] = lb[ci];
    ncap[ci] = ncap[ci] + 1;
  end

  function automatic integer tlen(input [7:0] t);
    case (t)
      8'h20, 8'h21: tlen = 34;
      8'h30, 8'h31: tlen = 15;
      8'h32: tlen = 8;
      8'h43: tlen = 15;
      8'h44: tlen = 13;
      default: tlen = 0;
    endcase
  endfunction

  integer rec_off [0:NI-1][0:3999];
  integer nrec [0:NI-1];
  task automatic parse(input integer d);
    integer i, l;
    begin
      i = 0; nrec[d] = 0;
      while (i < ncap[d]) begin
        l = (cap[d][i] == 8'hA5) ? tlen(cap[d][i+1]) : 0;
        if (l == 0) begin fail($sformatf("dut %0d: byte %0d is not a record start (%02x %02x)", d, i, cap[d][i], cap[d][i+1])); i = ncap[d]; end
        else if (i + l > ncap[d]) i = ncap[d];
        else begin
          if ((cap[d][i+1] == 8'h20 || cap[d][i+1] == 8'h21 || cap[d][i+1] == 8'h43 || cap[d][i+1] == 8'h44) && cap[d][i+l-1] != 8'h5A)
            fail($sformatf("dut %0d: record at %0d (%02x) lacks its 0x5A tail", d, i, cap[d][i+1]));
          if (nrec[d] < 4000) rec_off[d][nrec[d]] = i;
          nrec[d] = nrec[d] + 1;
          i = i + l;
        end
      end
    end
  endtask
  function automatic [31:0] f32(input integer d, input integer o);
    f32 = {cap[d][o], cap[d][o+1], cap[d][o+2], cap[d][o+3]};
  endfunction
  function automatic [15:0] f16(input integer d, input integer o);
    f16 = {cap[d][o], cap[d][o+1]};
  endfunction

  task automatic idle_bus();
    begin
      m_valid = 1'b0; m_ready = 1'b0; m_write = 1'b0; m_resp_valid = 1'b0; issue = 1'b0;
      lio_stb = 1'b0;
      inta_ready = 1'b0; vsync_irq = 1'b0; io_wr = 1'b0; io_rd = 1'b0; ata_block_read = 1'b0; ud_gate = 1'b0;
    end
  endtask
  task automatic do_lio(input wr, input [15:0] a, input [7:0] d);
    begin
      @(negedge clk); idle_bus();
      lio_stb = 1'b1; lio_wr = wr; lio_addr = a; lio_data = d;
    end
  endtask
  task automatic tick(input integer n);
    begin repeat (n) begin @(negedge clk); idle_bus(); end end
  endtask
  task automatic bus_write(input [31:0] a, input [3:0] be, input [31:0] d);
    begin
      @(negedge clk); idle_bus();
      m_valid = 1'b1; m_ready = 1'b1; m_write = 1'b1; m_addr = a; m_be = be; m_wdata = d;
      note_write(a, be, d);
    end
  endtask
  integer iss_n = 0;
  task automatic do_issue(input [15:0] cs, input [31:0] eip);
    begin
      @(negedge clk); idle_bus();
      issue = 1'b1; issue_eip = eip; cpu_cs = cs; cpu_sp = iss_n[15:0] ^ 16'h5A5A; cpu_flags = iss_n[15:0] + 16'h0202;
      iss_n = iss_n + 1;
    end
  endtask

  function automatic inwin(input integer d, input [31:0] a);
    inwin = (d == 0) ? (a >= 32'h0002_FA00 && a < 32'h0002_FC00) : (a >= 32'h0000_8000 && a < 32'h0000_9000);
  endfunction
  localparam integer MAXEV = 12000;
  reg        xe_read [0:1][0:MAXEV-1];
  reg [31:0] xe_addr [0:1][0:MAXEV-1];
  reg [31:0] xe_data [0:1][0:MAXEV-1];
  reg [3:0]  xe_aux  [0:1][0:MAXEV-1];
  integer    nxe [0:1];
  initial begin nxe[0] = 0; nxe[1] = 0; end
  task automatic note_event(input integer w, input r, input [31:0] a, input [3:0] aux, input [31:0] d);
    begin
      if (inwin(w == 0 ? 0 : 3, a) && nxe[w] < MAXEV) begin
        xe_read[w][nxe[w]] = r; xe_addr[w][nxe[w]] = a; xe_data[w][nxe[w]] = d; xe_aux[w][nxe[w]] = aux;
        nxe[w] = nxe[w] + 1;
      end
    end
  endtask
  task automatic note_write(input [31:0] a, input [3:0] be, input [31:0] d);
    begin note_event(0, 1'b0, a, be, d); note_event(1, 1'b0, a, be, d); end
  endtask

  reg [31:0] rq_a [0:63];
  reg [7:0]  rq_n [0:63];
  reg        rq_l [0:63];
  reg [2:0]  rq_b [0:63];
  integer    rq_w = 0, rq_r = 0, rq_beat = 0;
  function automatic [31:0] rdata_of(input [31:0] a);
    rdata_of = (a * 32'h9E3779B1) ^ 32'hA5A5_0001;
  endfunction
  task automatic read_req(input [31:0] a, input [7:0] n, input line);
    begin
      @(negedge clk); idle_bus();
      m_valid = 1'b1; m_ready = 1'b1; m_write = 1'b0; m_addr = a; m_burst = n; m_line = line;
      rq_a[rq_w % 64] = a; rq_n[rq_w % 64] = (n == 8'd0) ? 8'd1 : n; rq_l[rq_w % 64] = line; rq_b[rq_w % 64] = n[2:0];
      rq_w = rq_w + 1;
    end
  endtask
  task automatic read_beat(input with_write, input [31:0] wa, input [31:0] wd);
    reg [31:0] ba;
    begin
      @(negedge clk); idle_bus();
      ba = rq_a[rq_r % 64] + 32'd4 * rq_beat;
      m_resp_valid = 1'b1; m_rdata = rdata_of(ba);
      note_event(0, 1'b1, ba, {rq_l[rq_r % 64], rq_b[rq_r % 64]}, rdata_of(ba));
      note_event(1, 1'b1, ba, {rq_l[rq_r % 64], rq_b[rq_r % 64]}, rdata_of(ba));
      if (with_write) begin
        m_valid = 1'b1; m_ready = 1'b1; m_write = 1'b1; m_addr = wa; m_be = 4'hF; m_wdata = wd;
        note_write(wa, 4'hF, wd);
      end
      rq_beat = rq_beat + 1;
      if (rq_beat == rq_n[rq_r % 64]) begin rq_beat = 0; rq_r = rq_r + 1; end
    end
  endtask

  // ==== CHECKS ====
  integer n, i, j, k, b, t0, ev0, dump_fd;
  reg [8*256-1:0] dump_name;
  integer sum [0:12];
  integer d, o, nsmp, nlow, seqprev, seqoff, gaps, found, nev, lostsum, evdelivered, rep;
  reg [31:0] cyc_prev;
  reg [7:0] seq;
  initial begin
    idle_bus();
    repeat (6) @(negedge clk);

    iss_n = 0;
    for (k = 0; k < 20; k = k + 1) do_issue(16'h0200, 32'h9000 + k);
    bus_write(32'h0000_1000, 4'h4, 32'h1111_1111);
    tick(100);
    if (ncap[2] != 0) fail("the WRITE trigger fired before ARM_S seconds");

    cpu_pe = 1'b1; cpu_vm = 1'b0; cpu_if = 1'b1; cpu_intr = 1'b0; cpu_cs = 16'hF800; cpu_eip = 32'h0000_1234;
    for (i = 0; i < 13; i = i + 1) sum[i] = 0;
    for (n = 0; n < 30000; n = n + 1) begin
      @(negedge clk); idle_bus();
      case (rnd() % 40)
        0: begin inta_ready = 1'b1; inta_vec = 8'h08; sum[0] = sum[0] + 1; end
        1: begin inta_ready = 1'b1; inta_vec = 8'h09; sum[1] = sum[1] + 1; end
        2: begin inta_ready = 1'b1; inta_vec = 8'h0A; sum[2] = sum[2] + 1; end
        3: begin inta_ready = 1'b1; inta_vec = 8'h0B + (rnd() % 5); sum[3] = sum[3] + 1; end
        4: begin inta_ready = 1'b1; inta_vec = 8'h11; sum[4] = sum[4] + 1; end
        5: begin inta_ready = 1'b1; inta_vec = 8'h15; sum[5] = sum[5] + 1; end
        6: begin
             inta_ready = 1'b1;
             case (rnd() % 5) 0: inta_vec = 8'h10; 1: inta_vec = 8'h12; 2: inta_vec = 8'h13; 3: inta_vec = 8'h16; default: inta_vec = 8'h17; endcase
             sum[6] = sum[6] + 1;
           end
        7: begin inta_ready = 1'b1; inta_vec = 8'h14; sum[12] = sum[12] + 1; end
        8: begin inta_ready = 1'b1; inta_vec = 8'h00; end
        9: begin inta_ready = 1'b0; inta_vec = 8'h08; end
        10: begin vsync_irq = 1'b1; sum[7] = sum[7] + 1; end
        11: begin io_wr = 1'b1; io_addr = 16'h0064; sum[8] = sum[8] + 1; end
        12: begin io_wr = 1'b1; io_addr = 16'h0066; end
        13: begin ata_block_read = 1'b1; sum[9] = sum[9] + 1; end
        14: begin io_rd = 1'b1; io_addr = 16'h00A0; sum[10] = sum[10] + 1; end
        15: begin io_rd = 1'b1; io_addr = 16'h00A2; end
        16: begin ud_gate = 1'b1; sum[11] = sum[11] + 1; end
        17: begin ud_gate = 1'b1; sum[11] = sum[11] + 1; end
        default: ;
      endcase
    end
    tick(1500);
    parse(0);
    begin : smp
      integer tot [0:12];
      integer rr;
      for (i = 0; i < 13; i = i + 1) tot[i] = 0;
      nsmp = 0; seqprev = -1; gaps = 0;
      for (rr = 0; rr < nrec[0]; rr = rr + 1) begin
        o = rec_off[0][rr];
        if (cap[0][o+1] == 8'h20 || cap[0][o+1] == 8'h21) begin
          nsmp = nsmp + 1;
          tot[0] = tot[0] + cap[0][o+8];   tot[1] = tot[1] + cap[0][o+9];   tot[2] = tot[2] + cap[0][o+10];
          tot[3] = tot[3] + cap[0][o+11];  tot[4] = tot[4] + cap[0][o+12];  tot[5] = tot[5] + cap[0][o+13];
          tot[6] = tot[6] + cap[0][o+14];  tot[7] = tot[7] + cap[0][o+15];  tot[8] = tot[8] + cap[0][o+16];
          tot[9] = tot[9] + cap[0][o+20];  tot[10] = tot[10] + cap[0][o+22]; tot[12] = tot[12] + cap[0][o+24];
          tot[11] = tot[11] + cap[0][o+27];
          if (f16(0, o+4) !== 16'hF800 || f16(0, o+6) !== 16'h1234) fail("sample CS:IP is not the constant the bench held");
          if (cap[0][o+17] !== 8'h5A || cap[0][o+18] !== 8'h3C || cap[0][o+19] !== 8'h81 || cap[0][o+25] !== 8'hE7 || cap[0][o+26] !== 8'h18)
            fail("sample PIC bytes are not the IMR/IRR/ISR the bench held");
          if (cap[0][o+21] !== 8'hA0) fail($sformatf("sample flags %02x, expected A0 (PE, IF)", cap[0][o+21]));
          if (seqprev >= 0 && cap[0][o+32] != ((seqprev + 1) & 255)) gaps = gaps + 1;
          seqprev = cap[0][o+32];
        end
      end
      for (i = 0; i < 13; i = i + 1)
        if (tot[i] != sum[i]) fail($sformatf("sampler counter %0d sums to %0d over %0d records, the bench drove %0d", i, tot[i], nsmp, sum[i]));
      if (nsmp < 40) fail($sformatf("only %0d samples in 30000 cycles of a 500-clock window", nsmp));
      if (gaps != 0) fail($sformatf("the sample sequence gapped %0d times with nothing skipped", gaps));
    end
    cpu_intr = 1'b1;
    tick(25000);
    cpu_intr = 1'b0;
    parse(4);
    begin : chi
      integer rr, best;
      best = 0;
      for (rr = 0; rr < nrec[4]; rr = rr + 1) begin
        o = rec_off[4][rr];
        if (cap[4][o+23] > best) best = cap[4][o+23];
      end
      if (best < 1 || best > 3) fail($sformatf("INTR-high byte peaked at %0d for a 10,000-cycle window (expected 2)", best));
      if (best >= 1 && best != 2) fail($sformatf("INTR-high byte peaked at %0d, expected 2 (10000>>12)", best));
    end

    for (k = 0; k < 30; k = k + 1) begin
      bus_write(32'h0002_FA00 + 4 * k, (k % 4 == 0) ? 4'hF : (4'h1 << (k % 4)), rnd());
      bus_write(32'h0002_F9FC - 4 * k, 4'hF, rnd());
      bus_write(32'h0002_FC00 + 4 * k, 4'hF, rnd());
    end
    bus_write(32'h0002_FBFC, 4'hF, 32'hCAFE0001);
    bus_write(32'h0002_FA00, 4'hF, 32'hCAFE0002);
    read_req(32'h0002_FA40, 8'd1, 1'b0); tick(3); read_beat(0, 0, 0);
    read_req(32'h0002_FA80, 8'd4, 1'b1); tick(2);
    read_beat(0, 0, 0); read_beat(0, 0, 0); read_beat(0, 0, 0); read_beat(0, 0, 0);
    read_req(32'h0002_FBF8, 8'd4, 1'b1); tick(2);
    for (k = 0; k < 4; k = k + 1) read_beat(0, 0, 0);
    read_req(32'h0001_0000, 8'd4, 1'b1); tick(2);
    for (k = 0; k < 4; k = k + 1) read_beat(0, 0, 0);
    read_req(32'h0002_FA10, 8'd2, 1'b0); read_req(32'h0002_FB00, 8'd1, 1'b0); read_req(32'h0002_FB10, 8'd4, 1'b1);
    tick(4);
    read_beat(0, 0, 0); read_beat(0, 0, 0); read_beat(0, 0, 0);
    for (k = 0; k < 4; k = k + 1) read_beat(0, 0, 0);
    read_req(32'h0002_FA20, 8'd2, 1'b0); tick(2);
    read_beat(1, 32'h0002_FA30, 32'h5555_0001);
    tick(2);
    read_beat(1, 32'h0002_FA34, 32'h5555_0002);
    tick(4000);
    parse(0);
    check_events(0, 0);
    read_req(32'h0002_FA50, 8'd2, 1'b0); tick(2);
    read_beat(1, 32'h0002_FA54, 32'h6666_0001);
    read_beat(1, 32'h0002_FA58, 32'h6666_0002);
    tick(4000);
    parse(0);
    if (count_type(0, 8'h32) != 1) fail($sformatf("two back-to-back collisions produced %0d LOST records, expected 1", count_type(0, 8'h32)));
    else begin : coll
      integer rr2;
      for (rr2 = 0; rr2 < nrec[0]; rr2 = rr2 + 1)
        if (cap[0][rec_off[0][rr2]+1] == 8'h32 && f16(0, rec_off[0][rr2]+6) != 16'd1)
          fail($sformatf("the collision LOST record counts %0d, expected 1", f16(0, rec_off[0][rr2]+6)));
    end

    cpu_eip = 32'h0; iss_n = 0;
    for (k = 0; k < 40; k = k + 1) do_issue(16'h0100, 32'h2000 + k);
    bus_write(32'h0002_FB20, 4'hF, 32'h0000_0007);
    for (k = 0; k < 10; k = k + 1) do_issue(16'h0100, 32'h3000 + k);
    bus_write(32'h0002_FB20, 4'hC, 32'h0000_0000);
    bus_write(32'h0002_FB20, 4'h3, 32'h0000_0000);
    bus_write(32'h0003_D910, 4'hF, 32'hBAD0_BAD0);
    for (k = 0; k < 10; k = k + 1) do_issue(16'h0100, 32'h4000 + k);
    bus_write(32'h0002_FB20, 4'h3, 32'h0000_BEEF);
    for (k = 0; k < 80; k = k + 1) do_issue(16'h0100, 32'h5000 + k);
    tick(300);
    if (ncap[0] != 0 && count_type(0, 8'h43) != 0) fail("the trace dumped after the first stage alone");
    do_issue(16'h0100, 32'h6000);
    t0 = iss_n - 1;
    bus_write(32'h0003_D950, 4'hF, 32'hDEAD_BEEF);
    for (k = 1; k < 40; k = k + 1) do_issue(16'h0100, 32'h6000 + k);
    tick(2000);
    parse(0);
    check_trace(0, 16, 32, 8'h02, 32'h0003_D950, 32'hDEAD_BEEF, 4'hF, t0);

    iss_n = 0;
    for (k = 0; k < 30; k = k + 1) do_issue(16'h1234, 32'h5000 + k);
    for (k = 0; k < 10; k = k + 1) do_issue(16'h4321, 32'h5678);
    do_issue(16'h1234, 32'h5678);
    t0 = iss_n - 1;
    for (k = 0; k < 99; k = k + 1) do_issue(16'h1234, 32'h7000 + k);
    tick(500);
    if (count_type(1, 8'h43) != 0 && ncap[1] != 0) fail("PC trace dumped before the POST-th (100th) issue");
    do_issue(16'h1234, 32'h7000 + 99);
    for (k = 0; k < 20; k = k + 1) do_issue(16'h1234, 32'h8000 + k);
    tick(1000);
    parse(1);
    check_trace(1, 8, 100, 8'h01, 32'h5678, 32'h1234, 4'h0, t0);

    iss_n = 20;
    bus_write(32'h0000_1000, 4'h1, 32'h2222_2222);
    bus_write(32'h0000_1004, 4'h4, 32'h3333_3333);
    tick(100);
    if (ncap[2] != 0) fail("the WRITE trigger fired on a write that does not cover its byte");
    for (k = 0; k < 10; k = k + 1) do_issue(16'h0200, 32'hA000 + k);
    t0 = iss_n - 1;
    bus_write(32'h0000_1000, 4'h4, 32'h4444_4444);
    tick(3);
    for (k = 0; k < 5; k = k + 1) do_issue(16'h0200, 32'hB000 + k);
    tick(1000);
    parse(2);
    check_trace(2, 8, 0, 8'h01, 32'h0000_1000, 32'h4444_4444, 4'h4, t0);

    nxe[1] = 0; en[3] = 1'b0;
    for (k = 0; k < 900; k = k + 1) bus_write(32'h0000_8000 + 4 * (k % 1024), 4'hF, 32'h6000_0000 + k);
    for (rep = 0; rep < 3; rep = rep + 1) begin
      for (k = 0; k < 6; k = k + 1) read_req(32'h0000_8100 + 16 * k, 8'd4, 1'b1);
      for (k = 0; k < 24; k = k + 1) read_beat(0, 0, 0);
    end
    tick(300);
    en[3] = 1'b1;
    for (k = 0; k < 3000; k = k + 1) bus_write(32'h0000_8000 + 4 * (k % 1024), 4'hF, 32'h7000_0000 + k);
    tick(3000);
    en[3] = 1'b0; tick(2000);
    for (k = 0; k < 20000; k = k + 1) begin en[3] = (rnd() % 3 == 0); tick(1); end
    en[3] = 1'b1;
    tick(8000);
    parse(3);
    nev = 0; lostsum = 0; nlow = 0; gaps = 0; seqprev = -1; seqoff = -1;
    for (j = 0; j < nrec[3]; j = j + 1) begin
      o = rec_off[3][j];
      if (cap[3][o+1] == 8'h30 || cap[3][o+1] == 8'h31) nev = nev + 1;
      if (cap[3][o+1] == 8'h32) lostsum = lostsum + f16(3, o+6);
      if (cap[3][o+1] == 8'h21) nlow = nlow + 1;
      if (cap[3][o+1] == 8'h20 || cap[3][o+1] == 8'h21) begin
        if (seqprev >= 0 && cap[3][o+32] != ((seqprev + 1) & 255)) gaps = gaps + 1;
        seqprev = cap[3][o+32];
        if (seqoff < 0) seqoff = (cap[3][o+3] - cap[3][o+32]) & 255;
        else if (((cap[3][o+3] - cap[3][o+32]) & 255) != seqoff)
          fail($sformatf("overrun: sample at %0d is torn (ms %0d with sequence %0d)", o, cap[3][o+3], cap[3][o+32]));
      end
    end
    if (nev + lostsum != nxe[1])
      fail($sformatf("overrun: %0d events delivered + %0d reported lost = %0d, the bench drove %0d", nev, lostsum, nev + lostsum, nxe[1]));
    if (lostsum == 0) fail("overrun: nothing was lost, the load was not an overrun");
    if (nev == 0) fail("overrun: no events survived");
    if (nlow == 0) fail("overrun: no sample was flagged 0x21 after skipped ticks");
    if (gaps == 0) fail("overrun: the sample sequence never gapped although samples were skipped");

    if ($value$plusargs("DBGLOG_OUT=%s", dump_name)) begin
      for (k = 0; k < 4; k = k + 1) begin
        dump_fd = $fopen($sformatf("%0s.%0d", dump_name, k), "wb");
        for (i = 0; i < ncap[k]; i = i + 1) $fwrite(dump_fd, "%c", cap[k][i]);
        $fclose(dump_fd);
      end
    end

    // Synchronous reset equivalence: dirty ug_dirty (snoop+sampler+trace+ser) and uh_dirty (LAST_MS IO trace)
    // mid-operation, assert reset, drain pre-reset ring bytes, release alongside fresh instances, and require
    // byte-for-byte identical output.
    en[6] = 1'b0;
    read_req(32'h0002_FA10, 8'd4, 1'b1);
    read_beat(1, 32'h0002_FA20, 32'hDEAD_0001);
    for (k = 0; k < 8; k = k + 1) bus_write(32'h0002_FA00 + 4 * k, 4'hF, 32'h1111_0000 + k);
    do_lio(1'b1, 16'h0092, 8'hAA);
    do_issue(16'h0300, 32'h0000_0100);
    do_issue(16'h0300, 32'h0000_0101);
    do_lio(1'b1, 16'h0092, 8'hBB);
    do_issue(16'h0300, 32'h0000_0102);
    en[6] = 1'b1;
    tick(3);
    @(negedge clk); idle_bus();
    rst_dirty = 1'b1;
    en[9:6] = 4'b1111;
    tick(2500);
    for (k = 0; k < 20; k = k + 1) begin
      @(negedge clk); idle_bus();
      if (lw[9:6] != 4'b0000) fail($sformatf("reset: log_we stayed asserted while held in reset (%b)", lw[9:6]));
    end
    ncap[6] = 0; ncap[7] = 0; ncap[8] = 0; ncap[9] = 0;
    rq_w = 0; rq_r = 0; rq_beat = 0;
    @(negedge clk); idle_bus();
    rst_dirty = 1'b0; rst_fresh = 1'b0;
    cpu_pe = 1'b1; cpu_vm = 1'b0; cpu_if = 1'b1; cpu_intr = 1'b1; cpu_cs = 16'h0400; cpu_eip = 32'h0000_2222;
    for (k = 0; k < 60; k = k + 1) begin
      @(negedge clk); idle_bus();
      if (k == 5)  begin inta_ready = 1'b1; inta_vec = 8'h08; end
      if (k == 12) begin vsync_irq = 1'b1; end
      if (k == 23) begin io_wr = 1'b1; io_addr = 16'h0064; end
      if (k == 31) begin io_rd = 1'b1; io_addr = 16'h00A0; end
      if (k == 38) begin ata_block_read = 1'b1; end
      if (k == 44) begin ud_gate = 1'b1; end
    end
    cpu_intr = 1'b0;
    bus_write(32'h0002_FA00, 4'hF, 32'hA000_0001);
    bus_write(32'h0002_FA04, 4'h3, 32'hA000_0002);
    read_req(32'h0002_FA40, 8'd2, 1'b0);
    tick(2);
    read_beat(1, 32'h0002_FA08, 32'hA000_0003);
    read_beat(0, 0, 0);
    iss_n = 0;
    for (k = 0; k < 10; k = k + 1) do_issue(16'h1234, 32'h0000_4000 + k);
    do_issue(16'h1234, 32'h0000_5678);
    for (k = 0; k < 6; k = k + 1) do_issue(16'h1234, 32'h0000_6000 + k);
    do_lio(1'b1, 16'h0092, 8'h55);
    for (k = 0; k < 3; k = k + 1) do_issue(16'h0500, 32'h0000_7000 + k);
    tick(2500);
    parse(6); parse(7); parse(8); parse(9);
    begin : rst_chk
      integer m, first_smp;
      if (ncap[6] == 0) fail("reset (ug): post-reset capture is empty");
      if (ncap[6] != ncap[7])
        fail($sformatf("reset (ug): dirty captured %0d bytes vs fresh %0d bytes", ncap[6], ncap[7]));
      for (m = 0; m < ncap[6] && m < ncap[7]; m = m + 1) begin
        if (cap[6][m] !== cap[7][m])
          fail($sformatf("reset (ug): byte %0d mismatch dirty=%02x fresh=%02x", m, cap[6][m], cap[7][m]));
      end
      if (count_type(6, 8'h20) + count_type(6, 8'h21) < 2)
        fail("reset (ug): expected at least 2 post-reset sampler records");
      first_smp = -1;
      for (m = 0; m < nrec[6] && first_smp < 0; m = m + 1)
        if (cap[6][rec_off[6][m]+1] == 8'h20 || cap[6][rec_off[6][m]+1] == 8'h21) first_smp = rec_off[6][m];
      if (first_smp >= 0 && cap[6][first_smp+32] != 8'h00)
        fail($sformatf("reset (ug): first post-reset sample s_seq=%02x, expected 00", cap[6][first_smp+32]));
      if (count_type(6, 8'h30) < 3 || count_type(6, 8'h31) < 2)
        fail("reset (ug): expected post-reset snoop write and read records");
      if (count_type(6, 8'h43) != 8 || count_type(6, 8'h44) != 1)
        fail($sformatf("reset (ug): expected 8 trace + 1 trigger record, got %0d + %0d",
                       count_type(6, 8'h43), count_type(6, 8'h44)));
      if (ncap[8] == 0) fail("reset (uh): post-reset LAST_MS capture is empty");
      if (ncap[8] != ncap[9])
        fail($sformatf("reset (uh): dirty captured %0d bytes vs fresh %0d bytes", ncap[8], ncap[9]));
      for (m = 0; m < ncap[8] && m < ncap[9]; m = m + 1) begin
        if (cap[8][m] !== cap[9][m])
          fail($sformatf("reset (uh): byte %0d mismatch dirty=%02x fresh=%02x", m, cap[8][m], cap[9][m]));
      end
      if (count_type(8, 8'h43) == 0 || count_type(8, 8'h44) != 1)
        fail($sformatf("reset (uh): expected LAST_MS trace + 1 trigger record, got %0d + %0d",
                       count_type(8, 8'h43), count_type(8, 8'h44)));
    end
    en[9:6] = 4'b0000;

    // Direct snoop contract checks:
    // (1) Consecutive ev_pop cycles must advance cleanly without duplicating the FIFO head.
    // (2) Full read queue (8 entries) with coincident accept+response must merge (R4) with 0 loss.
    // (3) >8 outstanding bursty reads must add full beat count to ev_lost, suppress phantom snoop
    //     events on returning dropped beats, and resynchronize cleanly once dropped beats drain.
    begin : snoop_dir_chk
      integer si, scnt;
      reg [31:0] got_addr, got_data;
      @(negedge clk);
      sn_rst = 1'b1; sn_cyc = 32'd1;
      sn_m_valid = 1'b0; sn_m_ready = 1'b0; sn_m_write = 1'b0;
      sn_m_resp_valid = 1'b0; sn_ev_pop = 1'b0; sn_lost_clr = 1'b0;
      repeat (3) @(posedge clk);
      @(negedge clk); sn_rst = 1'b0;

      // (1) Push 4 distinct writes, wait 1 cycle, then pop on 4 consecutive cycles.
      for (si = 0; si < 4; si = si + 1) begin
        @(negedge clk);
        sn_cyc = 32'd10 + si;
        sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b1;
        sn_m_addr = 32'h0002_FA00 + (si * 4);
        sn_m_be = 4'hF; sn_m_wdata = 32'hC000_0000 + si;
        @(posedge clk);
      end
      @(negedge clk);
      sn_m_valid = 1'b0; sn_m_ready = 1'b0; sn_m_write = 1'b0;
      @(posedge clk);
      for (si = 0; si < 4; si = si + 1) begin
        @(negedge clk);
        if (sn_ev_empty) fail($sformatf("snoop_dir pop %0d: FIFO unexpectedly empty", si));
        got_addr = sn_ev_q[67:36];
        got_data = sn_ev_q[31:0];
        if (got_addr !== (32'h0002_FA00 + (si * 4)) || got_data !== (32'hC000_0000 + si))
          fail($sformatf("snoop_dir consecutive ev_pop[%0d]: got addr=%08x data=%08x, want %08x/%08x",
                         si, got_addr, got_data, 32'h0002_FA00 + (si * 4), 32'hC000_0000 + si));
        sn_ev_pop = 1'b1;
        @(posedge clk);
      end
      @(negedge clk); sn_ev_pop = 1'b0;
      @(posedge clk); #1;
      if (!sn_ev_empty) fail("snoop_dir: FIFO not empty after 4 consecutive pops");

      // (2) Full read queue (8 entries) + coincident 9th read accept & 1st response beat.
      for (si = 0; si < 8; si = si + 1) begin
        @(negedge clk);
        sn_cyc = 32'd100 + si;
        sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b0;
        sn_m_addr = 32'h0002_FA10 + (si * 4);
        sn_m_burst = 8'd1; sn_m_line = 1'b0;
        sn_m_resp_valid = 1'b0;
        @(posedge clk);
      end
      // Cycle 9: coincident accept (read #8) and response (beat of read #0).
      @(negedge clk);
      sn_cyc = 32'd108;
      sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b0;
      sn_m_addr = 32'h0002_FA30; sn_m_burst = 8'd1; sn_m_line = 1'b0;
      sn_m_resp_valid = 1'b1; sn_m_rdata = 32'hD000_0000;
      @(posedge clk);
      // Drain remaining 8 responses (reads #1..#8).
      for (si = 1; si < 9; si = si + 1) begin
        @(negedge clk);
        sn_cyc = 32'd108 + si;
        sn_m_valid = 1'b0; sn_m_ready = 1'b0;
        sn_m_resp_valid = 1'b1; sn_m_rdata = 32'hD000_0000 + si;
        @(posedge clk);
      end
      @(negedge clk); sn_m_resp_valid = 1'b0;
      @(posedge clk); #1;
      if (sn_ev_lost !== 16'd0)
        fail($sformatf("snoop_dir full-rq coincident accept+resp lost=%0d, expected 0", sn_ev_lost));
      scnt = 0;
      while (!sn_ev_empty && scnt < 20) begin
        @(negedge clk);
        got_addr = sn_ev_q[67:36];
        got_data = sn_ev_q[31:0];
        if (got_addr !== (32'h0002_FA10 + (scnt * 4)) || got_data !== (32'hD000_0000 + scnt))
          fail($sformatf("snoop_dir full-rq event[%0d]: got addr=%08x data=%08x, want %08x/%08x",
                         scnt, got_addr, got_data, 32'h0002_FA10 + (scnt * 4), 32'hD000_0000 + scnt));
        sn_ev_pop = 1'b1;
        @(posedge clk);
        #1;
        scnt = scnt + 1;
      end
      @(negedge clk); sn_ev_pop = 1'b0;
      if (scnt != 9)
        fail($sformatf("snoop_dir full-rq coincident accept+resp delivered %0d events, expected 9", scnt));

      // (3) True overflow: 8 queued 2-beat reads (16 beats) + 9th 4-beat read (4 dropped beats).
      for (si = 0; si < 8; si = si + 1) begin
        @(negedge clk);
        sn_cyc = 32'd200 + si;
        sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b0;
        sn_m_addr = 32'h0002_FA40 + (si * 8);
        sn_m_burst = 8'd2; sn_m_line = 1'b0;
        sn_m_resp_valid = 1'b0;
        @(posedge clk);
      end
      // 9th read overflows read queue with m_burst=4 -> must lose 4 beats, not 1.
      @(negedge clk);
      sn_cyc = 32'd208;
      sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b0;
      sn_m_addr = 32'h0002_FB00; sn_m_burst = 8'd4; sn_m_line = 1'b1;
      sn_m_resp_valid = 1'b0;
      @(posedge clk);
      @(negedge clk);
      sn_m_valid = 1'b0; sn_m_ready = 1'b0;
      // Return all 16 queued beats + 4 dropped beats = 20 beats.
      for (si = 0; si < 20; si = si + 1) begin
        @(negedge clk);
        sn_cyc = 32'd210 + si;
        sn_m_resp_valid = 1'b1;
        sn_m_rdata = 32'hE000_0000 + si;
        @(posedge clk);
      end
      @(negedge clk); sn_m_resp_valid = 1'b0;
      @(posedge clk); #1;
      if (sn_ev_lost !== 16'd4)
        fail($sformatf("snoop_dir overflow burst=4 ev_lost=%0d, expected 4", sn_ev_lost));
      scnt = 0;
      while (!sn_ev_empty && scnt < 30) begin
        @(negedge clk);
        got_addr = sn_ev_q[67:36];
        got_data = sn_ev_q[31:0];
        if (scnt < 16) begin
          if (got_addr !== (32'h0002_FA40 + (scnt * 4)) || got_data !== (32'hE000_0000 + scnt))
            fail($sformatf("snoop_dir overflow event[%0d]: got %08x/%08x, want %08x/%08x",
                           scnt, got_addr, got_data, 32'h0002_FA40 + (scnt * 4), 32'hE000_0000 + scnt));
        end
        sn_ev_pop = 1'b1;
        @(posedge clk);
        #1;
        scnt = scnt + 1;
      end
      @(negedge clk); sn_ev_pop = 1'b0;
      if (scnt != 16)
        fail($sformatf("snoop_dir overflow delivered %0d events (phantom beats from dropped read!), expected 16", scnt));

      // Post-drain resync: a fresh read after all dropped beats drained works cleanly.
      @(negedge clk);
      sn_lost_clr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      sn_lost_clr = 1'b0;
      sn_cyc = 32'd300;
      sn_m_valid = 1'b1; sn_m_ready = 1'b1; sn_m_write = 1'b0;
      sn_m_addr = 32'h0002_FB80; sn_m_burst = 8'd1; sn_m_line = 1'b0;
      @(posedge clk);
      @(negedge clk);
      sn_m_valid = 1'b0; sn_m_ready = 1'b0;
      sn_m_resp_valid = 1'b1; sn_m_rdata = 32'h1234_ABCD;
      @(posedge clk);
      @(negedge clk); sn_m_resp_valid = 1'b0;
      @(posedge clk);
      @(negedge clk);
      if (sn_ev_empty) fail("snoop_dir post-drain read produced no event");
      else if (sn_ev_q[67:36] !== 32'h0002_FB80 || sn_ev_q[31:0] !== 32'h1234_ABCD)
        fail($sformatf("snoop_dir post-drain read got %08x/%08x, want 0002FB80/1234ABCD",
                       sn_ev_q[67:36], sn_ev_q[31:0]));
      sn_ev_pop = 1'b1;
      @(posedge clk);
      @(negedge clk); sn_ev_pop = 1'b0;
    end

    // LAST_MS != 0 with POST == 0: must capture 0 post-trigger issues (only the 3 pre-trigger issues).
    begin : last0_chk
      integer li, n43, n44, o0;
      reg [31:0] eip0;
      @(negedge clk);
      l0_rst = 1'b1; l0_issue = 1'b0; l0_lio_stb = 1'b0;
      repeat (3) @(posedge clk);
      @(negedge clk); l0_rst = 1'b0; ncap[10] = 0;
      for (li = 0; li < 3; li = li + 1) begin
        @(negedge clk);
        l0_issue = 1'b1; l0_cs = 16'h0600; l0_eip = 32'h0000_0100 + li;
        l0_sp = 16'h1000 + li[15:0]; l0_flags = 16'h0202;
        l0_lio_stb = 1'b0;
        @(posedge clk);
      end
      // Trigger on IO OUT to 0x0092 (no coincident issue), followed immediately on next cycle by post-trigger issues.
      @(negedge clk);
      l0_issue = 1'b0;
      l0_lio_stb = 1'b1; l0_lio_wr = 1'b1; l0_lio_addr = 16'h0092; l0_lio_data = 8'h77;
      @(posedge clk);
      for (li = 0; li < 4; li = li + 1) begin
        @(negedge clk);
        l0_lio_stb = 1'b0;
        l0_issue = 1'b1; l0_cs = 16'h0600; l0_eip = 32'h0000_0200 + li;
        l0_sp = 16'h2000 + li[15:0]; l0_flags = 16'h0202;
        @(posedge clk);
      end
      @(negedge clk); l0_issue = 1'b0; l0_lio_stb = 1'b0;
      tick(600);
      parse(10);
      n43 = count_type(10, 8'h43);
      n44 = count_type(10, 8'h44);
      if (n43 != 3 || n44 != 1)
        fail($sformatf("LAST_MS/POST=0 dumped %0d trace + %0d trigger records, expected 3 + 1", n43, n44));
      for (li = 0; li < nrec[10]; li = li + 1) begin
        o0 = rec_off[10][li];
        if (cap[10][o0+1] == 8'h43) begin
          eip0 = f32(10, o0+6);
          if (eip0 >= 32'h0000_0200)
            fail($sformatf("LAST_MS/POST=0 captured post-trigger issue EIP=%08x", eip0));
        end
      end
    end

    cpu_intr = 1'b1;
    tick(1_300_000);
    cpu_intr = 1'b0;
    tick(10);
    parse(5);
    begin : chi_long
      integer rr, best;
      best = 0;
      for (rr = 0; rr < nrec[5]; rr = rr + 1) begin
        o = rec_off[5][rr];
        if (cap[5][o+23] > best) best = cap[5][o+23];
      end
      if (best != 146) fail($sformatf("INTR-high byte peaked at %0d for a 600,000-cycle window, expected 146 (600000>>12)", best));
    end

    // ==== VERDICT ====
    $display("dbg_cpu: samples %0d, snoop events A %0d / D delivered %0d + lost %0d", nsmp, nxe[0], nev, lostsum);
    if (errors != 0) $fatal(1, "TB_PC9821_DBG_CPU: %0d check(s) failed", errors);
    $display("TB_PC9821_DBG_CPU: PASS");
    $finish;
  end

  function automatic integer count_type(input integer d, input [7:0] t);
    integer i, c;
    begin
      c = 0; i = 0;
      while (i < ncap[d]) begin
        if (cap[d][i] == 8'hA5 && tlen(cap[d][i+1]) != 0) begin
          if (cap[d][i+1] == t) c = c + 1;
          i = i + tlen(cap[d][i+1]);
        end else i = ncap[d];
      end
      count_type = c;
    end
  endfunction

  task automatic check_events(input integer d, input integer w);
    integer rr, o, e, used_n;
    reg [0:MAXEV-1] used;
    reg matched;
    reg [31:0] cyc_last;
    begin
      used = {MAXEV{1'b0}}; used_n = 0; cyc_last = 32'h0;
      for (rr = 0; rr < nrec[d]; rr = rr + 1) begin
        o = rec_off[d][rr];
        if (cap[d][o+1] == 8'h30 || cap[d][o+1] == 8'h31) begin
          matched = 1'b0;
          for (e = 0; e < nxe[w] && !matched; e = e + 1)
            if (!used[e] && xe_read[w][e] == (cap[d][o+1] == 8'h31) && xe_addr[w][e] == f32(d, o+6) &&
                xe_aux[w][e] == cap[d][o+10][3:0] && xe_data[w][e] == f32(d, o+11)) begin
              used[e] = 1'b1; matched = 1'b1; used_n = used_n + 1;
            end
          if (!matched) fail($sformatf("snoop event at %0d (type %02x addr %08x data %08x) is not one the bench drove", o, cap[d][o+1], f32(d, o+6), f32(d, o+11)));
          if (f32(d, o+2) + 32'd2 < cyc_last) fail($sformatf("snoop event at %0d: cycle stamp went backwards (%0d after %0d)", o, f32(d, o+2), cyc_last));
          if (f32(d, o+2) > cyc_last) cyc_last = f32(d, o+2);
        end
      end
      if (used_n != nxe[w]) fail($sformatf("snoop: %0d of the %0d driven in-window events were reported", used_n, nxe[w]));
      if (count_type(d, 8'h32) != 0) fail("snoop: a LOST record appeared in an unloaded run");
    end
  endtask

  task automatic check_trace(input integer d, input integer depth, input integer post, input [7:0] stage,
                             input [31:0] taddr, input [31:0] tdata, input [3:0] tbe, input integer last_pre);
    integer rr, o, idx, want, ntrc, ntrg;
    begin
      ntrc = 0; ntrg = 0;
      for (rr = 0; rr < nrec[d]; rr = rr + 1) begin
        o = rec_off[d][rr];
        if (cap[d][o+1] == 8'h43) begin
          idx = f16(d, o+2);
          if (idx != ntrc) fail($sformatf("trace entry %0d carries index %0d", ntrc, idx));
          want = last_pre + post - depth + 1 + ntrc;
          ntrc = ntrc + 1;
          expect_issue(d, want, f16(d, o+4), f32(d, o+6), f16(d, o+10), f16(d, o+12));
        end
        if (cap[d][o+1] == 8'h44) begin
          ntrg = ntrg + 1;
          if (cap[d][o+2] != {6'd0, stage[1:0]}) fail($sformatf("trigger record of dut %0d: stage %0d, expected %0d", d, cap[d][o+2], stage));
          if (f32(d, o+3) != taddr) fail($sformatf("trigger record of dut %0d: address %08x, expected %08x", d, f32(d, o+3), taddr));
          if (f32(d, o+7) != tdata) fail($sformatf("trigger record of dut %0d: data %08x, expected %08x", d, f32(d, o+7), tdata));
          if (cap[d][o+11][3:0] != tbe) fail($sformatf("trigger record of dut %0d: byte enables %x, expected %x", d, cap[d][o+11][3:0], tbe));
          if (ntrc != depth) fail("the trigger record comes before the last trace entry");
        end
      end
      if (ntrc != depth) fail($sformatf("dut %0d dumped %0d trace entries, expected %0d", d, ntrc, depth));
      if (ntrg != 1) fail($sformatf("dut %0d wrote %0d trigger records, expected 1", d, ntrg));
    end
  endtask

  task automatic expect_issue(input integer d, input integer n, input [15:0] cs, input [31:0] eip,
                              input [15:0] sp, input [15:0] fl);
    reg [15:0] wcs; reg [31:0] weip;
    begin
      case (d)
        0: begin
             wcs = 16'h0100;
             if (n < 40) weip = 32'h2000 + n;
             else if (n < 50) weip = 32'h3000 + (n - 40);
             else if (n < 60) weip = 32'h4000 + (n - 50);
             else if (n < 140) weip = 32'h5000 + (n - 60);
             else weip = 32'h6000 + (n - 140);
           end
        1: begin
             if (n < 30) begin wcs = 16'h1234; weip = 32'h5000 + n; end
             else if (n < 40) begin wcs = 16'h4321; weip = 32'h5678; end
             else if (n == 40) begin wcs = 16'h1234; weip = 32'h5678; end
             else if (n < 141) begin wcs = 16'h1234; weip = 32'h7000 + (n - 41); end
             else begin wcs = 16'h1234; weip = 32'h8000 + (n - 141); end
           end
        default: begin
             wcs = 16'h0200;
             if (n < 20) weip = 32'h9000 + n; else weip = 32'hA000 + (n - 20);
           end
      endcase
      if (cs !== wcs || eip !== weip)
        fail($sformatf("dut %0d trace issue %0d is %04x:%08x, expected %04x:%08x", d, n, cs, eip, wcs, weip));
      if (sp !== ((n[15:0] ^ 16'h5A5A)) || fl !== (n[15:0] + 16'h0202))
        fail($sformatf("dut %0d trace issue %0d carries SP %04x / FLAGS %04x, expected %04x / %04x", d, n, sp, fl, n[15:0] ^ 16'h5A5A, n[15:0] + 16'h0202));
    end
  endtask

  initial begin
    #80_000_000;
    $fatal(1, "the CPU instrument bench did not finish in 80 ms of simulated time");
  end
endmodule
