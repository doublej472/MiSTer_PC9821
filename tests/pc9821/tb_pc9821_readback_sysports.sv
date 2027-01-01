`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The system-port read-backs, against NP2kai and the machine captures: 0x9A0 is the extended-video INDEX/DATA QUERY (write the index, read the indexed bit; un-written it answers the machine's 0x01), 0x043B round-trips the guest's own bit-2 request on the machine's base byte, the bus mouse's uPD8255 PPI answers its live latches through NP2kai's mode-masked read model (mouseif.c), the printer trio echoes lastData and the strobe latch and 0x42 stays 94 after seven DC1 bytes (docs/probes/XAUTO2-XE10-KBDK.TXT:70, where NP2kai clears bit 2 once), 0x11 returns the DMA status register and clears its low nibble on the read, and 0x00BE/0x00BF decode the FDD channel-group media strap instead of floating. 0xA460 reads the board ID 0x40 with the extension-enable bit 0 following the guest's write (0x40 as found, 0x41 once enabled; docs/probes/OPNA.TXT:6). 0x006C is a latch of bits 7-4 that reads 00 as found, 70 after a write of 70, 50 after 5A and 00 again after 00 (docs/probes/KIT1-XE10-CFGWR.TXT:8-9 `RT 006C was=00 wrote=70 got=70`, `wrote=5A got=50`), where the core read open bus FF and NP2kai attaches nothing. The 0x09A0 query indices 06, 0C, 0E and 0F read FF, as every Xe10 boot of kit 15 reads them (docs/probes/KIT15-XE10-Q9A0R.TXT:1; FAIL-FIRST: 00, NP2kai's answer).

module tb_pc9821_readback_sysports;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  // Floppy mode list position 1, 1M (0x861E = 0x76): the measured machine, whose capture
  // (docs/probes/FDMODE-XE10.TXT, 0x00BE = FF) P13 cites. The OSD default, position 0 =
  // Auto (1M), reads 0x00BE bit 2 clear (tb_pc9821_floppy_mode).
  reg  [1:0] floppy_mode = 2'd1;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;

  reg clk = 0;
  always #10 clk = ~clk;

  reg reset = 1;
  reg triple_fault_reset = 0;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0]  cpu_be = 0;
  reg        cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg [7:0]  debug_status = 8'hA5;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  reg [7:0]  device_io_dout = 8'hC3;
  reg        device_rd_wait = 1'b0;
  reg        egc_gate = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire       sdip_seed_pulse;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  wire  [3:0] top_bank;
  wire        sound_extend;
  wire  [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire        ide_rom_enable, bios_ram_gate, a20_enable, cpu_reset_req;
  wire ide_ram_gate;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire  [7:0] post_code;
  wire        post_write;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire  [3:0] dbg_gate;
  wire  [7:0] dbg_itf_stage;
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
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;

  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;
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
  // ==== DUT ====
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;   // 0x063C bits 1-0 (the 0xD8000 bank select); unused here

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  integer errors = 0, cases = 0;

  // ==== CHECKS ====
  task automatic wr(input [15:0] portnum, input [7:0] data);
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

  task automatic rd1(input [15:0] portnum, output [7:0] data);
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

  task automatic rd_is(input [15:0] portnum, input [7:0] want, input [8*72-1:0] what);
    reg [7:0] got;
    begin
      cases = cases + 1;
      rd1(portnum, got);
      if (got !== want) begin
        $display("MISMATCH %0s: port %04x read %02x, expected %02x", what, portnum, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = %02x", what, got);
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ==== P1: 0x9A0 is the extended-video index/query =====================
    // Un-written: the machine's 0x01 (the power-up index is unmeasured).
    rd_is(16'h09A0, 8'h01, "P1 un-written answers the machine's 01");
    rd_is(16'h006C, 8'h00, "6C as found = 00");
    wr(16'h006C, 8'h70); rd_is(16'h006C, 8'h70, "6C after a write of 70 = 70");
    wr(16'h006C, 8'h00); rd_is(16'h006C, 8'h00, "6C written back 00 = 00");
    wr(16'h006C, 8'h5A); rd_is(16'h006C, 8'h50, "6C after a write of 5A = 50 (bits 3-0 read 0)");
    // docs/probes/KIT2-XE10-P6C.TXT:4-8 `P6C w=80 r=80`, `P6C w=FF r=F0`
    wr(16'h006C, 8'h80); rd_is(16'h006C, 8'h80, "6C after a write of 80 = 80");
    wr(16'h006C, 8'hFF); rd_is(16'h006C, 8'hF0, "6C after a write of FF = F0");
    wr(16'h006C, 8'h00); rd_is(16'h006C, 8'h00, "6C written back 00 again = 00");
    rd_is(16'hA460, 8'h40, "A460 as found = board ID 0x40, extension clear");
    wr(16'hA460, 8'h01); rd_is(16'hA460, 8'h41, "A460 after enabling the extension = 0x41");
    wr(16'hA460, 8'h00); rd_is(16'hA460, 8'h40, "A460 after clearing it = 0x40");
    wr(16'h09A0, 8'h00); rd_is(16'h09A0, 8'hFF, "P1 index 0 answers FF");
    wr(16'h09A0, 8'h01); rd_is(16'h09A0, 8'h00, "P1 index 1 = mode1[1], clear");
    wr(16'h09A0, 8'h02); rd_is(16'h09A0, 8'h00, "P1 index 2 = mode1[4], clear");
    wr(16'h09A0, 8'h03); rd_is(16'h09A0, 8'h00, "P1 index 3 = mode1[7], clear");
    wr(16'h09A0, 8'h04); rd_is(16'h09A0, 8'h00, "P1 index 4 = mode2[0], clear");
    wr(16'h09A0, 8'h05); rd_is(16'h09A0, 8'h00, "P1 index 5 = PLAZMA, clear");
    // docs/probes/KIT15-XE10-Q9A0R.TXT:1 `i06=FF` and `i0C=FF i0D=00 i0E=FF i0F=FF`, every boot; NP2kai gdc_i9a0 answers 0.
    wr(16'h09A0, 8'h06); rd_is(16'h09A0, 8'hFF, "P1 index 6 reads FF (KIT15 Q9A0R)");
    wr(16'h09A0, 8'h07); rd_is(16'h09A0, 8'h00, "P1 index 7 = mode2[2], clear");
    wr(16'h09A0, 8'h08); rd_is(16'h09A0, 8'h00, "P1 index 8 = mode2[3], clear");
    wr(16'h09A0, 8'h09); rd_is(16'h09A0, 8'h00, "P1 index 9 = clock[0], clear");
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h00, "P1 index 0x0A = analog-256, clear (the machine's write-then-read 00)");
    // Index 0x0B reads 0xFF on the Xe10 (docs/probes/RDBACK.TXT `port=09A0 before=01 wrote=0B after=FF back=00`); NP2kai gdc_i9a0 answers 1.
    wr(16'h09A0, 8'h0B); rd_is(16'h09A0, 8'hFF, "P1 index 0x0B reads FF on the machine (RDBACK.TXT)");
    wr(16'h09A0, 8'h01); rd_is(16'h09A0, 8'h00, "P1 RDBACK.TXT's restore: index 1 reads back=00");
    wr(16'h09A0, 8'h0C); rd_is(16'h09A0, 8'hFF, "P1 index 0x0C reads FF (KIT15 Q9A0R)");
    wr(16'h09A0, 8'h0D); rd_is(16'h09A0, 8'h00, "P1 index 0x0D = analog-256E, clear");
    wr(16'h09A0, 8'h0E); rd_is(16'h09A0, 8'hFF, "P1 index 0x0E reads FF (KIT15 Q9A0R)");
    wr(16'h09A0, 8'h0F); rd_is(16'h09A0, 8'hFF, "P1 index 0x0F reads FF (KIT15 Q9A0R)");
    gdc_ff2_state = 11'h609;
    wr(16'h09A0, 8'h01); rd_is(16'h09A0, 8'h01, "P1 index 1 follows mode1[1] live");
    wr(16'h09A0, 8'h02); rd_is(16'h09A0, 8'h00, "P1 index 2 follows mode1[4] live");
    wr(16'h09A0, 8'h04); rd_is(16'h09A0, 8'h01, "P1 index 4 follows mode2[0] live");
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h01, "P1 index 0x0A follows analog-256 live");
    wr(16'h09A0, 8'h0D); rd_is(16'h09A0, 8'h01, "P1 index 0x0D follows analog-256E live");
    // Index 2 is MODE FF1 bit 4, the 200-line bit (docs/probes/LINE200-XE10.TXT:2 `LINE200 STATE A 68=09
    // LR=02 ZOOM=00 9A0.02=01`, :3 `LINE200 STATE B 68=08 LR=02 ZOOM=00 9A0.02=00`).
    gdc_ff2_state = 11'h002;
    wr(16'h09A0, 8'h02); rd_is(16'h09A0, 8'h01, "P1 index 2 under 68 <- 09 (LINE200 A)");
    gdc_ff2_state = 11'h000;
    wr(16'h09A0, 8'h02); rd_is(16'h09A0, 8'h00, "P1 index 2 under 68 <- 08 (LINE200 B)");
    // gdc.clock bit 1 reads only at index 9, beside bit 0 (docs/probes/KIT14-XE10-Q9A0.TXT:35
    // `C11 q00=FF q04=00 q07=00 q08=00 q09=03`, :38 `C10 q00=FF q04=00 q07=00 q08=00 q09=02`); NP2kai ORs it into
    // every index (`ret |= (gdc.clock & 2)`).
    gdc_ff2_state = 11'h100;
    wr(16'h09A0, 8'h01); rd_is(16'h09A0, 8'h00, "P1 index 1: no clock bit (KIT14 Q9A0)");
    wr(16'h09A0, 8'h04); rd_is(16'h09A0, 8'h00, "P1 index 4: no clock bit (KIT14 Q9A0 C10 q04=00)");
    wr(16'h09A0, 8'h07); rd_is(16'h09A0, 8'h00, "P1 index 7: no clock bit (KIT14 Q9A0 C10 q07=00)");
    wr(16'h09A0, 8'h08); rd_is(16'h09A0, 8'h00, "P1 index 8: no clock bit (KIT14 Q9A0 C10 q08=00)");
    wr(16'h09A0, 8'h0D); rd_is(16'h09A0, 8'h00, "P1 index 0x0D: no clock bit (KIT14 Q9A0 C10 q0D=00)");
    wr(16'h09A0, 8'h09); rd_is(16'h09A0, 8'h02, "P1 index 9 reads clock bit 1 (KIT14 Q9A0 C10 q09=02)");
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h00, "P1 index 0x0A: no clock bit (XAUTO2 RAST2 q0A=00)");
    gdc_ff2_state = 11'h180;
    wr(16'h09A0, 8'h09); rd_is(16'h09A0, 8'h03, "P1 index 9 reads both clock bits (KIT14 Q9A0 C11 q09=03)");
    wr(16'h09A0, 8'h04); rd_is(16'h09A0, 8'h00, "P1 index 4 under both clock bits (KIT14 Q9A0 C11 q04=00)");
    gdc_ff2_state = 11'h300;
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h01, "P1 index 0x0A: 256 set, no clock bit (RAST2 q0A=01)");
    gdc_ff2_state = 11'h100;
    wr(16'h09A0, 8'h00); rd_is(16'h09A0, 8'hFF, "P1 index 0 stays FF under the clock bit");
    gdc_ff2_state = 11'd0;

    // ==== 0x9A8: a LATCH, not a constant =====================
    // The machine reads 00, then 01 after writing 01, then 00 after the restore
    // (docs/probes/RDBACK.TXT `port=09A8 before=00 wrote=01 after=01 back=00`).
    // The width is TWO bits, not NP2kai's one (gdc_i9a8 returns bit 0 only): the machine
    // reads 02 after a write of FE (docs/probes/XE10CFG-XE10-CFGWR.TXT
    // `RT 09A8 was=00 wrote=FE got=02 p31=12 back=00`), so bit 1 latches and bits 7:2 do not.
    rd_is(16'h09A8, 8'h00, "9A8 reads 00 after reset (RDBACK.TXT before=00, the as-found state at the DOS prompt)");
    wr(16'h09A8, 8'h01); rd_is(16'h09A8, 8'h01, "9A8 write 01 reads 01 (RDBACK.TXT after=01)");
    wr(16'h09A8, 8'h00); rd_is(16'h09A8, 8'h00, "9A8 restore 00 reads 00 (RDBACK.TXT back=00)");
    wr(16'h09A8, 8'hFE); rd_is(16'h09A8, 8'h02, "9A8 write FE reads 02 (XE10CFG-XE10-CFGWR.TXT got=02)");
    if (crt31k !== 1'b0) $fatal(1, "9A8 FE must leave bit 0 (31 kHz) clear");
    wr(16'h09A8, 8'h00); rd_is(16'h09A8, 8'h00, "9A8 restore 00 reads 00 (CFGWR.TXT back=00)");
    wr(16'h09A8, 8'hFF); rd_is(16'h09A8, 8'h03, "9A8 keeps bits 1:0");
    wr(16'h09A8, 8'h00);

    // ==== P4: 0x043B echoes the live bit-2 request ========================
    // The firmware writes 0x00 (hole on); the machine reads 0xFB there.
    wr(16'h043B, 8'h00);
    rd_is(16'h043B, 8'hFB, "P4 write 00 reads FB (the machine's byte)");
    wr(16'h043B, 8'h04);
    rd_is(16'h043B, 8'hFF, "P4 write 04 reads FF: bit 2 round-trips");
    wr(16'h043B, 8'hFB);
    rd_is(16'h043B, 8'hFB, "P4 RMW: the read returns the state written");
    wr(16'h043B, 8'h00);
    rd_is(16'h043B, 8'hFB, "P4 ...and back again");

    // ==== P8/P9: the bus mouse's uPD8255 PPI ==============================
    // Power-up (NP2kai mouseif_reset: mode 0x93, portc 0xF0, latch -1):
    // Port A composes to 0xEF (buttons 0xE0 | the latch -1 high nibble 0xF),
    // Port B answers 0xFF (docs/probes/KIT15-XE10-DMAMS2.TXT:26 `7fdb=FF`), Port C reads 0xF8 (0xF0 upper | 0x08 | the three
    // strap bits mouseif.c:296-303 computes from the software-DIP bank - all
    // three clear over the measured power-up image 0x841E = 0x7C /
    // 0x8E1E = 0x49), the control word 0xFF.
    rd_is(16'h7FD9, 8'hEF, "P9 porta power-up composition (latch -1 nibble)");
    rd_is(16'h7FDB, 8'hFF, "P8 portb power-up (B is an input)");
    rd_is(16'h7FDD, 8'hF8, "P8 portc power-up is the masked latch | 0x08 | strap 0");
    rd_is(16'h7FDF, 8'hFF, "P8 control word reads open bus");
    wr(16'h7FDD, 8'h00);
    rd_is(16'h7FDD, 8'h08, "P8 portc echoes the latch high nibble");
    wr(16'h7FDD, 8'hA5);
    rd_is(16'h7FDD, 8'hA8, "P8 ...with the input nibble replaced");
    wr(16'h7FDD, 8'hFF);
    rd_is(16'h7FDD, 8'hF8, "P8 the firmware's own 7FDD=FF reads the latch | strap");
    wr(16'h7FD9, 8'h5A);
    wr(16'h7FDF, 8'h82);
    rd_is(16'h7FD9, 8'h5A, "P9 porta latch echoes while A is an output");
    rd_is(16'h7FDD, 8'h00, "P8 the mode write reset the Port C latch");
    wr(16'h7FDF, 8'h80);
    wr(16'h7FDB, 8'h77);
    rd_is(16'h7FDB, 8'h77, "P8 portb latch echoes while B is an output");
    wr(16'h7FDF, 8'h0F);
    rd_is(16'h7FDD, 8'h80, "P8 BSR set bit 7");
    wr(16'h7FDF, 8'h0E);
    rd_is(16'h7FDD, 8'h00, "P8 BSR reset bit 7");
    wr(16'h7FDF, 8'h93);
    rd_is(16'h7FDD, 8'h08, "P8 the mode word restores the masked read");
    rd_is(16'h7FD9, 8'hE0, "P9 and the composed Port A answer");

    // ==== P10/P11: the printer trio =======================================
    rd_is(16'h0040, 8'h00, "P10 0x40 power-up is the machine's 00");
    rd_is(16'h0044, 8'h81, "P10 0x44 power-up is the machine's 81");
    rd_is(16'h0042, 8'h94, "P11 0x42 power-up is the machine's 94");
    wr(16'h0040, 8'h5A);
    rd_is(16'h0040, 8'h5A, "P10 0x40 echoes lastData");
    wr(16'h0044, 8'h21);
    rd_is(16'h0044, 8'h21, "P10 0x44 echoes the strobe latch");
    // Seven DC1 bytes leave 0x42 at 94 (docs/probes/XAUTO2-XE10-KBDK.TXT:70, `X KBDK PRN`); NP2kai clears bit 2 once.
    wr(16'h0040, 8'h00);
    repeat (7) wr(16'h0040, 8'h11);
    rd_is(16'h0042, 8'h94, "P11 seven DC1s do not make 0x42 busy");
    rd_is(16'h0042, 8'h94, "P11 nor at the next read");

    // ==== P12: 0x11 is the DMA status register with a read side effect ====
    // Command 00 at power-up reads the idle request lines as active; the BIOS's 40 reads 00
    // (docs/probes/LNX-XE10-DMAMC2.TXT:342 `O 0xf0`, :307 `O 0x00`).
    rd_is(16'h0011, 8'hF0, "P12 0x11 power-up: command 00 reads F0");
    wr(16'h0011, 8'h40);
    rd_is(16'h0011, 8'h00, "P12 0x11 with command 40 is the machine's 00");
    // Trigger TC on channels 0, 1, 3 (mask 4'hB) via 1-byte verify transfers on idle active-low DREQ lines.
    wr(16'h001F, 8'h0F);
    wr(16'h0017, 8'h40); wr(16'h0019, 8'h00); wr(16'h0003, 8'h00); wr(16'h0003, 8'h00);
    wr(16'h0017, 8'h41); wr(16'h0019, 8'h00); wr(16'h0007, 8'h00); wr(16'h0007, 8'h00);
    wr(16'h0017, 8'h43); wr(16'h0019, 8'h00); wr(16'h000F, 8'h00); wr(16'h000F, 8'h00);
    wr(16'h0011, 8'h00);
    wr(16'h001F, 8'h04);
    repeat (40) @(negedge clk);
    wr(16'h0011, 8'h40);
    rd_is(16'h0011, 8'h0B, "P12 0x11 returns the TC bits");
    rd_is(16'h0011, 8'h00, "P12 ...and the read cleared them");

    // ==== P13: 0x00BE/0x00BF FDD channel-group media strap ================
    // The machine reads FF at the power-up strap (docs/probes/FDMODE-XE10.TXT PORT 00BE=FF,
    // PORT 00BF=FF): bits 7:2 one, bits 1:0 the strap.
    rd_is(16'h00BE, 8'hFF, "P13 0xBE power-up: chgreg 3 -> FF (FDMODE-XE10.TXT)");
    rd_is(16'h00BF, 8'hFF, "P13 0xBF reads FF (FDMODE-XE10.TXT)");
    wr(16'h00BE, 8'h01);
    rd_is(16'h00BE, 8'hFD, "P13 the write lands: (1 & 3) | FC");
    rd_is(16'h00BF, 8'hFF, "P13 0xBF reads FF while 0xBE reads FD (FDMODE-XE10-FDM0.TXT)");
    wr(16'h00BF, 8'h02);
    rd_is(16'h00BE, 8'hFE, "P13 a 0xBF write lands in the register (2 & 3) | FC");
    wr(16'h00BE, 8'hFB);
    rd_is(16'h00BE, 8'hFF, "P13 only the low two bits read back (a written bit 2 = 0 still reads 1)");
    if (last_unmapped_port == 16'h00BE || last_unmapped_port == 16'h00BF) begin
      $display("MISMATCH P13: a decoded port is the last unmapped port");
      errors = errors + 1;
    end

    // ==== P14: the uPD71071's BANK and BOUND registers ===================
    // The machine's write-then-read round-trips (probes/RDBACK.TXT:153-157):
    //     port=0021 before=00 wrote=A5 after=05 back=00
    //     port=0023 before=00 wrote=A5 after=05 back=00
    //     port=0025 before=0E wrote=A5 after=05 back=0E
    //     port=0027 before=00 wrote=A5 after=05 back=00
    //     0029 bound selector before=00 after 04/08/0C = 01 02 03
    // So 0x21/0x23/0x25/0x27 are LIVE LATCHES (the machine reads back a byte it
    // can only have latched: 0xA5 -> 0x05 on all four), not the constants they
    // were, and each keeps its own byte. The nibble is `dat & 0x0f` - the
    // CAPTURE IS THE ONLY SOURCE for the NIBBLE WIDTH: NP2kai's compiled
    // PC-9821 branch (CPUCORE_IA32) stores the bank byte UNMASKED
    // (io/dmac.c:236-237), and the `dat & 0x0f` line the audit quoted
    // (dmac.c:239-241) sits in the non-compiled 20-bit-V30 branch.
    rd_is(16'h0021, 8'h00, "P14 0x21 at reset");
    rd_is(16'h0023, 8'h00, "P14 0x23 at reset");
    rd_is(16'h0025, 8'h00, "P14 0x25 at reset (the DOS-prompt 0E is guest traffic)");
    rd_is(16'h0027, 8'h00, "P14 0x27 at reset");
    rd_is(16'h0029, 8'h00, "P14 0x29 as found at the DOS prompt");
    // With 0x0439 bit 2 clear (LNX-XE10-DMABK_439.TXT, Linux / reset), all 8 bits write and read back.
    wr(16'h0021, 8'hA5); rd_is(16'h0021, 8'hA5, "P14 0x21 wrote A5 with 0x0439 bit 2 clear reads A5");
    // Under DOS the ITF writes 0x0439=B4 (bit 2 set), which zeroes bits 7:4 on bank writes (RDBACK.TXT:153-156).
    wr(16'h0439, 8'hB4);
    wr(16'h0021, 8'hA5); rd_is(16'h0021, 8'h05, "P14 0x21 wrote A5 under 0x0439=B4 reads 05");
    wr(16'h0023, 8'hA5); rd_is(16'h0023, 8'h05, "P14 0x23 wrote A5 under 0x0439=B4 reads 05");
    wr(16'h0025, 8'hA5); rd_is(16'h0025, 8'h05, "P14 0x25 wrote A5 under 0x0439=B4 reads 05");
    wr(16'h0027, 8'hA5); rd_is(16'h0027, 8'h05, "P14 0x27 wrote A5 under 0x0439=B4 reads 05");
    rd_is(16'h0021, 8'h05, "P14 the four are separate latches (0x21 unchanged)");
    rd_is(16'h0025, 8'h05, "P14 ...and 0x25 kept its own byte");
    wr(16'h0021, 8'hF0); rd_is(16'h0021, 8'h00, "P14 write F0 under 0x0439=B4 reads 00: high nibble dropped");
    wr(16'h0021, 8'hFF); rd_is(16'h0021, 8'h0F, "P14 write FF under 0x0439=B4 reads 0F");
    wr(16'h0021, 8'h0B); rd_is(16'h0021, 8'h0B, "P14 write 0B reads 0B (low nibble kept)");
    wr(16'h0439, 8'h00);
    // 0x29 is the BOUND selector, `(dat >> 2) & 3` stored in the channel `dat & 3`
    wr(16'h0029, 8'h04); rd_is(16'h0029, 8'h01, "P14 0x29 write 04 reads 01 (the machine's row)");
    wr(16'h0029, 8'h08); rd_is(16'h0029, 8'h02, "P14 0x29 write 08 reads 02 (the machine's row)");
    wr(16'h0029, 8'h0C); rd_is(16'h0029, 8'h03, "P14 0x29 write 0C reads 03 (the machine's row)");
    wr(16'h0029, 8'h03); rd_is(16'h0029, 8'h03, "P14 0x29 write 03 selects ch3: ch0 still reads 03");
    wr(16'h0029, 8'h00); rd_is(16'h0029, 8'h00, "P14 0x29 write 00 selects ch0: the field is cleared");
    wr(16'h0029, 8'h7F); rd_is(16'h0029, 8'hC0, "P14 0x29 write 7F is ch3 bound 3: bits 7:6 (a global latch reads 03)");
    wr(16'h0029, 8'hFC); rd_is(16'h0029, 8'hC3, "P14 0x29 write FC is ch0 bound 3: C3 (bits 7:4 of a write are not stored)");
    rd_is(16'h0024, 8'hFF, "P14 0x24 stays open bus");
    rd_is(16'h0026, 8'hFF, "P14 0x26 stays open bus");
    rd_is(16'h0028, 8'hFF, "P14 0x28 stays open bus");
    rd_is(16'h002A, 8'hFF, "P14 0x2A stays open bus");

    // ==== P15: 0x610 is the ITF's POST-stage latch, WRITE-ONLY to the guest ===
    // probes/RDBACK.TXT:161: `port=0610 before=FF wrote=1A after=FF back=FF`.
    // The probe wrote a stage byte the latch demonstrably takes (the ITF's own
    // writes reach it, see the dbg_itf_stage check below) and the guest read
    // still answered open bus both before and after, so 0x610's read is 0xFF.
    // The LATCH stays: it is the watchdog's U= POST-stage field (dbg_itf_stage)
    // and it is kept for exactly that. NP2kai has no handler at all
    // there, so it answers its define-default 0xFF too - both references agree
    // with the capture here.
    rd_is(16'h0610, 8'hFF, "P15 0x610 reads open bus FF at reset");
    wr(16'h0610, 8'h1A);
    rd_is(16'h0610, 8'hFF, "P15 ...and FF after writing 1A (the machine's capture)");
    rd_is(16'h0610, 8'hFF, "P15 ...and FF on the re-read");
    if (dbg_itf_stage !== 8'h1A) begin
      $display("MISMATCH P15: 0x610's latch did not reach the telemetry: dbg_itf_stage=%02x",
               dbg_itf_stage);
      errors = errors + 1;
    end
    else $display("ok       P15 0x610's write still moves dbg_itf_stage = %02x", dbg_itf_stage);

    // ==== VERDICT ====
    $display("NOTE readback_sysports: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_READBACK_SYSPORTS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_READBACK_SYSPORTS: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_READBACK_SYSPORTS: TIMEOUT");
  end

endmodule
