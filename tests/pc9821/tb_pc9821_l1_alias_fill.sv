`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The z486 L1s hold no line for the platform's unmapped addresses and high alias windows: the tags carry phys[26:0] only, so X and X + k*0x0800_0000 share tag+set and one cached line served both encodings - a cached open-bus fill at 0x0800_1000 poisoned (or was poisoned by) the RAM line at 0x0000_1000, and the I-cache's fw_high/peg_high windows at 0xFFFF8000/0xFFF00000 shared lines with 0x07FF8000/0x07F00000. The fix keeps open-bus and the high alias windows OUT of the fill path (ram_cache_top = the end of guest RAM; D served direct, I by a pass-through line fill that installs nothing), so every cached encoding has a unique [26:0] key - the property widened 32-bit tags provide, without growing the tag arrays. FAIL-FIRST: the RAM read-back after an open-bus fill, the twin's read after a cached store, and both directions of the fw_high/peg_high pairs fail on the pre-fix behaviour.

`default_nettype none

`include "z486_pc98_preset.svh"

module l1_alias_backend (
    input  wire        clk,
    input  wire        reset,
    input  wire        valid,
    output reg         ready,
    input  wire        write,
    input  wire [31:2] addr,
    input  wire [31:0] din,
    input  wire  [3:0] be,
    input  wire  [7:0] burstcount,
    output reg  [31:0] dout,
    output reg         resp_valid
);
  reg [31:0] ram [0:16383];

  function automatic [31:0] back_word(input [31:0] a);
    begin
      if (a < 32'h0100_0000)          back_word = ram[a[15:2]];
      else if (a >= 32'hFFFF_8000)    back_word = 32'h5A5A_0000 | a[15:0];
      else if (a >= 32'hFFF0_0000)    back_word = 32'hE6A0_0000 | a[15:0];
      else                            back_word = 32'hFFFF_FFFF;
    end
  endfunction

  reg        a_write;
  reg  [7:0] a_left;
  reg [31:0] a_walk;
  reg  [1:0] a_delay;
  reg        busy;

  always @(posedge clk) begin
    if (reset) begin
      ready <= 1'b0; resp_valid <= 1'b0; dout <= 32'd0;
      a_write <= 1'b0; a_left <= 8'd0; a_walk <= 32'd0;
      a_delay <= 2'd0; busy <= 1'b0;
    end else begin
      ready <= 1'b0;
      resp_valid <= 1'b0;
      if (!busy) begin
        if (valid) begin
          ready <= 1'b1;
          busy <= 1'b1;
          a_write <= write;
          a_walk <= {addr, 2'b00};
          a_left <= (burstcount == 8'd0) ? 8'd1 : burstcount;
          a_delay <= 2'd2;
          if (write && ({addr, 2'b00} < 32'h0100_0000)) begin
            if (be[0]) ram[addr[15:2]][7:0]   <= din[7:0];
            if (be[1]) ram[addr[15:2]][15:8]  <= din[15:8];
            if (be[2]) ram[addr[15:2]][23:16] <= din[23:16];
            if (be[3]) ram[addr[15:2]][31:24] <= din[31:24];
          end
        end
      end else if (a_delay != 2'd0) begin
        a_delay <= a_delay - 2'd1;
      end else if (a_write) begin
        busy <= 1'b0;
      end else begin
        dout <= back_word(a_walk);
        resp_valid <= 1'b1;
        a_walk <= a_walk + 32'd4;
        a_left <= a_left - 8'd1;
        if (a_left == 8'd1) busy <= 1'b0;
      end
    end
  end
endmodule

module tb_pc9821_l1_alias_fill;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  // ==== DUT ====
  reg  [31:0] cpu_addr = 32'h0;
  reg  [31:0] cpu_wdata = 32'h0;
  reg   [3:0] cpu_be = 4'hF;
  reg         cpu_write = 1'b0;
  reg         cpu_valid = 1'b0;
  reg         a20_enable = 1'b1;
  wire        req_accepted, req_complete, read_complete;
  wire [31:0] dcache_rdata;

  reg  [31:0] if_addr = 32'h0;
  reg         if_valid = 1'b0;
  wire        if_accepted, if_complete;
  wire [127:0] if_line;

  wire [31:2] m_addr;
  wire  [3:0] m_be;
  wire  [7:0] m_burst;
  wire [31:0] m_dout;
  wire [31:0] m_din;
  wire        m_valid, m_write, m_io, m_inta, m_ready, m_resp_valid;
  wire        m_line_read, m_line_resp_valid;

  memory #(
      .PROTECT_UMA_ROM(0),
      .DCACHE_SET_BITS(6),
      .ICACHE_SET_BITS(6),
      .ENABLE_X87(1'b0),
      .ENABLE_DEVICE_MMIO(1'b1), .DEVICE_MMIO_MASK(32'hFE00_0000),
      `Z486_PC98_MAP_PARAMS,
      .RAM_BOUND_ENABLE(1'b1)
  ) dut (
      .clk(clk), .reset_n(~reset), .a20_enable(a20_enable),
      .device_mmio_enable(1'b1), .device_mmio_base(32'h0200_0000),
      .ram_cache_top(32'h0100_0000), .win0_unmapped(1'b0),
      .dcache_req_valid(cpu_valid),
      .dcache_req_phys_addr_raw(cpu_addr),
      .dcache_req_preread_offset(cpu_addr[11:0]),
      .dcache_req_preread_priority(cpu_valid),
      .dcache_req_write(cpu_write),
      .dcache_req_be(cpu_be),
      .dcache_req_wdata(cpu_wdata),
      .dcache_direct_wdata(cpu_wdata),
      .dcache_req_is_io(1'b0),
      .dcache_req_is_inta(1'b0),
      .dcache_req_is_x87(1'b0),
      .dcache_req_is_vga_mem(1'b0),
      .dcache_req_accepted(req_accepted),
      .dcache_req_complete(req_complete),
      .dcache_read_complete(read_complete),
      .dcache_rdata(dcache_rdata),
      .fast_store_valid(1'b0), .fast_store_phys_addr_raw(32'h0),
      .fast_store_be(4'h0), .fast_store_wdata(32'h0), .fast_store_accepted(),
      .dcache_vipt_probe_valid(1'b0), .dcache_vipt_probe_offset(12'h0),
      .dcache_vipt_probe_ready(), .dcache_vipt_probe_accepted(),
      .dcache_vipt_probe_direct_accepted(),
      .dcache_vipt_resolve_valid(1'b0), .dcache_vipt_resolve_phys_addr_raw(32'h0), .dcache_vipt_resolve_tlb_phys_raw(32'h0), .dcache_vipt_resolve_alt_phys_raw(32'h0), .dcache_vipt_resolve_use_tlb(1'b0),
      .dcache_vipt_resolve_hit(), .dcache_vipt_resolve_data(),
      .x87_req_selected(), .x87_req_accepted(1'b0), .x87_req_complete(1'b0),
      .x87_read_complete(1'b0), .x87_rdata(32'h0),
      .icache_req_valid(if_valid), .icache_req_phys_addr_raw(if_addr),
      .icache_req_accepted(if_accepted), .icache_req_complete(if_complete),
      .icache_rdata(if_line),
      .snoop_addr(32'h0), .snoop_valid(1'b0),
      .addr(m_addr), .be(m_be), .burstcount(m_burst), .line_read(m_line_read),
      .din(m_din), .line_din(128'd0), .dout(m_dout),
      .valid(m_valid), .ready(m_ready), .write(m_write), .io(m_io),
      .resp_valid(m_resp_valid), .line_resp_valid(m_line_resp_valid),
      .inta(m_inta)
  );

  l1_alias_backend backend (
      .clk(clk), .reset(reset),
      .valid(m_valid), .ready(m_ready), .write(m_write),
      .addr(m_addr), .din(m_dout), .be(m_be), .burstcount(m_burst),
      .dout(m_din), .resp_valid(m_resp_valid)
  );

  integer errors = 0;
  reg [31:0] rd;
  reg [127:0] ln;

  // ==== CHECKS ====
  task automatic chk(input [31:0] got, input [31:0] want, input [8*120-1:0] tag);
    begin
      if (got !== want) begin
        $display("FAIL %0s: got %08x, want %08x", tag, got, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic req(input [31:0] a, input wr, input [31:0] wd, output [31:0] rdata);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = a; cpu_wdata = wd; cpu_be = 4'hF; cpu_write = wr;
      cpu_valid = 1'b1;
      g = 0;
      while (!req_accepted && g < 20000) begin @(negedge clk); g = g + 1; end
      if (!req_accepted) $fatal(1, "TB_PC9821_L1_ALIAS_FILL: no accept for %08x", a);
      rdata = 32'h0;
      if (!wr) begin
        g = 0;
        while (!read_complete && g < 20000) begin @(negedge clk); g = g + 1; end
        if (!read_complete) $fatal(1, "TB_PC9821_L1_ALIAS_FILL: no response for %08x", a);
        rdata = dcache_rdata;
      end
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      repeat (4) @(posedge clk);
    end
  endtask

  task automatic fetch(input [31:0] a, output [127:0] line);
    integer g;
    begin
      @(negedge clk);
      if_addr = a; if_valid = 1'b1;
      g = 0;
      while (!if_accepted && g < 20000) begin @(negedge clk); g = g + 1; end
      if (!if_accepted) $fatal(1, "TB_PC9821_L1_ALIAS_FILL: no fetch accept for %08x", a);
      @(negedge clk);
      if_valid = 1'b0;
      g = 0;
      while (!if_complete && g < 20000) begin @(negedge clk); g = g + 1; end
      if (!if_complete) $fatal(1, "TB_PC9821_L1_ALIAS_FILL: no fetch response for %08x", a);
      line = if_line;
      repeat (4) @(posedge clk);
    end
  endtask

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_L1_ALIAS_FILL: TIMEOUT");
  end

  initial begin
    repeat (5) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2) @(posedge clk);

    req(32'h0000_1000, 1'b1, 32'hAAAA_5555, rd);
    req(32'h0000_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hAAAA_5555, "D: RAM read-back at 0x00001000");
    req(32'h0800_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hFFFF_FFFF, "D: open-bus twin at 0x08001000 reads FF");
    req(32'h0000_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hAAAA_5555, "D: RAM at 0x00001000 after the open-bus fill (A1)");

    req(32'h1000_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hFFFF_FFFF, "D: open-bus twin at 0x10001000 reads FF");
    req(32'h0000_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hAAAA_5555, "D: RAM at 0x00001000 after the k=2 fill (A1)");

    req(32'h1000_2000, 1'b0, 32'h0, rd);
    chk(rd, 32'hFFFF_FFFF, "D: open-bus at 0x10002000 reads FF");
    req(32'h0000_2000, 1'b1, 32'h5566_7788, rd);
    req(32'h0000_2000, 1'b0, 32'h0, rd);
    chk(rd, 32'h5566_7788, "D: RAM read-back at 0x00002000");
    req(32'h1000_2000, 1'b0, 32'h0, rd);
    chk(rd, 32'hFFFF_FFFF, "D: open-bus twin at 0x10002000 after the RAM store (A1)");

    req(32'h0000_3000, 1'b1, 32'h7777_0000, rd);
    req(32'h0800_3000, 1'b0, 32'h0, rd);
    chk(rd, 32'hFFFF_FFFF, "D: open-bus at 0x08003000 reads FF");
    req(32'h0800_3000, 1'b1, 32'h9999_8888, rd);
    req(32'h0000_3000, 1'b0, 32'h0, rd);
    chk(rd, 32'h7777_0000, "D: RAM twin at 0x00003000 after the open-bus store (A1)");

    fetch(32'h07FF_8000, ln);
    chk(ln[31:0], 32'hFFFF_FFFF, "I: open-bus twin at 0x07FF8000 reads FF");
    fetch(32'hFFFF_8000, ln);
    chk(ln[31:0], 32'h5A5A_8000, "I: fw_high fetch at 0xFFFF8000 after the twin fill (F6)");
    chk(ln[63:32], 32'h5A5A_8004, "I: fw_high fetch word 1 (F6)");

    fetch(32'hFFFF_8020, ln);
    chk(ln[31:0], 32'h5A5A_8020, "I: fw_high fetch at 0xFFFF8020");
    fetch(32'h07FF_8020, ln);
    chk(ln[31:0], 32'hFFFF_FFFF, "I: twin at 0x07FF8020 after the fw_high fill (F6)");

    fetch(32'h07F0_0010, ln);
    chk(ln[31:0], 32'hFFFF_FFFF, "I: open-bus twin at 0x07F00010 reads FF");
    fetch(32'hFFF0_0010, ln);
    chk(ln[31:0], 32'hE6A0_0010, "I: peg_high fetch at 0xFFF00010 after the twin fill (F6)");

    fetch(32'h0000_5000, ln);
    chk(ln[31:0], 32'h0000_0000, "I: RAM fetch at 0x00005000 reads its own line");
    req(32'h0000_1000, 1'b0, 32'h0, rd);
    chk(rd, 32'hAAAA_5555, "D: RAM still holds 0x00001000 at the end");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_L1_ALIAS_FILL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_L1_ALIAS_FILL: FAIL (%0d errors)", errors);
  end
endmodule

`default_nettype wire
