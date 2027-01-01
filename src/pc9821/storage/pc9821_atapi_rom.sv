// 1024x16 synchronous M10K ROM holding ATAPI IDENTIFY PACKET, INQUIRY, and MODE SENSE page tables.
// References: NP2kai cbus/ideio.c setidentify (IDETYPE_CDROM), cbus/atapicmd.c cdrom_inquiry
// ("NEC     CD-ROM DRIVE:98 1.0 "), defval_/chgval_pagecode_01/0d/0e/2a, and NEC page 0x0F.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain, no reset (pure M10K ROM read port), no parameters.
// 2. Handshake:
//    - Free-running synchronous read: `addr[9:0]` sampled on `posedge clk`, word presented on `q[15:0]`
//      one cycle later.
// 3. Latency & Mode Asymmetry:
//    - Fixed 1-cycle read latency across the entire 1024-word address space.
// 4. Packing & Valid Ranges:
//    - Full `addr[9:0]` range (0..1023) is valid: 0..255 IDENTIFY PACKET DEVICE (0xA1),
//      256..511 INQUIRY (0x12, base `10'd256`), 512..1023 MODE SENSE(10) pages indexed by
//      `{1'b1, page_idx[2:0], changeable, word_off[4:0]}` (pages 01/0D/0E/2A/0F and all-pages 3F).
//    - Words are little-endian packed `{byte_hi, byte_lo}` matching the 16-bit ATAPI data buffer.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_atapi_rom (
    input  wire        clk,
    input  wire [ 9:0] addr,
    output wire [15:0] q
);
  (* romstyle = "M10K" *) reg [15:0] rom [0:1023];
  initial begin
    for (int k = 0; k < 1024; k++) rom[k] = 16'h0000;
    rom[0] = 16'h8580;
    rom[10] = 16'h312E;
    rom[11] = 16'h3020;
    rom[12] = 16'h0032;   // unit 2
    rom[13] = 16'h2020;
    rom[14] = 16'h2020;
    rom[15] = 16'h2020;
    rom[16] = 16'h2020;
    rom[17] = 16'h2020;
    rom[18] = 16'h2020;
    rom[19] = 16'h2020;
    rom[23] = 16'h2020;
    rom[24] = 16'h2020;
    rom[25] = 16'h2020;
    rom[26] = 16'h2020;
    rom[27] = 16'h4E45;
    rom[28] = 16'h4320;
    rom[29] = 16'h4344;
    rom[30] = 16'h2D52;
    rom[31] = 16'h4F4D;
    rom[32] = 16'h2044;
    rom[33] = 16'h5249;
    rom[34] = 16'h5645;
    rom[35] = 16'h3A39;
    rom[36] = 16'h3820;
    rom[37] = 16'h2020;
    rom[38] = 16'h2020;
    rom[39] = 16'h2020;
    rom[40] = 16'h2020;
    rom[41] = 16'h2020;
    rom[42] = 16'h2020;
    rom[43] = 16'h2020;
    rom[44] = 16'h2020;
    rom[45] = 16'h2020;
    rom[46] = 16'h2020;
    rom[49] = 16'h0200;
    rom[51] = 16'h0278;
    rom[53] = 16'h0003;
    rom[64] = 16'h0003;
    rom[80] = 16'h003E;
    rom[82] = 16'h0214;
    rom[93] = 16'h407B;   // the master's value
    rom[256] = 16'h8005;
    rom[257] = 16'h2100;
    rom[258] = 16'h001F;
    rom[260] = 16'h454E;
    rom[261] = 16'h2043;
    rom[262] = 16'h2020;
    rom[263] = 16'h2020;
    rom[264] = 16'h4443;
    rom[265] = 16'h522D;
    rom[266] = 16'h4D4F;
    rom[267] = 16'h4420;
    rom[268] = 16'h4952;
    rom[269] = 16'h4556;
    rom[270] = 16'h393A;
    rom[271] = 16'h2038;
    rom[272] = 16'h2E31;
    rom[273] = 16'h2030;
    rom[512] = 16'h0601;
    rom[517] = 16'hFF37;
    rom[520] = 16'h060D;
    rom[522] = 16'h3C00;
    rom[523] = 16'h4B00;
    rom[525] = 16'h0F00;
    rom[526] = 16'hFFFF;
    rom[527] = 16'hFFFF;
    rom[528] = 16'h0E0E;
    rom[529] = 16'h0004;
    rom[531] = 16'h4B00;
    rom[532] = 16'hFF01;
    rom[533] = 16'hFF02;
    rom[537] = 16'h0002;
    rom[539] = 16'hFFFF;
    rom[540] = 16'hFF0F;
    rom[541] = 16'hFF0F;
    rom[545] = 16'hFF37;
    rom[548] = 16'h060D;
    rom[550] = 16'h3C00;
    rom[551] = 16'h4B00;
    rom[553] = 16'h0F00;
    rom[554] = 16'hFFFF;
    rom[555] = 16'hFFFF;
    rom[556] = 16'h0E0E;
    rom[557] = 16'h0004;
    rom[559] = 16'h4B00;
    rom[560] = 16'hFF01;
    rom[561] = 16'hFF02;
    rom[565] = 16'h0002;
    rom[567] = 16'hFFFF;
    rom[568] = 16'hFF0F;
    rom[569] = 16'hFF0F;
    rom[572] = 16'h122A;
    rom[574] = 16'h6571;
    rom[575] = 16'h0729;
    rom[576] = 16'h060D;
    rom[578] = 16'h3C00;
    rom[579] = 16'h4B00;
    rom[581] = 16'h0F00;
    rom[582] = 16'hFFFF;
    rom[583] = 16'hFFFF;
    rom[584] = 16'h0E0E;
    rom[585] = 16'h0004;
    rom[587] = 16'h4B00;
    rom[588] = 16'hFF01;
    rom[589] = 16'hFF02;
    rom[593] = 16'h0002;
    rom[595] = 16'hFFFF;
    rom[596] = 16'hFF0F;
    rom[597] = 16'hFF0F;
    rom[600] = 16'h122A;
    rom[602] = 16'h6571;
    rom[603] = 16'h0729;
    rom[604] = 16'hC202;
    rom[605] = 16'hFF00;
    rom[606] = 16'h8000;
    rom[607] = 16'hC202;
    rom[609] = 16'h0F00;
    rom[610] = 16'hFFFF;
    rom[611] = 16'hFFFF;
    rom[612] = 16'h0E0E;
    rom[613] = 16'h0004;
    rom[615] = 16'h4B00;
    rom[616] = 16'hFF01;
    rom[617] = 16'hFF02;
    rom[621] = 16'h0002;
    rom[623] = 16'hFFFF;
    rom[624] = 16'hFF0F;
    rom[625] = 16'hFF0F;
    rom[628] = 16'h122A;
    rom[630] = 16'h6571;
    rom[631] = 16'h0729;
    rom[632] = 16'hC202;
    rom[633] = 16'hFF00;
    rom[634] = 16'h8000;
    rom[635] = 16'hC202;
    rom[640] = 16'h0E0E;
    rom[641] = 16'h0004;
    rom[643] = 16'h4B00;
    rom[644] = 16'hFF01;
    rom[645] = 16'hFF02;
    rom[649] = 16'h0002;
    rom[651] = 16'hFFFF;
    rom[652] = 16'hFF0F;
    rom[653] = 16'hFF0F;
    rom[656] = 16'h122A;
    rom[658] = 16'h6571;
    rom[659] = 16'h0729;
    rom[660] = 16'hC202;
    rom[661] = 16'hFF00;
    rom[662] = 16'h8000;
    rom[663] = 16'hC202;
    rom[670] = 16'hC202;
    rom[671] = 16'h0200;
    rom[673] = 16'h0002;
    rom[675] = 16'hFFFF;
    rom[676] = 16'hFF0F;
    rom[677] = 16'hFF0F;
    rom[680] = 16'h122A;
    rom[682] = 16'h6571;
    rom[683] = 16'h0729;
    rom[684] = 16'hC202;
    rom[685] = 16'hFF00;
    rom[686] = 16'h8000;
    rom[687] = 16'hC202;
    rom[694] = 16'hC202;
    rom[695] = 16'h0200;
    rom[697] = 16'hC202;
    rom[700] = 16'h100F;
    rom[702] = 16'h1811;
    rom[704] = 16'h122A;
    rom[706] = 16'h6571;
    rom[707] = 16'h0729;
    rom[708] = 16'hC202;
    rom[709] = 16'hFF00;
    rom[710] = 16'h8000;
    rom[711] = 16'hC202;
    rom[718] = 16'hC202;
    rom[719] = 16'h0200;
    rom[721] = 16'hC202;
    rom[724] = 16'h100F;
    rom[726] = 16'h1811;
    rom[732] = 16'h100F;
    rom[740] = 16'hC202;
    rom[741] = 16'h0200;
    rom[743] = 16'hC202;
    rom[746] = 16'h100F;
    rom[748] = 16'h1811;
    rom[754] = 16'h100F;
    rom[768] = 16'h100F;
    rom[770] = 16'h1811;
    rom[776] = 16'h100F;
    rom[800] = 16'h100F;
    rom[832] = 16'h0601;
    rom[836] = 16'h060D;
    rom[838] = 16'h3C00;
    rom[839] = 16'h4B00;
    rom[840] = 16'h0E0E;
    rom[841] = 16'h0004;
    rom[843] = 16'h4B00;
    rom[844] = 16'hFF01;
    rom[845] = 16'hFF02;
    rom[848] = 16'h122A;
    rom[850] = 16'h6571;
    rom[851] = 16'h0729;
    rom[852] = 16'hC202;
    rom[853] = 16'hFF00;
    rom[854] = 16'h8000;
    rom[855] = 16'hC202;
    rom[862] = 16'hC202;
    rom[863] = 16'h0200;
    rom[865] = 16'hFF37;
    rom[869] = 16'h0F00;
    rom[870] = 16'hFFFF;
    rom[871] = 16'hFFFF;
    rom[873] = 16'h0002;
    rom[875] = 16'hFFFF;
    rom[876] = 16'hFF0F;
    rom[877] = 16'hFF0F;
    rom[884] = 16'hC202;
    rom[885] = 16'h0200;
    rom[887] = 16'hC202;
    rom[890] = 16'h100F;
    rom[892] = 16'h1811;
  end

  // Power-up init keeps cycle-0 read output deterministic without output-port init.
  /* verilator lint_off PROCASSINIT */
  reg [15:0] rom_q = 16'd0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) rom_q <= rom[addr];
  assign q = rom_q;
endmodule

`default_nettype wire
