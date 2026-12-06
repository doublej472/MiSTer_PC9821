// SPAN: src/pc9821/core/pc9821_device_select.sv | assign pic_master_cs = | gameport_cs || mpu_cs || sdph_cs);
// SPAN: src/pc9821/core/pc9821_system.sv | assign device_io_dout = | ({8{gdc_cs}} & gdc_io_dout);
// PLANT: assign kbd_cs = (addr == 16'h0041) || (addr == 16'h0043); => assign kbd_cs = (addr == 16'h0041) || (addr == 16'h0043) || (addr == 16'h0020);
// PLANT: ({8{mpu_cs}} & mpu_io_dout) | => ({8{1'b1}} & mpu_io_dout) |
// Equivalence: pc9821_system one-hot device read byte against the priority chain it replaced.
module m(input [15:0] addr, input MPU_EN, SDRAM_PHASE_DYN, GAMEPORT_118,
         input [7:0] interrupt_io_dout, kbd_io_dout, cd_io_dout, ata_io_dout, ide_433_cd,
         input [7:0] cal_io_dout, opna_io_dout, pcm86_io_dout, gameport_io_dout, mpu_io_dout,
         input [7:0] sdph_io_dout, gdc_io_dout,
         input cd_io_own,
         output mismatch);
  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs, ata_cs, opna_cs, pcm_cs,
       gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire [7:0] device_io_dout;
  // SPAN-HERE
  // SPAN-HERE
  wire [7:0] o_device_io_dout = interrupt_cs ? interrupt_io_dout :
                        kbd_cs       ? kbd_io_dout       :
                        ata_cs       ? (cd_io_own ? cd_io_dout : (ata_io_dout | ide_433_cd)) :
                        cal_cs       ? cal_io_dout       :
                        opna_cs      ? opna_io_dout      :
                        pcm_cs       ? pcm86_io_dout     :
                        gameport_cs  ? gameport_io_dout  :
                        mpu_cs       ? mpu_io_dout       :
                        sdph_cs      ? sdph_io_dout      : gdc_io_dout;
  assign mismatch = device_io_dout != o_device_io_dout;
endmodule
