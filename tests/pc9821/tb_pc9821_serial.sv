`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9821 serial port is NOT modelled, and at the RS-232C register addresses the real Xe10's port sweep captured the core answers what the machine answers: docs/probes/PORTS.TXT (transcribed in tb_pc9821_ports_sweep.sv) reads 0x30 = 0xFF, 0x32 = 0x45, 0x130 = 0xFF, 0x132 = 0xFF and 0x134 = 0x0F, and this core returns those bytes (0x30 and the FIFO ports are neither device ports nor system ports, so the I/O bus never strobes a device and the open bus 0xFF reaches the CPU; 0x32 and 0x134 read fixed system straps), with 0x136/0x138/0x13A, which the capture does not cover, reading open bus 0xFF too. NP2kai io/serial.c's 8251 answers its own reset register state instead (0x30 = 0xFF data register, 0x32 = 0x85 status) and the FIFO registers their reset values (0x132 = 0x83, 0x134 = 0xF0, 0x136 = 0x41, 0x138 = 0x00, 0x13A = 0x00): a recorded divergence, every case printed by value as a WAIVED line, because the capture outranks the software reference (the machine may have run the sweep with its port disabled, so NP2kai's values stay on record for whenever the port is implemented). It is a GAP, not a correctness bug -- pc9821_system.sv's PIT channel-2 comment already says "no serial port is modelled" and leaves the PIT channel-2 baud clock unconnected.

module tb_pc9821_serial;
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
  integer     egc_shift_pulses = 0;

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire fdc_irq;
  wire fdc_irq10;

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

  // ==== CHECKS ====

  integer errors = 0, cases = 0, waivers = 0;
  reg [7:0]  got;
  reg        dev_seen;
  reg [15:0] probe_port;
  reg [7:0]  probe_data;

  // Machine bytes: docs/probes/PORTS.TXT BEGIN:PORTS. NP2kai io/serial.c: rs232c_reset() :800; rs232c_i30 :714, i32 :745, i132 :772, i134 :797, i136 :830, i138 :874, i13a :925.
  function automatic [7:0] np2kai_reset(input [15:0] port);
    case (port)
      16'h0030: np2kai_reset = 8'hFF;
      16'h0032: np2kai_reset = 8'h85;
      16'h0130: np2kai_reset = 8'hFF;
      16'h0132: np2kai_reset = 8'h83;
      16'h0134: np2kai_reset = 8'hF0;
      16'h0136: np2kai_reset = 8'h41;
      16'h0138: np2kai_reset = 8'h00;
      16'h013A: np2kai_reset = 8'h00;
      default:  np2kai_reset = 8'hFF;
    endcase
  endfunction

  task automatic check(input [8*40-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%04x want=0x%04x", name, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%04x", name, got);
    end
  endtask

  task automatic waive(input [8*40-1:0] name, input [15:0] got, input [15:0] np2);
    begin
      cases = cases + 1;
      waivers = waivers + 1;
      $display("WAIVED   %0s: rtl=0x%04x np2kai=0x%04x (absent serial register)", name, got, np2);
    end
  endtask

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
      dev_seen  = 1'b0;
      waited = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        dev_seen = dev_seen | device_io_rd;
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

  task automatic write_port;
    reg [1:0] lane;
    integer waited;
    begin
      lane = probe_port[1:0];
      @(negedge clk);
      cpu_addr  = {16'd0, probe_port[15:2], 2'b00};
      cpu_be    = 4'b0001 << lane;
      cpu_din   = {24'd0, probe_data} << (lane * 8);
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      waited = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        waited = waited + 1;
        if (waited > 1000) begin
          $display("FAIL write %04x never became ready", probe_port);
          errors = errors + 1;
          cpu_valid = 1'b0;
          cpu_write = 1'b0;
          cpu_be    = 4'b0;
          return;
        end
      end
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_write = 1'b0;
      cpu_be    = 4'b0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    probe_port = 16'h0030; read_port;
    check("port30_reads_open_bus", got, 8'hFF);
    check("port30_no_device_strobe", {15'b0, dev_seen}, 16'd0);

    // NP2kai's 0x32 is the 8251 status register.
    probe_port = 16'h0032; read_port;
    check("port32_strap", got, 8'h45);

    // NP2kai's 0x134 is the serial FIFO modem-status register.
    probe_port = 16'h0134; read_port;
    check("port134_strap", got, 8'h0F);

    probe_port = 16'h0130; read_port;
    check("fifo_130_open_bus", got, 8'hFF);
    check("fifo_130_no_device", {15'b0, dev_seen}, 16'd0);
    probe_port = 16'h0132; read_port;
    check("fifo_132_open_bus", got, 8'hFF);
    check("fifo_132_no_device", {15'b0, dev_seen}, 16'd0);
    probe_port = 16'h0136; read_port;
    check("fifo_136_open_bus", got, 8'hFF);
    check("fifo_136_no_device", {15'b0, dev_seen}, 16'd0);
    probe_port = 16'h0138; read_port;
    check("fifo_138_open_bus", got, 8'hFF);
    check("fifo_138_no_device", {15'b0, dev_seen}, 16'd0);
    probe_port = 16'h013A; read_port;
    check("fifo_13a_open_bus", got, 8'hFF);
    check("fifo_13a_no_device", {15'b0, dev_seen}, 16'd0);

    probe_port = 16'h0030; read_port;
    waive("np2kai30_data_reset", got, np2kai_reset(16'h0030));
    probe_port = 16'h0130; read_port;
    waive("np2kai130_fifo_data", got, np2kai_reset(16'h0130));

    probe_port = 16'h0032; read_port;
    waive("np2kai32_status_reset", got, np2kai_reset(16'h0032));
    probe_port = 16'h0132; read_port;
    waive("np2kai132_fifo_status", got, np2kai_reset(16'h0132));
    probe_port = 16'h0134; read_port;
    waive("np2kai134_modem_status", got, np2kai_reset(16'h0134));
    probe_port = 16'h0136; read_port;
    waive("np2kai136_fifo_irq", got, np2kai_reset(16'h0136));
    probe_port = 16'h0138; read_port;
    waive("np2kai138_fifo_ctrl", got, np2kai_reset(16'h0138));
    probe_port = 16'h013A; read_port;
    waive("np2kai13a_vfast", got, np2kai_reset(16'h013A));

    probe_port = 16'h0138; probe_data = 8'h01; write_port;
    probe_port = 16'h0138; read_port;
    waive("np2kai138_write_readback", got, 8'h01);
    probe_port = 16'h013A; probe_data = 8'h81; write_port;
    probe_port = 16'h013A; read_port;
    waive("np2kai13a_write_readback", got, 8'h81);

    probe_port = 16'h0032; read_port;
    check("port32_strap_stable", got, 8'h45);
    probe_port = 16'h0032; probe_data = 8'h00; write_port;
    probe_port = 16'h0032; probe_data = 8'h4E; write_port;
    probe_port = 16'h0032; probe_data = 8'h27; write_port;
    probe_port = 16'h0032; read_port;
    check("port32_strap_after_writes", got, 8'h45);
    waive("np2kai32_mode_cmd", got, np2kai_reset(16'h0032));

  // ==== VERDICT ====
    $display("NOTE serial: %0d cases, %0d mismatched, %0d waived (absent serial port)",
             cases, errors, waivers);
    if (errors == 0) begin
      $display("TB_PC9821_SERIAL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SERIAL: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_SERIAL: TIMEOUT");
  end

endmodule
