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
  reg [10:0] gdc_ff2_base = 11'd0;
  reg [4:0]  gdc_ff2_ext = 5'd0;
  wire [15:0] gdc_ff2_state = {gdc_ff2_ext, gdc_ff2_base};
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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1), .FF2_W(16)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  reg  gate_cpu_run = 1'b1, gate_hps_apply_reset = 1'b0, gate_mem_busy = 1'b0;
  wire gate_cpu_reset_n;
  pc9821_cpu_reset_gate u_reset_gate (
    .clk(clk), .reset(reset), .cpu_run(gate_cpu_run), .hps_apply_reset(gate_hps_apply_reset),
    .cpu_reset_req(cpu_reset_req), .mem_busy(gate_mem_busy), .cpu_drain_busy(1'b0), .cpu_reset_n(gate_cpu_reset_n)
  );
  reg gate_high_while_seeding = 1'b0;
  reg seed_monitor_armed = 1'b0;
  always @(posedge clk)
    if (seed_monitor_armed && cpu_reset_req && gate_cpu_reset_n) gate_high_while_seeding <= 1'b1;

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
      @(negedge clk);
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
      @(negedge clk);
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
      @(negedge clk);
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
      @(negedge clk);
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
      @(negedge clk);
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
      @(negedge clk);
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
    repeat (26) @(posedge clk);
    write_byte(16'h8F1F, 8'h00);
    for (integer k = 0; k < 12; k = k + 1) read_raw(16'h841E + (k << 8), sdip_powerup_shadow[k]);
    write_byte(16'h8F1F, 8'h40);
    for (integer k = 0; k < 12; k = k + 1) read_raw(16'h841E + (k << 8), sdip_powerup_shadow[12 + k]);
    write_byte(16'h8F1F, 8'h00);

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
    // this bench's own writes above. Also assert read-only stability of 0x0530/0x0531 at cell 0x89
    // (0xF9/0x1E twice without writing 0x0531: docs/probes/MEMSW-XE10-MEMSW0.TXT:145-146).
    msw_is(8'h79, 8'h10); msw_is(8'hF9, 8'h1E);
    read_byte(16'h0530, 8'hF9); read_byte(16'h0530, 8'hF9);
    read_byte(16'h0531, 8'h1E); read_byte(16'h0531, 8'h1E);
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
    // V-RTL-12: 8255A / uPD71055 BSR decode ignores bits [6:4] whenever bit 7 is 0 (0x10..0x7F).
    write_byte(16'h0037, 8'h14);  // clear bit 2 with bits[6:4]=001
    read_byte(16'h0035, 8'hA1);
    write_byte(16'h0037, 8'h75);  // set bit 2 with bits[6:4]=111
    read_byte(16'h0035, 8'hA5);
    write_byte(16'h0037, 8'h5E);  // clear bit 7 with bits[6:4]=101
    read_byte(16'h0035, 8'h25);
    write_byte(16'h0037, 8'h3F);  // set bit 7 with bits[6:4]=011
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

    // docs/probes/SHBANK-XE10.TXT ALU 10: 0x043D=0x10 keeps the 0x043F bank latch (bank 3),
    // and switching from TOP (0x043D=0x02) back to bank 3 via 0x043D=0x10 emits one L1 flush.
    clear_flush_log();
    write_byte(16'h043D, 8'h10);
    if (top_bank != 4'd3) begin
      $display("FAIL ALU 10 reselect top_bank=%0d (want bank 3)", top_bank);
      errors = errors + 1;
    end
    write_byte(16'h043D, 8'h02);
    clear_flush_log();
    write_byte(16'h043D, 8'h10);
    if (top_bank != 4'd3) begin
      $display("FAIL 0x043D=0x10 from TOP top_bank=%0d (want bank 3)", top_bank);
      errors = errors + 1;
    end
    check_flush_once("0x043D=0x10 bank flush (one whole-L1 request)");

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
    // Earlier writes left rom_bank_43f=3 (0xE6) and EMS bit=1 (0x22): RISKY-XE10-43F.TXT -> 0x35.
    read_byte(16'h043F, 8'h35);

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
      // docs/probes/RISKY-XE10-989B.TXT: low nibble 3:0 is stored when high nibble is 0;
      // non-zero high nibbles (10, 18, 80, 88, FF) leave the latch unchanged from both F0 and F8.
      begin : chk_989b
        reg [15:0] p989;
        integer pi;
        for (pi = 0; pi < 2; pi = pi + 1) begin
          p989 = (pi == 0) ? 16'h9892 : 16'h9894;
          write_byte(p989, 8'h00); write_byte(p989, 8'h01); read_raw(p989, value);
          if (value !== 8'hF1) fail("989B: 01 did not read F1");
          write_byte(p989, 8'h00); write_byte(p989, 8'h02); read_raw(p989, value);
          if (value !== 8'hF2) fail("989B: 02 did not read F2");
          write_byte(p989, 8'h00); write_byte(p989, 8'h04); read_raw(p989, value);
          if (value !== 8'hF4) fail("989B: 04 did not read F4");
          write_byte(p989, 8'h00); write_byte(p989, 8'h07); read_raw(p989, value);
          if (value !== 8'hF7) fail("989B: 07 did not read F7");
          write_byte(p989, 8'h00); write_byte(p989, 8'h0F); read_raw(p989, value);
          if (value !== 8'hFF) fail("989B: 0F did not read FF");
          write_byte(p989, 8'h00); write_byte(p989, 8'h18); read_raw(p989, value);
          if (value !== 8'hF0) fail("989B: 18 after 00 moved latch off F0");
          write_byte(p989, 8'h08); write_byte(p989, 8'h80); read_raw(p989, value);
          if (value !== 8'hF8) fail("989B: 80 after 08 moved latch off F8");
          write_byte(p989, 8'h88); read_raw(p989, value);
          if (value !== 8'hF8) fail("989B: 88 after 08 moved latch off F8");
          write_byte(p989, 8'h07); read_raw(p989, value);
          if (value !== 8'hF7) fail("989B: 07 after 08 did not read F7");
          write_byte(p989, 8'h00); read_raw(p989, value);
          if (value !== 8'hF0) fail("989B: 00 did not clear latch back to F0");
        end
      end

      // docs/probes/SHBANK-XE10.TXT: 0x043D bit 1 and 0x043F=Ex are two independent latches.
      // AFT: 043D=02, 043F=E0/EE, 043D=00 shows bank 0/7 (not ITF); RE0: 043D=00, 043F=EE, 043D=00 stays bank 7;
      // UND: 043D=02, 043F=E0 stays TOP; ALU: 043D=00, 043F=EE, 043D=10/18 stays bank 7, 043D=12 shows TOP.
      begin : chk_shbank
        write_byte(16'h043D, 8'h02);
        write_byte(16'h043F, 8'hE0);
        if (top_bank !== 4'd9) fail("SHBANK UND E0: 043D=02 043F=E0 did not stay TOP");
        write_byte(16'h043D, 8'h00);
        if (top_bank !== 4'd0) fail("SHBANK AFT E0: 043D=02 043F=E0 043D=00 did not show bank 0");
        write_byte(16'h043D, 8'h02);
        write_byte(16'h043F, 8'hEE);
        if (top_bank !== 4'd9) fail("SHBANK UND EE: 043D=02 043F=EE did not stay TOP");
        write_byte(16'h043D, 8'h00);
        if (top_bank !== 4'd7) fail("SHBANK AFT EE: 043D=02 043F=EE 043D=00 did not show bank 7");
        write_byte(16'h043D, 8'h00);
        if (top_bank !== 4'd7) fail("SHBANK RE0 EE: second 043D=00 did not keep bank 7");
        write_byte(16'h043D, 8'h10);
        if (top_bank !== 4'd7) fail("SHBANK ALU 10: 043D=10 did not keep bank 7");
        write_byte(16'h043D, 8'h18);
        if (top_bank !== 4'd7) fail("SHBANK ALU 18: 043D=18 did not keep bank 7");
        write_byte(16'h043D, 8'h12);
        if (top_bank !== 4'd9) fail("SHBANK ALU 12: 043D=12 did not show TOP");
        // Restore ITF bank 4
        write_byte(16'h043D, 8'h00);
        write_byte(16'h043F, 8'hE8);
        if (top_bank !== 4'd4) fail("SHBANK restore: 043D=00 043F=E8 did not show ITF bank 4");
      end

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
      // rom_bank_43f=4 (0xE8) and EMS bit=1 (0x22) survive out 0xF0: RISKY-XE10-43F.TXT -> 0xC5.
      read_byte(16'h043F, 8'hC5);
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
      write_byte(16'h043F, 8'h22);
      write_byte(16'hA460, 8'h03);
      write_byte(16'h043B, 8'h04);
      write_byte(16'h043D, 8'h02);
      if (ems_state !== 2'd1 || !sound_extend || sys16m_en !== 1'b0)
        fail("precondition: failed to arm ems_state/sound_extend/sys16m_en before 0x534 reboot");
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
      // V-RTL-09: soft reboot resets ems_state, 0xA460 sound_extend/a460_b1, and 0x043B sys16m_en_q.
      if (ems_state !== 2'd0) fail("the 0x534 reboot left ems_state non-zero");
      if (sound_extend !== 1'b0) fail("the 0x534 reboot left sound_extend set");
      read_byte(16'hA460, 8'h40);
      if (sys16m_en !== 1'b1) fail("the 0x534 reboot left sys16m_en disabled");
      read_byte(16'h043B, 8'hFB);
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
      integer k, wrong, hold_cycles;
      reg [7:0] sdip_got;

      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h881E, 8'h2A);
      write_byte(16'h891E, 8'h00);
      read_byte(16'h881E, 8'h2A);
      read_byte(16'h891E, 8'h00);

      gate_high_while_seeding = 1'b0;
      seed_monitor_armed = 1'b1;
      reset = 1'b1;
      repeat (3) @(posedge clk);
      reset = 1'b0;
      @(posedge clk);
      @(negedge clk);
      if (!cpu_reset_req)
        fail("the seed walk is running and the CPU's reset hold was NOT requested");
      hold_cycles = 0;
      while (cpu_reset_req) begin
        @(posedge clk);
        hold_cycles = hold_cycles + 1;
        if (hold_cycles > 64) begin
          fail("the CPU-reset hold never released after the seed walk");
          break;
        end
      end
      if (hold_cycles < 18)
        fail("the CPU-reset hold lasted fewer than 18 cycles on a 3-cycle reset: the hold check is vacuous");
      if (gate_high_while_seeding)
        fail("the CPU's reset_n was high while the store walk was writing it");

      @(negedge clk);
      wrong = 0;
      write_byte(16'h8F1F, 8'h00);
      for (k = 0; k < 12; k = k + 1) begin
        read_raw(16'h841E + (k << 8), sdip_got);
        if (sdip_got !== sdip_powerup_shadow[k]) wrong = wrong + 1;
      end
      write_byte(16'h8F1F, 8'h40);
      for (k = 0; k < 12; k = k + 1) begin
        read_raw(16'h841E + (k << 8), sdip_got);
        if (sdip_got !== sdip_powerup_shadow[12 + k]) wrong = wrong + 1;
      end
      write_byte(16'h8F1F, 8'h00);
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
      if (cpu_reset_req)
        fail("a reset window longer than the walk still asked for a CPU-reset hold: the boot golden would move");
      wrong = 0;
      write_byte(16'h8F1F, 8'h00);
      for (k = 0; k < 12; k = k + 1) begin
        read_raw(16'h841E + (k << 8), sdip_got);
        if (sdip_got !== sdip_powerup_shadow[k]) wrong = wrong + 1;
      end
      write_byte(16'h8F1F, 8'h40);
      for (k = 0; k < 12; k = k + 1) begin
        read_raw(16'h841E + (k << 8), sdip_got);
        if (sdip_got !== sdip_powerup_shadow[12 + k]) wrong = wrong + 1;
      end
      write_byte(16'h8F1F, 8'h00);
      if (wrong != 0) begin
        $display("FAIL the long-window seed left %0d of 24 store bytes off the power-up image", wrong);
        errors = errors + 1;
      end
      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h881E, 8'h2A);
      repeat (5) @(posedge clk);
      read_byte(16'h881E, 8'h2A);
      if (cpu_reset_req)
        fail("the machine-reset seed is still asserting cpu_reset_req after it completed");
    end

    // ---- 0x043F readback (docs/probes/RISKY-XE10-43F.TXT, docs/probes/RISKY-XE10-43FSEQ.TXT) ----
    // Fail-first against the old constant 0xC4 readback.
    begin : chk_43f_readback
      // Verbatim 256-row capture replay from docs/probes/RISKY-XE10-43F.TXT in exact probe order:
      // each entry is {write_val, r1, r3} where r1 is read after 0x043F <- write_val and r3 is read
      // after the probe's put-back (0x043F <- 0x20, 0x043D <- 0x02). Low 7 bits match 256/256;
      // bit 7 floats on the Xe10 on bank 2/3 (r1 on E5/E6; r3 on E4/E5/E7), while the core drives
      // bank[2] deterministically (pc9821_iobus.sv).
      localparam [23:0] RISKY_43F [0:255] = '{
        24'h20C4C4, 24'h21C4C4, 24'h22C5C4, 24'h23C5C4, 24'h24C4C4, 24'h25C4C4, 24'h26C5C4, 24'h27C5C4,
        24'h28C4C4, 24'h29C4C4, 24'h2AC5C4, 24'h2BC5C4, 24'h2CC4C4, 24'h2DC4C4, 24'h2EC5C4, 24'h2FC5C4,
        24'h80C4C4, 24'h81C4C4, 24'h82C6C6, 24'h83C6C6, 24'h84C4C4, 24'h85C4C4, 24'h86C6C6, 24'h87C6C6,
        24'h88C4C4, 24'h89C4C4, 24'h8AC6C6, 24'h8BC6C6, 24'h8CC4C4, 24'h8DC4C4, 24'h8EC6C6, 24'h8FC6C6,
        24'hE00606, 24'hE10606, 24'hE21616, 24'hE31616, 24'hE426A6, 24'hE5A6A6, 24'hE6B636, 24'hE736B6,
        24'hE8C6C6, 24'hE9C6C6, 24'hEAD6D6, 24'hEBD6D6, 24'hECE6E6, 24'hEDE6E6, 24'hEEF6F6, 24'hEFF6F6,
        24'hA0F6F6, 24'hA1F6F6, 24'hA2F6F6, 24'hA3F6F6, 24'hA4F6F6, 24'hA5F6F6, 24'hA6F6F6, 24'hA7F6F6,
        24'hA8F6F6, 24'hA9F6F6, 24'hAAF6F6, 24'hABF6F6, 24'hACF6F6, 24'hADF6F6, 24'hAEF6F6, 24'hAFF6F6,
        24'hC0F2F2, 24'hC1F2F2, 24'hC2F6F6, 24'hC3F6F6, 24'hC4FAFA, 24'hC5FAFA, 24'hC6FEFE, 24'hC7FEFE,
        24'hC8F2F2, 24'hC9F2F2, 24'hCAF6F6, 24'hCBF6F6, 24'hCCFAFA, 24'hCDFAFA, 24'hCEFEFE, 24'hCFFEFE,
        24'h00FEFE, 24'h01FEFE, 24'h02FEFE, 24'h03FEFE, 24'h04FEFE, 24'h05FEFE, 24'h06FEFE, 24'h07FEFE,
        24'h08FEFE, 24'h09FEFE, 24'h0AFEFE, 24'h0BFEFE, 24'h0CFEFE, 24'h0DFEFE, 24'h0EFEFE, 24'h0FFEFE,
        24'h10FEFE, 24'h11FEFE, 24'h12FEFE, 24'h13FEFE, 24'h14FEFE, 24'h15FEFE, 24'h16FEFE, 24'h17FEFE,
        24'h18FEFE, 24'h19FEFE, 24'h1AFEFE, 24'h1BFEFE, 24'h1CFEFE, 24'h1DFEFE, 24'h1EFEFE, 24'h1FFEFE,
        24'h30FEFE, 24'h31FEFE, 24'h32FFFE, 24'h33FFFE, 24'h34FEFE, 24'h35FEFE, 24'h36FFFE, 24'h37FFFE,
        24'h38FEFE, 24'h39FEFE, 24'h3AFFFE, 24'h3BFFFE, 24'h3CFEFE, 24'h3DFEFE, 24'h3EFFFE, 24'h3FFFFE,
        24'h40FEFE, 24'h41FEFE, 24'h42FEFE, 24'h43FEFE, 24'h44FEFE, 24'h45FEFE, 24'h46FEFE, 24'h47FEFE,
        24'h48FEFE, 24'h49FEFE, 24'h4AFEFE, 24'h4BFEFE, 24'h4CFEFE, 24'h4DFEFE, 24'h4EFEFE, 24'h4FFEFE,
        24'h50FEFE, 24'h51FEFE, 24'h52FEFE, 24'h53FEFE, 24'h54FEFE, 24'h55FEFE, 24'h56FEFE, 24'h57FEFE,
        24'h58FEFE, 24'h59FEFE, 24'h5AFEFE, 24'h5BFEFE, 24'h5CFEFE, 24'h5DFEFE, 24'h5EFEFE, 24'h5FFEFE,
        24'h60FEFE, 24'h61FEFE, 24'h62FEFE, 24'h63FEFE, 24'h64FEFE, 24'h65FEFE, 24'h66FEFE, 24'h67FEFE,
        24'h68FEFE, 24'h69FEFE, 24'h6AFEFE, 24'h6BFEFE, 24'h6CFEFE, 24'h6DFEFE, 24'h6EFEFE, 24'h6FFEFE,
        24'h70FEFE, 24'h71FEFE, 24'h72FEFE, 24'h73FEFE, 24'h74FEFE, 24'h75FEFE, 24'h76FEFE, 24'h77FEFE,
        24'h78FEFE, 24'h79FEFE, 24'h7AFEFE, 24'h7BFEFE, 24'h7CFEFE, 24'h7DFEFE, 24'h7EFEFE, 24'h7FFEFE,
        24'h90FCFC, 24'h91FCFC, 24'h92FEFE, 24'h93FEFE, 24'h94FCFC, 24'h95FCFC, 24'h96FEFE, 24'h97FEFE,
        24'h98FCFC, 24'h99FCFC, 24'h9AFEFE, 24'h9BFEFE, 24'h9CFCFC, 24'h9DFCFC, 24'h9EFEFE, 24'h9FFEFE,
        24'hB0FEFE, 24'hB1FEFE, 24'hB2FEFE, 24'hB3FEFE, 24'hB4FEFE, 24'hB5FEFE, 24'hB6FEFE, 24'hB7FEFE,
        24'hB8FEFE, 24'hB9FEFE, 24'hBAFEFE, 24'hBBFEFE, 24'hBCFEFE, 24'hBDFEFE, 24'hBEFEFE, 24'hBFFEFE,
        24'hD0F2F2, 24'hD1F2F2, 24'hD2F6F6, 24'hD3F6F6, 24'hD4FAFA, 24'hD5FAFA, 24'hD6FEFE, 24'hD7FEFE,
        24'hD8F2F2, 24'hD9F2F2, 24'hDAF6F6, 24'hDBF6F6, 24'hDCFAFA, 24'hDDFAFA, 24'hDEFEFE, 24'hDFFEFE,
        24'hF00E0E, 24'hF10E0E, 24'hF21E1E, 24'hF31E1E, 24'hF42E2E, 24'hF52E2E, 24'hF63E3E, 24'hF73E3E,
        24'hF8CECE, 24'hF9CECE, 24'hFADEDE, 24'hFBDEDE, 24'hFCEEEE, 24'hFDEEEE, 24'hFEFEFE, 24'hFFFEFE
      };
      reg [7:0] got, wv, exp_r1, exp_r3;
      integer   idx;
      // Clean reset baseline: C4 = {bank=4, c4=01, w80=0, ems=0}
      @(negedge clk); reset = 1'b1; repeat (4) @(posedge clk); @(negedge clk); reset = 1'b0; repeat (2) @(posedge clk);
      read_byte(16'h043F, 8'hC4);
      // RISKY-XE10-43FSEQ.TXT representative rows
      write_byte(16'h043F, 8'h82); read_byte(16'h043F, 8'hC6);
      write_byte(16'h043F, 8'hC4); read_byte(16'h043F, 8'hCA);
      write_byte(16'h043F, 8'h80); read_byte(16'h043F, 8'hC8);
      write_byte(16'h043F, 8'h22); read_byte(16'h043F, 8'hC9);
      write_byte(16'h043F, 8'hA0); read_byte(16'h043F, 8'hC9);
      write_byte(16'h043F, 8'hE4); read_byte(16'h043F, 8'h29);
      write_byte(16'h043F, 8'h20); read_byte(16'h043F, 8'h28);
      // Full 256-row capture replay in RISKY-XE10-43F.TXT order with 20/02 put-backs
      @(negedge clk); reset = 1'b1; repeat (4) @(posedge clk); @(negedge clk); reset = 1'b0; repeat (2) @(posedge clk);
      for (idx = 0; idx < 256; idx = idx + 1) begin
        wv     = RISKY_43F[idx][23:16];
        exp_r1 = RISKY_43F[idx][15:8];
        exp_r3 = RISKY_43F[idx][7:0];
        write_byte(16'h043F, wv);
        read_raw(16'h043F, got);
        if (got[6:0] !== exp_r1[6:0] || ((wv != 8'hE5 && wv != 8'hE6) && got !== exp_r1)) begin
          $display("FAIL 0x043F capture row %0d val=%02x: read %02x, want %02x", idx, wv, got, exp_r1);
          errors = errors + 1;
        end
        write_byte(16'h043F, 8'h20);
        write_byte(16'h043D, 8'h02);
        read_raw(16'h043F, got);
        if (got[6:0] !== exp_r3[6:0] || ((wv != 8'hE4 && wv != 8'hE5 && wv != 8'hE7) && got !== exp_r3)) begin
          $display("FAIL 0x043F put-back row %0d val=%02x: read %02x, want %02x", idx, wv, got, exp_r3);
          errors = errors + 1;
        end
      end
      // Soft reboot (0x534) restores 0x043F readback to C4
      write_byte(16'h0534, 8'h01);
      read_byte(16'h043F, 8'hC4);
    end

    // V-RTL-13: 1-cycle reset lag on p31_lat / seed_src_moved / msw_w19 across OSD RAM-size reset.
    begin : chk_v_rtl_13
      // 1) 1-cycle reset after flipping gdc_clock_5m must update port 0x31 immediately (no 1-cycle lag).
      @(negedge clk); gdc_clock_5m = 1'b0; text_lines_20 = 1'b0; msw_hold = 1'b0; floppy_mode = 2'd1;
      reset = 1'b1; repeat (30) @(posedge clk); @(negedge clk); reset = 1'b0; repeat (2) @(posedge clk);
      read_byte(16'h0031, 8'hF3);
      @(negedge clk); gdc_clock_5m = 1'b1;
      reset = 1'b1; @(posedge clk); @(negedge clk); reset = 1'b0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      read_byte(16'h0031, 8'h73);

      // 2) Strap change on the LAST cycle of a held reset must still re-seed SDIP and port 0x31.
      @(negedge clk); reset = 1'b1;
      repeat (30) @(posedge clk);
      @(negedge clk); gdc_clock_5m = 1'b0; text_lines_20 = 1'b1; msw_hold = 1'b1;
      @(posedge clk); // last cycle of reset with new straps
      @(negedge clk); reset = 1'b0;
      @(posedge clk);
      @(negedge clk);
      if (!cpu_reset_req)
        fail("V-RTL-13: last-cycle strap change did not launch SDIP seed walk");
      while (cpu_reset_req) @(negedge clk);
      read_byte(16'h0031, 8'hEB);
      read_byte(16'h871E, 8'h9E);

      // 3) Guest write to 0x0530=0x89 (cell 5'h19) must NOT lock out new OSD RAM size after reset,
      //    while guest NVRAM write to another cell (0x79) still persists across reset.
      @(negedge clk); gdc_clock_5m = 1'b0; text_lines_20 = 1'b0; msw_hold = 1'b0;
      cfg_ram_mib = 7'd16;
      reset = 1'b1; repeat (2) @(posedge clk); @(negedge clk); reset = 1'b0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      write_byte(16'h0530, 8'h79); write_byte(16'h0531, 8'h42);
      write_byte(16'h0530, 8'h89); write_byte(16'h0531, 8'h5A);
      read_byte(16'h0531, 8'h5A);
      @(negedge clk); cfg_ram_mib = 7'd32;
      reset = 1'b1; @(posedge clk); @(negedge clk); reset = 1'b0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      msw_is(8'h89, 8'h1E);
      msw_is(8'h79, 8'h42);
    end

    // R4 colliding-event check: a guest SDIP write (sdip_guest_we) landing while the 24-cycle
    // SDIP factory seed walk (sdip_seq_active) is running must stall the walk for 1 cycle rather
    // than silently skipping the seed write for the active sdip_seq_idx.
    begin : chk_sdip_guest_we_during_seed
      integer   k;
      reg [7:0] sdip_got;

      @(negedge clk);
      gdc_clock_5m = 1'b0; text_lines_20 = 1'b0; msw_hold = 1'b0; floppy_mode = 2'd1;
      reset = 1'b1; repeat (30) @(posedge clk); @(negedge clk); reset = 1'b0; repeat (2) @(posedge clk);
      while (cpu_reset_req) @(posedge clk);

      // Keep sdip_ctrl writable (0x80 persists across 0x0534 soft_reboot) and poison bank A slots 2..11.
      write_byte(16'h8F1F, 8'h80);
      for (k = 2; k < 12; k = k + 1)
        write_byte(16'h841E + (k << 8), ~sdip_powerup_shadow[k]);

      // Launch the 24-cycle SDIP seed walk via soft_reboot (0x0534 = 0x01), then immediately
      // issue a guest SDIP write to slot 0 (0x841E) so sdip_guest_we collides with sdip_seq_active.
      write_byte(16'h0534, 8'h01);
      write_byte(16'h841E, sdip_powerup_shadow[0]);

      while (cpu_reset_req) @(posedge clk);
      repeat (2) @(posedge clk);

      write_byte(16'h8F1F, 8'h00);
      for (k = 2; k < 12; k = k + 1) begin
        read_raw(16'h841E + (k << 8), sdip_got);
        if (sdip_got !== sdip_powerup_shadow[k]) begin
          $display("FAIL R4 sdip seed skipped slot %0d (port %04x): got %02x, want %02x",
                   k, 16'h841E + (k << 8), sdip_got, sdip_powerup_shadow[k]);
          errors = errors + 1;
        end
      end
    end

    // Real Xe10 0x09A0 full 256-index map (docs/probes/LNX-XE10-P9A0EXT.TXT, LNX-XE10-P6AQ20.TXT)
    // and 0x09A2 2-bit upper-nibble latch (docs/probes/LNX-XE10-BIOS_IO_SUSPECTS.TXT, LNX-XE10-P6AQ20.TXT).
    begin : chk_xe10_09a0_09a2
      integer idx;
      reg [7:0] exp_9a0;
      reg [15:0] ur0, uw0;

      // 0x09A0 full 256-index sweep with all gdc_ff2_state/gdc_ff2_ext bits cleared:
      // 0x00, 0x06, 0x0B, 0x0C, 0x0E, 0x0F -> 0xFF; 0x01..0x05, 0x07..0x0A, 0x0D -> 0x00;
      // 0x10..0x17 -> 0x00; 0x18..0x1F -> 0xFF; 0x20..0x24 -> 0x00; 0x25..0xFF -> 0xFF.
      gdc_ff2_base = 11'd0;
      gdc_ff2_ext  = 5'd0;
      for (idx = 0; idx < 256; idx = idx + 1) begin
        write_byte(16'h09A0, idx[7:0]);
        if (idx == 'h00 || idx == 'h06 || idx == 'h0B || idx == 'h0C || idx == 'h0E || idx == 'h0F ||
            (idx >= 'h18 && idx <= 'h1F) || (idx >= 'h25))
          exp_9a0 = 8'hFF;
        else
          exp_9a0 = 8'h00;
        read_byte(16'h09A0, exp_9a0);
      end

      // 0x09A0 extended indices 0x20..0x23 follow gdc_ff2_ext[3:0] individually,
      // and q9a0_dis (gdc_ff2_ext[4]) forces ALL 0x09A0 reads to 0xFF.
      for (idx = 0; idx < 4; idx = idx + 1) begin
        gdc_ff2_ext = 5'd1 << idx;
        write_byte(16'h09A0, 8'h20); read_byte(16'h09A0, (idx == 0) ? 8'h01 : 8'h00);
        write_byte(16'h09A0, 8'h21); read_byte(16'h09A0, (idx == 1) ? 8'h01 : 8'h00);
        write_byte(16'h09A0, 8'h22); read_byte(16'h09A0, (idx == 2) ? 8'h01 : 8'h00);
        write_byte(16'h09A0, 8'h23); read_byte(16'h09A0, (idx == 3) ? 8'h01 : 8'h00);
        write_byte(16'h09A0, 8'h24); read_byte(16'h09A0, 8'h00);
      end
      gdc_ff2_ext = 5'b10000;
      write_byte(16'h09A0, 8'h01); read_byte(16'h09A0, 8'hFF);
      write_byte(16'h09A0, 8'h08); read_byte(16'h09A0, 8'hFF);
      write_byte(16'h09A0, 8'h10); read_byte(16'h09A0, 8'hFF);
      write_byte(16'h09A0, 8'h20); read_byte(16'h09A0, 8'hFF);
      gdc_ff2_ext = 5'd0;
      write_byte(16'h09A0, 8'h01); read_byte(16'h09A0, 8'h00);

      // 0x09A2: resets to 0x00, stores bits [7:6] only (& 0xC0), and must not count as unmapped.
      ur0 = unmapped_reads;
      uw0 = unmapped_writes;
      read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h01); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h02); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h04); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h08); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h10); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h20); read_byte(16'h09A2, 8'h00);
      write_byte(16'h09A2, 8'h40); read_byte(16'h09A2, 8'h40);
      write_byte(16'h09A2, 8'h80); read_byte(16'h09A2, 8'h80);
      write_byte(16'h09A2, 8'hC0); read_byte(16'h09A2, 8'hC0);
      write_byte(16'h09A2, 8'h55); read_byte(16'h09A2, 8'h40);
      write_byte(16'h09A2, 8'hAA); read_byte(16'h09A2, 8'h80);
      write_byte(16'h09A2, 8'hFF); read_byte(16'h09A2, 8'hC0);
      write_byte(16'h09A2, 8'h00); read_byte(16'h09A2, 8'h00);
      if (unmapped_reads != ur0 || unmapped_writes != uw0) begin
        $display("FAIL 0x09A2 bumped unmapped counters rd=%0d->%0d wr=%0d->%0d",
                 ur0, unmapped_reads, uw0, unmapped_writes);
        errors = errors + 1;
      end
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
