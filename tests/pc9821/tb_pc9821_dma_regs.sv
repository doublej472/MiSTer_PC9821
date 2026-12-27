`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The uPD71071's eight address/count ports are four 16-bit PAIRS behind ONE shared byte flip-flop, not eight independent byte latches - a single write then two reads returns the written byte then the untouched high half, two different writes then two reads return both bytes in order, a write to a neighbouring channel does not leak into 0x01, every channel's address and count hold their own two distinct bytes once all eight are written and master clear keeps all eight and resets the flip-flop (docs/probes/LNX-XE10-DMAMC.TXT; FAIL-FIRST against NP2kai's zeroing, io/dmac.c:202-215), and the flip-flop is genuinely shared so a write to 0x01 moves which half a later write to 0x03 lands in - while the ITF's own doubled self-test (BANK4@0x3E9) still passes, which eight latches satisfied by accident. Plus 0x19, the 8237's clear-byte-pointer: writing it resets the shared flip-flop to LOW (NP2kai dmac_o19, io/dmac.c:196-200) so the next byte write lands the low half (FAIL-FIRST against an undecoded 0x19, which lands it in the wrong half silently); 0x19 is not one of the eight register ports, so it does not itself toggle the flip-flop and its read is the write-only port's 0xFF (docs/probes/RDBACK.TXT:158 `0019 clear-byte-pointer before/after = FF after=FF`). Plus the bank ports' read-back: each of 0x21-0x27 reads the low nibble of 5A, F0, 10, 80, FF and 0F as the Xe10 does (docs/probes/KIT14-XE10-DMABK.TXT). Plus the extended bank window: 0x0E05, 0x0E07, 0x0E09 and 0x0E0B each read 70 as the Xe10 reads them as found (docs/probes/XAUTO2-XE10-DMAK.TXT:31 PORTS; FAIL-FIRST against the unmapped FF), and a write sets address bits 30:24 of channels 0-3, which a bank write clears and an address byte keeps (NP2kai io/dmac.c dmac_oe05, dmac_o21), while the port reads back the byte written with bits 6:4 set, bit 7 kept, across a bank write (docs/probes/LNX-XE10-DMAHI.TXT; FAIL-FIRST against the constant 70). Plus the command register's DREQ sense (bit 6) over request lines that idle high: with the BIOS's 40 status bits 7:4 read 0 and an unmasked verify channel waits; after a master clear, or 0x11 <- 00, they read F0 and an unmasked channel runs at once, sets its TC bit for one read and leaves its count at FFFF (docs/probes/LNX-XE10-DMAMC2.TXT; FAIL-FIRST: the core read 00 and ran nothing).

module tb_pc9821_dma_regs;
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

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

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

  integer errors = 0;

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
      while (dut.state != 0) @(negedge clk);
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
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic rd_is(input [15:0] portnum, input [7:0] want, input [8*100-1:0] what);
    reg [7:0] got;
    begin
      rd1(portnum, got);
      if (got !== want) begin
        $display("FAIL %0s: port %04x read %02x, expected %02x", what, portnum, got, want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    rd_is(16'h0001, 8'h00, "1 reset: ch0 address low half");
    rd_is(16'h0001, 8'h00, "2 reset: ch0 address high half");

    wr(16'h0001, 8'hAA);
    rd_is(16'h0001, 8'h00, "3 the write took the LOW half, so high still reads 0");
    rd_is(16'h0001, 8'hAA, "4 ...and the low half reads the byte written");

    wr(16'h0001, 8'h11);
    wr(16'h0001, 8'h22);
    rd_is(16'h0001, 8'h11, "5 two writes: high half holds the first byte");
    rd_is(16'h0001, 8'h22, "6 ...and low holds the second");

    wr(16'h0001, 8'h33);
    rd_is(16'h0001, 8'h22, "7 after a write the next read is the OTHER half");
    rd_is(16'h0001, 8'h33, "8 ...and the one after that is the written half");

    wr(16'h0005, 8'h5A);
    rd_is(16'h0001, 8'h33, "9 ch1's write left ch0's address high half alone");
    rd_is(16'h0001, 8'h22, "10 ...and its low half alone");

    wr(16'h0001, 8'h77);
    wr(16'h0003, 8'h88);
    rd_is(16'h0003, 8'h00, "11 the shared flip-flop sent 0x03's write to the HIGH half");
    rd_is(16'h0003, 8'h88, "12 ...and the count's high half holds it");

    // BANK4@0x3E9 (ITF self-test): each port written twice, read twice.
    begin : firmware_sequence
      reg [7:0] v;
      integer k;
      reg [15:0] p;
      reg [7:0] g1, g2;
      v = 8'hFF;
      for (k = 0; k < 2; k = k + 1) begin
        for (p = 16'h0001; p <= 16'h000F; p = p + 16'h0002) begin
          wr(p, v);
          wr(p, v);
          rd1(p, g1);
          rd1(p, g2);
          if (g1 !== v || g2 !== v) begin
            $display("FAIL the ITF's own self-test shape no longer passes: port %04x wrote %02x twice, read (%02x,%02x)",
                     p, v, g1, g2);
            errors = errors + 1;
          end
        end
        v = 8'h00;
      end
    end

    // Master clear keeps the addresses and counts and resets the byte flip-flop (docs/probes/LNX-XE10-DMAMC.TXT:
    // channel 0 programmed 10 90 / 03 00, 0x19, one read of 0x01, 0x1B, then 0x01 reads 10, 90 and 0x03 03, 00).
    wr(16'h0019, 8'h00);
    wr(16'h0001, 8'h10);
    wr(16'h0001, 8'h90);
    wr(16'h0003, 8'h03);
    wr(16'h0003, 8'h00);
    wr(16'h0019, 8'h00);
    rd_is(16'h0001, 8'h10, "12 channel 0's address low byte before the clear");
    wr(16'h001B, 8'h00);
    rd_is(16'h0001, 8'h10, "13 master clear reset the flip-flop and kept channel 0's address low byte");
    rd_is(16'h0001, 8'h90, "14 ...and its high byte");
    rd_is(16'h0003, 8'h03, "14a ...and the count's low byte");
    rd_is(16'h0003, 8'h00, "14b ...and its high byte");

    // 0x19 clear-byte-pointer: NP2kai dmac_o19 `dmac.lh = DMA16_LOW` (io/dmac.c:196-200); its read is 0xFF (docs/probes/RDBACK.TXT:158 `0019 clear-byte-pointer before/after = FF after=FF`).
    repeat (2) @(negedge clk);
    dut.u_dma.lh = 1'b1;
    wr(16'h0001, 8'h11);
    wr(16'h0001, 8'h22);
    wr(16'h0019, 8'h00);
    rd_is(16'h0019, 8'hFF, "15 0x19 is write-only, reads FF");
    wr(16'h0001, 8'h44);
    rd_is(16'h0001, 8'h11, "16 the write after 0x19 landed LOW");
    rd_is(16'h0001, 8'h44, "17 ...and the low half holds 44");
    repeat (2) @(negedge clk);
    dut.u_dma.lh = 1'b0;
    wr(16'h0019, 8'h00);
    wr(16'h0001, 8'h66);
    rd_is(16'h0001, 8'h11, "17a 0x19 with the flip-flop already LOW leaves it LOW: the next write lands LOW");
    rd_is(16'h0001, 8'h66, "17b ...and the low half holds 66");

    // NP2kai dmac_o01/dmac_o03: channel `(port >> 2) & 3`, half from the shared `dmac.lh` (io/dmac.c:128-157); dmac_o1b io/dmac.c:202-215.
    begin : every_register
      integer r;
      reg [15:0] p;
      for (r = 0; r < 8; r = r + 1) begin
        p = 16'h0001 + 16'(2 * r);
        wr(16'h0019, 8'h00);
        wr(p, 8'hA0 + r[7:0]);
        wr(p, 8'h50 + r[7:0]);
      end
      for (r = 0; r < 8; r = r + 1) begin
        p = 16'h0001 + 16'(2 * r);
        wr(16'h0019, 8'h00);
        rd_is(p, 8'hA0 + r[7:0], "15 a register's low half holds its own byte after all eight were written");
        rd_is(p, 8'h50 + r[7:0], "16 ...and its high half");
      end
      wr(16'h001B, 8'h00);
      for (r = 0; r < 8; r = r + 1) begin
        p = 16'h0001 + 16'(2 * r);
        rd_is(p, 8'hA0 + r[7:0], "17 master clear kept this register's low half (LNX-XE10-DMAMC.TXT)");
        rd_is(p, 8'h50 + r[7:0], "18 ...and its high half");
      end
    end

    // Bank port map: NP2kai `((port >> 1) + 1) & 3` (io/dmac.c:236-237); qemu hw/dma/pc98-dma.c:6,269-272
    // ("page registers at 0x21/0x23/0x25/0x27 (mapping ch1,2,3,0)"); RDBACK writes one byte to all four (docs/probes/RDBACK.TXT:153-156).
    wr(16'h0021, 8'hA5);
    if (dut.u_dma.ch_addr[1][23:16] !== 8'hA5) begin
      $display("FAIL 18 0x21 is channel 1's bank: ch_addr[1][23:16]=%02x, want A5",
               dut.u_dma.ch_addr[1][23:16]);
      errors = errors + 1;
    end
    if (dut.u_dma.ch_addr[0][23:16] !== 8'h00) begin
      $display("FAIL 18 0x21 must leave channel 0's bank alone: ch_addr[0][23:16]=%02x",
               dut.u_dma.ch_addr[0][23:16]);
      errors = errors + 1;
    end
    wr(16'h0027, 8'h3C);
    if (dut.u_dma.ch_addr[0][23:16] !== 8'h3C) begin
      $display("FAIL 18 0x27 is channel 0's bank: ch_addr[0][23:16]=%02x, want 3C",
               dut.u_dma.ch_addr[0][23:16]);
      errors = errors + 1;
    end
    rd_is(16'h0021, 8'h05, "19 0x21 reads back the capture's low nibble");
    rd_is(16'h0027, 8'h0C, "20 0x27 reads its own channel's low nibble");
    // Every bank port reads its marker's low nibble: docs/probes/KIT14-XE10-DMABK.TXT:26 `X DMABK P0021 af=00 5A:0A
    // F0:00 10:00 80:00 FF:0F 0F:0F` and the same on 0x23, 0x25 and 0x27.
    begin : dmabk
      integer bp, bm;
      reg [7:0] mk [0:5];
      mk[0] = 8'h5A; mk[1] = 8'hF0; mk[2] = 8'h10; mk[3] = 8'h80; mk[4] = 8'hFF; mk[5] = 8'h0F;
      for (bp = 0; bp < 4; bp = bp + 1)
        for (bm = 0; bm < 6; bm = bm + 1) begin
          wr(16'h0021 + 16'(2 * bp), mk[bm]);
          rd_is(16'h0021 + 16'(2 * bp), {4'h0, mk[bm][3:0]}, "20b a bank port reads its marker's low nibble (DMABK)");
        end
      wr(16'h0021, 8'hA5);
      wr(16'h0023, 8'h00);
      wr(16'h0025, 8'h00);
      wr(16'h0027, 8'h3C);
    end
    // 0x29: NP2kai `dmac.dmach + (dat & 3)` (io/dmac.c:260-263); qemu `regs[data & 3]` (hw/dma/pc98-dma.c:269-272);
    // the read packs four bounds, channel n in bits 2n+1:2n (docs/probes/XE10Z-XE10.TXT:205).
    wr(16'h0029, 8'h0D);
    if (dut.u_dma.ch_bound[1] !== 2'd3) begin
      $display("FAIL 21 0x29 write 0D is channel 1's bound 3: ch_bound[1]=%0d",
               dut.u_dma.ch_bound[1]);
      errors = errors + 1;
    end
    rd_is(16'h0029, 8'h0C, "22 0x29 after w0D reads channel 1's bound in bits 3:2 (XE10Z-XE10.TXT:205)");
    wr(16'h0029, 8'h0C);
    rd_is(16'h0029, 8'h0F, "23 0x29 channel-0 write 0C adds bound 3 in bits 1:0 (probes/RDBACK.TXT:157)");
    rd_is(16'h0029, 8'h0F, "24 ...and the read does not consume it");
    // The extended bank window reads 70 on each port as found (docs/probes/XAUTO2-XE10-DMAK.TXT:31 PORTS).
    rd_is(16'h0E05, 8'h70, "25 0x0E05 reads 70 (XAUTO2-XE10-DMAK.TXT:31)");
    rd_is(16'h0E07, 8'h70, "25 0x0E07 reads 70 (XAUTO2-XE10-DMAK.TXT:31)");
    rd_is(16'h0E09, 8'h70, "25 0x0E09 reads 70 (XAUTO2-XE10-DMAK.TXT:31)");
    rd_is(16'h0E0B, 8'h70, "25 0x0E0B reads 70 (XAUTO2-XE10-DMAK.TXT:31)");

    // 0x0E05-0x0E0B hold address bits 31:24 of channels 0-3; a bank write clears them, an address byte does not (NP2kai
    // io/dmac.c dmac_oe05, dmac_o21).
    wr(16'h0E05, 8'h01); wr(16'h0E07, 8'h02); wr(16'h0E09, 8'h03); wr(16'h0E0B, 8'h04);
    for (int c = 0; c < 4; c++)
      if (dut.u_dma.ch_addr[c][30:24] !== 7'(c + 1)) begin
        $display("FAIL 26 the high byte of channel %0d is %02x, want %02x", c, dut.u_dma.ch_addr[c][30:24], c + 1);
        errors = errors + 1;
      end
    wr(16'h0009, 8'h00); wr(16'h0009, 8'h10);
    if (dut.u_dma.ch_addr[2][30:24] !== 7'd3) begin $display("FAIL 27 an address write cleared the high byte"); errors = errors + 1; end
    wr(16'h0023, 8'h00);
    if (dut.u_dma.ch_addr[2][30:24] !== 7'd0) begin $display("FAIL 28 the bank write kept the high byte"); errors = errors + 1; end
    if (dut.u_dma.ch_addr[1][30:24] !== 7'd2 || dut.u_dma.ch_addr[3][30:24] !== 7'd4) begin
      $display("FAIL 29 the channel 2 bank write changed another channel"); errors = errors + 1;
    end
    // The read-back is the byte written with bits 6:4 set, bit 7 kept, and a bank write leaves it
    // (docs/probes/LNX-XE10-DMAHI.TXT: 0x0E09 <- 01 reads 71 before and after 0x23 <- 00, <- 81 reads F1,
    // 0x0E05 <- FF reads FF, 00 reads 70 again).
    rd_is(16'h0E09, 8'h73, "30 0x0E09 reads its byte 03 with bits 6:4 set after a bank write");
    rd_is(16'h0E07, 8'h72, "31 0x0E07 reads 72");
    wr(16'h0E09, 8'h81);
    rd_is(16'h0E09, 8'hF1, "32 0x0E09 <- 81 reads F1: bit 7 is kept");
    wr(16'h0023, 8'h00);
    rd_is(16'h0E09, 8'hF1, "33 ...and a bank write leaves it");
    wr(16'h0E05, 8'hFF);
    rd_is(16'h0E05, 8'hFF, "34 0x0E05 <- FF reads FF");
    rd_is(16'h0E0B, 8'h74, "35 0x0E0B is untouched by the others");
    wr(16'h0E05, 8'h00); wr(16'h0E09, 8'h00);
    rd_is(16'h0E05, 8'h70, "36 0x0E05 <- 00 reads 70 again");
    rd_is(16'h0E09, 8'h70, "37 0x0E09 <- 00 reads 70 again");

    // Status bits 7:4 follow the command register's bit 6 (DREQ sense) over idle request lines, and an unmasked
    // channel runs when they read active (docs/probes/LNX-XE10-DMAMC2.TXT; the line of each answer is cited per row).
    begin : dmamc2
      reg [7:0] g;
      integer n, ch;
      wr(16'h0011, 8'h40);
      rd_is(16'h0011, 8'h00, "38 command 40: 0x11 reads 00 (DMAMC2:307 `O 0x00`)");
      wr(16'h001B, 8'h00);
      rd_is(16'h0011, 8'hF0, "39 after the master clear 0x11 reads F0 (DMAMC2:342 `O 0xf0`)");
      rd_is(16'h0011, 8'hF0, "40 ...on the next read too (:344 `O 0xf0`)");
      rd_is(16'h001F, 8'hFF, "41 0x1F reads FF (:346 `O 0xff`)");
      wr(16'h0011, 8'h40);
      rd_is(16'h0011, 8'h00, "42 0x11 <- 40 reads 00 (:379 `O 0x00`)");
      wr(16'h0011, 8'h00);
      rd_is(16'h0011, 8'hF0, "43 0x11 <- 00 reads F0 (:385 `O 0xf0`)");
      for (int cv = 0; cv < 2; cv++)
        for (ch = 0; ch < 4; ch++) begin
          wr(16'h0015, 8'h04 | 8'(ch));
          wr(16'h0017, 8'h40 | 8'(ch));
          wr(16'h0019, 8'h00);
          wr(16'h0003 + 16'(4 * ch), 8'h03);
          wr(16'h0003 + 16'(4 * ch), 8'h00);
          wr(16'h0011, cv ? 8'h40 : 8'h00);
          wr(16'h0015, 8'(ch));
          n = 0;
          g = 8'h00;
          while (n < 200 && !g[ch]) begin
            rd1(16'h0011, g);
            n = n + 1;
          end
          if (cv == 0 && g !== (8'hF0 | (8'h01 << ch))) begin
            $display("FAIL 44 command 00: channel %0d unmasked alone gives status %02x after %0d reads, want %02x (DMAMC2:424 `O n=1 v=0xf1`)",
                     ch, g, n, 8'hF0 | (8'h01 << ch));
            errors = errors + 1;
          end
          if (cv == 1 && n != 200) begin
            $display("FAIL 45 command 40: channel %0d ran with no request (status %02x; DMAMC2:513 `O TIMEOUT n=200 v=0x00`)",
                     ch, g);
            errors = errors + 1;
          end
          rd_is(16'h0011, cv ? 8'h00 : 8'hF0, "46 the read after the poll: TC cleared by the read (:426 `O 0xf0`, :515 `O 0x00`)");
          wr(16'h0015, 8'h04 | 8'(ch));
          wr(16'h0019, 8'h00);
          rd_is(16'h0003 + 16'(4 * ch), cv ? 8'h03 : 8'hFF, "47 the count's low byte: FF after four verify cycles, 03 untouched (:432 `O 0xff`, :521 `O 0x03`)");
          rd_is(16'h0003 + 16'(4 * ch), cv ? 8'h00 : 8'hFF, "48 ...and its high byte (:434 `O 0xff`, :523 `O 0x00`)");
        end
      wr(16'h0011, 8'h40);
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_DMA_REGS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_DMA_REGS: FAIL (%0d errors)", errors);
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_DMA_REGS: TIMEOUT");
  end

endmodule
