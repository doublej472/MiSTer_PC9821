`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_ADPCMB_RAM: with the Speak Board selected the YM2608's ADPCM-B memory bus reaches 256 KiB of sample RAM in SDRAM (pc9821_adpcmb_ram on the REAL split_sdram_backend and sdram_chip_model at 90 MHz), driven through the board's own ports: the Xe10's XE10T /OPNA2 memory-write rows still hold (40 bytes of 0x80 through 0x108 in 8-bit mode with start = stop = 0, BRDY after every byte, EOS clear to the 32nd byte and set from the 33rd (`ADB_W i=31 ... st=88`), the +6 read after the writes answers the byte just written: docs/probes/XE10T-XE10-OPNA2.TXT `ADB_W i=32 ... st=0C`, `ADB_END st=0C s6=80`); a 64-byte pattern written in 8-bit mode (0x101 = 02, start 0x0010) and one in 1-bit mode (0x101 = 00, start 0x0100, 4-byte units: NP2kai sound/adpcmc.c `start = reg << 5` bit positions) read back through 0x108 in memory-read mode (0x100 = 20) in order from the third read on, the first two reads being the chip's dummy reads (ymfm ymfm_adpcm.cpp read_ram pads two bytes before the first fetched one; NP2kai sound/adpcmg.c adpcm_readsample's two-deep FIFO, flat mode); with the limit never written after reset 64 bytes at 0 write and read back with no wrap after 32 (the limit resets to 0xFFFF: ymfm adpcm_b_registers::reset `m_regdata[0x0c] = m_regdata[0x0d] = 0xff;`, NP2kai sound/adpcmc.c adpcm_reset `STOREINTELWORD(ad->reg.limit, 0xffff);`); the start address is latched at every 0x100 write (ymfm adpcm_b_channel::write `m_curaddress = LATCH_ADDRESS;`): 0x100 = 20 after 16 bytes written reads them from the start address, and 0x100 = 60 after 40 bytes written and played writes the next 24 from the start address, the rest of the block kept; the RAM is 256 KiB, mirrored above it (NP2kai sound/adpcmg.c `pos = ad->pos & 0x1fffff;` into `UINT8 buf[0x40000]`; MAME `map(0x000000, 0x03ffff).ram();`): 32 bytes written at start 0x2001 in 8-bit mode (byte 0x40020) read back at start 0x0001; with 0x18C = 00 and then 0x188 = 08 a 0x18E read answers s.reg[0x08], the base select's entry (NP2kai cbus/boardspb.c spb_i18e), and starts no memory cycle, so the memory reads after it still start at the start address; a 0x18E read with the extended select at 0x0F answers s.reg[0x10F], the last byte written there (spb_i18e, sound/opna.c opna_readExtendedRegister `return opna->s.reg[nAddress + 0x100];`), and starts no memory cycle either, also while 32 bytes queued through 0x108 in memory-write mode still drain with the chip's own select at 0x08, and those bytes read back whole; Metal Force's MDZS.COM detection probe reads back: MAME bus/pc98_cbus/speakboard.cpp NOTES (rank 5) give the range 0x3FFE0-0x3FFFF, the values incrementing from 0x30 and the expected 0x4F; the 8-bit mode, start = stop = 0x1FFF and the dummy-read handling are this bench's inference, not a trace of MDZS. FAIL-FIRST: the limit reset to 0 (a wrap after 32 bytes), the start address was reloaded only when the start register changed, and such a 0x18E read reached the chip, whose own select 0x08 started a memory read. UNVERIFIED (no Speak Board capture): the two dummy reads' values, and the 8-bit-mode read-back against NP2kai (its planar read is defective, sound/adpcmg.c:51), so that row rests on ymfm. UNVERIFIED, the core's own value (todo/audio/adpcmb-cpu-fed.md): with the PC-9801-86 selected the same memory-read read-back answers 0x00, the board's zero-read memory lines; NP2kai's plain -86 answers s.reg[0x108], the last byte written to 0x108 (sound/opna.c opna_readExtendedRegister without OPNA_HAS_ADPCM), and the Xe10 capture covers only the read right after a write.
// ==== DUT ====

module tb_pc9821_spb_adpcmb_ram;
  localparam integer SYS_CLOCK_HZ = 90_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam [31:0]  BUF_BASE     = 32'h0110_0000;   // pack_base 16 MiB + 0x100000

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg        spb = 1'b1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr, ram_rdy, ram_wr_room;
  wire  [7:0] ram_wdata, ram_rdata;
  wire [15:0] ram_s_cur, ram_s_nxt;
  wire        ram_ready_next, ram_ready_start;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .spb(spb),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(ram_rdata), .ram_rdy(ram_rdy), .ram_wr_room(ram_wr_room),
    .ram_s_cur(ram_s_cur), .ram_s_nxt(ram_s_nxt),
    .ram_ready_next(ram_ready_next), .ram_ready_start(ram_ready_start),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  wire        sd_valid, sd_ready, sd_write, sd_resp;
  wire [31:0] sd_addr, sd_din, sd_dout;
  wire  [3:0] sd_be;
  wire  [7:0] sd_burst;
  pc9821_adpcmb_ram ram (
    .clk(clk), .reset(reset || !spb), .buf_base(BUF_BASE),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_din(ram_rdata), .ram_rdy(ram_rdy), .wr_room(ram_wr_room),
    .s_cur(ram_s_cur), .s_nxt(ram_s_nxt), .ready_next(ram_ready_next), .ready_start(ram_ready_start),
    .sdram_valid(sd_valid), .sdram_ready(sd_ready), .sdram_write(sd_write),
    .sdram_addr(sd_addr), .sdram_din(sd_din), .sdram_dout(sd_dout),
    .sdram_resp_valid(sd_resp), .sdram_be(sd_be), .sdram_burstcount(sd_burst)
  );

  wire [15:0] dq; wire [12:0] sa; wire [1:0] ba, dqm;
  wire nwe, nras, ncas, ncs, cke, sd_busy;
  /* verilator lint_off PINCONNECTEMPTY */
  split_sdram_backend #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) be (
    .clk(clk), .reset(reset), .refresh_allowed(1'b1), .sdram_size(2'd2), .busy(sd_busy),
    .mem0_valid(1'b0), .mem0_ready(), .mem0_write(1'b0), .mem0_addr(32'd0), .mem0_din(32'd0),
    .mem0_din_hi(32'd0), .mem0_gath(1'b0), .mem0_gath_extra(441'd0), .mem0_dout(),
    .mem0_resp_valid(), .mem0_be(4'hF), .mem0_burstcount(8'd1),
    .mem1_valid(1'b0), .mem1_ready(), .mem1_write(1'b0), .mem1_addr(32'd0), .mem1_din(32'd0),
    .mem1_dout(), .mem1_resp_valid(), .mem1_be(4'hF), .mem1_burstcount(8'd1),
    .mem2_valid(sd_valid), .mem2_ready(sd_ready), .mem2_write(sd_write), .mem2_addr(sd_addr),
    .mem2_din(sd_din), .mem2_dout(sd_dout), .mem2_resp_valid(sd_resp), .mem2_be(sd_be),
    .mem2_burstcount(sd_burst),
    .mem3_valid(1'b0), .mem3_ready(), .mem3_write(1'b0), .mem3_addr(32'd0), .mem3_din(32'd0),
    .mem3_dout(), .mem3_resp_valid(), .mem3_be(4'hF), .mem3_burstcount(8'd1),
    .sdram_dq(dq), .sdram_a(sa), .sdram_ba(ba), .sdram_dqm(dqm),
    .sdram_nwe(nwe), .sdram_nras(nras), .sdram_ncas(ncas), .sdram_ncs(ncs), .sdram_cke(cke));
  /* verilator lint_on PINCONNECTEMPTY */
  sdram_chip_model #(.CAS(2), .FREQ_HZ(SYS_CLOCK_HZ), .GRADE(7),
                     .REFRESH_INTERVAL(SYS_CLOCK_HZ / 128_000)) chip (
    .clk(clk), .DQ(dq), .A(sa), .BA(ba), .nRAS(nras), .nCAS(ncas), .nWE(nwe), .nCS(ncs));

  integer errors = 0;
  task automatic fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS: the board's ports, as the probe drives them ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic o2_wait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  task automatic putx(input [7:0] r, input [7:0] d);
    begin
      o2_wait; p_out(16'h018C, r);
      o2_wait; p_out(16'h018E, d);
    end
  endtask
  task automatic brdy_poll(output [7:0] st);
    integer polls;
    begin
      polls = 0;
      do begin p_in(16'h018C, st); polls = polls + 1; end
      while (!st[3] && polls < 4096);
      if (!st[3]) fail("BRDY never followed a memory byte");
    end
  endtask
  // Memory-write mode at start..stop (0x100 = 60), then n bytes through 0x108; the limit is
  // written (0x10C/0x10D = FF) unless set_limit is clear.
  reg set_limit = 1'b1;
  task automatic mem_setup(input [7:0] ctl, input [7:0] mode2, input [15:0] start,
                           input [15:0] stop);
    begin
      putx(8'h00, 8'h01);
      putx(8'h10, 8'h80);
      putx(8'h00, ctl);
      putx(8'h01, mode2);
      putx(8'h02, start[7:0]); putx(8'h03, start[15:8]);
      putx(8'h04, stop[7:0]);  putx(8'h05, stop[15:8]);
      if (set_limit) begin putx(8'h0C, 8'hFF); putx(8'h0D, 8'hFF); end
      o2_wait; p_out(16'h018C, 8'h08);
    end
  endtask
  task automatic mem_write(input [7:0] data);
    reg [7:0] st;
    begin
      o2_wait; p_out(16'h018E, data);
      brdy_poll(st);
    end
  endtask
  task automatic mem_read(output [7:0] data);
    reg [7:0] st;
    begin
      p_in(16'h018E, data);
      brdy_poll(st);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st, s6, rd;
  reg [7:0] pat [0:63];
  integer   i, bad;

  task automatic readback(input [7:0] mode2, input [15:0] start, input [15:0] stop,
                          input integer n, input [8*48-1:0] what, input expect_ram);
    integer k, bad;
    reg [7:0] b;
    begin
      mem_setup(8'h20, mode2, start, stop);
      bad = 0;
      for (k = 0; k < n + 2; k = k + 1) begin
        mem_read(b);
        if (k >= 2 && b !== (expect_ram ? pat[k-2] : 8'h00)) begin
          if (bad < 4)
            $display("  %0s: read %0d = %02x, want %02x", what, k, b,
                     expect_ram ? pat[k-2] : 8'h00);
          bad = bad + 1;
        end
      end
      $display("  %0s: %0d reads, %0d wrong from the third on", what, n + 2, bad);
      if (bad != 0) fail(what);
      putx(8'h00, 8'h01);
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    wait (!sd_busy);
    repeat (400) @(negedge clk);
    putx(8'h10, 8'h00);

    // ==== the limit from reset: 64 bytes at 0 in 8-bit mode, the limit never written ====
    set_limit = 1'b0;
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 53 + 7) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h0000, 16'h0001);
    for (i = 0; i < 64; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h0000, 16'h0001, 64, "limit from reset: no wrap before the stop", 1'b1);
    set_limit = 1'b1;

    // ==== the Xe10's memory-write rows, on the Speak Board ====
    mem_setup(8'h60, 8'h02, 16'h0000, 16'h0000);
    for (i = 0; i < 40; i = i + 1) begin
      o2_wait; p_out(16'h018E, 8'h80);
      brdy_poll(st);
      if (i <= 31 && st[2]) fail("ADB_W: EOS set before the stop address (machine st=08 to i=31)");
      if (i >= 32 && !st[2]) fail("ADB_W: EOS not set after the stop address (machine st=0C from i=32)");
    end
    p_in(16'h018C, st);
    p_in(16'h018E, s6);
    $display("  ADB_END st=%02x s6=%02x", st, s6);
    if (st[3:2] !== 2'b11) fail("ADB_END: status is not the machine's EOS|BRDY (st=0C)");
    if (s6 !== 8'h80) fail("ADB_END: the +6 read is not the byte just written (machine s6=80)");
    putx(8'h00, 8'h01);

    // ==== 8-bit mode: 64 bytes at 0x0200 ====
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 37 + 11) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h0010, 16'h0011);
    for (i = 0; i < 64; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h0010, 16'h0011, 64, "8-bit mode read-back", 1'b1);

    // ==== 1-bit mode: 64 bytes at 0x0400 (4-byte units) ====
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 91 + 200) & 8'hFF;
    mem_setup(8'h60, 8'h00, 16'h0100, 16'h010F);
    for (i = 0; i < 64; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h00, 16'h0100, 16'h010F, 64, "1-bit mode read-back", 1'b1);
    // The 8-bit block is still there after the 1-bit one was written elsewhere.
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 37 + 11) & 8'hFF;
    readback(8'h02, 16'h0010, 16'h0011, 64, "8-bit block kept", 1'b1);

    // ==== the start address is latched at every 0x100 write (ymfm) ====
    // 16 bytes written at 0x0400, then 0x100 = 20 with no 0x100 = 01 between: the reads start
    // at the start address again.
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 29 + 101) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h0020, 16'h0021);
    for (i = 0; i < 16; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h20);
    o2_wait; p_out(16'h018C, 8'h08);
    bad = 0;
    for (i = 0; i < 18; i = i + 1) begin
      mem_read(rd);
      if (i >= 2 && rd !== pat[i-2]) begin
        if (bad < 4) $display("  start latch: read %0d = %02x, want %02x", i, rd, pat[i-2]);
        bad = bad + 1;
      end
    end
    $display("  start latched at 0x100 = 20: 18 reads, %0d wrong from the third on", bad);
    if (bad != 0) fail("0x100 = 20 after a write stream did not restart the reads at the start address");
    // 40 bytes written at 0x0600, played (0x100 = A0) and stopped, then 0x100 = 60 at the same
    // start: the next 24 bytes go to the start address, the rest of the block keeps its bytes.
    mem_setup(8'h60, 8'h02, 16'h0030, 16'h0031);
    for (i = 0; i < 40; i = i + 1) mem_write(pat[i]);
    putx(8'h09, 8'hFF); putx(8'h0A, 8'hFF); putx(8'h0B, 8'hFF);
    putx(8'h00, 8'hA0);
    repeat (200_000) @(negedge clk);
    putx(8'h00, 8'h60);
    o2_wait; p_out(16'h018C, 8'h08);
    for (i = 0; i < 24; i = i + 1) begin pat[i] = 8'hC0 + i[7:0]; mem_write(pat[i]); end
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h0030, 16'h0031, 40, "0x100 = 60 after playback: writes from the start", 1'b1);
    putx(8'h00, 8'h01);

    // ==== a 0x18E read with the base select at 0x08 is not a memory read ====
    // In memory-read mode at the 8-bit block: 0x18C = 00, then 0x188 = 08 (SSG register 8 = 0B)
    // and each 0x18E read answers s.reg[0x08] (NP2kai spb_i18e); the memory reads that follow
    // through 0x18C = 08 still start at the start address.
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 37 + 11) & 8'hFF;
    mem_setup(8'h20, 8'h02, 16'h0010, 16'h0011);
    o2_wait; p_out(16'h018C, 8'h00);
    o2_wait; p_out(16'h0188, 8'h08);
    o2_wait; p_out(16'h018A, 8'h0B);
    for (i = 0; i < 64; i = i + 1) begin   // 64 reads: the strobes land at every phase of the chip's enable
      p_in(16'h018E, rd);
      if (rd !== 8'h0B) fail("a 0x18E read with extended select 00 is not s.reg[addrl] (spb_i18e)");
      repeat (i % 11) @(negedge clk);
    end
    $display("  0x18E with 0x18C = 00 and 0x188 = 08: %02x (s.reg[0x08] 0B)", rd);
    repeat (2000) @(negedge clk);
    o2_wait; p_out(16'h018C, 8'h08);
    bad = 0;
    for (i = 0; i < 18; i = i + 1) begin
      mem_read(rd);
      if (i >= 2 && rd !== pat[i-2]) begin
        if (bad < 4) $display("  after the 0x18E read: read %0d = %02x, want %02x", i, rd, pat[i-2]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fail("a 0x18E read with extended select 00 moved the chip's memory address");
    putx(8'h00, 8'h01);

    // ==== a 0x18E read of extended 0x0F answers s.reg[0x10F] and is not a memory cycle ====
    // NP2kai spb_i18e reads 0x0F through opna_readExtendedRegister, `return opna->s.reg[nAddress
    // + 0x100];`, the last byte written there (opna_writeExtendedRegister stores every write;
    // opna_reset clears s). 0x10F = 5A; then in memory-write mode 32 bytes are queued through
    // 0x108 back to back, 0x18C = 0F behind them, and 64 reads of 0x18E while they still drain
    // (the chip's own select still 08): each answers 5A, and the 32 bytes read back whole.
    o2_wait; p_out(16'h018C, 8'h0F);
    o2_wait; p_out(16'h018E, 8'h5A);
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 53 + 29) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h0018, 16'h0018);
    for (i = 0; i < 32; i = i + 1) p_out(16'h018E, pat[i]);
    p_out(16'h018C, 8'h0F);
    bad = 0;
    for (i = 0; i < 64; i = i + 1) begin
      p_in(16'h018E, rd);
      if (rd !== 8'h5A) bad = bad + 1;
      repeat (i % 11) @(negedge clk);
    end
    $display("  0x18E with 0x18C = 0F during a queued upload: %02x, %0d of 64 not s.reg[0x10F] 5A", rd, bad);
    if (bad != 0) fail("a 0x18E read with extended select 0F is not s.reg[0x10F] (spb_i18e)");
    o2_wait; p_out(16'h018C, 8'h08);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h0018, 16'h0018, 32, "an upload with 0x10F reads behind it reads back", 1'b1);

    // ==== 256 KiB, mirrored: 32 bytes written at start 0x2001 (byte 0x40020) read back at 0x0001 ====
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 71 + 3) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h2001, 16'h2001);
    for (i = 0; i < 32; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h0001, 16'h0001, 32, "mirror: 0x40020 read back at 0x00020", 1'b1);

    // ==== MDZS.COM's probe: 0x30..0x4F at the top 32 bytes ====
    for (i = 0; i < 32; i = i + 1) pat[i] = 8'h30 + i[7:0];
    mem_setup(8'h60, 8'h02, 16'h1FFF, 16'h1FFF);
    for (i = 0; i < 32; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h1FFF, 16'h1FFF, 32, "MDZS probe at 0x3FFE0", 1'b1);

    // ==== the PC-9801-86: no RAM ====
    @(negedge clk); reset = 1; spb = 0;
    repeat (8) @(negedge clk); reset = 0;
    repeat (400) @(negedge clk);
    putx(8'h10, 8'h00);
    for (i = 0; i < 32; i = i + 1) pat[i] = 8'h30 + i[7:0];
    mem_setup(8'h60, 8'h02, 16'h1FFF, 16'h1FFF);
    for (i = 0; i < 32; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    readback(8'h02, 16'h1FFF, 16'h1FFF, 32, "-86 read-back (no RAM)", 1'b0);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_ADPCMB_RAM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_ADPCMB_RAM: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_SPB_ADPCMB_RAM: TIMEOUT");
  end

endmodule
