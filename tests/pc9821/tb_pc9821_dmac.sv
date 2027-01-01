`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The uPD71071 register file answering the machine's own captured values (the address and count registers readable, 0x11 reading the idle request lines as F0 under command 00 and 00 under the BIOS's command 40, whose bit 6 sets the request lines' active-low sense (docs/probes/LNX-XE10-DMAMC2.TXT:342 and :307), 0x1B/0x29 reading 0x00, the write-only registers driving 0xFF), the ITF self-test shape surviving a real low/high byte flip-flop, and the engine moving bytes in both directions: a programmed count of N+1, the address walking by the mode's direction, terminal count reported on the last byte, the channel masked at terminal count, and the status bits cleared when the status register is read. S7 pins the clear WIDTH: the 0x11 read clears only the terminal-count nibble and leaves the request lines in bits 7:4 standing, exactly NP2kai's dmac_i11 `dmac.stat &= 0xf0` (io/dmac.c:290-294) (FAIL-FIRST against a full-byte clear that eats the nibble). And 0x29 reads all four channels' bank bounds packed, channel n in bits 2n+1:2n: the Xe10's XE10Z D29 write sequence replayed write for write reads 00 0C 0C 8C 8E 86 86 50 as the machine did (docs/probes/XE10Z-XE10.TXT:205), and a channel-0 write alone reads its bound in bits 1:0 (docs/probes/RDBACK.TXT:157) (FAIL-FIRST against the channel-0-only read, 00 00 00 00 02 02 02 00).

module tb_pc9821_dmac;

  // ==== DUT ====
  reg         clk = 0;
  reg         reset = 1;
  reg         sel = 0, write = 0;
  reg  [4:0]  idx = 0;
  reg  [7:0]  din = 0;
  wire [7:0]  dout_comb;

  reg  [3:0]  drq = 0;
  wire [3:0]  dack;
  wire        dev_we, dev_stb, dev_tc;
  wire [1:0]  dev_ch;
  wire [7:0]  dev_dout;
  reg  [7:0]  dev_din = 8'hA0;

  wire [31:0] mem_addr;
  wire        mem_we;
  wire [3:0]  mem_be;
  wire [31:0] mem_din;
  wire        mem_req;
  reg         mem_ready = 0;
  reg         mem_resp_valid = 0;
  reg  [31:0] mem_dout = 0;

  reg         dma_1m_mask = 0;

  pc9821_dmac dut (
    .clk(clk), .reset(reset),
    .sel(sel), .write(write), .idx(idx), .din(din), .dma_1m_mask(dma_1m_mask), .dout_comb(dout_comb),
    .dev_drq(drq), .dev_dack(dack), .dev_we(dev_we), .dev_stb(dev_stb),
    .dev_tc(dev_tc), .dev_ch(dev_ch), .dev_dout(dev_dout), .dev_din(dev_din),
    .mem_addr(mem_addr), .mem_we(mem_we), .mem_be(mem_be), .mem_din(mem_din),
    .mem_dout(mem_dout), .mem_req(mem_req),
    .mem_ready(mem_ready), .mem_resp_valid(mem_resp_valid)
  );

  always #5 clk = ~clk;

  // ==== the memory stub on the bus-master port ====
  reg [7:0] mem [0:255];
  integer k;
  localparam integer LATENCY = 3;
  reg [31:0] mem_word = 0;
  reg [3:0]  pend = 0;
  always @(posedge clk) begin
    mem_ready      <= 1'b0;
    mem_resp_valid <= 1'b0;
    if (mem_req && !mem_ready && pend == 0) begin
      mem_ready <= 1'b1;
      if (!mem_we) begin
        mem_word <= {4{mem[mem_addr[7:0]]}};
        pend     <= LATENCY;
      end
    end else if (pend != 0) begin
      pend <= pend - 1;
      if (pend == 1) mem_resp_valid <= 1'b1;
    end
    if (mem_req && mem_we && mem_ready) mem[mem_addr[7:0]] <= mem_din[7:0];
  end
  always @(*) mem_dout = mem_word;

  always @(posedge clk)
    if (mem_req && mem_we && (mem_be != 4'b0001) && (mem_be != 4'b0010) &&
        (mem_be != 4'b0100) && (mem_be != 4'b1000))
      $fatal(1, "the DMA drove byte lane %b, which is not one byte", mem_be);

  // ==== the device stub ====
  reg [7:0] got_byte;
  integer   pull_count;
  always @(posedge clk)
    if (dev_stb && dev_we) begin
      got_byte   <= dev_dout;
      pull_count <= pull_count + 1;
    end

  integer push_count;
  always @(posedge clk)
    if (dev_stb && !dev_we) begin
      dev_din    <= dev_din + 8'h01;
      push_count <= push_count + 1;
    end

  // ==== CHECKS ====
  // ==== register access helpers ====
  task automatic reg_wr(input [4:0] i, input [7:0] d);
    begin
      @(negedge clk); sel = 1'b1; write = 1'b1; idx = i; din = d;
      @(negedge clk); sel = 1'b0; write = 1'b0;
    end
  endtask

  reg [7:0] rd_val;
  task automatic reg_rd(input [4:0] i);
    begin
      @(negedge clk); sel = 1'b1; write = 1'b0; idx = i;
      #1 rd_val = dout_comb;
      @(negedge clk); sel = 1'b0;
    end
  endtask

  integer errors;
  task automatic expect8(input [7:0] want, input [255:0] what);
    begin
      if (rd_val !== want) begin
        $display("FAIL %0s: read %02x, the machine says %02x", what, rd_val, want);
        errors = errors + 1;
      end
    end
  endtask

  integer spin;
  task automatic settle(input integer cycles);
    begin
      for (spin = 0; spin < cycles; spin = spin + 1) @(posedge clk);
    end
  endtask

  // Raise TC status bits for channels selected in `ch_mask` via 1-byte verify-mode transfers.
  task automatic trigger_tc_bits(input [3:0] ch_mask);
    integer c;
    begin
      reg_wr(5'd15, 8'h0F);  // mask all channels
      reg_wr(5'd8, 8'h40);   // active-low DREQ sense
      reg_wr(5'd12, 8'h00);  // clear byte flip-flop
      for (c = 0; c < 4; c = c + 1) begin
        if (ch_mask[c]) begin
          reg_wr(5'd11, {6'b000000, c[1:0]});   // verify mode, single, no autoinit
          reg_wr({2'b00, c[1:0], 1'b1}, 8'h00); // count = 0 (1 byte)
          reg_wr({2'b00, c[1:0], 1'b1}, 8'h00);
          reg_wr(5'd10, {6'b000000, c[1:0]});   // unmask channel c
          @(negedge clk); drq = (4'b0001 << c);
          settle(12);
          @(negedge clk); drq = 4'b0000;
          settle(4);
        end
      end
    end
  endtask

  initial begin
    errors     = 0;
    pull_count = 0;
    push_count = 0;
    got_byte   = 8'h00;
    for (k = 0; k < 256; k = k + 1) mem[k] = 8'h00;

    repeat (4) @(posedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    reg_wr(5'd0, 8'h34);
    reg_wr(5'd0, 8'h12);
    reg_rd(5'd0); expect8(8'h34, "ch0 address low byte");
    reg_rd(5'd0); expect8(8'h12, "ch0 address high byte");

    // BANK4@0xF83E8 (ITF self-test): write twice, read twice, both reads must equal the value; the shared byte flip-flop toggles on every access.
    for (k = 0; k < 8; k = k + 1) begin
      reg_wr(k[4:0], 8'hFF);
      reg_wr(k[4:0], 8'hFF);
      reg_rd(k[4:0]); if (rd_val !== 8'hFF) begin
        $display("FAIL S2 idx %0d: first read %02x, the ITF requires FF", k, rd_val);
        errors = errors + 1;
      end
      reg_rd(k[4:0]); if (rd_val !== 8'hFF) begin
        $display("FAIL S2 idx %0d: second read %02x, the ITF requires FF", k, rd_val);
        errors = errors + 1;
      end
      reg_wr(k[4:0], 8'h00);
      reg_wr(k[4:0], 8'h00);
      reg_rd(k[4:0]); if (rd_val !== 8'h00) begin
        $display("FAIL S2 idx %0d: first read %02x, the ITF requires 00", k, rd_val);
        errors = errors + 1;
      end
      reg_rd(k[4:0]); if (rd_val !== 8'h00) begin
        $display("FAIL S2 idx %0d: second read %02x, the ITF requires 00", k, rd_val);
        errors = errors + 1;
      end
    end

    reg_rd(5'd8);  expect8(8'hF0, "0x11 at reset: command 00 reads the idle request lines as active (docs/probes/LNX-XE10-DMAMC2.TXT:342 `O 0xf0`)");
    // The BIOS's command, active-low sense: 0x11 then reads 00 (docs/probes/LNX-XE10-DMAMC2.TXT:307 `O 0x00`).
    reg_wr(5'd8, 8'h40);
    reg_rd(5'd8);  expect8(8'h00, "0x11 status with command 40");
    reg_rd(5'd13); expect8(8'h00, "0x1B master clear reads 0x00 on the machine");
    reg_rd(5'd20); expect8(8'h00, "0x29 bound reads 0x00 on the machine");
    // Bank port read: port 0x0439 bit 2 gates bits 7:4 on write (docs/probes/LNX-XE10-DMABK_439.TXT:
    // bit 2 clear stores/reads all 8 bits; bit 2 set stores low nibble only, matching DOS RDBACK.TXT:153-156).
    dma_1m_mask = 1'b0;
    reg_wr(5'd16, 8'hA5);
    reg_rd(5'd16); expect8(8'hA5, "0x21 bank with 0xA5 written and dma_1m_mask=0 reads all 8 bits");
    reg_rd(5'd16); expect8(8'hA5, "...and the read does not consume it");
    reg_rd(5'd17); expect8(8'h00, "0x23 is another channel's bank: untouched at 0x00");
    dma_1m_mask = 1'b1;
    reg_rd(5'd16); expect8(8'hA5, "raising dma_1m_mask does not mask existing 0x21 latch on read");
    reg_wr(5'd16, 8'hA5);
    reg_rd(5'd16); expect8(8'h05, "0x21 bank with 0xA5 written and dma_1m_mask=1 stores/reads low nibble (RDBACK)");
    reg_wr(5'd17, 8'h3C);
    reg_rd(5'd17); expect8(8'h0C, "0x23 bank with dma_1m_mask=1 masks to the low nibble too");
    dma_1m_mask = 1'b0;
    reg_rd(5'd17); expect8(8'h0C, "clearing dma_1m_mask keeps the masked 0x23 value");
    // 0x29: NP2kai io/dmac.c:260-263, qemu hw/dma/pc98-dma.c:269-272; the Xe10 sequence is docs/probes/XE10Z-XE10.TXT:205
    // (`D29 asfound w0D w02 w0B w08 w05 again final = 00 0C 0C 8C 8E 86 86 50`; tools/hwprobe/xe10z/xe10z.s sec_d29).
    reg_rd(5'd20); expect8(8'h00, "0x29 as found (XE10Z D29 asfound)");
    reg_wr(5'd20, 8'h0D);
    reg_rd(5'd20); expect8(8'h0C, "0x29 after w0D (ch1 = 3) reads 0C");
    reg_wr(5'd20, 8'h02);
    reg_rd(5'd20); expect8(8'h0C, "0x29 after w02 (ch2 = 0) reads 0C");
    reg_wr(5'd20, 8'h0B);
    reg_rd(5'd20); expect8(8'h8C, "0x29 after w0B (ch3 = 2) reads 8C");
    reg_wr(5'd20, 8'h08);
    reg_rd(5'd20); expect8(8'h8E, "0x29 after w08 (ch0 = 2) reads 8E");
    reg_wr(5'd20, 8'h05);
    reg_rd(5'd20); expect8(8'h86, "0x29 after w05 (ch1 = 1) reads 86");
    reg_rd(5'd20); expect8(8'h86, "0x29 read again with no write reads 86");
    reg_wr(5'd20, 8'h00);
    reg_wr(5'd20, 8'h01);
    reg_wr(5'd20, 8'h06);
    reg_wr(5'd20, 8'h07);
    reg_rd(5'd20); expect8(8'h50, "0x29 after the firmware's 00 01 06 07 reads 50");
    // docs/probes/RDBACK.TXT:157 `before=00 after 04/08/0C = 01 02 03`.
    reg_wr(5'd20, 8'h02);
    reg_wr(5'd20, 8'h03);
    reg_wr(5'd20, 8'h0C);
    reg_rd(5'd20); expect8(8'h03, "0x29 channel-0 write 0C reads 03 (probes/RDBACK.TXT:157)");
    reg_rd(5'd9);  expect8(8'hFF, "0x13 software request is write-only");
    reg_rd(5'd10); expect8(8'hFF, "0x15 single mask is write-only");
    reg_rd(5'd11); expect8(8'hFF, "0x17 mode is write-only");
    reg_rd(5'd12); expect8(8'hFF, "0x19 clear flip-flop is write-only");
    reg_rd(5'd15); expect8(8'hFF, "0x1F all-mask is write-only");

    dev_din = 8'hA0;
    reg_wr(5'd0, 8'h10);
    reg_wr(5'd0, 8'h00);
    reg_wr(5'd1, 8'h03);
    reg_wr(5'd1, 8'h00);
    reg_wr(5'd11, 8'h04);
    reg_wr(5'd10, 8'h00);
    @(negedge clk);
    drq = 4'b0001;
    settle(60);
    drq = 4'b0000;
    settle(4);

    if (mem[8'h10] !== 8'hA0 || mem[8'h11] !== 8'hA1 ||
        mem[8'h12] !== 8'hA2 || mem[8'h13] !== 8'hA3) begin
      $display("FAIL S4: memory holds %02x %02x %02x %02x, expected A0 A1 A2 A3 (count 3 is FOUR bytes)",
               mem[8'h10], mem[8'h11], mem[8'h12], mem[8'h13]);
      errors = errors + 1;
    end
    if (mem[8'h14] !== 8'h00) begin
      $display("FAIL S4: a fifth byte was transferred, so the count is N and not N+1");
      errors = errors + 1;
    end
    if (push_count != 4) begin
      $display("FAIL S4: the device was strobed %0d times, expected 4", push_count);
      errors = errors + 1;
    end
    reg_rd(5'd8); expect8(8'h01, "S4 terminal count for channel 0");
    reg_rd(5'd8); expect8(8'h00, "S4 status clears its TC bits when read");

    mem[8'h20] = 8'h5A;
    mem[8'h21] = 8'hC3;
    reg_wr(5'd2, 8'h20);
    reg_wr(5'd2, 8'h00);
    reg_wr(5'd3, 8'h01);
    reg_wr(5'd3, 8'h00);
    // NP2kai dmac_o17: `dmach[dat & 3].mode = dat`, the channel is in data bits 1:0.
    reg_wr(5'd11, 8'h09);
    reg_wr(5'd10, 8'h01);
    pull_count = 0;
    @(negedge clk);
    drq = 4'b0010;
    settle(60);
    drq = 4'b0000;
    settle(4);

    if (pull_count != 2) begin
      $display("FAIL S5: the device received %0d bytes, expected 2", pull_count);
      errors = errors + 1;
    end
    if (got_byte !== 8'hC3) begin
      $display("FAIL S5: the device's last byte was %02x, expected C3", got_byte);
      errors = errors + 1;
    end

    for (k = 0; k < 256; k = k + 1) begin
      if (k >= 8'h10 && k <= 8'h13) continue;
      if (mem[k] !== 8'h00 && !(k == 8'h20 || k == 8'h21)) begin
        $display("FAIL S6: memory %02x is %02x but only 0x10-0x13 should have been written",
                 k, mem[k]);
        errors = errors + 1;
      end
    end

    // NP2kai dmac_i11: `dmac.stat &= 0xf0` after the read (io/dmac.c:290-294).
    repeat (2) @(negedge clk);
    reg_rd(5'd8);          // clear any prior TC bits
    trigger_tc_bits(4'h5); // ch0 & ch2 reach TC via verify mode -> stat = 4'h5
    reg_wr(5'd8, 8'h00);
    reg_rd(5'd8); expect8(8'hF5, "S7 0x11 returns the request lines and the TC bits");
    reg_rd(5'd8); expect8(8'hF0, "S7 0x11 clears only the TC bits");
    reg_rd(5'd8); expect8(8'hF0, "S7 bits 7:4 survive every read");
    reg_wr(5'd8, 8'h40);

    // S8: Port 0x11 status read reports sw_req in bits [7:4] (8237A/uPD71071 datasheet),
    // survives status read, and 0x1B Master Clear clears both TC status bits and sw_req.
    repeat (2) @(negedge clk);
    reg_wr(5'd15, 8'h0F);  // mask all channels so sw_req stays pending
    reg_wr(5'd8, 8'h40);   // active-low DREQ sense -> line_req = 4'h0
    reg_wr(5'd9, 8'h05);   // set sw_req[1]
    reg_rd(5'd8); expect8(8'h20, "S8 0x11 reports pending sw_req[1] in bit 5");
    reg_rd(5'd8); expect8(8'h20, "S8 0x11 status read leaves sw_req[1] standing");
    reg_wr(5'd9, 8'h01);   // clear sw_req[1]
    reg_rd(5'd8); expect8(8'h00, "S8 0x11 clears bit 5 after sw_req[1] reset");
    trigger_tc_bits(4'hA); // ch1 & ch3 reach TC via verify mode -> stat = 4'hA
    reg_wr(5'd15, 8'h0F);  // mask all channels so sw_req stays pending
    reg_wr(5'd9, 8'h05);   // set sw_req[1]
    reg_rd(5'd8); expect8(8'h2A, "S8 0x11 combines sw_req[1] and TC bits");
    reg_wr(5'd13, 8'h00);  // Master Clear (0x1B)
    reg_wr(5'd8, 8'h40);   // restore active-low DREQ sense
    reg_rd(5'd8); expect8(8'h00, "S8 0x1B master clear clears TC bits and sw_req");
    // Unmasking all channels with drq=0 must trigger no transfer if sw_req was truly cleared.
    begin : s8_no_spurious
      integer p0, u0;
      p0 = push_count; u0 = pull_count;
      reg_wr(5'd14, 8'h00);
      settle(16);
      reg_wr(5'd15, 8'h0F);
      if (push_count != p0 || pull_count != u0) begin
        $display("FAIL S8: 0x1B master clear left a pending sw_req that triggered a transfer");
        errors = errors + 1;
      end
    end

    // S9: docs/probes/LNX-XE10-DMAMC3.TXT — 0x1B Master Clear with live unread TC bits and pending sw_req:
    //   - TC_CONTROL (:198 `O 0x01`, :200 `O 0x00`): unread TC bit reads 0x01 then clears to 0x00.
    //   - TC_THEN_MC (:219 `O 0xf0`, :222 `O 0x00`): Master Clear 0x1B before reading 0x11 clears
    //     the live latched TC bit (and resets command to 0x00 so idle DREQ reads 0xF0, then 0x00 after 0x11<-0x40).
    //   - SWREQ_THEN_MC (:267 `O 0x00`, :270-272 count still 0x0003): Master Clear drops pending sw_req[1].
    begin : s9_dmamc3
      repeat (2) @(negedge clk);
      reg_rd(5'd8);          // drain any prior TC bits
      // TC_CONTROL
      trigger_tc_bits(4'h1); // ch0 reaches TC (stat = 4'h1), unread
      reg_rd(5'd8); expect8(8'h01, "S9 DMAMC3 TC_CONTROL: live TC bit 0 reads 01");
      reg_rd(5'd8); expect8(8'h00, "S9 DMAMC3 TC_CONTROL: second read clears to 00");

      // TC_THEN_MC: live unread TC bits cleared directly by 0x1B Master Clear (no prior 0x11 read!)
      trigger_tc_bits(4'h1); // ch0 reaches TC (stat = 4'h1), NOT read before Master Clear
      reg_wr(5'd13, 8'h00);  // outb 0x1B 0x00 (Master Clear)
      reg_rd(5'd8); expect8(8'hF0, "S9 DMAMC3 TC_THEN_MC: 0x11 reads F0 (TC cleared by 0x1B)");
      reg_wr(5'd8, 8'h40);   // outb 0x11 0x40
      reg_rd(5'd8); expect8(8'h00, "S9 DMAMC3 TC_THEN_MC: 0x11 reads 00 after 0x11<-40");

      // SWREQ_THEN_MC: pending sw_req on ch1 (count 0x0003) dropped by 0x1B Master Clear
      reg_wr(5'd15, 8'h0F);  // mask all channels so sw_req stays pending
      reg_wr(5'd8, 8'h40);   // active-low DREQ sense
      reg_wr(5'd11, 8'h81);  // ch1 block verify
      reg_wr(5'd12, 8'h00);  // clear flip-flop
      reg_wr(5'd3, 8'h03);   // ch1 count = 0x0003
      reg_wr(5'd3, 8'h00);
      reg_wr(5'd9, 8'h05);   // outb 0x13 0x05 (set sw_req[1])
      reg_wr(5'd13, 8'h00);  // outb 0x1B 0x00 (Master Clear)
      reg_wr(5'd8, 8'h40);   // outb 0x11 0x40
      reg_rd(5'd8); expect8(8'h00, "S9 DMAMC3 SWREQ_THEN_MC: 0x11 reads 00");
      reg_wr(5'd10, 8'h01);  // unmask ch1: must not run if sw_req[1] was dropped
      settle(16);
      reg_wr(5'd12, 8'h00);
      reg_rd(5'd3); expect8(8'h03, "S9 DMAMC3 SWREQ_THEN_MC: ch1 count low remains 03");
      reg_rd(5'd3); expect8(8'h00, "S9 DMAMC3 SWREQ_THEN_MC: ch1 count high remains 00");
      reg_rd(5'd8); expect8(8'h00, "S9 DMAMC3 SWREQ_THEN_MC: 0x11 stays 00");
      reg_wr(5'd15, 8'h0F);
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "%0d DMAC case(s) failed", errors);
    $display("DMAC register file and engine exercised in both directions");
    $display("TB_PC9821_DMAC: PASS");
    $finish;
  end

  initial begin
    #8_000_000;
    $fatal(1, "the DMAC bench did not finish in 8 ms of simulated time");
  end

endmodule
