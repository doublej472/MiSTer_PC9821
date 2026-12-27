`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_TICK:
// TB_PC9821_PIT_TICK: The 8253 arm of the I/O class table is DERIVED from the profile clock, so the ITF's POST self-test floor holds at every clock the tree can be built for: with the iobus parameterised at 48 MHz (just above the Xe10 hold floor, pc9821_iobus SYS_CLOCK_MIN_HZ 47.06 MHz), 90 MHz (the base preset), 100 and 120 MHz (mediumoc, heavyoc) and 133 MHz (CLK_SYS_MAX_HZ), an 8253 WRITE outlasts one 2.4576 MHz PIT tick at each. The floor is asserted on the WRITE because that is the direction it exists for -- the ITF's self-test programs a count into the counter and reads it back, while the machine READS 8253 count registers at the default class (its PITD0/PITD1 rows in docs/probes/IO.TXT), so the read carries no floor at all. The bench asserts the property -- the delivered write, converted at SYS_CLOCK_HZ, covers one tick -- on every 8253 port, 0x0071/0x0073/0x0075/0x0077 and the 0x3FD9/0x3FDB/0x3FDD/0x3FDF aliases, and that the arm still fits the bus's 12-bit hold field.

`default_nettype none

module tb_pit_tick_at #(parameter integer CLK_HZ = 90_000_000) (
    output reg        done,
    output reg [31:0] nerr
);
  localparam integer PIT_HZ   = 2_457_600;
  localparam integer PIT_TICK = (CLK_HZ + PIT_HZ - 1) / PIT_HZ;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  wire        beep_mute;
  wire [1:0]  beep_vol;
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
  wire        fdc_irq;
  wire        fdc_irq10;
  wire [1:0]  ems_state;
  wire        top_shadow_en;
  wire soft_reboot;

  // ==== DUT ====
  reg device_rd_hold = 1'b0;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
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
  pc9821_iobus #(.SYS_CLOCK_HZ(CLK_HZ)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== CHECKS ====
  integer errors = 0;
  integer measured_cycles = 0;
  integer c_real = 0, c_alias = 0;
  integer pi;
  reg [15:0] probe_port = 16'h0000;

  // The READ is priced by the capture (PITD0/PITD1 rows in docs/probes/IO.TXT).
  task automatic measure_port;
    reg [1:0] lane;
    begin
      lane = probe_port[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, probe_port[15:2], 2'b00};
      cpu_be   = 4'b0001 << lane;
      cpu_din  = 32'h0000_0000;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      measured_cycles = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        measured_cycles = measured_cycles + 1;
        if (measured_cycles > 50000) begin
          $display("FAIL port %04x never became ready", probe_port);
          errors = errors + 1;
          measured_cycles = -1;
          disable measure_port;
        end
      end
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'b0;
      cpu_write = 1'b0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic check_port(input [15:0] port, input integer cycles);
    begin
      if (cycles * PIT_HZ < CLK_HZ) begin
        $display("FAIL port %04x: %0d cycles at %0d Hz = %0.1f ns, under one PIT tick (407 ns; derived arm ceil(%0d/%0d) = %0d)",
                 port, cycles, CLK_HZ, cycles * 1.0e9 / CLK_HZ, CLK_HZ, PIT_HZ, PIT_TICK);
        errors = errors + 1;
      end
      if (cycles > 4095) begin
        $display("FAIL port %04x: %0d cycles does not fit io_hold's 12 bits", port, cycles);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    for (pi = 0; pi < 8; pi = pi + 1) begin
      probe_port = (pi < 4) ? (16'h0071 + 16'(2 * pi)) : (16'h3FD9 + 16'(2 * (pi - 4)));
      measure_port;
      if (pi == 0) c_real  = measured_cycles;
      if (pi == 5) c_alias = measured_cycles;
      $display("  pit_tick: port %04x %0d cycles", probe_port, measured_cycles);
      check_port(probe_port, measured_cycles);
    end

    $display("  pit_tick: clk=%0d Hz tick=%0d ns derived_arm=%0d real=%0d alias=%0d cycles",
             CLK_HZ, 1_000_000_000 / PIT_HZ, PIT_TICK, c_real, c_alias);

    nerr = errors;
    done = 1'b1;
  end

  initial begin
    done = 1'b0;
    nerr = 32'd0;
  end

endmodule

module tb_pc9821_pit_tick;
  // pc9821_iobus SYS_CLOCK_MIN_HZ 47.06 MHz (48 MHz run), the base preset's 90 MHz, mediumoc 100 MHz, heavyoc 120 MHz, CLK_SYS_MAX_HZ 133 MHz.
  wire [4:0] done;
  wire [31:0] nerr [0:4];
  tb_pit_tick_at #(.CLK_HZ(48_000_000))  at48  (.done(done[0]), .nerr(nerr[0]));
  tb_pit_tick_at #(.CLK_HZ(90_000_000))  at90  (.done(done[1]), .nerr(nerr[1]));
  tb_pit_tick_at #(.CLK_HZ(100_000_000)) at100 (.done(done[2]), .nerr(nerr[2]));
  tb_pit_tick_at #(.CLK_HZ(120_000_000)) at120 (.done(done[3]), .nerr(nerr[3]));
  tb_pit_tick_at #(.CLK_HZ(133_000_000)) at133 (.done(done[4]), .nerr(nerr[4]));

  // ==== VERDICT ====
  initial begin
    wait (&done);
    if (nerr[0] + nerr[1] + nerr[2] + nerr[3] + nerr[4] == 0) begin
      $display("TB_PC9821_PIT_TICK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_TICK: FAIL (%0d errors)", nerr[0] + nerr[1] + nerr[2] + nerr[3] + nerr[4]);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PIT_TICK: TIMEOUT");
  end
endmodule


`default_nettype wire
