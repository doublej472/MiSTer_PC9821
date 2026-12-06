`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_EGC:
// The EGC engine (pc9821_egc.sv) on the sequences the target software actually issues, driven through pc9821_memory_subsystem against a behavioural GVRAM: TH01's 0x3100 four-plane page copy where the read latches the pattern register from the source address and the following write stores it, the main BIOS's own 0x1400 colour fill (BANK7.BIN@0x35A1) and its 0x28F0 row shift at sft = 0 (BANK7.BIN@0x356B), TH05's 0x29F0 rect copy for an aligned source and destination (both copies seeded and compared on all four planes), and the plane-enable and mask registers. Section 1b pins the two read kinds' pattern-register captures, which is the whole data path of the games' own copy: a compare read (OPE bit 13, set by the 0x3100 egc_setup_copy the games use) captures ALL FOUR planes from ONE read (EGCREAD.CSV RD17_P_*, `compare-plus-pload-captured-source`), so TH01's egc_copy_rect_1_to_0_16 (rec98/th01/hardware/egcrect.cpp:23 (tmp = egc_chunk(vo))) and TH04/TH05's tiles_render_all (rec98/th04/main/tile/render_a.asm:21 (ax, es:[si])) - one read, one WS_PATREG write per word, the write's datum coming from the pattern register - land the source on all four planes, while a normal read (bit 13 clear) still updates the SELECTED PAT plane only (RD02_PAT_S0..S3, the README.TXT rule that separates a normal PLOAD_R from Compare+PLOAD_R). The backend is a real store, so the resulting four planes and the CPU read-back are the assertions. Section 8 adds sft bit 12, the descending direction master.lib's egc_shift_down sets: at the same 0x28F0 mode and the same 2-bit sub-byte shift, dir=0 and dir=1 must produce DIFFERENT streams, which is the relation NP2kai's egcshift() fixes by inverting the shift arithmetic and starting its pointers at the end of the unit. Section 9 pins the shifter re-arm: NP2kai's 0x4AC/0x4AD/0x4AE/0x4AF handlers each run egcshift() and then set srcmask to 0xFFFF (io/egc.c cases 0x0c-0x0f), and memegc.c's egc_opew ANDs srcmask into the write mask in all three of its mode cases including the non-producing default, so the first write after a re-arm must be masked with 0xFFFF and not with the partial value the previous shift sequence left behind. Section 10 is the SHAKE's own shape - dstbit 0 with a non-zero srcbit, master.lib's DI = SI - 2 row shift - asserted BY VALUE in both directions against a port of NP2kai's lagging per-plane byte queue (egc_readword + egcsftb_{upl,dnl}_sub), which carries the cross-unit carry-in byte the shifter used to read as 0 and is exactly what section 8's relation check cannot see. Section 11 drives the same word feed with sft[3:0] in 8..15, where NP2kai's shiftinput_incw adds 16 - srcbit and CLEARS srcbit instead of taking the byte feed's `subtract 8, add nothing` branch - the suspected defect this bench settles - and asserts BOTH the stack, srcbit, dstbit and whether the produce ran after every unit AND the destination row by value against that same reference queue, which also models the word feed's `if (srcbit >= 8) outptr++`: a persistent one-byte source-window offset (an open defect, modelled by the egc.buf pointer window). Sections 10 and 11 are NP2kai-only rows: their expected values come from that NP2kai port alone, because the Xe10's EGCSHFT.CSV covers srcbit 8-15 only as single-unit copies (S02_A) and no bench replays its decrement-direction fingerprint rows (S05_DIR_DEC_FP0/FP1). Section 23 sweeps the ROP table: all 256 values of the OPE low byte, with the shifter loaded from a source read and the pattern operand taken from the pattern register, the source itself (OPE 0x0100), the foreground colour and the background colour (FGBG 14:13), each compared byte by byte against a transcription of NP2kai's opefn[] dispatch (mem/memegc.c:709-997), plus the same codes through the byte ROP path and through the RL_MEMWRITE (OPE 0x0200) and SHIFT_CPU (OPE 0x0400) operand updates.

module tb_pc9821_egc;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam [31:0] GUEST_RAM = 32'h0200_0000;
  localparam [31:0] PACK_BASE = GUEST_RAM;
  localparam [31:0] GVRAM_BASE = PACK_BASE + 32'h0010_0000;
  localparam [31:0] BACKEND_BASE = PACK_BASE;
  localparam [31:0] WIN_P0 = 32'h000A_8000;
  localparam [31:0] WIN_P1 = 32'h000B_0000;
  localparam [31:0] WIN_P2 = 32'h000B_8000;
  localparam [31:0] WIN_P3 = 32'h000E_0000;
  localparam integer BACKEND_BYTES = 32'h0018_0000;

  reg [3:0]  top_bank = 4'd8;
  reg        ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg        bios_ram_gate = 0;
  reg [7:0]  win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg        gvram_access_page = 0;
  reg        egc_enable = 0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h00FF;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;

  reg        ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire       ioctl_wait, rom_ready, load_error, cpu_run;
  wire [10:0] font_addr;
  wire [15:0] font_data;
  wire       font_we;

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  reg [3:0]  cpu_be = 4'hF;
  reg [7:0]  cpu_burstcount = 8'd1;
  reg        cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire       cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  reg [31:0] pack_base = PACK_BASE;
  reg [31:0] guest_ram_bytes = GUEST_RAM;

  wire [13:0] tram_addr;
  wire [7:0]  tram_din;
  wire        tram_we;
  reg [7:0]   tram_dout = 0;
  reg [7:0]   tram [0:16383];
  wire [4:0]  cg_win_byte_sel;
  wire        cg_win_rd;
  reg [7:0]   cg_win_dout = 0;
  wire [7:0]  cg_win_din;
  wire        cg_win_we;
  reg [18:0]  font_req_addr = 0;
  reg         font_req = 0;
  wire        font_word_valid;
  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;
  wire        fmem_valid, fmem_write;
  wire [3:0]  fmem_be;
  wire [7:0]  fmem_burstcount;
  reg         fmem_ready = 1;
  reg [31:0]  fmem_dout = 0;
  reg         fmem_resp_valid = 0;

  wire [31:0] mem_addr, mem_din;
  reg [31:0]  mem_dout = 32'h0;
  reg [127:0] mem_line_dout = 128'd0;
  wire [3:0]  mem_be;
  wire [7:0]  mem_burstcount;
  wire        mem_line_read, mem_valid, mem_write;
  reg         mem_ready = 1, mem_resp_valid = 0, mem_line_resp_valid = 0;
  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1, mem3_resp_valid = 0;

  // ==== DUT ====
  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  reg        scan_enable = 0;
  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;

  wire [1:0] ems_state;
  wire grcg_expand;
  wire       grcg_expand_nx;

  wire top_shadow_en;
  wire soft_reboot;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
/* verilator lint_off UNUSEDSIGNAL */
  wire        dma_addr_unused = 1'b0;
  wire [31:0] dma_addr = 32'd0;
  wire [31:0] dma_snoop_addr;
  wire [31:0] dma_addr_nx = 32'd0;
  wire        dma_load    = 1'b0;
  wire        dma_load_write = 1'b0;
  wire [31:0] dma_din  = 32'd0;
  wire [3:0]  dma_be   = 4'd0;
  wire        dma_valid = 1'b0;
  wire        dma_write = 1'b0;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
/* verilator lint_on UNUSEDSIGNAL */
  wire        gdc_mem_valid = 1'b0;
  wire        gdc_mem_write = 1'b0;
  wire        gdc_mem_route_egc = 1'b0;
  wire        gdc_mem_route_grcg = 1'b0;
  wire        gdc_mem_page = 1'b0;
  wire  [1:0] gdc_mem_plane = 2'd0;
  wire [14:0] gdc_mem_offset = 15'd0;
  wire [31:0] gdc_mem_din = 32'd0;
  wire  [3:0] gdc_mem_be = 4'd0;
  wire        gdc_mem_ready;
  wire        gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;
  wire pegc_256 = 1'b0;
  wire pegc_256e = 1'b0;
  wire [2:0] scan_dot = 3'b0;
  wire [7:0] peg_packed_idx;
  wire peg_line_sel, peg_line_ready;
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
  wire pmem_ready = 1'b1;
  wire [31:0] pmem_dout = 32'b0;
  wire pmem_resp_valid = 1'b0;
  wire scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;

  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;
  wire dbg_pw_owned;

  reg  [1:0] d8_bank = 2'b00;
  reg        mode2_16color = 1'b1;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);

  // ==== BEHAVIOURAL GVRAM BACKEND ====
  reg [7:0] backend [0:BACKEND_BYTES-1];
  reg        resp_valid_r = 0;
  reg [31:0] resp_data_r = 0;
  integer    backend_reads = 0, backend_writes = 0, backend_words = 0, backend_rd_words = 0;

  function [31:0] plane_addr(input page, input [1:0] plane, input [14:0] off);
    begin
      plane_addr = GVRAM_BASE + (page ? 32'h0002_0000 : 32'h0) +
                   {15'd0, off, 2'b00} + {30'd0, plane};
    end
  endfunction

  function automatic [31:0] win_of(input integer pl);
    win_of = (pl == 0) ? WIN_P0 : (pl == 1) ? WIN_P1 : (pl == 2) ? WIN_P2 : WIN_P3;
  endfunction

  function automatic [7:0] gv_byte(input page, input [1:0] plane, input [14:0] off);
    begin
      case (plane)
        2'd0: gv_byte = dut.u_gmem.mem0[{page, off}];
        2'd1: gv_byte = dut.u_gmem.mem1[{page, off}];
        2'd2: gv_byte = dut.u_gmem.mem2[{page, off}];
        default: gv_byte = dut.u_gmem.mem3[{page, off}];
      endcase
    end
  endfunction

  // COMPAREREAD mask: AND over the ACCESS-enabled planes of (plane word == retained FG bit), EGCREAD.CSV RD20_AM_x (ACCESS gating), RD21/RD22 (FG reference).
  function automatic [15:0] cmp_mask_at(input page, input [14:0] off);
    integer p;
    reg [15:0] m, pw;
    begin
      m = 16'hFFFF;
      for (p = 0; p < 4; p = p + 1)
        if (!egc_access[p]) begin
          pw = gv_byte(page, p[1:0], off) | (gv_byte(page, p[1:0], off + 15'd1) << 8);
          m = m & ~(pw ^ (egc_fg[p] ? 16'hFFFF : 16'h0000));
        end
      cmp_mask_at = m;
    end
  endfunction

  task backend_byte(input [31:0] addr, output [7:0] val);
    reg [31:0] o;
    begin
      o = addr - GVRAM_BASE;
      case (o[1:0])
        2'd0: val = dut.u_gmem.mem0[o[17:2]];
        2'd1: val = dut.u_gmem.mem1[o[17:2]];
        2'd2: val = dut.u_gmem.mem2[o[17:2]];
        default: val = dut.u_gmem.mem3[o[17:2]];
      endcase
    end
  endtask

  wire [31:0] mem_dword = {mem_addr[31:2], 2'b00};

  reg [3:0]  rd_left = 4'd0;
  reg [31:0] rd_addr = 32'd0;

  always @(posedge clk) begin
    mem_resp_valid <= 1'b0;
    if (reset) begin
      rd_left <= 4'd0;
      rd_addr <= 32'd0;
    end else if (mem_valid && mem_ready && (rd_left == 4'd0)) begin
      if (mem_write) begin
        backend_writes = backend_writes + 1;
        for (integer q = 0; q < 4; q = q + 1)
          if (mem_be[q]) backend[mem_dword - BACKEND_BASE + q] <= mem_din[{q, 3'b000} +: 8];
        if (mem_burstcount[3:0] == 4'd2) begin
          backend_words = backend_words + 1;
          for (integer q = 0; q < 4; q = q + 1)
            if (mem_be[q])
              backend[mem_dword - BACKEND_BASE + 4 + q] <= mem_din_hi[{q, 3'b000} +: 8];
        end
      end else begin
        backend_reads = backend_reads + 1;
        backend_rd_words = backend_rd_words + ((mem_burstcount == 8'd0) ? 1 : mem_burstcount);
        rd_addr <= mem_dword;
        rd_left <= (mem_burstcount == 8'd0) ? 4'd1 : mem_burstcount[3:0];
      end
    end
    if (rd_left != 4'd0) begin
      resp_data_r <= {backend[rd_addr - BACKEND_BASE + 3],
                      backend[rd_addr - BACKEND_BASE + 2],
                      backend[rd_addr - BACKEND_BASE + 1],
                      backend[rd_addr - BACKEND_BASE]};
      mem_resp_valid <= 1'b1;
      rd_addr <= rd_addr + 32'd4;
      rd_left <= rd_left - 4'd1;
    end
  end
  always @* mem_dout = resp_data_r;

  initial begin : backend_init
    integer k;
    for (k = 0; k < BACKEND_BYTES; k = k + 1) backend[k] = 8'h00;
  end

  integer errors = 0;
  integer egc_d1_reads = 0;
  integer egc_d1_writes = 0;
  integer egc_eval_cycles = 0;
  always @(posedge clk) if (!reset && dut.u_egc.state == pc9821_egc_pkg::EGC_EVAL) egc_eval_cycles = egc_eval_cycles + 1;
  function integer be_cols(input [3:0] be);
    be_cols = {31'd0, be[0]} + {31'd0, be[1]} + {31'd0, be[2]} + {31'd0, be[3]};
  endfunction
  // NP2kai mem/memegc.c opefn[256] dispatch :935-997, shared functions and constants :709-960.
  function [7:0] np2_rop(input [7:0] rop, input [7:0] s, input [7:0] d, input [7:0] p);
    reg [7:0] r;
    begin
      case (rop)
        8'h00: r = 8'h00;
        8'h0F: r = ~s;
        8'hC0: r = s & d;
        8'hF0: r = s;
        8'hFC: r = s | ((~s) & d);
        8'hFF: r = 8'hFF;
        default: begin
          case (rop)
            8'h03, 8'h0C, 8'h30, 8'h33, 8'h3C, 8'h3F,
            8'hC3, 8'hCC, 8'hCF, 8'hF3: begin
              r = 8'h00;
              if (rop[7]) r = r | (s & d);
              if (rop[5]) r = r | (s & (~d));
              if (rop[3]) r = r | ((~s) & d);
              if (rop[1]) r = r | ((~s) & (~d));
            end
            8'h05, 8'h0A, 8'h50, 8'h55, 8'h5A, 8'h5F,
            8'hA0, 8'hA5, 8'hAA, 8'hAF, 8'hF5, 8'hFA: begin
              r = 8'h00;
              if (rop[7]) r = r | (p & s);
              if (rop[6]) r = r | ((~p) & s);
              if (rop[3]) r = r | (p & (~s));
              if (rop[2]) r = r | ((~p) & (~s));
            end
            default: begin
              r = 8'h00;
              if (rop[7]) r = r | (p & s & d);
              if (rop[6]) r = r | ((~p) & s & d);
              if (rop[5]) r = r | (p & s & (~d));
              if (rop[4]) r = r | ((~p) & s & (~d));
              if (rop[3]) r = r | (p & (~s) & d);
              if (rop[2]) r = r | ((~p) & (~s) & d);
              if (rop[1]) r = r | (p & (~s) & (~d));
              if (rop[0]) r = r | ((~p) & (~s) & (~d));
            end
          endcase
        end
      endcase
      np2_rop = r;
    end
  endfunction

  function [31:0] win_addr(input [1:0] p);
    begin
      win_addr = (p == 2'd0) ? WIN_P0 :
                 (p == 2'd1) ? WIN_P1 :
                 (p == 2'd2) ? WIN_P2 : WIN_P3;
    end
  endfunction
  always @(posedge clk) if (!reset && dut.u_egc.cl_valid && dut.u_egc.cl_ready) begin
    if (dut.u_egc.cl_write) egc_d1_writes = egc_d1_writes + 1;
    else                        egc_d1_reads  = egc_d1_reads  +
                                (dut.u_egc.cl_burst ? be_cols(dut.u_egc.cl_wbe) : 1);
  end
  reg     shifted_any = 1'b0;
  reg     dirs_differ = 1'b0;
  reg [15:0] exp_row [0:7];

  task automatic fail(input [8*100-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== REGISTER LOCKS, as the firmware and the games write them ====
  task automatic egc_set_access(input [15:0] v);
    begin @(negedge clk); egc_access = v; end
  endtask
  task automatic egc_set_fgbg(input [15:0] v);
    begin @(negedge clk); egc_fgbg = v; end
  endtask
  task automatic egc_set_ope(input [15:0] v);
    begin @(negedge clk); egc_ope = v; end
  endtask
  task automatic egc_set_mask(input [15:0] v);
    begin @(negedge clk); egc_mask = v; end
  endtask
  task automatic egc_set_fg(input [15:0] v);
    begin @(negedge clk); egc_fg = v; end
  endtask
  task automatic egc_set_bg(input [15:0] v);
    begin @(negedge clk); egc_bg = v; end
  endtask
  // NP2kai egcshift re-arms on 0x4AC/0x4AE.
  task automatic egc_set_shift(input [15:0] sft, input [15:0] leng);
    begin
      @(negedge clk);
      egc_sft = sft;
      egc_leng = leng;
      egc_shift_we = 1'b1;
      @(negedge clk);
      egc_shift_we = 1'b0;
    end
  endtask

  // ==== REFERENCE SHIFTER ORACLE: NP2kai's LAGGING per-plane queue (mem/memegc.c) ====
  localparam integer ORQ_BASE = 128;
  reg  [7:0] orq [0:255];
  integer    or_in, or_out, or_stack, or_srcbit, or_dstbit;
  integer    or_l, or_r, or_remain, or_dir, or_func;
  reg  [7:0] or_h, or_low;
  reg        or_gate_open;

  task automatic oracle_arm(input [15:0] sft, input [15:0] leng);
    integer src8, dst8;
    begin
      or_remain = (leng & 16'h0FFF) + 16'd1;
      or_dir    = sft[12];
      or_in     = ORQ_BASE;
      or_out    = ORQ_BASE;
      or_srcbit = sft[3:0];
      or_dstbit = sft[7:4];
      src8 = or_srcbit & 3'h7;
      dst8 = or_dstbit & 3'h7;
      or_l = 0; or_r = 0; or_func = 0;
      if (src8 < dst8)      begin or_func = or_dir + 2; or_r = dst8 - src8; or_l = 8 - or_r; end
      else if (src8 > dst8) begin or_func = or_dir + 4; or_l = src8 - dst8; or_r = 8 - or_l; end
      or_stack = 0;
      or_h = 8'h00; or_low = 8'h00;
      or_gate_open = 1'b0;
    end
  endtask

  task automatic oracle_read(input [15:0] srcword, output [15:0] out);
    begin
      if (!or_dir) begin
        orq[or_in] = srcword[7:0]; orq[or_in+1] = srcword[15:8];
      end else begin
        orq[or_in-1] = srcword[7:0]; orq[or_in] = srcword[15:8];
      end
      if (or_stack <= 16) begin
        if (!or_dir) begin
          or_in = or_in + 2;
          if (or_srcbit >= 8) or_out = or_out + 1;
        end else begin
          or_in = or_in - 2;
          if (or_srcbit >= 8) or_out = or_out - 1;
        end
        or_stack = or_stack + (16 - or_srcbit);
        or_srcbit = 0;
      end
      if (or_stack < (16 - or_dstbit)) begin
        out = {or_h, or_low};
        or_gate_open = 1'b0;
      end else begin
        or_gate_open = 1'b1;
        or_stack = or_stack - (16 - or_dstbit);
        if (or_func == 4) begin
          if (or_remain >= 8) or_remain = or_remain - 8; else or_remain = 0;
          or_low = (orq[or_out] << or_l) | (orq[or_out+1] >> or_r); or_out = or_out + 1;
          if (or_remain != 0) begin
            if (or_remain >= 8) or_remain = or_remain - 8; else or_remain = 0;
            or_h = (orq[or_out] << or_l) | (orq[or_out+1] >> or_r); or_out = or_out + 1;
          end
        end else begin
          if (or_remain >= 8) or_remain = or_remain - 8; else or_remain = 0;
          or_out = or_out - 1;
          or_h = (orq[or_out+1] >> or_l) | (orq[or_out] << or_r);
          if (or_remain != 0) begin
            if (or_remain >= 8) or_remain = or_remain - 8; else or_remain = 0;
            or_out = or_out - 1;
            or_low = (orq[or_out+1] >> or_l) | (orq[or_out] << or_r);
          end
        end
        out = {or_h, or_low};
      end
    end
  endtask

  // ==== CPU ACCESS, in the shape z486 presents to the subsystem ====
  task automatic cpu_word_write(input [31:0] addr, input [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = addr;
      cpu_din = addr[1] ? {data, 16'd0} : {16'd0, data};
      cpu_be = (addr[1] ? 4'b1100 : 4'b0011);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
      gvram_flush();
      repeat (3) @(posedge clk);
    end
  endtask

  task automatic cpu_word_read(input [31:0] addr, output [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = addr;
      cpu_be = (addr[1] ? 4'b1100 : 4'b0011);
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (!cpu_resp_valid) @(negedge clk);
      #1;
      data = addr[1] ? cpu_dout[31:16] : cpu_dout[15:0];
      @(negedge clk);
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
      gvram_flush();
      repeat (3) @(posedge clk);
    end
  endtask

  task automatic cpu_byte_write(input [31:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      cpu_addr = addr;
      cpu_din = {24'd0, data} << {addr[1:0], 3'b000};
      cpu_be = 4'b0001 << addr[1:0];
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
      gvram_flush();
      repeat (3) @(posedge clk);
    end
  endtask

  task automatic cpu_byte_read(input [31:0] addr, output [7:0] data);
    begin
      @(negedge clk);
      cpu_addr = addr;
      cpu_be = 4'b0001 << addr[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (!cpu_resp_valid) @(negedge clk);
      #1;
      data = cpu_dout[{addr[1:0], 3'b000} +: 8];
      @(negedge clk);
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
      gvram_flush();
      repeat (3) @(posedge clk);
    end
  endtask

  task automatic gvram_flush;
    begin
      @(negedge clk);
      scan_line_tick = 1'b1;
      @(negedge clk);
      scan_line_tick = 1'b0;
      @(posedge clk);
      while (1'b0) @(posedge clk);
      @(posedge clk);
    end
  endtask

  task automatic port_write16(inout [15:0] regv, input [15:0] data);
    begin
      @(negedge clk);
      regv = data;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] b;
  reg [15:0] w;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    ioctl_download = 1;
    @(negedge clk);
    ioctl_addr = 27'd0; ioctl_dout = 16'hBEEF; ioctl_wr = 1;
    @(negedge clk);
    ioctl_wr = 0;
    while (ioctl_wait) @(negedge clk);
    ioctl_addr = 27'h00F_FFFE; ioctl_dout = 16'hFFFF; ioctl_wr = 1;
    @(negedge clk);
    ioctl_wr = 0;
    ioctl_download = 0;
    repeat (5) @(posedge clk);
    if (!cpu_run) fail("the CPU never came out of the ROM-load hold");

    egc_enable = 1'b0;
    cpu_word_write(WIN_P0 + 15'h2000, 16'h1234);
    if (gv_byte(0, 2'd0, 15'h2000) !== 8'h34 ||
        gv_byte(0, 2'd0, 15'h2001) !== 8'h12)
      fail("gate off: the store did not land in the addressed plane");
    if (gv_byte(0, 2'd1, 15'h2000) !== 8'h00)
      fail("gate off: the store reached a plane it should not have");
    cpu_word_write(WIN_P0 + 15'h2002, 16'h5678);
    if (gv_byte(0, 2'd1, 15'h2000) !== 8'h00)
      fail("gate off: a second store reached plane 1");

    // rec98 th01/hardware/egcrect.cpp:3-28 with egc_impl.hpp:4-12's register set.
    egc_enable = 1'b1;
    egc_set_access(16'hFFF0);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h3100);
    egc_set_mask(16'hFFFF);
    egc_set_shift(16'h0000, 16'h000F);

    egc_enable = 1'b0;
    gvram_access_page = 1'b1;
    for (integer off = 0; off < 8; off = off + 2) begin
      cpu_word_write(WIN_P0 + 15'h1000 + off, 16'hB1C1 + off);
      cpu_word_write(WIN_P1 + 15'h1000 + off, 16'hD2E2 + off);
      cpu_word_write(WIN_P2 + 15'h1000 + off, 16'hF3A3 + off);
      cpu_word_write(WIN_P3 + 15'h1000 + off, 16'hA4B4 + off);
    end
    gvram_access_page = 1'b0;
    egc_enable = 1'b1;

    // PLOAD_R latches the selected PAT plane only (PC98_EGC_CONFORMANCE v1.3 README, RD02_PAT_S0..S3); NP2kai latches all four from one read.
    for (integer off = 0; off < 8; off = off + 2) begin
      gvram_access_page = 1'b1;
      for (integer k = 0; k < 4; k = k + 1) begin
        egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
        cpu_word_read(WIN_P0 + 15'h1000 + off, w);
      end
      egc_set_fgbg(16'h00FF);
      gvram_access_page = 1'b0;
      if (w !== (16'hB1C1 + off))
        $display("note: source read back %04x, expected %04x (backend %02x %02x %02x %02x)",
                 w, 16'hB1C1 + off,
                 gv_byte(1,2'd0,15'h1000 + (off+0)),
                 gv_byte(1,2'd0,15'h1000 + (off+1)),
                 gv_byte(1,2'd0,15'h1000 + (off+2)),
                 gv_byte(1,2'd0,15'h1000 + (off+3)));
      gvram_access_page = 1'b0;
      cpu_word_write(WIN_P0 + 15'h1000 + off, w);
    end
    for (integer off = 0; off < 8; off = off + 1) begin
      if (gv_byte(0, 2'd0, 15'h1000 + off[14:0]) !==
          gv_byte(1, 2'd0, 15'h1000 + off[14:0]))
        fail("0x3100: plane 0 byte differs from the source page's plane 0");
      if (gv_byte(0, 2'd1, 15'h1000 + off[14:0]) !==
          gv_byte(1, 2'd1, 15'h1000 + off[14:0]))
        fail("0x3100: plane 1 byte differs from the source page's plane 1");
      if (gv_byte(0, 2'd2, 15'h1000 + off[14:0]) !==
          gv_byte(1, 2'd2, 15'h1000 + off[14:0]))
        fail("0x3100: plane 2 byte differs from the source page's plane 2");
      if (gv_byte(0, 2'd3, 15'h1000 + off[14:0]) !==
          gv_byte(1, 2'd3, 15'h1000 + off[14:0]))
        fail("0x3100: plane 3 (the E0000 intensity window) differs too");
    end
    if (gv_byte(1, 2'd0, 15'h1000) !== 8'hC1)
      fail("0x3100: the source page was modified");

    // rec98 TH01 egc_setup_copy_masked: the byte store to 0x4A8 replaces only the mask's low byte.
    egc_enable = 1'b0;
    for (integer off = 0; off < 8; off = off + 2)
      cpu_word_write(WIN_P0 + 15'h1100 + off, 16'h5A5A);
    egc_enable = 1'b1;
    egc_set_mask(16'hFF00);
    gvram_access_page = 1'b1;
    cpu_word_read(WIN_P0 + 15'h1000, w);
    gvram_access_page = 1'b0;
    cpu_word_write(WIN_P0 + 15'h1100, w);
    if (gv_byte(0, 2'd0, 15'h1101) !== 8'hB1)
      fail("masked copy: the high byte did not take the pattern");
    if (gv_byte(0, 2'd0, 15'h1100) !== 8'h5A)
      fail("masked copy: the low byte was overwritten despite the mask");
    if (gv_byte(0, 2'd1, 15'h1101) !== 8'hD2)
      fail("masked copy: plane 1's high byte did not take the pattern");
    if (gv_byte(0, 2'd1, 15'h1100) !== 8'h00)
      fail("masked copy: plane 1's low byte was overwritten despite the mask");
    egc_set_mask(16'hFFFF);

    // rec98 th01/hardware/egcrect.cpp:23, th04/main/tile/render_a.asm:21, th01/hardware/egc_impl.hpp:4-12 (ACTIVEPLANE 0xFFF0, READPLANE 0x00FF, MODE 0x3100, MASK 0xFFFF, BITLENGTH 0xF).
    // WS_PATREG datum is the pattern register: NP2kai mem/memegc.c egc_opew case 0x1000; EGCREAD.CSV RD17_P_*.

    // Four selected reads load four PAT planes: PC98_EGC_CONFORMANCE README (B05_PLOAD_READ, RD02_PAT_S0..S3).
    egc_enable = 1'b0;
    cpu_word_write(WIN_P0 + 15'h1500, 16'h1111);
    cpu_word_write(WIN_P1 + 15'h1500, 16'h2222);
    cpu_word_write(WIN_P2 + 15'h1500, 16'h3333);
    cpu_word_write(WIN_P3 + 15'h1500, 16'h4444);
    egc_enable = 1'b1;
    egc_set_access(16'hFFF0);
    egc_set_mask(16'hFFFF);
    egc_set_shift(16'h0000, 16'h000F);
    egc_set_ope(16'h0100);
    for (integer k = 0; k < 4; k = k + 1) begin
      egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
      cpu_word_read(WIN_P0 + 15'h1500, w);
    end
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h1000);
    cpu_word_write(WIN_P0 + 15'h1600, 16'h0000);
    if (gv_byte(0, 2'd0, 15'h1600) !== 8'h11 || gv_byte(0, 2'd0, 15'h1601) !== 8'h11)
      fail("1b fixture: the pattern register's plane 0 is not the selected 0x1111");
    if (gv_byte(0, 2'd1, 15'h1600) !== 8'h22 || gv_byte(0, 2'd1, 15'h1601) !== 8'h22)
      fail("1b fixture: the pattern register's plane 1 is not the selected 0x2222");
    if (gv_byte(0, 2'd2, 15'h1600) !== 8'h33 || gv_byte(0, 2'd2, 15'h1601) !== 8'h33)
      fail("1b fixture: the pattern register's plane 2 is not the selected 0x3333");
    if (gv_byte(0, 2'd3, 15'h1600) !== 8'h44 || gv_byte(0, 2'd3, 15'h1601) !== 8'h44)
      fail("1b fixture: the pattern register's plane 3 is not the selected 0x4444");

    egc_enable = 1'b0;
    cpu_word_write(WIN_P0 + 15'h1520, 16'hAAAA);
    cpu_word_write(WIN_P1 + 15'h1520, 16'hBBBB);
    cpu_word_write(WIN_P2 + 15'h1520, 16'h5A5A);
    cpu_word_write(WIN_P3 + 15'h1520, 16'hDDDD);
    egc_enable = 1'b1;
    egc_set_ope(16'h0100);
    egc_set_fgbg(16'h02FF);
    cpu_word_read(WIN_P0 + 15'h1520, w);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h1000);
    cpu_word_write(WIN_P0 + 15'h1620, 16'h0000);
    if (gv_byte(0, 2'd0, 15'h1620) !== 8'h11)
      fail("normal PLOAD_R changed an UNSELECTED pattern plane (0) - it must not (RD02_PAT_S0)");
    if (gv_byte(0, 2'd1, 15'h1620) !== 8'h22)
      fail("normal PLOAD_R changed an UNSELECTED pattern plane (1) - it must not (RD02_PAT_S1)");
    if (gv_byte(0, 2'd2, 15'h1620) !== 8'h5A || gv_byte(0, 2'd2, 15'h1621) !== 8'h5A)
      fail("normal PLOAD_R did not load the SELECTED pattern plane (2) - RD02_PAT_S2");
    if (gv_byte(0, 2'd3, 15'h1620) !== 8'h44)
      fail("normal PLOAD_R changed an UNSELECTED pattern plane (3) - it must not (RD02_PAT_S3)");
    egc_set_ope(16'h0100);
    for (integer k = 0; k < 4; k = k + 1) begin
      egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
      cpu_word_read(WIN_P0 + 15'h1500, w);
    end
    egc_set_fgbg(16'h00FF);

    egc_enable = 1'b0;
    for (integer off = 0; off < 8; off = off + 2) begin
      cpu_word_write(WIN_P0 + 15'h1400 + off, 16'hB1C1 + off);
      cpu_word_write(WIN_P1 + 15'h1400 + off, 16'hD2E2 + off);
      cpu_word_write(WIN_P2 + 15'h1400 + off, 16'hF3A3 + off);
      cpu_word_write(WIN_P3 + 15'h1400 + off, 16'hA4B4 + off);
      cpu_word_write(WIN_P0 + 15'h1420 + off, 16'h0000);
      cpu_word_write(WIN_P1 + 15'h1420 + off, 16'h0000);
      cpu_word_write(WIN_P2 + 15'h1420 + off, 16'h0000);
      cpu_word_write(WIN_P3 + 15'h1420 + off, 16'h0000);
    end
    egc_enable = 1'b1;
    egc_set_ope(16'h3100);
    egc_set_access(16'hFFF0);
    egc_set_mask(16'hFFFF);
    egc_set_shift(16'h0000, 16'h000F);
    for (integer off = 0; off < 8; off = off + 2) begin
      gvram_access_page = 1'b1;
      cpu_word_read(WIN_P0 + 15'h1400 + off, w);
      gvram_access_page = 1'b0;
      cpu_word_write(WIN_P0 + 15'h1420 + off, w);
    end
    for (integer off = 0; off < 8; off = off + 1) begin
      if (gv_byte(0, 2'd0, 15'h1420 + off[14:0]) !== gv_byte(1, 2'd0, 15'h1400 + off[14:0]))
        fail("0x3100 one-read copy: plane 0 did not carry the source");
      if (gv_byte(0, 2'd1, 15'h1420 + off[14:0]) !== gv_byte(1, 2'd1, 15'h1400 + off[14:0]))
        fail("0x3100 one-read copy: plane 1 did not carry the source (stale pattern register)");
      if (gv_byte(0, 2'd2, 15'h1420 + off[14:0]) !== gv_byte(1, 2'd2, 15'h1400 + off[14:0]))
        fail("0x3100 one-read copy: plane 2 did not carry the source (stale pattern register)");
      if (gv_byte(0, 2'd3, 15'h1420 + off[14:0]) !== gv_byte(1, 2'd3, 15'h1400 + off[14:0]))
        fail("0x3100 one-read copy: plane 3 did not carry the source (stale pattern register)");
    end
    egc_set_ope(16'h0000);
    egc_set_fgbg(16'h00FF);

    // Main BIOS 0x1400 fill: BANK7.BIN@0x35A1.
    egc_set_access(16'hFFF0);
    egc_set_fgbg(16'h40FF);
    egc_set_ope(16'h1400);
    egc_set_fg(16'h0009);
    for (integer off = 0; off < 8; off = off + 2)
      cpu_word_write(WIN_P0 + 15'h3000 + off, 16'h0000);
    for (integer off = 0; off < 8; off = off + 1) begin
      if (gv_byte(0, 2'd0, 15'h3000 + off[14:0]) !== 8'hFF)
        fail("0x1400 fill: plane 0 (colour bit 0) is not full");
      if (gv_byte(0, 2'd1, 15'h3000 + off[14:0]) !== 8'h00)
        fail("0x1400 fill: plane 1 (colour bit 1 clear) is not empty");
      if (gv_byte(0, 2'd2, 15'h3000 + off[14:0]) !== 8'h00)
        fail("0x1400 fill: plane 2 (colour bit 2 clear) is not empty");
      if (gv_byte(0, 2'd3, 15'h3000 + off[14:0]) !== 8'hFF)
        fail("0x1400 fill: plane 3 (colour bit 3) is not full");
    end

    // Main BIOS 0x28F0 row shift: BANK7.BIN@0x356B.
    egc_set_access(16'hFFF0);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h28F0);
    egc_set_shift(16'h0000, 16'h027F);
    egc_enable = 1'b0;
    for (integer pl = 0; pl < 4; pl = pl + 1)
      for (integer off = 0; off < 16; off = off + 2)
        cpu_word_write(win_of(pl) + 15'h4000 + off, (16'h9100 ^ 16'(pl * 16'h1357)) + 16'(off));
    egc_enable = 1'b1;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_read(WIN_P0 + 15'h4000 + off, w);
      cpu_word_write(WIN_P0 + 15'h4200 + off, w);
    end
    for (integer pl = 0; pl < 4; pl = pl + 1)
      for (integer off = 0; off < 16; off = off + 1) begin
        if (gv_byte(0, pl[1:0], 15'h4200 + off[14:0]) !==
            ((off[0] ? 8'(((16'h9100 ^ 16'(pl * 16'h1357)) + 16'(off & ~1)) >> 8)
                     : 8'((16'h9100 ^ 16'(pl * 16'h1357)) + 16'(off)))))
          fail("0x28F0: the row copy did not land byte-for-byte on every plane");
      end

    // th04/hardware/egcrect.cpp:41-93 (0x29F0 rect copy).
    egc_set_ope(16'h29F0);
    egc_set_shift(16'h0000, 16'h000F);
    egc_enable = 1'b0;
    for (integer pl = 0; pl < 4; pl = pl + 1)
      for (integer off = 0; off < 16; off = off + 2)
        cpu_word_write(win_of(pl) + 15'h5000 + off, (16'h3C00 ^ 16'(pl * 16'h2468)) + 16'(off));
    egc_enable = 1'b1;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_read(WIN_P0 + 15'h5000 + off, w);
      cpu_word_write(WIN_P0 + 15'h5200 + off, w);
    end
    for (integer pl = 0; pl < 4; pl = pl + 1)
      for (integer off = 0; off < 16; off = off + 1) begin
        if (gv_byte(0, pl[1:0], 15'h5200 + off[14:0]) !==
            ((off[0] ? 8'(((16'h3C00 ^ 16'(pl * 16'h2468)) + 16'(off & ~1)) >> 8)
                     : 8'((16'h3C00 ^ 16'(pl * 16'h2468)) + 16'(off)))))
          fail("0x29F0: the rect copy did not land byte-for-byte on every plane");
      end

    egc_set_ope(16'h1400);
    egc_set_fgbg(16'h40FF);
    egc_set_fg(16'h000F);
    egc_set_access(16'hFFF1);
    egc_enable = 1'b0;
    for (integer pl = 0; pl < 4; pl = pl + 1)
      for (integer off = 0; off < 4; off = off + 2)
        cpu_word_write(win_of(pl) + 15'h6000 + off, 16'h0000);
    egc_enable = 1'b1;
    for (integer off = 0; off < 4; off = off + 2)
      cpu_word_write(WIN_P0 + 15'h6000 + off, 16'hFFFF);
    if (gv_byte(0, 2'd0, 15'h6000) !== 8'h00)
      fail("plane enable: a disabled plane 0 was written");
    if (gv_byte(0, 2'd1, 15'h6000) !== 8'hFF)
      fail("plane enable: an enabled plane 1 was not written");
    if (gv_byte(0, 2'd2, 15'h6000) !== 8'hFF)
      fail("plane enable: an enabled plane 2 was not written");
    if (gv_byte(0, 2'd3, 15'h6000) !== 8'hFF)
      fail("plane enable: an enabled plane 3 was not written");
    egc_set_access(16'hFFF0);

    gvram_access_page = 1'b0;
    egc_enable = 1'b0;
    cpu_word_write(WIN_P0 + 15'h7000, 16'h00AB);
    cpu_word_write(WIN_P1 + 15'h7000, 16'h00CD);
    egc_enable = 1'b1;
    // NP2kai read plane `pl = (egc.fgbg >> 8) & 3`.
    egc_set_ope(16'h0000);
    egc_set_fgbg(16'h0100);
    cpu_word_read(WIN_P0 + 15'h7000, w);
    if (w !== 16'h00CD) begin
      $display("FAIL: read plane 1 returned %04x, expected 00cd", w);
      errors = errors + 1;
    end
    egc_set_fgbg(16'h0000);
    cpu_word_read(WIN_P0 + 15'h7000, w);
    if (w !== 16'h00AB) begin
      $display("FAIL: read plane 0 returned %04x, expected 00ab", w);
      errors = errors + 1;
    end
    // COMPAREREAD also compares in PAT mode: EGCREAD.CSV RD22_PATSEL (retained-FG mask).
    egc_set_ope(16'h2000);
    egc_set_fgbg(16'h0100);
    cpu_word_read(WIN_P0 + 15'h7000, w);
    if (w !== cmp_mask_at(1'b0, 15'h7000)) begin
      $display("FAIL: COMPAREREAD returned %04x, expected the colour-key mask %04x",
               w, cmp_mask_at(1'b0, 15'h7000));
      errors = errors + 1;
    end
    // SHIFT_CPU returns the READ plane: mem/memegc.c:1091-1098 `mem[ad + planead[pl]]`.
    egc_set_ope(16'h0400);
    egc_set_fgbg(16'h0100);
    cpu_word_read(WIN_P0 + 15'h7000, w);
    if (w !== 16'h00CD) begin
      $display("FAIL: SHIFT_CPU read returned %04x, expected the read plane 00cd", w);
      errors = errors + 1;
    end
    egc_set_ope(16'h0000);
    egc_set_fgbg(16'h00FF);

    egc_enable = 1'b0;
    egc_set_ope(16'h3100);
    cpu_word_write(WIN_P0 + 15'h7F00, 16'h0F0F);
    cpu_word_write(WIN_P0 + 15'h7F10, 16'h0F0F);
    if (gv_byte(0, 2'd1, 15'h7F10) !== 8'h00)
      fail("gate off: a plane other than the addressed one changed");
    if (gv_byte(0, 2'd0, 15'h7F10) !== 8'h0F)
      fail("gate off: the addressed plane did not take the plain store");

    // rec98 libs/master.lib/egc_shift_down.asm:141-143 (ope 0x28F0, `or AX,1000h`); NP2kai mem/memegc.c egcshift(): func = (sft >> 12) & 1,
    // pointers start at buf + 4096/8 + 3, shift arithmetic inverted.
    egc_set_access(16'hFFF0);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h28F0);
    egc_set_shift(16'h0042, 16'h000F);
    egc_enable = 1'b0;
    for (integer off = 0; off < 16; off = off + 2)
      cpu_word_write(WIN_P0 + 15'h6000 + off, 16'h9183 + off);
    egc_enable = 1'b1;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_read(WIN_P0 + 15'h6000 + off, w);
      cpu_word_write(WIN_P0 + 15'h6200 + off, w);
    end
    for (integer off = 0; off < 16; off = off + 1) begin
      if (gv_byte(0, 2'd0, 15'h6200 + off[14:0]) !==
          gv_byte(0, 2'd0, 15'h6000 + off[14:0]))
        shifted_any = 1'b1;
    end

    egc_set_shift(16'h1042, 16'h000F);
    egc_enable = 1'b0;
    for (integer off = 0; off < 16; off = off + 2)
      cpu_word_write(WIN_P0 + 15'h6400 + off, 16'h9183 + off);
    egc_enable = 1'b1;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_read(WIN_P0 + 15'h6400 + off, w);
      cpu_word_write(WIN_P0 + 15'h6600 + off, w);
    end

    for (integer off = 0; off < 16; off = off + 1) begin
      if (gv_byte(0, 2'd0, 15'h6600 + off[14:0]) !==
          gv_byte(0, 2'd0, 15'h6200 + off[14:0]))
        dirs_differ = 1'b1;
    end
    if (!dirs_differ)
      fail("sft bit 12 ignored: descending stream == ascending");

    if (!shifted_any)
      fail("dir=0 shift inert: unit byte-identical to source");

    // NP2kai io/egc.c:91-113 (0x4AC-0x4AF handlers end with egcshift()); mem/memegc.c:1046-1078 egc_opew ANDs srcmask into the write mask.
    egc_set_access(16'hFFF0);
    egc_set_fgbg(16'h00FF);
    egc_set_mask(16'hFFFF);

    egc_set_shift(16'h0000, 16'h000F);
    egc_set_ope(16'h0000);
    cpu_word_write(WIN_P0 + 15'h7000, 16'h0000);

    egc_set_shift(16'h0000, 16'h0003);
    egc_set_ope(16'h0CF0);
    cpu_word_write(WIN_P0 + 15'h7200, 16'h0000);

    egc_set_shift(16'h0000, 16'h000F);

    egc_set_ope(16'h08FF);
    cpu_word_write(WIN_P0 + 15'h7000, 16'h0000);

    if (gv_byte(0, 2'd0, 15'h7000) !== 8'hFF)
      fail("EGC re-arm did not restore srcmask: first byte masked by a stale srcmask");
    if (gv_byte(0, 2'd0, 15'h7001) !== 8'hFF)
      fail("EGC re-arm did not restore srcmask: second byte masked by a stale srcmask");

    // rec98 master.lib egc_shift_left_all.asm; NP2kai's shifter reads its output pointer one unit behind its input pointer.
    egc_enable = 1'b0;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_write(WIN_P0 + 15'h6C00 + off[14:0], 16'h0000);
      cpu_word_write(WIN_P0 + 15'h6E00 + off[14:0], 16'h0000);
    end
    cpu_word_write(WIN_P0 + 15'h6BFE, 16'h0000);
    for (integer n = 0; n < 8; n = n + 1)
      cpu_word_write(WIN_P0 + 15'h6A00 + 2 * n, {(8'h80 + 3 * n[7:0]), (8'h40 + n[7:0])});
    egc_enable = 1'b1;
    egc_set_access(16'hFFF0);
    egc_set_mask(16'hFFFF);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h28F0);

    for (integer d = 0; d < 2; d = d + 1) begin
      reg [15:0] dst_base;
      dst_base = 15'h6C00 + 2 * d * 15'h0100;
      egc_set_shift(d ? 16'h1002 : 16'h0002, 16'h027F);
      oracle_arm(d ? 16'h1002 : 16'h0002, 16'h027F);
      for (integer n = 0; n < 8; n = n + 1) begin
        reg [15:0] src16, exp16;
        src16 = {(8'h80 + 3 * n[7:0]), (8'h40 + n[7:0])};
        cpu_word_read(WIN_P0 + 15'h6A00 + 2 * n, w);
        oracle_read(src16, exp16);
        exp_row[n] = exp16;
        cpu_word_write(WIN_P0 + dst_base + 2 * n - 2, w);
      end
      for (integer j = 0; j < 7; j = j + 1) begin
        if (gv_byte(0, 2'd0, dst_base + 2 * j) !== exp_row[j+1][7:0] ||
            gv_byte(0, 2'd0, dst_base + 2 * j + 1) !== exp_row[j+1][15:8]) begin
          $display("FAIL shake dir%0d row word %0d: got %02x%02x want %04x", d, j,
                   gv_byte(0, 2'd0, dst_base + 2 * j + 1),
                   gv_byte(0, 2'd0, dst_base + 2 * j), exp_row[j+1]);
          errors = errors + 1;
        end
      end
    end
    if (gv_byte(0, 2'd0, 15'h6BFE) !== 8'h00)
      fail("shake: the gated first unit wrote its DI = SI - 2 slot");

    // NP2kai word feed vs byte feed: mem/memegc.c:611-623 against :590-609.
    egc_enable = 1'b0;
    for (integer off = 0; off < 16; off = off + 2) begin
      cpu_word_write(WIN_P0 + 15'h6200 + off[14:0], 16'h0000);
      cpu_word_write(WIN_P0 + 15'h6400 + off[14:0], 16'h0000);
      cpu_word_write(WIN_P0 + 15'h6600 + off[14:0], 16'h0000);
    end
    cpu_word_write(WIN_P0 + 15'h63FE, 16'h0000);
    cpu_word_write(WIN_P0 + 15'h65FE, 16'h0000);
    for (integer n = 0; n < 8; n = n + 1)
      cpu_word_write(WIN_P0 + 15'h6200 + 2 * n, {(8'h80 + 3 * n[7:0]), (8'h40 + n[7:0])});
    egc_enable = 1'b1;
    egc_set_access(16'hFFF0);
    egc_set_mask(16'hFFFF);
    egc_set_fgbg(16'h00FF);
    egc_set_ope(16'h28F0);

    begin : word_srcbit8
      integer w_row_words;
      w_row_words = 0;
      for (integer d = 0; d < 2; d = d + 1) begin
        reg [15:0] dst_base;
        dst_base = 15'h6400 + 2 * d * 15'h0100;
        egc_set_shift(d ? 16'h100A : 16'h000A, 16'h027F);
        oracle_arm(d ? 16'h100A : 16'h000A, 16'h027F);
        for (integer n = 0; n < 8; n = n + 1) begin
          reg [15:0] src16, exp16;
          src16 = {(8'h80 + 3 * n[7:0]), (8'h40 + n[7:0])};
          cpu_word_read(WIN_P0 + 15'h6200 + 2 * n, w);
          oracle_read(src16, exp16);
          exp_row[n] = exp16;
          if (dut.u_egc.stack !== or_stack[5:0] ||
              dut.u_egc.srcbit !== or_srcbit[3:0] ||
              dut.u_egc.dstbit !== or_dstbit[3:0] ||
              (dut.u_egc.srcmask != 16'h0000) !== or_gate_open) begin
            $display("FAIL word feed srcbit>=8 dir%0d read %0d: stack=%0d srcbit=%0d dstbit=%0d mask=%04x produced=%b, reference stack=%0d srcbit=%0d dstbit=%0d produced=%b",
                     d, n, dut.u_egc.stack, dut.u_egc.srcbit, dut.u_egc.dstbit,
                     dut.u_egc.srcmask, (dut.u_egc.srcmask != 16'h0000),
                     or_stack, or_srcbit, or_dstbit, or_gate_open);
            errors = errors + 1;
          end
          cpu_word_write(WIN_P0 + dst_base + 2 * n - 2, w);
        end
        for (integer j = 0; j < 7; j = j + 1) begin
          w_row_words = w_row_words + 1;
          if (gv_byte(0, 2'd0, dst_base + 2 * j) !== exp_row[j+1][7:0] ||
              gv_byte(0, 2'd0, dst_base + 2 * j + 1) !== exp_row[j+1][15:8]) begin
            $display("FAIL word feed srcbit>=8 dir%0d row word %0d: got %02x%02x want %04x", d, j,
                     gv_byte(0, 2'd0, dst_base + 2 * j + 1),
                     gv_byte(0, 2'd0, dst_base + 2 * j), exp_row[j+1]);
            errors = errors + 1;
          end
        end
      end
      $display("NOTE egc: word feed srcbit>=8 - state, gate schedule and all %0d destination words match the reference queue (offset INCLUDED)",
               w_row_words);
    end

    begin
      integer rd0, rd1, k;
      egc_enable = 1'b0;
      gvram_access_page = 1'b1;
      for (k = 0; k < 512; k = k + 1)
        cpu_word_write(WIN_P0 + 15'h2000 + 2 * k, 16'h1000 + k[15:0]);
      gvram_access_page = 1'b0;
      gvram_flush;
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_ope(16'h3100);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      rd0 = backend_reads;
      for (k = 0; k < 256; k = k + 1) begin
        gvram_access_page = 1'b1;
        cpu_word_read(WIN_P0 + 15'h2000 + 2 * k, w);
        gvram_access_page = 1'b0;
      end
      rd1 = backend_reads - rd0;
      $display("NOTE egc: sequential source walk of 256 units -> %0d backend reads (one read per %0d units)", rd1, rd1 > 0 ? 256 / rd1 : 0);
      if (rd1 > 256)
        fail("the EGC source read is not coalesced: the unit's columns must be one burst, not one read per column");
    end

    begin : src_fetch
      integer r_a, r_b;
      reg [15:0] rw, rw2;
      egc_enable = 1'b1;
      gvram_access_page = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h3100);

      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_read(WIN_P0 + 15'h1000, rw);
      r_b = egc_d1_reads;
      if (r_b - r_a != 2)
        fail("EGC 16-bit source read fetched the whole dword: expected 2 columns on lanes 0:1");
      if (rw !== cmp_mask_at(1'b1, 15'h1000))
        fail("EGC 16-bit source read returned the wrong word");

      gvram_access_page = 1'b0;
      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_write(WIN_P0 + 15'h1100, rw);
      r_b = egc_d1_reads;
      if (r_b - r_a != 0)
        fail("EGC full-mask copy write still fetched a source it does not use");
      if (gv_byte(0, 2'd0, 15'h1100) !== 8'hC1 || gv_byte(0, 2'd0, 15'h1101) !== 8'hB1)
        fail("EGC source-skip changed the copy's result");

      gvram_access_page = 1'b1;
      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_read(WIN_P0 + 15'h1002, rw2);
      r_b = egc_d1_reads;
      if (r_b - r_a != 2)
        fail("EGC 16-bit source read on lanes 2:3 fetched the wrong column count");
      if (rw2 !== cmp_mask_at(1'b1, 15'h1002))
        fail("EGC 16-bit source read on lanes 2:3 returned the wrong word");
      gvram_access_page = 1'b0;

      egc_set_ope(16'h1400);
      egc_set_fgbg(16'h40FF);
      egc_set_fg(16'h0009);
      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_write(WIN_P0 + 15'h1300, 16'hFFFF);
      r_b = egc_d1_reads;
      if (r_b - r_a != 0)
        fail("EGC solid colour fill fetched a source it does not use");
      if (gv_byte(0, 2'd0, 15'h1300) !== 8'hFF || gv_byte(0, 2'd1, 15'h1300) !== 8'h00 ||
          gv_byte(0, 2'd3, 15'h1300) !== 8'hFF)
        fail("EGC solid colour fill wrote the wrong planes");
      $display("NOTE egc: source fetch - 16-bit read = 2 columns, full-mask copy write = 0 reads, solid fill = 0 reads");
    end

    begin : posted_write
      reg [15:0] pw;
      egc_enable = 1'b0;
      gvram_access_page = 1'b1;
      cpu_word_write(WIN_P0 + 15'h1800, 16'hB1C1);
      egc_enable = 1'b1;
      gvram_access_page = 1'b0;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h3100);

      mem_ready = 1'b0;
      @(negedge clk);
      cpu_addr = WIN_P0 + 15'h1800;
      cpu_din  = 16'hB1C1;
      cpu_be   = 4'b0011;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0;
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);

      gvram_access_page = 1'b1;
      @(negedge clk);
      cpu_addr = WIN_P0 + 15'h1800;
      cpu_be   = 4'b0011;
      cpu_write = 1'b0;
      cpu_valid = 1'b1;
      while (!(dut.u_egc.cl_valid && !dut.u_egc.cl_write)) @(negedge clk);
      @(negedge clk);
      mem_ready = 1'b1;
      while (!cpu_ready) @(negedge clk);
      cpu_valid = 1'b0; cpu_be = 4'b0;
      while (!cpu_resp_valid) @(negedge clk);
      #1; pw = cpu_dout[15:0];
      @(negedge clk);
      while (dut.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(negedge clk);
      repeat (3) @(posedge clk);

      if (pw !== cmp_mask_at(1'b1, 15'h1800))
        fail("the posted write's completion was taken for the next read's: the EGC read returned stale data");
      $display("NOTE egc: posted write - a read presented while the write drains returns the source address's colour-key mask");
    end

    begin : write_skips_eval
      reg [15:0] fw;
      integer eval_wr, eval_rd, r_a, r_b;
      egc_enable = 1'b0;
      gvram_access_page = 1'b1;
      cpu_word_write(WIN_P0 + 15'h1C00, 16'hD4E2);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h3100);

      eval_rd = egc_eval_cycles;
      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_read(WIN_P0 + 15'h1C00, fw);
      r_b = egc_d1_reads;
      if (egc_eval_cycles - eval_rd < 1)
        fail("EGC read did not evaluate: the S_EVAL probe is dead and section 16 asserts nothing");
      if ((r_b - r_a) != 2)
        fail("EGC fast-path read fetched the wrong column count");
      if (fw !== cmp_mask_at(1'b1, 15'h1C00))
        fail("EGC fast-path read returned the wrong word");

      gvram_access_page = 1'b0;
      eval_wr = egc_eval_cycles;
      @(negedge clk); r_a = egc_d1_reads;
      cpu_word_write(WIN_P0 + 15'h1C00, fw);
      r_b = egc_d1_reads;
      if (egc_eval_cycles != eval_wr)
        fail("EGC copy write spent a cycle in the read's evaluate state");
      if (r_b != r_a)
        fail("EGC copy write fetched a source it does not use");
      if (gv_byte(0, 2'd0, 15'h1C00) !== 8'hE2 || gv_byte(0, 2'd0, 15'h1C01) !== 8'hD4)
        fail("EGC copy write did not reach the destination");
      $display("NOTE egc: write unit - the full-mask copy write presents from S_WR and never enters the read's evaluate state");
    end

    begin
      integer wd0, wd1, k;
      egc_enable = 1'b0;
      gvram_access_page = 1'b1;
      for (k = 0; k < 256; k = k + 1)
        cpu_word_write(WIN_P0 + 15'h2000 + 40 * k, 16'h2000 + k[15:0]);
      gvram_access_page = 1'b0;
      gvram_flush;
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_ope(16'h3100);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      wd0 = backend_rd_words;
      for (k = 0; k < 256; k = k + 1) begin
        gvram_access_page = 1'b1;
        cpu_word_read(WIN_P0 + 15'h2000 + 40 * k, w);
        gvram_access_page = 1'b0;
      end
      wd1 = backend_rd_words - wd0;
      $display("NOTE egc: strided source walk of 256 units (40-column stride) -> %0d backend read words", wd1);
      if (wd1 > 1024)
        fail("a STRIDED source walk was answered with the wide fill: it must fall back to the unit's run");
    end

    // NP2kai egc_opeb memegc.c:1004-1035: the byte feed is gated by SHIFT_CPU.
    begin : byte_feed_gate
      reg [7:0] hb;
      egc_enable = 1'b0;
      gvram_access_page = 1'b0;
      cpu_byte_write(WIN_P0 + 15'h2000, 8'hAB);
      cpu_byte_write(WIN_P0 + 15'h2100, 8'h00);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h0000);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h0000);
      cpu_byte_read(WIN_P0 + 15'h2000, hb);
      if (hb !== 8'hAB)
        fail("byte feed gate: the setup read did not return the source byte");
      egc_set_ope(16'h1000);
      cpu_byte_write(WIN_P0 + 15'h2100, 8'h55);
      if (gv_byte(0, 2'd0, 15'h2100) !== 8'hAB)
        fail("byte feed gate: a byte WS_PATREG write with SHIFT_CPU clear stored the CPU byte, not the held shifter byte");
      $display("NOTE egc: byte feed gate - SHIFT_CPU clear leaves the held shifter byte 0x%02x",
               gv_byte(0, 2'd0, 15'h2100));
    end

    // NP2kai egc_opeb case 0x1000: the no-colour test is 00 or 11.
    begin : byte_color_mask
      egc_enable = 1'b0;
      gvram_access_page = 1'b0;
      cpu_byte_write(WIN_P0 + 15'h2200, 8'h00);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_mask(16'hFFFF);
      egc_set_fgbg(16'h60FF);
      egc_set_shift(16'h0000, 16'h0003);
      egc_set_ope(16'h1400);
      cpu_byte_write(WIN_P0 + 15'h2200, 8'hFF);
      if (gv_byte(0, 2'd0, 15'h2200) !== 8'hF0)
        fail("byte colour mask: a 0x6000 byte WS_PATREG write did not AND the shifter srcmask");
      $display("NOTE egc: byte colour mask - a 0x6000 byte write ANDs srcmask (0x%02x)",
               gv_byte(0, 2'd0, 15'h2200));
    end

    // NP2kai opefn reads egc_src after EGCOPE_SHIFTW produces into it.
    begin : rop_produce_src
      reg [15:0] stale;
      egc_enable = 1'b0;
      gvram_access_page = 1'b0;
      cpu_word_write(WIN_P0 + 15'h3000, 16'h00AB);
      cpu_word_write(WIN_P0 + 15'h3100, 16'h0000);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h0000);
      cpu_word_read(WIN_P0 + 15'h3000, stale);
      if (stale !== 16'h00AB)
        fail("rop produce src: the setup read did not return the source word");
      egc_set_ope(16'h0CF0);
      cpu_word_write(WIN_P0 + 15'h3100, 16'h5555);
      if (gv_byte(0, 2'd0, 15'h3100) !== 8'h55 ||
          gv_byte(0, 2'd0, 15'h3101) !== 8'h55)
        fail("rop produce src: the ROP took the stale sdata, not the produce output");
      $display("NOTE egc: rop produce src - ROP 0xF0 stores the produce output, not the stale sdata");
    end

    // NP2kai memegc.c shiftinput_byte + egcsftb_*0 write srcmask._b[ext].
    begin : srcmask_lane
      reg [7:0] ob;
      egc_enable = 1'b0;
      gvram_access_page = 1'b0;
      cpu_byte_write(WIN_P0 + 15'h4001, 8'h7E);
      cpu_word_write(WIN_P0 + 15'h4100, 16'h0000);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_fgbg(16'h00FF);
      egc_set_mask(16'hFFFF);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h0000);
      cpu_byte_read(WIN_P0 + 15'h4001, ob);
      if (ob !== 8'h7E)
        fail("srcmask lane: the setup odd-lane read returned the wrong byte");
      egc_set_ope(16'h08FF);
      cpu_word_write(WIN_P0 + 15'h4100, 16'h0000);
      if (gv_byte(0, 2'd0, 15'h4100) !== 8'hFF ||
          gv_byte(0, 2'd0, 15'h4101) !== 8'hFF)
        fail("srcmask lane: the odd-lane produce zeroed srcmask's low byte, masking a later word write");
      $display("NOTE egc: srcmask lane - an odd-lane byte produce keeps srcmask's low byte");
    end

    // NP2kai egc_opeb case 0x1000: a colour-quad byte write does not run the shifter.
    begin : color_quad_no_feed
      reg [7:0] hb2;
      egc_enable = 1'b0;
      gvram_access_page = 1'b0;
      cpu_byte_write(WIN_P0 + 15'h5000, 8'hAB);
      cpu_byte_write(WIN_P0 + 15'h5100, 8'h00);
      egc_enable = 1'b1;
      egc_set_access(16'hFFF0);
      egc_set_mask(16'hFFFF);
      egc_set_fgbg(16'h0000);
      egc_set_shift(16'h0000, 16'h000F);
      egc_set_ope(16'h0000);
      cpu_byte_read(WIN_P0 + 15'h5000, hb2);
      if (hb2 !== 8'hAB)
        fail("colour quad no-feed: the setup read did not return the source byte");
      egc_set_fgbg(16'h20FF);
      egc_set_ope(16'h1400);
      cpu_byte_write(WIN_P0 + 15'h5100, 8'h55);
      if (dut.u_egc.sdata[0][7:0] !== 8'hAB)
        fail("colour quad no-feed: a byte colour-quad write ran the shifter and clobbered the held egc_src");
      $display("NOTE egc: colour quad no-feed - a byte bgc/fgc write leaves the shifter alone");
    end

    // NP2kai opefn[] dispatch: mem/memegc.c:709-997.
    begin : rop_table
      reg [15:0] s_w [0:3];
      reg [15:0] d_w [0:3];
      reg [15:0] p_w [0:3];
      reg [15:0] fg_w [0:3];
      reg [15:0] bg_w [0:3];
      reg [15:0] q_w [0:3];
      reg [15:0] c_w;
      reg [15:0] fgbg_v, ope_v, pv, got, expv;
      reg [7:0]  rop_b;
      reg [1:0]  plb;
      reg        case_bad;
      reg [255:0] rop_bad_bits, pat_bad_bits, src_bad_bits;
      integer    rp, ps, pl, mism, cases_bad, bad_codes, pat_codes, src_codes, union_codes, kk, ext;
      integer    m_word, m_patw, m_patb, m_byte, m_src;

      s_w[0] = 16'hAA55; s_w[1] = 16'h0FF0; s_w[2] = 16'h1234; s_w[3] = 16'h5A5A;
      d_w[0] = 16'hCC33; d_w[1] = 16'h3333; d_w[2] = 16'hEDCB; d_w[3] = 16'hF0F0;
      p_w[0] = 16'hF00F; p_w[1] = 16'h5555; p_w[2] = 16'hA55A; p_w[3] = 16'h0F0F;
      // io/egc.c:12-27 maskword[value & 15].
      fg_w[0] = 16'hFFFF; fg_w[1] = 16'h0000; fg_w[2] = 16'h0000; fg_w[3] = 16'hFFFF;
      bg_w[0] = 16'h0000; bg_w[1] = 16'hFFFF; bg_w[2] = 16'hFFFF; bg_w[3] = 16'h0000;
      q_w[0] = 16'h55AA; q_w[1] = 16'hFFFF; q_w[2] = 16'h0000; q_w[3] = 16'h1234;
      c_w = 16'h3C69;

      egc_enable = 1'b1;
      gvram_access_page = 1'b0;
      egc_set_access(16'hFFF0);
      egc_set_mask(16'hFFFF);
      egc_set_fg(16'h0009);
      egc_set_bg(16'h0006);
      egc_enable = 1'b0;
      for (pl = 0; pl < 4; pl = pl + 1) begin
        plb = pl[1:0];
        cpu_word_write(win_addr(plb) + 15'h4000, s_w[pl]);
        cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
        cpu_word_write(win_addr(plb) + 15'h5000, p_w[pl]);
        cpu_word_write(win_addr(plb) + 15'h6000, q_w[pl]);
      end
      egc_enable = 1'b1;

      mism = 0; cases_bad = 0; rop_bad_bits = 256'd0;
      pat_bad_bits = 256'd0; src_bad_bits = 256'd0;
      m_word = 0; m_patw = 0; m_patb = 0; m_byte = 0; m_src = 0;
      for (ps = 0; ps < 4; ps = ps + 1) begin
        for (rp = 0; rp < 256; rp = rp + 1) begin
          rop_b = rp[7:0];
          case (ps)
            0: begin fgbg_v = 16'h0000; ope_v = 16'h0800 | {8'h00, rop_b}; end
            1: begin fgbg_v = 16'h0000; ope_v = 16'h0900 | {8'h00, rop_b}; end
            2: begin fgbg_v = 16'h4000; ope_v = 16'h0800 | {8'h00, rop_b}; end
            default: begin fgbg_v = 16'h2000; ope_v = 16'h0800 | {8'h00, rop_b}; end
          endcase

          egc_enable = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
          end
          egc_enable = 1'b1;

          egc_set_shift(16'h0000, 16'h00FF);
          egc_set_ope(16'h1100);
          for (integer k = 0; k < 4; k = k + 1) begin
            egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
            cpu_word_read(win_addr(2'd0) + 15'h5000, pv);
          end
          egc_set_fgbg(16'h0000);
          egc_set_fgbg(fgbg_v);
          egc_set_ope(ope_v);
          cpu_word_read(win_addr(2'd0) + 15'h4000, pv);
          cpu_word_write(win_addr(2'd0) + 15'h3000, 16'h0000);
          gvram_flush;

          case_bad = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            if (ps == 0)      pv = p_w[pl];
            else if (ps == 1) pv = s_w[pl];
            else if (ps == 2) pv = fg_w[pl];
            else              pv = bg_w[pl];
            got  = {gv_byte(0, plb, 15'h3001), gv_byte(0, plb, 15'h3000)};
            expv = {np2_rop(rop_b, s_w[pl][15:8], d_w[pl][15:8], pv[15:8]),
                    np2_rop(rop_b, s_w[pl][7:0],  d_w[pl][7:0],  pv[7:0])};
            if (got !== expv) begin
              case_bad = 1'b1;
              if (m_word < 24)
                $display("ROP MISMATCH patsrc=%0d rop=0x%02x plane=%0d S=%04x D=%04x P=%04x got=%04x want=%04x",
                         ps, rop_b, pl, s_w[pl], d_w[pl], pv, got, expv);
              mism = mism + 1; m_word = m_word + 1;
            end
          end
          if (case_bad) begin
            cases_bad = cases_bad + 1;
            rop_bad_bits[rp] = 1'b1;
          end
        end
      end

      // NP2kai mem/memegc.c egc_writeword:1301-1309, egc_writebyte:1148-1155: RL_MEMWRITE latches the pattern register from the destination before the ROP.
      for (rp = 0; rp < 256; rp = rp + 1) begin
        rop_b = rp[7:0];
        egc_enable = 1'b0;
        for (pl = 0; pl < 4; pl = pl + 1) begin
          plb = pl[1:0];
          cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
          cpu_word_write(win_addr(plb) + 15'h6000, q_w[pl]);
        end
        egc_enable = 1'b1;
        egc_set_shift(16'h0000, 16'h00FF);
        egc_set_ope(16'h1100);
        for (integer k = 0; k < 4; k = k + 1) begin
          egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
          cpu_word_read(win_addr(2'd0) + 15'h6000, pv);
        end
        egc_set_fgbg(16'h0000);
        egc_set_ope(16'h0800 | {8'h00, rop_b});
        cpu_word_read(win_addr(2'd0) + 15'h4000, pv);
        egc_set_ope(16'h0A00 | {8'h00, rop_b});
        cpu_word_write(win_addr(2'd0) + 15'h3000, 16'h0000);
        gvram_flush;
        case_bad = 1'b0;
        for (pl = 0; pl < 4; pl = pl + 1) begin
          plb = pl[1:0];
          got  = {gv_byte(0, plb, 15'h3001), gv_byte(0, plb, 15'h3000)};
          expv = {np2_rop(rop_b, s_w[pl][15:8], d_w[pl][15:8], d_w[pl][15:8]),
                  np2_rop(rop_b, s_w[pl][7:0],  d_w[pl][7:0],  d_w[pl][7:0])};
          if (got !== expv) begin
            case_bad = 1'b1;
            if (m_patw < 40)
              $display("ROP PATLATCH MISMATCH rop=0x%02x plane=%0d S=%04x D=%04x Q=%04x got=%04x want=%04x",
                       rop_b, pl, s_w[pl], d_w[pl], q_w[pl], got, expv);
            mism = mism + 1; m_patw = m_patw + 1;
          end
        end
        if (case_bad) begin
          cases_bad = cases_bad + 1;
          pat_bad_bits[rp] = 1'b1;
        end
      end

      for (rp = 0; rp < 256; rp = rp + 1) begin
        rop_b = rp[7:0];
        for (ext = 0; ext < 2; ext = ext + 1) begin
          egc_enable = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
            cpu_word_write(win_addr(plb) + 15'h6000, q_w[pl]);
          end
          egc_enable = 1'b1;
          egc_set_shift(16'h0000, 16'h00FF);
          egc_set_ope(16'h1100);
          for (integer k = 0; k < 4; k = k + 1) begin
            egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
            cpu_word_read(win_addr(2'd0) + 15'h6000, pv);
          end
          egc_set_fgbg(16'h0000);
          egc_set_ope(16'h0800 | {8'h00, rop_b});
          cpu_word_read(win_addr(2'd0) + 15'h4000, pv);
          egc_set_ope(16'h0A00 | {8'h00, rop_b});
          cpu_byte_write(win_addr(2'd0) + 15'h3000 + ext[14:0], 8'h00);
          gvram_flush;
          case_bad = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            got  = {8'd0, gv_byte(0, plb, 15'h3000 + ext[14:0])};
            expv = np2_rop(rop_b, s_w[pl][8*ext +: 8], d_w[pl][8*ext +: 8], d_w[pl][8*ext +: 8]);
            if (got[7:0] !== expv[7:0]) begin
              case_bad = 1'b1;
              if (m_patb < 6)
                $display("ROP PATLATCH BYTE MISMATCH rop=0x%02x lane=%0d plane=%0d S=%02x D=%02x Q=%02x got=%02x want=%02x",
                         rop_b, ext, pl, s_w[pl][8*ext +: 8], d_w[pl][8*ext +: 8],
                         q_w[pl][8*ext +: 8], got[7:0], expv[7:0]);
              mism = mism + 1; m_patb = m_patb + 1;
            end
          end
          if (case_bad) begin
            cases_bad = cases_bad + 1;
            pat_bad_bits[rp] = 1'b1;
          end
        end
      end

      // NP2kai mem/memegc.c egc_opew:1046-1057 runs EGCOPE_SHIFTW before opefn.
      for (rp = 0; rp < 256; rp = rp + 1) begin
        rop_b = rp[7:0];
        egc_enable = 1'b0;
        for (pl = 0; pl < 4; pl = pl + 1) begin
          plb = pl[1:0];
          cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
        end
        egc_enable = 1'b1;
        egc_set_shift(16'h0000, 16'h00FF);
        egc_set_ope(16'h1100);
        for (integer k = 0; k < 4; k = k + 1) begin
          egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
          cpu_word_read(win_addr(2'd0) + 15'h5000, pv);
        end
        egc_set_fgbg(16'h0000);
        egc_set_ope(16'h0800 | {8'h00, rop_b});
        cpu_word_read(win_addr(2'd0) + 15'h4000, pv);
        egc_set_ope(16'h0C00 | {8'h00, rop_b});
        cpu_word_write(win_addr(2'd0) + 15'h3000, c_w);
        gvram_flush;
        case_bad = 1'b0;
        for (pl = 0; pl < 4; pl = pl + 1) begin
          plb = pl[1:0];
          got  = {gv_byte(0, plb, 15'h3001), gv_byte(0, plb, 15'h3000)};
          expv = {np2_rop(rop_b, c_w[15:8], d_w[pl][15:8], p_w[pl][15:8]),
                  np2_rop(rop_b, c_w[7:0],  d_w[pl][7:0],  p_w[pl][7:0])};
          if (got !== expv) begin
            case_bad = 1'b1;
            if (m_src < 40)
              $display("ROP SHIFT_CPU MISMATCH rop=0x%02x plane=%0d C=%04x D=%04x P=%04x got=%04x want=%04x",
                       rop_b, pl, c_w, d_w[pl], p_w[pl], got, expv);
            mism = mism + 1; m_src = m_src + 1;
          end
        end
        if (case_bad) begin
          cases_bad = cases_bad + 1;
          src_bad_bits[rp] = 1'b1;
        end
      end

      for (rp = 0; rp < 256; rp = rp + 1) begin
        rop_b = rp[7:0];
        for (ext = 0; ext < 2; ext = ext + 1) begin
          egc_enable = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            cpu_word_write(win_addr(plb) + 15'h3000, d_w[pl]);
          end
          egc_enable = 1'b1;
          egc_set_shift(16'h0000, 16'h00FF);
          egc_set_ope(16'h1100);
          for (integer k = 0; k < 4; k = k + 1) begin
            egc_set_fgbg({6'h00, k[1:0], 6'h00, k[1:0]});
            cpu_word_read(win_addr(2'd0) + 15'h5000, pv);
          end
          egc_set_fgbg(16'h0000);
          egc_set_ope(16'h0800 | {8'h00, rop_b});
          cpu_word_read(win_addr(2'd0) + 15'h4000, pv);
          cpu_byte_write(win_addr(2'd0) + 15'h3000 + ext[14:0], 8'h00);
          gvram_flush;
          case_bad = 1'b0;
          for (pl = 0; pl < 4; pl = pl + 1) begin
            plb = pl[1:0];
            expv = np2_rop(rop_b, s_w[pl][8*ext +: 8], d_w[pl][8*ext +: 8], p_w[pl][8*ext +: 8]);
            got  = {8'd0, gv_byte(0, plb, 15'h3000 + ext[14:0])};
            if (got[7:0] !== expv[7:0]) begin
              case_bad = 1'b1;
              if (m_byte < 24)
                $display("ROP BYTE MISMATCH rop=0x%02x lane=%0d plane=%0d S=%02x D=%02x P=%02x got=%02x want=%02x",
                         rop_b, ext, pl, s_w[pl][8*ext +: 8], d_w[pl][8*ext +: 8],
                         p_w[pl][8*ext +: 8], got[7:0], expv[7:0]);
              mism = mism + 1; m_byte = m_byte + 1;
            end
            if (gv_byte(0, plb, 15'h3000 + (ext ^ 1)) !== d_w[pl][8*(ext ^ 1) +: 8]) begin
              case_bad = 1'b1;
              if (m_byte < 24)
                $display("ROP BYTE CLOBBER rop=0x%02x lane=%0d plane=%0d other byte changed",
                         rop_b, ext, pl);
              mism = mism + 1; m_byte = m_byte + 1;
            end
          end
          if (case_bad) begin
            cases_bad = cases_bad + 1;
            rop_bad_bits[rp] = 1'b1;
          end
        end
      end

      bad_codes = 0;
      for (kk = 0; kk < 256; kk = kk + 1) bad_codes = bad_codes + rop_bad_bits[kk];
      pat_codes = 0; src_codes = 0; union_codes = 0;
      for (kk = 0; kk < 256; kk = kk + 1) begin
        pat_codes = pat_codes + pat_bad_bits[kk];
        src_codes = src_codes + src_bad_bits[kk];
        if (rop_bad_bits[kk] || pat_bad_bits[kk] || src_bad_bits[kk]) union_codes = union_codes + 1;
      end
      $display("NOTE egc: ROP table - table=%0d shift-cpu=%0d pattern-latch-word=%0d pattern-latch-byte=%0d byte=%0d",
               m_word + m_byte, m_src, m_patw, m_patb, m_byte);
      $display("NOTE egc: ROP table - codes deviating: table=%0d shift-cpu=%0d pattern-latch=%0d (union %0d of 256)",
               bad_codes, src_codes, pat_codes, union_codes);
      if (m_word != 0 || m_byte != 0)
        fail("the EGC ROP datapath deviates from NP2kai's opefn[] table");
      if (m_patw != 0 || m_patb != 0)
        fail("the EGC RL_MEMWRITE pattern latch deviates from NP2kai");
      if (m_src != 0)
        fail("the EGC SHIFT_CPU source deviates from NP2kai");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_EGC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_EGC: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_EGC: TIMEOUT");
  end

endmodule
