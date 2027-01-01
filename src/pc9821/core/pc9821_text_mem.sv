// Text VRAM and the memory switches at 0xA3FE2 + i*4 (NP2kai bios/biosmem.h). Odd attribute bytes read 0xFF and store
// nothing (docs/probes/VRAM2.TXT `A200wrote= 00 FF 55 AA`, MEMSW.TXT TRAM TAIL).
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-low synchronous reset rst_n. Deasserting
//    rst_n starts a 2-cycle post-reset seeding window (msw_seed_en=1) during which
//    the internal MSW5 (boot-device) and MSW3 (base-memory) seed writes take priority
//    on Port A: any concurrent cpu_we during those 2 cycles is ignored/dropped and
//    cpu_dout reflects the seeded cell rather than cpu_addr.
// 2. Handshake:
//    - CPU Port A (cpu_addr, cpu_din, cpu_we -> cpu_dout): synchronous byte R/W.
//    - Video Port B (pixel_ce, vid_addr -> vid_q): clock-enabled synchronous read-only.
//    - Config inputs: mode1_bit6 (active-high write enable for memory-switch cells),
//      boot_order_sel[2:0] (sampled on !rst_n to seed MSW5 boot-device high nibble).
// 3. Latency & mode asymmetry:
//    - 1-cycle synchronous read latency on both Port A (cpu_addr -> cpu_dout) and
//      Port B (vid_addr -> vid_q, gated by pixel_ce).
//    - Odd attribute bytes (cpu_addr[13] && cpu_addr[0]) drop CPU writes and return
//      8'hFF on cpu_dout.
// 4. Packing & valid ranges:
//    - cpu_addr[13:0]: 16 KiB byte offset (0x0000..0x1FFF chars -> cells 0..8191;
//      0x2000..0x3FFF even attributes compressed -> cells 8192..12287).
//    - vid_addr[13:0]: compressed 12 KiB cell index 0..12287 (VID_ADDR_MAX=14'd12287;
//      vid_addr >= 14'd12288 traps via sim-only $fatal when rst_n=1).
//    - mode1_bit6: 1=allow writes to 0xA3FE2+4*i (cpu_addr[13:2]>=12'hFF8 && [1:0]==2),
//      0=write-protect them.
//    - boot_order_sel[2:0]: 0->0, 1->2, 2->4, 3->6, 4->10, 5->11, 6->12, 7->0 (MSW5[7:4]).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_text_mem (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [13:0] cpu_addr,
    input  wire  [7:0] cpu_din,
    input  wire        cpu_we,
    output wire  [7:0] cpu_dout,

    input  wire        pixel_ce,
    input  wire [13:0] vid_addr,
    output wire  [7:0] vid_q,

    input  wire        mode1_bit6,
    input  wire  [2:0] boot_order_sel
);

  // Writes are gated by MODE FF1 bit 6 (BANK4@0x1D1B).
  wire tram_msw_cell   = (cpu_addr[1:0] == 2'b10) &&
                         (cpu_addr[13:2] >= 12'hFF8);
  wire attr_odd   = cpu_addr[13] && cpu_addr[0];
  wire cpu_we_ok  = cpu_we && !attr_odd && !(tram_msw_cell && !mode1_bit6);
  wire [13:0] cpu_cell = cpu_addr[13] ? {2'b10, cpu_addr[12:1]} : cpu_addr;

  // The firmware reads 0xA3FF2 at BANK7@0x5991 and BANK7@0x7F80, 0xA3FEA[2:0] at BANK4@0x5C3C. It initialises the
  // switches at BANK4@0x5B9A-0x5BD7 and puts the FPU marker there at BANK4@0x1D15-0x1D21.
  localparam [13:0] MSW_FDD_ADDR    = 14'h2FF9;
  localparam [13:0] MSW_BASEM_ADDR  = 14'h2FF5;
  localparam  [7:0] MSW_FDD_INIT    = 8'h01;
  localparam  [7:0] MSW_BASEM_INIT  = 8'h0C;
  localparam  [2:0] MSW_BASEM_CODE  = 3'd4;

  // The boot device, 0xA3FF2's high nibble: NP2kai bios/bios1b.c:913 `switch (mem[MEMB_MSW5] & 0xf0)`; the ITF
  // compares it at BANK7@0x5999-0x59A0, SETUP's list is BANK3@0x4A21-0x4A43. Base memory is (code + 1) * 128 KB
  // (NP2kai generic/np2info.c:115 `memsize = (memsize + 1) * 128`).
  reg [3:0] msw_fdd_nib;
  always @* begin
    case (boot_order_sel)
      3'd0:    msw_fdd_nib = 4'd0;
      3'd1:    msw_fdd_nib = 4'd2;
      3'd2:    msw_fdd_nib = 4'd4;
      3'd3:    msw_fdd_nib = 4'd6;
      3'd4:    msw_fdd_nib = 4'd10;
      3'd5:    msw_fdd_nib = 4'd11;
      3'd6:    msw_fdd_nib = 4'd12;
      3'd7:    msw_fdd_nib = 4'd0;
      default: msw_fdd_nib = 4'd0;
    endcase
  end

  /* verilator lint_off PROCASSINIT */
  reg [3:0] msw_fdd_eff  = 4'h0;
  reg       msw_seed_en  = 1'b0;
  reg       msw_seed_sel = 1'b0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk) begin
    if (!rst_n) begin
      msw_fdd_eff  <= msw_fdd_nib;
      msw_seed_en  <= 1'b1;
      msw_seed_sel <= 1'b0;
    end else if (msw_seed_en) begin
      if (msw_seed_sel) msw_seed_en <= 1'b0;
      msw_seed_sel <= ~msw_seed_sel;
    end
  end

  wire [7:0] msw_fdd_byte  = (MSW_FDD_INIT   & 8'h0F) | {msw_fdd_eff, 4'h0};
  wire [7:0] msw_base_byte = (MSW_BASEM_INIT & 8'hF8) | {5'b0, MSW_BASEM_CODE};
  wire [13:0] tram_a_addr = msw_seed_en ? (msw_seed_sel ? MSW_BASEM_ADDR : MSW_FDD_ADDR)
                                        : cpu_cell;
  wire  [7:0] tram_a_data = msw_seed_en ? (msw_seed_sel ? msw_base_byte : msw_fdd_byte)
                                        : cpu_din;
  wire        tram_a_we   = msw_seed_en ? 1'b1 : cpu_we_ok;
  wire  [7:0] tram_q_a;
  /* verilator lint_off PROCASSINIT */
  reg         attr_odd_q = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) attr_odd_q <= attr_odd;
  assign cpu_dout = attr_odd_q ? 8'hFF : tram_q_a;

  pc9821_dpram #(
      .AW(14),
      .DW(8),
      .DEPTH(12288),
      .INIT_EN(1'b1),
      // The Xe10's switches, 48 05 0C 00 01 00 00 81 (docs/probes/MEMSW.TXT).
      .INIT_BYTES(256'h81e1_00e1_00e1_01e1_00e1_0ce1_05e1_4800),
      .INIT_LEN(16),
      .INIT_OFFSET(14'h2FF0)
  ) u_tram (
      .clock_a(clk),
      .address_a(tram_a_addr),
      .data_a(tram_a_data),
      .wren_a(tram_a_we),
      .q_a(tram_q_a),
      .clock_b(clk),
      .en_b(pixel_ce),
      .address_b(vid_addr),
      .data_b(8'h00),
      .wren_b(1'b0),
      .q_b(vid_q)
  );

  localparam [13:0] VID_ADDR_MAX = 14'd12287; // compressed 12 KiB (DEPTH = 12288)
  // synthesis translate_off
  always @(posedge clk) begin
    if (rst_n && (vid_addr > VID_ADDR_MAX))
      $fatal(1, "pc9821_text_mem: vid_addr %0d outside 0..%0d (DEPTH=12288)", vid_addr, VID_ADDR_MAX);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
