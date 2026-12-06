`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_IO_RESET_ACK: a reset that lands while hps_io is still acknowledging a block transfer does not hand that transfer's acknowledge to the next request: the request issued right after the reset keeps sd_rd raised through the old transfer's remaining words and the fall of its acknowledge, takes none of those words, and completes without error once hps_io answers it, with the requested sector's words (hps_io's handshake: a request is acknowledged by its own sd_ack rise, sys/hps_io.sv) - FAIL-FIRST, the request read the old transfer's still-high acknowledge as its own, dropped sd_rd and completed with an error and the abandoned sector's tail.

module tb_pc9821_block_io_reset_ack;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;
  reg img_mounted = 0, img_readonly = 0;
  reg [63:0] img_size = 0;
  wire mounted, readonly;
  wire [31:0] capacity;
  reg req_read = 0;
  reg req_write = 0;
  reg [31:0] req_lba = 0;
  wire req_done, req_error, buf_we, busy;
  wire [7:0] buf_addr;
  wire [15:0] buf_data;
  wire [7:0] buf_rd_addr;
  reg [15:0] buf_rd_data = 0;
  wire [31:0] sd_lba;
  wire sd_rd, sd_wr;
  wire [15:0] sd_buff_din;
  reg sd_ack = 0, sd_buff_wr = 0;
  reg [12:0] sd_buff_addr = 0;
  reg [15:0] sd_buff_dout = 0;
  wire [31:0] dbg_hps_cycles;
  integer errors = 0;
  integer hps_cycles_start = 0;
  integer word_index;
  integer foreign_we = 0;

  // ==== DUT ====
  pc9821_block_io dut (
      .clk(clk),
      .rst_n(rst_n),
      .img_mounted(img_mounted),
      .img_readonly(img_readonly),
      .img_size(img_size),
      .mounted(mounted),
      .readonly(readonly),
      .capacity(capacity),
      .req_read(req_read),
      .req_write(req_write),
      .req_lba(req_lba),
      .req_window(1'b0),
      .win_flush(img_mounted),
      .req_done(req_done),
      .req_error(req_error),
      .buf_we(buf_we),
      .buf_addr(buf_addr),
      .buf_data(buf_data),
      .buf_rd_addr(buf_rd_addr),
      .buf_rd_data(buf_rd_data),
      .sd_lba(sd_lba),
      .sd_rd(sd_rd),
      .sd_wr(sd_wr),
      .sd_ack(sd_ack),
      .sd_buff_wr(sd_buff_wr),
      .sd_buff_addr(sd_buff_addr),
      .sd_buff_dout(sd_buff_dout),
      .dbg_hps_cycles(dbg_hps_cycles),
      .sd_buff_din(sd_buff_din),
      .busy(busy)
  );
  // ==== STIMULUS ====
  integer done_count = 0, done_err_count = 0;
  reg [15:0] cap [0:255];
  integer got_we = 0;
  always @(posedge clk) begin
    if (req_done) begin
      done_count <= done_count + 1;
      if (req_error) done_err_count <= done_err_count + 1;
    end
    if (buf_we) begin cap[buf_addr] <= buf_data; got_we <= got_we + 1; end
  end
  function automatic [15:0] hword(input [31:0] lba, input integer w);
    hword = {lba[7:0], 8'(w)};
  endfunction

  task fail(input [8*90-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // One sector of `lba` from word `w0`, with sd_ack already high.
  task automatic stream(input [31:0] lba, input integer w0, input integer w1);
    integer w;
    begin
      for (w = w0; w < w1; w = w + 1) begin
        sd_buff_wr = 1;
        sd_buff_addr = 13'(w);
        sd_buff_dout = hword(lba, w);
        @(negedge clk);
        sd_buff_wr = 0;
        @(negedge clk);
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin : run
    integer w, guard;
    reg [31:0] old_lba;
    repeat (4) @(negedge clk);
    rst_n = 1;
    @(negedge clk); img_size = 64'd1048576; img_mounted = 1;
    @(negedge clk); img_mounted = 0;
    repeat (4) @(negedge clk);

    // The first request (LBA 5) is acknowledged and half streamed.
    req_lba = 32'd5; req_read = 1;
    @(negedge clk); req_read = 0;
    guard = 0;
    while (!sd_rd && guard < 100) begin @(negedge clk); guard = guard + 1; end
    if (!sd_rd) fail("the first request never reached hps_io");
    old_lba = sd_lba;
    repeat (3) @(negedge clk);
    sd_ack = 1;
    stream(old_lba, 0, 100);

    // A reset lands mid-transfer; the next request (LBA 9) is issued at once.
    rst_n = 0;
    repeat (3) @(negedge clk);
    rst_n = 1;
    @(negedge clk);
    done_count = 0; done_err_count = 0; got_we = 0;
    req_lba = 32'd9; req_read = 1;
    @(negedge clk); req_read = 0;
    for (w = 0; w < 256; w = w + 1) cap[w] = 16'hDEAD;

    // hps_io finishes the abandoned transfer, then drops its acknowledge.
    stream(old_lba, 100, 256);
    sd_ack = 0;
    repeat (6) @(negedge clk);
    if (done_count != 0) fail("the new request completed on the abandoned transfer's acknowledge");
    if (got_we != 0) fail("the abandoned transfer's words were written for the new request");
    if (!sd_rd) fail("sd_rd fell before hps_io acknowledged the new request");

    // hps_io answers the request still raised.
    if (sd_rd) begin
      if (sd_lba != 32'd9) fail("sd_lba is not the new request's LBA");
      sd_ack = 1;
      stream(sd_lba, 0, 256);
      sd_ack = 0;
    end
    guard = 0;
    while (done_count == 0 && guard < 100) begin @(negedge clk); guard = guard + 1; end
    $display("after the reset: done=%0d errors=%0d words=%0d cap[0]=%04x cap[255]=%04x",
             done_count, done_err_count, got_we, cap[0], cap[255]);
    if (done_count != 1) fail("the new request did not complete exactly once");
    if (done_err_count != 0) fail("the new request completed with an error");
    for (w = 0; w < 256; w = w + 1)
      if (cap[w] !== hword(32'd9, w)) begin
        fail("the buffer does not hold the requested sector");
        w = 256;
      end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_BLOCK_IO_RESET_ACK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_BLOCK_IO_RESET_ACK: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_BLOCK_IO_RESET_ACK: timeout");
  end

endmodule
