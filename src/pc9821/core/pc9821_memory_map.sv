// Translates a CPU address into a device window or a firmware-pack address. Table: docs/dev/pc9821-port-status.md,
// "Memory map and firmware pack".

`default_nettype none

module pc9821_memory_map (
    input wire [3:0] top_bank,
    input wire ide_rom_enable,
    input wire [1:0] d8_bank,
    input wire ide_ram_gate,
    input wire bios_ram_gate,
    input wire top_shadow_en,
    input wire fw_shadow_dirty,
    input wire [31:0] fw_shadow_base,
    // 0 = identity, 1 = the RAM page, 2 = unmapped (port 0x043F, pc9821_iobus).
    input wire [1:0]  ems_state,
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [31:0] ems_page_base,
    /* verilator lint_on UNUSEDSIGNAL */
    input wire [7:0] win0_sel,
    input wire       win0_sel_moved,
    // 1: 0xCC000 serves the Speak Board's ROM (MAME bus/pc98_cbus/speakboard.cpp `0xcc000, 0xcffff`), not the -86's.
    input wire       sound_spb,

    /* verilator lint_off UNUSEDSIGNAL */
    input wire [31:0] pack_base,
    input wire [31:0] guest_ram_bytes,
    /* verilator lint_on UNUSEDSIGNAL */

    input wire        peg_window,
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [31:0] peg_base,
    /* verilator lint_on UNUSEDSIGNAL */

    // 256-colour mode replaces the planar windows and the EMS page (NP2kai i386c/cpumem.c): 0xB8000-0xBFFFF is open
    // bus, 0xE0000 the PEGC registers.
    input wire        pegc_256,
    input wire        pegc_plane,
    input wire [3:0]  pegc_bank_a,
    input wire [3:0]  pegc_bank_b,
    output wire        pegc_packed,
    output wire        pegc_reg_win,
    output wire        pegc_nc,

    // In digital mode 0xE0000-0xE7FFF is open bus (docs/probes/DMAROUTE-XE10.TXT case P4 view V1, VRAM2.TXT).
    input wire        mode2_16color,
    output wire       e_plane_nc,


    output wire        gvram_window,
    output wire [1:0]  gvram_win_plane,
    output wire [14:0] gvram_win_offset,

    input  wire [31:0] cpu_addr,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [31:0] cpu_addr_raw,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        xl_low20,
    input  wire        xl_peg,
    input  wire [31:0] cpu_din,
    output wire [31:0] cpu_dout,
    input  wire [3:0]  cpu_be,
    input  wire [7:0]  cpu_burstcount,
    input  wire        cpu_line_read,
    input  wire        cpu_valid,
    input  wire        cpu_write,
    output wire        cpu_ready,
    output wire        cpu_resp_valid,

    output wire        absent_area,
    output wire        addr_ge_ram,
    output wire [31:0] d_addr,
    output wire        win0_moved,
    output wire        ems_open_bus,
    output wire        fw_shadow_store,

    output wire [31:0] mem_addr,
    output wire [31:0] mem_din,
    input  wire [31:0] mem_dout,
    output wire [3:0]  mem_be,
    output wire [7:0]  mem_burstcount,
    output wire        mem_valid,
    output wire        mem_write,
    input  wire        mem_ready,
    input  wire        mem_resp_valid
);

  // Window 0: 0x80000-0x9FFFF shows page (value & 0xFE) * 0x10000 (docs/probes/DMAROUTE-XE10.TXT cases W1/W2).
  wire        win0_in_window = !(|cpu_addr_raw[31:20]) && (cpu_addr_raw[19:17] == 3'b100);
  assign win0_moved = win0_in_window && win0_sel_moved;
  wire [8:0] win0_hi = {1'b0, win0_sel} + {8'd0, cpu_addr_raw[16]};
  assign d_addr = win0_moved ? {7'd0, win0_hi, cpu_addr[15:0]} : cpu_addr;
  localparam integer DV_W = 17;
  function automatic [DV_W-1:0] region_dec(input [31:13] a);
    reg first;
    begin
      first = !(|a[31:20]);
      region_dec = {
        first,
        first && (a[19:16] == 4'hD) && (a[15:14] == 2'b10),
        first && (a[19:16] == 4'hD) && (a[15:13] == 3'b100),
        first && (&a[19:17]) && (a[15] != a[16]),
        first && (&a[19:16]) && a[15],
        &a[31:15],
        first && (a[19:16] == 4'hC) && a[15] && a[14],
        first && (a[19:16] == 4'hD) && a[15] && !a[14] && a[13],
        first && (a[19:16] == 4'hD) && a[15] && a[14],
        first && (a[19:17] == 3'b110) && (!a[16] || !a[15]),
        (a[19:16] == 4'hA) && a[15],
        (a[19:16] == 4'hB) && !a[15],
        (a[19:16] == 4'hB) && a[15],
        (a[19:16] == 4'hE) && !a[15],
        (a[19:16] == 4'hB),
        a[16:15] - 2'd1
      };
    end
  endfunction
  wire [DV_W-1:0] dv_raw = region_dec(cpu_addr_raw[31:13]);
  wire [DV_W-1:0] dv_l20 = region_dec({12'd0, cpu_addr_raw[19:13]});
  wire [DV_W-1:0] dv_peg = region_dec({8'd0, cpu_addr_raw[23:13]});
  // Page 0x0A is plain RAM (docs/probes/DMAROUTE-XE10.TXT cases W1/W2, WIN.TXT).
  wire            win0_ram_page = (win0_sel == 8'h0A);
  // Pages below 8 are open bus (docs/probes/KIT2-XE10-RISKY-461.TXT:5-15). Pages above 0x09 are unmeasured.
  wire            win0_hole_page = (win0_sel[7:3] == 5'd0);
  wire [DV_W-1:0] dv_mv_dec = region_dec({7'd0, win0_hi, cpu_addr_raw[15:13]});
  wire [DV_W-1:0] dv_mv  = win0_ram_page  ? (dv_mv_dec & ~17'h00074) :
                           win0_hole_page ? (dv_mv_dec | 17'h00100)  : dv_mv_dec;
  wire [DV_W-1:0] dv     = win0_moved ? dv_mv : xl_low20 ? dv_l20 : xl_peg ? dv_peg : dv_raw;

  // 0x063C bits 1-0 = 1/3 show halves of BANK0.BIN at D8000 (docs/probes/D8BANK-XE10.TXT); INT 1Fh AH=CEh uses 1
  // (EMM386). That 0x053D gates them too is assumed.
  wire d8_alt = ide_rom_enable && d8_bank[0];
  wire d8_alt_window = d8_alt && dv[15];
  wire ide_rom_window = ide_rom_enable && !d8_bank[0] && dv[14];
  wire bios_lower = dv[13];
  wire fw_low = dv[12];
  wire fw_high = dv[11];
  wire fw_window = fw_low || fw_high;
  wire [11:0] ram_mib_hi = guest_ram_bytes[31:20];
  wire ge_raw = (cpu_addr_raw[31:20] >= ram_mib_hi);
  wire ge_l20 = 1'b0;
  wire ge_peg = ({8'd0, cpu_addr_raw[23:20]} >= ram_mib_hi);
  wire ge_mv  = ({7'd0, win0_hi[8:4]} >= ram_mib_hi);
  assign addr_ge_ram = win0_moved ? ge_mv : xl_low20 ? ge_l20 : xl_peg ? ge_peg : ge_raw;
  wire out_of_range = addr_ge_ram && !fw_high && !peg_window;
  wire local_open_bus = out_of_range && cpu_valid;


  wire [14:0] fw_offset = d_addr[14:0];

  // 0xC0000-0xD7FFF is open bus but for the sound ROM at 0xCC000-0xCFFFF (docs/probes/KIT13-XE10-SHADOW.TXT:151-200 `ffblocks=0028`).
  wire sound_rom_window = dv[10];
  // IDE work RAM behind 0x1E8E (docs/probes/SHADOWW.TXT:226-231).
  wire ide_workram = !d8_alt && dv[9];

  // Open bus in both gate states (docs/probes/SHADOW.TXT:201-213, XE10CFG-XE10-CFGWR.TXT:9-13).
  wire ide_worktail = dv[8];
  // With 0x053D bit 4 clear the option-ROM window reads FF and keeps no store (docs/probes/LNX-XE10-D8RAM.TXT).
  wire ide_rom_closed = !ide_rom_enable && dv[14];
  assign absent_area = (dv[7] && !sound_rom_window) ||
                       (ide_workram && !ide_ram_gate) || ide_worktail || ide_rom_closed;

  wire [15:0] gvram_low    = d_addr[15:0];
  // NP2kai mem/memvga.c VGARD8 `(mio1[p*2] & 15) << 15`.
  wire        peg_first = dv[16];
  wire        peg_a8    = dv[6];
  wire        peg_b0    = dv[5];
  wire        peg_b8    = dv[4];
  wire        peg_e0    = dv[3];
  assign      pegc_packed  = peg_first && pegc_256 && !pegc_plane && (peg_a8 || peg_b0);
  assign      pegc_reg_win = peg_first && pegc_256 && peg_e0;
  assign      pegc_nc      = peg_first && pegc_256 &&
                             (peg_b8 || ((peg_a8 || peg_b0) && pegc_plane));
  wire        ems_in_window = dv[2] && dv[16] && !pegc_256;
  wire        ems_page    = ems_in_window && (ems_state == 2'd1);
  wire        ems_unmapped = ems_in_window && (ems_state == 2'd2);
  wire        ems_shadow  = ems_in_window && (ems_state != 2'd0);
  assign ems_open_bus = ems_unmapped;
  wire        gvram_contig = (dv[2] || dv[6]) && !ems_shadow;
  wire        gvram_inten  = dv[3] && mode2_16color;
  assign      e_plane_nc   = dv[3] && dv[16] && !pegc_256 && !mode2_16color;
  assign      gvram_window = (gvram_contig || gvram_inten) && dv[16] && !pegc_256;

  assign gvram_win_plane  = gvram_contig ? dv[1:0] : 2'd3;
  assign gvram_win_offset = gvram_low[14:0];

  // qemu-pc98's numbering: 0 PCI, 1 APIC, 2 BASIC, 3 IDE ROM, 4 ITF, 5-7 the main BIOS.
  function automatic [19:0] bank_offset(input [3:0] state);
    case (state)
      4'd0: bank_offset = 20'h31000;
      4'd1: bank_offset = 20'h39000;
      4'd2: bank_offset = 20'h41000;
      4'd3: bank_offset = 20'h70000;
      4'd4: bank_offset = 20'h00000;
      4'd5: bank_offset = 20'h10000;
      4'd6: bank_offset = 20'h18000;
      4'd7: bank_offset = 20'h20000;
      4'd8: bank_offset = 20'h00000;
      4'd9: bank_offset = 20'h20000;
      default: bank_offset = 20'h00000;
    endcase
  endfunction

  // The shadow: the ITF stores its drive bitmap at 0xF8E90 and the IDE ROM reads it back, while the second ROM-sum
  // pass must see the pack (after 0x043F = 0x80, BANK4@0x1D2).
  assign fw_shadow_store  = fw_window && cpu_write && bios_ram_gate;
  // Only in the top BIOS bank, with 0x053D bit 1 set (docs/probes/SHADOWW.TXT st05, st07; QEMU mem_apply_top_bank).
  wire   fw_bios_top_visible = (top_bank == 4'd9);
  wire   fw_shadow_read   = fw_window && !cpu_write && top_shadow_en && bios_ram_gate &&
                            fw_shadow_dirty && fw_bios_top_visible;
  wire   fw_shadow_access = fw_shadow_store || fw_shadow_read;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:20] pack_hi = pack_base[31:20];
  wire [31:20] peg_hi  = peg_base[31:20];
  wire [31:20] ems_hi  = ems_page_base[31:20];
  wire [31:20] shd_hi  = fw_shadow_base[31:20];
  /* verilator lint_on UNUSEDSIGNAL */
  wire [19:0] lo_bios_lower = {3'd0, 1'b1, ~d_addr[15], d_addr[14:0]};
  wire [19:0] lo_ide_rom    = {4'h7, 3'd0, d_addr[12:0]};
  wire [19:0] lo_d8_alt     = 20'h31000 + {5'd0, d8_bank[1], d_addr[13:0]};
  wire [19:0] lo_sound_rom  = (sound_spb ? 20'hCC000 : 20'hC6800) + {6'd0, d_addr[13:0]};
  wire [19:0] lo_ems_page   = {3'b010, gvram_low[15], ~gvram_low[15], gvram_low[14:0]};
  wire [19:0] bank_off      = bank_offset(top_bank);
  wire [19:0] lo_fw         = (fw_shadow_access ? fw_shadow_base[19:0] : bank_off) +
                              {5'd0, fw_offset};
  wire [31:20] hi_fw        = fw_shadow_access ? shd_hi : pack_hi;
  assign mem_addr = peg_window     ? {peg_hi, peg_base[19], d_addr[18:0]} :
                    pegc_packed    ? {peg_hi, peg_base[19], (peg_b0 ? pegc_bank_b : pegc_bank_a), gvram_low[14:0]} :
                    ide_rom_window ? {pack_hi, lo_ide_rom} :
                    d8_alt_window  ? {pack_hi, lo_d8_alt} :
                    sound_rom_window ? {pack_hi, lo_sound_rom} :
                    ems_page       ? {ems_hi, lo_ems_page} :
                    bios_lower     ? {pack_hi, lo_bios_lower} :
                    fw_window      ? {hi_fw, lo_fw} :
                                     d_addr;

  assign mem_din = cpu_din;
  assign mem_be = cpu_be;
  assign mem_burstcount = cpu_burstcount;
  // Stores to a ROM window are dropped (NP2kai i286c/cpumem.c:242 `memnc_wr8`).
  wire rom_pack_write = (bios_lower || ide_rom_window || d8_alt_window || sound_rom_window) && cpu_write;
  wire fw_shadow_write  = fw_window && cpu_write;
  wire fw_write_blocked = rom_pack_write || (fw_shadow_write && !bios_ram_gate);
  assign mem_valid = cpu_valid && !out_of_range && !fw_write_blocked &&
                     !absent_area && !ems_unmapped;
  assign mem_write = cpu_write;

  wire local_accept = local_open_bus || fw_write_blocked;
  assign cpu_ready = (local_accept ? 1'b1 : mem_ready);
  assign cpu_dout = local_open_bus ? 32'hFFFF_FFFF : mem_dout;
  assign cpu_resp_valid = mem_resp_valid ||
                          (cpu_valid && local_accept && !cpu_write && !cpu_line_read);


  localparam [3:0] TOP_BANK_MAX  = 4'd9;   // qemu-pc98 bank enum 0-9
  localparam [1:0] EMS_STATE_MAX = 2'd2;   // 0x043F nibble 0x2: unmapped
  localparam [19:0] FW_SHADOW_LO_MAX = 20'hF8000;

  // synthesis translate_off
  always @* begin
    if (ems_state > EMS_STATE_MAX)
      $fatal(1, "pc9821_memory_map: ems_state %0d outside 0..%0d", ems_state, EMS_STATE_MAX);
    if (top_bank > TOP_BANK_MAX)
      $fatal(1, "pc9821_memory_map: top_bank %0d outside 0..%0d", top_bank, TOP_BANK_MAX);
    if (cpu_valid && cpu_write && cpu_line_read)
      $fatal(1, "pc9821_memory_map: a line read presented as a write");
    if (guest_ram_bytes[19:0] != 20'd0 || guest_ram_bytes[31:20] == 12'd0)
      $fatal(1, "pc9821_memory_map: guest_ram_bytes %08x is not a nonzero MiB multiple", guest_ram_bytes);
    if (fw_shadow_base[19:0] > FW_SHADOW_LO_MAX)
      $fatal(1, "pc9821_memory_map: fw_shadow_base low bits %05x above %05x", fw_shadow_base[19:0], FW_SHADOW_LO_MAX);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
