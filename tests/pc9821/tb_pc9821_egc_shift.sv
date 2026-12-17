`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_EGC_SHIFT: drives the real pc9821_egc shifter directly, through a four-plane D1 model, and asserts every emitted word byte-by-byte against a port of NP2kai mem/memegc.c's shifter (egcshift, shiftinput_incw/decw, egcsftb_*/egcsftw_*): the 0x28F0 shake form, where the source read feeds the shifter and the write stores the ROP src, and the 0x0CF0 write-feed form, where NP2kai's EGCOPE_SHIFTW feeds from the CPU word. It sweeps the sft src_bit/dst_bit field, the bit-length register (0x4AE) at 1, 8, 16, 17 and 640 dots, the descending direction (sft bit 12), and master.lib's egc_shift_left_all and egc_shift_left register values. It is FAIL-FIRST: the deviations recorded against NP2kai - the re-arm's un-cleared stack, the whole-byte src_bit/dst_bit difference sft_moved ignores, and the missing descending dnr window - make it fail, one named MISMATCH line per unit. Section 6 is a regression: a NO-ARM-AFTER-RESET store must be bit-correct (NP2kai's egc_reset arms remain = 16, so the first post-reset produce masks 0xFFFF and not 0x0080). Section 7 is the F2 regression: the MISALIGNED 16-bit split (be = 0110) is memegc_wr16/rd16 at an ODD address - two byte operations run HIGH-byte-first when sft bit 12 is set - driven in both feeding shapes (the 0x28F0 read-feed blit and the 0x0CF0 write feed), against the same NP2kai port with the byte feed (EGCOPE_SHIFTB / shiftinput_byte / egcsftb_*0). Section 9 fires the shifter re-arm (0x4AC/0x4AE, reg_shift_we) MID-OP, 0..9 clocks after a posted 0x0CF0 write's accept, and asserts every destination word by value against NP2kai's atomic order (egc_opew completes the unit in flight under the old arm, then the port handler's egcshift() re-arms, io/egc.c cases 0x0c-0x0f), with a coverage check that the pulses landed in S_FEED, S_STEP_LO, S_STEP_HI, the plane loop and the write pass; pc9821_egc's produce-stability fence trips on a re-arm applied inside the produce. Sections 3, 7 and 8 (the descending direction, and a byte produce at dstbit 9-15 that NP2kai gates forever because its (UINT)(8 - dstbit) wraps) are NP2kai-only rows: their expected values come from that NP2kai port alone, with no Xe10 capture behind them.
module tb_pc9821_egc_shift;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam integer NBUF  = 2048;
  localparam integer NBASE = 1024;

  // ==== DUT ====
  reg [15:0] reg_access   = 16'hFFF0;
  reg [15:0] reg_fgbg     = 16'h00FF;
  reg [15:0] reg_ope      = 16'h28F0;
  reg [15:0] reg_fg       = 16'h0000;
  reg [15:0] reg_mask     = 16'hFFFF;
  reg [15:0] reg_bg       = 16'h0000;
  reg [15:0] reg_sft      = 16'h0000;
  reg [15:0] reg_leng     = 16'h000F;
  reg        reg_shift_we = 1'b0;
  reg        cpu_page     = 1'b0;
  reg [14:0] cpu_offset   = 15'd0;
  reg [1:0]  cpu_plane    = 2'd0;
  reg [31:0] cpu_din      = 32'd0;
  reg [3:0]  cpu_be       = 4'b0011;
  reg        cpu_valid    = 1'b0;
  reg        cpu_write    = 1'b0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  wire        cl_valid, cl_write;
  wire [15:0] cl_addr;
  wire [31:0] cl_wdata;
  wire [3:0]  cl_wbe;
  wire        cl_burst;
  wire [63:0] cl_wdata2;
  wire [31:0] cl_rdata;
  wire        cl_done;
  reg         cl_ready;

  pc9821_egc dut (
      .clk(clk), .reset(reset),
      .reg_access(reg_access), .reg_fgbg(reg_fgbg), .reg_ope(reg_ope),
      .reg_fg(reg_fg), .reg_mask(reg_mask), .reg_bg(reg_bg),
      .reg_sft(reg_sft), .reg_leng(reg_leng), .reg_shift_we(reg_shift_we),
      .cpu_page(cpu_page), .cpu_plane(cpu_plane), .cpu_offset(cpu_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .cl_valid(cl_valid), .cl_ready(cl_ready), .cl_write(cl_write),
      .cl_addr(cl_addr), .cl_wdata(cl_wdata), .cl_wbe(cl_wbe),
      .cl_burst(cl_burst), .cl_wdata2(cl_wdata2),
      .cl_rdata(cl_rdata), .cl_done(cl_done)
  );


  reg [7:0] mem [0:3][0:65535];

  reg  [1:0]  mst    = 2'd0;
  reg  [15:0] m_rdcol = 16'd0;
  reg  [3:0]  m_left  = 4'd0;

  wire m_done = (mst == 2'd1) || (mst == 2'd2);

  assign cl_ready = (mst == 2'd0);
  assign cl_done  = m_done;
  assign cl_rdata = {mem[3][m_rdcol], mem[2][m_rdcol], mem[1][m_rdcol], mem[0][m_rdcol]};

  function [2:0] hi_col(input [3:0] we);
    begin
      hi_col = we[3] ? 3'd3 : we[2] ? 3'd2 : we[1] ? 3'd1 : 3'd0;
    end
  endfunction

  task automatic wr_col(input [15:0] col, input [31:0] data, input [3:0] we);
    integer p;
    begin
      for (p = 0; p < 4; p = p + 1)
        if (we[p]) mem[p][col] = data[8 * p +: 8];
    end
  endtask

  integer mi;
  initial for (mi = 0; mi < 65536; mi = mi + 1) begin
    mem[0][mi] = 8'h00; mem[1][mi] = 8'h00; mem[2][mi] = 8'h00; mem[3][mi] = 8'h00;
  end

  always @(posedge clk) begin
    if (reset) begin
      mst <= 2'd0; m_rdcol <= 16'd0; m_left <= 4'd0;
    end else begin
      case (mst)
        2'd0: if (cl_valid && cl_ready) begin
          if (cl_write) begin
            if (cl_burst) begin
              wr_col(cl_addr, cl_wdata2[31:0], 4'hF);
              wr_col(cl_addr + 16'd1, cl_wdata2[63:32], 4'hF);
            end else begin
              wr_col(cl_addr, cl_wdata, cl_wbe);
              mst <= 2'd2;
            end
          end else begin
            m_rdcol <= cl_addr;
            m_left  <= hi_col(cl_wbe) - {1'b0, cl_addr[1:0]} + 4'd1;
            mst     <= 2'd1;
          end
        end
        2'd1: if (m_left == 4'd1) mst <= 2'd0;
              else begin m_rdcol <= m_rdcol + 16'd1; m_left <= m_left - 4'd1; end
        2'd2: mst <= 2'd0;
      endcase
    end
  end

  // NP2kai mem/memegc.c shifter, ported for plane 0 (the four planes carry identical bytes).
  reg  [7:0] nbuf [0:NBUF-1];
  integer n_inptr, n_outptr, n_remain, n_func, n_stack;
  integer n_srcbit, n_dstbit, n_sft8bitl, n_sft8bitr;
  reg [7:0]  n_srcmask [0:1];
  reg [7:0]  n_sdata [0:1];
  reg [15:0] n_sft_d, n_leng_d;
  function [7:0] brev(input [7:0] v);
    integer k;
    begin
      for (k = 0; k < 8; k = k + 1) brev[k] = v[7 - k];
    end
  endfunction

  // NP2kai indexes bytemask_u0 as dstbit + (len-1)*8.
  function [7:0] bm_u0(input integer start, input integer len1);
    begin
      bm_u0 = (8'hFF << (7 - len1)) >> start;
    end
  endfunction

  function [7:0] bm_u1(input integer len1);
    begin
      bm_u1 = 8'hFF << (7 - len1);
    end
  endfunction

  task automatic n_egcshift;
    integer src8, dst8;
    begin
      n_remain = (n_leng_d & 16'h0FFF) + 1;
      n_func   = (n_sft_d >> 12) & 1;
      if (!n_func) begin n_inptr = NBASE; n_outptr = NBASE; end
      else         begin n_inptr = NBASE + 512 + 3; n_outptr = NBASE + 512 + 3; end
      n_srcbit = n_sft_d & 16'h000F;
      n_dstbit = (n_sft_d >> 4) & 16'h000F;
      src8 = n_srcbit & 7;
      dst8 = n_dstbit & 7;
      if (src8 < dst8) begin
        n_func += 2; n_sft8bitr = dst8 - src8; n_sft8bitl = 8 - n_sft8bitr;
      end else if (src8 > dst8) begin
        n_func += 4; n_sft8bitl = src8 - dst8; n_sft8bitr = 8 - n_sft8bitl;
      end
      n_stack = 0;
    end
  endtask


  task automatic n_sub_upn(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = bm_u0(n_dstbit, 7); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = bm_u0(n_dstbit, n_remain - 1); n_remain = 0;
          end
          n_dstbit = 0;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = bm_u1(n_remain - 1); n_remain = 0; end
        end
        n_sdata[ext] = nbuf[n_outptr];
        n_outptr = n_outptr + 1;
      end
    end
  endtask

  task automatic n_sub_dnn(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, 7)); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, n_remain - 1)); n_remain = 0;
          end
          n_dstbit = 0;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = brev(bm_u1(n_remain - 1)); n_remain = 0; end
        end
        n_sdata[ext] = nbuf[n_outptr];
        n_outptr = n_outptr - 1;
      end
    end
  endtask

  task automatic n_sub_upr(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = bm_u0(n_dstbit, 7); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = bm_u0(n_dstbit, n_remain - 1); n_remain = 0;
          end
          n_dstbit = 0;
          n_sdata[ext] = (nbuf[n_outptr] >> n_sft8bitr) & 8'hFF;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = bm_u1(n_remain - 1); n_remain = 0; end
          n_sdata[ext] = ((nbuf[n_outptr] << n_sft8bitl) |
                          (nbuf[n_outptr + 1] >> n_sft8bitr)) & 8'hFF;
          n_outptr = n_outptr + 1;
        end
      end
    end
  endtask

  task automatic n_sub_dnr(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, 7)); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, n_remain - 1)); n_remain = 0;
          end
          n_dstbit = 0;
          n_sdata[ext] = (nbuf[n_outptr] << n_sft8bitr) & 8'hFF;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = brev(bm_u1(n_remain - 1)); n_remain = 0; end
          n_outptr = n_outptr - 1;
          n_sdata[ext] = ((nbuf[n_outptr + 1] >> n_sft8bitl) |
                          (nbuf[n_outptr] << n_sft8bitr)) & 8'hFF;
        end
      end
    end
  endtask

  task automatic n_sub_upl(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = bm_u0(n_dstbit, 7); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = bm_u0(n_dstbit, n_remain - 1); n_remain = 0;
          end
          n_dstbit = 0;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = bm_u1(n_remain - 1); n_remain = 0; end
        end
        n_sdata[ext] = ((nbuf[n_outptr] << n_sft8bitl) |
                        (nbuf[n_outptr + 1] >> n_sft8bitr)) & 8'hFF;
        n_outptr = n_outptr + 1;
      end
    end
  endtask

  task automatic n_sub_dnl(input integer ext);
    begin
      if (n_dstbit >= 8) begin n_dstbit -= 8; n_srcmask[ext] = 0; end
      else begin
        if (n_dstbit != 0) begin
          if (n_dstbit + n_remain >= 8) begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, 7)); n_remain -= (8 - n_dstbit);
          end else begin
            n_srcmask[ext] = brev(bm_u0(n_dstbit, n_remain - 1)); n_remain = 0;
          end
          n_dstbit = 0;
        end else begin
          if (n_remain >= 8) n_remain -= 8;
          else begin n_srcmask[ext] = brev(bm_u1(n_remain - 1)); n_remain = 0; end
        end
        n_outptr = n_outptr - 1;
        n_sdata[ext] = ((nbuf[n_outptr + 1] >> n_sft8bitl) |
                        (nbuf[n_outptr] << n_sft8bitr)) & 8'hFF;
      end
    end
  endtask


  task automatic n_gate(input integer room);
    begin
      n_srcmask[0] = 0; n_srcmask[1] = 0;
    end
  endtask

  task automatic n_w_upn;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_upn(0);
        if (n_remain != 0) begin n_sub_upn(1); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[1] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_w_dnn;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_dnn(1);
        if (n_remain != 0) begin n_sub_dnn(0); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[0] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_w_upr;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_upr(0);
        if (n_remain != 0) begin n_sub_upr(1); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[1] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_w_dnr;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_dnr(1);
        if (n_remain != 0) begin n_sub_dnr(0); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[0] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_w_upl;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_upl(0);
        if (n_remain != 0) begin n_sub_upl(1); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[1] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_w_dnl;
    begin
      if (n_stack < (16 - n_dstbit)) n_gate(0);
      else begin
        n_stack -= (16 - n_dstbit);
        n_sub_dnl(1);
        if (n_remain != 0) begin n_sub_dnl(0); if (n_remain == 0) n_egcshift(); end
        else begin n_srcmask[0] = 0; n_egcshift(); end
      end
    end
  endtask

  task automatic n_call_func;
    begin
      case (n_func)
        0: n_w_upn;
        1: n_w_dnn;
        2: n_w_upr;
        3: n_w_dnr;
        4: n_w_upl;
        default: n_w_dnl;
      endcase
    end
  endtask


  task automatic n_incw(input integer lo, input integer hi);
    begin
      n_inptr = n_inptr + 2;
      if (n_srcbit >= 8) n_outptr = n_outptr + 1;
      n_stack = n_stack + (16 - n_srcbit);
      n_srcbit = 0;
      n_srcmask[0] = 255; n_srcmask[1] = 255;
      n_call_func;
    end
  endtask

  task automatic n_decw(input integer lo, input integer hi);
    begin
      n_inptr = n_inptr - 2;
      if (n_srcbit >= 8) n_outptr = n_outptr - 1;
      n_stack = n_stack + (16 - n_srcbit);
      n_srcbit = 0;
      n_srcmask[0] = 255; n_srcmask[1] = 255;
      n_call_func;
    end
  endtask

  // egc_readword's feed (mem/memegc.c:1200-1230): COMPAREREAD set, SHIFT_CPU clear.
  task automatic n_feed_read(input integer lo, input integer hi);
    begin
      if (!n_sft_d[12]) begin
        nbuf[n_inptr]     = lo[7:0];
        nbuf[n_inptr + 1] = hi[7:0];
        n_incw(lo, hi);
      end else begin
        nbuf[n_inptr - 1] = lo[7:0];
        nbuf[n_inptr]     = hi[7:0];
        n_decw(lo, hi);
      end
    end
  endtask

  // EGCOPE_SHIFTW's feed (mem/memegc.c:653-681): the write value at inptr, then incw/decw.
  task automatic n_feed_write(input integer lo, input integer hi);
    begin
      if (!n_sft_d[12]) begin
        nbuf[n_inptr]     = lo[7:0];
        nbuf[n_inptr + 1] = hi[7:0];
        n_incw(lo, hi);
      end else begin
        nbuf[n_inptr - 1] = lo[7:0];
        nbuf[n_inptr]     = hi[7:0];
        n_decw(lo, hi);
      end
    end
  endtask

  // egcsftb_*0 (mem/memegc.c:372-570): the gate `(UINT)(8 - egc.dstbit)` wraps for dstbit 9..15 (NP2kai quirk).
  task automatic n_b0(input integer ext);
    begin
      if ((n_dstbit > 8) || (n_stack < (8 - n_dstbit))) n_srcmask[ext] = 0;
      else begin
        n_stack = n_stack - (8 - n_dstbit);
        case (n_func)
          0: n_sub_upn(ext); 1: n_sub_dnn(ext); 2: n_sub_upr(ext);
          3: n_sub_dnr(ext); 4: n_sub_upl(ext); default: n_sub_dnl(ext);
        endcase
        if (n_remain == 0) n_egcshift;
      end
    end
  endtask

  // EGCOPE_SHIFTB + shiftinput_byte (mem/memegc.c:590-609, :639-648): the byte feed.

  task automatic n_feed_byte(input integer ext, input [7:0] val);
    begin
      nbuf[n_inptr] = val;
      if (n_stack <= 16) begin
        if (n_srcbit >= 8) n_srcbit = n_srcbit - 8;
        else begin n_stack = n_stack + (8 - n_srcbit); n_srcbit = 0; end
        if (!n_sft_d[12]) n_inptr = n_inptr + 1;
        else              n_inptr = n_inptr - 1;
      end
      n_srcmask[ext] = 255;
      n_b0(ext);
    end
  endtask

  // memegc_wr16/rd16 at an odd address run HIGH-byte-first when sft bit 12 is set (memegc.c:1379-1413).
  task automatic n_feed_odd(input [15:0] val);
    begin
      if (!n_sft_d[12]) begin
        n_feed_byte(1, val[7:0]);
        n_feed_byte(0, val[15:8]);
      end else begin
        n_feed_byte(0, val[15:8]);
        n_feed_byte(1, val[7:0]);
      end
    end
  endtask
  // ==== CHECKS ====
  integer errors = 0;
  integer units_checked = 0;
  integer case_mismatch = 0;
  integer cases_run = 0;
  integer cases_failed = 0;
  integer case_no = 0;

  task automatic fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic arm(input [15:0] sft, input [15:0] leng);
    begin
      @(negedge clk);
      reg_sft = sft; reg_leng = leng; reg_shift_we = 1'b1;
      n_sft_d = sft; n_leng_d = leng;
      n_egcshift;
      @(negedge clk);
      reg_shift_we = 1'b0;
    end
  endtask

  // Each case starts from NP2kai's egc_reset().
  task automatic reset_case;
    integer b;
    begin
      reset = 1'b1;
      repeat (3) @(posedge clk);
      reset = 1'b0;
      repeat (2) @(posedge clk);
      for (b = 0; b < NBUF; b = b + 1) nbuf[b] = 8'h00;
    end
  endtask

  task automatic cpu_read_word(input [14:0] off, input [1:0] pl, output [15:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off; cpu_plane = pl;
      cpu_be = off[1] ? 4'b1100 : 4'b0011; cpu_write = 1'b0; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 1'b0; cpu_be = 4'b0;
      while (!cpu_resp_valid) @(negedge clk);
      #1 data = off[1] ? cpu_dout[31:16] : cpu_dout[15:0];
      @(negedge clk);
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask

  task automatic cpu_write_word(input [14:0] off, input [1:0] pl, input [15:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off; cpu_plane = pl;
      cpu_din = off[1] ? {data, 16'h0000} : {16'h0000, data};
      cpu_be = off[1] ? 4'b1100 : 4'b0011;
      cpu_write = 1'b1; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask

  // z486's word at an odd lane: z486_mmu_arb.sv:777 `cur_chunk_be = 4'h3 << cur_chunk_lin[1:0];`.
  task automatic cpu_write_odd(input [14:0] off, input [1:0] pl, input [15:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off & 15'h7FFC; cpu_plane = pl;
      cpu_din = {8'h00, data, 8'h00};
      cpu_be = 4'b0110;
      cpu_write = 1'b1; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask

  task automatic cpu_read_odd(input [14:0] off, input [1:0] pl, output [15:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off & 15'h7FFC; cpu_plane = pl;
      cpu_be = 4'b0110; cpu_write = 1'b0; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);

      cpu_valid = 1'b0; cpu_be = 4'b0;
      while (!cpu_resp_valid) @(negedge clk);
      #1 data = cpu_dout[23:8];
      @(negedge clk);
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask


  task automatic cpu_write_byte(input [14:0] off, input [1:0] pl, input [7:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off & 15'h7FFC; cpu_plane = pl;
      cpu_din = {24'h0, data} << {off[1:0], 3'b000};
      cpu_be = 4'b0001 << off[1:0];
      cpu_write = 1'b1; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask

  task automatic cpu_read_byte(input [14:0] off, input [1:0] pl, output [7:0] data);
    begin
      @(negedge clk);
      cpu_page = 1'b0; cpu_offset = off & 15'h7FFC; cpu_plane = pl;
      cpu_be = 4'b0001 << off[1:0];
      cpu_write = 1'b0; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);

      cpu_valid = 1'b0; cpu_be = 4'b0;
      while (!cpu_resp_valid) @(negedge clk);
      #1 data = cpu_dout[{off[1:0], 3'b000} +: 8];
      @(negedge clk);
      while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
    end
  endtask


  task automatic fill_row(input [14:0] base, input integer words);
    integer n;
    begin
      for (n = 0; n < words; n = n + 1) begin
        mem[0][base + 2 * n] = 8'h40 + n[7:0]; mem[0][base + 2 * n + 1] = 8'h80 + 3 * n[7:0];
        mem[1][base + 2 * n] = 8'h40 + n[7:0]; mem[1][base + 2 * n + 1] = 8'h80 + 3 * n[7:0];
        mem[2][base + 2 * n] = 8'h40 + n[7:0]; mem[2][base + 2 * n + 1] = 8'h80 + 3 * n[7:0];
        mem[3][base + 2 * n] = 8'h40 + n[7:0]; mem[3][base + 2 * n + 1] = 8'h80 + 3 * n[7:0];
      end
    end
  endtask

  task automatic clear_row(input [14:0] base, input integer words);
    integer n;
    begin
      for (n = 0; n < words; n = n + 1) begin
        mem[0][base + 2 * n] = 0; mem[0][base + 2 * n + 1] = 0;
        mem[1][base + 2 * n] = 0; mem[1][base + 2 * n + 1] = 0;
        mem[2][base + 2 * n] = 0; mem[2][base + 2 * n + 1] = 0;
        mem[3][base + 2 * n] = 0; mem[3][base + 2 * n + 1] = 0;
      end
    end
  endtask

  task automatic report(input integer bad, input [15:0] sft, input [15:0] leng,
                        input [8*120-1:0] title);
    begin
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (sft=%04x leng=%04x): 12/12 destination words match NP2kai",
                 title, sft, leng);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (sft=%04x leng=%04x): %0d/12 destination words differ from NP2kai",
                 title, sft, leng, bad);
      end
    end
  endtask


  task automatic run_case(input [15:0] sft, input [15:0] leng,
                          input [8*120-1:0] title);
    integer n, bad;
    reg [7:0] wlo, whi;
    reg [15:0] rw, srcw, got, want;
    reg [14:0] dst_base;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h28F0;
      reset_case;
      arm(sft, leng);
      clear_row(dst_base, 12);
      for (n = 0; n < 12; n = n + 1) begin
        srcw = {mem[0][15'h1000 + 2 * n + 1], mem[0][15'h1000 + 2 * n]};
        cpu_read_word(15'h1000 + 2 * n, 2'd0, rw);
        n_feed_read(srcw[7:0], srcw[15:8]);
        cpu_write_word(dst_base + 2 * n, 2'd0, rw);
        units_checked = units_checked + 1;
        wlo = n_sdata[0] & n_srcmask[0];
        whi = n_sdata[1] & n_srcmask[1];
        want = {whi, wlo};
        got  = {mem[0][dst_base + 2 * n + 1], mem[0][dst_base + 2 * n]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: sft=%04x leng=%04x unit %0d src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x)",
                   title, sft, leng, n, srcw, got, want,
                   {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]});
        end
      end
      report(bad, sft, leng, title);
    end
  endtask

  // NP2kai's EGCOPE_SHIFTW writes the CPU word at inptr and runs shiftinput_incw/decw.
  task automatic run_writefeed(input [15:0] sft, input [15:0] leng,
                               input [8*120-1:0] title);
    integer n, bad;
    reg [7:0] wlo, whi;
    reg [15:0] srcw, got, want;
    reg [14:0] dst_base;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h0CF0;
      reset_case;
      arm(sft, leng);
      clear_row(dst_base, 12);
      for (n = 0; n < 12; n = n + 1) begin
        srcw = {mem[0][15'h1200 + 2 * n + 1], mem[0][15'h1200 + 2 * n]};
        cpu_write_word(dst_base + 2 * n, 2'd0, srcw);
        n_feed_write(srcw[7:0], srcw[15:8]);
        units_checked = units_checked + 1;
        wlo = n_sdata[0] & n_srcmask[0];
        whi = n_sdata[1] & n_srcmask[1];
        want = {whi, wlo};
        got  = {mem[0][dst_base + 2 * n + 1], mem[0][dst_base + 2 * n]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: sft=%04x leng=%04x unit %0d src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x)",
                   title, sft, leng, n, srcw, got, want,
                   {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]});
        end
      end
      reg_ope = 16'h28F0;
      report(bad, sft, leng, title);
    end
  endtask

  // NP2kai's egc_reset ends in egcshift() at leng 0x000F (io/egc.c:69-80): the first post-reset store is masked 0xFFFF.
  task automatic run_noarm(input [8*120-1:0] title);
    integer n, bad;
    reg [7:0] wlo, whi;
    reg [15:0] srcw, got, want;
    reg [14:0] dst_base;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h0000;
      reset_case;

      reg_sft = 16'h0000; reg_leng = 16'h000F;
      n_sft_d = 16'h0000; n_leng_d = 16'h000F;
      n_egcshift;
      clear_row(dst_base, 12);
      for (n = 0; n < 12; n = n + 1) begin
        srcw = {mem[0][15'h1200 + 2 * n + 1], mem[0][15'h1200 + 2 * n]};
        cpu_write_word(dst_base + 2 * n, 2'd0, srcw);
        n_feed_write(srcw[7:0], srcw[15:8]);
        units_checked = units_checked + 1;
        wlo = srcw[7:0]  & n_srcmask[0];
        whi = srcw[15:8] & n_srcmask[1];
        want = {whi, wlo};
        got  = {mem[0][dst_base + 2 * n + 1], mem[0][dst_base + 2 * n]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: unit %0d src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x)",
                   title, n, srcw, got, want,
                   {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]});
        end
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (sft=0000 leng=000F): 12/12 destination words match NP2kai", title);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (sft=0000 leng=000F): %0d/12 destination words differ from NP2kai",
                 title, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask

  // egcsftb_dnl_sub does outptr-- and THEN reads outptr[1]/outptr[0] (mem/memegc.c:331-369).
  task automatic run_byte_blit(input [15:0] sft, input [15:0] leng,
                               input [8*120-1:0] title);
    integer k, bad;
    reg [7:0] rb, got8, want8;
    reg [14:0] dst_base;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h28F0;
      reset_case;
      arm(sft, leng);
      clear_row(dst_base, 12);
      for (k = 0; k < 8; k = k + 1) begin
        cpu_read_byte(15'h1600 + k[14:0], 2'd0, rb);
        // Bit 13 of ope 0x28F0 is the colour-key compare on the machine, a mask only when 0x4A2 names FG/BG (docs/probes/egc-conformance); the model is fed the row's own byte.
        n_feed_byte(k & 1, mem[0][15'h1600 + k]);
        cpu_write_byte(dst_base + k[14:0], 2'd0, rb);
        units_checked = units_checked + 1;
        want8 = n_sdata[k & 1] & n_srcmask[k & 1];
        got8  = mem[0][dst_base + k[14:0]];
        if (got8 !== want8) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: sft=%04x leng=%04x byte %0d (ext %0d) src=%02x got=%02x want=%02x (NP2kai sdata=%02x srcmask=%02x)",
                   title, sft, leng, k, k & 1, rb, got8, want8,
                   n_sdata[k & 1], n_srcmask[k & 1]);
        end
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (sft=%04x leng=%04x): 8/8 destination bytes match NP2kai",
                 title, sft, leng);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (sft=%04x leng=%04x): %0d/8 destination bytes differ from NP2kai",
                 title, sft, leng, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask


  task automatic run_odd_blit(input [15:0] sft, input [15:0] leng,
                              input [8*120-1:0] title);
    integer k, bad;
    reg [7:0] blo, bhi;
    reg [15:0] srcw, rw, got, want;
    reg [14:0] dst_base, d;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h28F0;
      reset_case;
      arm(sft, leng);
      clear_row(dst_base, 12);
      for (k = 0; k < 6; k = k + 1) begin
        srcw = {mem[0][15'h1400 + 4 * k + 2], mem[0][15'h1400 + 4 * k + 1]};
        cpu_read_odd(15'h1400 + 4 * k + 1, 2'd0, rw);
        n_feed_odd(srcw);
        d = dst_base + 4 * k + 1;
        cpu_write_odd(d, 2'd0, rw);
        units_checked = units_checked + 2;
        blo = n_sdata[1] & n_srcmask[1];
        bhi = n_sdata[0] & n_srcmask[0];
        want = {bhi, blo};
        got  = {mem[0][d + 1], mem[0][d]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: sft=%04x leng=%04x word %0d src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x)",
                   title, sft, leng, k, srcw, got, want,
                   {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]});
        end
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (sft=%04x leng=%04x): 6/6 misaligned words match NP2kai",
                 title, sft, leng);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (sft=%04x leng=%04x): %0d/6 misaligned words differ from NP2kai",
                 title, sft, leng, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask


  task automatic run_odd_writefeed(input [15:0] sft, input [15:0] leng,
                                   input [8*120-1:0] title);
    integer k, bad;
    reg [7:0] blo, bhi;
    reg [15:0] val, got, want;
    reg [14:0] dst_base, d;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h0CF0;
      reset_case;
      arm(sft, leng);
      clear_row(dst_base, 12);
      for (k = 0; k < 6; k = k + 1) begin
        val = {8'hA5 + 8'(3 * k), 8'h5A + 8'(k)};
        d = dst_base + 4 * k + 1;
        cpu_write_odd(d, 2'd0, val);
        n_feed_odd(val);
        units_checked = units_checked + 2;
        blo = n_sdata[1] & n_srcmask[1];
        bhi = n_sdata[0] & n_srcmask[0];
        want = {bhi, blo};
        got  = {mem[0][d + 1], mem[0][d]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: sft=%04x leng=%04x word %0d src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x)",
                   title, sft, leng, k, val, got, want,
                   {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]});
        end
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (sft=%04x leng=%04x): 6/6 misaligned words match NP2kai",
                 title, sft, leng);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (sft=%04x leng=%04x): %0d/6 misaligned words differ from NP2kai",
                 title, sft, leng, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask


  task automatic run_stack_peak(input [8*120-1:0] title);
    integer bad;
    reg [7:0] blo, bhi;
    reg [15:0] val, got, want;
    reg [14:0] dst_base;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h0CF0;
      reset_case;
      arm(16'h0090, 16'h0FFF);
      clear_row(dst_base, 12);
      cpu_write_byte(dst_base + 0, 2'd0, 8'hA1); n_feed_byte(0, 8'hA1);
      cpu_write_byte(dst_base + 1, 2'd0, 8'hB2); n_feed_byte(1, 8'hB2);

      if (mem[0][dst_base + 0] !== 8'h00 || mem[0][dst_base + 1] !== 8'h00) begin
        bad = bad + 1; case_mismatch = case_mismatch + 1;
        $display("MISMATCH %0s: gated byte feed wrote %02x/%02x want 00/00",
                 title, mem[0][dst_base + 0], mem[0][dst_base + 1]);
      end
      val = {8'hC3, 8'hD4};
      cpu_write_word(dst_base + 2, 2'd0, val);
      n_feed_write(val[7:0], val[15:8]);
      units_checked = units_checked + 1;
      blo = n_sdata[0] & n_srcmask[0];
      bhi = n_sdata[1] & n_srcmask[1];
      want = {bhi, blo};
      got  = {mem[0][dst_base + 3], mem[0][dst_base + 2]};
      if (got !== want) begin
        bad = bad + 1; case_mismatch = case_mismatch + 1;
        $display("MISMATCH %0s: word src=%04x got=%04x want=%04x (NP2kai sdata=%04x srcmask=%04x stack=%0d)",
                 title, val, got, want,
                 {n_sdata[1], n_sdata[0]}, {n_srcmask[1], n_srcmask[0]}, n_stack);
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s: stack peak 32 and remain 4096 produce match NP2kai", title);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s: %0d mismatches", title, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask

  // NP2kai's EGC op is atomic (egc_opew inside the memory write); the port handler runs egcshift() afterwards (io/egc.c cases 0x0c-0x0f).
  integer midop_states = 0;
  task automatic run_midop_rearm(input [15:0] sft_a, input [15:0] leng_a,
                                 input [15:0] sft_b, input [15:0] leng_b,
                                 input integer k, input integer dly,
                                 input [8*120-1:0] title);
    integer n, d, bad;
    reg [7:0] wlo, whi;
    reg [15:0] srcw, got, want;
    reg [14:0] dst_base, off;
    begin
      dst_base = 15'h2000 + case_no * 15'h0020;
      case_no = case_no + 1;
      bad = 0;
      reg_ope = 16'h0CF0;
      reset_case;
      arm(sft_a, leng_a);
      clear_row(dst_base, 12);
      for (n = 0; n < 12; n = n + 1) begin
        srcw = {mem[0][15'h1200 + 2 * n + 1], mem[0][15'h1200 + 2 * n]};
        off  = dst_base + 2 * n;
        @(negedge clk);
        cpu_page = 1'b0; cpu_offset = off; cpu_plane = 2'd0;
        cpu_din = off[1] ? {srcw, 16'h0000} : {16'h0000, srcw};
        cpu_be = off[1] ? 4'b1100 : 4'b0011;
        cpu_write = 1'b1; cpu_valid = 1'b1;
        while (!cpu_ready) @(negedge clk);
        n_feed_write(srcw[7:0], srcw[15:8]);
        if (n == k) begin

          cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
          for (d = 0; d < dly; d = d + 1) @(negedge clk);
          midop_states = midop_states | (1 << dut.state);
          reg_sft = sft_b; reg_leng = leng_b; reg_shift_we = 1'b1;
          @(negedge clk);
          reg_shift_we = 1'b0;
          n_sft_d = sft_b; n_leng_d = leng_b;
          n_egcshift;
        end else begin
          @(negedge clk);
          cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
        end
        while (dut.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
        units_checked = units_checked + 1;
        wlo = n_sdata[0] & n_srcmask[0];
        whi = n_sdata[1] & n_srcmask[1];
        want = {whi, wlo};
        got  = {mem[0][dst_base + 2 * n + 1], mem[0][dst_base + 2 * n]};
        if (got !== want) begin
          bad = bad + 1; case_mismatch = case_mismatch + 1;
          $display("MISMATCH %0s: A=%04x/%04x B=%04x/%04x re-arm after unit %0d +%0d clk: unit %0d src=%04x got=%04x want=%04x",
                   title, sft_a, leng_a, sft_b, leng_b, k, dly, n, srcw, got, want);
        end
      end
      cases_run = cases_run + 1;
      if (bad == 0)
        $display("PASS %0s (A=%04x B=%04x, unit %0d +%0d clk): 12/12 destination words match NP2kai",
                 title, sft_a, sft_b, k, dly);
      else begin
        cases_failed = cases_failed + 1;
        $display("FAIL %0s (A=%04x B=%04x, unit %0d +%0d clk): %0d/12 destination words differ from NP2kai",
                 title, sft_a, sft_b, k, dly, bad);
      end
      reg_ope = 16'h28F0;
    end
  endtask

  initial begin : run
    integer si, li, ci;
    reg [15:0] lengs [0:4];
    reg [15:0] srcs [0:4];
    reg [15:0] dsts [0:4];

    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2) @(posedge clk);


    fill_row(15'h1000, 12);
    fill_row(15'h1200, 12);
    fill_row(15'h1400, 12);
    fill_row(15'h1600, 12);

    // 0x4AE is a dot count: NP2kai remain = LOW12(leng) + 1.
    lengs[0] = 16'h000F;
    lengs[1] = 16'h0007;
    lengs[2] = 16'h0000;
    lengs[3] = 16'h0010;
    lengs[4] = 16'h027F;
    srcs[0] = 16'h0; srcs[1] = 16'h1; srcs[2] = 16'h2; srcs[3] = 16'h8; srcs[4] = 16'hF;
    dsts[0] = 16'h0; dsts[1] = 16'h1; dsts[2] = 16'h2; dsts[3] = 16'h8; dsts[4] = 16'hF;


    $display("== egc_shift section 1: the shift magnitude (sft low nibble 0/8 and the 16-dot length) ==");

    run_case(16'h0000, 16'h000F, "shift 0, 16-dot length");
    run_case(16'h0000, 16'h0007, "shift 0, 8-dot length");
    run_case(16'h0000, 16'h0000, "shift 0, 1-dot length");
    run_case(16'h0000, 16'h0010, "shift 0, 17-dot length");
    run_case(16'h0000, 16'h027F, "shift 0, 640-dot length");
    run_case(16'h0008, 16'h000F, "shift 8 (byte boundary), 16-dot length");
    run_case(16'h0008, 16'h0007, "shift 8 (byte boundary), 8-dot length");
    run_case(16'h0008, 16'h0000, "shift 8 (byte boundary), 1-dot length");
    run_case(16'h0008, 16'h0010, "shift 8 (byte boundary), 17-dot length");
    run_case(16'h0008, 16'h027F, "shift 8 (byte boundary), 640-dot length");
    run_case(16'h0010, 16'h000F, "1-dot shift (src 0, dst 1), 16-dot length");
    run_case(16'h0010, 16'h027F, "1-dot shift (src 0, dst 1), 640 dots");


    $display("== egc_shift section 2: the sub-byte sweep (src_bit x dst_bit) ==");

    for (si = 0; si < 5; si = si + 1)
      for (li = 0; li < 5; li = li + 1) begin
        run_case(srcs[si] | (dsts[li] << 4), 16'h000F, "sub-byte sweep, 16-dot length");
        run_case(srcs[si] | (dsts[li] << 4), 16'h027F, "sub-byte sweep, 640-dot length");
      end


    $display("== egc_shift section 3: the descending direction (master.lib's or 0x1000) ==");

    for (si = 0; si < 5; si = si + 1)
      for (li = 0; li < 5; li = li + 1) begin
        run_case(16'h1000 | srcs[si] | (dsts[li] << 4), 16'h000F, "descending sweep, 16-dot length");
        run_case(16'h1000 | srcs[si] | (dsts[li] << 4), 16'h027F, "descending sweep, 640-dot length");
      end


    $display("== egc_shift section 4: master.lib's own forms ==");

    // egc_shift_left_all(dots): 0x4AC = dots & 0xF, 0x4AE = 639 - dots, dir = 0.
    for (ci = 0; ci < 5; ci = ci + 1) begin
      integer dots;
      dots = (ci == 0) ? 0 : (ci == 1) ? 1 : (ci == 2) ? 2 : (ci == 3) ? 8 : 15;
      run_case(dots & 16'h000F, 16'h027F - dots, "egc_shift_left_all");
    end
    // egc_shift_left(x1,...): src_bit = x1 & 0xF, dst_bit = (x1 - dots) & 0xF.
    run_case(16'h0002, 16'h0140, "egc_shift_left, x1=0x02 dots=0x02");
    run_case(16'h000E, 16'h0140, "egc_shift_left, dst 0x0E src 0x00");


    $display("== egc_shift section 5: the 0x0CF0 write feed (EGCOPE_SHIFTW) ==");

    for (li = 0; li < 4; li = li + 1) begin
      run_writefeed(16'h0002, lengs[li], "write feed, src 2 dst 0");
      run_writefeed(16'h1002, lengs[li], "write feed, descending src 2 dst 0");
      run_writefeed(16'h0008, lengs[li], "write feed, src bit 8");
    end


    $display("== egc_shift section 6: the no-arm-after-reset store ==");

    run_noarm("no-arm-after-reset WS_CPU store");


    $display("== egc_shift section 7: the misaligned 16-bit split ==");

    run_odd_blit(16'h0002, 16'h000F, "misaligned blit, ascending src 2 dst 0");
    run_odd_blit(16'h000A, 16'h003F, "misaligned blit, ascending srcbit 10");
    run_odd_blit(16'h1002, 16'h000F, "misaligned blit, descending src 2 dst 0");
    run_odd_blit(16'h100A, 16'h003F, "misaligned blit, descending srcbit 10");
    run_odd_writefeed(16'h0002, 16'h000F, "misaligned write feed, ascending src 2 dst 0");
    run_odd_writefeed(16'h000A, 16'h003F, "misaligned write feed, ascending srcbit 10");
    run_odd_writefeed(16'h1002, 16'h000F, "misaligned write feed, descending src 2 dst 0");
    run_odd_writefeed(16'h100A, 16'h003F, "misaligned write feed, descending srcbit 10");

    run_byte_blit(16'h0002, 16'h000F, "byte blit, ascending src 2 dst 0");
    run_byte_blit(16'h000A, 16'h003F, "byte blit, ascending srcbit 10");
    run_byte_blit(16'h1002, 16'h000F, "byte blit, descending src 2 dst 0");
    run_byte_blit(16'h100A, 16'h003F, "byte blit, descending srcbit 10");


    $display("== egc_shift section 8: the narrowed bookkeeping's boundaries (research-res-egc) ==");

    run_case(16'h0000, 16'h0FFF, "remain max 4096, shift 0");
    run_case(16'h0010, 16'h0FFF, "remain max 4096, 1-dot shift (src 0, dst 1)");
    run_case(16'h1002, 16'h0FFF, "remain max 4096, descending src 2 dst 0");

    run_byte_blit(16'h0090, 16'h0FFF, "stack-gated byte blit (dstbit 9)");

    run_stack_peak("stack peak 32 + remain 4096");


    $display("== egc_shift section 9: the 0x4AC/0x4AE re-arm arriving mid-op ==");

    for (ci = 0; ci < 10; ci = ci + 1) begin
      run_midop_rearm(16'h0002, 16'h027F, 16'h0010, 16'h0007, 4, ci, "mid-op re-arm, ascending to ascending");
      run_midop_rearm(16'h1002, 16'h027F, 16'h0003, 16'h000F, 5, ci, "mid-op re-arm, descending to ascending");
      run_midop_rearm(16'h0000, 16'h0010, 16'h1010, 16'h027F, 3, ci, "mid-op re-arm, ascending to descending");
    end

    if ((midop_states & (1 << pc9821_egc_pkg::EGC_FEED))    == 0) fail("section 9: no re-arm landed in S_FEED");
    if ((midop_states & (1 << pc9821_egc_pkg::EGC_STEP_LO)) == 0) fail("section 9: no re-arm landed in S_STEP_LO");
    if ((midop_states & (1 << pc9821_egc_pkg::EGC_STEP_HI)) == 0) fail("section 9: no re-arm landed in S_STEP_HI");
    if ((midop_states & (1 << pc9821_egc_pkg::EGC_COMMIT))  == 0) fail("section 9: no re-arm landed in the plane loop");
    if ((midop_states & (1 << pc9821_egc_pkg::EGC_WR))      == 0) fail("section 9: no re-arm landed in the write pass");
    $display("NOTE egc_shift section 9: re-arm states covered mask %04x", midop_states);

    // ==== VERDICT ====
    $display("NOTE egc_shift: %0d cases, %0d mismatched units of %0d checked, %0d cases with a mismatch",
             cases_run, case_mismatch, units_checked, cases_failed);
    if (errors == 0 && case_mismatch == 0) begin
      $display("TB_PC9821_EGC_SHIFT: PASS");
      $finish;
    end
    else
      $fatal(1, "TB_PC9821_EGC_SHIFT: FAIL (%0d cases of %0d, %0d units)",
             cases_failed, cases_run, case_mismatch);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_EGC_SHIFT: TIMEOUT");
  end

endmodule
