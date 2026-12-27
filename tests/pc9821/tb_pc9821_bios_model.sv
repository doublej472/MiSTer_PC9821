// ==== WHAT THIS PROVES ====
// TB_PC9821_BIOS_MODEL: docs/probes/PORTS.TXT:198 `00F0` (0xF0 reads A9, 0xF1 FF) is a real PC-9821Xe10; the ITF tests 0xF0
// bits 5 and 6 together (BANK4@0xF8207).
// Port 0xF0, the machine ID strap, reads the Xe10's MEASURED 0xA9 out of a machine reset, with a drive on IDE bank 1's master alone, while the neighbouring 0xF1 reads the open bus 0xFF and 0xF2, the A20 read, answers 0xFF, its masked power-on state, tracking the latch per NP2kai cpuio_if2 as tb_pc9821_iobus pins.

`timescale 1ns/1ps

module tb_pc9821_bios_model;
  reg clk = 0;
  always #10 clk = ~clk;

  reg  reset = 0;
  reg  triple_fault_reset = 0;
  reg  [31:0] cpu_addr = 0;
  reg  [31:0] cpu_din = 0;
  reg  [3:0] cpu_be = 0;
  reg  cpu_valid = 0;
  reg  cpu_write = 0;
  reg  [7:0] debug_status = 0;
  reg  cal_cdat = 0;
  reg  [6:0] cfg_ram_mib = 0;
  reg  [7:0] device_io_dout = 0;
  reg  device_rd_wait = 0;
  reg  device_rd_hold = 0;
  reg  egc_gate = 0;

  wire [31:0] cpu_dout;
  wire cpu_ready;
  wire cpu_resp_valid;
  wire device_io_wr;
  wire device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  wire [3:0] top_bank;
  wire [1:0] ems_state;
  wire sound_extend;
  wire beep_mute;
  wire fdc_irq;
  wire [7:0] win0_sel;
  wire sys16m_en;
  wire ide_rom_enable;
  wire top_shadow_en;
  wire bios_ram_gate;
  wire a20_enable;
  wire cpu_reset_req;
  wire [15:0] unmapped_writes;
  wire [15:0] unmapped_reads;
  wire [15:0] last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire [15:0] egc_access;
  wire [15:0] egc_fgbg;
  wire [15:0] egc_ope;
  wire [15:0] egc_fg;
  wire [15:0] egc_mask;
  wire [15:0] egc_bg;
  wire [15:0] egc_sft;
  wire [15:0] egc_leng;
  wire egc_shift_we;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire [7:0] dbg_last_io_data;
  wire dbg_last_io_rd;
  wire dbg_last_io_wr;
  wire cache_flush_req;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;

  wire [2:0] state = dut.state;

  // ==== DUT ====
  reg [10:0] gdc_ff2_state = 11'd0;
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),
      .clk(clk),
      .reset(reset),
      .triple_fault_reset(triple_fault_reset),
      .cpu_addr(cpu_addr),
      .cpu_din(cpu_din),
      .cpu_be(cpu_be),
      .cpu_valid(cpu_valid),
      .cpu_write(cpu_write),
      .cpu_dout(cpu_dout),
      .cpu_ready(cpu_ready),
      .cpu_resp_valid(cpu_resp_valid),
      .debug_status(debug_status),
      .cal_cdat(cal_cdat),
      .cfg_ram_mib(cfg_ram_mib),
      .device_io_wr(device_io_wr),
      .device_io_rd(device_io_rd),
      .device_io_addr(device_io_addr),
      .device_io_din(device_io_din),
      .device_io_dout(device_io_dout),
      .device_rd_wait(device_rd_wait),
      .device_rd_hold(device_rd_hold),
      .top_bank(top_bank),
      .ems_state(ems_state),
      .sound_extend(sound_extend),
      .beep_mute(beep_mute),
      .fdc_irq(fdc_irq),
      .win0_sel(win0_sel),
      .sys16m_en(sys16m_en),
      .ide_rom_enable(ide_rom_enable),
      .top_shadow_en(top_shadow_en),
      .bios_ram_gate(bios_ram_gate),
      .a20_enable(a20_enable),
      .cpu_reset_req(cpu_reset_req),
      .unmapped_writes(unmapped_writes),
      .unmapped_reads(unmapped_reads),
      .last_unmapped_port(last_unmapped_port),
      .post_code(post_code),
      .post_write(post_write),
      .egc_gate(egc_gate),
      .egc_access(egc_access),
      .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope),
      .egc_fg(egc_fg),
      .egc_mask(egc_mask),
      .egc_bg(egc_bg),
      .egc_sft(egc_sft),
      .egc_leng(egc_leng),
      .egc_shift_we(egc_shift_we),
      .dbg_gate(dbg_gate),
      .dbg_itf_stage(dbg_itf_stage),
      .dbg_artic_hi(dbg_artic_hi),
      .dbg_last_io_addr(dbg_last_io_addr),
      .dbg_last_io_data(dbg_last_io_data),
      .dbg_last_io_rd(dbg_last_io_rd),
      .dbg_last_io_wr(dbg_last_io_wr),
      .cache_flush_req(cache_flush_req),
      .cache_flush_busy(cache_flush_busy),
      .cache_flush_done(cache_flush_done)
  );

  // ==== CHECKS ====
  integer errors = 0;
  reg [15:0] probe_port = 16'h0000;
  reg [7:0]  got = 8'h00;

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
      while (state != 0) @(negedge clk);
    end
  endtask

  task automatic machine_reset;
    begin
      @(negedge clk);
      reset = 1'b1;
      repeat (2) @(posedge clk);
      @(negedge clk);
      reset = 1'b0;
      repeat (2) @(posedge clk);
    end
  endtask

  initial begin
    machine_reset;

    probe_port = 16'h00F0; read_port;
    $display("  0xF0 -> %02x (the measured PC-9821Xe10 strap)", got);
    if (got !== 8'hA9) begin
      $display("FAIL 0xF0=%02x, want the measured 0xA9", got);
      errors = errors + 1;
    end
    probe_port = 16'h00F1; read_port;
    if (got !== 8'hFF) begin
      $display("FAIL 0xF1=%02x, want the open bus 0xFF", got);
      errors = errors + 1;
    end
    probe_port = 16'h00F2; read_port;
    if (got !== 8'hFF) begin
      $display("FAIL 0xF2=%02x, want the A20 read's masked-state 0xFF", got);
      errors = errors + 1;
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_BIOS_MODEL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_BIOS_MODEL: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_BIOS_MODEL: TIMEOUT");
  end

endmodule
