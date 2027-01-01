// Pure combinational I/O device read-data mux, wait/hold combiner, narrowed IDE sub-select
// decoder, and GDC/GRCG write-strobe decoder.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Pure combinational logic (no clock, no reset, zero registers, zero added latency).
// 2. Handshake & Port Groups:
//    - `device_io_wr` is a 1-cycle active-high write commit pulse (gating pulse-sensitive
//      `gdc_vsync_arm` and `grcg_port_we`).
//    - `device_io_addr[15:0]`, chip selects (`interrupt_cs`, `kbd_cs`, `ata_cs`, `cal_cs`,
//      `opna_cs`, `pcm_cs`, `gameport_cs`, `mpu_cs`, `sdph_cs`, `gdc_cs`), `*_io_dout[7:0]`,
//      `cd_io_own`, `cd_irq`, and wait/hold inputs (`opna_rd_wait`, `opna_rd_hold`,
//      `opna_wr_wait`, `pcm86_wr_wait`, `cg_rd_hold`) are held levels during the active cycle.
//    - Chip selects must be mutually exclusive (`$onehot0`, enforced by sim-only `$fatal`);
//      `device_io_dout` OR-reduces the masked read buses (0x00 when no CS is asserted).
// 3. Latency & Per-Output Mapping:
//    - 0-cycle combinational latency on all outputs; no mode asymmetry.
//    - Calendar muxes `0x0022` (`cal_mode_dout`), `0x0128` (`cal_tick_dout`), else `0xFF`.
//    - GDC muxes `0xA0`/`0xA2` (`gdc2_io_dout`), `0xA1`/`0xA3`/`0xA5`/`0xA9` (`cg_io_dout`),
//      and all other `gdc_cs` addresses (`crtc_io_dout`).
//    - IDE overlays `cd_io_dout` when `cd_io_own`, else `ata_io_dout` ORed with `cd_irq` at
//      port `0x0433` bit 1 (qemu-pc98 hw/ide/pc98-ide.c:203).
//    - Wait/hold mapping:
//      * `device_rd_wait = gdc_cs || (opna_cs && opna_rd_wait)`
//      * `device_rd_hold = (gdc_cs && addr[7:0]==8'hA9 && cg_rd_hold) || (opna_cs && opna_rd_hold)`
//      * `device_wr_wait = (opna_cs && opna_wr_wait) || (pcm_cs && addr[3:1]==3'b110 && pcm86_wr_wait)`
// 4. Packing & Narrowed Select Encodings:
//    - `ata_tf_sel`: `ata_cs && addr[9:8]==2'b10 && (!addr[0] || addr[3:0]==4'h1)` (`0x0640..0x064E`
//      even plus `0x0641`); `ata_tf_reg[3:0] = addr[3:0]`.
//    - `ata_ctl_sel`: `ata_cs && addr[9:8]==2'b11 && !addr[0]` (`0x074x` even); `ata_ctl_addr[1:0]`
//      is `0` (`0x074C`), `1` (`0x074E`), or `2` (other `0x074x`). `atapi_ctl_sel` is
//      `ata_ctl_sel && !ata_ctl_addr[1]`; `atapi_ctl_addr = addr[1]`.
//    - `ata_aux_sel`: `ata_cs && !addr[9]` (`0x043x`); `ata_aux_reg[1:0]` encodes `addr[2:0]`:
//      `0` -> `0x0430`, `1` -> `0x0432`, `2` -> `0x0433`, `3` -> other.
//    - `gdc_vsync_arm` fires on `device_io_wr && gdc_cs && (addr == 16'h0064)` (NP2kai gdc_o64);
//      `grcg_port_we` fires on `device_io_wr && (addr == 16'h007C || addr == 16'h007E)`.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_io_mux (
    input  wire [15:0] device_io_addr,
    input  wire        device_io_wr,

    input  wire        interrupt_cs,
    input  wire        kbd_cs,
    input  wire        ata_cs,
    input  wire        cal_cs,
    input  wire        opna_cs,
    input  wire        pcm_cs,
    input  wire        gameport_cs,
    input  wire        mpu_cs,
    input  wire        sdph_cs,
    input  wire        gdc_cs,

    input  wire [7:0]  interrupt_io_dout,
    input  wire [7:0]  kbd_io_dout,
    input  wire [7:0]  ata_io_dout,
    input  wire [7:0]  cd_io_dout,
    input  wire        cd_io_own,
    input  wire        cd_irq,
    input  wire [7:0]  cal_mode_dout,
    input  wire [7:0]  cal_tick_dout,
    input  wire [7:0]  opna_io_dout,
    input  wire [7:0]  pcm86_io_dout,
    input  wire [7:0]  gameport_io_dout,
    input  wire [7:0]  mpu_io_dout,
    input  wire [7:0]  sdph_io_dout,
    input  wire [7:0]  crtc_io_dout,
    input  wire [7:0]  cg_io_dout,
    input  wire [7:0]  gdc2_io_dout,

    input  wire        opna_rd_wait,
    input  wire        opna_rd_hold,
    input  wire        opna_wr_wait,
    input  wire        pcm86_wr_wait,
    input  wire        cg_rd_hold,

    output wire [7:0]  device_io_dout,
    output wire        device_rd_wait,
    output wire        device_rd_hold,
    output wire        device_wr_wait,
    output wire        gdc_vsync_arm,
    output wire        grcg_port_we,

    output wire        ata_tf_sel,
    output wire [3:0]  ata_tf_reg,
    output wire        ata_ctl_sel,
    output wire [1:0]  ata_ctl_addr,
    output wire        atapi_ctl_sel,
    output wire        atapi_ctl_addr,
    output wire        ata_aux_sel,
    output wire [1:0]  ata_aux_reg
);

  // Calendar mode (0x0022) and tick (0x0128) read mux.
  wire [7:0] cal_io_dout = (device_io_addr == 16'h0022) ? cal_mode_dout :
                           (device_io_addr == 16'h0128) ? cal_tick_dout : 8'hFF;

  // Narrowed IDE task-file, control, and aux selects decoded once from ata_cs + device_io_addr.
  // Under ata_cs, addr[9:8] uniquely selects 0x043x (2'b00), 0x064x (2'b10), or 0x074x (2'b11).
  assign ata_tf_sel     = ata_cs && (device_io_addr[9:8] == 2'b10) &&
                          (!device_io_addr[0] || (device_io_addr[3:0] == 4'h1));
  assign ata_tf_reg     = device_io_addr[3:0];
  assign ata_ctl_sel    = ata_cs && (device_io_addr[9:8] == 2'b11) && !device_io_addr[0];
  assign ata_ctl_addr   = (&device_io_addr[3:2]) ? {1'b0, device_io_addr[1]} : 2'd2;
  assign atapi_ctl_sel  = ata_ctl_sel && !ata_ctl_addr[1];
  assign atapi_ctl_addr = device_io_addr[1];
  assign ata_aux_sel    = ata_cs && !device_io_addr[9];
  assign ata_aux_reg    = (device_io_addr[2:0] == 3'd0) ? 2'd0 :
                          (device_io_addr[2:0] == 3'd2) ? 2'd1 :
                          (device_io_addr[2:0] == 3'd3) ? 2'd2 : 2'd3;

  // 0x0433 bit 1 is bank 1's INTRQ (qemu-pc98 hw/ide/pc98-ide.c:203 `ret = s->irq_levels & 0x03;`).
  wire [7:0] ide_433_cd = {6'd0, cd_irq && ata_aux_sel && (ata_aux_reg == 2'd2), 1'b0};

  // GDC read-data sub-mux: 0xA0/A2 = graphics GDC, 0xA1/A3/A5/A9 = CG, rest = text CRTC.
  wire [7:0] gdc_io_dout =
      ((device_io_addr[7:0] == 8'hA0) || (device_io_addr[7:0] == 8'hA2)) ? gdc2_io_dout :
      ((device_io_addr[7:0] == 8'hA1) || (device_io_addr[7:0] == 8'hA3) ||
       (device_io_addr[7:0] == 8'hA5) || (device_io_addr[7:0] == 8'hA9)) ? cg_io_dout :
      crtc_io_dout;

  assign device_io_dout =
      ({8{interrupt_cs}} & interrupt_io_dout) |
      ({8{kbd_cs}}       & kbd_io_dout) |
      ({8{ata_cs}}       & (cd_io_own ? cd_io_dout : (ata_io_dout | ide_433_cd))) |
      ({8{cal_cs}}       & cal_io_dout) |
      ({8{opna_cs}}      & opna_io_dout) |
      ({8{pcm_cs}}       & pcm86_io_dout) |
      ({8{gameport_cs}}  & gameport_io_dout) |
      ({8{mpu_cs}}       & mpu_io_dout) |
      ({8{sdph_cs}}      & sdph_io_dout) |
      ({8{gdc_cs}}       & gdc_io_dout);

  wire pcm_data_cs = pcm_cs && (device_io_addr[3:1] == 3'b110);
  wire cg_port_rd  = gdc_cs && (device_io_addr[7:0] == 8'hA9);

  assign device_rd_wait = gdc_cs || (opna_cs && opna_rd_wait);
  assign device_rd_hold = (cg_port_rd && cg_rd_hold) || (opna_cs && opna_rd_hold);
  assign device_wr_wait = (opna_cs && opna_wr_wait) || (pcm_data_cs && pcm86_wr_wait);

  // Port 0x64 arms one VSYNC interrupt (NP2kai gdc_o64); 0x7C/0x7E write the GRCG.
  assign gdc_vsync_arm = device_io_wr && gdc_cs && (device_io_addr == 16'h0064);
  assign grcg_port_we  = device_io_wr &&
                         ((device_io_addr == 16'h007C) || (device_io_addr == 16'h007E));

  // synthesis translate_off
  wire [9:0] sim_cs_vec = {interrupt_cs, kbd_cs, ata_cs, cal_cs, opna_cs,
                           pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs};
  always @* begin
    if (!$onehot0(sim_cs_vec))
      $fatal(1, "pc9821_io_mux: multiple device chip selects asserted simultaneously (%b)", sim_cs_vec);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
