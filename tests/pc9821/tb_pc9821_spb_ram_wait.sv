`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_RAM_WAIT: the vendored ADPCM-B unit's RAM-ready wait (jt08_adpcm_drvB `LOCAL CHANGE (PC-98 core, ADPCM-B RAM ready)`, `if (waits[0] && ~sel_ram && ram_rdy)`) holds a memory read until the RAM answers: with the Speak Board glue and a sample RAM that raises ram_rdy 200 clk (2.2 us at 90 MHz) after each read strobe, far past the unit's fixed six-enable window (`RDWAIT = 4`, 751 ns), 48 bytes written in 8-bit mode at start 0x0010 read back through 0x108 in memory-read mode in order from the third read on (ymfm ymfm_adpcm.cpp read_ram's two dummy bytes, as tb_pc9821_spb_adpcmb_ram), and a block of the same bytes plays with every nibble the RAM's, in order from the start address (the unit's playback fetch waits as well), with no playback advance finding the previous fetch still owed (the unit's simulation assertion). pc9821_adpcmb_ram never makes the unit wait (its own assertion, tb_pc9821_spb_ram_stress), so this bench stands in a slow RAM model for it.
// ==== DUT ====

module tb_pc9821_spb_ram_wait;
  localparam integer SYS_CLOCK_HZ = 90_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam integer RAM_DELAY    = 200;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr;
  wire  [7:0] ram_wdata;
  reg   [7:0] ram_rdata = 8'h00;
  reg         ram_rdy = 1'b0;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .spb(1'b1),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(ram_rdata), .ram_rdy(ram_rdy), .ram_wr_room(1'b1),
    /* verilator lint_off PINCONNECTEMPTY */
    .ram_s_cur(), .ram_s_nxt(),
    /* verilator lint_on PINCONNECTEMPTY */
    .ram_ready_next(1'b1), .ram_ready_start(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // ==== THE SLOW RAM: a read answers RAM_DELAY clk after its strobe ====
  reg  [7:0] mem [0:262143];
  reg        oe_q = 1'b0, wr_q = 1'b0;
  integer    rd_wait = -1;
  always @(posedge clk) begin
    oe_q <= ram_oe;
    wr_q <= ram_wr;
    if (ram_wr && !wr_q) mem[ram_addr] <= ram_wdata;
    if (!ram_oe) begin
      ram_rdy <= 1'b0;
      rd_wait <= -1;
    end else if (!oe_q) begin
      ram_rdy <= 1'b0;
      rd_wait <= RAM_DELAY;
    end else if (rd_wait == 0) begin
      ram_rdata <= mem[ram_addr];
      ram_rdy   <= 1'b1;
      rd_wait   <= -1;
    end else if (rd_wait > 0) begin
      rd_wait <= rd_wait - 1;
    end
  end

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
  // 100% public RAM bus + public snd_l + public cen_out.
  // Record every completed playback RAM fetch (on ram_oe falling edge) and every 55.47 kHz
  // snd_l sample, verifying both that ram_oe waited for ram_rdy on all 64 nibble fetches AND
  // that the decoder actually decoded those delayed bytes into the exact NP2kai waveform on snd_l.
  reg  [17:0] oe_addr_q = 18'd0;
  reg   [7:0] oe_byte_q = 8'd0;
  reg         oe_rdy_q  = 1'b0;
  reg  [17:0] fetch_addr [0:255];
  reg   [7:0] fetch_byte [0:255];
  reg         fetch_rdy  [0:255];
  integer     n_fetch = 0;
  reg         recording = 1'b0;

  reg   [7:0] cen_div = 8'd0;
  wire        cen55 = cen_out && (cen_div == 8'd143);
  reg signed [19:0] snd_seq [0:511];
  integer     n_snd = 0;

  always @(posedge clk) begin
    if (reset) cen_div <= 8'd0;
    else if (cen_out) cen_div <= (cen_div == 8'd143) ? 8'd0 : cen_div + 8'd1;

    if (ram_oe) begin
      oe_addr_q <= ram_addr;
      oe_byte_q <= ram_rdata;
      oe_rdy_q  <= ram_rdy;
    end
    if (recording && oe_q && !ram_oe && n_fetch < 256) begin
      fetch_addr[n_fetch] <= oe_addr_q;
      fetch_byte[n_fetch] <= oe_byte_q;
      fetch_rdy[n_fetch]  <= oe_rdy_q;
      n_fetch <= n_fetch + 1;
    end
    if (recording && cen55 && n_snd < 512) begin
      snd_seq[n_snd] <= snd_l;
      n_snd <= n_snd + 1;
    end
  end

  function automatic integer exp_snd_l(input integer pcm16);
    integer g;
    begin
      g = (pcm16 * 255) >>> 8;
      exp_snd_l = g >>> 1;
    end
  endfunction

  integer m_samp, m_delta;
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
      if (!nib[3]) begin m_samp = m_samp + s; if (m_samp > 32767) m_samp = 32767; end
      else begin m_samp = m_samp - s; if (m_samp < -32768) m_samp = -32768; end
      m_delta = dlt;
    end
  endtask

  reg [7:0] pat [0:63];
  reg [7:0] rd, st;
  reg [3:0] want;
  reg [17:0] want_addr;
  integer   i, bad, bad_snd, off, exp_s, got_s;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);
    putx(8'h10, 8'h00);
    for (i = 0; i < 64; i = i + 1) pat[i] = (i * 37 + 11) & 8'hFF;
    mem_setup(8'h60, 8'h02, 16'h0010, 16'h0011);
    for (i = 0; i < 48; i = i + 1) mem_write(pat[i]);
    putx(8'h00, 8'h01);
    mem_setup(8'h20, 8'h02, 16'h0010, 16'h0011);
    bad = 0;
    for (i = 0; i < 50; i = i + 1) begin
      mem_read(rd);
      if (i >= 2 && rd !== pat[i-2]) begin
        if (bad < 4) $display("  read %0d = %02x, want %02x", i, rd, pat[i-2]);
        bad = bad + 1;
      end
    end
    $display("  slow RAM read-back: 50 reads, %0d wrong from the third on", bad);
    if (bad != 0) fail("a memory read did not wait for the RAM's answer");
    putx(8'h00, 8'h01);
    // Play the first 32 bytes (start 0x0010, stop 0x0010) at delta-N 0xFFFF.
    putx(8'h10, 8'h80);
    putx(8'h01, 8'hC2);
    putx(8'h02, 8'h10); putx(8'h03, 8'h00);
    putx(8'h04, 8'h10); putx(8'h05, 8'h00);
    putx(8'h09, 8'hFF); putx(8'h0A, 8'hFF);
    putx(8'h0B, 8'hFF);
    n_fetch = 0; n_snd = 0;
    recording = 1'b1;
    putx(8'h00, 8'hA0);
    repeat (300_000) @(negedge clk);
    recording = 1'b0;
    p_in(16'h018C, st);
    bad = 0;
    for (i = 0; i < 64; i = i + 1) begin
      want_addr = 18'h00200 + 18'(i / 2);
      if (fetch_addr[i] !== want_addr || fetch_byte[i] !== pat[i / 2] || !fetch_rdy[i]) begin
        if (bad < 4) $display("  fetch %0d addr=%05x byte=%02x rdy=%b, want %05x/%02x/1",
                              i, fetch_addr[i], fetch_byte[i], fetch_rdy[i], want_addr, pat[i / 2]);
        bad = bad + 1;
      end
    end
    // Also verify the decoded waveform on public snd_l matches NP2kai decode of pat[0..31].
    off = -1;
    for (i = 0; i < n_snd; i = i + 1)
      if (snd_seq[i] != 0 && off < 0) off = i;
    bad_snd = 0;
    if (off < 0 || off + 63 > n_snd) begin
      fail("slow RAM playback produced no decoded audio on snd_l");
    end else begin
      m_samp = 0; m_delta = 127;
      for (i = 0; i < 63; i = i + 1) begin
        want = i[0] ? pat[i / 2][3:0] : pat[i / 2][7:4];
        np2_nibble(want);
        exp_s = exp_snd_l(m_samp);
        got_s = int'(snd_seq[off + i]);
        if (got_s < exp_s - 2 || got_s > exp_s + 2) begin
          if (bad_snd < 4) $display("  snd_l[%0d] = %0d, want %0d (nibble %x)", i, got_s, exp_s, want);
          bad_snd = bad_snd + 1;
        end
      end
    end
    $display("  slow RAM playback: %0d RAM fetches (%0d bad), 63 snd_l samples (%0d bad), 018C=%02x",
             n_fetch, bad, bad_snd, st);
    if (n_fetch < 64) fail("the block was not played through");
    if (bad != 0) fail("a playback fetch did not wait for the RAM's answer");
    if (bad_snd != 0) fail("decoded audio on snd_l did not match the delayed RAM bytes");
    if (!st[2]) fail("EOS did not set after slow RAM playback finished");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_RAM_WAIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_RAM_WAIT: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_SPB_RAM_WAIT: TIMEOUT");
  end

endmodule
