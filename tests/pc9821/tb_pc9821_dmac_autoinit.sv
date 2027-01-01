`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DMAC_AUTOINIT:
// The uPD71071's autoinitialize reload returns each channel to the values the guest PROGRAMMED, whatever the transfer has walked since: for each of the four channels a block is programmed with a distinct address (low byte, high byte and the 0x21-0x27 bank byte, whose port-to-channel map is NP2kai's ((port >> 1) + 1) & 3) and a count, the block is run through its terminal count and the next block starts again at exactly the programmed 24-bit address with the programmed length (checked on the bus addresses the engine presents, not on a register readback), a channel's reload is independent of the other three channels' programming, and re-programming only ONE byte lane of a channel afterwards (the address low byte, the count low byte, the bank byte) changes only that lane of its reload - the other lanes keep what was programmed before; and a count with a non-zero HIGH byte (0x0100, a 257-byte block) reloads whole, also after its low lane alone is re-programmed (0x0102, 259 bytes). The high address byte of ports 0x0E05-0x0E0B is carried on the bus and by the reload; an address byte write keeps it and a bank write clears it.

// ==== DUT ====
module tb_pc9821_dmac_autoinit;

  reg        clk = 0;
  reg        reset = 1;
  reg        sel = 0, write = 0;
  reg  [4:0] idx = 0;
  reg  [7:0] din = 0;
  reg  [3:0] drq = 0;
  wire [3:0] dack;
  wire       dev_we, dev_stb, dev_tc;
  wire [1:0] dev_ch;
  wire [7:0] dev_dout;
  wire [31:0] mem_addr;
  wire        mem_we;
  wire [3:0]  mem_be;
  wire [31:0] mem_din;
  wire        mem_req;
  wire        mem_ready = mem_req;
  reg         mem_resp_valid = 0;
  wire [31:0] mem_dout = 32'h5A5A5A5A;
  wire        mem_tc;

  pc9821_dmac dut (
    .clk(clk), .reset(reset),
    .sel(sel), .write(write), .idx(idx), .din(din), .dma_1m_mask(1'b0), .dout_comb(),
    .dev_drq(drq), .dev_dack(dack), .dev_we(dev_we), .dev_stb(dev_stb),
    .dev_tc(dev_tc), .dev_ch(dev_ch), .dev_dout(dev_dout), .dev_din(8'h00),
    .mem_addr(mem_addr), .mem_we(mem_we), .mem_be(mem_be), .mem_din(mem_din),
    .mem_dout(mem_dout), .mem_req(mem_req),
    .mem_ready(mem_ready), .mem_resp_valid(mem_resp_valid), .mem_tc(mem_tc)
  );

  always #5 clk = ~clk;
  always @(posedge clk) mem_resp_valid <= mem_req && !mem_we;

  reg [31:0] log [0:1023];
  integer    log_n = 0;
  always @(posedge clk) if (mem_req && mem_ready) begin
    if (log_n < 1024) log[log_n[9:0]] <= mem_addr;
    log_n <= log_n + 1;
  end

  // ==== CHECKS ====
  integer fails = 0;
  task automatic check(input ok, input [1023:0] what);
    begin
      if (!ok) begin
        fails = fails + 1;
        $display("FAIL: %0s", what);
      end
    end
  endtask

  task automatic reg_wr(input [4:0] i, input [7:0] d);
    begin
      @(negedge clk); sel <= 1; write <= 1; idx <= i; din <= d;
      @(negedge clk); sel <= 0; write <= 0;
    end
  endtask

  // the bank port of channel c: NP2kai's channel is ((port >> 1) + 1) & 3, so idx[1:0] = c - 1
  function automatic [4:0] bank_idx(input [1:0] c);
    bank_idx = 5'd16 + {3'd0, c - 2'd1};
  endfunction

  task automatic prog(input [1:0] c, input [15:0] a, input [7:0] b, input [15:0] n);
    begin
      reg_wr(5'd13, 8'h00);
      reg_wr(5'd8, 8'h40);   // the BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`)
      reg_wr(5'd12, 8'h00);
      reg_wr(5'd11, {6'b000110, c});
      reg_wr({2'b00, c, 1'b0}, a[7:0]);
      reg_wr({2'b00, c, 1'b0}, a[15:8]);
      reg_wr(bank_idx(c), b);
      reg_wr({2'b00, c, 1'b1}, n[7:0]);
      reg_wr({2'b00, c, 1'b1}, n[15:8]);
    end
  endtask

  task automatic run(input [1:0] c, input integer cycles);
    begin
      log_n = 0;
      reg_wr(5'd14, 8'h00);
      drq[c] = 1'b1;
      repeat (cycles) @(negedge clk);
      drq[c] = 1'b0;
      repeat (12) @(negedge clk);
      reg_wr(5'd15, 8'h0F);
    end
  endtask

  task automatic expect_blocks(input [1:0] c, input [31:0] base, input integer len, input [255:0] what);
    integer j;
    begin
      check(log_n >= 2 * len, what);
      for (j = 0; j < 2 * len && j < log_n; j = j + 1)
        if (log[j] !== base + (j % len)) begin
          $display("  %0s: channel %0d request %0d at %08x, want %08x", what, c, j, log[j], base + (j % len));
          fails = fails + 1;
          j = 2 * len;
        end
    end
  endtask

  integer c, j0, first_reload;
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    for (c = 0; c < 4; c = c + 1) begin
      prog(c[1:0], 16'h1200 + 16'h0101 * c, 8'h30 + c, 16'h0002);
      run(c[1:0], 400);
      expect_blocks(c[1:0], {8'h00, 8'h30 + c[7:0], 16'h1200 + 16'h0101 * c[15:0]}, 3,
                    "the reload did not return to the programmed address and length");
    end

    prog(2'd2, 16'h4321, 8'h5C, 16'h0003);
    run(2'd2, 500);
    expect_blocks(2'd2, 24'h5C4321, 4, "channel 2 baseline");

    reg_wr(5'd12, 8'h00);
    reg_wr(5'd4, 8'h77);
    run(2'd2, 500);
    expect_blocks(2'd2, 24'h5C4377, 4, "re-programming the address low byte moved another lane");

    reg_wr(bank_idx(2'd2), 8'hA9);
    run(2'd2, 500);
    expect_blocks(2'd2, 24'hA94377, 4, "re-programming the bank byte moved another lane");

    reg_wr(5'd12, 8'h00);
    reg_wr(5'd5, 8'h01);
    run(2'd2, 500);
    expect_blocks(2'd2, 24'hA94377, 2, "re-programming the count low byte moved another lane");

    // Address bits 31:24, ports 0x0E05-0x0E0B (idx 24-27): kept by the reload and an address write, cleared by the bank.
    for (c = 0; c < 4; c = c + 1) begin
      prog(c[1:0], 16'h1000, 8'h00, 16'h0003);
      reg_wr(5'd24 + 5'(c), 8'h01 + 8'(c));
      run(c[1:0], 500);
      expect_blocks(c[1:0], {8'h01 + 8'(c), 24'h001000}, 4, "the high address byte");
    end
    reg_wr(5'd12, 8'h00);
    reg_wr(5'd6, 8'h40);
    run(2'd3, 500);
    expect_blocks(2'd3, 32'h0400_1040, 4, "an address byte write moved the high byte");
    reg_wr(bank_idx(2'd3), 8'h02);
    run(2'd3, 500);
    expect_blocks(2'd3, 32'h0002_1040, 4, "a bank write did not clear the high byte");

    prog(2'd1, 16'h2000, 8'h41, 16'h0100);
    run(2'd1, 12000);
    expect_blocks(2'd1, 24'h412000, 257, "a count with a non-zero high byte did not reload whole");

    reg_wr(5'd12, 8'h00);
    reg_wr(5'd3, 8'h02);
    run(2'd1, 40000);
    first_reload = -1;
    for (j0 = 1; j0 < log_n && j0 < 1024 && first_reload < 0; j0 = j0 + 1)
      if (log[j0] === 32'h412000 && log[j0 - 1] !== 32'h411FFF) first_reload = j0;
    check(first_reload >= 0 && first_reload + 2 * 259 <= log_n && first_reload + 2 * 259 <= 1024,
          "the channel did not reload and run two blocks after its count low byte was re-programmed");
    if (first_reload >= 0)
      for (j0 = 0; j0 < 2 * 259 && first_reload + j0 < 1024; j0 = j0 + 1)
        if (log[first_reload + j0] !== 32'h412000 + 32'(j0 % 259)) begin
          $display("  re-programming the count low byte lost the count high byte: request %0d after the reload at %06x, want %06x",
                   j0, log[first_reload + j0], 24'h412000 + 24'(j0 % 259));
          fails = fails + 1;
          j0 = 2 * 259;
        end

    // Write-to-read bypass: CPU writes ch0 address low byte during S_DEV (1 cycle before S_FIN).
    prog(2'd0, 16'h1000, 8'h00, 16'h0000);
    reg_wr(5'd12, 8'h00);
    log_n = 0;
    reg_wr(5'd14, 8'h00);
    @(negedge clk); drq[0] = 1'b1;
    while (!dev_stb) @(negedge clk);
    sel <= 1'b1; write <= 1'b1; idx <= 5'd0; din <= 8'h55;
    @(negedge clk);
    sel <= 1'b0; write <= 1'b0;
    repeat (30) @(negedge clk);
    drq[0] = 1'b0;
    repeat (12) @(negedge clk);
    reg_wr(5'd15, 8'h0F);
    check(log_n >= 2 && log[0] === 32'h0000_1000 && log[1] === 32'h0000_1055,
          "autoinit reload missed a byte written on the S_DEV cycle immediately before S_FIN");

    // Reset clears autoinit origin registers so an unprogrammed autoinit reloads 0.
    @(negedge clk); reset = 1'b1;
    repeat (4) @(negedge clk);
    reset = 1'b0;
    repeat (2) @(negedge clk);
    reg_wr(5'd8, 8'h40);
    reg_wr(5'd11, 8'h18);
    run(2'd0, 60);
    check(log_n >= 2 && log[0] === 32'h0000_0000 && log[1] === 32'h0000_0000,
          "reset did not clear autoinit origin registers");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_DMAC_AUTOINIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_DMAC_AUTOINIT: FAIL (%0d errors)", fails);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_DMAC_AUTOINIT: TIMEOUT");
  end
endmodule
