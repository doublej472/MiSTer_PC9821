`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_RAM_STRESS: the Speak Board's ADPCM-B sample RAM answers every memory read of the YM2608 from its buffer, inside the chip's own fixed read window (jt08_adpcm_drvB RDWAIT = 4: the byte is taken at the sixth clock enable after the strobe) so that the RAM-ready wait never holds the chip, and with the byte the RAM holds, at every core clock the build allows: six copies of the whole path (pc9821_opna, pc9821_adpcmb_ram, the REAL split_sdram_backend and sdram_chip_model at the profile's CAS latency) run at 25, 50, 90 (base), 100 and 120 MHz (the overclock presets, CAS 3) and 133 MHz, each with the other three SDRAM requesters at their worst shapes with random gaps and alignment (port 0: 4-dword line fills, single and paired posted stores, four-entry gather sessions with partial byte masks; port 1: 8-dword font fetches; port 3: 1- to 15-dword scanout bursts) and refresh, while the guest drives the board's ports back to back with no polling: 8-bit and 1-bit mode writes and read-backs of 64 bytes through 0x108 (and of 61 over 64, a word partly written), playback at delta-N FFFFh (the 55.5 kHz maximum) with repeat over short blocks, key-on straight after the start and stop writes, the start rewritten during playback (the next repeat jumps there) and rewritten in 0.1 us steps up to a repeat wrap's fetch, a limit wrap to address 0, and key-on/key-off bursts; pc9821_adpcmb_ram's assertion (a strobe whose word is not resident) never fires, every byte the chip takes equals the RAM's, no guest write is refused for room, every byte written back to SDRAM is the chip's latest to it, and the read-back bytes are the written ones from the third read on. Two more copies (25 and 90 MHz) put an adversarial model on the RAM's SDRAM port, granting each request after 0 to 150 or 180 clk, half of them within 8 clk of that maximum, so a fill stays inside the per-fill bound W that docs/dev/pc9821-port-status.md derives for the real controller (179 and 210 clk): blocks in both granularities are written, then read back from their start again and again through 0x108, each run stopping at a random byte and followed by a restart (0x100 = 20), a key-on that plays the block, or a rewrite of its first bytes (the unit reloads the start at every 0x100 write and reads two dummy bytes first, ymfm ymfm_adpcm.cpp adpcm_b_channel::write `m_curaddress = LATCH_ADDRESS;`, read_ram); there too the assertion never fires, every byte the chip takes equals the RAM's (so an entry whose fill still waits for its grant is never given to another word), and every read-back byte is the one written.
// ==== DUT ====

module spb_stress_unit #(
    parameter integer SYS_HZ = 90_000_000,
    parameter integer SEED   = 1,
    // ADV: the SDRAM port is a model that grants each request after 0 to GMAX clk instead of
    // the real controller (see g_adv), and the guest runs the restart rows below.
    parameter bit     ADV    = 1'b0
) (
    output reg done,
    output integer errors,
    output integer reads,
    output integer fill_worst,
    output integer slack_min,
    output integer hold_rd,
    output integer hold_ctl
);
  localparam real    CLK_NS   = 1_000_000_000.0 / SYS_HZ;
  localparam [31:0]  BUF_BASE = 32'h0110_0000;
  localparam integer CAS      = (SYS_HZ < 100_000_000) ? 2 : 3;
  function automatic [7:0] init_byte(input [17:0] a);
    init_byte = (a[7:0] ^ a[15:8] ^ {a[17:16], 6'h15}) | 8'h01;
  endfunction

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr, ram_rdy, ram_wr_room, ram_ready_next, ram_ready_start;
  wire  [7:0] ram_wdata, ram_rdata;
  wire [15:0] ram_s_cur, ram_s_nxt;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .spb(1'b1),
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
    .clk(clk), .reset(reset), .buf_base(BUF_BASE),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_din(ram_rdata), .ram_rdy(ram_rdy), .wr_room(ram_wr_room),
    .s_cur(ram_s_cur), .s_nxt(ram_s_nxt), .ready_next(ram_ready_next), .ready_start(ram_ready_start),
    .sdram_valid(sd_valid), .sdram_ready(sd_ready), .sdram_write(sd_write),
    .sdram_addr(sd_addr), .sdram_din(sd_din), .sdram_dout(sd_dout),
    .sdram_resp_valid(sd_resp), .sdram_be(sd_be), .sdram_burstcount(sd_burst)
  );

  // ==== the other requesters, at their worst shapes ====
  reg         load = 1'b0;
  integer     rng = SEED;
  reg         v0 = 0, w0 = 0, g0 = 0, v1 = 0, v3 = 0;
  reg  [31:0] a0 = 0, a1 = 32'h0080_0000, a3 = 32'h0090_0000;
  reg   [7:0] b0 = 8'd4, b3 = 8'd15;
  reg   [3:0] be0 = 4'hF;
  wire        r0, r1, r3;
  integer     gap0 = 0, gap1 = 0, gap3 = 0;
  always @(posedge clk) begin
    if (!load) begin
      // A request already presented is held to its accept (the bridge's contract).
      if (v0 && r0) v0 <= 0;
      if (v1 && r1) v1 <= 0;
      if (v3 && r3) v3 <= 0;
    end else begin
      // Port 0: a new request after its random gap; the payload holds until it is taken.
      if (v0 && r0) begin v0 <= 0; gap0 <= $unsigned($random(rng)) % 6; end
      else if (!v0 && gap0 > 0) gap0 <= gap0 - 1;
      else if (!v0) begin
        v0 <= 1;
        a0 <= {8'h00, $unsigned($random(rng))} & 32'h00FF_F800;
        case ($unsigned($random(rng)) % 4)
          0: begin w0 <= 0; g0 <= 0; b0 <= 8'd4; be0 <= 4'hF; end
          1: begin w0 <= 1; g0 <= 0; b0 <= 8'd1; be0 <= 4'h3; end
          2: begin w0 <= 1; g0 <= 0; b0 <= 8'd2; be0 <= 4'hF; end
          default: begin w0 <= 1; g0 <= 1; b0 <= 8'd4; be0 <= 4'b0101; end
        endcase
      end
      if (v1 && r1) begin v1 <= 0; gap1 <= $unsigned($random(rng)) % 4; end
      else if (!v1 && gap1 > 0) gap1 <= gap1 - 1;
      else if (!v1) begin v1 <= 1; a1 <= 32'h0080_0000 | ({8'h00, $unsigned($random(rng))} & 32'h003F_FFC0); end
      if (v3 && r3) begin v3 <= 0; gap3 <= $unsigned($random(rng)) % 4; end
      else if (!v3 && gap3 > 0) gap3 <= gap3 - 1;
      else if (!v3) begin
        v3 <= 1; a3 <= 32'h0090_0000 | ({8'h00, $unsigned($random(rng))} & 32'h003F_FFC0);
        b3 <= ($unsigned($random(rng)) % 3 == 0) ? 8'd15 : (8'd1 + $unsigned($random(rng)) % 15);
      end
    end
  end
  // A gather's entries share entry 0's row: entry 0 is the row base, the others offsets in it.
  wire [440:0] gx_row;
  genvar gj;
  generate for (gj = 1; gj < 8; gj = gj + 1) begin : g_row
    if (gj < 4) begin : g_e
      assign gx_row[(gj-1)*63 +: 63] = {a0[26:0] + 27'(gj*4), 32'h1234_5678, 4'b1010};
    end else begin : g_z
      assign gx_row[(gj-1)*63 +: 63] = 63'd0;
    end
  end endgenerate

  wire sd_busy;
  generate if (!ADV) begin : g_real
  wire [15:0] dq; wire [12:0] sa; wire [1:0] ba, dqm;
  wire nwe, nras, ncas, ncs, cke;
  /* verilator lint_off PINCONNECTEMPTY */
  split_sdram_backend #(.SYS_CLOCK_HZ(SYS_HZ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) be (
    .clk(clk), .reset(reset), .refresh_allowed(1'b1), .sdram_size(2'd2), .busy(sd_busy),
    .mem0_valid(v0), .mem0_ready(r0), .mem0_write(w0), .mem0_addr(a0), .mem0_din(32'hA5A5_5A5A),
    .mem0_din_hi(32'h0F0F_F0F0), .mem0_gath(g0), .mem0_gath_extra(g0 ? gx_row : 441'd0), .mem0_dout(),
    .mem0_resp_valid(), .mem0_be(be0), .mem0_burstcount(b0),
    .mem1_valid(v1), .mem1_ready(r1), .mem1_write(1'b0), .mem1_addr(a1), .mem1_din(32'd0),
    .mem1_dout(), .mem1_resp_valid(), .mem1_be(4'hF), .mem1_burstcount(8'd8),
    .mem2_valid(sd_valid), .mem2_ready(sd_ready), .mem2_write(sd_write), .mem2_addr(sd_addr),
    .mem2_din(sd_din), .mem2_dout(sd_dout), .mem2_resp_valid(sd_resp), .mem2_be(sd_be),
    .mem2_burstcount(sd_burst),
    .mem3_valid(v3), .mem3_ready(r3), .mem3_write(1'b0), .mem3_addr(a3), .mem3_din(32'd0),
    .mem3_dout(), .mem3_resp_valid(), .mem3_be(4'hF), .mem3_burstcount(b3),
    .sdram_dq(dq), .sdram_a(sa), .sdram_ba(ba), .sdram_dqm(dqm),
    .sdram_nwe(nwe), .sdram_nras(nras), .sdram_ncas(ncas), .sdram_ncs(ncs), .sdram_cke(cke));
  /* verilator lint_on PINCONNECTEMPTY */
  sdram_chip_model #(.CAS(CAS), .FREQ_HZ(SYS_HZ), .GRADE(7),
                     .REFRESH_INTERVAL(SYS_HZ / 128_000)) chip (
    .clk(clk), .DQ(dq), .A(sa), .BA(ba), .nRAS(nras), .nCAS(ncas), .nWE(nwe), .nCS(ncs));
  end else begin : g_adv
    // ==== THE ADVERSARIAL PORT: one request at a time, granted after 0..GMAX clk ====
    // GMAX keeps a fill (grant, then a response 2-9 clk later) inside the per-fill SDRAM bound W
    // docs/dev/pc9821-port-status.md derives for the real controller (179 clk at 25 MHz, 210 at 90),
    // so the adapter's no-miss argument still holds and its assertion stays armed; half the
    // requests wait GMAX-7..GMAX. The store starts with init_byte's pattern, never zero.
    localparam integer GMAX = (SYS_HZ < 50_000_000) ? 150 : 180;
    reg  [31:0] store [0:65535];
    reg         rdy_r = 1'b0, resp_r = 1'b0;
    reg  [31:0] dout_r = 32'd0;
    integer     gwait = -1, rlat = -1, wi;
    reg  [15:0] rword = 16'd0;
    initial
      for (wi = 0; wi < 65536; wi = wi + 1)
        store[wi] = {init_byte(18'(wi * 4 + 3)), init_byte(18'(wi * 4 + 2)),
                     init_byte(18'(wi * 4 + 1)), init_byte(18'(wi * 4))};
    assign sd_ready = rdy_r;
    assign sd_resp  = resp_r;
    assign sd_dout  = dout_r;
    assign sd_busy  = 1'b0;
    assign r0 = 1'b0; assign r1 = 1'b0; assign r3 = 1'b0;
    always @(posedge clk) begin
      rdy_r  <= 1'b0;
      resp_r <= 1'b0;
      if (rlat > 0) rlat <= rlat - 1;
      else if (rlat == 0) begin resp_r <= 1'b1; dout_r <= store[rword]; rlat <= -1; end
      if (sd_valid && !rdy_r) begin
        if (gwait < 0)
          case ($unsigned($random(rng)) % 4)
            0:       gwait <= $unsigned($random(rng)) % 4;
            1:       gwait <= $unsigned($random(rng)) % (GMAX + 1);
            default: gwait <= GMAX - $unsigned($random(rng)) % 8;
          endcase
        else if (gwait > 0) gwait <= gwait - 1;
        else begin
          rdy_r <= 1'b1;
          gwait <= -1;
          if (sd_write) begin
            for (wi = 0; wi < 4; wi = wi + 1)
              if (sd_be[wi]) store[sd_addr[17:2]][wi*8 +: 8] <= sd_din[wi*8 +: 8];
          end else begin
            rword <= sd_addr[17:2];
            rlat  <= 2 + $unsigned($random(rng)) % 8;
          end
        end
      end
    end
  end endgenerate

  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL [%0d MHz]: %0s @ %0t", SYS_HZ / 1_000_000, message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS: the board's ports, back to back ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0;
      while (io_wr_wait) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
    end
  endtask
  task automatic putx(input [7:0] r, input [7:0] d);
    begin p_out(16'h018C, r); p_out(16'h018E, d); end
  endtask
  task automatic setup(input [7:0] ctl, input [7:0] mode2, input [15:0] start, input [15:0] stop,
                       input [15:0] limit);
    begin
      putx(8'h00, 8'h01);
      putx(8'h10, 8'h80);
      putx(8'h01, mode2);
      putx(8'h02, start[7:0]); putx(8'h03, start[15:8]);
      putx(8'h04, stop[7:0]);  putx(8'h05, stop[15:8]);
      putx(8'h0C, limit[7:0]); putx(8'h0D, limit[15:8]);
      putx(8'h09, 8'hFF); putx(8'h0A, 8'hFF); putx(8'h0B, 8'hFF);
      putx(8'h00, ctl);
      p_out(16'h018C, 8'h08);
    end
  endtask

  // ==== CHECKS ====
  reg  [7:0] ref_mem [0:262143];
  integer    ref_cyc [0:262143];     // the cycle of the chip's last write to each byte
  integer    wb_cyc = 0;             // the cycle a write-back request was presented
  reg        sdv_q = 1'b0;
  wire [2:0] fsm   = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.state;
  reg        wr_q = 1'b0, oe_q = 1'b0;
  integer    fill_t = 0, fill_cnt = 0;
  reg        fill_on = 1'b0;
  // Slack: from a fill's completion to the chip's first strobe of that word.
  reg [15:0] last_fill_tag;
  integer    last_fill_at = 0, cyc = 0, hr_run = 0, hc_run = 0, oe_run = 0;
  // Every chip read strobe, counted, with its byte address.
  integer    rd_seen = 0;
  reg [17:0] rd_last = 18'd0;
  integer    i, j, pass;
  initial begin
    for (i = 0; i < 262144; i = i + 1) begin
      ref_mem[i] = ADV ? init_byte(i[17:0]) : 8'hxx;
      ref_cyc[i] = 0;
    end
    done = 0; errors = 0; reads = 0; fill_worst = 0; slack_min = 1_000_000; hold_rd = 0; hold_ctl = 0;
  end
  always @(posedge clk) begin
    cyc <= cyc + 1;
    wr_q <= ram_wr; oe_q <= ram_oe;
    if (ram_wr && !wr_q) begin ref_mem[ram_addr] <= ram_wdata; ref_cyc[ram_addr] <= cyc; end
    sdv_q <= sd_valid;
    if (sd_valid && !sdv_q) wb_cyc <= cyc;
    if (ram_wr && !wr_q && !ram_wr_room) fail("a memory write with no room");
    // Every byte the RAM writes back to SDRAM is the chip's latest write to it before the
    // write-back read its word, two clk before presenting it (a later byte is written again).
    if (sd_valid && sd_write && sd_ready)
      for (i = 0; i < 4; i = i + 1)
        if (sd_be[i] && (ADV || ref_mem[{sd_addr[17:2], i[1:0]}] !== 8'hxx) &&
            (ref_cyc[{sd_addr[17:2], i[1:0]}] < wb_cyc - 2) &&
            (sd_din[i*8 +: 8] !== ref_mem[{sd_addr[17:2], i[1:0]}]))
          fail("a write-back carried a byte the chip did not write last");
    // The chip's own window, independently of the RAM's assertion: the byte is there within
    // three clk of the strobe (the window is six clock enables, 18 clk at 25 MHz).
    if (oe_q && ram_oe && !ram_rdy && (oe_run >= 3)) fail("a read strobe went three clk without its byte");
    oe_run <= ram_oe ? oe_run + 1 : 0;
    if (ram_oe && !oe_q) begin rd_seen <= rd_seen + 1; rd_last <= ram_addr; end
    if (dut.cen && (fsm == 3'd3) && ram_oe) begin
      reads <= reads + 1;
      if (!ram_rdy) fail("the chip ended a read cycle with the byte not ready");
      if ((ADV || ref_mem[ram_addr] !== 8'hxx) && ram_rdata !== ref_mem[ram_addr]) begin
        $display("  [%0d MHz] stale byte: %05x took %02x, RAM %02x", SYS_HZ / 1_000_000, ram_addr,
                 ram_rdata, ref_mem[ram_addr]);
        fail("the chip took a byte the RAM did not hold");
      end
    end
    // The fill engine's SDRAM read latency, valid to response.
    if (sd_valid && !sd_write && !fill_on && load) begin fill_on <= 1'b1; fill_t <= 0; end
    else if (fill_on) begin
      fill_t <= fill_t + 1;
      if (sd_resp) begin
        fill_on <= 1'b0; fill_cnt <= fill_cnt + 1;
        if (fill_t + 1 > fill_worst) fill_worst <= fill_t + 1;
        last_fill_tag <= sd_addr[17:2]; last_fill_at <= cyc;
      end
    end
    if (load && ram_oe && !oe_q && (ram_addr[17:2] == last_fill_tag) && (cyc - last_fill_at < slack_min)) begin
      slack_min <= cyc - last_fill_at;
    end
    // The longest a guest 0x108 read waited for the RAM alone (every other condition of its
    // presentation met), and the longest a control write waited for ready_start.
    if (dut.rr_pend && dut.wrq_empty && (dut.dr_state == 2'd0) && !dut.dr_fire && dut.mem_quiet &&
        !ram_ready_next) begin
      hr_run <= hr_run + 1;
      if (hr_run + 1 > hold_rd) hold_rd <= hr_run + 1;
    end else hr_run <= 0;
    if (dut.dr_fire && dut.dr_ctl && !ram_ready_start) begin
      hc_run <= hc_run + 1;
      if (hc_run + 1 > hold_ctl) hold_ctl <= hc_run + 1;
    end else hc_run <= 0;
  end

  reg [7:0] b;
  reg [7:0] pat [0:63];
  reg [15:0] st;
  integer    seen, k, nw, n, m, rs;
  reg  [1:0] mode2;
  // The next chip read strobe after the one counted as seen.
  task automatic next_read;
    begin
      seen = rd_seen;
      while (rd_seen == seen) @(negedge clk);
    end
  endtask
  task automatic rw_block(input [7:0] mode2, input [15:0] start, input [15:0] stop, input integer n);
    begin
      for (j = 0; j < n; j = j + 1) pat[j] = $unsigned($random(rng));
      setup(8'h60, mode2, start, stop, 16'hFFFF);
      for (j = 0; j < n; j = j + 1) p_out(16'h018E, pat[j]);
      setup(8'h20, mode2, start, stop, 16'hFFFF);
      for (j = 0; j < n + 2; j = j + 1) begin
        p_in(16'h018E, b);
        if (j >= 2 && b !== pat[j-2]) fail("a 0x108 read-back byte is not the byte written");
      end
    end
  endtask

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    wait (!sd_busy);
    repeat (200) @(negedge clk);
    load = 1'b1;
    putx(8'h10, 8'h00);
    if (ADV) begin
      // ==== ADV: restarts that leave the next word's fill outstanding ====
      // A block is written, then read back from its start again and again, each read run
      // stopping at a random byte; the next 0x100 write restarts it (the unit reloads the start
      // address at every 0x100 write and reads two dummy bytes first, ymfm ymfm_adpcm.cpp
      // adpcm_b_channel::write `m_curaddress = LATCH_ADDRESS;`, read_ram) and is now and then a
      // key-on that plays the block, or a rewrite of its first bytes.
      for (pass = 0; pass < 8; pass = pass + 1) begin
        mode2 = ($unsigned($random(rng)) % 2 == 0) ? 2'b00 : 2'b10;
        if (mode2 == 2'b00) begin
          nw = 4 + $unsigned($random(rng)) % 9;
          st = 16'h0100 + 16'($unsigned($random(rng)) % 32'h3E00);
          n  = nw * 4;
          setup(8'h60, {6'd0, mode2}, st, st + 16'(nw - 1), 16'hFFFF);
        end else begin
          st = 16'h0008 + 16'($unsigned($random(rng)) % 32'h1FF0);
          n  = 32;
          setup(8'h60, {6'd0, mode2}, st, st, 16'hFFFF);
        end
        for (j = 0; j < n; j = j + 1) begin pat[j] = $unsigned($random(rng)); p_out(16'h018E, pat[j]); end
        putx(8'h00, 8'h20);
        p_out(16'h018C, 8'h08);
        for (rs = 0; rs < 10; rs = rs + 1) begin
          m = 1 + $unsigned($random(rng)) % (n + 2);
          for (j = 0; j < m; j = j + 1) begin
            p_in(16'h018E, b);
            if (j >= 2 && b !== pat[j-2]) begin
              $display("  [%0d MHz] read-back: block %04x byte %0d read %02x, written %02x", SYS_HZ / 1_000_000,
                       st, j - 2, b, pat[j-2]);
              fail("a 0x108 read-back byte is not the byte written");
            end
          end
          case ($unsigned($random(rng)) % 4)
            0: begin
              putx(8'h00, 8'hB0);
              repeat (SYS_HZ / 1000 / 4) @(negedge clk);
              putx(8'h00, 8'h20);
            end
            1: begin
              k = 1 + $unsigned($random(rng)) % n;
              putx(8'h00, 8'h60);
              p_out(16'h018C, 8'h08);
              for (j = 0; j < k; j = j + 1) begin pat[j] = $unsigned($random(rng)); p_out(16'h018E, pat[j]); end
              putx(8'h00, 8'h20);
            end
            default: putx(8'h00, 8'h20);
          endcase
          p_out(16'h018C, 8'h08);
        end
      end
    end else begin
    for (pass = 0; pass < 4; pass = pass + 1) begin
      // ==== CPU writes and read-backs, both granularities ====
      st = 16'h0040 + pass * 16'h0013;
      rw_block(8'h02, st, st + 16'h0001, 64);
      // 61 bytes over it: the last word is partly written, and its other bytes are read back.
      rw_block(8'h02, st, st + 16'h0001, 61);
      rw_block(8'h00, 16'h0400 + pass * 16'h0031, 16'h040F + pass * 16'h0031, 64);
      // Word 0 and a block below the limit, for the wrap.
      rw_block(8'h00, 16'h0000, 16'h0003, 16);
      rw_block(8'h00, 16'h0010, 16'h0013, 16);
      // ==== playback at the maximum rate, repeat over 64 bytes, key-on straight after setup ====
      setup(8'hB0, 8'hC2, st, st + 16'h0001, 16'hFFFF);
      repeat (SYS_HZ / 1000 * 3) @(negedge clk);                // 3 ms: two passes and more
      // The start rewritten during playback: the next repeat jumps to the 1-bit-unit block.
      putx(8'h01, 8'hC0);
      putx(8'h02, 8'h00); putx(8'h03, 8'h04 + pass[7:0]);
      putx(8'h04, 8'h0F + pass[7:0] * 8'h31); putx(8'h05, 8'h04);
      repeat (SYS_HZ / 1000 * 3) @(negedge clk);
      // ==== key-on/key-off bursts on fresh starts ====
      for (j = 0; j < 6; j = j + 1) begin
        putx(8'h02, 8'h10 * j[7:0]); putx(8'h03, 8'h00);
        putx(8'h00, 8'hB0);
        repeat (SYS_HZ / 1000 / 4) @(negedge clk);
        putx(8'h00, 8'h01);
      end
      // ==== 1-bit mode with a limit wrap to 0: start 0x0010, limit 0x0013, stop 0x0003 + repeat ====
      setup(8'hB0, 8'hC0, 16'h0010, 16'h0003, 16'h0013);
      repeat (SYS_HZ / 1000 * 2) @(negedge clk);
      putx(8'h00, 8'h01);
    end
    // ==== the start rewritten just before a repeat wrap ====
    // A one-word block (1-bit units) with repeat at delta-N FFFFh: each byte is fetched at two
    // advances 18 us apart, the last byte once more, and the next advance wraps to the start,
    // 36 us after the last byte's second fetch. The start moves five words on (a word no entry
    // holds) 32-36.4 us after that fetch, in 0.1 us steps, so some move lands within one fill of
    // the wrap's read of the new start word; the stop follows after the wrap.
    st = 16'h0400;
    setup(8'hB0, 8'hC0, st, st, 16'hFFFF);
    for (k = 0; k < 45; k = k + 1) begin
      do begin
        do next_read; while (rd_last != {st, 2'b11});
        next_read;
      end while (rd_last != {st, 2'b11});
      p_out(16'h018C, 8'h02);
      repeat ($rtoi(SYS_HZ * (32.0 + 0.1 * k) / 1.0e6)) @(negedge clk);
      p_out(16'h018E, st[7:0] + 8'd5);
      do next_read; while (rd_last == {st, 2'b11});
      st = st + 16'd5;
      putx(8'h04, st[7:0]);
    end
    putx(8'h00, 8'h01);
    end
    load = 1'b0;
    repeat (2000) @(negedge clk);
    done = 1;
  end

endmodule

module tb_pc9821_spb_ram_stress;
  localparam integer NU = 8;
  wire [NU-1:0] done;
  integer    e [0:NU-1];
  integer    r [0:NU-1];
  integer    fw [0:NU-1];
  integer    sl [0:NU-1];
  integer    hr [0:NU-1];
  integer    hc [0:NU-1];
  spb_stress_unit #(.SYS_HZ( 25_000_000), .SEED(11)) u25  (done[0], e[0], r[0], fw[0], sl[0], hr[0], hc[0]);
  spb_stress_unit #(.SYS_HZ( 50_000_000), .SEED(23)) u50  (done[1], e[1], r[1], fw[1], sl[1], hr[1], hc[1]);
  spb_stress_unit #(.SYS_HZ( 90_000_000), .SEED(37)) u90  (done[2], e[2], r[2], fw[2], sl[2], hr[2], hc[2]);
  spb_stress_unit #(.SYS_HZ(100_000_000), .SEED(41)) u100 (done[3], e[3], r[3], fw[3], sl[3], hr[3], hc[3]);
  spb_stress_unit #(.SYS_HZ(120_000_000), .SEED(53)) u120 (done[4], e[4], r[4], fw[4], sl[4], hr[4], hc[4]);
  spb_stress_unit #(.SYS_HZ(133_000_000), .SEED(67)) u133 (done[5], e[5], r[5], fw[5], sl[5], hr[5], hc[5]);
  // The adversarial port (ADV), at the slowest clock and the base clock.
  spb_stress_unit #(.SYS_HZ( 25_000_000), .SEED(71), .ADV(1'b1)) a25 (done[6], e[6], r[6], fw[6], sl[6], hr[6], hc[6]);
  spb_stress_unit #(.SYS_HZ( 90_000_000), .SEED(83), .ADV(1'b1)) a90 (done[7], e[7], r[7], fw[7], sl[7], hr[7], hc[7]);

  integer errors = 0, q;
  localparam integer MHZ [0:NU-1] = '{25, 50, 90, 100, 120, 133, 25, 90};
  initial begin
    wait (&done);
    for (q = 0; q < NU; q = q + 1) begin
      $display("  %0d MHz%0s: %0d chip reads, worst fill %0d clk (%0d ns), least slack %0d clk, longest guest read hold %0d clk, longest control-write hold %0d clk, %0d errors",
               MHZ[q], (q >= 6) ? " (adversarial port)" : "", r[q], fw[q], fw[q] * 1000 / MHZ[q], sl[q], hr[q], hc[q], e[q]);
      errors = errors + e[q];
      if (r[q] < 1000) begin
        $display("FAIL: %0d MHz: too few chip reads to judge", MHZ[q]);
        errors = errors + 1;
      end
    end
    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_RAM_STRESS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_RAM_STRESS: FAIL (%0d errors)", errors);
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_SPB_RAM_STRESS: TIMEOUT");
  end
endmodule
