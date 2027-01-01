// ITF configuration record, DIP-switch port mirror restore FSM, and 20-byte write-through
// configuration overlay sharing `pc9821_cg`'s user-CG RAM (`u_cg_ram`, zero extra M10Ks).
//
// Port-group contract:
// 1. Clock / Reset / Parameters:
//    - Single clock `clk_sys`, active-low synchronous reset `rst_n_sys`. No parameters.
//    - `cg_rec_busy` and `cg_rec_idx` intentionally run across `!rst_n_sys` so a restore pulsed
//      inside the reset window finishes writing the 40-byte record before CPU reset release.
//      `cfg_seed_hit_q`, `cfg_seed_read_q`, and `cfg_wt_hit_q` are unreset 1-cycle pipeline
//      registers; together with `cg_rec_busy`, `cg_rec_idx`, and `cfg_wt_written`, all carry
//      explicit power-up initializers (`0`) on internal registers.
//    - `cfg_ram_mib_eff` (power-up `16`) latches `cfg_ram_mib` while `!rst_n_sys` and holds it
//      across the run.
// 2. Handshake (`cg_record_restore`, `restore_can_step`, `cfg_seed_reload`, `wr_en` ->
//    `rec_busy`, `rec_step`, `rec_addr`, `rec_data`):
//    - `cg_record_restore`: 1-`clk_sys` pulse that starts (or restarts) a 40-byte restore sequence
//      (`0x810..0x81D` SETUP record, `0x040..0x04B` DIP mirror bank B, `0x050..0x05B` DIP mirror
//      bank A, `0x400..0x401` ITF table length). Must NOT be held high: holding it resets
//      `cg_rec_idx <= 0` every cycle and prevents progress.
//    - `restore_can_step`: active-high level gating restore progression; yields cleanly when `0`.
//    - `rec_busy`: active-high registered level (`1` while restore is active).
//    - `rec_step`: combinational 1-cycle write strobe (`rec_busy && restore_can_step`) qualifying
//      `rec_addr` and `rec_data` (advances one byte per cycle while asserted).
//    - `wr_en`: 1-`clk_sys` write strobe (when `cfg_seed_en == 1` and `wr_addr` hits one of the
//      20 overlay cells, clears that cell's overlay bit).
//    - `cfg_seed_reload`: active-high level clearing all 20 write-through bits while high
//      (re-enables the full overlay; typically pulsed for 1 cycle). `cfg_seed_en`, `setup_cfg`,
//      and `cfg_ram_mib` are levels.
//    - `setup_cfg[23:0]` supplies `{port_861e[7:0], port_871e[7:0], port_31[7:0]}`; cell `0x51`
//      recomputes bit 4 as odd parity (BANK4@0x4839-0x4849) and row 10 (`0x81A`) recomputes the
//      8-bit checksum so rows 1..10 sum to 0 with marker `0xAA55` at rows 8..9 (BANK4@0xFC677).
// 3. Latency & Write-Through Overlay (`rd_addr`, `wr_addr`, `wr_en`, `ram_rd_data` ->
//    `ovl_rd_data`):
//    - 20 cells (`0x0497`, `0x1CA7`, `0x1C67`, `0x1C6D..0x1C6F`, `0x810..0x81D`) are overlaid on
//      `ram_rd_data` with exact 1-`clk_sys` registered latency matching `u_cg_ram`'s read port
//      when `cfg_seed_en == 1` and the cell has not been guest-written since `!rst_n_sys` or
//      `cfg_seed_reload`.
//    - A guest write (`wr_en && cfg_seed_en`) to one of the 20 cells clears its overlay bit so
//      subsequent reads echo the guest byte from `ram_rd_data` until `!rst_n_sys || cfg_seed_reload`.
// 4. Packing, Preconditions & Shared Constants:
//    - `cfg_ram_mib` (and latched `cfg_ram_mib_eff`) must be >= 1 when `cfg_seed_en=1` (enforced
//      by a simulation-only `$fatal`; `cfg_seed_byte` subtracts 1 MiB for sizes < 16 MiB).
//    - `pc9821_itf_setup_pkg` is the single source of truth for `CG_RECORD_ADDR`, `CG_RECORD_INIT`,
//      `CG_MIRROR_BYTES`, and `CG_TABLE_LEN_ADDR`, shared directly with `pc9821_cg`'s `u_cg_ram`.

`timescale 1ns / 1ps
`default_nettype none

/* verilator lint_off DECLFILENAME */ // Shared ITF setup constants live beside pc9821_itf_setup
package pc9821_itf_setup_pkg;
  localparam [12:0]  CG_RECORD_ADDR    = 13'h810;
  localparam [111:0] CG_RECORD_INIT    = 112'hff8a_86e5_55aa_0000_ffcf_810c_c104;
  // The DIP port mirror, store 0x40..0x5B, copied into the ports at BANK4@0xFC42D. Bank A
  // docs/probes/PORTS.TXT:258, bank B BANK4@0x4818. Cell 0x51 is port 0x31's image with bit 4 as
  // odd parity (BANK4@0x4839-0x4849).
  localparam [223:0] CG_MIRROR_BYTES   =
      224'h9849_7f7f_bfff_7f7c_3e76_e37c_0000_0000_8080_8080_8080_8080_8080_808f;
  // The saved table's length at store 0x400/0x401 (written at BANK4@0x2136-0x2192, checked at
  // BANK4@0x1D34-0x1D64).
  localparam [12:0]  CG_TABLE_LEN_ADDR = 13'h400;
endpackage
/* verilator lint_on DECLFILENAME */

module pc9821_itf_setup (
    input  wire        clk_sys,
    input  wire        rst_n_sys,

    // 1-cycle pulse; `cg_rec_busy` intentionally runs across `!rst_n_sys` so the 40-byte restore
    // completes before reset release.
    input  wire        cg_record_restore,
    input  wire [23:0] setup_cfg,

    // Must be >= 1 when cfg_seed_en=1 (cfg_seed_byte subtracts 1 MiB; enforced by sim-only $fatal).
    input  wire  [6:0] cfg_ram_mib,
    input  wire        cfg_seed_en,
    input  wire        cfg_seed_reload,

    input  wire        restore_can_step,
    input  wire [12:0] rd_addr,
    input  wire [12:0] wr_addr,
    input  wire        wr_en,
    input  wire  [7:0] ram_rd_data,

    output wire        rec_busy,
    output wire        rec_step,
    output wire [12:0] rec_addr,
    output wire  [7:0] rec_data,
    output wire  [7:0] ovl_rd_data
);

  localparam [12:0]  CG_RECORD_ADDR    = pc9821_itf_setup_pkg::CG_RECORD_ADDR;
  localparam [223:0] CG_MIRROR_BYTES   = pc9821_itf_setup_pkg::CG_MIRROR_BYTES;
  localparam [12:0]  CG_TABLE_LEN_ADDR = pc9821_itf_setup_pkg::CG_TABLE_LEN_ADDR;

  // The record's rows: ITF table BANK4@0x4924. The ITF checks the AA55 marker and a zero sum
  // (BANK4@0xFC677-0xFC6B5; BIOS SETUP items).
  wire [7:0] cg_rec_row2     = {~setup_cfg[7], 2'b00, ~setup_cfg[4], ~setup_cfg[3], 3'b100};
  wire [7:0] cg_rec_row3     = {6'b100000, ~setup_cfg[17:16]};
  wire [7:0] cg_record_cksum = 8'd0 - (8'h8E + cg_rec_row2 + cg_rec_row3);

  function automatic [7:0] cg_record_byte(
      input [3:0] idx,
      input [7:0] row2,
      input [7:0] row3,
      input [7:0] cksum
  );
    begin
      case (idx)
        4'd0:    cg_record_byte = 8'h04;
        4'd1:    cg_record_byte = 8'hC1;
        4'd2:    cg_record_byte = row2;
        4'd3:    cg_record_byte = row3;
        4'd4:    cg_record_byte = 8'hCF;
        4'd5:    cg_record_byte = 8'hFF;
        4'd6:    cg_record_byte = 8'h00;
        4'd7:    cg_record_byte = 8'h00;
        4'd8:    cg_record_byte = 8'hAA;
        4'd9:    cg_record_byte = 8'h55;
        4'd10:   cg_record_byte = cksum;
        4'd11:   cg_record_byte = 8'h86;
        4'd12:   cg_record_byte = 8'h8A;
        4'd13:   cg_record_byte = 8'hFF;
        default: cg_record_byte = 8'h00;
      endcase
    end
  endfunction

  /* verilator lint_off PROCASSINIT */ // Power-up default 16 MiB before first reset edge
  reg [6:0] cfg_ram_mib_eff = 7'd16;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) cfg_ram_mib_eff <= cfg_ram_mib;
  end
  /* verilator lint_on PROCASSINIT */

  localparam [5:0] CG_RESTORE_LEN  = 6'd40;
  localparam [5:0] CG_RESTORE_LAST = CG_RESTORE_LEN - 6'd1;

  function automatic [12:0] cg_restore_addr(input [5:0] idx);
    begin
      if (idx < 6'd14)      cg_restore_addr = CG_RECORD_ADDR + {9'd0, idx[3:0]};
      else if (idx < 6'd26) cg_restore_addr = 13'h040 + {7'd0, (idx - 6'd14)};
      else if (idx < 6'd38) cg_restore_addr = 13'h050 + {7'd0, (idx - 6'd26)};
      else                  cg_restore_addr = CG_TABLE_LEN_ADDR + {12'd0, idx[0]};
    end
  endfunction

  // Cell 0x51's odd-parity bit (BANK4@0x4843-0x4847 `test al,0xff / jpo / xor al,0x10`).
  wire [7:0] cg_mirror_851e = {setup_cfg[7:5], ~(^(setup_cfg[7:0] & 8'hEF)), setup_cfg[3:0]};

  function automatic [7:0] cg_restore_byte(
      input  [5:0] idx,
      input [15:0] cfg_hi,
      input  [7:0] mir_851e,
      input  [7:0] row2,
      input  [7:0] row3,
      input  [7:0] cksum
  );
    reg [31:0] pos;
    begin
      if (idx < 6'd14) begin
        cg_restore_byte = cg_record_byte(idx[3:0], row2, row3, cksum);
      end else if (idx >= 6'd38) begin
        cg_restore_byte = 8'h00;
      end else begin
        pos = (idx < 6'd26) ? {26'd0, (idx - 6'd14)} : {26'd0, (idx - 6'd26)} + 32'd16;
        // The ITF copies this mirror into the ports at power-on (BANK4@0x4439-0x4465).
        if (idx == 6'd29)      cg_restore_byte = cfg_hi[7:0];
        else if (idx == 6'd28) cg_restore_byte = cfg_hi[15:8];
        else if (idx == 6'd27) cg_restore_byte = mir_851e;
        else                   cg_restore_byte = CG_MIRROR_BYTES[pos*8 +: 8];
      end
    end
  endfunction

  /* verilator lint_off PROCASSINIT */ // Restore FSM runs across !rst_n_sys; seeded at power-up
  reg        cg_rec_busy = 1'b0;
  reg  [5:0] cg_rec_idx  = 6'd0;
  /* verilator lint_on PROCASSINIT */

  wire cg_rec_step = cg_rec_busy && restore_can_step;
  assign rec_busy = cg_rec_busy;
  assign rec_step = cg_rec_step;
  assign rec_addr = cg_restore_addr(cg_rec_idx);
  assign rec_data = cg_restore_byte(cg_rec_idx, setup_cfg[23:8], cg_mirror_851e,
                                    cg_rec_row2, cg_rec_row3, cg_record_cksum);

  always @(posedge clk_sys) begin
    if (cg_record_restore) begin
      cg_rec_busy <= 1'b1;
      cg_rec_idx  <= 6'd0;
    end else if (cg_rec_step) begin
      if (cg_rec_idx == CG_RESTORE_LAST) cg_rec_busy <= 1'b0;
      else                               cg_rec_idx  <= cg_rec_idx + 6'd1;
    end
  end

  // The ITF's CG RAM test wipes the store (@0xF8061-0xF80F4) before it reads CPU mode (@0xF95F3)
  // and memory size (@0xF8BD7, @0xF8ECD-0xF8F02) from it. The machine's record survives that, so
  // the 20 configuration cells are overlaid on reads until overwritten by a guest store.
  localparam [4:0] CFG_SEED_LEN = 5'd20;

  function automatic [7:0] cfg_seed_byte(
      input [4:0] idx,
      input [6:0] ram_mib,
      input [7:0] row2,
      input [7:0] row3,
      input [7:0] cksum
  );
    reg [3:0] rec_idx;
    reg [7:0] mib8;
    begin
      mib8 = {1'b0, ram_mib};
      case (idx)
        5'd0: cfg_seed_byte = 8'h01;
        5'd1: cfg_seed_byte = 8'h28;
        5'd2: cfg_seed_byte = (ram_mib >= 7'd16) ? 8'hF0 : ((mib8 - 8'd1) << 4);
        5'd3: cfg_seed_byte = (ram_mib >= 7'd16) ? 8'h78 : ((mib8 - 8'd1) << 3);
        5'd4: cfg_seed_byte = (ram_mib > 7'd16)  ? (mib8 - 8'd16) : 8'h00;
        5'd5: cfg_seed_byte = (ram_mib > 7'd16)  ? ((mib8 - 8'd16) >> 8) : 8'h00;
        default: begin
          rec_idx = idx[3:0] - 4'd6;
          cfg_seed_byte = cg_record_byte(rec_idx, row2, row3, cksum);
        end
      endcase
    end
  endfunction

  // Overlay addresses: 0=0x0497, 1=0x1CA7, 2=0x1C67, 3=0x1C6D, 4=0x1C6E, 5=0x1C6F,
  // 6..19=0x810..0x81D (CG_RECORD_ADDR + 0..13). Bit 5 flags a hit.
  function automatic [5:0] cfg_seed_dec(input [12:0] a);
    begin
      if ((a[12:4] == CG_RECORD_ADDR[12:4]) && (a[3:0] <= 4'd13))
        cfg_seed_dec = {1'b1, 1'b0, a[3:0]} + 6'd6;
      else begin
        case (a)
          13'h0497: cfg_seed_dec = {1'b1, 5'd0};
          13'h1CA7: cfg_seed_dec = {1'b1, 5'd1};
          13'h1C67: cfg_seed_dec = {1'b1, 5'd2};
          13'h1C6D: cfg_seed_dec = {1'b1, 5'd3};
          13'h1C6E: cfg_seed_dec = {1'b1, 5'd4};
          13'h1C6F: cfg_seed_dec = {1'b1, 5'd5};
          default:  cfg_seed_dec = 6'd0;
        endcase
      end
    end
  endfunction

  wire [5:0] cfg_seed_rd = cfg_seed_dec(rd_addr);
  wire [5:0] cfg_seed_wr = cfg_seed_dec(wr_addr);

  /* verilator lint_off PROCASSINIT */ // Power-up 0 keeps 4-state read path X-free
  reg [CFG_SEED_LEN-1:0] cfg_wt_written  = {CFG_SEED_LEN{1'b0}};
  reg                    cfg_seed_hit_q  = 1'b0;
  reg              [7:0] cfg_seed_read_q = 8'd0;
  reg                    cfg_wt_hit_q    = 1'b0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk_sys) begin
    if (!rst_n_sys || cfg_seed_reload) begin
      cfg_wt_written <= {CFG_SEED_LEN{1'b0}};
    end else if (wr_en && cfg_seed_en) begin
      if (cfg_seed_wr[5]) cfg_wt_written[cfg_seed_wr[4:0]] <= 1'b1;
    end
  end

  wire [4:0] cfg_seed_sel = cfg_seed_rd[4:0];
  always @(posedge clk_sys) begin
    cfg_seed_hit_q  <= cfg_seed_en && cfg_seed_rd[5];
    cfg_seed_read_q <= cfg_seed_byte(cfg_seed_sel, cfg_ram_mib_eff,
                                     cg_rec_row2, cg_rec_row3, cg_record_cksum);
    cfg_wt_hit_q    <= cfg_wt_written[cfg_seed_sel];
  end

  assign ovl_rd_data = (cfg_seed_hit_q && !cfg_wt_hit_q) ? cfg_seed_read_q : ram_rd_data;

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (rst_n_sys && cfg_seed_en && ((cfg_ram_mib_eff == 7'd0) || (cfg_ram_mib == 7'd0)))
      $fatal(1, "pc9821_itf_setup: cfg_ram_mib must be >= 1 when cfg_seed_en=1 (cfg_ram_mib=%0d eff=%0d)",
             cfg_ram_mib, cfg_ram_mib_eff);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
