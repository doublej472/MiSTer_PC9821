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
  wire       io_rd_wait, io_rd_hold, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr, ram_rdy, ram_wr_room;
  wire  [7:0] ram_wdata, ram_rdata;
  wire [15:0] ram_s_cur, ram_s_nxt;
  wire        ram_ready_next, ram_ready_start;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .spb(spb),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(ram_rdata), .ram_rdy(ram_rdy), .ram_wr_room(ram_wr_room),
    .ram_s_cur(ram_s_cur), .ram_s_nxt(ram_s_nxt),
    .ram_ready_next(ram_ready_next), .ram_ready_start(ram_ready_start),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  wire        sd_valid, sd_ready, sd_write, sd_resp;
  wire [15:0] sd_word_addr;
  wire [31:0] sd_addr = {BUF_BASE[31:18], sd_word_addr, 2'b00};
  wire [31:0] sd_din, sd_dout;
  wire  [3:0] sd_be;
  wire  [7:0] sd_burst = 8'd1;
  pc9821_adpcmb_ram ram (
    .clk(clk), .reset(reset || !spb),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_din(ram_rdata), .ram_rdy(ram_rdy), .wr_room(ram_wr_room),
    .s_cur(ram_s_cur), .s_nxt(ram_s_nxt), .ready_next(ram_ready_next), .ready_start(ram_ready_start),
    .mem_valid(sd_valid), .mem_ready(sd_ready), .mem_write(sd_write),
    .mem_word_addr(sd_word_addr), .mem_din(sd_din), .mem_dout(sd_dout),
    .mem_resp_valid(sd_resp), .mem_be(sd_be)
  );

  wire [15:0] dq; wire [12:0] sa; wire [1:0] ba, dqm;
  wire nwe, nras, ncas, ncs, cke, sd_busy;
  /* verilator lint_off PINCONNECTEMPTY */
  sdram_backend #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) be (
    .clk(clk), .reset(reset), .warm_reset(1'b0), .refresh_allowed(1'b1), .sdram_size(2'd2), .busy(sd_busy),
    .mem0_valid(1'b0), .mem0_ready(), .mem0_write(1'b0), .mem0_addr(27'd0), .mem0_din(32'd0),
    .mem0_din_hi(32'd0), .mem0_gath(1'b0), .mem0_gath_extra(441'd0), .mem0_dout(),
    .mem0_resp_valid(), .mem0_be(4'hF), .mem0_burst(4'd1),
    .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
    .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
    .mem2_valid(sd_valid), .mem2_ready(sd_ready), .mem2_write(sd_write), .mem2_addr(sd_addr[26:0]),
    .mem2_din(sd_din), .mem2_dout(sd_dout), .mem2_resp_valid(sd_resp), .mem2_be(sd_be),
    .mem3_valid(1'b0), .mem3_ready(), .mem3_addr(27'd0),
    .mem3_dout(), .mem3_resp_valid(), .mem3_burst(4'd1),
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
  // 100% public RAM bus + public snd_l/snd_r + public cen_out.
  // Every playback nibble advance fetches its RAM byte via ram_oe, and at 0x10B=0xFF with
  // FM/SSG silent, snd_l carries (pcm_gain(pcm, 255) >>> 1) at the 55.47 kHz FM sample rate.
  reg         oe_q = 1'b0;
  reg  [17:0] oe_addr_q = 18'd0;
  reg   [7:0] oe_byte_q = 8'd0;
  reg  [17:0] fetch_addr [0:255];
  reg   [7:0] fetch_byte [0:255];
  real        fetch_t    [0:255];
  integer     n_fetch = 0;
  reg         recording = 1'b0;

  reg  [7:0]  cen_div = 8'd0;
  wire        cen55 = cen_out && (cen_div == 8'd143);
  reg signed [19:0] snd_seq [0:511];
  integer     n_snd = 0;

  always @(posedge clk) begin
    if (reset) cen_div <= 8'd0;
    else if (cen_out) cen_div <= (cen_div == 8'd143) ? 8'd0 : cen_div + 8'd1;

    oe_q <= ram_oe;
    if (ram_oe) begin
      oe_addr_q <= ram_addr;
      oe_byte_q <= ram_rdata;
    end
    if (recording && oe_q && !ram_oe && n_fetch < 256) begin
      fetch_addr[n_fetch] <= oe_addr_q;
      fetch_byte[n_fetch] <= oe_byte_q;
      fetch_t[n_fetch]    <= $realtime;
      n_fetch <= n_fetch + 1;
    end
    if (recording && cen55 && n_snd < 512) begin
      snd_seq[n_snd] <= snd_l;
      n_snd <= n_snd + 1;
    end
  end

  // Public output scaling from 16-bit decoded ADPCM-B sample to snd_l at level 0xFF (gain *255/256, >>>1 in jt08_acc).
  function automatic integer exp_snd_l(input integer pcm16);
    integer g;
    begin
      g = (pcm16 * 255) >>> 8;
      exp_snd_l = g >>> 1;
    end
  endfunction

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
  integer   i, bad, playing_seen, capped, at_clamp, off, exp_s, got_s, prev_got;
  reg [3:0] want;
  reg [17:0] want_addr;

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
    n_fetch = 0; n_snd = 0;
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
    $display("  after the stop: 018C=%02x 0188=%02x, %0d RAM fetches, playing seen %0d times",
             st, s188, n_fetch, playing_seen);
    if (playing_seen == 0) fail("the playing flag (bit 5) never read set at 0x18C and 0x188 while playing");
    if (st[5] !== 1'b0) fail("the playing flag still reads set after the stop address");
    if (st[2] !== 1'b1 || s188[2] !== 1'b1) fail("EOS is not set at 0x18C and 0x188 after the stop address");

    // The stream: verify all 64 nibble fetches read bytes 0x0200..0x021F (2 fetches/byte) in order.
    $display("  first RAM fetch addr=%05x byte=%02x (start 00200 byte %02x); %0d fetches for 64 nibbles",
             fetch_addr[0], fetch_byte[0], stream[0], n_fetch);
    if (n_fetch < 64) fail("fewer RAM nibble fetches than the 32 bytes hold");
    bad = 0;
    for (i = 0; i < 64; i = i + 1) begin
      want_addr = 18'h00200 + 18'(i / 2);
      if (fetch_addr[i] !== want_addr || fetch_byte[i] !== stream[i / 2]) begin
        if (bad < 4) $display("  fetch %0d addr=%05x byte=%02x, want %05x/%02x",
                              i, fetch_addr[i], fetch_byte[i], want_addr, stream[i / 2]);
        bad = bad + 1;
      end
    end
    if (bad != 0) fail("the RAM fetches are not the block's bytes in order from the start address");

    // The arithmetic: locate the first non-zero decoded sample on public snd_l and compare
    // every decoded nibble (0..62) against NP2kai's arithmetic through the public 0xFF gain + >>>1 mix.
    off = -1;
    for (i = 0; i < n_snd; i = i + 1) begin
      if (snd_seq[i] != 0 && off < 0) off = i;
    end
    if (off < 0 || off + 63 > n_snd) begin
      fail("ADPCM-B playback produced no waveform on snd_l");
    end else begin
      m_samp = 0; m_delta = 127;
      bad = 0; capped = 0; at_clamp = 0;
      for (i = 0; i < 63; i = i + 1) begin
        want = i[0] ? stream[i / 2][3:0] : stream[i / 2][7:4];
        np2_nibble(want);
        if (m_delta == 24576) at_clamp = at_clamp + 1;
        exp_s = exp_snd_l(m_samp);
        got_s = int'(snd_seq[off + i]);
        if (m_capped && (got_s != exp_s)) begin
          capped = capped + 1;
          $display("  DIVERGE nibble %0d (%x): a delta past 32767; snd_l %0d, NP2kai %0d",
                   i, want, got_s, exp_s);
          // Re-sync NP2kai sample state to the vendored chip's post-cap sample (invert *255/512)
          // for subsequent non-capped deltas, mirroring the original per-step check.
          if (got_s >= 0) m_samp = (got_s * 512) / 255;
          else            m_samp = -((-got_s * 512) / 255);
          if (m_samp > 32767) m_samp = 32767;
          if (m_samp < -32768) m_samp = -32768;
        end else if (got_s < exp_s - 2 || got_s > exp_s + 2) begin
          if (bad < 4) $display("  nibble %0d (%x): snd_l %0d, NP2kai %0d (m_samp=%0d)",
                                i, want, got_s, exp_s, m_samp);
          bad = bad + 1;
        end
      end
      want = stream[31][3:0];
      np2_nibble(want);
      $display("  DIVERGE nibble 63 (%x): the block's last nibble, NP2kai's snd_l %0d is never output",
               want, exp_snd_l(m_samp));
      $display("  63 samples checked on snd_l against NP2kai (start offset %0d), %0d DIVERGE (delta past 32767)",
               off, capped);
      if (bad != 0) fail("a decoded sample on snd_l is not NP2kai's");
      if (at_clamp == 0) fail("the stream never drove the step to its clamp (the arithmetic rows are too easy)");
    end

    // ==== the limit wrap, the rate, EOS on the IRQ line and the pan at the outputs ====
    // 64 bytes in 8-bit mode at 0x0000-0x003F, each byte naming its own address: high nibble
    // {a5, a4, 1, 0}, low nibble a3-a0.
    for (i = 0; i < 64; i = i + 1) blk[i] = {i[5], i[4], 2'b10, i[3:0]};
    mem_setup(8'h60, 8'h02, 16'h0000, 16'h0001);
    for (i = 0; i < 64; i = i + 1) mem_write(blk[i]);
    putx(8'h00, 8'h01);
    putx(8'h10, 8'h80);
    putx(8'h01, 8'h82);
    putx(8'h02, 8'h01); putx(8'h03, 8'h00);
    putx(8'h04, 8'h00); putx(8'h05, 8'h00);
    putx(8'h0C, 8'h01); putx(8'h0D, 8'h00);
    putx(8'h09, 8'hBA); putx(8'h0A, 8'h49);
    putx(8'h0B, 8'hFF);
    o2_wait; p_out(16'h0188, 8'h29); o2_wait; p_out(16'h018A, 8'h1F);
    putx(8'h10, 8'h1B);
    n_fetch = 0; n_snd = 0; pk_l = 0; pk_r = 0; irq_before = 0;
    recording = 1'b1; measuring = 1'b1;
    putx(8'h00, 8'hA0);
    for (i = 0; i < 600; i = i + 1) begin
      repeat (5000) @(negedge clk);
      if (irq && n_fetch < 120) irq_before = irq_before + 1;
    end
    recording = 1'b0; measuring = 1'b0;
    $display("  limit wrap: %0d RAM fetches; irq %b at the end, %0d times before the stop; peak L %0d, R %0d",
             n_fetch, irq, irq_before, pk_l, pk_r);
    bad = 0;
    for (i = 0; i < 128; i = i + 1) begin
      want_addr = 18'(((i / 2) + 32) % 64);
      if (fetch_addr[i] !== want_addr || fetch_byte[i] !== blk[want_addr[5:0]]) begin
        if (bad < 4) $display("  limit wrap: fetch %0d addr=%05x byte=%02x, want %05x/%02x",
                              i, fetch_addr[i], fetch_byte[i], want_addr, blk[want_addr[5:0]]);
        bad = bad + 1;
      end
    end
    if (n_fetch < 128) fail("the limit-wrap block was not played through to its last nibble");
    if (bad != 0) fail("the limit wrap: the RAM fetches are not bytes 0x20-0x3F then 0x00-0x1F in order");
    per = (fetch_t[100] - fetch_t[4]) / 96.0 / (1.0e9 / (7_987_200.0 / 144.0));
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
