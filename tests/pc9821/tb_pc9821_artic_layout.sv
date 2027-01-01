// tb_pc9821_artic_layout - the ARTIC timestamp counter's byte layout.

module tb_pc9821_artic_layout;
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
  wire ide_rom_enable, bios_ram_gate;
  wire [7:0] win0_sel;
  wire sys16m_en;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  reg        cal_cdat = 0;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;

// ==== WHAT THIS PROVES ====
// The ARTIC timestamp ports 0x5C..0x5F are ONE 24-bit counter at 307200 Hz in which 0x5E MIRRORS 0x5D - both return cnt[15:8], as NP2kai artic_bind attaches 0x5D and 0x5E to the same handler - and 0x5F is cnt[23:16], so the value reconstructed from 0x5C/0x5D/0x5F advances by the elapsed ticks while 0x5E equals 0x5D or is one ahead, and the real-machine captures prove the mirror: six of fourteen read 0x5E EQUAL to 0x5D and seven read +1, an agreement adjacent independent bytes cannot produce.
//
// The port map is NP2kai's, verbatim: io/artic.c attaches 0x5D AND 0x5E to the same
// cnt[15:8] handler (artic_i5d) and 0x5F to cnt[23:16] (artic_i5f), so `in ax,0x5E` is
// cnt[23:8]. The real machine agrees: of the fourteen 0x5C..0x5F snapshots in the Xe10
// captures, six read 0x5E EQUAL to 0x5D and seven read 0x5D + 1, which independent bytes would not show.
  integer errors = 0;
  integer elapsed = 0;

// ==== DUT ====
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),
    .clk(clk), .reset(reset), .triple_fault_reset(triple_fault_reset),
    .cpu_addr(cpu_addr), .cpu_din(cpu_din), .cpu_be(cpu_be),
    .cpu_valid(cpu_valid), .cpu_write(cpu_write),
    .cpu_dout(cpu_dout), .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
    .debug_status(debug_status), .cal_cdat(cal_cdat),
    .device_io_wr(device_io_wr), .device_io_rd(device_io_rd),
    .device_io_addr(device_io_addr), .device_io_din(device_io_din),
    .device_io_dout(device_io_dout), .device_rd_wait(device_rd_wait),
    .top_bank(top_bank), .sound_extend(sound_extend),
    .win0_sel(win0_sel), .ide_rom_enable(ide_rom_enable),
    .sys16m_en(sys16m_en),
    .bios_ram_gate(bios_ram_gate), .a20_enable(a20_enable),
    .cpu_reset_req(cpu_reset_req),
    .unmapped_writes(unmapped_writes), .unmapped_reads(unmapped_reads),
    .last_unmapped_port(last_unmapped_port),
    .post_code(post_code), .post_write(post_write),
    .egc_gate(egc_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
    .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
    .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
    .dbg_gate(dbg_gate), .dbg_itf_stage(dbg_itf_stage),
    .dbg_artic_hi(dbg_artic_hi),
    .cache_flush_req(cache_flush_req), .cache_flush_busy(cache_flush_busy), .cache_flush_done(cache_flush_done)
  );

  task automatic read_byte;
    reg [1:0] lane;
    begin
      lane = probe_port[1:0];
      @(negedge clk);
      cpu_addr  = {16'd0, probe_port[15:2], 2'b00};
      cpu_be    = 4'b0001 << lane;
      cpu_write = 1'b0;
      cpu_valid = 1'b1;
      elapsed   = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        elapsed = elapsed + 1;
        if (elapsed > 50000) begin
          $display("FAIL port %04x never became ready", probe_port);
          errors = errors + 1;
          rd_byte = 8'h00;
          disable read_byte;
        end
      end
      rd_lane = lane;
      rd_byte = cpu_dout[{rd_lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'b0;
      @(negedge clk);
    end
  endtask

// ==== CHECKS ====
  reg [7:0] b5c, b5d, b5e, b5f;
  reg [15:0] probe_port;
  reg [7:0]  rd_byte;
  reg [1:0]  rd_lane;
  reg [31:0] v1, v2, delta, expect_ticks;
  integer wait_cycles, i;
  localparam real CYCLES_PER_TICK = 162.76041666666666;

  task automatic read_counter(output [31:0] v);
    reg [7:0] a, b, d;
    begin
      probe_port = 16'h005C; read_byte; a = rd_byte;
      probe_port = 16'h005D; read_byte; b = rd_byte;
      probe_port = 16'h005F; read_byte; d = rd_byte;
      v = {d, b, a};
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    probe_port = 16'h005C; read_byte; b5c = rd_byte;
    probe_port = 16'h005D; read_byte; b5d = rd_byte;
    probe_port = 16'h005E; read_byte; b5e = rd_byte;
    probe_port = 16'h005F; read_byte; b5f = rd_byte;
    if (b5c == 8'hFF || b5d == 8'hFF || b5e == 8'hFF || b5f == 8'hFF) begin
      $display("FAIL 0x5C..0x5F read 0xFF: the ARTIC counter is not decoded (%02x %02x %02x %02x)",
               b5c, b5d, b5e, b5f);
      errors = errors + 1;
    end

    // Advance so cnt[15:8] is non-zero (~0x02) and distinct from cnt[23:16] without poking internals.
    repeat (100_000) @(posedge clk);

    for (i = 0; i < 4; i = i + 1) begin
      probe_port = 16'h005D; read_byte; b5d = rd_byte;
      probe_port = 16'h005E; read_byte; b5e = rd_byte;
      if (b5d == 8'h00 || (((b5e - b5d) & 8'hFF) > 3)) begin
        $display("FAIL 0x5E read 0x%02X while 0x5D read 0x%02X: 0x5E does not mirror 0x5D", b5e, b5d);
        errors = errors + 1;
      end
    end

    read_counter(v1);
    wait_cycles = 90000;
    for (i = 0; i < wait_cycles; i = i + 1) @(posedge clk);
    read_counter(v2);

    expect_ticks = (wait_cycles + 400) / CYCLES_PER_TICK;
    delta = v2 - v1;
    $display("  artic: v1=%08x v2=%08x delta=%0d expected=%0d (+-2)",
             v1, v2, delta, expect_ticks);
    if (delta > expect_ticks + 2 || delta + 2 < expect_ticks) begin
      $display("FAIL the reconstructed 24-bit counter advanced %0d over ~%0d ticks",
               delta, expect_ticks);
      $display("     0x5C/0x5D/0x5F are not three adjacent bytes of one counter.");
      errors = errors + 1;
    end

    // Writes to 0x5C..0x5F must not freeze the ARTIC counter: spin until cnt[7:0] == 0xFF, then
    // issue back-to-back 32-bit writes to 0x5C..0x5F and confirm dbg_artic_hi advances while writing.
    begin : wr_no_freeze
      reg [15:0] hi_before;
      reg        advanced_during_wr;
      integer    w_iter;
      probe_port = 16'h005C; read_byte;
      w_iter = 0;
      while (rd_byte != 8'hFF && w_iter < 6000) begin
        read_byte;
        w_iter = w_iter + 1;
      end
      hi_before = dbg_artic_hi;
      advanced_during_wr = 1'b0;
      for (w_iter = 0; w_iter < 20; w_iter = w_iter + 1) begin
        @(negedge clk);
        cpu_addr  = 32'h0000_005C;
        cpu_din   = 32'h1234_5678;
        cpu_be    = 4'b1111;
        cpu_write = 1'b1;
        cpu_valid = 1'b1;
        elapsed   = 0;
        while (!cpu_ready) begin
          @(posedge clk);
          if (dbg_artic_hi != hi_before) advanced_during_wr = 1'b1;
          @(negedge clk);
          elapsed = elapsed + 1;
          if (elapsed > 50000) begin
            $display("FAIL write to 0x5C..0x5F timed out");
            errors = errors + 1;
            break;
          end
        end
        @(negedge clk);
        cpu_valid = 1'b0;
        cpu_write = 1'b0;
        cpu_be    = 4'b0000;
        @(negedge clk);
      end
      if (!advanced_during_wr && dbg_artic_hi == hi_before) begin
        $display("FAIL writes to 0x5C..0x5F froze dbg_artic_hi at 0x%04x", hi_before);
        errors = errors + 1;
      end
    end

// ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ARTIC_LAYOUT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ARTIC_LAYOUT: FAIL (%0d errors)", errors);
  end

  initial begin
    #10_000_000;
    $fatal(1, "TB_PC9821_ARTIC_LAYOUT: TIMEOUT");
  end

endmodule
