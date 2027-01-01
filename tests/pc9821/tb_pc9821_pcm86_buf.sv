// ==== WHAT THIS PROVES ====
// The SDRAM-backed sample buffer is byte-addressed and lossless: a byte written reads back from that same address, whatever byte lane of the 32-bit SDRAM word it occupies, with every address bit 2-14 and the top address 0x7FFF each selecting its own byte; every SDRAM request lands inside the 32 KiB window at a non-zero 32 KiB-aligned buf_base; and back-to-back writes are queued rather than dropped - a write offered on every clk and held off by wr_wait (which the burst must meet) loses none of 24 bytes - so a 0xA46C stream from the guest survives the move out of block RAM.
// ==== DUT ====

`timescale 1ns/1ps

module tb_pc9821_pcm86_buf;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  localparam [31:0] BUF_BASE = 32'h0254_8000;

  wire        wr_wait;
  reg         wr_en   = 0;
  reg  [14:0] wr_addr = 0;
  reg   [7:0] wr_data = 0;

  reg         rd_req   = 0;
  reg         rd_flush = 0;
  reg  [14:0] rd_addr  = 0;
  wire  [7:0] rd_data;
  wire        rd_valid;
  wire        rd_busy;

  wire        mem_valid, mem_ready, mem_write, mem_resp_valid;
  wire [14:0] mem_addr;
  wire  [7:0] mem_wdata, mem_rdata;

  wire        sdram_valid, sdram_ready, sdram_write, sdram_resp_valid;
  wire [26:0] sdram_addr;
  wire [31:0] sdram_din, sdram_dout;
  wire  [3:0] sdram_be;

  pc9821_pcm86_buf dut (
    .clk(clk), .reset(reset), .soft_reset(1'b0),
    .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data), .wr_wait(wr_wait),
    .rd_req(rd_req), .rd_flush(rd_flush), .rd_addr(rd_addr), .rd_data(rd_data), .rd_valid(rd_valid),
    .rd_busy(rd_busy),
    .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
    .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
    .mem_resp_valid(mem_resp_valid)
  );

  mem_byte_port #(.AW(15)) u_port (
    .clk(clk), .reset(reset), .base_addr(BUF_BASE[26:0]),
    .req_valid(mem_valid), .req_ready(mem_ready), .req_write(mem_write),
    .req_addr(mem_addr), .req_wdata(mem_wdata),
    .resp_rdata(mem_rdata), .resp_valid(mem_resp_valid),
    .sdram_valid(sdram_valid), .sdram_ready(sdram_ready), .sdram_write(sdram_write),
    .sdram_addr(sdram_addr), .sdram_din(sdram_din), .sdram_dout(sdram_dout),
    .sdram_resp_valid(sdram_resp_valid), .sdram_be(sdram_be)
  );

  pcm86_sdram_model #(.BASE_HI(BUF_BASE[31:15])) u_sdram (
    .clk(clk), .reset(reset),
    .valid(sdram_valid), .ready(sdram_ready), .write(sdram_write),
    .addr({5'd0, sdram_addr}), .din(sdram_din), .dout(sdram_dout),
    .resp_valid(sdram_resp_valid), .be(sdram_be)
  );

  integer errors = 0;
  integer cyc    = 0;
  always @(posedge clk) cyc = cyc + 1;

  task automatic fail(input [8*110-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic wr(input [14:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      while (wr_wait) @(negedge clk);
      wr_addr = addr; wr_data = data; wr_en = 1'b1;
      @(posedge clk);
      #1 wr_en = 1'b0;
      @(negedge clk);
    end
  endtask

  task automatic rd(input [14:0] addr, output [7:0] data);
    integer guard;
    begin
      @(negedge clk);
      rd_addr = addr; rd_req = 1'b1;
      @(posedge clk);
      #1 rd_req = 1'b0;
      guard = 0;
      data = 8'h00;
      while (!rd_valid && guard < 100) begin
        @(posedge clk);
        #1;
        guard = guard + 1;
      end
      if (!rd_valid)
        fail("rd_valid never arrived");
      else
        data = rd_data;
      @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] got;
  integer   i;

  initial begin
    repeat (4) @(negedge clk);
    reset = 1'b0;
    repeat (4) @(negedge clk);

    for (i = 0; i < 4; i = i + 1) begin
      wr(i[14:0], 8'hA0 + i[7:0]);
    end
    for (i = 0; i < 4; i = i + 1) begin
      rd(i[14:0], got);
      if (got !== (8'hA0 + i[7:0]))
        begin $display("FAIL: lane %0d: wrote %02x, read %02x", i, 8'hA0 + i[7:0], got); errors = errors + 1; end
    end

    wr(15'd6, 8'h11);
    wr(15'd7, 8'h5A);
    wr(15'd8, 8'h22);
    rd(15'd6, got); if (got !== 8'h11) begin $display("FAIL: addr 6: wanted 0x11, got %02x", got); errors = errors + 1; end
    rd(15'd7, got); if (got !== 8'h5A) begin $display("FAIL: addr 7: wanted 0x5A, got %02x", got); errors = errors + 1; end
    rd(15'd8, got); if (got !== 8'h22) begin $display("FAIL: addr 8: wanted 0x22, got %02x", got); errors = errors + 1; end

    for (i = 0; i < 8; i = i + 1) begin
      @(negedge clk);
      wr_addr = 15'(16 + i); wr_data = 8'h30 + i[7:0]; wr_en = 1'b1;
      @(posedge clk);
      #1 wr_en = 1'b0;
      repeat (5) @(posedge clk);
    end
    repeat (200) @(posedge clk);
    for (i = 0; i < 8; i = i + 1) begin
      rd(15'(16 + i), got);
      if (got !== (8'h30 + i[7:0]))
        begin $display("FAIL: burst %0d: wrote %02x, read %02x", i, 8'h30 + i[7:0], got); errors = errors + 1; end
    end

    wr(15'd200, 8'hDE);
    @(negedge clk);
    rd_addr = 15'd201; rd_req = 1'b1;
    @(posedge clk);
    #1 rd_req = 1'b0;
    while (!rd_valid) @(posedge clk);
    if (rd_data !== 8'h00)
      begin $display("FAIL: a read of an unwritten address returned %02x, not 0x00", rd_data); errors = errors + 1; end
    wr(15'd201, 8'hAD);
    rd(15'd201, got);
    if (got !== 8'hAD) begin $display("FAIL: addr 201: wanted 0xAD, got %02x", got); errors = errors + 1; end
    rd(15'd200, got);
    if (got !== 8'hDE) begin $display("FAIL: addr 200: wanted 0xDE, got %02x", got); errors = errors + 1; end

    for (i = 2; i < 15; i = i + 1) wr(15'(1 << i), 8'h40 + i[7:0]);
    wr(15'h7FFF, 8'hE7);
    for (i = 2; i < 15; i = i + 1) begin
      rd(15'(1 << i), got);
      if (got !== (8'h40 + i[7:0]))
        begin $display("FAIL: addr %04x: wrote %02x, read %02x", 1 << i, 8'h40 + i[7:0], got); errors = errors + 1; end
    end
    rd(15'h7FFF, got);
    if (got !== 8'hE7) begin $display("FAIL: addr 7FFF: wanted 0xE7, got %02x", got); errors = errors + 1; end
    rd(15'd0, got);
    if (got !== 8'hA0) begin $display("FAIL: addr 0000 after the address-bit walk: wanted 0xA0, got %02x", got); errors = errors + 1; end

    begin : burst1
      integer n_ok, waits;
      n_ok = 0; waits = 0;
      @(negedge clk);
      while (n_ok < 24) begin
        if (wr_wait) begin
          wr_en = 1'b0; waits = waits + 1;
        end else begin
          wr_addr = 15'h1000 + 15'(n_ok); wr_data = 8'h80 + n_ok[7:0]; wr_en = 1'b1;
          n_ok = n_ok + 1;
        end
        @(posedge clk);
        #1;
        @(negedge clk);
        wr_en = 1'b0;
      end
      wr_en = 1'b0;
      if (waits == 0) fail("CHK-6: a one-clk burst never met wr_wait: the FIFO-full case was not reached");
      repeat (300) @(posedge clk);
      for (i = 0; i < 24; i = i + 1) begin
        rd(15'h1000 + 15'(i), got);
        if (got !== (8'h80 + i[7:0]))
          begin $display("FAIL: one-clk burst %0d: wrote %02x, read %02x", i, 8'h80 + i[7:0], got); errors = errors + 1; end
      end
    end

    // CHK-7: rd_flush drops both an in-flight read and a queued read without
    // poisoning a following read.
    begin : flush_chk
      integer saw_valid, k;
      wr(15'h0200, 8'h5C);
      wr(15'h0201, 8'h93);
      repeat (20) @(posedge clk);

      // In-flight read flush: issue rd_req, wait until SDRAM read is launched,
      // then pulse rd_flush before sdram_resp_valid returns.
      @(negedge clk);
      rd_addr = 15'h0200; rd_req = 1'b1;
      @(posedge clk); #1 rd_req = 1'b0;
      @(posedge clk); #1; // B_IDLE -> B_RD launched
      @(negedge clk);
      rd_flush = 1'b1;
      @(posedge clk); #1 rd_flush = 1'b0;
      saw_valid = 0;
      for (k = 0; k < 20; k = k + 1) begin
        if (rd_valid) saw_valid = saw_valid + 1;
        @(posedge clk); #1;
      end
      if (saw_valid != 0)
        fail("CHK-7a: rd_flush did not suppress in-flight rd_valid");

      // Next read must return the new address cleanly.
      rd(15'h0201, got);
      if (got !== 8'h93)
        begin $display("FAIL: CHK-7a post-flush read: wanted 0x93, got %02x", got); errors = errors + 1; end

      // Queued read flush while a write is draining: rd_pending set during B_WR,
      // then cancelled by rd_flush before B_RD starts.
      @(negedge clk);
      wr_addr = 15'h0202; wr_data = 8'h77; wr_en = 1'b1;
      rd_addr = 15'h0200; rd_req  = 1'b1;
      @(posedge clk); #1 wr_en = 1'b0; rd_req = 1'b0;
      @(negedge clk);
      rd_flush = 1'b1;
      @(posedge clk); #1 rd_flush = 1'b0;
      saw_valid = 0;
      for (k = 0; k < 20; k = k + 1) begin
        if (rd_valid) saw_valid = saw_valid + 1;
        @(posedge clk); #1;
      end
      if (saw_valid != 0)
        fail("CHK-7b: rd_flush did not cancel queued rd_pending");

      rd(15'h0202, got);
      if (got !== 8'h77)
        begin $display("FAIL: CHK-7b write during flush lost: wanted 0x77, got %02x", got); errors = errors + 1; end

      // CHK-7c (R39): rd_flush arriving on the exact sdram_resp_valid cycle in B_RWAIT must
      // suppress rd_valid, leave rd_drop clear, and not poison the following read.
      @(negedge clk);
      rd_addr = 15'h0200; rd_req = 1'b1;
      @(posedge clk); #1 rd_req = 1'b0;
      k = 0;
      while (!sdram_resp_valid && k < 20) begin
        @(negedge clk); k = k + 1;
      end
      if (!sdram_resp_valid) fail("CHK-7c setup: sdram_resp_valid did not arrive");
      rd_flush = 1'b1;
      @(posedge clk); #1 rd_flush = 1'b0;
      if (rd_valid) fail("CHK-7c: rd_valid asserted on same-cycle rd_flush + sdram_resp_valid");
      if (rd_busy)  fail("CHK-7c: rd_busy stayed high on same-cycle rd_flush + sdram_resp_valid");
      rd(15'h0201, got);
      if (got !== 8'h93)
        begin $display("FAIL: CHK-7c post-flush read: wanted 0x93, got %02x", got); errors = errors + 1; end
    end

    // CHK-8: rd_busy stays high while a flushed in-flight SDRAM read drains, then drops so a
    // caller waiting on rd_busy can issue the next read without deadlocking.
    begin : chk_8_rd_busy
      integer guard;
      wr(15'd20, 8'h4C);
      @(negedge clk);
      rd_addr = 15'd20; rd_req = 1'b1;
      @(posedge clk); #1 rd_req = 1'b0;
      guard = 0;
      while (!(sdram_valid && !sdram_write && sdram_ready) && guard < 20) begin
        @(posedge clk); #1; guard = guard + 1;
      end
      @(negedge clk); rd_flush = 1'b1;
      @(posedge clk); #1 rd_flush = 1'b0;
      if (!rd_busy) fail("CHK-8 rd_busy dropped while flushed SDRAM read was still in flight");
      guard = 0;
      while (rd_busy && guard < 20) begin @(posedge clk); #1; guard = guard + 1; end
      if (rd_busy) fail("CHK-8 rd_busy stayed stuck high after flushed read drained");
      rd(15'd20, got);
      if (got !== 8'h4C)
        begin $display("FAIL: CHK-8 post-drain read: wanted 0x4C, got %02x", got); errors = errors + 1; end
    end

    // CHK-9: bounded read fairness under sustained back-to-back writes, preserving same-address
    // write-before-read ordering.
    begin : chk_9_starvation
      integer cyc_k, wr_issued, rd_done_cyc, got_rd;
      reg [7:0] rd_val;

      // 9a: Same-cycle wr_en + rd_req to the same address must commit the write before reading.
      wr(15'h0300, 8'hAA);
      repeat (20) @(posedge clk);
      @(negedge clk);
      wr_addr = 15'h0300; wr_data = 8'h55; wr_en  = 1'b1;
      rd_addr = 15'h0300; rd_req  = 1'b1;
      @(posedge clk); #1 wr_en = 1'b0; rd_req = 1'b0;
      cyc_k = 0;
      while (!rd_valid && cyc_k < 50) begin @(posedge clk); #1; cyc_k = cyc_k + 1; end
      if (!rd_valid) fail("CHK-9a: same-cycle WBR read never completed");
      else if (rd_data !== 8'h55)
        begin $display("FAIL: CHK-9a same-cycle WBR: wanted 0x55, got %02x", rd_data); errors = errors + 1; end

      // 9b: Sustained back-to-back writes must not starve a queued read, and writes queued
      // before rd_req must commit before the read runs.
      wr(15'h0310, 8'hC7);
      repeat (20) @(posedge clk);
      wr_issued   = 0;
      got_rd      = 0;
      rd_done_cyc = -1;
      rd_val      = 8'h00;
      for (cyc_k = 0; cyc_k < 120; cyc_k = cyc_k + 1) begin
        @(negedge clk);
        if (!wr_wait && wr_issued < 40) begin
          wr_addr   = 15'h0400 + 15'(wr_issued);
          wr_data   = 8'h10 + wr_issued[7:0];
          wr_en     = 1'b1;
          wr_issued = wr_issued + 1;
        end else begin
          wr_en = 1'b0;
        end
        // Issue read targeting the first streamed write (already queued) once 3 writes are in flight.
        if (cyc_k == 3) begin
          rd_addr = 15'h0401;
          rd_req  = 1'b1;
        end else begin
          rd_req = 1'b0;
        end
        @(posedge clk);
        #1;
        if (rd_valid) begin
          got_rd      = got_rd + 1;
          rd_done_cyc = cyc_k;
          rd_val      = rd_data;
        end
      end
      @(negedge clk); wr_en = 1'b0; rd_req = 1'b0;
      if (got_rd != 1)
        begin $display("FAIL: CHK-9b read starved under sustained writes (got_rd=%0d, wr_issued=%0d)", got_rd, wr_issued); errors = errors + 1; end
      else begin
        if (rd_val !== 8'h11)
          begin $display("FAIL: CHK-9b WBR under sustained writes: wanted 0x11, got %02x", rd_val); errors = errors + 1; end
        if (rd_done_cyc > 40)
          begin $display("FAIL: CHK-9b read latency unbounded under sustained writes (done at cyc %0d)", rd_done_cyc); errors = errors + 1; end
      end
      // Verify all 40 streamed writes committed intact once drained.
      repeat (200) @(posedge clk);
      if (wr_issued != 40)
        begin $display("FAIL: CHK-9b expected 40 writes issued, got %0d", wr_issued); errors = errors + 1; end
      for (i = 0; i < wr_issued; i = i + 1) begin
        rd(15'h0400 + 15'(i), got);
        if (got !== (8'h10 + i[7:0]))
          begin $display("FAIL: CHK-9b streamed write %0d: wanted %02x, got %02x", i, 8'h10 + i[7:0], got); errors = errors + 1; end
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_BUF: PASS");
      $display("  %0d cycles: 4 lanes, neighbour isolation, an 8-deep back-to-back burst,", cyc);
      $display("  an address-bit walk and a read interleaved with a pending write.");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_BUF: FAIL (%0d errors)", errors);
  end

  initial begin
    #400000;
    $fatal(1, "TB_PC9821_PCM86_BUF: TIMEOUT");
  end

endmodule

module pcm86_sdram_model #(parameter [16:0] BASE_HI = 17'd0) (
  input  wire        clk, reset,
  input  wire        valid,
  output reg         ready,
  input  wire        write,
  input  wire [31:0] addr,
  input  wire [31:0] din,
  output reg  [31:0] dout,
  output reg         resp_valid,
  input  wire  [3:0] be
);
  reg [7:0]  mem [0:32767];
  reg [1:0]  st;
  reg [31:0] lat_addr;
  reg        lat_wr;
  integer    i;
  wire [14:0] wbase = {lat_addr[14:2], 2'b00};
  always @(posedge clk) begin
    ready      <= 1'b0;
    resp_valid <= 1'b0;
    if (reset) begin
      st <= 2'd0;
      for (i = 0; i < 32768; i = i + 1) mem[i] <= 8'h00;
    end else case (st)
      2'd0: if (valid) begin
              if (addr[31:15] !== BASE_HI)
                $fatal(1, "TB_PC9821_PCM86_BUF: FAIL (an SDRAM request at %08x is outside the buffer at base %05x_xxxx)",
                       addr, BASE_HI);
              ready    <= 1'b1;
              lat_addr <= addr;
              lat_wr   <= write;
              st       <= 2'd1;
            end
      2'd1: begin
              if (lat_wr) begin
                if (be[0]) mem[wbase]     <= din[7:0];
                if (be[1]) mem[wbase + 1] <= din[15:8];
                if (be[2]) mem[wbase + 2] <= din[23:16];
                if (be[3]) mem[wbase + 3] <= din[31:24];
                st <= 2'd0;
              end else begin
                dout <= {mem[wbase + 3], mem[wbase + 2], mem[wbase + 1], mem[wbase]};
                st   <= 2'd2;
              end
            end
      default: begin
              resp_valid <= 1'b1;
              st         <= 2'd0;
            end
    endcase
  end
endmodule
