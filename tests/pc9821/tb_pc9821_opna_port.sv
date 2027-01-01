`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9801-86 board's DATA SHADOW through the real I/O bus: after a write to the low select port 0x188 alone, a read of the data port 0x18A answers the byte that write carried, and the extended data port 0x18E answers that shadow for every extended register except 0x08 and 0x0F, which are the only two NP2kai reads from the chip - and 0x0F IS answered from the chip (NP2kai s.reg[0x10F], 0x00 after reset), not the shadow; the 0x08 side (adpcm_readsample) is not asserted. Both expectations come from the board model itself (NP2kai cbus/board86.c opna_o188 assigns s.addrl AND s.data; opna_i18a returns s.data above 0x0F and below 0xFF; opna_o18e reads the chip only for addrh 0x08 and 0x0F), not from this RTL. It does NOT assert the 3ch/6ch stereo switch, which needs a vendored file, and it does not assert the chip's own register contents. It also pins the S1 same-cycle case: a queued write's drain fire meeting a host status read's S_BYTE must never corrupt the read - the fire holds the chip port to the host and retries - across a swept-phase stream of 0x188 reads whose bytes must all show the flags 0x00, never the data-port case. The Xe10's own read-back after a select and a data write with no new select is pinned too (docs/probes/LNX-XE10-YM18AE.TXT): 0x18A answers the byte written twice for select 0x30, and FF for 0x22 and 0xB4 with 0xA460 bit 0 clear; with it set both data ports answer the byte last written on either bank.
//
// WHY THIS IS THE PORT MODEL AND NOT THE CHIP: a guest reaches the OPNA only
// through the board's four ports. A shadow that answers the wrong byte is
// invisible to every chip-level test and visible to every driver that reads
// back a register it just wrote. Its first check is the one machine-sourced row
// in this file: SSG register 7's first-touch read is the machine's 0x00
// (docs/probes/OPNA.TXT CHIPID), not the 0xBF NP2kai and this RTL both carried,
// and master.lib's js_start read-modify-write therefore lands on 0x80 (all six
// SSG tone/noise sources routed) rather than 0xBF (all six disconnected).
//

// ==== DUT ====
module tb_pc9821_opna_port;
  reg clk = 0;
  always #5 clk = ~clk;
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
  wire [7:0] device_io_dout;
  wire       device_rd_wait;
  wire [3:0] top_bank;
  wire ide_rom_enable, bios_ram_gate, sound_extend;
  wire ide_ram_gate;
  reg  [5:0] joystick = 6'b111111;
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

  wire        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg;
  wire [15:0] egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;

  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  // The OSD GDC Clock field (port 0x31 bit 7: 0 = the measured 2.5 MHz strap, 1 = 5 MHz).
  // Static here: this bench is not about the strap and an UNDRIVEN input is 0, which is
  // the machine's own state - tb_pc9821_dip_straps and tb_pc9821_userdisk own the field.
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;        // port 0x31 bit 4 at the measured machine's memory-switch init (0xF3)
  reg  text_lines_20 = 1'b0;   // port 0x31 bit 3 at the measured 25 lines (0xF3)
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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(100_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire [7:0] opna_io_dout;
  wire       beep_mute = 1'b0;
  wire [1:0] beep_vol = 2'd0;
  wire       opna_rd_wait, opna_irq, opna_cen_out;
  wire signed [19:0] opna_snd_l, opna_snd_r;

  assign device_io_dout = opna_cs ? opna_io_dout : 8'hFF;
  assign device_rd_wait = opna_rd_wait;

  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) sound (
    .clk(clk), .reset(reset),
    .reg_sel(device_io_addr[2:1]),
    .io_wr(device_io_wr && opna_cs),
    .io_rd(device_io_rd && opna_cs),
    .io_din(device_io_din),
    .io_dout(opna_io_dout),
    .io_rd_wait(opna_rd_wait),
    .extend(sound_extend),
    .joystick(joystick),
    .snd_l(opna_snd_l), .snd_r(opna_snd_r),
    .irq(opna_irq),
    .cen_out(opna_cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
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

  reg [7:0] got;

  task automatic wait_cen(input integer nc);
    integer c;
    begin
      c = 0;
      while (c < nc) begin
        @(posedge clk);
        if (opna_cen_out) c = c + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (40) @(negedge clk);

    // docs/probes/OPNA.TXT:16 (CHIPID) `0x18A with 0x188=07 (SSG register 7; the references' reset seed is BF): 00`;
    // NP2kai seeds 0xBF (sound/opna.c:137 `opna->s.reg[0x07] = 0xbf;`), so the machine is the
    // sole source here, and master.lib's js_start read-modify-write lands on 0x80.
    write_byte(16'h0188, 8'h07);
    read_raw (16'h018A, got);
    if (got !== 8'h00)
      fail($sformatf("SSG register 7 first-touch read %02h; the machine's byte (OPNA.TXT CHIPID) is 00", got));
    write_byte(16'h018A, (got & 8'h3F) | 8'h80);
    read_raw (16'h018A, got);
    if (got !== 8'h80)
      fail($sformatf("js_start's reg-7 read-modify-write landed on %02h; from the machine's 00 it must be 80", got));

    // NP2kai cbus/board86.c:15-20 opna_o188 assigns s.addrl AND s.data, so a 0x188 write alone
    // sets the byte 0x18A answers for a register >= 0x10.
    write_byte(16'h018A, 8'h3C);
    write_byte(16'h0188, 8'h27);
    read_raw (16'h018A, got);
    if (got !== 8'h27)
      fail("a 0x188 write alone must set the data shadow (NP2kai opna_o188 sets s.data), but 0x18A answered the stale byte");

    write_byte(16'h0188, 8'h2A);
    write_byte(16'h018A, 8'hC5);
    read_raw (16'h018A, got);
    if (got !== 8'hC5)
      fail("a 0x18A write must be the byte 0x18A reads back for a register >= 0x10 (NP2kai opna_i18a returns s.data)");

    write_byte(16'h0188, 8'hFF);
    read_raw (16'h018A, got);
    if (got !== 8'h01)
      fail("select 0xFF must answer the -86 chip ID 0x01 (NP2kai opna_i18a returns 1)");
    write_byte(16'h0188, 8'h0E);
    read_raw (16'h018A, got);
    if (got !== 8'hFF)
      fail("select 0x0E must answer the joystick, idle, not the shadow");

    write_byte(16'h0188, 8'h07);
    write_byte(16'h018A, 8'h5A);
    write_byte(16'h0188, 8'h20);
    write_byte(16'h0188, 8'h07);
    read_raw (16'h018A, got);
    if (got !== 8'h5A)
      fail("an SSG register below 0x10 must keep its own shadow byte across a select change");

    // A data read after select and data with no new select, extension closed (docs/probes/LNX-XE10-YM18AE.TXT
    // E0B30_DAT, E0B22_DAT, E0BB4_DAT): 0x30 reads the byte written twice, 0x22 and 0xB4 read FF.
    begin : ym18a_closed
      reg [7:0] sel_v [0:2], dat_v [0:2], want_v [0:2];
      integer k, n;
      sel_v[0] = 8'h30; dat_v[0] = 8'h5A; want_v[0] = 8'h5A;
      sel_v[1] = 8'h22; dat_v[1] = 8'h00; want_v[1] = 8'hFF;
      sel_v[2] = 8'hB4; dat_v[2] = 8'hC0; want_v[2] = 8'hFF;
      for (k = 0; k < 3; k = k + 1) begin
        write_byte(16'h0188, sel_v[k]);
        write_byte(16'h018A, dat_v[k]);
        for (n = 0; n < 2; n = n + 1) begin
          read_raw(16'h018A, got);
          if (got !== want_v[k])
            fail($sformatf("closed: select %02h, data %02h: 0x18A read %0d gave %02h, the Xe10 %02h (LNX-XE10-YM18AE.TXT)",
                           sel_v[k], dat_v[k], n, got, want_v[k]));
        end
      end
      write_byte(16'h0188, 8'h30);
      write_byte(16'h018A, 8'h00);
    end

    read_raw (16'h018C, got);
    if (got !== 8'hFF)
      fail("0x18C must read 0xFF before the extension is enabled (NP2kai opna_i18c)");
    read_raw (16'h018E, got);
    if (got !== 8'hFF)
      fail("0x18E must read 0xFF before the extension is enabled (NP2kai opna_i18e)");
    write_byte(16'h0A460, 8'h01);
    repeat (4) @(negedge clk);
    if (!sound_extend)
      fail("writing 0xA460 bit 0 must latch the extension; pc9821_iobus owns the latch");

    // NP2kai cbus/board86.c:92-109 opna_i18e reads the chip only when addrh is 0x08 or 0x0F and
    // answers s.data, the last byte written to any port, otherwise.
    write_byte(16'h018C, 8'h20);
    write_byte(16'h018E, 8'hA5);
    read_raw (16'h018E, got);
    if (got !== 8'hA5)
      fail("an extended register other than 0x08/0x0F must read back the data shadow, not the chip (NP2kai opna_o18e)");

    write_byte(16'h018C, 8'h11);
    write_byte(16'h018E, 8'h7E);
    read_raw (16'h018E, got);
    if (got !== 8'h7E)
      fail("the extended data shadow must follow the extended select byte to any address outside 0x08/0x0F");

    // The other half of opna_i18e (cbus/board86.c:99 `if ((nAddress == 0x08) || (nAddress == 0x0f))`):
    // extended 0x0F returns s.reg[0x10F] (sound/opna.c:629 `return opna->s.reg[nAddress + 0x100];`),
    // which opna_reset's memset leaves 0 (sound/opna.c:133; :137-140 seed only base-bank entries).
    write_byte(16'h018C, 8'h0F);
    read_raw (16'h018E, got);
    if (got !== 8'h00)
      fail($sformatf("extended register 0x0F must be read from the chip (NP2kai opna_i18e -> s.reg[0x10F] = 00 after reset), got %02h", got));

    // Extension open (docs/probes/LNX-XE10-YM18AE.TXT E1*_DAT and E1*_XRD): the data port reads the byte written
    // on either bank, twice, and the other bank's data port reads it too.
    begin : ym18a_open
      reg [7:0] sel_v [0:2], dat_v [0:2];
      reg [15:0] sp;
      integer k, b, n;
      sel_v[0] = 8'h30; dat_v[0] = 8'h5A;
      sel_v[1] = 8'h22; dat_v[1] = 8'h00;
      sel_v[2] = 8'hB4; dat_v[2] = 8'hC0;
      // Neither bank's select at 0x08 or 0x0F, which 0x18E reads from the chip.
      write_byte(16'h018C, 8'h30);
      for (b = 0; b < 2; b = b + 1)
        for (k = 0; k < 3; k = k + 1) begin
          sp = b ? 16'h018C : 16'h0188;
          write_byte(sp, sel_v[k]);
          write_byte(sp + 16'd2, dat_v[k]);
          for (n = 0; n < 2; n = n + 1) begin
            read_raw(sp + 16'd2, got);
            if (got !== dat_v[k])
              fail($sformatf("open: %03h select %02h, data %02h: read %0d gave %02h (LNX-XE10-YM18AE.TXT)",
                             sp, sel_v[k], dat_v[k], n, got));
          end
          write_byte(sp, sel_v[k]);
          write_byte(sp + 16'd2, dat_v[k]);
          read_raw(b ? 16'h018A : 16'h018E, got);
          if (got !== dat_v[k])
            fail($sformatf("open: %03h select %02h, data %02h: the other bank's data port gave %02h (LNX-XE10-YM18AE.TXT XRD)",
                           sp, sel_v[k], dat_v[k], got));
        end
      write_byte(16'h0188, 8'h30);
      write_byte(16'h018A, 8'h00);
      write_byte(16'h018C, 8'h30);
      write_byte(16'h018E, 8'h00);
      read_raw(16'h018E, got);
      wait_cen(4000);
    end

    write_byte(16'h018C, 8'h20);
    write_byte(16'h018E, 8'h5A);
    read_raw (16'h018C, got);
    if (got === 8'h5A)
      fail("0x18C must answer the chip's extended status, not the data shadow");

    begin : s1
      integer k, n;
      reg [7:0] b;
      // Sweep 24 phases (> 1 full cen_out period at 100 MHz, ~12.5 clks/cen) so host 0x188
      // reads collide with the queued drain fire at every alignment.
      // Note: avoid reading 0x18A inside the loop because -86 latches 0x18A[6:2] into 0x188[6:2].
      for (k = 0; k < 24; k = k + 1) begin
        write_byte(16'h0188, 8'hFF);
        write_byte(16'h018A, 8'h5A);
        repeat (k) @(negedge clk);
        for (n = 0; n < 10; n = n + 1) begin
          read_raw(16'h0188, b);
          if (b[6:0] !== 7'h00)
            fail($sformatf("S1 run %0d: status read %02h, bits 6:0 must be the flags 00 (the data-port case would show 01)", k, b));
        end
        wait_cen(600);
        read_raw(16'h0188, b);
        if (b !== 8'h00)
          fail($sformatf("S1 run %0d: status after drain %02h, want 00", k, b));
      end
      // Verify the board still accepts and drains writes cleanly after all 24 collision runs.
      write_byte(16'h0188, 8'h07);
      write_byte(16'h018A, 8'hA5);
      wait_cen(600);
      read_raw(16'h018A, b);
      if (b !== 8'hA5)
        fail($sformatf("S1 post-sweep SSG reg 7 readback %02h, want A5", b));
      $display("NOTE S1 pass: 24 swept-phase fire/read collision runs clean");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_PORT: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_OPNA_PORT: FAIL (%0d)", errors);
      $fatal(1, "opna port model");
    end
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_OPNA_PORT: TIMEOUT");
  end
endmodule
