`default_nettype none

module pc9821_device_select #(
    parameter MPU_EN = 1'b0,
    parameter SDRAM_PHASE_DYN = 1'b0,
    // -118 game port 0x1480-0x1487: NP2kai attaches it only with that board (cbus/board118.c `iocore_attachinp(0x1480+i, gameport_i1480);`).
    // The Xe10 reads open bus there (docs/probes/JOY.TXT); 0 makes gameport_cs constant 0.
    parameter GAMEPORT_118 = 1'b0
) (
    input  [15:0] addr,
    // The Speak Board has no 86-PCM: NP2kai cbus/boardspb.c binds no pcm86io ports, so they
    // fall to the unattached default (io/iocore.c definp8 `return(0xff);`).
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
    // The card answers all eight addresses alike: NP2kai cbus/board118.c:816-822.
    output wire gameport_cs,
    // MPU-PC98II ports at `port` and `port | 2`: NP2kai cbus/mpu98ii.c:1177-1179.
    output wire mpu_cs,
    // 0x5FF0/0x5FF2 are named by neither NP2kai's nor MAME's PC-9821 port map.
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
                    ((addr == 16'h0A462) || (addr == 16'h0A464) ||
                     (addr == 16'h0A466) || (addr == 16'h0A468) ||
                     (addr == 16'h0A46A) || (addr == 16'h0A46C) ||
                     (addr == 16'h0A46E));
    assign gameport_cs = GAMEPORT_118 && (addr[15:3] == 13'h0290);
    // MAME's map lists the window 0xE0D0-0xE0D3 (pc9821.cpp:768); NP2kai attaches two ports, as here.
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
