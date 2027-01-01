// Pure combinational PC-9821 I/O port address decoder.
//
// Port-group contract:
// 1. Clock/reset: none (purely combinational, 0-cycle decode).
// 2. Handshake: none — every `*_cs` output reflects `addr[15:0]` and `spb` in the same cycle.
// 3. Mode / decode asymmetry:
//    - `spb = 1` (Speak Board mode) disables `pcm_cs` (forced `0` for all addresses).
//    - `interrupt_cs` is the union `pic_master_cs | pic_slave_cs | pit_cs`.
//    - `gdc_cs` is the catch-all complement of all named top-level device selects (`interrupt_cs`, `kbd_cs`,
//      `ata_cs`, `cal_cs`, `opna_cs`, `pcm_cs`, `gameport_cs`, `mpu_cs`, `sdph_cs`); `dev_bus_cs` is the
//      explicit device-bus subset (those named selects with `ata_bus_cs` in place of `ata_cs`, plus internal
//      `gdc_text_cs`, `pit_window_cs`, `grcg_cs`, and `cg_cs`).
//    - `ata_bus_cs` (inside `dev_bus_cs`) excludes odd bytes on `0x064x` other than `0x0641` and all odd
//      bytes on `0x074x`, while `ata_cs` includes `0x0640..0x064E`, `0x0740..0x074E`, and `0x0430/2/3/5`.
//    - `sdph_cs` decodes optional dynamic SDRAM phase-control ports `0x5FF0`/`0x5FF2` when
//      `SDRAM_PHASE_DYN = 1`; `gameport_cs` (`0x1480..0x1487`) is gated by `GAMEPORT_118`; `mpu_cs`
//      (`0xE0D0`, `0xE0D2`) is gated by `MPU_EN`.
// 4. Packing / valid ranges: full 16-bit `addr[15:0]` range is valid; all `*_cs` outputs are active-high.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_device_select #(
    parameter MPU_EN = 1'b0,
    parameter SDRAM_PHASE_DYN = 1'b0,
    // NP2kai attaches the -118's game port only with that board (cbus/board118.c `iocore_attachinp(0x1480+i,
    // gameport_i1480);`). The Xe10 reads open bus there (docs/probes/JOY.TXT).
    parameter GAMEPORT_118 = 1'b0
) (
    input  [15:0] addr,
    // The Speak Board has no 86-PCM: NP2kai cbus/boardspb.c binds no pcm86io ports.
    input         spb,

    output wire pic_master_cs,
    output wire pic_slave_cs,
    output wire pit_cs,
    output wire interrupt_cs,
    output wire cal_cs,
    output wire kbd_cs,
    output wire ata_cs,
    output wire opna_cs,
    output wire pcm_cs,
    // All eight addresses alike (NP2kai cbus/board118.c:860-866).
    output wire gameport_cs,
    // Data and status ports (NP2kai cbus/mpu98ii.c:1200 `port = mpu98.port`, :1203 `port |= 2`).
    output wire mpu_cs,
    // 0x5FF0/0x5FF2 are in neither NP2kai's nor MAME's PC-9821 port map.
    output wire sdph_cs,
    output wire dev_bus_cs,
    output wire gdc_cs
);
  assign pic_master_cs = (addr == 16'h0000) || (addr == 16'h0002);
  assign pic_slave_cs = (addr == 16'h0008) || (addr == 16'h000A);
  assign pit_cs = ((addr[15:3] == 13'h000E) || (addr[15:3] == 13'h07FB)) && addr[0];
  assign interrupt_cs = pic_master_cs || pic_slave_cs || pit_cs;
  assign cal_cs = (addr == 16'h0020) || (addr == 16'h0022) || (addr == 16'h0128);
  assign kbd_cs = (addr == 16'h0041) || (addr == 16'h0043);
  assign ata_cs = (addr == 16'h0430) || (addr == 16'h0432) ||
                  (addr == 16'h0433) || (addr == 16'h0435) ||
                  ((addr[15:4] == 12'h064) && (addr[3:0] != 4'hF)) ||
                  ((addr[15:4] == 12'h074) && (addr[3:0] != 4'hF));
  assign opna_cs = (addr == 16'h0188) || (addr == 16'h018A) ||
                   (addr == 16'h018C) || (addr == 16'h018E);
  assign pcm_cs = !spb &&
                  ((addr == 16'hA462) || (addr == 16'hA464) ||
                   (addr == 16'hA466) || (addr == 16'hA468) ||
                   (addr == 16'hA46A) || (addr == 16'hA46C) ||
                   (addr == 16'hA46E));
  assign gameport_cs = GAMEPORT_118 && (addr[15:3] == 13'h0290);
  // MAME maps 0xE0D0-0xE0D3 (pc9821.cpp:774); NP2kai attaches two ports, as here.
  assign mpu_cs = MPU_EN && ((addr == 16'hE0D0) || (addr == 16'hE0D2));
  assign sdph_cs = SDRAM_PHASE_DYN && ((addr == 16'h5FF0) || (addr == 16'h5FF2));
  assign gdc_cs = !(interrupt_cs || kbd_cs || ata_cs || cal_cs || opna_cs || pcm_cs ||
                    gameport_cs || mpu_cs || sdph_cs);

  wire gdc_text_cs, pit_window_cs, grcg_cs, cg_cs, ata_bus_cs;
  assign gdc_text_cs = (addr[15:8] == 8'h00) && (addr[7:4] == 4'h6) && !addr[0] &&
                       (addr[3:1] != 3'b011) && (addr[3:1] != 3'b110);
  assign pit_window_cs = (addr[15:3] == 13'h000E) && !addr[0];
  assign grcg_cs = (addr[15:3] == 13'h000F) && !addr[0];
  assign cg_cs = (addr[15:4] == 12'h000A) &&
                 ((addr[3:0] <= 4'h6) || !addr[0] || (addr[3:0] == 4'h9));
  assign ata_bus_cs = ata_cs &&
                      !(addr[0] && (addr[15:4] == 12'h064) && (addr[3:1] != 3'b000)) &&
                      !(addr[0] && (addr[15:4] == 12'h074));
  assign dev_bus_cs = interrupt_cs || kbd_cs || cal_cs || ata_bus_cs || opna_cs || pcm_cs ||
                      gameport_cs || mpu_cs || sdph_cs || gdc_text_cs || pit_window_cs ||
                      grcg_cs || cg_cs;
endmodule

`default_nettype wire
