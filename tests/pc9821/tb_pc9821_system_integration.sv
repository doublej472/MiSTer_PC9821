`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SYSTEM_INTEGRATION: The I/O port map the fabric actually answers is compared, port by port, against a real PC-9821Xe10's capture, so a decoded byte the machine does not drive and a machine byte the fabric answers open bus are both named; the device-select decode is cross-checked against the ports the fabric routes to the device bus, so the two decoders cannot drift apart silently (a select the fabric does not route fails the bench, except the ATA odd bytes 0x643-0x64D and 0x741-0x74D that pc9821_device_select's own ata_bus_cs keeps off the device bus); and the CPU reset release is checked to still wait for the SDRAM to leave its initialization.

// Expected values: docs/probes/R10.TXT, PORTS.TXT, EMS.TXT (real Xe10 captures).

module tb_pc9821_system_integration;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  reg [7:0] device_io_dout = 8'hC3;
  reg       device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
  reg        saw_device_rd = 1'b0;

  // ==== DUT ====
  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  reg  [15:0] ds_addr = 16'd0;
  wire ds_pic_master, ds_pic_slave, ds_pit, ds_interrupt, ds_cal, ds_kbd,
       ds_ata, ds_opna, ds_pcm, ds_gameport, ds_gdc;
  pc9821_device_select ds (
      .addr(ds_addr),
      .pic_master_cs(ds_pic_master), .pic_slave_cs(ds_pic_slave), .pit_cs(ds_pit),
      .interrupt_cs(ds_interrupt), .cal_cs(ds_cal), .kbd_cs(ds_kbd),
      .ata_cs(ds_ata), .opna_cs(ds_opna), .pcm_cs(ds_pcm),
      .gameport_cs(ds_gameport), .gdc_cs(ds_gdc)
  );
  wire ds_named = ds_pic_master || ds_pic_slave || ds_pit || ds_cal || ds_kbd ||
                  ds_ata || ds_opna || ds_pcm || ds_gameport;

  localparam [3:0] RG_HOLD = 4'd4;
  reg  rg_cpu_run = 1'b0, rg_hps = 1'b0, rg_req = 1'b0, rg_busy = 1'b1;
  reg  rg_reset = 1'b1;
  wire rg_reset_n;
  pc9821_cpu_reset_gate #(.HOLD_CYCLES(RG_HOLD)) rgate (
      .clk(clk), .reset(rg_reset), .cpu_run(rg_cpu_run), .hps_apply_reset(rg_hps),
      .cpu_reset_req(rg_req), .mem_busy(rg_busy), .cpu_reset_n(rg_reset_n)
  );

  // ==== CHECKS ====
  integer errors = 0;
  integer mismatches = 0;
  integer divergences = 0;
  integer latents = 0;
  integer checked = 0;
  integer i;

  reg [15:0] probe_port = 16'h0000;
  reg [7:0]  got = 8'h00;

  always @(posedge clk) if (device_io_rd) saw_device_rd <= 1'b1;

  task automatic read_port;
    reg [1:0] lane;
    integer waited;
    begin
      lane = probe_port[1:0];
      @(negedge clk);
      cpu_addr  = {16'd0, probe_port[15:2], 2'b00};
      cpu_be    = 4'b0001 << lane;
      cpu_write = 1'b0;
      cpu_valid = 1'b1;
      waited = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        waited = waited + 1;
        if (waited > 1000) begin
          $display("FAIL port %04x never became ready", probe_port);
          errors = errors + 1;
          cpu_valid = 1'b0;
          cpu_be    = 4'b0;
          return;
        end
      end
      #1;
      got = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'b0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic write_byte(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be = 4'b0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic check_port(input [15:0] portnum, input [7:0] machine,
                            input [8*40-1:0] ref_txt);
    begin
      probe_port = portnum; read_port;
      checked = checked + 1;
      if (got !== machine) begin
        $display("MISMATCH port %04x: core reads %02x, the machine reads %02x [%0s]",
                 portnum, got, machine, ref_txt);
        mismatches = mismatches + 1;
      end
    end
  endtask

  task automatic record_divergence(input [15:0] portnum, input [7:0] machine,
                                   input [8*40-1:0] ref_txt);
    begin
      probe_port = portnum; read_port;
      if (got !== machine) begin
        $display("DIVERGENCE port %04x: core reads %02x, the machine reads %02x [%0s]",
                 portnum, got, machine, ref_txt);
        divergences = divergences + 1;
      end
    end
  endtask

  // docs/probes/R10.TXT (five snapshots, no writes) and the BEGIN:PORTS section of PORTS.TXT.
  task automatic machine_sweep;
    begin
      check_port(16'h0001, 8'h00, "R10.TXT"); check_port(16'h0003, 8'h00, "R10.TXT");
      check_port(16'h0005, 8'h00, "R10.TXT"); check_port(16'h0007, 8'h00, "R10.TXT");
      check_port(16'h0009, 8'h00, "R10.TXT"); check_port(16'h000B, 8'h00, "R10.TXT");
      check_port(16'h000D, 8'h00, "R10.TXT"); check_port(16'h000F, 8'h00, "R10.TXT");
      // The BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`); command 00 reads F0.
      write_byte(16'h0011, 8'h40);
      check_port(16'h0011, 8'h00, "R10.TXT"); check_port(16'h001B, 8'h00, "R10.TXT");
      check_port(16'h0021, 8'h00, "R10.TXT"); check_port(16'h0023, 8'h00, "R10.TXT");
      check_port(16'h0025, 8'h00, "chip reset (R10.TXT's 0E is DOS traffic; see the note)"); check_port(16'h0027, 8'h00, "R10.TXT");
      check_port(16'h0029, 8'h00, "R10.TXT");
      // System ports (Linux `system`; NP2kai io/sysport.c).
      check_port(16'h0031, 8'hF3, "R10.TXT");
      check_port(16'h0032, 8'h45, "R10.TXT");
      cal_cdat = 1'b1;
      check_port(16'h0033, 8'hF9, "R10.TXT 033=F9");
      cal_cdat = 1'b0;
      check_port(16'h0035, 8'hB8, "R10.TXT");
      check_port(16'h0040, 8'h00, "R10.TXT");
      check_port(16'h0042, 8'h94, "R10.TXT");
      check_port(16'h0044, 8'h81, "R10.TXT");
      check_port(16'h0090, 8'h80, "R10.TXT 090=80");
      check_port(16'h0092, 8'h80, "R10.TXT 092=80");
      check_port(16'h0094, 8'h44, "R10.TXT 094=44");
      write_byte(16'h00F2, 8'h00);
      check_port(16'h00F0, 8'hA9, "R10.TXT");
      check_port(16'h00F1, 8'hFF, "R10.TXT");
      check_port(16'h00F2, 8'hFE, "R10.TXT");
      check_port(16'h00F4, 8'hFC, "R10.TXT");
      check_port(16'h00F6, 8'h5E, "R10.TXT 0F6=5E with A20 open");
      check_port(16'h0134, 8'h0F, "R10.TXT");
      check_port(16'h0149, 8'h00, "R10.TXT");
      check_port(16'h0434, 8'hBE, "R10.TXT");
      check_port(16'h0436, 8'h04, "R10.TXT");
      // 0xB4 is the ITF cold-branch write (BANK4@0x40EC-0x40F5: 0xB4 | (read & 2)); docs/probes/R10.TXT.
      check_port(16'h0439, 8'h00, "0x439 cold-start flag clear out of reset (BANK4@0x40D6-0x40DF)");
      write_byte(16'h0439, 8'hB4);
      check_port(16'h0439, 8'hB4, "R10.TXT after the ITF's cold-branch write");
      // 0x043B: NP2kai necio; the 0xFB capture is the DOS-prompt state after the firmware's 0x00 writes (hardware-probe-results).
      write_byte(16'h043B, 8'h00);
      check_port(16'h043B, 8'hFB, "R10.TXT");
      check_port(16'h043D, 8'hFF, "R10.TXT");
      check_port(16'h043F, 8'hC4, "R10.TXT first-touch");
      write_byte(16'h053D, 8'h12);
      check_port(16'h053D, 8'h1F, "R10.TXT 53D=1F");
      check_port(16'h053E, 8'hFC, "R10.TXT");
      check_port(16'h063C, 8'hFC, "R10.TXT"); check_port(16'h063D, 8'hEC, "R10.TXT");
      check_port(16'h063E, 8'hFE, "R10.TXT"); check_port(16'h063F, 8'h6C, "KIT13-XE10-CFG0.TXT");
      check_port(16'h09A0, 8'h01, "R10.TXT"); check_port(16'h09A8, 8'h00, "R10.TXT");
      check_port(16'h1E8E, 8'hFE, "R10.TXT"); check_port(16'h9892, 8'hF0, "R10.TXT");
      check_port(16'h9894, 8'hF0, "R10.TXT"); check_port(16'h98D7, 8'h0D, "R10.TXT");
      for (i = 0; i < 16; i = i + 1)
        check_port(16'h04A0 + i[15:0], 8'hFF, "PORTS.TXT 04A0..04AF");
    end
  endtask

  // ==== CHECKS ====

  integer rg_released, rg_latency;
  integer named_ports, latent_ports;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    $display("check 1: the fabric answers what the machine's own capture answers");
    machine_sweep();

    $display("check 2: the recorded divergences (deliberate debug port; 0x43F read-back)");
    record_divergence(16'h0EE0, 8'hFF, "R10.TXT 0EE0=FF");
    write_byte(16'h043F, 8'h80);
    record_divergence(16'h043F, 8'hC5, "EMS.TXT 43F read-back after 80");

    $display("check 3: every named device select is a port the fabric routes");
    named_ports = 0;
    latent_ports = 0;
    for (i = 0; i < 65536; i = i + 1) begin
      ds_addr = i[15:0];
      #1;
      if (ds_named) begin
        named_ports = named_ports + 1;
        @(negedge clk);
        saw_device_rd = 1'b0;
        probe_port = i[15:0]; read_port;
        @(negedge clk);
        if (!saw_device_rd) begin
          latent_ports = latent_ports + 1;
          // The ATA odd bytes pc9821_device_select's ata_bus_cs leaves off the device bus by design.
          if (!(ds_ata && i[0] && (((i[15:4] == 12'h064) && (i[3:1] != 3'b000)) || (i[15:4] == 12'h074)))) begin
            latents = latents + 1;
            $display("  LATENT select at %04x asserts a named device but the fabric does not route it",
                     i[15:0]);
          end
        end
      end
    end
    $display("  named-select addresses = %0d, routed = %0d, latent = %0d (%0d outside the ATA odd-byte exclusion)",
             named_ports, named_ports - latent_ports, latent_ports, latents);

    $display("check 4: the CPU reset release waits for the SDRAM initialization");
    rg_reset = 1'b1; rg_cpu_run = 1'b0; rg_hps = 1'b0; rg_req = 1'b0; rg_busy = 1'b1;
    repeat (3) @(posedge clk);
    rg_reset = 1'b0; @(posedge clk);
    rg_cpu_run = 1'b1;
    rg_released = 0;
    repeat (20) begin
      @(posedge clk);
      if (rg_reset_n !== 1'b0) rg_released = rg_released + 1;
    end
    if (rg_released != 0) begin
      $display("FAIL cpu released %0d cycles while the SDRAM reported busy", rg_released);
      errors = errors + 1;
    end
    rg_busy = 1'b0;
    while (!rgate.release_ok) @(posedge clk);
    if (rg_reset_n !== 1'b0) begin
      $display("FAIL cpu_reset_n rose on the release cycle itself");
      errors = errors + 1;
    end
    @(posedge clk);
    if (rg_reset_n !== 1'b0) begin
      $display("FAIL cpu_reset_n rose one clock after the release condition");
      errors = errors + 1;
    end
    @(posedge clk);
    if (rg_reset_n !== 1'b1) begin
      $display("FAIL cpu_reset_n did not rise two clocks after the release condition");
      errors = errors + 1;
    end
    rg_req = 1'b1; @(posedge clk); rg_req = 1'b0;
    rg_latency = 0;
    while (rg_reset_n !== 1'b1 && rg_latency < 100) begin
      @(posedge clk); rg_latency = rg_latency + 1;
    end
    if (rg_latency != RG_HOLD + 2) begin
      $display("FAIL warm CPU reset released after %0d cycles, expected %0d",
               rg_latency, RG_HOLD + 2);
      errors = errors + 1;
    end

    $display("check 5: an undecoded port is open bus 0xFF");
    check_port(16'h1235, 8'hFF, "R10.TXT no device");

    // ==== VERDICT ====
    $display("SYSTEM-INTEGRATION checked=%0d machine ports, mismatches=%0d, divergences=%0d, latent=%0d, errors=%0d",
             checked, mismatches, divergences, latents, errors);
    if (errors == 0 && mismatches == 0 && latents == 0) begin
      $display("TB_PC9821_SYSTEM_INTEGRATION: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SYSTEM_INTEGRATION: FAIL (%0d machine mismatches, %0d latent device selects, %0d errors)",
                mismatches, latents, errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_SYSTEM_INTEGRATION: TIMEOUT");
  end

endmodule
