// PC-9821 text VRAM (TRAM) and the hardware memory switches (NP2kai bios/biosmem.h MEMB_MSW1..8 at 0xA3FE2 + i*4).
// Odd attribute bytes read 0xFF and store nothing: docs/probes/VRAM2.TXT `A200wrote= 00 FF 55 AA` reads back
// 00 FF 55 FF; docs/probes/MEMSW.TXT TRAM TAIL.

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
    input  wire  [2:0] cfg_fdd_mode
);

  // Switch values are the real Xe10's (docs/probes/MEMSW.TXT). Writes are gated by MODE FF1 bit 6 (BANK4@0x1D1B);
  // memory switch 3 bit 6 picks the BIOS console colour (BIOS.ROM@0x226F-0x2287).
  wire tram_msw_cell   = (cpu_addr[1:0] == 2'b10) &&
                         (cpu_addr[13:2] >= 12'hFF8);
  wire attr_odd   = cpu_addr[13] && cpu_addr[0];
  wire cpu_we_ok  = cpu_we && !attr_odd && !(tram_msw_cell && !mode1_bit6);
  wire [13:0] cpu_cell = cpu_addr[13] ? {2'b10, cpu_addr[12:1]} : cpu_addr;

  // Firmware reads 0xA3FF2 at BANK7@0x5991 and BANK7@0x7F80, 0xA3FEA[2:0] at BANK4@0x5C3C (NP2kai generic/np2info.c:113-120).
  // Memory-switch init BANK4@0x5B9A-0x5BD7 (MSW1..7 = 48 05 04 00 01 &C0 00), FPU marker BANK4@0x1D15-0x1D21,
  // BANK0@0x1208 `and byte [es:0x3ff2],0x0F`.
  localparam [13:0] MSW_FDD_ADDR    = 14'h2FF9;
  localparam [13:0] MSW_BASEM_ADDR  = 14'h2FF5;
  localparam  [7:0] MSW_FDD_INIT    = 8'h01;
  localparam  [7:0] MSW_BASEM_INIT  = 8'h0C;
  localparam  [2:0] MSW_BASEM_CODE  = 3'd4;

  // 0xA3FF2 high nibble: NP2kai bios/bios.c:256 (FDD class), bios1b.c:913-948 (boot device; 0x60/0xa0/0xb0/0xc0 at :933/936/940/944).
  // ITF compares at BANK7@0x5999/0x599B/0x59A0; SETUP list BANK3@0x4A21-0x4A43; bootstrap BANK7@0x7F7B-0x7FBA
  // (FDD boot BIOS.ROM@0xF700C-0xF7046, IDE ROM boot entry BANK3@0x07E5-0x0841).
  // Base memory is (code+1)*128 KB (NP2kai generic/np2info.c:113-120); the Xe10 SETUP has no item for it.
  reg [3:0] msw_fdd_nib;
  always @* begin
    case (cfg_fdd_mode)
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
      msw_seed_sel <= ~msw_seed_sel;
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
  pc9821_dpram #(
      .AW(14),
      .DW(8),
      .DEPTH(12288),
      .INIT_EN(1'b1),
      // Tail 0xA3FE0-0xA3FFF as the real Xe10 reported it: docs/probes/MEMSW.TXT (switches 48 05 0C 00 01 00 00 81).
      .INIT_BYTES(256'h81e1_00e1_00e1_01e1_00e1_0ce1_05e1_4800),
      .INIT_LEN(16),
      .INIT_OFFSET(14'h2FF0)
  ) u_tram (
      .clock_a(clk),
      .address_a(tram_a_addr),
      .data_a(tram_a_data),
      .wren_a(tram_a_we),
      .q_a(cpu_dout),
      .clock_b(clk),
      .en_b(pixel_ce),
      .address_b(vid_addr),
      .data_b(8'h00),
      .wren_b(1'b0),
      .q_b(vid_q)
  );

endmodule

`default_nettype wire
