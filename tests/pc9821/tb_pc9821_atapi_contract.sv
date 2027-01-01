`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATAPI_CONTRACT: pc9821_atapi drives sd_lba, sd_blk_cnt, sd_rd, cdda_wr and cdda_data from internal initialized registers rather than ANSI output-port initializers (Quartus 17.0 Lite ignores output-port initializers), so on cycle 0 before reset release all five outputs are 0 (never X) with LOG_EN=0 and LOG_EN=1 (at both 50 MHz and the minimum legal SYS_CLOCK_HZ=1000 where MS_DIV=1), remain idle across reset and post-reset quiescence, execute the public block-read mount handshake cleanly, and emit the LOG_EN=1 alive record; and compiling with -DEXPECT_BAD_LOG_CLK (LOG_EN=1, SYS_CLOCK_HZ=500) fails elaboration via the SYS_CLOCK_HZ < 1000 guard.

module tb_pc9821_atapi_contract;
  reg clk = 1'b0;
  always #10 clk = ~clk;
  reg rst_n = 1'b0;
  integer errors = 0;

  reg         io_rd = 1'b0;
  reg         io_wr = 1'b0;
  reg  [15:0] io_addr = 16'h0000;
  reg  [ 7:0] io_din = 8'h00;
  reg         img_mounted = 1'b0;
  reg  [63:0] img_size = 64'd0;
  reg         sd_ack = 1'b0;
  reg         sd_buff_wr = 1'b0;
  reg  [12:0] sd_buff_addr = 13'd0;
  reg  [15:0] sd_buff_dout = 16'h0000;

  wire [ 7:0] dut_dout;
  wire        dut_own, dut_irq, dut_xfer, dut_cdda_flush;
  wire [31:0] dut_sd_lba;
  wire [ 5:0] dut_sd_blk_cnt;
  wire        dut_sd_rd;
  wire        dut_cdda_wr;
  wire [31:0] dut_cdda_data;
  wire [ 7:0] dut_log_byte;
  wire        dut_log_we;

  wire [ 7:0] log_dout;
  wire        log_own, log_irq, log_xfer, log_cdda_flush;
  wire [31:0] log_sd_lba;
  wire [ 5:0] log_sd_blk_cnt;
  wire        log_sd_rd;
  wire        log_cdda_wr;
  wire [31:0] log_cdda_data;
  wire [ 7:0] log_byte;
  wire        log_we;

  wire [ 7:0] min_dout;
  wire        min_own, min_irq, min_xfer, min_cdda_flush;
  wire [31:0] min_sd_lba;
  wire [ 5:0] min_sd_blk_cnt;
  wire        min_sd_rd;
  wire        min_cdda_wr;
  wire [31:0] min_cdda_data;
  wire [ 7:0] min_log_byte;
  wire        min_log_we;

  // ==== DUT ====
  pc9821_atapi #(.SYS_CLOCK_HZ(50_000_000), .AUDIO_EN(1'b1), .LOG_EN(1'b0)) dut (
      .clk(clk), .rst_n(rst_n),
      .io_rd(io_rd), .io_wr(io_wr),
      .tf_sel(1'b0), .tf_reg(4'd0), .ctl_sel(1'b0), .ctl_addr(1'b0),
      .bank1_in(1'b0), .bank_b2_in(1'b0),
      .io_din(io_din), .io_dout(dut_dout),
      .io_own(dut_own), .irq(dut_irq), .xfer(dut_xfer),
      .img_mounted(img_mounted), .img_size(img_size),
      .sd_lba(dut_sd_lba), .sd_blk_cnt(dut_sd_blk_cnt), .sd_rd(dut_sd_rd), .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
      .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0),
      .cdda_flush(dut_cdda_flush), .cdda_wr(dut_cdda_wr), .cdda_data(dut_cdda_data),
      .log_byte(dut_log_byte), .log_we(dut_log_we), .log_accept(1'b1)
  );

  pc9821_atapi #(.SYS_CLOCK_HZ(50_000_000), .AUDIO_EN(1'b1), .LOG_EN(1'b1)) dut_log (
      .clk(clk), .rst_n(rst_n),
      .io_rd(1'b0), .io_wr(1'b0),
      .tf_sel(1'b0), .tf_reg(4'd0), .ctl_sel(1'b0), .ctl_addr(1'b0),
      .bank1_in(1'b0), .bank_b2_in(1'b0),
      .io_din(8'h00), .io_dout(log_dout),
      .io_own(log_own), .irq(log_irq), .xfer(log_xfer),
      .img_mounted(1'b0), .img_size(64'd0),
      .sd_lba(log_sd_lba), .sd_blk_cnt(log_sd_blk_cnt), .sd_rd(log_sd_rd), .sd_ack(1'b0),
      .sd_buff_wr(1'b0), .sd_buff_addr(13'd0), .sd_buff_dout(16'h0000),
      .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0),
      .cdda_flush(log_cdda_flush), .cdda_wr(log_cdda_wr), .cdda_data(log_cdda_data),
      .log_byte(log_byte), .log_we(log_we), .log_accept(1'b1)
  );

  pc9821_atapi #(.SYS_CLOCK_HZ(1000), .AUDIO_EN(1'b0), .LOG_EN(1'b1)) /* time-scaled instance */ dut_log_min (
      .clk(clk), .rst_n(rst_n),
      .io_rd(1'b0), .io_wr(1'b0),
      .tf_sel(1'b0), .tf_reg(4'd0), .ctl_sel(1'b0), .ctl_addr(1'b0),
      .bank1_in(1'b0), .bank_b2_in(1'b0),
      .io_din(8'h00), .io_dout(min_dout),
      .io_own(min_own), .irq(min_irq), .xfer(min_xfer),
      .img_mounted(1'b0), .img_size(64'd0),
      .sd_lba(min_sd_lba), .sd_blk_cnt(min_sd_blk_cnt), .sd_rd(min_sd_rd), .sd_ack(1'b0),
      .sd_buff_wr(1'b0), .sd_buff_addr(13'd0), .sd_buff_dout(16'h0000),
      .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0),
      .cdda_flush(min_cdda_flush), .cdda_wr(min_cdda_wr), .cdda_data(min_cdda_data),
      .log_byte(min_log_byte), .log_we(min_log_we), .log_accept(1'b1)
  );

`ifdef EXPECT_BAD_LOG_CLK
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_atapi #(.SYS_CLOCK_HZ(500), .AUDIO_EN(1'b0), .LOG_EN(1'b1)) /* time-scaled instance */ bad_log (
      .clk(clk), .rst_n(rst_n),
      .io_rd(1'b0), .io_wr(1'b0),
      .tf_sel(1'b0), .tf_reg(4'd0), .ctl_sel(1'b0), .ctl_addr(1'b0),
      .bank1_in(1'b0), .bank_b2_in(1'b0),
      .io_din(8'h00), .io_dout(),
      .io_own(), .irq(), .xfer(),
      .img_mounted(1'b0), .img_size(64'd0),
      .sd_lba(), .sd_blk_cnt(), .sd_rd(), .sd_ack(1'b0),
      .sd_buff_wr(1'b0), .sd_buff_addr(13'd0), .sd_buff_dout(16'h0000),
      .cdda_req(1'b0), .cdda_req4(1'b0), .cdda_played(1'b0),
      .cdda_flush(), .cdda_wr(), .cdda_data(),
      .log_byte(), .log_we(), .log_accept(1'b1)
  );
  /* verilator lint_on PINCONNECTEMPTY */
`endif

  // Watchdog
  initial begin
    #(10_000_000);
    $fatal(1, "TB_PC9821_ATAPI_CONTRACT: timeout");
  end

  // ==== CHECKS ====
  task automatic fail(input string msg);
    begin
      errors = errors + 1;
      $display("FAIL: %s", msg);
    end
  endtask

  task automatic check_powerup_zero(
      input string tag,
      input [31:0] lba,
      input [ 5:0] blk_cnt,
      input        rd,
      input        cwr,
      input [31:0] cdata
  );
    begin
      if (lba !== 32'd0)
        fail($sformatf("%s: sd_lba=%h want 00000000", tag, lba));
      if (blk_cnt !== 6'd0)
        fail($sformatf("%s: sd_blk_cnt=%h want 00", tag, blk_cnt));
      if (rd !== 1'b0)
        fail($sformatf("%s: sd_rd=%b want 0", tag, rd));
      if (cwr !== 1'b0)
        fail($sformatf("%s: cdda_wr=%b want 0", tag, cwr));
      if (cdata !== 32'd0)
        fail($sformatf("%s: cdda_data=%h want 00000000", tag, cdata));
    end
  endtask

  integer log_bytes_seen = 0;
  reg [7:0] log_cap [0:7];
  integer min_bytes_seen = 0;
  reg [7:0] min_cap [0:7];

  always @(posedge clk) begin
    if (log_we && log_bytes_seen < 8) begin
      log_cap[log_bytes_seen] <= log_byte;
      log_bytes_seen <= log_bytes_seen + 1;
    end
    if (min_log_we && min_bytes_seen < 8) begin
      min_cap[min_bytes_seen] <= min_log_byte;
      min_bytes_seen <= min_bytes_seen + 1;
    end
  end

  // ==== STIMULUS ====
  integer cyc;
  bit saw_hdr_rd;
  bit saw_rd_drop;
  bit saw_cdda_wr_during_iso;

  initial begin
    // (1) Cycle 0, before any clock edge and before rst_n release:
    //     all five power-up-initialized outputs must be definite 0 (never X).
    #1;
    check_powerup_zero("cycle0 dut(LOG_EN=0)", dut_sd_lba, dut_sd_blk_cnt, dut_sd_rd, dut_cdda_wr, dut_cdda_data);
    check_powerup_zero("cycle0 dut_log(LOG_EN=1,50MHz)", log_sd_lba, log_sd_blk_cnt, log_sd_rd, log_cdda_wr, log_cdda_data);
    check_powerup_zero("cycle0 dut_log_min(LOG_EN=1,1kHz)", min_sd_lba, min_sd_blk_cnt, min_sd_rd, min_cdda_wr, min_cdda_data);
    if (dut_log_we !== 1'b0 || dut_log_byte !== 8'h00)
      fail($sformatf("cycle0 dut(LOG_EN=0): log_we=%b log_byte=%h want 0/00", dut_log_we, dut_log_byte));

    // Hold rst_n low across several clock edges; outputs stay strictly 0.
    for (cyc = 0; cyc < 5; cyc = cyc + 1) begin
      @(posedge clk);
      #1;
      check_powerup_zero("in-reset dut", dut_sd_lba, dut_sd_blk_cnt, dut_sd_rd, dut_cdda_wr, dut_cdda_data);
      check_powerup_zero("in-reset dut_log", log_sd_lba, log_sd_blk_cnt, log_sd_rd, log_cdda_wr, log_cdda_data);
      check_powerup_zero("in-reset dut_log_min", min_sd_lba, min_sd_blk_cnt, min_sd_rd, min_cdda_wr, min_cdda_data);
    end

    // (2) Release reset and verify quiescent idle outputs and LOG_EN alive packet.
    @(negedge clk);
    rst_n = 1'b1;
    for (cyc = 0; cyc < 40; cyc = cyc + 1) begin
      @(posedge clk);
      #1;
      check_powerup_zero("post-reset idle dut", dut_sd_lba, dut_sd_blk_cnt, dut_sd_rd, dut_cdda_wr, dut_cdda_data);
      check_powerup_zero("post-reset idle dut_log", log_sd_lba, log_sd_blk_cnt, log_sd_rd, log_cdda_wr, log_cdda_data);
      check_powerup_zero("post-reset idle dut_log_min", min_sd_lba, min_sd_blk_cnt, min_sd_rd, min_cdda_wr, min_cdda_data);
    end

    // LOG_EN=1 instances emit the 5-byte alive record: A5 0A <t_hi> <t_lo> 5A.
    if (log_bytes_seen < 5)
      fail($sformatf("dut_log: expected >=5 alive log bytes, got %0d", log_bytes_seen));
    else if (log_cap[0] !== 8'hA5 || log_cap[1] !== 8'h0A || log_cap[4] !== 8'h5A)
      fail($sformatf("dut_log: bad alive record %02h %02h %02h %02h %02h",
                     log_cap[0], log_cap[1], log_cap[2], log_cap[3], log_cap[4]));

    if (min_bytes_seen < 5)
      fail($sformatf("dut_log_min: expected >=5 alive log bytes, got %0d", min_bytes_seen));
    else if (min_cap[0] !== 8'hA5 || min_cap[1] !== 8'h0A || min_cap[4] !== 8'h5A)
      fail($sformatf("dut_log_min: bad alive record %02h %02h %02h %02h %02h",
                     min_cap[0], min_cap[1], min_cap[2], min_cap[3], min_cap[4]));

    // (3) Public-port block handshake on ISO mount: sd_rd rises with sd_lba=0, sd_blk_cnt=3,
    //     clears once sd_ack is asserted, and cdda_wr stays 0 throughout.
    @(negedge clk);
    img_size = 64'd20 * 64'd2048;
    img_mounted = 1'b1;
    repeat (2) @(negedge clk);
    img_mounted = 1'b0;

    saw_hdr_rd = 0;
    saw_rd_drop = 0;
    saw_cdda_wr_during_iso = 0;
    for (cyc = 0; cyc < 40 && !saw_hdr_rd; cyc = cyc + 1) begin
      @(posedge clk);
      #1;
      if (dut_cdda_wr !== 1'b0) saw_cdda_wr_during_iso = 1;
      if (dut_sd_rd === 1'b1) begin
        saw_hdr_rd = 1;
        if (dut_sd_lba !== 32'd0 || dut_sd_blk_cnt !== 6'd3)
          fail($sformatf("header mount sd_rd: lba=%h blk_cnt=%h want 0/3", dut_sd_lba, dut_sd_blk_cnt));
      end
    end
    if (!saw_hdr_rd)
      fail("dut: sd_rd never asserted after ISO mount");

    // Acknowledge the header transfer and stream 1024 zero words.
    @(negedge clk);
    sd_ack = 1'b1;
    for (cyc = 0; cyc < 10; cyc = cyc + 1) begin
      @(posedge clk);
      #1;
      if (dut_cdda_wr !== 1'b0) saw_cdda_wr_during_iso = 1;
      if (dut_sd_rd === 1'b0) saw_rd_drop = 1;
    end
    if (!saw_rd_drop)
      fail("dut: sd_rd did not deassert after sd_ack");

    for (cyc = 0; cyc < 1024; cyc = cyc + 1) begin
      @(negedge clk);
      sd_buff_addr = cyc[12:0];
      sd_buff_dout = 16'h0000;
      sd_buff_wr = 1'b1;
      @(negedge clk);
      sd_buff_wr = 1'b0;
      if (dut_cdda_wr !== 1'b0) saw_cdda_wr_during_iso = 1;
    end
    repeat (2) @(negedge clk);
    sd_ack = 1'b0;
    repeat (4) @(negedge clk);
    if (saw_cdda_wr_during_iso)
      fail("dut: spurious cdda_wr asserted during ISO header mount");
    if (dut_sd_rd !== 1'b0)
      fail("dut: sd_rd remained high after header transfer completed");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATAPI_CONTRACT: PASS");
    end else begin
      $display("TB_PC9821_ATAPI_CONTRACT: FAIL (%0d error(s))", errors);
      $fatal(1, "TB_PC9821_ATAPI_CONTRACT: FAIL (%0d error(s))", errors);
    end
    $finish;
  end
endmodule
