`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The CRTV request (master IR2), through the real pc9821_crtc and pc9821_interrupts, follows probe2 /VSYNC on the Xe10 (docs/probes/KIT13-XE10-VSYNC.TXT): a handler that re-arms 0x64 and EOIs takes one INT 0Ah per VSYNC pulse (VA); IR2 held in service across three rises with no 0x64 write keeps IRR bit 2 and delivers once at the EOI and not at the next rise (VC hold irr_eoi=85/85 post_eoi=1 next_edge=1); the same with 0x64 written before the EOI clears IRR bit 2 at the write, delivers nothing at the EOI and one at the next rise (VD drop irr_eoi=85/81 post_eoi=0 next_edge=1). The phases replay the probe's vs_hold. And the request rises at the end of the VSYNC pulse, not at its start, as kit 14's /VSYNC3 rows show (docs/probes/KIT14-XE10-VSYNC3.TXT): with IR2 masked and armed at a fall IRR bit 2 is clear at the next rise and set at the fall after it (VG r=0 f=1); a 0x64 write right after the rise leaves IRR bit 2 clear, and the unmask delivers once before the next rise and nothing at it (VE a=b=c=0 n1=1 n2=0); an arm inside the pulse delivers at its end (VH d=-1 del=67 of r1=5412 ticks). A 0x64 write on the cycle an armed fall raises the request keeps both the request and the new arm (RACE). FAIL-FIRST (VSYNC3): the request rose at the pulse's start (VG r=1, VE a=1 n1=0 n2=1, VH d=-1 a frame late). FAIL-FIRST: with IR2 a one-cycle pulse latched in the IRR, VD read IRR bit 2 set after the write, post_eoi=1 and next_edge=2 (the core's docs/probes/core/KIT13-CORE-9511e55a0-s3-VSYNC.TXT). And a 0x64 write withdraws a request latched while IR2 is masked: the request is up 200 ARTIC ticks after the pulse end, IRR bit 2 clears at the write and stays clear, and the unmask delivers nothing, while the same row with no write keeps it and delivers once (docs/probes/KIT15-XE10-VSYNC4.TXT:27, :31, VW200 and VN200).

`default_nettype none

module tb_pc9821_vsync_irq2;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg pixel_ce = 1;
  reg rst_n_sys = 0;

  // The text GDC's own bus stays idle: the default raster runs from reset.
  reg io_wr = 0;
  reg io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire gfx_access_page;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;
  reg [10:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;
  wire vsync_active, disp_on;
  reg  vsync_irq_arm = 1'b0;
  wire vsync_irq;
  wire vsync_edge;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       cfg_seed_reload = 1'b0;
  wire        text_opaque, text_cell;
  wire [11:0] text_colour;
  wire [9:0]  pix_dot;
  wire        pix_h_active, pix_v_active;
  wire        gfx_mode16;
  wire [31:0] gfx_dig;
  wire        pal_wr_en;
  wire [3:0]  pal_wr_idx;
  wire [1:0]  pal_wr_chan;
  wire [3:0]  pal_wr_data;
  wire hs_out, vs_out, de_out;
  wire [9:0]  o_hdot, o_vline, o_htotal, o_vtotal;
  wire [5:0]  o_vbp;
  wire        o_frame_end, o_cfg_pending;
  wire [15:0] o_v_sad;
  wire        o_wk_go;
  wire [9:0]  o_wk_k;
  wire [1:0]  o_wk_bank, jc_rd_bank;
  wire [10:0] gdc_ff2_state;
  wire        gfx_pegc_256;
  reg cg_record_restore = 0;
  wire [15:0] dbg_sad;
  wire  [7:0] dbg_pitch;
  wire        dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;
  wire  [4:0]  cg_win_byte_sel = 5'd0;
  wire         cg_win_rd       = 1'b0;
  wire         cg_win_we       = 1'b0;
  wire  [7:0]  cg_win_din      = 8'h00;
  wire  [7:0]  cg_win_dout;
  wire  [18:0] font_req_addr;
  wire         font_req;
  wire         font_word_valid = 1'b0;
  wire  [31:0] font_word_data  = 32'h0;
  wire         gfx_egc_gate;
  wire         gfx_disp;
  wire cg_rd_hold, cg_win_byte_hold;
  wire gfx_odd_line;
  reg [2:0] boot_order_sel = 3'd0;

  // ==== DUT ====
  pc9821_gdc_text_dut dut (.*);

  reg         p_wr = 0, p_rd = 0;
  reg  [15:0] p_addr = 0;
  reg   [7:0] p_din = 0;
  wire  [7:0] p_dout;
  wire master_cs = (p_addr == 16'h0000) || (p_addr == 16'h0002);
  wire cpu_intr, cpu_inta_ready;
  reg  cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr, dbg_s_imr, dbg_s_isr;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_interrupts #(.SYS_CLOCK_HZ(100_000_000)) irqblk (
      .clk(clk_sys), .reset_n(rst_n_sys), .cpu_reset_n(1'b1),
      .io_wr(p_wr), .io_rd(p_rd), .io_addr(p_addr), .io_din(p_din), .io_dout(p_dout),
      .master_cs(master_cs), .slave_cs(1'b0), .pit_cs(1'b0),
      .keyboard_irq(1'b0), .vsync_irq(vsync_irq), .master_aux_irq(4'b0000), .slave_irq(8'h00),
      .cpu_intr(cpu_intr), .cpu_inta(cpu_inta), .cpu_inta_din(cpu_inta_din), .cpu_inta_ready(cpu_inta_ready),
      .pit_out0(), .pit_out1(), .pit_out2(),
      .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr), .dbg_s_imr(dbg_s_imr), .dbg_s_isr(dbg_s_isr)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  integer errors = 0;

  // ==== STIMULUS ====
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic expect_eq(input integer got, input integer want, input string what);
    begin
      if (got !== want) fail($sformatf("%0s = %0d, the Xe10 reads %0d", what, got, want));
    end
  endtask

  reg bus_lock = 0;
  task automatic pic_write(input [15:0] a, input [7:0] d);
    begin
      while (bus_lock) @(negedge clk_sys);
      bus_lock = 1;
      @(negedge clk_sys); p_addr = a; p_din = d; p_wr = 1;
      @(negedge clk_sys); p_wr = 0;
      bus_lock = 0;
    end
  endtask

  task automatic pic_read(input [15:0] a, output [7:0] d);
    begin
      while (bus_lock) @(negedge clk_sys);
      bus_lock = 1;
      @(negedge clk_sys); p_addr = a; p_rd = 1;
      #1 d = p_dout;
      @(negedge clk_sys); p_rd = 0;
      bus_lock = 0;
    end
  endtask

  // OUT 0x64: pc9821_system decodes the write to a one-cycle vsync_irq_arm.
  task automatic arm64;
    begin
      @(negedge clk_sys); vsync_irq_arm = 1;
      @(negedge clk_sys); vsync_irq_arm = 0;
    end
  endtask

  // probe2 vs_isr: count, re-arm 0x64 before the EOI when vs_rearm, specific EOI 0x62 unless vs_noeoi.
  integer vs_count = 0;
  reg vs_rearm = 0, vs_noeoi = 0, ack_busy = 0;
  reg [7:0] vec;
  always @(negedge clk_sys) begin
    if (rst_n_sys && cpu_intr && !ack_busy) begin
      ack_busy = 1;
      cpu_inta = 1;
      @(negedge clk_sys);
      while (!cpu_inta_ready) @(negedge clk_sys);
      cpu_inta = 0;
      @(negedge clk_sys);
      cpu_inta = 1;
      @(negedge clk_sys);
      while (!cpu_inta_ready) @(negedge clk_sys);
      vec = cpu_inta_din[7:0];
      cpu_inta = 0;
      if (vec !== 8'h0A) fail($sformatf("vector %02x, want 0A (INT 0Ah)", vec));
      vs_count = vs_count + 1;
      if (vs_rearm) arm64;
      if (!vs_noeoi) pic_write(16'h0000, 8'h62);
      ack_busy = 0;
    end
  end

  // vs_wait_edge: the next rise of the VSYNC status (0xA0 bit 5).
  task automatic wait_edge;
    begin
      while (vsync_active) @(negedge clk_sys);
      while (!vsync_active) @(negedge clk_sys);
    end
  endtask

  // vs_settle: far shorter than a frame, long enough for a held request to be taken.
  task automatic settle;
    begin
      repeat (2000) @(negedge clk_sys);
    end
  endtask

  task automatic arm_sync;
    begin
      vs_count = 0;
      arm64;
      wait_edge;
      settle;
      vs_count = 0;
    end
  endtask

  reg [7:0] irr_before, irr_after;
  integer r_pre, r_post, r_next;
  // vs_hold: three rises with IR2 in service, the IRR before and after the optional 0x64 write, then the EOI.
  task automatic vs_hold(input bit drop);
    begin
      vs_noeoi = 1;
      vs_rearm = 1;
      arm_sync;
      repeat (3) wait_edge;
      r_pre = vs_count;
      vs_rearm = 0;
      vs_noeoi = 0;
      pic_write(16'h0000, 8'h0A);
      pic_read(16'h0000, irr_before);
      if (drop) arm64;
      repeat (4) @(negedge clk_sys);
      pic_read(16'h0000, irr_after);
      pic_write(16'h0000, 8'h62);
      settle;
      r_post = vs_count;
      wait_edge;
      settle;
      r_next = vs_count;
    end
  endtask

  // ==== CHECKS ====
  integer k;
  initial begin
    repeat (8) @(negedge clk_sys);
    rst_n_sys = 1;
    // ICW1-4 as the ITF writes them (BANK4@0x4BB1-0x4BC3); IMR with only IR2 open.
    pic_write(16'h0000, 8'h11);
    pic_write(16'h0002, 8'h08);
    pic_write(16'h0002, 8'h80);
    pic_write(16'h0002, 8'h1D);
    pic_write(16'h0002, 8'hFB);

    // Phase A.
    vs_noeoi = 0;
    vs_rearm = 1;
    arm_sync;
    for (k = 0; k < 4; k = k + 1) wait_edge;
    settle;
    expect_eq(vs_count, 4, "VA irqs over 4 rises");

    // Phase C.
    vs_hold(1'b0);
    expect_eq(irr_before[2], 1, "VC IRR bit 2 before");
    expect_eq(irr_after[2], 1, "VC IRR bit 2 after");
    expect_eq(r_pre, 0, "VC irqs_pre_eoi");
    expect_eq(r_post, 1, "VC irqs_post_eoi");
    expect_eq(r_next, 1, "VC irqs_next_edge");

    // Phase D.
    vs_hold(1'b1);
    expect_eq(irr_before[2], 1, "VD IRR bit 2 before the 0x64 write");
    expect_eq(irr_after[2], 0, "VD IRR bit 2 after the 0x64 write");
    expect_eq(r_pre, 0, "VD irqs_pre_eoi");
    expect_eq(r_post, 0, "VD irqs_post_eoi");
    expect_eq(r_next, 1, "VD irqs_next_edge");

    // VSYNC3 (docs/probes/KIT14-XE10-VSYNC3.TXT): the armed request rises at the end of the VSYNC pulse, about 100
    // ARTIC ticks after the 0xA0 bit 5 rise, not at the rise.
    vs_rearm = 0;
    vs_noeoi = 0;
    // VG, IR2 masked, armed at a fall: docs/probes/KIT14-XE10-VSYNC3.TXT:29 `X VSYNC3 VG r=00000000 f=11111111`
    pic_write(16'h0002, 8'hFF);
    pic_write(16'h0000, 8'h0A);
    wait_edge;
    while (vsync_active) @(negedge clk_sys);
    arm64;
    while (!vsync_active) @(negedge clk_sys);
    pic_read(16'h0000, irr_before);
    while (vsync_active) @(negedge clk_sys);
    repeat (4) @(negedge clk_sys);
    pic_read(16'h0000, irr_after);
    expect_eq(irr_before[2], 0, "VG IRR bit 2 at the rise");
    expect_eq(irr_after[2], 1, "VG IRR bit 2 at the fall");
    // VE: docs/probes/KIT14-XE10-VSYNC3.TXT:27 `X VSYNC3 VE a=00000000 b=00000000 c=00000000 n1=11111111 n2=00000000`
    arm64;
    wait_edge;
    while (vsync_active) @(negedge clk_sys);
    arm64;
    while (!vsync_active) @(negedge clk_sys);
    pic_read(16'h0000, irr_before);
    arm64;
    repeat (2000) @(negedge clk_sys);
    pic_read(16'h0000, irr_after);
    expect_eq(irr_before[2], 0, "VE IRR bit 2 at the rise (a)");
    expect_eq(irr_after[2], 0, "VE IRR bit 2 20 us after the 0x64 write (c)");
    // The Xe10's n1 window (1 ms) holds the pulse's end and its n2 window (0.2 ms) ends inside the next pulse.
    vs_count = 0;
    pic_write(16'h0002, 8'hFB);
    while (vsync_active) @(negedge clk_sys);
    settle;
    expect_eq(vs_count, 1, "VE deliveries over 1 ms after the unmask (n1)");
    vs_count = 0;
    wait_edge;
    repeat (20) @(negedge clk_sys);
    expect_eq(vs_count, 0, "VE deliveries up to 0.2 ms after the next rise (n2)");
    while (vsync_active) @(negedge clk_sys);
    settle;
    // VH d=-1, armed inside the pulse, is delivered at its end, not a frame later (r1):
    // docs/probes/KIT14-XE10-VSYNC3.TXT:31 `X VSYNC3 VH d=-1 pre=010000 n=010101 del=67,67,67 r1=5411,5413,5412`
    wait_edge;
    repeat (20) @(negedge clk_sys);
    vs_count = 0;
    arm64;
    while (vsync_active) @(negedge clk_sys);
    k = 0;
    while (vs_count == 0 && k < 200) begin @(negedge clk_sys); k = k + 1; end
    if (k >= 200) fail("VH d=-1: no delivery at the end of the pulse the arm was written in");
    settle;

    // VSYNC4: a 0x64 write withdraws a request latched while IR2 is masked; with no write it stays.
    // docs/probes/KIT15-XE10-VSYNC4.TXT:27 `X VSYNC4 VW200 a=11111111 b=00000000 c=00000000 d=00000000 n1=00000000 to=0`
    // and :31 `X VSYNC4 VN200 a=11111111 b=11111111 c=11111111 d=11111111 n1=11111111 to=0`: armed at a fall, the
    // next pulse's end raises the request; 200 ARTIC ticks (65100 clocks) later a, the write, b, c 7 ticks later,
    // then the unmask with d and n1.
    for (k = 0; k < 2; k = k + 1) begin : vsync4
      reg [7:0] ra, rb, rc;
      pic_write(16'h0002, 8'hFF);
      wait_edge;
      while (vsync_active) @(negedge clk_sys);
      arm64;
      while (!vsync_active) @(negedge clk_sys);
      while (vsync_active) @(negedge clk_sys);
      repeat (65100) @(negedge clk_sys);
      pic_read(16'h0000, ra);
      if (k == 0) arm64;
      pic_read(16'h0000, rb);
      repeat (2279) @(negedge clk_sys);
      pic_read(16'h0000, rc);
      vs_count = 0;
      pic_write(16'h0002, 8'hFB);
      repeat (100000) @(negedge clk_sys);
      expect_eq(ra[2], 1, k == 0 ? "VW200 a" : "VN200 a");
      expect_eq(rb[2], k, k == 0 ? "VW200 b: the 0x64 write withdrew the masked request" : "VN200 b");
      expect_eq(rc[2], k, k == 0 ? "VW200 c" : "VN200 c");
      expect_eq(vs_count, k, k == 0 ? "VW200 n1: nothing delivered at the unmask" : "VN200 n1");
    end
    pic_write(16'h0002, 8'hFB);
    settle;

    // RACE: a 0x64 write on the very cycle the armed edge raises the request (R4: set wins, request delivered).
    vs_rearm = 0;
    vs_noeoi = 0;
    vs_count = 0;
    arm64;
    while (!vsync_irq) @(negedge clk_sys);
    vsync_irq_arm = 1;
    @(negedge clk_sys); vsync_irq_arm = 0;
    if (!vsync_irq) fail("RACE: the 0x64 write on the fall dropped the request");
    settle;
    if (vs_count !== 1) fail($sformatf("RACE: expected 1 delivery after fall+0x64 race, got %0d", vs_count));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_VSYNC_IRQ2: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_VSYNC_IRQ2: FAIL (%0d errors)", errors);
  end

  initial begin
    repeat (40_000_000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_VSYNC_IRQ2: TIMEOUT");
  end
endmodule

`default_nettype wire
