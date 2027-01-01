`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_EGC_MASK_PATTERN:
// The EGC's mask register and its fgbg colour-quad / pattern selection, driven directly at the pc9821_egc D1 port, against NP2kai's egc_writebyte / egc_writeword: the mask register's byte-lane placement on the addressed lane (full, partial and zero masks merged into the destination byte-by-byte), the fgbg&0x6000 fgc/bgc quads expanded per plane from the fg/bg low nibble (both bytes of a word fill, on every plane), the fgbg-selected pattern register as a colour source, and the srcmask NP2kai's EGCOPE_SHIFTB ANDs on the BYTE path at ope 0x1000 under fgbg 0x0000 (the 0x2000/0x4000 quads take no srcmask there). Section J replays XE10D /ESHFT's 24 word-feed rows (docs/probes/KIT14-XE10-ESHFT.TXT:29-52: ope 28F0, srcbit 8-15 ascending and sft bit 12 descending), all 48 destination bytes of each row as captured. Four rows follow the Xe10 over NP2kai: a BYTE store under selector 00 at ope 1200 or 1000 stores the pattern register's byte, as the word path (docs/probes/KIT14-XE10-PWD.TXT:29-30, rows PWD 05 and PWD0 0B; MAME egc_blit_w), not the shifter; a WORD store at ope 1000 under the reserved fgbg selector 11 (0x6000) writes the FG colour, not the pattern register (docs/probes/XAUTO2-XE10-GVST.TXT:65, row G11: FG 9 gives planes 0-2 FFFF/0000/0000 over a pattern of 0809/4849/8889); and a BYTE store at 0x0F0B under ope 1200 (PWB, :31) or a byte compare read there under ope 3100 (PRB, :33) loads the whole aligned word 0A0B/4A4B/8A8B into the pattern register, where NP2kai loads the one byte (08 0B, the PW8 load's low half kept). Section K is FAIL-FIRST, XE15D /BS11 (docs/probes/KIT15-XE10-BS11.TXT:45-53): a BYTE store at ope 1400 under the reserved selector 11 stores FG 9's planes FF/00/00/FF with the whole mask register, as selector 10 does, where NP2kai and the old core stored the shifter byte (F0, 0F); rows E1 and E3 follow the same rule.
//
// Expected values: NP2kai mem/memegc.c egc_writebyte/egc_writeword and io/egc.c maskword[]; the shifter stays at sft = 0.

`default_nettype none

module tb_pc9821_egc_mask_pattern;
  `timescale 1ns/1ps
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;


  reg [15:0] reg_access = 16'hFFF0;
  reg [15:0] reg_fgbg   = 16'h00FF;
  reg [15:0] reg_ope    = 16'h0000;
  reg [15:0] reg_fg     = 16'h0000;
  reg [15:0] reg_mask   = 16'hFFFF;
  reg [15:0] reg_bg     = 16'h0000;
  reg [15:0] reg_sft    = 16'h0000;
  reg [15:0] reg_leng   = 16'h000F;
  reg        reg_shift_we = 1'b0;


  reg         cpu_page = 1'b0;
  reg [14:0]  cpu_offset = 15'd0;
  reg [1:0]   cpu_plane = 2'd0;
  reg [31:0]  cpu_din = 32'd0;
  reg [3:0]   cpu_be = 4'hF;
  reg         cpu_valid = 1'b0, cpu_write = 1'b0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  wire        dbg_busy;


  wire        cl_valid, cl_write, cl_burst;
  wire [15:0] cl_addr;
  wire [31:0] cl_wdata;
  wire [3:0]  cl_wbe;
  wire [63:0] cl_wdata2;
  reg  [31:0] cl_rdata;
  reg         cl_done;
  reg         cl_ready;

  // ==== DUT ====
  pc9821_egc dut (
      .clk(clk), .reset(reset),
      .reg_access(reg_access), .reg_fgbg(reg_fgbg), .reg_ope(reg_ope),
      .reg_fg(reg_fg), .reg_mask(reg_mask), .reg_bg(reg_bg),
      .reg_sft(reg_sft), .reg_leng(reg_leng), .reg_shift_we(reg_shift_we),
      .cpu_page(cpu_page), .cpu_offset(cpu_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_valid(cpu_valid),
      .cpu_write(cpu_write), .cpu_dout(cpu_dout), .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .cl_valid(cl_valid), .cl_ready(cl_ready), .cl_write(cl_write),
      .cl_addr(cl_addr), .cl_wdata(cl_wdata), .cl_wbe(cl_wbe),
      .cl_burst(cl_burst), .cl_wdata2(cl_wdata2),
      .cl_rdata(cl_rdata), .cl_done(cl_done),
      .dbg_busy(dbg_busy), .dbg_egc_txn(), .dbg_egc_unit()
  );


  localparam integer PLANE_LEN = 32768;
  reg [7:0] pmem [0:4*PLANE_LEN-1];

  reg [14:0] rd_off;
  reg [1:0]  rd_last;
  reg        rd_busy;
  reg [31:0] rd_word;
  reg        cl_done_r;
  reg        wr_pending;

  assign cl_ready = !rd_busy;
  assign cl_done  = cl_done_r;
  assign cl_rdata = rd_word;

  function [1:0] last_col(input [3:0] be);
    integer i;
    begin
      last_col = 2'd0;
      for (i = 0; i < 4; i = i + 1) if (be[i]) last_col = i[1:0];
    end
  endfunction

  always @(posedge clk) begin
    cl_done_r <= 1'b0;
    if (reset) begin
      rd_busy <= 1'b0; rd_off <= 15'd0; rd_last <= 2'd0; rd_word <= 32'd0;
      wr_pending <= 1'b0;
    end else begin
      if (cl_valid && cl_ready) begin
        if (cl_write) begin
          for (integer q = 0; q < 4; q = q + 1) begin
            if (cl_wbe[q])
              pmem[q*PLANE_LEN + cl_addr[14:0]] <= cl_wdata[{q, 3'b000} +: 8];

            if (cl_burst && cl_wbe[q])
              pmem[q*PLANE_LEN + cl_addr[14:0] + 1] <= cl_wdata2[32 + {q, 3'b000} +: 8];
          end

          wr_pending <= !cl_burst;
        end else begin
          rd_off  <= cl_addr[14:0];
          rd_last <= last_col(cl_wbe);
          rd_busy <= 1'b1;
        end
      end else if (rd_busy) begin
        rd_word  <= {pmem[3*PLANE_LEN + rd_off], pmem[2*PLANE_LEN + rd_off],
                     pmem[1*PLANE_LEN + rd_off], pmem[0*PLANE_LEN + rd_off]};
        cl_done_r <= 1'b1;
        if (rd_off[1:0] == rd_last) rd_busy <= 1'b0;
        else rd_off <= rd_off + 1'b1;
      end
      if (wr_pending) begin
        cl_done_r <= 1'b1;
        wr_pending <= 1'b0;
      end
    end
  end


  integer mismatches = 0;
  integer cases = 0;

  task automatic chk(input [8*48-1:0] name, input integer p, input integer off, input [7:0] exp);
    begin
      cases = cases + 1;
      if (pmem[p*PLANE_LEN + off] !== exp) begin
        $display("MISMATCH %0s: plane %0d off 0x%03x = 0x%02x, NP2kai = 0x%02x",
                 name, p, off, pmem[p*PLANE_LEN + off], exp);
        mismatches = mismatches + 1;
      end else begin
        $display("ok       %0s: plane %0d off 0x%03x = 0x%02x", name, p, off, exp);
      end
    end
  endtask

  task automatic preload(input integer off, input [7:0] v);
    integer p, q;
    begin
      for (p = 0; p < 4; p = p + 1)
        for (q = 0; q < 4; q = q + 1) pmem[p*PLANE_LEN + off + q] = v;
    end
  endtask

  task automatic poke(input integer p, input integer off, input [7:0] v);
    begin
      pmem[p*PLANE_LEN + off] = v;
    end
  endtask

  // NP2kai io/egc.c maskword[]: plane p = 0xFF iff bit p of the colour nibble.
  task automatic chk_quad_word(input [8*48-1:0] name, input integer off, input [3:0] colour);
    integer p;
    begin
      for (p = 0; p < 4; p = p + 1) begin
        chk(name, p, off,     colour[p] ? 8'hFF : 8'h00);
        chk(name, p, off + 1, colour[p] ? 8'hFF : 8'h00);
      end
    end
  endtask

  // ==== STIMULUS ====

  task automatic begin_case(input [15:0] access, input [15:0] fgbg, input [15:0] ope,
                            input [15:0] fg, input [15:0] bg, input [15:0] mask,
                            input [15:0] sft, input [15:0] leng);
    begin
      reset = 1'b1; reg_shift_we = 1'b0;
      reg_access = access; reg_fgbg = fgbg; reg_ope = ope;
      reg_fg = fg; reg_bg = bg; reg_mask = mask;
      reg_sft = 16'd0; reg_leng = 16'h000F;
      repeat (3) @(posedge clk);
      reset = 1'b0;
      repeat (2) @(posedge clk);
      @(negedge clk);
      reg_sft = sft; reg_leng = leng; reg_shift_we = 1'b1;
      @(negedge clk);
      reg_shift_we = 1'b0;
    end
  endtask

  task automatic set_ope_fgbg(input [15:0] ope, input [15:0] fgbg);
    begin
      @(negedge clk);
      reg_ope = ope; reg_fgbg = fgbg;
    end
  endtask

  task automatic cpu_do(input [14:0] off, input [1:0] plane, input [31:0] din,
                        input [3:0] be, input wr, output [31:0] dout);
    begin
      @(negedge clk);
      cpu_offset = off; cpu_plane = plane; cpu_din = din; cpu_be = be;
      cpu_write = wr; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'h0;
      if (!wr) begin
        while (!cpu_resp_valid) @(negedge clk);
        #1; dout = cpu_dout;
      end
      @(negedge clk);
      while (dbg_busy) @(negedge clk);
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic byte_write(input [14:0] off, input [1:0] lane, input [7:0] data);
    reg [31:0] dummy;
    begin
      cpu_do(off, 2'd0, {24'd0, data} << {lane, 3'b000}, 4'b0001 << lane, 1'b1, dummy);
    end
  endtask

  task automatic word_write(input [31:0] din, input [3:0] be, input [14:0] off);
    reg [31:0] dummy;
    begin
      cpu_do(off, 2'd0, din, be, 1'b1, dummy);
    end
  endtask

  task automatic word_read(input [14:0] off, input [1:0] plane, input [3:0] be);
    reg [31:0] dummy;
    begin
      cpu_do(off, plane, 32'd0, be, 1'b0, dummy);
    end
  endtask

  // ==== CHECKS ====
  integer p;
  initial begin : run
    for (integer k = 0; k < 4*PLANE_LEN; k = k + 1) pmem[k] = 8'h00;

    // NP2kai egc_writebyte (mem/memegc.c): default ope sets mask2 = egc.mask (not ANDed with srcmask); mem = (mem & ~mask2._b[addr&1]) | (data & mask2._b[addr&1]).

    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A1 mask-FFFF lane0", p, 15'h0000, 8'hA5);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'h00FF, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A2 mask-00FF lane0", p, 15'h0000, 8'hA5);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'h0000, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A3 mask-0000 lane0", p, 15'h0000, 8'h11);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFF00, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd1, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A4 mask-FF00 lane1", p, 15'h0001, 8'hA5);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'h00FF, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd1, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A5 mask-00FF lane1", p, 15'h0001, 8'h11);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'h000F, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A6 mask-000F lane0", p, 15'h0000, 8'h15);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'h0F00, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd3, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("A7 mask-0F00 lane3", p, 15'h0003, 8'h15);


    begin_case(16'hFFF2, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0000, 8'h11);
    byte_write(15'h0000, 2'd0, 8'hA5);
    chk("A8 plane0 enabled",  0, 15'h0000, 8'hA5);
    chk("A8 plane1 disabled", 1, 15'h0000, 8'h11);
    chk("A8 plane2 enabled",  2, 15'h0000, 8'hA5);
    chk("A8 plane3 enabled",  3, 15'h0000, 8'hA5);

    // NP2kai egc_opew (mem/memegc.c) case 0x1000: egc.bgc for fgbg&0x6000 == 0x2000, egc.fgc for 0x4000; quads are maskword[colour&15]; mask2 = egc.mask & egc.srcmask.

    begin_case(16'hFFF0, 16'h2000, 16'h1000, 16'd0, 16'h0005, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk_quad_word("B1 bgc=5", 15'h0100, 4'h5);


    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h000A, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk_quad_word("B2 fgc=A", 15'h0100, 4'hA);


    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h000F, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk_quad_word("B3 fgc=F", 15'h0100, 4'hF);


    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h0009, 16'd0, 16'hFF00, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk("B4 fgc=9 maskFF00 p0 low",  0, 15'h0100, 8'h11);
    chk("B4 fgc=9 maskFF00 p1 low",  1, 15'h0100, 8'h11);
    chk("B4 fgc=9 maskFF00 p2 low",  2, 15'h0100, 8'h11);
    chk("B4 fgc=9 maskFF00 p3 low",  3, 15'h0100, 8'h11);
    chk("B4 fgc=9 maskFF00 p0 high", 0, 15'h0101, 8'hFF);
    chk("B4 fgc=9 maskFF00 p1 high", 1, 15'h0101, 8'h00);
    chk("B4 fgc=9 maskFF00 p2 high", 2, 15'h0101, 8'h00);
    chk("B4 fgc=9 maskFF00 p3 high", 3, 15'h0101, 8'hFF);


    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h0001, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk_quad_word("B5 fgc=1", 15'h0100, 4'h1);


    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h0008, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0100, 8'h11);
    word_write(32'h0000_0000, 4'b0011, 15'h0100);
    chk_quad_word("B6 fgc=8", 15'h0100, 4'h8);

    // NP2kai egc_opeb (mem/memegc.c) case 0x1000: mask2 = egc.mask, no srcmask AND.

    begin_case(16'hFFF0, 16'h4000, 16'h1000, 16'h0009, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    byte_write(15'h0200, 2'd0, 8'hA5);
    chk("C1 fgc=9 byte p0", 0, 15'h0200, 8'hFF);
    chk("C1 fgc=9 byte p1", 1, 15'h0200, 8'h00);
    chk("C1 fgc=9 byte p2", 2, 15'h0200, 8'h00);
    chk("C1 fgc=9 byte p3", 3, 15'h0200, 8'hFF);


    begin_case(16'hFFF0, 16'h2000, 16'h1000, 16'd0, 16'h0006, 16'hFF00, 16'd0, 16'h000F);
    byte_write(15'h0200, 2'd1, 8'hA5);
    chk("C2 bgc=6 lane1 p0", 0, 15'h0201, 8'h00);
    chk("C2 bgc=6 lane1 p1", 1, 15'h0201, 8'hFF);
    chk("C2 bgc=6 lane1 p2", 2, 15'h0201, 8'hFF);
    chk("C2 bgc=6 lane1 p3", 3, 15'h0201, 8'h00);


    begin_case(16'hFFF0, 16'h2000, 16'h1000, 16'd0, 16'h0006, 16'h000F, 16'd0, 16'h000F);
    preload(15'h0200, 8'h11);
    byte_write(15'h0200, 2'd0, 8'hA5);
    chk("C3 bgc=6 mask000F p0", 0, 15'h0200, 8'h10);
    chk("C3 bgc=6 mask000F p1", 1, 15'h0200, 8'h1F);
    chk("C3 bgc=6 mask000F p2", 2, 15'h0200, 8'h1F);
    chk("C3 bgc=6 mask000F p3", 3, 15'h0200, 8'h10);

    // Selector 00 on the byte path stores the pattern register's byte, as the word path does, with or without
    // ope[10] (docs/probes/KIT14-XE10-PWD.TXT:29-30, case I below; MAME pc9801_v.cpp egc_blit_w `out = pat`).
    // NP2kai's egc_opeb stores the shifter there (0x5A). The pattern register is 0000 out of reset.
    begin_case(16'hFFF0, 16'h00FF, 16'h1400, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    preload(15'h0300, 8'h11);
    byte_write(15'h0300, 2'd0, 8'h5A);
    for (p = 0; p < 4; p = p + 1) chk("D1 pat SHIFT byte", p, 15'h0300, 8'h00);

    set_ope_fgbg(16'h1000, 16'h00FF);
    preload(15'h0304, 8'h11);
    byte_write(15'h0304, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("D2 patnoSHIFT byte", p, 15'h0304, 8'h00);

    // A leng=0 word write leaves srcmask = 0x0080 (egcsftw_upn0, mem/memegc.c). Under fgbg 0x6000 a byte store
    // takes FG (here 0) with the whole mask register, as 0x4000 does (section K, XE15D /BS11); NP2kai takes its
    // default and stores the shifter under srcmask, 7F. Selector 00 (E2) keeps the srcmask.
    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'd0);
    word_write(32'h0000_0000, 4'b0011, 15'h0400);
    preload(15'h0404, 8'hFF);
    set_ope_fgbg(16'h1000, 16'h6000);
    byte_write(15'h0404, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("E1 fgbg6000 byte", p, 15'h0404, 8'h00);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'd0);
    word_write(32'h0000_0000, 4'b0011, 15'h0400);
    preload(15'h0404, 8'hFF);
    set_ope_fgbg(16'h1000, 16'h00FF);
    byte_write(15'h0404, 2'd0, 8'hA5);
    for (p = 0; p < 4; p = p + 1) chk("E2 fgbg0000 byte", p, 15'h0404, 8'h7F);


    begin_case(16'hFFF0, 16'h00FF, 16'h0000, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'd0);
    word_write(32'h0000_0000, 4'b0011, 15'h0400);
    preload(15'h0408, 8'hFF);
    set_ope_fgbg(16'h1000, 16'h6000);
    byte_write(15'h0408, 2'd0, 8'h00);
    for (p = 0; p < 4; p = p + 1) chk("E3 fgbg6000 mask", p, 15'h0408, 8'h00);

    // PLOAD_R loads the SELECTED PAT plane only (PC98_EGC_CONFORMANCE v1.3 README, RD02_PAT_S0..S3, docs/probes/egc-conformance); NP2kai latches all four from one read. Four selected reads set up the quad.
    // ============================================================
    begin_case(16'hFFF0, 16'h00FF, 16'h3100, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    poke(0, 15'h0500, 8'h22); poke(0, 15'h0501, 8'h11);
    poke(1, 15'h0500, 8'h44); poke(1, 15'h0501, 8'h33);
    poke(2, 15'h0500, 8'h66); poke(2, 15'h0501, 8'h55);
    poke(3, 15'h0500, 8'h88); poke(3, 15'h0501, 8'h77);
    for (p = 0; p < 4; p = p + 1) begin
      set_ope_fgbg(16'h3100, {6'h00, p[1:0], 6'h00, p[1:0]});
      word_read(15'h0500, 2'd0, 4'b0011);
    end
    set_ope_fgbg(16'h3100, 16'h00FF);

    set_ope_fgbg(16'h1000, 16'h00FF);
    word_write(32'h0000_0000, 4'b0011, 15'h0600);
    chk("F1 patreg p0 lo", 0, 15'h0600, 8'h22);
    chk("F1 patreg p0 hi", 0, 15'h0601, 8'h11);
    chk("F1 patreg p1 lo", 1, 15'h0600, 8'h44);
    chk("F1 patreg p1 hi", 1, 15'h0601, 8'h33);
    chk("F1 patreg p2 lo", 2, 15'h0600, 8'h66);
    chk("F1 patreg p2 hi", 2, 15'h0601, 8'h55);
    chk("F1 patreg p3 lo", 3, 15'h0600, 8'h88);
    chk("F1 patreg p3 hi", 3, 15'h0601, 8'h77);

    // fgbg 0x6000: the word takes the FG colour (0 here), not the pattern register NP2kai writes
    // (memegc.c:1057-1065): the Xe10's G11 row, docs/probes/XAUTO2-XE10-GVST.TXT:65 (case H1 below).
    set_ope_fgbg(16'h1000, 16'h6000);
    word_write(32'h0000_0000, 4'b0011, 15'h0620);
    chk("F2 fgbg6000 FG p0 lo", 0, 15'h0620, 8'h00);
    chk("F2 fgbg6000 FG p0 hi", 0, 15'h0621, 8'h00);
    chk("F2 fgbg6000 FG p3 hi", 3, 15'h0621, 8'h00);

    // NP2kai egc_writeword latches patreg from the destination before egc_opew runs.
    begin_case(16'hFFF0, 16'h00FF, 16'h1200, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
    poke(0, 15'h0700, 8'h0A); poke(0, 15'h0701, 8'h0B);
    poke(1, 15'h0700, 8'h0C); poke(1, 15'h0701, 8'h0D);
    poke(2, 15'h0700, 8'h0E); poke(2, 15'h0701, 8'h0F);
    poke(3, 15'h0700, 8'h1A); poke(3, 15'h0701, 8'h1B);
    word_write(32'h0000_0000, 4'b0011, 15'h0700);

    chk("F3 memwrite dst p0 lo", 0, 15'h0700, 8'h0A);
    chk("F3 memwrite dst p0 hi", 0, 15'h0701, 8'h0B);
    chk("F3 memwrite dst p1 hi", 1, 15'h0701, 8'h0D);
    chk("F3 memwrite dst p3 lo", 3, 15'h0700, 8'h1A);
    chk("F3 memwrite dst p3 hi", 3, 15'h0701, 8'h1B);
    set_ope_fgbg(16'h1000, 16'h00FF);
    word_write(32'h0000_0000, 4'b0011, 15'h0720);
    chk("F3 memwrite p0 lo", 0, 15'h0720, 8'h0A);
    chk("F3 memwrite p0 hi", 0, 15'h0721, 8'h0B);
    chk("F3 memwrite p1 lo", 1, 15'h0720, 8'h0C);
    chk("F3 memwrite p2 hi", 2, 15'h0721, 8'h0F);
    chk("F3 memwrite p3 lo", 3, 15'h0720, 8'h1A);
    chk("F3 memwrite p3 hi", 3, 15'h0721, 8'h1B);

    // XE10L /GVST EGC G11 (docs/probes/XAUTO2-XE10-GVST.TXT:65, GVSTS/GVSTS2 and run 1 alike;
    // sec_gvst.inc gs_xg3): FG 9, BG 6, fgbg 60FF (the reserved selector 11), ope 1000, a word store at
    // 0x0F04: planes 0-2 read FFFF/0000/0000, FG 9's planes (the G10 row reads the same), not the
    // pattern register 0809/4849/8889 the fill and a load from 0x0F08 leave.
    begin_case(16'hFFF0, 16'h00FF, 16'h1200, 16'h0009, 16'h0006, 16'hFFFF, 16'd0, 16'h000F);
    for (p = 0; p < 4; p = p + 1)
      for (integer i = 0; i < 16; i = i + 1) poke(p, 15'h0F00 + i, (p == 3) ? 8'hFF : (8'h40 * p + i));
    word_write(32'h0000_0FF0, 4'b0011, 15'h0F08);
    set_ope_fgbg(16'h1000, 16'h60FF);
    word_write(32'h0000_0FF0, 4'b0011, 15'h0F04);
    chk("H1 fgbg 11 word p0 lo", 0, 15'h0F04, 8'hFF);
    chk("H1 fgbg 11 word p0 hi", 0, 15'h0F05, 8'hFF);
    chk("H1 fgbg 11 word p1 lo", 1, 15'h0F04, 8'h00);
    chk("H1 fgbg 11 word p1 hi", 1, 15'h0F05, 8'h00);
    chk("H1 fgbg 11 word p2 lo", 2, 15'h0F04, 8'h00);
    chk("H1 fgbg 11 word p2 hi", 2, 15'h0F05, 8'h00);

    // XE10L /GVST pattern rows (docs/probes/XAUTO2-XE10-GVST.TXT:29-33, GVSTS/GVSTS2 alike): plane p byte
    // 0x0F00+i holds p*40h+i; PW8 (ope 1200, word store at 0x0F08) loads 08 09; a byte store (PWB, ope
    // 1200) or a compare read (PRB, ope 3100) at 0x0F0B then loads the whole aligned word 0A 0B, which
    // the dump (ope 1000, word store at 0x0F04) writes to bytes 4-5.
    for (integer g = 0; g < 2; g = g + 1) begin
      begin_case(16'hFFF0, 16'h00FF, 16'h1200, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
      for (p = 0; p < 4; p = p + 1)
        for (integer i = 0; i < 16; i = i + 1) poke(p, 15'h0F00 + i, (p == 3) ? 8'hFF : (8'h40 * p + i));
      word_write(32'h0000_0FF0, 4'b0011, 15'h0F08);
      // Each step rewrites SFT 0000 and LENG 000F before its access (sec_gvst.inc gs_plw/gs_plc/gs_pd).
      set_ope_fgbg((g == 0) ? 16'h1200 : 16'h3100, 16'h00FF);
      @(negedge clk); reg_sft = 16'd0; reg_leng = 16'h000F; reg_shift_we = 1'b1;
      @(negedge clk); reg_shift_we = 1'b0;
      if (g == 0) byte_write(15'h0F08, 2'd3, 8'h3C);
      else        word_read(15'h0F08, 2'd0, 4'b1000);
      set_ope_fgbg(16'h1000, 16'h00FF);
      @(negedge clk); reg_sft = 16'd0; reg_leng = 16'h000F; reg_shift_we = 1'b1;
      @(negedge clk); reg_shift_we = 1'b0;
      word_write(32'h0000_0FF0, 4'b0011, 15'h0F04);
      for (p = 0; p < 3; p = p + 1) begin
        chk(g ? "G2 PRB pattern lo" : "G1 PWB pattern lo", p, 15'h0F04, 8'h40 * p + 8'h0A);
        chk(g ? "G2 PRB pattern hi" : "G1 PWB pattern hi", p, 15'h0F05, 8'h40 * p + 8'h0B);
      end
    end

    // XE10D /PWD (docs/probes/KIT14-XE10-PWD.TXT:29-30, :34-35; sec_k14d.inc k4_q_pwd/k4_q_pwd0): the
    // fill, gs_plw (ope 1200, fgbg 00FF), a word store at 0x0F0A (pattern 0A0B), then a byte 3C at 0x0F05.
    // PWD: ope 1200 reloads the pattern from the destination and the byte stores it: 05 stays. PWD0:
    // 4A4 <- 1000 first (no reload): the byte stores the pattern's high byte, 0B. NP2kai stores the
    // shifter (egc_opeb's default); MAME egc_blit_w the pattern, as the machine.
    for (integer g = 0; g < 2; g = g + 1) begin
      begin_case(16'hFFF0, 16'h00FF, 16'h1200, 16'd0, 16'd0, 16'hFFFF, 16'd0, 16'h000F);
      for (p = 0; p < 4; p = p + 1)
        for (integer i = 0; i < 16; i = i + 1) poke(p, 15'h0F00 + i, 8'h40 * p + i);
      word_write(32'h0FF0_0000, 4'b1100, 15'h0F08);
      if (g == 1) set_ope_fgbg(16'h1000, 16'h00FF);
      byte_write(15'h0F04, 2'd1, 8'h3C);
      for (p = 0; p < 4; p = p + 1) begin
        chk(g ? "I2 PWD0 byte" : "I1 PWD byte", p, 15'h0F05, 8'h40 * p + (g ? 8'h0B : 8'h05));
        chk(g ? "I2 PWD0 lo kept" : "I1 PWD lo kept", p, 15'h0F04, 8'h40 * p + 8'h04);
      end
    end

    // XE10D /ESHFT word rows (docs/probes/KIT14-XE10-ESHFT.TXT:29-52, c16=1; sec_k14d.inc K4WA/K4WD): plane p
    // bytes 0x0E00+i hold k4_src[i] ^ (00 55 AA FF)[p], 0x0E80-0x0E8B hold 5A A5 ..; ope 28F0, 4AE 003F, sft as
    // tabled; five pairs of a word read at 0x0E00+2i and a word store at 0x0E80+2i, ascending (WA) or from the
    // last word down (WD, sft bit 12). The 12 destination bytes of each plane follow the capture, srcbit 8-15
    // and the descending direction included.
    begin : eshft_rows
      reg [15:0]  es_sft [0:23];
      reg [383:0] es_exp [0:23];
      reg [7:0]   es_src [0:11];
      reg [7:0]   es_px  [0:3];
      reg [7:0]   want;
      integer     r, i, k, bad;
      es_src[0] = 8'h96; es_src[1] = 8'hC3; es_src[2] = 8'h5A; es_src[3] = 8'h3C;
      es_src[4] = 8'hE1; es_src[5] = 8'h87; es_src[6] = 8'h1E; es_src[7] = 8'h78;
      es_src[8] = 8'h69; es_src[9] = 8'hA5; es_src[10] = 8'hD2; es_src[11] = 8'h4B;
      es_px[0] = 8'h00; es_px[1] = 8'h55; es_px[2] = 8'hAA; es_px[3] = 8'hFF;
      es_sft[0] = 16'h0008; es_exp[0] = {96'h5AA53CA5C31E78E187965AA5, 96'h5AA569F0964B2DB4D2C35AA5, 96'h5AA5960F69B4D24B2D3C5AA5, 96'h5AA5C35A3CE1871E78695AA5};   // WA8_0
      es_sft[1] = 16'h0038; es_exp[1] = {96'h5AA54794B863CF1C30F25AA5, 96'h5AA54D3E12C965B69A585AA5, 96'h5AA552C1ED369A4965A75AA5, 96'h5AA5586B479C30E3CF0D5AA5};   // WA8_3
      es_sft[2] = 16'h0088; es_exp[2] = {96'h5A3CA5C31E78E18796A55AA5, 96'h5A69F0964B2DB4D2C3A55AA5, 96'h5A960F69B4D24B2D3CA55AA5, 96'h5AC35A3CE1871E7869A55AA5};   // WA8_8
      es_sft[3] = 16'h0009; es_exp[3] = {96'h5AA5794B863CF1C30F2C5AA5, 96'h5AA5D3E12C965B69A5865AA5, 96'h5AA52C1ED369A4965A795AA5, 96'h5AA586B479C30E3CF0D35AA5};   // WA9_0
      es_sft[4] = 16'h0039; es_exp[4] = {96'h5AA54F2970C79E3861E55AA5, 96'h5AA55A7C2592CB6D34B05AA5, 96'h5AA54583DA6D3492CB4F5AA5, 96'h5AA550D68F3861C79E1A5AA5};   // WA9_3
      es_sft[5] = 16'h0089; es_exp[5] = {96'h5AA55A794B863CF1C30F5AA5, 96'h5AA55AD3E12C965B69A55AA5, 96'h5AA55A2C1ED369A4965A5AA5, 96'h5AA55A86B479C30E3CF05AA5};   // WA9_8
      es_sft[6] = 16'h000C; es_exp[6] = {96'h5AA5CA5C31E78E1879655AA5, 96'h5AA59F0964B2DB4D2C305AA5, 96'h5AA560F69B4D24B2D3CF5AA5, 96'h5AA535A3CE1871E7869A5AA5};   // WA12_0
      es_sft[7] = 16'h003C; es_exp[7] = {96'h5AA5594B863CF1C30F2C5AA5, 96'h5AA553E12C965B69A5865AA5, 96'h5AA54C1ED369A4965A795AA5, 96'h5AA546B479C30E3CF0D35AA5};   // WA12_3
      es_sft[8] = 16'h008C; es_exp[8] = {96'h5AA55ACA5C31E78E18795AA5, 96'h5AA55A9F0964B2DB4D2C5AA5, 96'h5AA55A60F69B4D24B2D35AA5, 96'h5AA55A35A3CE1871E7865AA5};   // WA12_8
      es_sft[9] = 16'h000F; es_exp[9] = {96'h5AA552E18F3C70C3CB2D5AA5, 96'h5AA5F84B2596DA6961875AA5, 96'h5AA507B4DA6925969E785AA5, 96'h5AA5AD1E70C38F3C34D25AA5};   // WA15_0
      es_sft[10] = 16'h003F; es_exp[10] = {96'h5AA54A5C31E78E1879655AA5, 96'h5AA55F0964B2DB4D2C305AA5, 96'h5AA540F69B4D24B2D3CF5AA5, 96'h5AA555A3CE1871E7869A5AA5};   // WA15_3
      es_sft[11] = 16'h008F; es_exp[11] = {96'h5AA55A52E18F3C70C3CB5AA5, 96'h5AA55AF84B2596DA69615AA5, 96'h5AA55A07B4DA6925969E5AA5, 96'h5AA55AAD1E70C38F3C345AA5};   // WA15_8
      es_sft[12] = 16'h1000; es_exp[12] = {96'h693CA5C31E78E187965A5AA5, 96'h3C69F0964B2DB4D2C30F5AA5, 96'hC3960F69B4D24B2D3CF05AA5, 96'h96C35A3CE1871E7869A55AA5};   // WD0_0
      es_sft[13] = 16'h1020; es_exp[13] = {96'h5AA6970C79E3861E59695AA5, 96'h5AA7C2592CB6D34B0C3D5AA5, 96'h5AA43DA6D3492CB4F3C15AA5, 96'h5AA568F3861C79E1A6955AA5};   // WD0_2
      es_sft[14] = 16'h1080; es_exp[14] = {96'h5AA5C31E78E187965AA55AA5, 96'h5AF0964B2DB4D2C30FA55AA5, 96'h5A0F69B4D24B2D3CF0A55AA5, 96'h5A5A3CE1871E7869A5A55AA5};   // WD0_8
      es_sft[15] = 16'h1002; es_exp[15] = {96'h2970C79E3861E5965AA55AA5, 96'h7C2592CB6D34B0C35AA55AA5, 96'h83DA6D3492CB4F3C5AA55AA5, 96'hD68F3861C79E1A695AA55AA5};   // WD2_0
      es_sft[16] = 16'h1022; es_exp[16] = {96'h5AA4A5C31E78E18796595AA5, 96'h5AA5F0964B2DB4D2C30D5AA5, 96'h5AA60F69B4D24B2D3CF15AA5, 96'h5AA75A3CE1871E7869A55AA5};   // WD2_2
      es_sft[17] = 16'h1082; es_exp[17] = {96'h5A2970C79E3861E596A55AA5, 96'h5A7C2592CB6D34B0C3A55AA5, 96'h5A83DA6D3492CB4F3CA55AA5, 96'h5AD68F3861C79E1A69A55AA5};   // WD2_8
      es_sft[18] = 16'h1008; es_exp[18] = {96'h3CA5C31E78E187965AA55AA5, 96'h69F0964B2DB4D2C35AA55AA5, 96'h960F69B4D24B2D3C5AA55AA5, 96'hC35A3CE1871E78695AA55AA5};   // WD8_0
      es_sft[19] = 16'h1028; es_exp[19] = {96'hF2970C79E3861E595AA55AA5, 96'hA7C2592CB6D34B0D5AA55AA5, 96'h583DA6D3492CB4F15AA55AA5, 96'h0D68F3861C79E1A55AA55AA5};   // WD8_2
      es_sft[20] = 16'h1088; es_exp[20] = {96'h5A3CA5C31E78E18796A55AA5, 96'h5A69F0964B2DB4D2C3A55AA5, 96'h5A960F69B4D24B2D3CA55AA5, 96'h5AC35A3CE1871E7869A55AA5};   // WD8_8
      es_sft[21] = 16'h100A; es_exp[21] = {96'h4F2970C79E3861E55AA55AA5, 96'h1A7C2592CB6D34B05AA55AA5, 96'hE583DA6D3492CB4F5AA55AA5, 96'hB0D68F3861C79E1A5AA55AA5};   // WD10_0
      es_sft[22] = 16'h102A; es_exp[22] = {96'h3CA5C31E78E187955AA55AA5, 96'h69F0964B2DB4D2C15AA55AA5, 96'h960F69B4D24B2D3D5AA55AA5, 96'hC35A3CE1871E78695AA55AA5};   // WD10_2
      es_sft[23] = 16'h108A; es_exp[23] = {96'h2970C79E3861E5A55AA55AA5, 96'h7C2592CB6D34B0A55AA55AA5, 96'h83DA6D3492CB4FA55AA55AA5, 96'hD68F3861C79E1AA55AA55AA5};   // WD10_8
      for (r = 0; r < 24; r = r + 1) begin
        begin_case(16'hFFF0, 16'h00FF, 16'h28F0, 16'd0, 16'd0, 16'hFFFF, es_sft[r], 16'h003F);
        for (p = 0; p < 4; p = p + 1)
          for (i = 0; i < 12; i = i + 1) begin
            poke(p, 15'h0E00 + i, es_src[i] ^ es_px[p]);
            poke(p, 15'h0E80 + i, i[0] ? 8'hA5 : 8'h5A);
          end
        for (k = 0; k < 5; k = k + 1) begin
          i = es_sft[r][12] ? (8 - 2 * k) : (2 * k);
          word_read(15'h0E00 + (i & ~3), 2'd0, (i & 2) ? 4'b1100 : 4'b0011);
          word_write(32'h0000_0000, (i & 2) ? 4'b1100 : 4'b0011, 15'h0E80 + (i & ~3));
        end
        bad = 0;
        for (p = 0; p < 4; p = p + 1)
          for (i = 0; i < 12; i = i + 1) begin
            want = es_exp[r][96 * p + 95 - 8 * i -: 8];
            cases = cases + 1;
            if (pmem[p*PLANE_LEN + 15'h0E80 + i] !== want) begin
              $display("MISMATCH J ESHFT sft %04h: plane %0d off 0x%03x = 0x%02x, Xe10 = 0x%02x",
                       es_sft[r], p, 15'h0E80 + i, pmem[p*PLANE_LEN + 15'h0E80 + i], want);
              mismatches = mismatches + 1;
              bad = bad + 1;
            end
          end
        if (bad == 0) $display("ok       J ESHFT sft %04h: 48 destination bytes", es_sft[r]);
      end
    end

    // XE15D /BS11 (docs/probes/KIT15-XE10-BS11.TXT:45 `cfg=F11_BL c16=1 p0=00010203FF05`, :47 `cfg=F11_BH c16=1
    // p0=0001020304FF`, :51 and :53 the selector-10 controls alike; sec_k15d.inc k5_p11/k5_p10): FG 9, BG 6,
    // ope 1400, a byte F0 at 0x0F04 (BL) or 0F at 0x0F05 (BH) under the reserved selector 11 stores FG 9's
    // planes FF/00/00/FF in the byte, exactly as selector 10 does. NP2kai stores the shifter (egc_opeb's
    // default), so F0 or 0F.
    for (integer g = 0; g < 4; g = g + 1) begin
      begin_case(16'hFFF0, (g < 2) ? 16'h60FF : 16'h40FF, 16'h1400, 16'h0009, 16'h0006, 16'hFFFF, 16'd0, 16'h000F);
      for (p = 0; p < 4; p = p + 1)
        for (integer i = 0; i < 16; i = i + 1) poke(p, 15'h0F00 + i, 8'h40 * p + i);
      if (g[0] == 0) byte_write(15'h0F04, 2'd0, 8'hF0);
      else           byte_write(15'h0F04, 2'd1, 8'h0F);
      for (p = 0; p < 4; p = p + 1) begin
        chk((g < 2) ? "K BS11 F11 stored byte" : "K BS11 F10 stored byte", p, 15'h0F04 + g[0],
            (p == 0 || p == 3) ? 8'hFF : 8'h00);
        chk((g < 2) ? "K BS11 F11 other byte" : "K BS11 F10 other byte", p, 15'h0F05 - g[0],
            8'h40 * p + 8'h05 - g[0]);
      end
    end

    // ==== VERDICT ====
    if (mismatches == 0) begin
      $display("TB_PC9821_EGC_MASK_PATTERN: PASS");
      $display("  %0d checks, 0 mismatches", cases);
      $finish;
    end else begin
      $display("TB_PC9821_EGC_MASK_PATTERN: FAIL (%0d/%0d checks mismatch NP2kai)", mismatches, cases);
      $fatal(1, "EGC mask/pattern deviations from NP2kai");
    end
  end

  initial begin : watchdog
    #2_000_000;
    $fatal(1, "TB_PC9821_EGC_MASK_PATTERN: watchdog fired");
  end

endmodule

`default_nettype wire
