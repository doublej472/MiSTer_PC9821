`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The I/O bus: the A20 gate (masked at power-on, and moved only by 0xF0/0xF2/0xF6 -- the system PPI's port C is a plain latch and not a second control), the 0x534 soft reset (only bit 0 requests one, and it masks A20), the ARTIC timestamp counter, the flush-pulse log over a full sweep, POST writes, and open-bus behaviour. It also decodes 0x043F's 0x2 nibble into the machine's three measured EMS-window states: 0x20 the identity (the ordinary VRAM planes, which the BIOS's own mode-set stub writes and the ITF writes back after its test), 0x22 the 64 KiB RAM page, and anything else unmapped when written from the page, while written from the identity it keeps the planes with no flush (docs/probes/DMAROUTE-XE10.TXT cases E1/E2). Further cases pin: the FDC 1.44M/RPM register 0x04BE is decoded (rpm[reg144[6:5]] | 0xFE, NP2kai io/fdc.c:1117-1134) and stays out of the unmapped telemetry, and the 0xF2 read tracks the A20 state (0xFE released / 0xFF masked, NP2kai cpuio_if2) instead of the old constant 0xFE. The word-read cases pin: a 16-bit read at 0x7C answers 0xFF:the-byte and never fetches 0x7D (the Xe10's `in ax,7Ch`, docs/probes/XE10T-XE10-AUDIT.TXT W007C `w1=FFFF`), while 0x7E keeps the byte split with 0x7F's open-bus 0xFF high byte and byte reads at 0x7C/0x7D are untouched -- FAIL-FIRST on the 0x7C word read alone (0x00C3, NP2kai's minus_term, where the machine's shape answers 0xFFC3). The machine-reset seed: the software-DIP store is walked back to its power-up image by the machine-reset strobe (the same `reset || !cpu_run` this module's other configuration latches re-sample), instead of surviving as the previous run left it - otherwise a reset brings the ITF's SET THE SOFTWARE DIP-SWITCH message back - and the CPU is held in its reset class for the whole 24-byte walk (`cpu_reset_req`, turned into the CPU's reset_n by a real pc9821_cpu_reset_gate instance in this bench), so no read can land on a half-seeded bank. The walk starts at the reset ASSERTION, so a window longer than the walk - every real reset: a reload's seconds, an OSD reset's SDRAM calibration - finishes inside it and asks for no hold at all, which is what keeps the boot golden exact, and a reset pulse SHORTER than the walk is checked from the other side (the hold is requested and the walk is observable with the store still partly corrupt, so that hold check is not vacuous). FAIL-FIRST: before the change the corrupt byte survives a platform reset. And the 0x0530/0x0531 pair is twenty cells indexed by bits 7 and 3:0 (0x79 reads cell 0x09 and 0xF9 cell 0x89), each answering its power-up byte until the guest writes it and then the byte written for good: at 32 MiB the bytes of docs/probes/XUNI-XE10-MEMRW.TXT (0x79=10, 0xF9=1E, 0x00-0x09 = 10 10 20 20 20 20 7E 7E 10 10, 0x80-0x89 = 0E 1E 1E 1E 1E 1E 00 00 0E 1E, 0xFF=00), the size cell 0x89 answering the OSD RAM size as total MiB minus 2 (0x0E at the 16 MiB default and 0x1E at 32 MiB, the MEASURED point; FAIL-FIRST: the core answered 1E at 0x79 and 00 at every other index); FAIL-FIRST, because the pre-fix threshold answered 0x00 at every guest below 18 MiB. And the ITF's cold-start flag 0x439 reads 0x00 out of a machine reset (BANK4@0x40D6-0x40DF takes the cold branch only on 0x00; the measured 0xB4 is the ITF's own write, BANK4@0x40EC-0x40F5) and keeps a written 0xB4 through out 0xF0's CPU reset; FAIL-FIRST, because the core answered 0xB4 at reset, the ITF took its warm branch and the OSD's held HELP never reached SETUP. And a software REBOOT re-enters through the ITF: with the BIOS top mapped (a DOS prompt) and Windows 95 WIN.COM's reboot stub replayed byte for byte (port 0x37 0x92/0x07/0x0B/0x0F/0x08, so SHUT0 = SHUT1 = 1), its out 0xF0 requests a CPU reset and leaves the BIOS top mapped (NP2kai io/cpuio.c cpuio_of0 moves no bank), and the BIOS reset entry's 0x534 toggle (BANK7@0xFD81F, read 0x7E, write 0x7F) requests a reset AND maps the ITF (top_bank 8), which is where every reference lands next - the same entry's own trampoline `out 0x43D,0 / jmp FFFF:0000` (BANK7@0xFD826-0xFD83D) under NP2kai, which decodes no 0x534, and QEMU's machine reset (pc98_mem_reset: `s->top_bank = BANK_ITF`); FAIL-FIRST, because a reset that kept the BIOS top re-entered FD80:0000 with the SHUT bits still set and looped on 0x534 forever behind the blanked GDCs - the black screen after `exit` from Windows 95's MS-DOS mode. The same 0x534 reboot returns the rest of the memory-map latch set to its machine-reset values, as QEMU's pc98_mem_reset does on that reset: the 0xD8000 IDE ROM gate open and its select at the IDE ROM (0xFC), the BIOS RAM gate and the IDE work-RAM gate shut, window 0 at 0x08 and window 1 at 0x0A, the top-window shadow disabled, and ONE soft_reboot pulse (QEMU restores the stored drive-bitmap byte, `s->f8e90_value = s->f8e90_reset`), while out 0xF0 pulses none; FAIL-FIRST, because the latches kept the DOS session's values. 0x9892 and 0x9894 read F0 out of reset and each latches bit 3 from a write whose high nibble is 0 (docs/probes/KIT2-XE10-RISKY-989.TXT: `W989 9892 08 -> ... 9892=F8`, while 55, AA, FF and the put-back F0 leave the byte as it was, each port on its own) and a 00 write clears it (the POST's bit-3 branch, BANK4@0x4AF5-0x4AFE). And it pins 0x043B bit 2 as the INVERTED request for the 15-16 MiB system-space hole - set asks for RAM there, clear enables the hole, reset leaves the bit clear (the hole on: NP2kai's zeroed latch, qemu's power-up sys16m = 1) - which is the bit the ITF's stage-0x25 memory test writes 0x04 to. And an 8255 mode word written to 0x37 clears port C (docs/probes/KIT13-XE10-PECHO.TXT M37: as-found B8, 0x37 <- 92, port C reads 00 and the buzzer bit 3 drops; the eight bit set/reset writes put B8 back); FAIL-FIRST, the core ignored the mode word and read B8. Port 0xF4 reads back bit 0 of its last write, FD after 05 and FC after 04 (docs/probes/KIT15-XE10-DMAMS2.TXT:28, :30; FAIL-FIRST: FC after 05), and the bus mouse's Port B reads 0xFF.

module tb_pc9821_iobus;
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
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  // Floppy mode list position 1, 1M: 0x861E = 0x76, the measured bank-A image
  // (docs/probes/PORTS.TXT) this bench reads back. The OSD default, position 0 = Auto (1M),
  // seeds 0xF7 (tb_pc9821_floppy_mode).
  reg  [1:0] floppy_mode = 2'd1;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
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
  reg [6:0] cfg_ram_mib = 7'd0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  integer     egc_shift_pulses = 0;

  // ==== DUT ====
  wire [1:0] ems_state;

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

  reg  gate_cpu_run = 1'b1, gate_hps_apply_reset = 1'b0, gate_mem_busy = 1'b0;
  wire gate_cpu_reset_n;
  pc9821_cpu_reset_gate u_reset_gate (
    .clk(clk), .reset(reset), .cpu_run(gate_cpu_run), .hps_apply_reset(gate_hps_apply_reset),
    .cpu_reset_req(cpu_reset_req), .mem_busy(gate_mem_busy), .cpu_reset_n(gate_cpu_reset_n)
  );
  reg gate_high_while_seeding = 1'b0;
  reg seed_monitor_armed = 1'b0;
  always @(posedge clk)
    if (seed_monitor_armed && dut.sdip_seq_active && gate_cpu_reset_n) gate_high_while_seeding <= 1'b1;

  integer errors = 0;
  integer flush_pulses = 0;
  integer gdc_writes = 0;
  integer post_writes = 0;
  integer reset_pulses = 0;
  integer shadow_reset_pulses = 0;
  reg [7:0] value;
  // ==== STIMULUS ====
  task automatic fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask
  reg [7:0] last_post_code;
  reg [7:0] last_gdc_addr, last_gdc_data;
  reg [7:0] sdip_powerup_shadow [0:23];
  reg        saw_dev_rd = 1'b0;
  reg [15:0] last_dev_rd_addr = 16'd0;
  always @(posedge clk) begin
    if (device_io_rd) begin
      saw_dev_rd <= 1'b1;
      last_dev_rd_addr <= device_io_addr;
    end
  end
  always @(posedge clk) begin
    if (post_write) begin
      post_writes = post_writes + 1;
      last_post_code = post_code;
    end
    if (cpu_reset_req) reset_pulses = reset_pulses + 1;
    if (soft_reboot) shadow_reset_pulses = shadow_reset_pulses + 1;
    if (egc_shift_we) egc_shift_pulses = egc_shift_pulses + 1;
    if (device_io_wr) begin
      gdc_writes = gdc_writes + 1;
      last_gdc_addr = device_io_addr[7:0];
      last_gdc_data = device_io_din;
    end
    if (cache_flush_req) flush_pulses = flush_pulses + 1;
  end

  task automatic clear_flush_log;
    begin
      @(negedge clk);
      flush_pulses = 0;
    end
  endtask

  task automatic check_flush_once(input string description);
    begin
      if (flush_pulses != 1) begin
        $display("FAIL %0s count=%0d, want exactly 1 flush request", description,
                 flush_pulses);
        errors = errors + 1;
      end
    end
  endtask

  task automatic read_raw(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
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
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  // A 16-bit port write. The authentic EGC sequences are all `out dx,ax`
  // (master.lib egc.asm, ReC98 egc.hpp), so the engine only ever sees this form
  // from the firmware and the games; the byte form is covered beside it.
  task automatic write_word(input [15:0] portnum, input [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_din = {16'd0, data} << (portnum[1:0] * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic msw_is(input [7:0] idx, input [7:0] value);
    begin
      write_byte(16'h0530, idx);
      read_byte(16'h0531, value);
    end
  endtask

  task automatic read_byte(input [15:0] portnum, input [7:0] expected);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      if (!cpu_resp_valid || cpu_dout[{lane, 3'b000} +: 8] !== expected) begin
        $display("FAIL read %04x got=%08x resp=%b", portnum, cpu_dout, cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic read_word(input [15:0] portnum, input [15:0] expected);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      if (!cpu_resp_valid ||
          cpu_dout[{portnum[1:0], 3'b000} +: 16] !== expected) begin
        $display("FAIL read16 %04x got=%08x resp=%b", portnum, cpu_dout,
                 cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  localparam integer PIT_TICK_CYCLES = (50_000_000 + 2_457_600 - 1) / 2_457_600;
  task automatic measure_access_cycles(input [15:0] portnum, input is_write,
                                       output integer cycles);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = 32'd0;
      cpu_write = is_write;
      cpu_valid = 1;
      cycles = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        cycles = cycles + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    if (a20_enable !== 1'b0) fail("A20 was not masked out of reset");
    // 0x063C resets to the IDE bank: the Xe10 reads FC (docs/probes/D8BANK-XE10.TXT), and
    // the authentic ITF copies the IDE option ROM out of 0xD8000 before it writes the port.
    if (d8_bank !== 2'd0) fail("0x063C does not reset to the IDE bank (bits 1-0 = 00)");
    for (integer k = 0; k < 24; k = k + 1) sdip_powerup_shadow[k] = dut.iobus_mem[k];

    begin : io_access_time
      localparam integer IO_MIN_HOLD = 4;
      localparam integer IO_MIN_MEASURED = IO_MIN_HOLD + 1;
      integer pit_cycles, wait_cycles, behind_cycles, gdc1_cycles, gdc2_cycles, ide_cycles;
      measure_access_cycles(16'h0071, 1'b1, pit_cycles);
      // The I/O-wait port: its write is POSTED, so its bus time lands on the access behind it;
      // the wait is the write plus that access (docs/probes/XE10T-XE10.TXT /IO W8_005F).
      measure_access_cycles(16'h005F, 1'b1, wait_cycles);
      measure_access_cycles(16'h0060, 1'b0, behind_cycles);
      wait_cycles = wait_cycles + behind_cycles;
      measure_access_cycles(16'h0060, 1'b0, gdc1_cycles);
      measure_access_cycles(16'h00A0, 1'b0, gdc2_cycles);
      measure_access_cycles(16'h0640, 1'b0, ide_cycles);
      if (pit_cycles < PIT_TICK_CYCLES) begin
        $display("FAIL a 8253 access took %0d cycles, under one PIT tick (%0d): the ITF's counter walk reads back its own value",
                 pit_cycles, PIT_TICK_CYCLES);
        errors = errors + 1;
      end
      if (!(wait_cycles > pit_cycles && pit_cycles > gdc2_cycles)) begin
        $display("FAIL the surviving floor ranking is broken: wait=%0d pit=%0d gdc2=%0d",
                 wait_cycles, pit_cycles, gdc2_cycles);
        errors = errors + 1;
      end
      if (!(gdc1_cycles == IO_MIN_MEASURED && gdc2_cycles == IO_MIN_MEASURED &&
            ide_cycles == IO_MIN_MEASURED)) begin
        $display("FAIL a non-floor class is not the %0d-cycle FSM floor: gdc1=%0d gdc2=%0d ide=%0d",
                 IO_MIN_MEASURED, gdc1_cycles, gdc2_cycles, ide_cycles);
        errors = errors + 1;
      end
      $display("IO ACCESS CYCLES pit=%0d wait=%0d gdc1=%0d gdc2=%0d ide=%0d (8253 floor=%0d, one PIT tick; every non-floor class = the 4-cycle FSM floor)",
               pit_cycles, wait_cycles, gdc1_cycles, gdc2_cycles, ide_cycles, PIT_TICK_CYCLES);
      gdc_writes = 0;
    end

    read_byte(16'h0EE0, 8'hFF);   // open bus, as the machine (PORTS.TXT 0EE0=FF): no DBG_STATUS_PORT
    write_byte(16'h0530, 8'h80);
    write_byte(16'h0531, 8'h0F);
    write_byte(16'h0530, 8'h01);
    write_byte(16'h0531, 8'h7E);
    read_byte(16'h0530, 8'h01);
    read_byte(16'h0531, 8'h7E);
    write_byte(16'h0530, 8'h80);
    read_byte(16'h0531, 8'h0F);
    write_byte(16'h0530, 8'h40);
    read_byte(16'h0531, 8'h10);
    cfg_ram_mib = 7'd16;
    reset = 1; repeat (2) @(posedge clk); reset = 0;
    repeat (2) @(posedge clk);
    write_byte(16'h0530, 8'hF9);
    read_byte(16'h0531, 8'h0E);
    cfg_ram_mib = 7'd32;
    repeat (2) @(posedge clk);
    read_byte(16'h0531, 8'h0E);
    reset = 1; repeat (2) @(posedge clk); reset = 0;
    repeat (2) @(posedge clk);
    // docs/probes/XUNI-XE10-MEMRW.TXT at 32 MiB, in its order; 0x80 and 0x01 last, where they keep
    // this bench's own writes above.
    msw_is(8'h79, 8'h10); msw_is(8'hF9, 8'h1E);
    msw_is(8'h00, 8'h10); msw_is(8'h02, 8'h20); msw_is(8'h03, 8'h20);
    msw_is(8'h04, 8'h20); msw_is(8'h05, 8'h20); msw_is(8'h06, 8'h7E); msw_is(8'h07, 8'h7E);
    msw_is(8'h08, 8'h10); msw_is(8'h09, 8'h10);
    msw_is(8'h81, 8'h1E); msw_is(8'h82, 8'h1E); msw_is(8'h83, 8'h1E); msw_is(8'h84, 8'h1E);
    msw_is(8'h85, 8'h1E); msw_is(8'h86, 8'h00); msw_is(8'h87, 8'h00); msw_is(8'h88, 8'h0E);
    msw_is(8'h89, 8'h1E); msw_is(8'hFF, 8'h00);
    msw_is(8'h80, 8'h0F); msw_is(8'h01, 8'h7E);
    write_byte(16'h0530, 8'h79);
    write_byte(16'h0531, 8'h55);
    read_byte(16'h0531, 8'h55);
    msw_is(8'h09, 8'h55); msw_is(8'hF9, 8'h1E);
    cfg_ram_mib = 7'd16;
    reset = 1; repeat (2) @(posedge clk); reset = 0;
    repeat (2) @(posedge clk);
    msw_is(8'h79, 8'h55); msw_is(8'h89, 8'h0E);
    cfg_ram_mib = 7'd0;
    read_byte(16'h0033, 8'hF8);
    cal_cdat = 1'b1;
    read_byte(16'h0033, 8'hF9);
    cal_cdat = 1'b0;
    // Measured reset value (probes/PORTS.TXT, 2026-09-12): 0xB8, not 0xF9.
    read_byte(16'h0035, 8'hB8);
    write_byte(16'h0035, 8'hA5);
    read_byte(16'h0035, 8'hA5);
    write_byte(16'h0037, 8'h04);
    read_byte(16'h0035, 8'hA1);
    write_byte(16'h0037, 8'h05);
    read_byte(16'h0035, 8'hA5);
    // docs/probes/KIT13-XE10-PECHO.TXT:56 `X PECHO M37 c0=B8 c1=00 c2=B8`: the mode word 92 clears port C, and the
    // eight bit set/reset writes put it back.
    write_byte(16'h0035, 8'hB8);
    write_byte(16'h0037, 8'h92);
    read_byte(16'h0035, 8'h00);
    if (beep_mute) fail("the mode word 92 left port C bit 3 (the buzzer) set");
    for (int b = 0; b < 8; b++) write_byte(16'h0037, 8'((b << 1) | ((8'hB8 >> b) & 1)));
    read_byte(16'h0035, 8'hB8);
    if (!beep_mute) fail("port C bit 3 set by 0x37 0x07 did not mute the buzzer");
    write_byte(16'h0035, 8'hA5);
    write_byte(16'h0EE0, 8'h5A);
    if (post_writes != 1 || last_post_code != 8'h5A ||
        unmapped_writes != 0) begin
      $display("FAIL POST capture count=%0d code=%02x", post_writes,
               last_post_code);
      errors = errors + 1;
    end
    read_byte(16'h0060, 8'hC3);
    write_byte(16'h0062, 8'h0D);
    if (gdc_writes != 1 || last_gdc_addr != 8'h62 ||
        last_gdc_data != 8'h0D || unmapped_writes != 0) begin
      $display("FAIL GDC delegation count=%0d addr=%02x data=%02x",
               gdc_writes, last_gdc_addr, last_gdc_data);
      errors = errors + 1;
    end

    clear_flush_log();
    write_byte(16'h043D, 8'h12);
    if (top_bank != 4'd9) begin
      $display("FAIL top BIOS selection top_bank=%0d", top_bank);
      errors = errors + 1;
    end
    check_flush_once("top BIOS flush (one whole-L1 request)");

    // Reselecting the current state is not a mapping change, so it must not
    // pay for another 32 KiB invalidation (QEMU guards the same way).
    clear_flush_log();
    write_byte(16'h043D, 8'h12);
    if (flush_pulses != 0) begin
      $display("FAIL redundant 0x043D write emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end

    // With 0x043D's BIOS-top state latched a 0x043F bank select does NOT move the window:
    // docs/probes/SHADOWW.TXT `st06 043D=02 043F=E8 053D=1F F8000:0000=A1 F8E8F/90=00/04`,
    // the 0x043D write first (probe2.s sh_st_loop). The state is unchanged, so no flush.
    clear_flush_log();
    write_byte(16'h043F, 8'hE8);
    if (top_bank != 4'd9) begin
      $display("FAIL 0x043F=0xE8 under 0x043D=0x12 moved the window top_bank=%0d, want 9", top_bank);
      errors = errors + 1;
    end
    if (flush_pulses != 0) begin
      $display("FAIL held 0x043F bank select emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end

    // 0x043F: direct bank selection, 0xE0 | (bank << 1). This is what makes
    // the eight 32 KiB ROM banks reachable at all - under 0x043D's ITF state, which is
    // where the firmware makes every select (BANK6@0x5302 `out 0x43D,0x00` before its
    // `out 0x43F,0xE2`).
    write_byte(16'h043D, 8'h00);
    clear_flush_log();
    write_byte(16'h043F, 8'hE6);
    if (top_bank != 4'd3) begin
      $display("FAIL 0x043F bank select top_bank=%0d", top_bank);
      errors = errors + 1;
    end
    check_flush_once("bank select flush (one whole-L1 request)");

    write_byte(16'h043F, 8'h22);
    clear_flush_log();
    write_byte(16'h043F, 8'h24);
    if (top_bank != 4'd3 || ems_state != 2'd2) begin
      $display("FAIL EMS write touched the ROM window top_bank=%0d ems_state=%0d",
               top_bank, ems_state);
      errors = errors + 1;
    end
    check_flush_once("EMS state change flush (one whole-L1 request)");
    write_byte(16'h043F, 8'h22);
    if (ems_state != 2'd1) begin
      $display("FAIL 0x043F=0x22 ems_state=%0d, want 1 (the 64 KiB RAM page)", ems_state);
      errors = errors + 1;
    end
    write_byte(16'h043F, 8'h20);
    if (ems_state != 2'd0) begin
      $display("FAIL 0x043F=0x20 ems_state=%0d, want 0 (the identity: the BIOS writes it)", ems_state);
      errors = errors + 1;
    end
    clear_flush_log();
    write_byte(16'h043F, 8'h24);
    if (ems_state != 2'd0) begin
      $display("FAIL 0x043F=0x24 from the identity ems_state=%0d, want 0 (DMAROUTE-XE10 E1/E2: the planes stay)", ems_state);
      errors = errors + 1;
    end
    if (flush_pulses != 0) begin
      $display("FAIL 0x043F=0x24 from the identity emitted %0d flush request(s), want none (no map change)", flush_pulses);
      errors = errors + 1;
    end

    write_byte(16'h043F, 8'h22);
    clear_flush_log();
    write_byte(16'h043F, 8'hA0);
    if (top_bank != 4'd3 || ems_state != 2'd1) begin
      $display("FAIL 0xA0 cache flush changed top_bank=%0d ems_state=%0d, want 3/1 (unchanged)",
               top_bank, ems_state);
      errors = errors + 1;
    end
    check_flush_once("0x43F cache flush");

    clear_flush_log();
    write_byte(16'h043F, 8'h80);
    if (!top_shadow_en || top_bank != 4'd3 || ems_state != 2'd1) begin
      $display("FAIL 0x043F=0x80 top_shadow_en=%b top_bank=%0d ems_state=%0d, want 1/3/1 (0x8x leaves the EMS state alone)",
               top_shadow_en, top_bank, ems_state);
      errors = errors + 1;
    end
    check_flush_once("shadow-enable flush (one whole-L1 request)");
    clear_flush_log();
    write_byte(16'h043F, 8'h80);
    if (flush_pulses != 0) begin
      $display("FAIL redundant 0x043F=0x80 emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end
    write_byte(16'h043F, 8'hA0);
    if (!top_shadow_en || ems_state != 2'd1) begin
      $display("FAIL 0x043F=0xA0 top_shadow_en=%b ems_state=%0d, want 1/1 (unchanged)",
               top_shadow_en, ems_state);
      errors = errors + 1;
    end

    clear_flush_log();
    write_byte(16'h043D, 8'h10);
    if (top_bank != 4'd8) begin
      $display("FAIL ITF reselect top_bank=%0d", top_bank);
      errors = errors + 1;
    end
    check_flush_once("ITF flush (one whole-L1 request)");

    if (win0_sel !== 8'h08) begin
      $display("FAIL 0x0461 reset value %02x, expected 08", win0_sel);
      errors = errors + 1;
    end
    if (win0_sel_moved !== 1'b0) fail("win0_sel_moved set out of reset (the identity 08)");
    // Measured on the machine (probes/WIN.TXT, 2026-09-13, /WIN), first touch,
    // before anything wrote either port: 0x461 reads 09 and 0x463 reads 0B --
    // the identity 0x08 and the reset 0x0A, each with bit 0 reading back set.
    read_byte(16'h0461, 8'h09);
    read_byte(16'h0463, 8'h0B);

    clear_flush_log();
    write_byte(16'h0461, 8'h0E);
    if (win0_sel !== 8'h0E) begin
      $display("FAIL 0x0461 latch %02x", win0_sel);
      errors = errors + 1;
    end
    if (win0_sel_moved !== 1'b1) fail("win0_sel_moved not set after 0x0461 = 0E");
    check_flush_once("window 0 move");
    // Reselecting the current value is not a mapping change (QEMU guards the
    // same way), so it must not pay for another 128 KiB invalidation.
    clear_flush_log();
    write_byte(16'h0461, 8'h0E);
    if (flush_pulses != 0) begin
      $display("FAIL redundant 0x0461 write emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end
    clear_flush_log();
    write_byte(16'h0461, 8'h08);
    check_flush_once("window 0 restore");
    if (win0_sel_moved !== 1'b0) fail("win0_sel_moved still set after the 0x0461 = 08 restore");
    clear_flush_log();
    write_byte(16'h0461, 8'h09);
    if (win0_sel_moved !== 1'b0) fail("win0_sel_moved set by 0x0461 = 09 (maps as the identity 08)");
    if (win0_sel !== 8'h08 || flush_pulses != 0) begin
      $display("FAIL 0x0461 = 09 moved the page: state=%02x flushes=%0d",
               win0_sel, flush_pulses);
      errors = errors + 1;
    end
    read_byte(16'h0461, 8'h09);

    write_byte(16'h0461, 8'h00);
    if (win0_sel !== 8'h00) fail("0x0461 = 00 did not store page 0");
    if (win0_sel_moved !== 1'b1) fail("win0_sel_moved not set after 0x0461 = 00");
    read_byte(16'h0461, 8'h01);
    write_byte(16'h0461, 8'h0A);
    read_byte(16'h0461, 8'h0B);
    write_byte(16'h0461, 8'h0C);
    read_byte(16'h0461, 8'h0D);
    write_byte(16'h0461, 8'h0F);
    if (win0_sel !== 8'h0E) fail("0x0461 = 0F stored bit 0");
    read_byte(16'h0461, 8'h0F);
    write_byte(16'h0461, 8'h10);
    read_byte(16'h0461, 8'h11);
    write_byte(16'h0461, 8'h41);
    if (win0_sel !== 8'h40) fail("0x0461 = 41 stored bit 0");
    read_byte(16'h0461, 8'h41);
    write_byte(16'h0461, 8'h7F);
    if (win0_sel !== 8'h7E) fail("0x0461 = 7F stored bit 0");
    read_byte(16'h0461, 8'h7F);
    write_byte(16'h0461, 8'h08);

    clear_flush_log();
    write_byte(16'h0463, 8'h00);  read_byte(16'h0463, 8'h01);
    write_byte(16'h0463, 8'h08);  read_byte(16'h0463, 8'h09);
    write_byte(16'h0463, 8'h0A);  read_byte(16'h0463, 8'h0B);
    write_byte(16'h0463, 8'h0C);  read_byte(16'h0463, 8'h0D);
    write_byte(16'h0463, 8'h0E);  read_byte(16'h0463, 8'h0F);
    write_byte(16'h0463, 8'h0F);  read_byte(16'h0463, 8'h0F);
    write_byte(16'h0463, 8'h10);  read_byte(16'h0463, 8'h11);
    write_byte(16'h0463, 8'h41);  read_byte(16'h0463, 8'h41);
    if (flush_pulses != 0) begin
      $display("FAIL 0x0463 cost %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end
    write_byte(16'h0463, 8'h0A);

    if (!ide_rom_enable) begin
      $display("FAIL the option-ROM window is not open at reset");
      errors = errors + 1;
    end
    // The watchdog prints this nibble as G: [3] window, [2] 0x53D gate,
    // [1:0] 0x63C select (00 = the IDE option ROM, the Xe10's reset bank:
    // docs/probes/D8BANK-XE10.TXT reads FC).
    if (dbg_gate !== 4'hC) begin
      $display("FAIL IDE gate nibble %b, expected 1100", dbg_gate);
      errors = errors + 1;
    end
    clear_flush_log();
    write_byte(16'h053D, 8'h00);
    if (ide_rom_enable) begin
      $display("FAIL IDE ROM disable");
      errors = errors + 1;
    end
    check_flush_once("IDE ROM disable flush (one whole-L1 request)");
    clear_flush_log();
    write_byte(16'h053D, 8'h10);
    if (!ide_rom_enable) begin
      $display("FAIL IDE ROM not enabled by 0x53D bit 4");
      errors = errors + 1;
    end
    check_flush_once("IDE ROM enable flush (one whole-L1 request)");

    write_byte(16'h053D, 8'h02);
    if (ide_rom_enable) begin
      $display("FAIL 0x053D = 0x02 left the window open");
      errors = errors + 1;
    end
    write_byte(16'h053D, 8'h16);
    if (!ide_rom_enable) begin
      $display("FAIL 0x053D = 0x16 (the value before the BIOS call) closed the window");
      errors = errors + 1;
    end
    if (!bios_ram_gate) begin
      $display("FAIL 0x053D = 0x16 did not set the writable BIOS copy (bit 1)");
      errors = errors + 1;
    end

    write_byte(16'h053D, 8'h10);
    clear_flush_log();
    write_byte(16'h063C, 8'h03);
    if (!ide_rom_enable || flush_pulses != 1) begin
      $display("FAIL 0x063C write changed the window ide_en=%b flushes=%0d",
               ide_rom_enable, flush_pulses);
      errors = errors + 1;
    end
    write_byte(16'h053D, 8'h00);

    write_byte(16'h053D, 8'h00);
    clear_flush_log();
    write_byte(16'h053D, 8'h02);
    if (!bios_ram_gate) begin
      $display("FAIL 0x053D = 0x02 did not set the writable BIOS copy");
      errors = errors + 1;
    end
    check_flush_once("0x053D bit-1 flush (one whole-L1 request)");
    clear_flush_log();
    write_byte(16'h053D, 8'h02);
    if (flush_pulses != 0) begin
      $display("FAIL redundant 0x053D = 0x02 emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end
    write_byte(16'h053D, 8'h00);

    write_byte(16'h053D, 8'h10);
    if (bios_ram_gate) fail("0x053D = 0x10 left the writable BIOS copy set");
    read_byte(16'h053D, 8'h1D);
    write_byte(16'h053D, 8'h12);
    read_byte(16'h053D, 8'h1F);
    write_byte(16'h053D, 8'h10);
    read_raw(16'h053D, value);
    write_byte(16'h053D, value);
    if (bios_ram_gate) fail("a read-modify-write of a gate-clear 0x053D set the gate");
    write_byte(16'h053D, 8'h00);

    write_byte(16'h00F6, 8'h03);
    if (a20_enable) begin
      $display("FAIL A20 disable");
      errors = errors + 1;
    end

    write_byte(16'h00F6, 8'h02);
    if (!a20_enable) fail("0xF6 did not release A20");
    read_raw(16'h0035, value);
    write_byte(16'h0037, 8'h09);
    if (!a20_enable) fail("PPI port C bit 4 set moved A20");
    read_byte(16'h0035, value | 8'h10);
    write_byte(16'h0037, 8'h08);
    if (!a20_enable) fail("PPI port C bit 4 reset moved A20");
    read_byte(16'h0035, value & ~8'h10);
    write_byte(16'h00F6, 8'h03);
    read_byte(16'h00F1, 8'hFF);
    write_byte(16'h00F2, 8'h00);
    if (!a20_enable) begin
      $display("FAIL A20 enable");
      errors = errors + 1;
    end

    // 0xF6 reads 5E whether A20 is open or masked: docs/probes/A20MAP-XE10.TXT:2 `initial A20: F6=5E F2=FE`,
    // :9 `after masking: F6=5E F2=FF`.
    read_byte(16'h00F6, 8'h5E);
    write_byte(16'h00F6, 8'h03);
    read_byte(16'h00F6, 8'h5E);
    // Only 0x02 and 0x03 move the gate: NP2kai cpuio_of6 `switch(dat) { case 0x02: ...
    // case 0x03: ... }` and MAME pc9801.cpp a20_ctrl_w (`if(data == 0x02) ... else if
    // (data == 0x03) ... else logerror(...unmapped data write...)`). A read-modify-write
    // of the 0x5E it reads back, or any other byte with bit 1 set, leaves it alone.
    write_byte(16'h00F6, 8'h5E);
    if (a20_enable) fail("0xF6 = 0x5E (bit 1 set, not 0x02) released A20");
    write_byte(16'h00F6, 8'h02);
    write_byte(16'h00F6, 8'h07);
    if (!a20_enable) fail("0xF6 = 0x07 (bit 1 set, not 0x03) masked A20");
    write_byte(16'h00F6, 8'hFF);
    if (!a20_enable) fail("0xF6 = 0xFF (not 0x03) masked A20");
    read_byte(16'h00F6, 8'h5E);
    read_byte(16'h00F2, 8'hFE);
    write_byte(16'h00F6, 8'h03);
    read_byte(16'h00F2, 8'hFF);
    write_byte(16'h00F6, 8'h02);
    read_byte(16'h00F2, 8'hFE);

    // 0x9A0 is an index/data query (NP2kai gdc_i9a0, io/gdc.c:969-1030; probes/PROBE.TXT `FF 9A0 after writing 0x0A: 00`).
    read_byte(16'h09A0, 8'h01);
    write_byte(16'h09A0, 8'h0A);
    read_byte(16'h09A0, 8'h00);

    // 0x94: NP2kai fdc_i94 (io/fdc.c:1152-1170) returns 0x40, adds 0x20/0x10 only when `!(port & 0x10)`,
    // and 0x04 for the DIP switch's built-in-drive priority: 0x44 at port 0x94.
    read_byte(16'h0090, 8'h80);
    read_byte(16'h0092, 8'h80);
    read_byte(16'h0094, 8'h44);

    // 0x04BE: NP2kai fdc_i4be returns `fdc.rpm[(fdc.reg144 >> 5) & 3] | 0xfe`, and fdc_o4be with bit 4 set
    // stores bit 0 as that drive's RPM (io/fdc.c:1205-1221): FE, then FF after writing 0x51.
    read_byte(16'h04BE, 8'hFE);
    write_byte(16'h04BE, 8'h51);
    read_byte(16'h04BE, 8'hFF);
    write_byte(16'h04BE, 8'h00);
    read_byte(16'h04BE, 8'hFE);

    read_byte(16'h1235, 8'hFF);
    if (unmapped_reads != 16'd1 || last_unmapped_port != 16'h1235) begin
      $display("FAIL unmapped read accounting count=%0d last=%04x",
               unmapped_reads, last_unmapped_port);
      errors = errors + 1;
    end
    write_byte(16'h1234, 8'h55);
    if (unmapped_writes != 16'd1 || last_unmapped_port != 16'h1234) begin
      $display("FAIL unmapped write accounting count=%0d last=%04x",
               unmapped_writes, last_unmapped_port);
      errors = errors + 1;
    end

    read_byte(16'h0CF8, 8'hFF);
    read_byte(16'h0CFF, 8'hFF);

    // `in ax,7Ch` reads FFFF on the Xe10 (docs/probes/XE10T-XE10-AUDIT.TXT W007C); 0x7C is write-only, byte read open bus (probes/RDBACK.TXT:152).
    read_word(16'h007C, 16'hFFC3);
    read_word(16'h007E, 16'hFFC3);
    read_byte(16'h007C, 8'hC3);
    read_byte(16'h007D, 8'hFF);

    read_byte(16'h0042, 8'h94);
    read_byte(16'h0032, 8'h45);
    read_byte(16'h0044, 8'h81);
    read_byte(16'h00F4, 8'hFC);
    // docs/probes/KIT15-XE10-DMAMS2.TXT:28 `F4W w=04 f4=FC`, :30 `F4W w=05 f4=FD`: bit 0 reads back what was written.
    write_byte(16'h00F4, 8'h05);
    read_byte(16'h00F4, 8'hFD);
    write_byte(16'h00F4, 8'h04);
    read_byte(16'h00F4, 8'hFC);
    read_byte(16'h0134, 8'h0F);
    read_byte(16'h0434, 8'hBE);
    read_byte(16'h053E, 8'hFC);
    // 0x053E is a READ-ONLY STRAP, not a latch or a gate: the write below cannot move it.
    // Neither reference makes it a control register (NP2kai has no I/O 0x053E at all -- its
    // 0x0053E is a BIOS memory cell -- so a decode that latched it would be invented).
    write_byte(16'h053E, 8'h00);
    read_byte(16'h053E, 8'hFC);
    saw_dev_rd = 0;
    read_byte(16'h0188, 8'hC3);
    if (!saw_dev_rd || last_dev_rd_addr !== 16'h0188)
      fail("0x188 did not reach the device bus");
    saw_dev_rd = 0;
    read_byte(16'h018A, 8'hC3);
    if (!saw_dev_rd || last_dev_rd_addr !== 16'h018A)
      fail("0x18A did not reach the device bus");
    saw_dev_rd = 0;
    read_byte(16'h018C, 8'hC3);
    if (!saw_dev_rd || last_dev_rd_addr !== 16'h018C)
      fail("0x18C did not reach the device bus");
    saw_dev_rd = 0;
    read_byte(16'h018E, 8'hC3);
    if (!saw_dev_rd || last_dev_rd_addr !== 16'h018E)
      fail("0x18E did not reach the device bus");
    write_byte(16'h0A460, 8'h01);
    if (sound_extend !== 1'b1)
      fail("0xA460 bit 0 did not set the sound extension enable");
    write_byte(16'h0A460, 8'h00);
    if (sound_extend !== 1'b0)
      fail("0xA460 bit 0 did not clear the sound extension enable");
    // 0xA460 stores bit 1 as well: writes 02, 03, 00 read back 42, 43, 40
    // (docs/probes/XAUD-XE10-A460.TXT A460W `rb=42,43,40`).
    write_byte(16'h0A460, 8'h02);
    read_byte(16'h0A460, 8'h42);
    write_byte(16'h0A460, 8'h03);
    read_byte(16'h0A460, 8'h43);
    write_byte(16'h0A460, 8'h00);
    read_byte(16'h0A460, 8'h40);
    read_byte(16'h0F40, 8'hFF);
    read_byte(16'h0F44, 8'hFF);
    read_byte(16'h0F45, 8'hFF);
    // 0x063C is a latch the machine reads back, and its bits 1-0 are the 0xD8000
    // bank select (docs/probes/D8BANK-XE10.TXT: start FC; writes of FD, FE, FF read
    // back FD, FE, FF). The write above left 0x03 in it.
    read_byte(16'h063C, 8'h03);
    if (d8_bank !== 2'd3) fail("0x063C bits 1-0 do not reach the 0xD8000 bank select");
    write_byte(16'h063C, 8'hFD);
    read_byte(16'h063C, 8'hFD);
    if (d8_bank !== 2'd1) fail("0x063C = FD does not select bank 1");
    write_byte(16'h063C, 8'hFC);
    read_byte(16'h063C, 8'hFC);
    read_byte(16'h043F, 8'hC4);

    read_byte(16'h041E, 8'hFF);
    read_byte(16'h8F1F, 8'hFF);
    read_byte(16'h841E, 8'h7C);
    read_byte(16'h8A1E, 8'hFF);
    read_byte(16'h8F1E, 8'h98);
    write_byte(16'h8F1F, 8'h80);
    read_byte(16'h841E, 8'h7C);
    read_byte(16'h851E, 8'h02);
    read_byte(16'h861E, 8'h76);
    read_byte(16'h871E, 8'h3E);
    read_byte(16'h881E, 8'h7C);
    read_byte(16'h891E, 8'h7F);
    read_byte(16'h8A1E, 8'hFF);
    read_byte(16'h8B1E, 8'hBF);
    read_byte(16'h8C1E, 8'h7F);
    read_byte(16'h8D1E, 8'h7F);
    read_byte(16'h8E1E, 8'h49);
    read_byte(16'h8F1E, 8'h98);
    // Bank A's index 1
    // stores its bit 4 ALONE (its other bits go to port 0x31): the Xe10 reads 0x851E = 02
    // after the ITF's E3 merge and 12 after a write of 12 (docs/probes/XE10CFG-XE10-CFG0.TXT,
    // XE10CFG-XE10-CFGWR.TXT), so writing 0x5A reads back 0x02 | 0x10 = 0x12.
    write_byte(16'h851E, 8'h5A);
    read_byte(16'h851E, 8'h12);
    write_byte(16'h8F1F, 8'hC0);
    read_byte(16'h851E, 8'h80);
    write_byte(16'h851E, 8'hA5);
    read_byte(16'h851E, 8'hA5);
    read_byte(16'h841E, 8'h8F);
    read_byte(16'h8C1E, 8'h80);
    write_byte(16'h8C1E, 8'h3C);
    read_byte(16'h8C1E, 8'h3C);
    read_byte(16'h8F1E, 8'h80);
    write_byte(16'h8F1F, 8'h80);
    read_byte(16'h851E, 8'h12);
    read_byte(16'h841E, 8'h7C);

    begin
      integer ur0, uw0;
      reg [3:0] bank_before;
      ur0 = unmapped_reads;
      uw0 = unmapped_writes;

      read_raw(16'h9894, value);
      if (value[3] !== 1'b0) begin
        $display("FAIL 0x9894 bit 3 set: the ITF's 0xFCAF3 test would divert (byte=%02x)",
                 value);
        errors = errors + 1;
      end
      if (value !== 8'hF0)
        fail("0x9894 does not read the measured 0xF0");
      read_raw(16'h9892, value);
      if (value !== 8'hF0)
        fail("0x9892 does not read the measured 0xF0");

      // A write with the high nibble set leaves the byte: kit 2's 55, AA and the put-back F0
      // (docs/probes/KIT2-XE10-RISKY-989.TXT:38-42, 47, 49-53, 58) and FF here.
      write_byte(16'h9894, 8'hFF);
      write_byte(16'h9892, 8'hFF);
      read_raw(16'h9894, value);
      if (value !== 8'hF0) begin
        $display("FAIL out 0x9894/0x9892 moved the strap: byte=%02x", value);
        errors = errors + 1;
      end
      write_byte(16'h9892, 8'h00); write_byte(16'h9892, 8'h55); write_byte(16'h9892, 8'hAA);
      read_raw(16'h9892, value);
      if (value !== 8'hF0) fail("W989 9892 00/55/AA: 0x9892 does not read the machine's F0");
      write_byte(16'h9892, 8'h08);
      read_raw(16'h9892, value);
      if (value !== 8'hF8) fail("W989 9892 08: 0x9892 does not read the machine's F8");
      write_byte(16'h9892, 8'hF0);
      read_raw(16'h9892, value);
      if (value !== 8'hF8) fail("W989 9892 F0: the put-back moved 0x9892 off the machine's F8");
      read_raw(16'h9894, value);
      if (value !== 8'hF0) fail("W989 9892: 0x9894 does not read the machine's F0 (its own latch)");
      write_byte(16'h9894, 8'h00); write_byte(16'h9894, 8'h55); write_byte(16'h9894, 8'hAA);
      read_raw(16'h9894, value);
      if (value !== 8'hF0) fail("W989 9894 00/55/AA: 0x9894 does not read the machine's F0");
      write_byte(16'h9894, 8'h08);
      read_raw(16'h9894, value);
      if (value !== 8'hF8) fail("W989 9894 08: 0x9894 does not read the machine's F8");
      write_byte(16'h9894, 8'hF0);
      read_raw(16'h9894, value);
      if (value !== 8'hF8) fail("W989 9894 F0: the put-back moved 0x9894 off the machine's F8");
      // The POST's bit-3 branch clears both with 00 before its reset (BANK4@0x4AF5-0x4AFE:
      // `mov dx,0x9894`, `mov al,0`, `out dx,al`, `mov dx,0x9892`, `mov al,0`, `out dx,al`).
      write_byte(16'h9894, 8'h00);
      write_byte(16'h9892, 8'h00);
      read_raw(16'h9894, value);
      if (value !== 8'hF0) fail("out 0x9894,00 did not clear bit 3 (the POST branch would loop)");
      read_raw(16'h9892, value);
      if (value !== 8'hF0) fail("out 0x9892,00 did not clear bit 3");
      if (unmapped_reads != ur0)
        fail("decoded 0x9892/0x9894 reads incremented unmapped_reads");
      if (unmapped_writes != uw0)
        fail("decoded 0x9892/0x9894 writes incremented unmapped_writes");

      ur0 = unmapped_reads;
      read_raw(16'h9890, value);
      if (value !== 8'hFF) fail("0x9890 is decoded: the machine reads open bus 0xFF");
      read_raw(16'h9896, value);
      if (value !== 8'hFF) fail("0x9896 is decoded: the machine reads open bus 0xFF");
      read_raw(16'h98E0, value);
      if (value !== 8'hFF) fail("0x98E0 is decoded: the machine reads open bus 0xFF");
      if (unmapped_reads != ur0 + 16'd3)
        fail("0x9890/0x9896/0x98E0 reads did not count as unmapped");
      uw0 = unmapped_writes;
      write_byte(16'h98E0, 8'hFF);
      if (unmapped_writes != uw0 + 16'd1)
        fail("0x98E0 write was decoded: it must stay unmapped telemetry");

      read_byte(16'h9894, 8'hF0);
      reset_pulses = 0;
      bank_before = top_bank;
      ur0 = unmapped_reads;
      uw0 = unmapped_writes;
      write_byte(16'h00F0, 8'h01);
      if (reset_pulses == 0) fail("out 0xF0 did not request a CPU reset");
      if (a20_enable) fail("out 0xF0 did not mask A20");
      read_raw(16'h9894, value);
      if (value !== 8'hF0)
        fail("out 0xF0 moved the 0x9894 strap: it is a strap, not a latch");
      if (top_bank !== bank_before)
        fail("out 0xF0 moved the ROM window bank");
      read_byte(16'h00F0, 8'hA9);
      read_byte(16'h9892, 8'hF0);
      read_byte(16'h043F, 8'hC4);
      if (unmapped_writes != uw0 || unmapped_reads != ur0)
        fail("out 0xF0 traffic counted as unmapped");
      write_byte(16'h00F0, 8'h00);
      read_raw(16'h9894, value);
      if (value !== 8'hF0)
        fail("out 0xF0,0 moved the 0x9894 strap");
    end

    begin
      integer ur0, uw0;
      ur0 = unmapped_reads;
      uw0 = unmapped_writes;

      // 0x3FDB/0x3FDF is the PIT alias the authentic ITF's timer self-test uses
      // (BANK4@0x373). In this bench device_io_dout (0xC3) stands in for the PIT, so the
      // alias must reach the device bus with the PIT's chip select and answer the stub's byte
      // (not the fabric's 0xFF), besides keeping the unmapped counters still (below).
      read_raw(16'h3FDB, value);
      if (value !== 8'hC3) fail("0x3FDB (the PIT alias) did not answer the device bus's byte");
      read_raw(16'h3FDF, value);
      if (value !== 8'hC3) fail("0x3FDF (the PIT alias) did not answer the device bus's byte");

      read_byte(16'h063D, 8'hEC);          // bit 6 set (do NOT use QEMU's 0x04)
      read_byte(16'h063E, 8'hFE);
      read_byte(16'h063F, 8'h6C);
      // docs/probes/KIT13-XE10-CFGWR.TXT:13 `RT 063F was=6C wrote=93 got=DF`: bits 6, 3 and 2 read 1.
      write_byte(16'h063F, 8'h93);
      read_byte(16'h063F, 8'hDF);
      // docs/probes/KIT13-XE10-PECHO.TXT:26 `X PECHO P0149 af=00 w00=00 w5A=52 wA5=01 wFF=53 back=00`.
      write_byte(16'h0149, 8'h5A);
      read_byte(16'h0149, 8'h52);
      write_byte(16'h0149, 8'hA5);
      read_byte(16'h0149, 8'h01);
      write_byte(16'h0149, 8'hFF);
      read_byte(16'h0149, 8'h53);
      write_byte(16'h0149, 8'h00);
      read_byte(16'h0149, 8'h00);
      read_byte(16'h0436, 8'h04);
      read_byte(16'h0439, 8'h00);
      write_byte(16'h0439, 8'hB4);
      read_byte(16'h0439, 8'hB4);
      write_byte(16'h00F0, 8'h00);
      read_byte(16'h0439, 8'hB4);

      // 0x0610 reads open bus FF after a write (probes/RDBACK.TXT:161 `port=0610 ... wrote=1A after=FF`).
      write_byte(16'h0610, 8'h1F);
      read_byte(16'h0610, 8'hFF);
      if (dbg_itf_stage !== 8'h1F) begin
        $display("FAIL 0x610 did not reach the telemetry: dbg_itf_stage=%02x",
                 dbg_itf_stage);
        errors = errors + 1;
      end

      write_byte(16'h0001, 8'hFF); write_byte(16'h0001, 8'hFF);
      read_byte(16'h0001, 8'hFF);  read_byte(16'h0001, 8'hFF);
      write_byte(16'h0001, 8'h00); write_byte(16'h0001, 8'h00);
      read_byte(16'h0001, 8'h00);  read_byte(16'h0001, 8'h00);
      write_byte(16'h000F, 8'hA5); write_byte(16'h000F, 8'hA5);
      read_byte(16'h000F, 8'hA5);  read_byte(16'h000F, 8'hA5);

      // 0x534 is the cold/warm + soft-reset latch: it reads the Xe10's 0x7E
      // (docs/probes/XE10T-XE10-AUDIT.TXT B0534 `v=7E v2=7E`; QEMU's pc98_cpu_mode_read 0xEC
      // is not the machine), and a write with
      // bit 0 set asks for a reset and masks A20.
      read_byte(16'h0534, 8'h7E);
      reset_pulses = 0;
      write_byte(16'h0534, 8'h00);
      if (reset_pulses != 0) fail("0x534 write without bit 0 requested a reset");
      write_byte(16'h0534, 8'h01);
      if (reset_pulses == 0) fail("0x534 bit 0 did not request a reset");
      if (a20_enable) fail("0x534 soft reset did not mask A20");

      begin : reboot_save
      reg [3:0] bank_before;
      reg [7:0] portc_before;
      reg [7:0] d8_before, win0_before, win1_before;
      reg       ide_gate_before, bios_gate_before, iram_before, shadow_before;
      bank_before = top_bank;
      read_raw(16'h0035, portc_before);
      read_raw(16'h063C, d8_before);  win0_before = win0_sel;  read_raw(16'h0463, win1_before);
      ide_gate_before = ide_rom_enable;  bios_gate_before = bios_ram_gate;
      iram_before = ide_ram_gate;  shadow_before = top_shadow_en;
      write_byte(16'h053D, 8'h02);
      write_byte(16'h063C, 8'hFD);        // 0xD8000 shows BANK0, not the IDE ROM
      write_byte(16'h0461, 8'h0A);
      write_byte(16'h0463, 8'h0C);
      write_byte(16'h1E8E, 8'h81);
      write_byte(16'h043F, 8'h80);
      write_byte(16'h043D, 8'h02);
      if (top_bank != 4'd9) fail("0x043D=0x02 did not map the BIOS top before the reboot");
      write_byte(16'h0037, 8'h92);
      write_byte(16'h0037, 8'h07);
      write_byte(16'h0037, 8'h0B);
      write_byte(16'h0037, 8'h0F);
      write_byte(16'h0037, 8'h08);
      read_raw(16'h0035, value);
      if ((value & 8'hA0) != 8'hA0) fail("the BSR bytes 0x0B/0x0F did not set SHUT1/SHUT0");
      reset_pulses = 0;
      write_byte(16'h00F0, 8'h00);
      if (reset_pulses == 0) fail("the reboot's out 0xF0 did not request a CPU reset");
      if (top_bank != 4'd9) fail("out 0xF0 moved the ROM window (it must stay the BIOS top)");
      // BANK7@0xFD81F: `in al,dx / xor al,0x1 / out dx,al` on dx = 0x534.
      read_byte(16'h0534, 8'h7E);
      reset_pulses = 0;
      shadow_reset_pulses = 0;
      write_byte(16'h0534, 8'h7F);
      if (reset_pulses == 0) fail("the BIOS's 0x534 toggle did not request a reset");
      if (top_bank != 4'd8)
        fail("the 0x534 soft reset left the BIOS top mapped (re-entry loops at FD80:0000)");
      // ... and the memory-map latches take their machine-reset values (QEMU pc98_mem_reset).
      if (!ide_rom_enable) fail("the 0x534 reboot left the 0xD8000 IDE ROM gate shut");
      if (bios_ram_gate) fail("the 0x534 reboot left the BIOS RAM gate open");
      if (ide_ram_gate) fail("the 0x534 reboot left the IDE work-RAM gate open");
      read_byte(16'h063C, 8'hFC);
      if (win0_sel !== 8'h08 || win0_sel_moved) fail("the 0x534 reboot left window 0 moved");
      read_byte(16'h0463, 8'h0B);
      if (top_shadow_en) fail("the 0x534 reboot left the top-window shadow enabled");
      if (shadow_reset_pulses != 1)
        fail("the 0x534 reboot did not pulse soft_reboot exactly once");
      shadow_reset_pulses = 0;
      write_byte(16'h00F0, 8'h00);
      if (shadow_reset_pulses != 0) fail("out 0xF0 pulsed soft_reboot");
      if (bank_before == 4'd8)      write_byte(16'h043D, 8'h00);
      else if (bank_before == 4'd9) write_byte(16'h043D, 8'h02);
      else                          write_byte(16'h043F, {4'hE, bank_before[2:0], 1'b0});
      if (top_bank != bank_before) fail("the reboot case could not restore the ROM window");
      write_byte(16'h0035, portc_before);
      write_byte(16'h053D, {3'b000, ide_gate_before, 2'b00, bios_gate_before, 1'b0});
      write_byte(16'h063C, d8_before);
      write_byte(16'h0461, win0_before);
      write_byte(16'h0463, win1_before);
      write_byte(16'h1E8E, {7'b1000000, iram_before});
      if (shadow_before) write_byte(16'h043F, 8'h80);
      read_byte(16'h063C, d8_before);
      read_byte(16'h0463, win1_before);
      if (ide_rom_enable !== ide_gate_before || bios_ram_gate !== bios_gate_before ||
          win0_sel !== win0_before || ide_ram_gate !== iram_before ||
          top_shadow_en !== shadow_before)
        fail("the reboot case could not restore the memory-map latches");
      end

      write_byte(16'h00F6, 8'h02);
      if (!a20_enable) fail("0xF6 did not release A20 before the shutdown");
      begin : shutdown_reset
        reg [3:0] bank_tf;
        reg [7:0] win_tf;
        bank_tf = top_bank;
        win_tf  = win0_sel;
        reset_pulses = 0;
        @(negedge clk);
        triple_fault_reset = 1'b1;
        @(negedge clk);
        triple_fault_reset = 1'b0;
        repeat (2) @(negedge clk);
        if (reset_pulses == 0)
          fail("the CPU shutdown did not request a CPU reset");
        if (a20_enable)
          fail("the CPU shutdown did not mask A20");
        if (top_bank !== bank_tf)
          fail("the CPU shutdown moved the ROM window bank");
        if (win0_sel !== win_tf)
          fail("the CPU shutdown moved window 0");
      end
      write_byte(16'h00F2, 8'h00);

      // ARTIC timestamp counter: only that 0x5D is DECODED (not open bus) is asserted here.
      // That the counter ADVANCES, its rate and the 0x5D/0x5E mirror (NP2kai artic.c attaches
      // both to cnt[15:8]) belong to tb_pc9821_artic_word / _layout / _atomic: 400 clocks are
      // under two 307.2 kHz ticks, so this block cannot tell a frozen counter from a live one.
      read_raw(16'h005C, value);
      repeat (400) @(posedge clk);
      read_raw(16'h005D, value);
      if (value === 8'hFF) fail("ARTIC 0x5D read open bus");
      read_raw(16'h005E, value);

      read_byte(16'h7FDB, 8'hFF);   // docs/probes/KIT15-XE10-DMAMS2.TXT:26 `7fdb=FF`
      read_byte(16'h7FD9, 8'hEF);
      read_byte(16'h7FDD, 8'hF8);
      read_byte(16'h7FDF, 8'hFF);
      write_byte(16'h7FDD, 8'hFF);
      read_byte(16'h7FDD, 8'hF8);
      write_byte(16'h7FDF, 8'h93);
      write_byte(16'h7FDB, 8'h00);
      write_byte(16'hBFDB, 8'h08);
      // 0xA7: open bus FF, writes not counted (probes/R10.TXT 00A7=FF in all four states).
      write_byte(16'h00A7, 8'h01);
      write_byte(16'h00A7, 8'hFE);
      read_byte(16'h00A7, 8'hFF);
      write_byte(16'h0E05, 8'h00);
      write_byte(16'h0E00, 8'h00);
      write_byte(16'h0E0F, 8'h00);
      read_byte(16'h0E0F, 8'hFF);
      write_byte(16'h0FAA, 8'h03);
      write_byte(16'h0FAB, 8'h00);
      write_byte(16'h0FAC, 8'h00);
      read_byte(16'h0FAB, 8'hFF);
      if (last_unmapped_port == 16'h7FDB || last_unmapped_port == 16'h00A7 ||
          last_unmapped_port == 16'h0E0F || last_unmapped_port == 16'h0FAB)
        fail("a decoded port is still the last unmapped port");

      if (unmapped_reads != ur0 || unmapped_writes != uw0) begin
        $display("FAIL decoded ports still incremented unmapped counters rd %0d->%0d wr %0d->%0d",
                 ur0, unmapped_reads, uw0, unmapped_writes);
        errors = errors + 1;
      end
    end

    begin
      integer ur0, uw0;
      ur0 = unmapped_reads;
      uw0 = unmapped_writes;

      // 0x09A8: the 24/31 kHz select latch beside 0x9A0. Its power-up read is the
      // machine's 0x00 (probes/R10.TXT snapshot `09A8=00 09A9=FF` and
      // probes/PORTS.TXT `09A8 00`); the write round-trip is tb_pc9821_readback_sysports'.
      read_byte(16'h09A8, 8'h00);
      read_byte(16'h98D7, 8'h0D);
      write_byte(16'h98D7, 8'hFF);
      read_byte(16'h98D7, 8'h0D);

      // 0x0040: the printer data port. The machine reads 0x00
      // (probes/PORTS.TXT `0040 00`), in one state (a DOS prompt with no printer
      // session).
      read_byte(16'h0040, 8'h00);

      // 0x21/0x23/0x27/0x29 read 0x00 while 0x24/0x26 read 0xFF (the probes/PORTS.TXT rows of those ports).
      // The BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`); command 00 reads F0.
      write_byte(16'h0011, 8'h40);
      read_byte(16'h0011, 8'h00);
      read_byte(16'h001B, 8'h00);
      read_byte(16'h0021, 8'h00);
      read_byte(16'h0023, 8'h00);
      read_byte(16'h0027, 8'h00);
      read_byte(16'h0029, 8'h00);
      read_byte(16'h0013, 8'hFF);
      read_byte(16'h0015, 8'hFF);
      read_byte(16'h0017, 8'hFF);
      read_byte(16'h001D, 8'hFF);
      read_byte(16'h001F, 8'hFF);
      read_byte(16'h0025, 8'h00);

      read_raw(16'h0740, value);
      if (value !== 8'hC3) begin
        $display("FAIL 0x740 is not routed to the device bus: got %02x", value);
        errors = errors + 1;
      end

      if (unmapped_reads != ur0 || unmapped_writes != uw0) begin
        $display("FAIL the newly answered ports still incremented unmapped counters rd %0d->%0d wr %0d->%0d",
                 ur0, unmapped_reads, uw0, unmapped_writes);
        errors = errors + 1;
      end
    end

    // SET asks for RAM at 15-16 MiB, CLEAR enables the hole. NP2kai issue #107
    if (sys16m_en !== 1'b1) begin
      $display("FAIL 0x043B reset: sys16m_en=%b, want 1 (bit 2 clear: the system space enabled)", sys16m_en);
      errors = errors + 1;
    end
    write_byte(16'h043B, 8'h04);
    clear_flush_log();
    write_byte(16'h043B, 8'h00);
    if (sys16m_en !== 1'b1) begin
      $display("FAIL 0x043B=0x00: sys16m_en=%b, want 1 (the hole is enabled there)", sys16m_en);
      errors = errors + 1;
    end
    check_flush_once("0x043B sys16m remap sweep");
    clear_flush_log();
    write_byte(16'h043B, 8'h00);
    if (flush_pulses != 0) begin
      $display("FAIL redundant 0x043B = 0x00 emitted %0d flush request(s)", flush_pulses);
      errors = errors + 1;
    end
    // THE ITF'S OWN STAGE-0x25 WRITE (BANK4@0xF8906): 0x04 immediately before its
    // memory test, asking for RAM back at 15-16 MiB. Reading the bit straight
    // through instead put the hole where the test expected RAM.
    write_byte(16'h043B, 8'h04);
    if (sys16m_en !== 1'b0) begin
      $display("FAIL 0x043B=0x04: sys16m_en=%b, want 0 (RAM at 15-16 MiB, what the memory test needs)",
               sys16m_en);
      errors = errors + 1;
    end
    write_byte(16'h043B, 8'hFB);
    if (sys16m_en !== 1'b1) begin
      $display("FAIL 0x043B=0xFB: sys16m_en=%b, want 1 (bit 2 clear)", sys16m_en);
      errors = errors + 1;
    end
    read_byte(16'h043B, 8'hFB);
    write_byte(16'h043B, 8'h04);
    read_byte(16'h043B, 8'hFF);
    write_byte(16'h043B, 8'h00);
    read_byte(16'h043B, 8'hFB);
    // docs/probes/KIT2-XE10-RISKY-43B.TXT rows F3 and F7: after the write bit 3 reads 1 (F3 -> FB, F7 -> FF)
    write_byte(16'h043B, 8'hF3);
    if (sys16m_en !== 1'b1) begin
      $display("FAIL 0x043B=0xF3: sys16m_en=%b, want 1 (bit 2 clear: the hole enabled)", sys16m_en);
      errors = errors + 1;
    end
    read_byte(16'h043B, 8'hFB);
    write_byte(16'h043B, 8'hF7);
    if (sys16m_en !== 1'b0) begin
      $display("FAIL 0x043B=0xF7: sys16m_en=%b, want 0 (bit 2 set: plain RAM)", sys16m_en);
      errors = errors + 1;
    end
    read_byte(16'h043B, 8'hFF);
    write_byte(16'h043B, 8'hF3);
    read_byte(16'h043B, 8'hFB);
  // ==== VERDICT ====

    begin
      integer ur0, uw0;
      ur0 = unmapped_reads; uw0 = unmapped_writes;
      for (integer p = 0; p < 16; p = p + 1) read_byte(16'h04A0 + p, 8'hFF);
      write_byte(16'h04A4, 8'h00);
      if (unmapped_writes != uw0 || last_unmapped_port == 16'h04A4)
        fail("0x04A4 is still an unmapped port");
      if (unmapped_reads != ur0) fail("the EGC read arm incremented unmapped_reads");
    end

    // While the EGC is off, the register file is write-only in the other
    // direction too: every write is dropped, which is NP2kai's gate
    // (`if (!(vramop.operate & (1<<VOPBIT_EGC))) return;`, io/egc.c:24) and the
    // contract the module states.
    begin
      egc_gate = 1'b0;
      @(negedge clk);
      write_word(16'h04A4, 16'h3100);
      write_word(16'h04A0, 16'h1234);
      write_word(16'h04AE, 16'h0123);
      if (egc_ope !== 16'h0000)
        fail("0x4A4 latched with the EGC gate off");
      if (egc_access !== 16'hFFF0)
        fail("0x4A0 latched with the EGC gate off");
      if (egc_leng !== 16'h000F)
        fail("0x4AE latched with the EGC gate off");
    end

    // With the gate on, the 16-bit `out dx,ax` form latches both halves in the
    // order the firmware and the games use it (low byte at the even port, high
    // byte at the odd one -- NP2kai egc_o4a0 cases 0x00/0x01).
    begin
      egc_gate = 1'b1;
      @(negedge clk);
      write_word(16'h04A4, 16'h3100);
      if (egc_ope !== 16'h3100) begin
        $display("FAIL 0x4A4 = 0x3100 read back as %04x", egc_ope);
        errors = errors + 1;
      end
      write_word(16'h04A0, 16'hFFF0);
      if (egc_access !== 16'hFFF0) begin
        $display("FAIL 0x4A0 = 0xFFF0 read back as %04x", egc_access);
        errors = errors + 1;
      end
      write_word(16'h04A2, 16'h00FF);
      // The two COLOUR registers are gated the other way round from 0x4A8: 0x4A6/0x4AA take a
      // write only while 0x4A2's bits 13-14 name FG / BG, and are DROPPED while the pattern comes
      // from PAT (EGCWRITE.CSV W00_FG_x / W01_BG_x, docs/probes/egc-conformance; tb_pc9821_egc_regs
      // section D replays those rows). NP2kai's egc_o4a0 writes them unconditionally.
      write_word(16'h04A2, 16'h4000);
      write_word(16'h04A6, 16'h000A);
      write_word(16'h04A2, 16'h2000);
      write_word(16'h04AA, 16'h0005);
      write_word(16'h04A2, 16'h00FF);
      if (egc_fgbg !== 16'h00FF) begin
        $display("FAIL 0x4A2 latched as %04x", egc_fgbg);
        errors = errors + 1;
      end
      if (egc_fg !== 16'h000A || egc_bg !== 16'h0005) begin
        $display("FAIL 0x4A6/0x4AA latched as %04x/%04x", egc_fg, egc_bg);
        errors = errors + 1;
      end
      write_word(16'h04A8, 16'h1234);
      if (egc_mask !== 16'h1234) begin
        $display("FAIL 0x4A8 did not latch with 0x4A2 = 0x00FF (%04x)", egc_mask);
        errors = errors + 1;
      end
      write_word(16'h04A2, 16'h40FF);
      if (egc_fgbg !== 16'h40FF) begin
        $display("FAIL 0x4A2 = 0x40FF latched as %04x", egc_fgbg);
        errors = errors + 1;
      end
      write_word(16'h04A8, 16'hABCD);
      if (egc_mask !== 16'h1234) begin
        $display("FAIL 0x4A8 latched while 0x4A2 selected a colour quad (%04x)", egc_mask);
        errors = errors + 1;
      end
      // Only a 0x4AE write re-arms the shifter; 0x4AC, 0x4AD and 0x4AF do not
      // (docs/probes/KIT15-XE10-SHRA2.TXT:49 `cfg=W4AC5 c16=1 p0=000141270AD7935E`).
      // Nothing else in the file has a side effect, so the pulse count is exact:
      // the two word writes pulse once, on 0x4AE's lane.
      egc_shift_pulses = 0;
      write_word(16'h04AC, 16'h0300);
      write_word(16'h04AE, 16'h027F);
      if (egc_sft !== 16'h0300 || egc_leng !== 16'h027F) begin
        $display("FAIL 0x4AC/0x4AE latched as %04x/%04x", egc_sft, egc_leng);
        errors = errors + 1;
      end
      if (egc_shift_pulses != 1) begin
        $display("FAIL the shifter reload pulsed %0d times, want 1", egc_shift_pulses);
        errors = errors + 1;
      end
      egc_gate = 1'b0;
      @(negedge clk);
      write_word(16'h04A0, 16'hFFF0);
    end

    begin
      integer k, wrong, partial_seen;

      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h881E, 8'h2A);
      write_byte(16'h891E, 8'h00);
      @(negedge clk);
      if (dut.iobus_mem[4] !== 8'h2A || dut.iobus_mem[5] !== 8'h00)
        fail("the machine-reset seed check is vacuous: the guest writes never moved the store");

      gate_high_while_seeding = 1'b0;
      seed_monitor_armed = 1'b1;
      reset = 1'b1;
      repeat (3) @(posedge clk);
      reset = 1'b0;
      @(negedge clk);
      if (!dut.sdip_seq_active)
        fail("the machine-reset strobe did not start the DIP store walk");
      if (!cpu_reset_req)
        fail("the seed walk is running and the CPU's reset hold was NOT requested");
      partial_seen = 0;
      while (dut.sdip_seq_active) begin
        @(posedge clk);
        if (!cpu_reset_req)
          fail("the CPU-reset hold dropped while the seed walk was still running");
        if (dut.sdip_seq_idx <= 5'd5 && dut.iobus_mem[4] === 8'h2A) partial_seen = 1;
      end
      if (!partial_seen)
        fail("the walk was never observed with the store still partly corrupt: the hold check is vacuous");
      if (gate_high_while_seeding)
        fail("the CPU's reset_n was high while the store walk was writing it");

      @(negedge clk);
      wrong = 0;
      for (k = 0; k < 24; k = k + 1)
        if (dut.iobus_mem[k] !== sdip_powerup_shadow[k]) wrong = wrong + 1;
      if (wrong != 0) begin
        $display("FAIL the machine-reset seed left %0d of 24 store bytes off the power-up image", wrong);
        errors = errors + 1;
      end
      read_byte(16'h881E, 8'h7C);
      read_byte(16'h0439, 8'h00);
      read_byte(16'h891E, 8'h7F);
      read_byte(16'h841E, 8'h7C);

      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h881E, 8'h2A);
      @(negedge clk);
      reset = 1'b1;
      repeat (40) @(posedge clk);
      reset = 1'b0;
      repeat (3) @(posedge clk);
      if (dut.sdip_seq_active)
        fail("a reset window longer than the walk left the walk running at the release");
      if (cpu_reset_req)
        fail("a reset window longer than the walk still asked for a CPU-reset hold: the boot golden would move");
      wrong = 0;
      for (k = 0; k < 24; k = k + 1)
        if (dut.iobus_mem[k] !== sdip_powerup_shadow[k]) wrong = wrong + 1;
      if (wrong != 0) begin
        $display("FAIL the long-window seed left %0d of 24 store bytes off the power-up image", wrong);
        errors = errors + 1;
      end
      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h881E, 8'h2A);
      read_byte(16'h881E, 8'h2A);
      @(negedge clk);
      if (dut.iobus_mem[4] !== 8'h2A || dut.sdip_seq_active)
        fail("the machine-reset seed is still overwriting the store after it completed");
    end

    if (errors == 0) begin
        $display("TB_PC9821_IOBUS: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_IOBUS: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_IOBUS: TIMEOUT");
  end

endmodule
