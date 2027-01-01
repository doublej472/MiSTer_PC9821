`timescale 1ns / 1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_IO_MUX: pure black-box verification of pc9821_io_mux.sv across all 10 device chip-select arms, calendar 0x0022/0x0128/open-bus read mux, IDE 0x0433 bit-1 cd_irq overlay and cd_io_own override, narrowed ATA/ATAPI task-file/control/aux address decoding (0x043x/0x064x/0x074x), GDC 0xA0/A2/A1/A3/A5/A9/CRTC sub-mux, wait/hold combinational gating (GDC, CG 0xA9, OPNA, PCM86 data ports 0xA46C/D vs non-data), and gdc_vsync_arm (0x0064) / grcg_port_we (0x007C/0x007E) write-strobe decodes.

module tb_pc9821_io_mux;
  reg  [15:0] device_io_addr = 16'h0000;
  reg         device_io_wr   = 1'b0;

  reg         interrupt_cs = 1'b0;
  reg         kbd_cs       = 1'b0;
  reg         ata_cs       = 1'b0;
  reg         cal_cs       = 1'b0;
  reg         opna_cs      = 1'b0;
  reg         pcm_cs       = 1'b0;
  reg         gameport_cs  = 1'b0;
  reg         mpu_cs       = 1'b0;
  reg         sdph_cs      = 1'b0;
  reg         gdc_cs       = 1'b0;

  reg  [7:0]  interrupt_io_dout = 8'h11;
  reg  [7:0]  kbd_io_dout       = 8'h22;
  reg  [7:0]  ata_io_dout       = 8'h33;
  reg  [7:0]  cd_io_dout        = 8'h44;
  reg         cd_io_own         = 1'b0;
  reg         cd_irq            = 1'b0;
  reg  [7:0]  cal_mode_dout     = 8'h55;
  reg  [7:0]  cal_tick_dout     = 8'h66;
  reg  [7:0]  opna_io_dout      = 8'h77;
  reg  [7:0]  pcm86_io_dout     = 8'h88;
  reg  [7:0]  gameport_io_dout  = 8'h99;
  reg  [7:0]  mpu_io_dout       = 8'hAA;
  reg  [7:0]  sdph_io_dout      = 8'hBB;
  reg  [7:0]  crtc_io_dout      = 8'hCC;
  reg  [7:0]  cg_io_dout        = 8'hDD;
  reg  [7:0]  gdc2_io_dout      = 8'hEE;

  reg         opna_rd_wait  = 1'b0;
  reg         opna_rd_hold  = 1'b0;
  reg         opna_wr_wait  = 1'b0;
  reg         pcm86_wr_wait = 1'b0;
  reg         cg_rd_hold    = 1'b0;

  wire [7:0]  device_io_dout;
  wire        device_rd_wait;
  wire        device_rd_hold;
  wire        device_wr_wait;
  wire        gdc_vsync_arm;
  wire        grcg_port_we;
  wire        ata_tf_sel;
  wire [3:0]  ata_tf_reg;
  wire        ata_ctl_sel;
  wire [1:0]  ata_ctl_addr;
  wire        atapi_ctl_sel;
  wire        atapi_ctl_addr;
  wire        ata_aux_sel;
  wire [1:0]  ata_aux_reg;

  // ==== DUT ====
  pc9821_io_mux dut (
      .device_io_addr(device_io_addr), .device_io_wr(device_io_wr),
      .interrupt_cs(interrupt_cs), .kbd_cs(kbd_cs), .ata_cs(ata_cs),
      .cal_cs(cal_cs), .opna_cs(opna_cs), .pcm_cs(pcm_cs),
      .gameport_cs(gameport_cs), .mpu_cs(mpu_cs), .sdph_cs(sdph_cs), .gdc_cs(gdc_cs),
      .interrupt_io_dout(interrupt_io_dout), .kbd_io_dout(kbd_io_dout),
      .ata_io_dout(ata_io_dout), .cd_io_dout(cd_io_dout),
      .cd_io_own(cd_io_own), .cd_irq(cd_irq),
      .cal_mode_dout(cal_mode_dout), .cal_tick_dout(cal_tick_dout),
      .opna_io_dout(opna_io_dout), .pcm86_io_dout(pcm86_io_dout),
      .gameport_io_dout(gameport_io_dout), .mpu_io_dout(mpu_io_dout),
      .sdph_io_dout(sdph_io_dout), .crtc_io_dout(crtc_io_dout),
      .cg_io_dout(cg_io_dout), .gdc2_io_dout(gdc2_io_dout),
      .opna_rd_wait(opna_rd_wait), .opna_rd_hold(opna_rd_hold),
      .opna_wr_wait(opna_wr_wait), .pcm86_wr_wait(pcm86_wr_wait), .cg_rd_hold(cg_rd_hold),
      .device_io_dout(device_io_dout), .device_rd_wait(device_rd_wait),
      .device_rd_hold(device_rd_hold), .device_wr_wait(device_wr_wait),
      .gdc_vsync_arm(gdc_vsync_arm), .grcg_port_we(grcg_port_we),
      .ata_tf_sel(ata_tf_sel), .ata_tf_reg(ata_tf_reg),
      .ata_ctl_sel(ata_ctl_sel), .ata_ctl_addr(ata_ctl_addr),
      .atapi_ctl_sel(atapi_ctl_sel), .atapi_ctl_addr(atapi_ctl_addr),
      .ata_aux_sel(ata_aux_sel), .ata_aux_reg(ata_aux_reg)
  );

  integer errors = 0;

  task automatic clear_cs;
    begin
      interrupt_cs = 1'b0; kbd_cs = 1'b0; ata_cs = 1'b0; cal_cs = 1'b0;
      opna_cs = 1'b0; pcm_cs = 1'b0; gameport_cs = 1'b0; mpu_cs = 1'b0;
      sdph_cs = 1'b0; gdc_cs = 1'b0;
      cd_io_own = 1'b0; cd_irq = 1'b0;
      opna_rd_wait = 1'b0; opna_rd_hold = 1'b0; opna_wr_wait = 1'b0;
      pcm86_wr_wait = 1'b0; cg_rd_hold = 1'b0;
      device_io_wr = 1'b0; device_io_addr = 16'h0000;
    end
  endtask

  task automatic chk8(input [7:0] got, input [7:0] want, input string msg);
    begin
      if (got !== want) begin
        $display("FAIL %s: got 0x%02x want 0x%02x", msg, got, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic chk1(input got, input want, input string msg);
    begin
      if (got !== want) begin
        $display("FAIL %s: got %b want %b", msg, got, want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    // 1. No CS -> 0x00, no waits/holds/strobes.
    clear_cs; #1;
    chk8(device_io_dout, 8'h00, "idle dout");
    chk1(device_rd_wait, 1'b0, "idle rd_wait");
    chk1(device_rd_hold, 1'b0, "idle rd_hold");
    chk1(device_wr_wait, 1'b0, "idle wr_wait");
    chk1(gdc_vsync_arm,  1'b0, "idle vsync_arm");
    chk1(grcg_port_we,   1'b0, "idle grcg_we");

    // 2. Each simple CS arm.
    clear_cs; interrupt_cs = 1'b1; #1; chk8(device_io_dout, 8'h11, "interrupt_cs");
    clear_cs; kbd_cs       = 1'b1; #1; chk8(device_io_dout, 8'h22, "kbd_cs");
    clear_cs; opna_cs      = 1'b1; #1; chk8(device_io_dout, 8'h77, "opna_cs");
    clear_cs; pcm_cs       = 1'b1; #1; chk8(device_io_dout, 8'h88, "pcm_cs");
    clear_cs; gameport_cs  = 1'b1; #1; chk8(device_io_dout, 8'h99, "gameport_cs");
    clear_cs; mpu_cs       = 1'b1; #1; chk8(device_io_dout, 8'hAA, "mpu_cs");
    clear_cs; sdph_cs      = 1'b1; #1; chk8(device_io_dout, 8'hBB, "sdph_cs");

    // 3. Calendar sub-mux: 0x0022, 0x0128, and other (0x0020 -> 0xFF).
    clear_cs; cal_cs = 1'b1; device_io_addr = 16'h0022; #1; chk8(device_io_dout, 8'h55, "cal 0022");
    device_io_addr = 16'h0128; #1; chk8(device_io_dout, 8'h66, "cal 0128");
    device_io_addr = 16'h0020; #1; chk8(device_io_dout, 8'hFF, "cal 0020 open");

    // 4. ATA / ATAPI mux & narrowed decode.
    clear_cs; ata_cs = 1'b1; ata_io_dout = 8'h31;
    device_io_addr = 16'h0430; #1;
    chk1(ata_aux_sel, 1'b1, "aux 0430 sel");
    chk1(ata_aux_reg == 2'd0, 1'b1, "aux 0430 reg");
    chk8(device_io_dout, 8'h31, "ata 0430 dout");

    device_io_addr = 16'h0432; #1;
    chk1(ata_aux_reg == 2'd1, 1'b1, "aux 0432 reg");

    device_io_addr = 16'h0433; cd_irq = 1'b1; #1;
    chk1(ata_aux_sel, 1'b1, "aux 0433 sel");
    chk1(ata_aux_reg == 2'd2, 1'b1, "aux 0433 reg");
    chk8(device_io_dout, 8'h33, "ata 0433 cd_irq bit 1 overlay");

    // cd_io_own overrides ata_io_dout | ide_433_cd.
    cd_io_own = 1'b1; #1;
    chk8(device_io_dout, 8'h44, "cd_io_own override");
    cd_io_own = 1'b0; cd_irq = 1'b0;

    // Task-file 0x0640, 0x0641, 0x064E; odd non-1 0x0643 unselected.
    device_io_addr = 16'h0640; #1; chk1(ata_tf_sel, 1'b1, "tf 0640"); chk1(ata_tf_reg == 4'h0, 1'b1, "tf reg 0");
    device_io_addr = 16'h0641; #1; chk1(ata_tf_sel, 1'b1, "tf 0641"); chk1(ata_tf_reg == 4'h1, 1'b1, "tf reg 1");
    device_io_addr = 16'h0643; #1; chk1(ata_tf_sel, 1'b0, "tf 0643 unselected");
    device_io_addr = 16'h064E; #1; chk1(ata_tf_sel, 1'b1, "tf 064E"); chk1(ata_tf_reg == 4'hE, 1'b1, "tf reg E");

    // Control 0x074C/0x074E (atapi_ctl_sel=1), 0x0740 (ata_ctl_addr=2, atapi_ctl_sel=0).
    device_io_addr = 16'h074C; #1;
    chk1(ata_ctl_sel, 1'b1, "ctl 074C"); chk1(ata_ctl_addr == 2'd0, 1'b1, "ctl 074C addr");
    chk1(atapi_ctl_sel, 1'b1, "atapi ctl 074C"); chk1(atapi_ctl_addr, 1'b0, "atapi ctl 074C addr");
    device_io_addr = 16'h074E; #1;
    chk1(ata_ctl_sel, 1'b1, "ctl 074E"); chk1(ata_ctl_addr == 2'd1, 1'b1, "ctl 074E addr");
    chk1(atapi_ctl_sel, 1'b1, "atapi ctl 074E"); chk1(atapi_ctl_addr, 1'b1, "atapi ctl 074E addr");
    device_io_addr = 16'h0740; #1;
    chk1(ata_ctl_sel, 1'b1, "ctl 0740"); chk1(ata_ctl_addr == 2'd2, 1'b1, "ctl 0740 addr");
    chk1(atapi_ctl_sel, 1'b0, "atapi ctl 0740 off");

    // 5. GDC sub-mux: 0xA0/A2 -> gdc2, 0xA1/A3/A5/A9 -> cg, others -> crtc.
    clear_cs; gdc_cs = 1'b1;
    device_io_addr = 16'h00A0; #1; chk8(device_io_dout, 8'hEE, "gdc 00A0");
    device_io_addr = 16'h00A2; #1; chk8(device_io_dout, 8'hEE, "gdc 00A2");
    device_io_addr = 16'h00A1; #1; chk8(device_io_dout, 8'hDD, "gdc 00A1");
    device_io_addr = 16'h00A3; #1; chk8(device_io_dout, 8'hDD, "gdc 00A3");
    device_io_addr = 16'h00A5; #1; chk8(device_io_dout, 8'hDD, "gdc 00A5");
    device_io_addr = 16'h00A9; #1; chk8(device_io_dout, 8'hDD, "gdc 00A9");
    device_io_addr = 16'h0060; #1; chk8(device_io_dout, 8'hCC, "gdc 0060 crtc");

    // 6. Wait & hold gating.
    clear_cs; gdc_cs = 1'b1; cg_rd_hold = 1'b1; device_io_addr = 16'h0060; #1;
    chk1(device_rd_wait, 1'b1, "gdc rd_wait");
    chk1(device_rd_hold, 1'b0, "cg_rd_hold ignored on non-A9");
    device_io_addr = 16'h00A9; #1;
    chk1(device_rd_hold, 1'b1, "cg_rd_hold active on A9");

    clear_cs; opna_rd_wait = 1'b1; #1; chk1(device_rd_wait, 1'b0, "opna rd_wait gated by opna_cs");
    opna_cs = 1'b1; #1; chk1(device_rd_wait, 1'b1, "opna rd_wait with opna_cs");
    clear_cs; opna_rd_hold = 1'b1; #1; chk1(device_rd_hold, 1'b0, "opna rd_hold gated by opna_cs");
    opna_cs = 1'b1; #1; chk1(device_rd_hold, 1'b1, "opna rd_hold with opna_cs");

    // Negative CS / address gating checks.
    clear_cs; cd_irq = 1'b1; device_io_addr = 16'h0433; #1;
    chk1(ata_aux_sel, 1'b0, "ata_aux_sel gated by ata_cs");
    chk8(device_io_dout, 8'h00, "cd_irq gated by ata_cs");
    ata_cs = 1'b1; device_io_addr = 16'h0430; #1;
    chk8(device_io_dout, 8'h31, "cd_irq not overlaid at 0x0430");
    device_io_addr = 16'h0435; #1;
    chk1(ata_aux_reg == 2'd3, 1'b1, "aux 0435 reg default 3");
    clear_cs; gdc_cs = 1'b1; device_io_addr = 16'h0064; device_io_wr = 1'b0; #1;
    chk1(gdc_vsync_arm, 1'b0, "vsync_arm requires device_io_wr");

    clear_cs; opna_wr_wait = 1'b1; #1; chk1(device_wr_wait, 1'b0, "opna wr_wait gated by opna_cs");
    opna_cs = 1'b1; #1; chk1(device_wr_wait, 1'b1, "opna wr_wait with opna_cs");

    clear_cs; pcm_cs = 1'b1; pcm86_wr_wait = 1'b1;
    device_io_addr = 16'hA468; #1; chk1(device_wr_wait, 1'b0, "pcm non-data wr_wait off");
    device_io_addr = 16'hA46C; #1; chk1(device_wr_wait, 1'b1, "pcm data 0xA46C wr_wait on");
    device_io_addr = 16'hA46D; #1; chk1(device_wr_wait, 1'b1, "pcm data 0xA46D wr_wait on");

    // 7. gdc_vsync_arm (0x0064) and grcg_port_we (0x007C / 0x007E).
    clear_cs; device_io_wr = 1'b1; device_io_addr = 16'h0064; #1;
    chk1(gdc_vsync_arm, 1'b0, "vsync_arm requires gdc_cs");
    gdc_cs = 1'b1; #1;
    chk1(gdc_vsync_arm, 1'b1, "vsync_arm on gdc 0064 write");
    device_io_addr = 16'h0062; #1;
    chk1(gdc_vsync_arm, 1'b0, "vsync_arm off on 0062");

    clear_cs; device_io_wr = 1'b1;
    device_io_addr = 16'h007C; #1; chk1(grcg_port_we, 1'b1, "grcg_we 007C");
    device_io_addr = 16'h007E; #1; chk1(grcg_port_we, 1'b1, "grcg_we 007E");
    device_io_addr = 16'h007A; #1; chk1(grcg_port_we, 1'b0, "grcg_we 007A off");
    device_io_wr = 1'b0; device_io_addr = 16'h007C; #1; chk1(grcg_port_we, 1'b0, "grcg_we requires wr");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_IO_MUX: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_IO_MUX: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_IO_MUX: TIMEOUT");
  end

endmodule

`default_nettype wire
