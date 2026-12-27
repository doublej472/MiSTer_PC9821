`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_ADPCMB_PLAY: ADPCM-B playback from the Speak Board's sample RAM decodes as NP2kai's decoder does (sound/adpcmg.c: the step table 228, 228, 228, 228, 308, 408, 512, 612 / 256, the step clamped to 127..24576, the sample to -32768..32767, a nibble adding or subtracting (2 * code + 1) * step / 8 with the step it had before): 32 bytes written through 0x108 in 1-bit mode (0x101 = C0, start 0x0080) and played once at the highest rate (delta-N 0xFFFF) give, for every nibble but the last that the decoder takes after the key-on, the sample NP2kai's arithmetic gives from the same nibble and the same state (one step from the decoder's own previous sample); the nibbles it takes are the RAM's in order from the start address's high nibble, all 64 of the 32 bytes, high nibble first (NP2kai sound/adpcmg.c:172-173 `if (!(pos & ADPCM_NBR)) {` / `data >>= 4;`; ymfm ymfm_adpcm.cpp:468 adpcm_b_channel::clock `consume_nibbles(1)` of the bytes request_data fetched from m_curaddress, latched from the start register at key-on, :773), the step walked to its upper clamp and back; while it plays the status reads the playing flag (bit 5, NP2kai adpcm_status `| ad->play`, 0x20) at 0x18C and, with the Speak Board, at 0x188; and when the stop address is passed it ends, the playing flag drops and EOS (bit 2) is set (NP2kai adpcmg.c `ad->status |= 4; ad->play = 0;`). With 64 bytes in 8-bit mode at 0x0000-0x003F, start 0x0001, limit 0x0001 and stop 0x0000 the nibbles taken are bytes 0x20-0x3F then 0x00-0x1F, in order, high nibble first (the limit wrap: NP2kai sound/adpcmg.c `if (pos >= ad->limit) pos = 0;`, ymfm ymfm_adpcm.cpp advance_address `m_curaddress = 0;` at the limit unit); at delta-N 0x49BA one nibble is taken per 65536 / 0x49BA = 3.472 of the chip's 55.47 kHz samples (NP2kai adpcm_update, ymfm adpcm_b_channel::clock `m_position + m_regs.delta_n()`) within 1.5 %; EOS raises the IRQ line with 0x29 = 1F and 0x110 = 1B and not with 0x29 = 1B, and not before the stop (ymfm ym2608 `set_irq_mask(m_irq_enable & ~m_flag_control & 0x1f)`); and ADPCM-B panned left (0x101 = 82) sounds on snd_l alone and panned right (0x101 = 42) on snd_r alone (MAME routes the chip's outputs 1 and 2 to left and right). FAIL-FIRST: before the fetch-after-advance LOCAL FIX in jt08_adpcm_drvB the first nibble taken after the key-on came from the address the unit had last played. Recorded DIVERGE rows, printed and not failed (todo/audio/speak-board.md (c)): the block's last nibble is taken on the advance at which the channel ends, so NP2kai's sample for it is never output; and a nibble whose delta passes 32767 is cut to 32767 (jt10_adpcmb `d3 <= d2l[18] ? limpos : ...`) where NP2kai and ymfm (ymfm_adpcm.cpp adpcm_b_channel::clock `int32_t delta = (2 * bitfield(data, 0, 3) + 1) * m_adpcm_step / 8;` then `clamp(m_accumulator + delta, -32768, 32767)`) add it whole before the 16-bit clamp.
// ==== DUT ====

module tb_pc9821_spb_adpcmb_play;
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
  // Memory-write mode at start..stop (0x100 = 60), then n bytes through 0x108.
  task automatic mem_setup(input [7:0] ctl, input [7:0] mode2, input [15:0] start,
                           input [15:0] stop);
    begin
      putx(8'h00, 8'h01);
      putx(8'h10, 8'h80);
      putx(8'h00, ctl);
      putx(8'h01, mode2);
      putx(8'h02, start[7:0]); putx(8'h03, start[15:8]);
      putx(8'h04, stop[7:0]);  putx(8'h05, stop[15:8]);
      putx(8'h0C, 8'hFF);      putx(8'h0D, 8'hFF);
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
  wire        d_adv  = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.adv;
  wire        d_cen  = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.cen;
  wire        d_chon = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.chon;
  wire        d_clr  = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.clr;
  wire  [3:0] d_data = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.data_use;
  wire signed [15:0] d_pcm = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.u_decoder.pcm;

  reg  [3:0]  took [0:255];
  real        took_t [0:255];
  reg  signed [15:0] pcm_at [0:255];
  integer     n_took = 0;
  reg         recording = 1'b0;
  always @(posedge clk)
    if (recording && d_adv && d_cen && d_chon && !d_clr && n_took < 256) begin
      took[n_took]   <= d_data;
      took_t[n_took] <= $realtime;
      pcm_at[n_took] <= d_pcm;    // the sample after the previous nibble
      n_took <= n_took + 1;
    end

  // NP2kai sound/adpcmg.c's decode of one nibble.
  integer m_samp, m_delta;
  reg     m_capped;   // the step exceeds the vendored decoder's 15-bit delta (the DIVERGE row)
  task automatic np2_nibble(input [3:0] nib);
    integer table_v, dlt, s;
    begin
      case (nib[2:0])
        3'd4: table_v = 308; 3'd5: table_v = 408; 3'd6: table_v = 512; 3'd7: table_v = 612;
        default: table_v = 228;
      endcase
      dlt = (table_v * m_delta) >>> 8;
      if (dlt < 127) dlt = 127; else if (dlt > 24576) dlt = 24576;
      s = (m_delta * (nib[2:0] * 2 + 1)) >>> 3;
      m_capped = (s > 32767);
      if (!nib[3]) begin m_samp = m_samp + s; if (m_samp > 32767) m_samp = 32767; end
      else begin m_samp = m_samp - s; if (m_samp < -32768) m_samp = -32768; end
      m_delta = dlt;
    end
  endtask

  reg [7:0] stream [0:31];
  reg [7:0] blk [0:63];
  integer   pk_l = 0, pk_r = 0, irq_before;
  real      per;
  reg       measuring = 1'b0;
  always @(negedge clk) if (measuring) begin
    if (snd_l > pk_l) pk_l = snd_l; if (-snd_l > pk_l) pk_l = -snd_l;
    if (snd_r > pk_r) pk_r = snd_r; if (-snd_r > pk_r) pk_r = -snd_r;
  end
  reg [7:0] st, s188;
  integer   i, bad, playing_seen, k0, capped, at_clamp;
  reg [3:0] want;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    wait (!sd_busy);
    repeat (400) @(negedge clk);
    putx(8'h10, 8'h00);
    // A stream with every code, both signs and long runs that walk the step to its clamps.
    for (i = 0; i < 32; i = i + 1)
      stream[i] = (i < 8)  ? 8'h77 : (i < 12) ? 8'hFF : (i < 20) ? (8'h01 + i[7:0] * 8'h11) :
                  (i < 24) ? 8'h70 : (i < 28) ? 8'h0F : 8'h88 ^ i[7:0];
    mem_setup(8'h60, 8'h00, 16'h0080, 16'h0087);
    for (i = 0; i < 32; i = i + 1) mem_write(stream[i]);
    putx(8'h00, 8'h01);
    putx(8'h10, 8'h80);
    putx(8'h01, 8'hC0);
    putx(8'h02, 8'h80); putx(8'h03, 8'h00);
    putx(8'h04, 8'h87); putx(8'h05, 8'h00);
    putx(8'h0C, 8'hFF); putx(8'h0D, 8'hFF);
    putx(8'h09, 8'hFF); putx(8'h0A, 8'hFF);
    putx(8'h0B, 8'hFF);
    recording = 1'b1;
    putx(8'h00, 8'hA0);
    playing_seen = 0;
    repeat (20) begin
      repeat (5000) @(negedge clk);
      p_in(16'h018C, st); p_in(16'h0188, s188);
      if (st[5] && s188[5]) playing_seen = playing_seen + 1;
    end
    repeat (200_000) @(negedge clk);
    recording = 1'b0;
    p_in(16'h018C, st); p_in(16'h0188, s188);
    $display("  after the stop: 018C=%02x 0188=%02x, %0d nibbles taken, playing seen %0d times",
             st, s188, n_took, playing_seen);
    if (playing_seen == 0) fail("the playing flag (bit 5) never read set at 0x18C and 0x188 while playing");
    if (st[5] !== 1'b0) fail("the playing flag still reads set after the stop address");
    if (st[2] !== 1'b1 || s188[2] !== 1'b1) fail("EOS is not set at 0x18C and 0x188 after the stop address");

    // The stream: the RAM's nibbles from the start address, high nibble first.
    $display("  first nibble taken %x (the start address's high nibble %x); %0d taken for the block's 64",
             took[0], stream[0][7:4], n_took);
    k0 = 0;
    if (n_took < 64) fail("fewer nibbles taken than the 32 bytes hold");
    bad = 0;
    for (i = 0; i < 64; i = i + 1) begin
      want = i[0] ? stream[i/2][3:0] : stream[i/2][7:4];
      if (took[k0 + i] !== want) begin
        if (bad < 4) $display("  nibble %0d taken %x, RAM %x", i, took[k0 + i], want);
        bad = bad + 1;
      end
    end
    if (bad != 0) fail("the nibbles taken are not the RAM's in order");

    // The arithmetic: each sample against NP2kai's from the same state and nibble.
    m_samp = 0; m_delta = 127;
    bad = 0; capped = 0; at_clamp = 0;
    for (i = 0; i + 1 < n_took && i < 64; i = i + 1) begin
      if (i > 0) begin m_samp = pcm_at[i]; end
      np2_nibble(took[i]);
      if (m_delta == 24576) at_clamp = at_clamp + 1;
      if (m_capped && (pcm_at[i + 1] !== m_samp[15:0])) begin
        capped = capped + 1;
        $display("  DIVERGE nibble %0d (%x): a delta past 32767; sample %0d, NP2kai %0d",
                 i, took[i], pcm_at[i + 1], m_samp);
      end else if (pcm_at[i + 1] !== m_samp[15:0]) begin
        if (bad < 4) $display("  nibble %0d (%x): sample %0d, NP2kai %0d", i, took[i],
                              pcm_at[i + 1], m_samp);
        bad = bad + 1;
      end
    end
    // The block's last nibble: the vendored unit takes it on the advance at which the channel
    // ends, so no sample follows it (todo/audio/speak-board.md (c)); printed, not failed.
    if (n_took >= 64) begin
      m_samp = pcm_at[63];
      np2_nibble(took[63]);
      $display("  DIVERGE nibble 63 (%x): the block's last nibble, NP2kai's sample %0d is never output",
               took[63], m_samp);
    end
    $display("  %0d samples checked against NP2kai, %0d DIVERGE (delta past 32767)", i, capped);
    if (bad != 0) fail("a decoded sample is not NP2kai's");
    if (at_clamp == 0) fail("the stream never drove the step to its clamp (the arithmetic rows are too easy)");

    // ==== the limit wrap, the rate, EOS on the IRQ line and the pan at the outputs ====
    // 64 bytes in 8-bit mode at 0x0000-0x003F, each byte naming its own address: high nibble
    // {a5, a4, 1, 0}, low nibble a3-a0.
    for (i = 0; i < 64; i = i + 1) blk[i] = {i[5], i[4], 2'b10, i[3:0]};
    mem_setup(8'h60, 8'h02, 16'h0000, 16'h0001);
    for (i = 0; i < 64; i = i + 1) mem_write(blk[i]);
    putx(8'h00, 8'h01);
    // Start 0x0001 (byte 0x20), limit 0x0001 (its unit's last byte 0x3F), stop 0x0000 (byte 0x1F):
    // the stream wraps from 0x3F to 0 at the limit and ends at 0x1F (NP2kai sound/adpcmg.c
    // `if (pos >= ad->limit) pos = 0;`; ymfm ymfm_adpcm.cpp advance_address `else if (unitaddr ==
    // m_regs.limit()) { m_curaddress = 0;`), at delta-N 0x49BA (NP2kai adpcm_update `addr = (addr *
    // ad->base) >> 16`, ymfm clock `position = m_position + m_regs.delta_n()`: one nibble per
    // 65536 / 0x49BA = 3.472 of the chip's 55.47 kHz samples), panned left (0x101 = 82), with
    // 0x29 = 1F and 0x110 = 1B (only EOS unmasked: ymfm set_irq_mask `m_irq_enable &
    // ~m_flag_control & 0x1f`).
    putx(8'h10, 8'h80);
    putx(8'h01, 8'h82);
    putx(8'h02, 8'h01); putx(8'h03, 8'h00);
    putx(8'h04, 8'h00); putx(8'h05, 8'h00);
    putx(8'h0C, 8'h01); putx(8'h0D, 8'h00);
    putx(8'h09, 8'hBA); putx(8'h0A, 8'h49);
    putx(8'h0B, 8'hFF);
    o2_wait; p_out(16'h0188, 8'h29); o2_wait; p_out(16'h018A, 8'h1F);
    putx(8'h10, 8'h1B);
    n_took = 0; pk_l = 0; pk_r = 0; irq_before = 0;
    recording = 1'b1; measuring = 1'b1;
    putx(8'h00, 8'hA0);
    for (i = 0; i < 600; i = i + 1) begin
      repeat (5000) @(negedge clk);
      if (irq && n_took < 120) irq_before = irq_before + 1;
    end
    recording = 1'b0; measuring = 1'b0;
    $display("  limit wrap: %0d nibbles taken; irq %b at the end, %0d times before the stop; peak L %0d, R %0d",
             n_took, irq, irq_before, pk_l, pk_r);
    bad = 0;
    for (i = 0; i < 128; i = i + 1) begin
      want = i[0] ? blk[((i / 2) + 32) % 64][3:0] : blk[((i / 2) + 32) % 64][7:4];
      if (took[i] !== want) begin
        if (bad < 4) $display("  limit wrap: nibble %0d taken %x, want %x", i, took[i], want);
        bad = bad + 1;
      end
    end
    if (n_took < 128) fail("the limit-wrap block was not played through to its last nibble");
    if (bad != 0) fail("the limit wrap: the nibbles are not bytes 0x20-0x3F then 0x00-0x1F in order");
    per = (took_t[100] - took_t[4]) / 96.0 / (1.0e9 / (7_987_200.0 / 144.0));
    $display("  delta-N 0x49BA: %0.3f chip samples per nibble (65536 / 0x49BA = %0.3f)", per,
             65536.0 / 18874.0);
    if (per < 3.42 || per > 3.52) fail("the nibble period at delta-N 0x49BA is not 65536 / delta-N samples");
    if (irq !== 1'b1) fail("EOS did not raise the IRQ line with 0x29 = 1F and 0x110 = 1B");
    if (irq_before != 0) fail("the IRQ line rose before the stop address");
    if (pk_l < 256 || pk_r != 0) fail("ADPCM-B panned left (0x101 = 82) does not sound on snd_l alone");
    putx(8'h00, 8'h01);
    putx(8'h10, 8'h80);
    // The same with 0x29 = 1B (the EOS enable clear): no IRQ (ymfm set_irq_mask); panned right.
    o2_wait; p_out(16'h0188, 8'h29); o2_wait; p_out(16'h018A, 8'h1B);
    putx(8'h01, 8'h42);
    putx(8'h10, 8'h1B);
    pk_l = 0; pk_r = 0; measuring = 1'b1;
    putx(8'h00, 8'hA0);
    repeat (3_000_000) @(negedge clk);
    measuring = 1'b0;
    $display("  0x29 = 1B: irq %b after the stop; peak L %0d, R %0d", irq, pk_l, pk_r);
    if (irq !== 1'b0) fail("EOS raised the IRQ line with 0x29 bit 2 clear");
    if (pk_r < 256 || pk_l != 0) fail("ADPCM-B panned right (0x101 = 42) does not sound on snd_r alone");
    putx(8'h00, 8'h01);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_ADPCMB_PLAY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_ADPCMB_PLAY: FAIL (%0d errors)", errors);
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_SPB_ADPCMB_PLAY: TIMEOUT");
  end

endmodule
