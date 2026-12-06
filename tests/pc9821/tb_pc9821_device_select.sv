`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DEVICE_SELECT: Every one of the 65,536 port addresses gets the device-bus select vector the decode it replaced produced, plus the PC-9801-118 game port: the whole 10-bit vector is compared against a fixture of the addresses that assert.

module tb_pc9821_device_select;

  // ==== DUT ====
  reg  [15:0] addr;
  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs, ata_cs,
       opna_cs, pcm_cs, gameport_cs, gdc_cs;
  wire mpu_cs;
  wire sdph_cs;
  wire dev_bus_cs;
  wire spb = 1'b0;   // the PC-9801-86 decode; the Speak Board's is tb_pc9821_spb_ports
  wire [9:0] mask = {gameport_cs, pcm_cs, pic_master_cs, pic_slave_cs, pit_cs,
                     interrupt_cs, cal_cs, kbd_cs, ata_cs, opna_cs};
  wire [10:0] mask_full = {mpu_cs, mask};

  pc9821_device_select #(.GAMEPORT_118(1'b1)) dut (.*);

  // ==== THE SAME DECODE WITH THE MPU-PC98II PRESENT ====
  wire pic_master_cs_on, pic_slave_cs_on, pit_cs_on, interrupt_cs_on, cal_cs_on, kbd_cs_on,
       ata_cs_on, opna_cs_on, pcm_cs_on, gameport_cs_on, gdc_cs_on, mpu_cs_on, dev_bus_cs_on;
  wire [9:0] mask_on = {gameport_cs_on, pcm_cs_on, pic_master_cs_on, pic_slave_cs_on, pit_cs_on,
                        interrupt_cs_on, cal_cs_on, kbd_cs_on, ata_cs_on, opna_cs_on};
  pc9821_device_select #(.MPU_EN(1'b1), .GAMEPORT_118(1'b1)) dut_on (
      .addr(addr),
      .pic_master_cs(pic_master_cs_on), .pic_slave_cs(pic_slave_cs_on), .pit_cs(pit_cs_on),
      .interrupt_cs(interrupt_cs_on), .cal_cs(cal_cs_on), .kbd_cs(kbd_cs_on),
      .ata_cs(ata_cs_on), .opna_cs(opna_cs_on), .pcm_cs(pcm_cs_on),
      .gameport_cs(gameport_cs_on), .mpu_cs(mpu_cs_on), .sdph_cs(), .dev_bus_cs(dev_bus_cs_on),
      .gdc_cs(gdc_cs_on)
  );

  // ==== THE SAME DECODE WITH THE SDRAM PHASE INSTRUMENT (a test-only build) ====
  wire pic_master_cs_sp, pic_slave_cs_sp, pit_cs_sp, interrupt_cs_sp, cal_cs_sp, kbd_cs_sp,
       ata_cs_sp, opna_cs_sp, pcm_cs_sp, gameport_cs_sp, gdc_cs_sp, mpu_cs_sp, dev_bus_cs_sp,
       sdph_cs_sp;
  wire [10:0] mask_sp = {mpu_cs_sp, gameport_cs_sp, pcm_cs_sp, pic_master_cs_sp, pic_slave_cs_sp,
                         pit_cs_sp, interrupt_cs_sp, cal_cs_sp, kbd_cs_sp, ata_cs_sp, opna_cs_sp};
  pc9821_device_select #(.SDRAM_PHASE_DYN(1'b1), .GAMEPORT_118(1'b1)) dut_sp (
      .addr(addr),
      .pic_master_cs(pic_master_cs_sp), .pic_slave_cs(pic_slave_cs_sp), .pit_cs(pit_cs_sp),
      .interrupt_cs(interrupt_cs_sp), .cal_cs(cal_cs_sp), .kbd_cs(kbd_cs_sp),
      .ata_cs(ata_cs_sp), .opna_cs(opna_cs_sp), .pcm_cs(pcm_cs_sp),
      .gameport_cs(gameport_cs_sp), .mpu_cs(mpu_cs_sp), .sdph_cs(sdph_cs_sp),
      .dev_bus_cs(dev_bus_cs_sp), .gdc_cs(gdc_cs_sp)
  );
  integer sdph_hits;

  // Port attach tables: NP2kai io/i8259.c (0x00/02/08/0A), io/calendar.c, io/i8253.c, cbus/ideio.c:2009-2012/2043-2046,
  // cbus/board118.c:821-822; machine captures docs/probes/PORTS.TXT (0x0188-0x018E, 0x0640-0x064E, `0740 0F ... 074A 0F`, 0xA462-0xA46E);
  // NP2kai attaches only 0x74C/0x74E of the 0x0740 mirror.
  localparam [15:0] fixture_addr [0:69] = {
    16'h0000, 16'h0002, 16'h0008, 16'h000A, 16'h0020, 16'h0022, 16'h0041, 16'h0043,
    16'h0071, 16'h0073, 16'h0075, 16'h0077, 16'h0128, 16'h0188, 16'h018A, 16'h018C,
    16'h018E, 16'h0430, 16'h0432, 16'h0433, 16'h0435, 16'h0640, 16'h0641, 16'h0642,
    16'h0643, 16'h0644, 16'h0645, 16'h0646, 16'h0647, 16'h0648, 16'h0649, 16'h064A,
    16'h064B, 16'h064C, 16'h064D, 16'h064E, 16'h0740, 16'h0741, 16'h0742, 16'h0743,
    16'h0744, 16'h0745, 16'h0746, 16'h0747, 16'h0748, 16'h0749, 16'h074A, 16'h074B,
    16'h074C, 16'h074D, 16'h074E, 16'h1480, 16'h1481, 16'h1482, 16'h1483, 16'h1484,
    16'h1485, 16'h1486, 16'h1487, 16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF, 16'h0A462,
    16'h0A464, 16'h0A466, 16'h0A468, 16'h0A46A, 16'h0A46C, 16'h0A46E
  };
  localparam [9:0] fixture_mask [0:69] = {
    10'h0090, 10'h0090, 10'h0050, 10'h0050, 10'h0008, 10'h0008, 10'h0004, 10'h0004,
    10'h0030, 10'h0030, 10'h0030, 10'h0030, 10'h0008, 10'h0001, 10'h0001, 10'h0001,
    10'h0001, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002,
    10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002,
    10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002,
    10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002, 10'h0002,
    10'h0002, 10'h0002, 10'h0002, 10'h0200, 10'h0200, 10'h0200, 10'h0200, 10'h0200,
    10'h0200, 10'h0200, 10'h0200, 10'h0030, 10'h0030, 10'h0030, 10'h0030, 10'h0100,
    10'h0100, 10'h0100, 10'h0100, 10'h0100, 10'h0100, 10'h0100
  };

  localparam integer NFIX = 70;
  // ==== THE DEVICE-BUS CLAIM: THE OLD iobus LIST, VERBATIM ====
  localparam integer NDEV_MPU = 85;
  localparam integer NDEV_BASE = 83;
  localparam [15:0] dev_bus_fixture [0:84] = {
    16'h0000, 16'h0002, 16'h0008, 16'h000A, 16'h0020, 16'h0022, 16'h0041, 16'h0043,
    16'h0060, 16'h0062, 16'h0064, 16'h0068, 16'h006A, 16'h006E, 16'h0070, 16'h0071,
    16'h0072, 16'h0073, 16'h0074, 16'h0075, 16'h0076, 16'h0077, 16'h0078, 16'h007A,
    16'h007C, 16'h007E, 16'h00A0, 16'h00A1, 16'h00A2, 16'h00A3, 16'h00A4, 16'h00A5,
    16'h00A6, 16'h00A8, 16'h00A9, 16'h00AA, 16'h00AC, 16'h00AE, 16'h0128, 16'h0188,
    16'h018A, 16'h018C, 16'h018E, 16'h0430, 16'h0432, 16'h0433, 16'h0435, 16'h0640,
    16'h0641, 16'h0642, 16'h0644, 16'h0646, 16'h0648, 16'h064A, 16'h064C, 16'h064E,
    16'h0740, 16'h0742, 16'h0744, 16'h0746, 16'h0748, 16'h074A, 16'h074C, 16'h074E,
    16'h1480, 16'h1481, 16'h1482, 16'h1483, 16'h1484, 16'h1485, 16'h1486, 16'h1487,
    16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF, 16'h0A462, 16'h0A464, 16'h0A466, 16'h0A468,
    16'h0A46A, 16'h0A46C, 16'h0A46E, 16'hE0D0, 16'hE0D2
  };
  // The MPU-PC98II's two ports, NP2kai cbus/mpu98ii.c:1177-1179 (the card's base and base|2).
  localparam [15:0] MPU_ADDR_0 = 16'hE0D0;
  localparam [15:0] MPU_ADDR_2 = 16'hE0D2;

  integer i, k;
  reg [9:0] exp;
  integer asserts;
  reg        exp_dev_base, exp_dev_mpu;
  reg        ata_only_lane;
  integer    hot;

  // ==== CHECKS ====
  initial begin
    asserts = 0;
    sdph_hits = 0;
    for (i = 0; i < 65536; i = i + 1) begin
      addr = i[15:0];
      #1;
      exp = 10'd0;
      for (k = 0; k < NFIX; k = k + 1)
        if (fixture_addr[k] == addr) exp = fixture_mask[k];
      if (mask != 10'd0) begin
        asserts = asserts + 1;
        $display("ASSERT addr=%04x mask=%03x", addr, mask);
      end
      if (mask_full !== {1'b0, exp})
        $fatal(1, "port %04x selects %03x, the decode this module replaced selected %03x", addr, mask_full, {1'b0, exp});
      if (gdc_cs !== (exp == 10'd0))
        $fatal(1, "port %04x: gdc_cs=%b with select vector %02x", addr, gdc_cs, exp);

      exp_dev_base = 1'b0;
      exp_dev_mpu  = 1'b0;
      for (k = 0; k < NDEV_MPU; k = k + 1)
        if (dev_bus_fixture[k] == addr) begin
          exp_dev_mpu = 1'b1;
          if (k < NDEV_BASE) exp_dev_base = 1'b1;
        end
      if (dev_bus_cs !== exp_dev_base)
        $fatal(1, "port %04x: dev_bus_cs=%b, the pre-claim bus list says %b",
               addr, dev_bus_cs, exp_dev_base);
      if (dev_bus_cs_on !== exp_dev_mpu)
        $fatal(1, "port %04x: dev_bus_cs with MPU_EN 1 = %b, the pre-claim bus list says %b",
               addr, dev_bus_cs_on, exp_dev_mpu);
      ata_only_lane = (((addr[15:4] == 12'h064) && (addr[3:0] != 4'hF) &&
                        (addr[3:1] != 3'b000)) ||
                       ((addr[15:4] == 12'h074) && (addr[3:0] != 4'hF))) && addr[0];
      if ((pic_master_cs || pic_slave_cs || pit_cs || cal_cs || kbd_cs || ata_cs ||
           opna_cs || pcm_cs || gameport_cs || mpu_cs) && !dev_bus_cs && !ata_only_lane)
        $fatal(1, "port %04x: a chip select asserts but the device bus does not claim the port",
               addr);
      if (ata_only_lane && !ata_cs)
        $fatal(1, "port %04x: the recorded ata_cs-only lane lost its chip select", addr);
      hot = pic_master_cs + pic_slave_cs + pit_cs + cal_cs + kbd_cs + ata_cs + opna_cs +
            pcm_cs + gameport_cs + mpu_cs;
      if (hot > 1)
        $fatal(1, "port %04x: %0d chip selects assert at once", addr, hot);
      if (interrupt_cs !== (pic_master_cs | pic_slave_cs | pit_cs))
        $fatal(1, "port %04x: interrupt_cs is not the 8259/PIT OR", addr);

      // NP2kai hangs 0x1E8E on its IDE block (cbus/ideio.c ideio_o1e8e); docs/probes/SHADOWW.TXT, R10.TXT: reads FE.
      if (addr == 16'h1E8E) begin
        if (ata_cs !== 1'b0 || mask_full !== 11'd0 || dev_bus_cs !== 1'b0)
          $fatal(1, "port 1e8e: a device select (ata_cs=%b vector=%03x dev_bus=%b) claims the port pc9821_iobus answers itself",
                 ata_cs, mask_full, dev_bus_cs);
      end

      if (sdph_cs !== 1'b0)
        $fatal(1, "port %04x: sdph_cs asserts with SDRAM_PHASE_DYN 0", addr);
      if ((addr == 16'h5FF0) || (addr == 16'h5FF2)) begin
        sdph_hits = sdph_hits + 1;
        if (mask_full != 11'd0 || !gdc_cs || dev_bus_cs)
          $fatal(1, "port %04x: the SDRAM phase port is not otherwise unclaimed in the base decode", addr);
        if (sdph_cs_sp !== 1'b1 || mask_sp != 11'd0 || gdc_cs_sp !== 1'b0 || dev_bus_cs_sp !== 1'b1)
          $fatal(1, "port %04x: the SDRAM phase select is not alone on the bus", addr);
      end
      else if (sdph_cs_sp !== 1'b0 || mask_sp !== mask_full || gdc_cs_sp !== gdc_cs ||
               dev_bus_cs_sp !== dev_bus_cs)
        $fatal(1, "port %04x: adding the SDRAM phase instrument changed the decode", addr);

      if ((addr == MPU_ADDR_0) || (addr == MPU_ADDR_2)) begin
        if (mpu_cs_on !== 1'b1)
          $fatal(1, "port %04x: the MPU-PC98II select does not assert", addr);
        if (mask_on != 10'd0)
          $fatal(1, "port %04x: the MPU-PC98II select is not alone (%03x)", addr, mask_on);
        if (gdc_cs_on !== 1'b0)
          $fatal(1, "port %04x: the MPU-PC98II port still selects the GDC", addr);
      end
      else begin
        if (mpu_cs_on !== 1'b0)
          $fatal(1, "port %04x: the MPU-PC98II select asserts off its two ports", addr);
        if (mask_on !== mask)
          $fatal(1, "port %04x: adding the MPU-PC98II changed the base select vector", addr);
        if (gdc_cs_on !== gdc_cs)
          $fatal(1, "port %04x: adding the MPU-PC98II changed gdc_cs", addr);
      end
    end
    if (sdph_hits != 2)
      $fatal(1, "the SDRAM phase instrument's two ports were checked %0d times", sdph_hits);
    if (asserts != NFIX)
      $fatal(1, "%0d addresses assert a device select, the fixture lists %0d", asserts, NFIX);
    $display("DEVICE-SELECT swept=65536 asserting=%0d fixture=%0d mpu=2 devbus=85",
             asserts, NFIX);
    // ==== VERDICT ====
    $display("TB_PC9821_DEVICE_SELECT: PASS");
    $finish;
  end

  initial begin
    #1_000_000;
    $fatal(1, "the device-select bench did not finish in 1 ms of simulated time");
  end

endmodule
