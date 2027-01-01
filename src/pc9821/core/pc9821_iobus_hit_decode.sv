// Combinational PC-9821 system I/O port address decoder (116 packed `hit[]` entries plus `hit_09a2`).
//
// Port-group contract:
// 1. Clock/reset: none (purely combinational, 0-cycle decode, zero registers).
// 2. Handshake: none — `hit[HX_COUNT-1:0]` and `hit_09a2` reflect `port_addr[15:0]` in the same cycle.
// 3. Ownership / exclusivity:
//    - Every bit in `hit` corresponds 1:1 to a `pc9821_ports_pkg::HX_*` index (`0 .. HX_COUNT-1`),
//      and `hit_09a2` decodes port `0x09A2` (`docs/probes/LNX-XE10-BIOS_IO_SUSPECTS.TXT`, `P6AQ20.TXT`).
//    - At most one bit across `{hit_09a2, hit}` is asserted for any `port_addr` (checked by simulation `$fatal`).
// 4. Packing / valid ranges: full 16-bit `port_addr[15:0]` range is valid; all `hit` bits and `hit_09a2` are active-high.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_iobus_hit_decode (
    input  wire [15:0]                           port_addr,
    output wire [pc9821_ports_pkg::HX_COUNT-1:0] hit,
    output wire                                  hit_09a2
);
  import pc9821_ports_pkg::*;

  wire hb_00 = (port_addr[15:8] == 8'h00);
  wire hb_01 = (port_addr[15:8] == 8'h01);
  wire hb_04 = (port_addr[15:8] == 8'h04);
  wire hb_05 = (port_addr[15:8] == 8'h05);
  wire hb_06 = (port_addr[15:8] == 8'h06);
  wire hb_09 = (port_addr[15:8] == 8'h09);
  wire hb_0B = (port_addr[15:8] == 8'h0B);
  wire hb_0E = (port_addr[15:8] == 8'h0E);
  wire hb_0F = (port_addr[15:8] == 8'h0F);
  wire hb_18 = (port_addr[15:8] == 8'h18);
  wire hb_1E = (port_addr[15:8] == 8'h1E);
  wire hb_7F = (port_addr[15:8] == 8'h7F);
  wire hb_98 = (port_addr[15:8] == 8'h98);
  wire hb_A4 = (port_addr[15:8] == 8'hA4);
  wire hb_BF = (port_addr[15:8] == 8'hBF);

  wire lb_00 = (port_addr[7:0] == 8'h00);
  wire lb_01 = (port_addr[7:0] == 8'h01);
  wire lb_02 = (port_addr[7:0] == 8'h02);
  wire lb_03 = (port_addr[7:0] == 8'h03);
  wire lb_05 = (port_addr[7:0] == 8'h05);
  wire lb_07 = (port_addr[7:0] == 8'h07);
  wire lb_09 = (port_addr[7:0] == 8'h09);
  wire lb_0B = (port_addr[7:0] == 8'h0B);
  wire lb_0D = (port_addr[7:0] == 8'h0D);
  wire lb_0F = (port_addr[7:0] == 8'h0F);
  wire lb_10 = (port_addr[7:0] == 8'h10);
  wire lb_11 = (port_addr[7:0] == 8'h11);
  wire lb_13 = (port_addr[7:0] == 8'h13);
  wire lb_19 = (port_addr[7:0] == 8'h19);
  wire lb_1B = (port_addr[7:0] == 8'h1B);
  wire lb_21 = (port_addr[7:0] == 8'h21);
  wire lb_23 = (port_addr[7:0] == 8'h23);
  wire lb_25 = (port_addr[7:0] == 8'h25);
  wire lb_27 = (port_addr[7:0] == 8'h27);
  wire lb_29 = (port_addr[7:0] == 8'h29);
  wire lb_30 = (port_addr[7:0] == 8'h30);
  wire lb_31 = (port_addr[7:0] == 8'h31);
  wire lb_32 = (port_addr[7:0] == 8'h32);
  wire lb_33 = (port_addr[7:0] == 8'h33);
  wire lb_34 = (port_addr[7:0] == 8'h34);
  wire lb_35 = (port_addr[7:0] == 8'h35);
  wire lb_36 = (port_addr[7:0] == 8'h36);
  wire lb_37 = (port_addr[7:0] == 8'h37);
  wire lb_39 = (port_addr[7:0] == 8'h39);
  wire lb_3B = (port_addr[7:0] == 8'h3B);
  wire lb_3C = (port_addr[7:0] == 8'h3C);
  wire lb_3D = (port_addr[7:0] == 8'h3D);
  wire lb_3E = (port_addr[7:0] == 8'h3E);
  wire lb_3F = (port_addr[7:0] == 8'h3F);
  wire lb_40 = (port_addr[7:0] == 8'h40);
  wire lb_42 = (port_addr[7:0] == 8'h42);
  wire lb_44 = (port_addr[7:0] == 8'h44);
  wire lb_49 = (port_addr[7:0] == 8'h49);
  wire lb_5C = (port_addr[7:0] == 8'h5C);
  wire lb_5D = (port_addr[7:0] == 8'h5D);
  wire lb_5E = (port_addr[7:0] == 8'h5E);
  wire lb_5F = (port_addr[7:0] == 8'h5F);
  wire lb_6C = (port_addr[7:0] == 8'h6C);
  wire lb_60 = (port_addr[7:0] == 8'h60);
  wire lb_61 = (port_addr[7:0] == 8'h61);
  wire lb_63 = (port_addr[7:0] == 8'h63);
  wire lb_67 = (port_addr[7:0] == 8'h67);
  wire lb_8E = (port_addr[7:0] == 8'h8E);
  wire lb_90 = (port_addr[7:0] == 8'h90);
  wire lb_92 = (port_addr[7:0] == 8'h92);
  wire lb_94 = (port_addr[7:0] == 8'h94);
  wire lb_A0 = (port_addr[7:0] == 8'hA0);
  wire lb_A1 = (port_addr[7:0] == 8'hA1);
  wire lb_A2 = (port_addr[7:0] == 8'hA2);
  wire lb_A3 = (port_addr[7:0] == 8'hA3);
  wire lb_A4 = (port_addr[7:0] == 8'hA4);
  wire lb_A5 = (port_addr[7:0] == 8'hA5);
  wire lb_A6 = (port_addr[7:0] == 8'hA6);
  wire lb_A7 = (port_addr[7:0] == 8'hA7);
  wire lb_A8 = (port_addr[7:0] == 8'hA8);
  wire lb_A9 = (port_addr[7:0] == 8'hA9);
  wire lb_AA = (port_addr[7:0] == 8'hAA);
  wire lb_AB = (port_addr[7:0] == 8'hAB);
  wire lb_AC = (port_addr[7:0] == 8'hAC);
  wire lb_AD = (port_addr[7:0] == 8'hAD);
  wire lb_AE = (port_addr[7:0] == 8'hAE);
  wire lb_AF = (port_addr[7:0] == 8'hAF);
  wire lb_BE = (port_addr[7:0] == 8'hBE);
  wire lb_BF = (port_addr[7:0] == 8'hBF);
  wire lb_C8 = (port_addr[7:0] == 8'hC8);
  wire lb_CA = (port_addr[7:0] == 8'hCA);
  wire lb_CC = (port_addr[7:0] == 8'hCC);
  wire lb_D7 = (port_addr[7:0] == 8'hD7);
  wire lb_D9 = (port_addr[7:0] == 8'hD9);
  wire lb_DB = (port_addr[7:0] == 8'hDB);
  wire lb_DD = (port_addr[7:0] == 8'hDD);
  wire lb_DF = (port_addr[7:0] == 8'hDF);
  wire lb_E0 = (port_addr[7:0] == 8'hE0);
  wire lb_F0 = (port_addr[7:0] == 8'hF0);
  wire lb_F1 = (port_addr[7:0] == 8'hF1);
  wire lb_F2 = (port_addr[7:0] == 8'hF2);
  wire lb_F3 = (port_addr[7:0] == 8'hF3);
  wire lb_F4 = (port_addr[7:0] == 8'hF4);
  wire lb_F6 = (port_addr[7:0] == 8'hF6);

  assign hit[HX_0001] = (hb_00 && lb_01);
  assign hit[HX_0003] = (hb_00 && lb_03);
  assign hit[HX_0005] = (hb_00 && lb_05);
  assign hit[HX_0007] = (hb_00 && lb_07);
  assign hit[HX_0009] = (hb_00 && lb_09);
  assign hit[HX_000B] = (hb_00 && lb_0B);
  assign hit[HX_000D] = (hb_00 && lb_0D);
  assign hit[HX_000F] = (hb_00 && lb_0F);
  assign hit[HX_0011] = (hb_00 && lb_11);
  assign hit[HX_0019] = (hb_00 && lb_19);
  assign hit[HX_001B] = (hb_00 && lb_1B);
  assign hit[HX_0021] = (hb_00 && lb_21);
  assign hit[HX_0023] = (hb_00 && lb_23);
  assign hit[HX_0025] = (hb_00 && lb_25);
  assign hit[HX_0027] = (hb_00 && lb_27);
  assign hit[HX_0029] = (hb_00 && lb_29);
  assign hit[HX_0031] = (hb_00 && lb_31);
  assign hit[HX_0032] = (hb_00 && lb_32);
  assign hit[HX_0033] = (hb_00 && lb_33);
  assign hit[HX_0035] = (hb_00 && lb_35);
  assign hit[HX_0037] = (hb_00 && lb_37);
  assign hit[HX_0040] = (hb_00 && lb_40);
  assign hit[HX_0042] = (hb_00 && lb_42);
  assign hit[HX_0044] = (hb_00 && lb_44);
  assign hit[HX_005C] = (hb_00 && lb_5C);
  assign hit[HX_005D] = (hb_00 && lb_5D);
  assign hit[HX_005E] = (hb_00 && lb_5E);
  assign hit[HX_005F] = (hb_00 && lb_5F);
  assign hit[HX_006C] = (hb_00 && lb_6C);
  assign hit[HX_0090] = (hb_00 && lb_90);
  assign hit[HX_0092] = (hb_00 && lb_92);
  assign hit[HX_0094] = (hb_00 && lb_94);
  assign hit[HX_00A7] = (hb_00 && lb_A7);
  // The FDC's 2HD/2DD mode register (NP2kai fdc_obe/fdc_ibe, io/fdc.c:1182-1203). NP2kai aliases it with mask 0x0cff;
  // the machine's aliases are unmeasured, so this decode is exact.
  assign hit[HX_00BE] = (hb_00 && lb_BE);
  assign hit[HX_00BF] = (hb_00 && lb_BF);
  // One FDC at both windows: NP2kai io/fdc.c:1253-1258, qemu-pc98 hw/block/pc98-fdc.c:2808-2818 and :2986-2987, MAME
  // pc9801.h:162 `// TODO: should really be one FDC`.
  assign hit[HX_00C8] = (hb_00 && lb_C8);
  assign hit[HX_00CA] = (hb_00 && lb_CA);
  assign hit[HX_00CC] = (hb_00 && lb_CC);
  assign hit[HX_00F0] = (hb_00 && lb_F0);
  assign hit[HX_00F1] = (hb_00 && lb_F1);
  assign hit[HX_00F2] = (hb_00 && lb_F2);
  assign hit[HX_00F4] = (hb_00 && lb_F4);
  assign hit[HX_00F6] = (hb_00 && lb_F6);
  assign hit[HX_0134] = (hb_01 && lb_34);
  assign hit[HX_0149] = (hb_01 && lb_49);
  assign hit[HX_0434] = (hb_04 && lb_34);
  assign hit[HX_0436] = (hb_04 && lb_36);
  assign hit[HX_0439] = (hb_04 && lb_39);
  assign hit[HX_043B] = (hb_04 && lb_3B);
  assign hit[HX_043D] = (hb_04 && lb_3D);
  assign hit[HX_043F] = (hb_04 && lb_3F);
  // The motherboard configurator's index and data (undoc98 io_mbcfg.txt).
  assign hit[HX_0411] = (hb_04 && lb_11);
  assign hit[HX_0413] = (hb_04 && lb_13);
  // The OUT 5Fh wait setting (undoc98 io_tstmp.txt).
  assign hit[HX_045F] = (hb_04 && lb_5F);
  assign hit[HX_0461] = (hb_04 && lb_61);
  assign hit[HX_0463] = (hb_04 && lb_63);
  assign hit[HX_04A0] = (hb_04 && lb_A0);
  assign hit[HX_04A1] = (hb_04 && lb_A1);
  assign hit[HX_04A2] = (hb_04 && lb_A2);
  assign hit[HX_04A3] = (hb_04 && lb_A3);
  assign hit[HX_04A4] = (hb_04 && lb_A4);
  assign hit[HX_04A5] = (hb_04 && lb_A5);
  assign hit[HX_04A6] = (hb_04 && lb_A6);
  assign hit[HX_04A7] = (hb_04 && lb_A7);
  assign hit[HX_04A8] = (hb_04 && lb_A8);
  assign hit[HX_04A9] = (hb_04 && lb_A9);
  assign hit[HX_04AA] = (hb_04 && lb_AA);
  assign hit[HX_04AB] = (hb_04 && lb_AB);
  assign hit[HX_04AC] = (hb_04 && lb_AC);
  assign hit[HX_04AD] = (hb_04 && lb_AD);
  assign hit[HX_04AE] = (hb_04 && lb_AE);
  assign hit[HX_04AF] = (hb_04 && lb_AF);
  // The FDC's 1.44 MB register (NP2kai fdc_o4be/fdc_i4be, io/fdc.c:1205-1222).
  assign hit[HX_04BE] = (hb_04 && lb_BE);
  assign hit[HX_0530] = (hb_05 && lb_30);
  assign hit[HX_0531] = (hb_05 && lb_31);
  assign hit[HX_0534] = (hb_05 && lb_34);
  assign hit[HX_053D] = (hb_05 && lb_3D);
  assign hit[HX_053E] = (hb_05 && lb_3E);
  // The ITF writes 0x0567 seven times (BANK4 offsets 0xA7A, 0xB1F, 0xB31, 0x125F, 0x142E, 0x14AD, 0x23F2) and never
  // reads it; no reference gives it readable state.
  assign hit[HX_0567] = (hb_05 && lb_67);
  assign hit[HX_0610] = (hb_06 && lb_10);
  assign hit[HX_0611] = (hb_06 && lb_11);
  assign hit[HX_063C] = (hb_06 && lb_3C);
  assign hit[HX_063D] = (hb_06 && lb_3D);
  assign hit[HX_063E] = (hb_06 && lb_3E);
  assign hit[HX_063F] = (hb_06 && lb_3F);
  assign hit[HX_09A0] = (hb_09 && lb_A0);
  assign hit_09a2     = (hb_09 && lb_A2);
  assign hit[HX_09A8] = (hb_09 && lb_A8);
  assign hit[HX_09AE] = (hb_09 && lb_AE);
  // The C-bus control index word and data (undoc98 io_mbcfg.txt).
  assign hit[HX_0B00] = (hb_0B && lb_00);
  assign hit[HX_0B01] = (hb_0B && lb_01);
  assign hit[HX_0B02] = (hb_0B && lb_02);
  assign hit[HX_0E00] = (hb_0E && lb_00);
  assign hit[HX_0E02] = (hb_0E && lb_02);
  assign hit[HX_0E05] = (hb_0E && lb_05);
  assign hit[HX_0E07] = (hb_0E && lb_07);
  assign hit[HX_0E09] = (hb_0E && lb_09);
  assign hit[HX_0E0B] = (hb_0E && lb_0B);
  assign hit[HX_0E0F] = (hb_0E && lb_0F);
  assign hit[HX_0EE0] = (hb_0E && lb_E0);
  assign hit[HX_0FAA] = (hb_0F && lb_AA);
  assign hit[HX_0FAB] = (hb_0F && lb_AB);
  assign hit[HX_0FAC] = (hb_0F && lb_AC);
  assign hit[HX_18F0] = (hb_18 && lb_F0);
  assign hit[HX_18F1] = (hb_18 && lb_F1);
  assign hit[HX_18F2] = (hb_18 && lb_F2);
  assign hit[HX_18F3] = (hb_18 && lb_F3);
  assign hit[HX_1E8E] = (hb_1E && lb_8E);
  assign hit[HX_7FD9] = (hb_7F && lb_D9);
  assign hit[HX_7FDB] = (hb_7F && lb_DB);
  assign hit[HX_7FDD] = (hb_7F && lb_DD);
  assign hit[HX_7FDF] = (hb_7F && lb_DF);
  // 0x98E0 is not decoded: the machine reads open bus there (/MODE).
  assign hit[HX_9892] = (hb_98 && lb_92);
  assign hit[HX_9894] = (hb_98 && lb_94);
  assign hit[HX_98D7] = (hb_98 && lb_D7);
  // 0xA460 reads 0x40 (the -86's ID: NP2kai cbus/pcm86io.c, qemu-pc98 PC98_OPNA_SOUND_ID) plus the written bits.
  assign hit[HX_A460] = (hb_A4 && lb_60);
  assign hit[HX_BFDB] = (hb_BF && lb_DB);

  // synthesis translate_off
`ifdef VERILATOR
  always @* begin
    if ($countones({hit_09a2, hit}) > 1)
      $fatal(1, "pc9821_iobus_hit_decode: more than one hit[] line set for port %04h", port_addr);
  end
`endif
  // synthesis translate_on

endmodule

`default_nettype wire
