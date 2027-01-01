// ==== WHAT THIS PROVES ====
// The uPD71071's transfer engine against a backend with the shape the memory subsystem actually presents - an accept pulse and a SEPARATE completion pulse several cycles later, the returned word valid only at the completion, and the backend's produced-word register starting at a sentinel so a read taken a cycle early returns a value this bench can name. A read that sampled its byte at the accept instead of the completion fails here and passes the module's earlier engine bench, because that bench's memory stub drove a COMBINATIONAL read data path that was already valid in the request cycle. Plus both directions of transfer, the N+1 count at its boundary, the decrement bit, terminal count with the mask and the autoinitialize reload, and a write finishing at the accept with no completion pulse at all. The E7/D2 cases pin the FDC-DMA fixes: terminal count must coincide with the final dack/strobe (8237 EOP-during-final-transfer qualification; FAIL-FIRST against the old late registered pulse), and a CPU register write landing in the engine's S_FIN cycle must LAND - its byte lane of the count/address wins over the engine advance or reload (merged readback), the fresh terminal count survives the count write's own TC clear (set-wins), and R_CLEARMSK beats the TC mask so a held DRQ runs the block again (FAIL-FIRST against the old source-order resolution). E7d pins the fold's bank path: a 0x21-0x27 bank write landing in the S_FIN whose increment carries out of bit 23 must zero adrs.b[31:24] as NP2kai's dmac_o21 does on every bank write (io/dmac.c:242), so the next block runs in the low 16 MiB (FAIL-FIRST against the fold keeping the carried upper bits). E8 pins the 0x29 bound mode: a 4-byte device-to-memory block from 0xFFFE of bank 03, 04 and 0F wraps inside the 64 KiB bank in modes 0 and 2 and carries into the bank in modes 1 and 3, the bank port reading the bank the block left (docs/probes/XAUTO2-XE10-DMAK.TXT:36-46 WRAP rows; FAIL-FIRST against an engine that carries in every mode), the same on channel 2 (the capture's channel) with channel 0 left in the opposite class, mode 1's carry staying inside the bank's low nibble (0F wraps to 00) and mode 3's going on to 10 (MAME pc9801.cpp dma_read_byte, where the capture has no row).
// N+1 boundary: NP2kai mem/dmax86.c:19-24 tests leng before decrementing (only dmac_getdatas is N).
// Bank write: NP2kai io/dmac.c:242 (dmac_o21) zeroes the bank's upper byte; byte step mem/dmax86.c:38.

// ==== DUT ====
module tb_pc9821_dmac_engine;

  reg        clk = 0;
  reg        reset = 1;
  reg        sel = 0, write = 0;
  reg  [4:0] idx = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout_comb;

  reg  [3:0] drq = 0;
  wire [3:0] dack;
  wire       dev_we, dev_stb, dev_tc;
  wire [1:0] dev_ch;
  wire [7:0] dev_dout;
  wire [7:0] dev_din;

  wire [31:0] mem_addr;
  wire        mem_we;
  wire [3:0]  mem_be;
  wire [31:0] mem_din;
  wire        mem_req;
  wire        mem_ready;
  reg         mem_resp_valid = 0;
  reg  [31:0] mem_dout = 0;

  pc9821_dmac dut (
    .clk(clk), .reset(reset),
    .sel(sel), .write(write), .idx(idx), .din(din), .dma_1m_mask(1'b0), .dout_comb(dout_comb),
    .dev_drq(drq), .dev_dack(dack), .dev_we(dev_we), .dev_stb(dev_stb),
    .dev_tc(dev_tc), .dev_ch(dev_ch), .dev_dout(dev_dout), .dev_din(dev_din),
    .mem_addr(mem_addr), .mem_we(mem_we), .mem_be(mem_be), .mem_din(mem_din),
    .mem_dout(mem_dout), .mem_req(mem_req),
    .mem_ready(mem_ready), .mem_resp_valid(mem_resp_valid)
  );

  always #5 clk = ~clk;

  // ==== the backend, with the real shape ====
  localparam integer LATENCY = 4;
  localparam [31:0]  SENTINEL = 32'hA5A5A5A5;
  reg [7:0]  mem [0:255];
  reg [31:0] produced = SENTINEL;
  reg [3:0]  pend = 0;
  integer    acc_count = 0;
  integer    rsp_count = 0;
  integer    sentinel_seen = 0;
  reg [31:0] req_addr [0:3];
  integer    req_n = 0;

  wire acc_now = mem_req && (pend == 0);
  always @(posedge clk) begin
    mem_resp_valid <= 1'b0;
    if (acc_now) begin
      if (!mem_we) begin
        produced <= {mem[{mem_addr[7:2], 2'b11}], mem[{mem_addr[7:2], 2'b10}],
                     mem[{mem_addr[7:2], 2'b01}], mem[{mem_addr[7:2], 2'b00}]};
        pend     <= LATENCY;
      end else begin
        mem[mem_addr[7:0]] <= mem_din[7:0];
      end
    end else if (pend != 0) begin
      pend <= pend - 1;
      if (pend == 1) mem_resp_valid <= 1'b1;
    end
    if (acc_now) acc_count <= acc_count + 1;
    if (mem_resp_valid) rsp_count <= rsp_count + 1;
    if (acc_now) begin
      req_addr[req_n[1:0]] <= mem_addr;
      req_n                <= req_n + 1;
    end
  end
  assign mem_ready = acc_now;
  always @(*) mem_dout = produced;

  always @(posedge clk)
    if (mem_req) begin
      if ((mem_be != 4'b0001) && (mem_be != 4'b0010) &&
          (mem_be != 4'b0100) && (mem_be != 4'b1000))
        $fatal(1, "the DMA drove byte lane %b, which is not one byte", mem_be);
      if (mem_be != (4'b0001 << mem_addr[1:0]))
        $fatal(1, "the DMA drove byte lane %b for address low bits %b, which disagree",
               mem_be, mem_addr[1:0]);
      if ((mem_din[7:0] != mem_din[15:8]) || (mem_din[15:8] != mem_din[23:16]) ||
          (mem_din[23:16] != mem_din[31:24]))
        $fatal(1, "the DMA's write byte is not replicated across lanes: %08x", mem_din);
    end

  // ==== the device stub ====
  reg [7:0] pushed [0:15];
  integer   push_n = 0;
  integer   tc_n = 0;

  reg [7:0] out_seq [0:15];
  integer   out_n = 0;
  assign dev_din = out_seq[out_n];

  // 8237 asserts EOP during the final transfer cycle; NP2kai fires DMAEXT_END in the final byte's own step.
  integer tc_late = 0;

  always @(posedge clk) begin
    if (dev_stb && dev_we) begin
      pushed[push_n] <= dev_dout;
      push_n <= push_n + 1;
      if (dev_dout === SENTINEL[7:0]) sentinel_seen <= sentinel_seen + 1;
    end
    if (dev_stb && !dev_we && out_n < 15) out_n <= out_n + 1;
    if (dev_tc) begin
      tc_n <= tc_n + 1;
      if (!(dev_stb && dack[dev_ch])) tc_late <= tc_late + 1;
    end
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

  task automatic reg_wr_at_fin(input [4:0] i, input [7:0] d);
    begin
      // For DMA read (mode 0x08), S_FIN is the cycle immediately after S_DEV (dev_stb=1).
      while (!dev_stb) @(negedge clk);
      @(negedge clk);
      sel <= 1; write <= 1; idx <= i; din <= d;
      @(negedge clk); sel <= 0; write <= 0;
    end
  endtask

  reg [7:0] rd_val;
  task automatic reg_rd(input [4:0] i);
    begin
      @(negedge clk); sel <= 1; write <= 0; idx <= i;
      #1 rd_val = dout_comb;
      @(negedge clk); sel <= 0;
    end
  endtask

  task automatic settle(input integer cycles);
    begin repeat (cycles) @(negedge clk); end
  endtask

  task automatic prog_ch0(input [15:0] a, input [15:0] c, input [7:0] m);
    begin
      reg_wr(5'd13, 8'h00);
      reg_wr(5'd8, 8'h40);   // the BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`)
      // NP2kai dmac_o1b (0x1B) leaves the byte flip-flop (dmac.lh) alone.
      reg_wr(5'd12, 8'h00);
      reg_wr(5'd11, m);
      reg_wr(5'd0,  a[7:0]);
      reg_wr(5'd0,  a[15:8]);
      reg_wr(5'd1,  c[7:0]);
      reg_wr(5'd1,  c[15:8]);
      reg_wr(5'd14, 8'h00);
    end
  endtask

  integer i;

  initial begin
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    reg_wr(5'd8, 8'h40);   // the BIOS's DMA command, active-low DREQ sense (BANK4@0x420 `mov al,40h; out 11h`)

    for (i = 0; i < 256; i = i + 1) mem[i] = 8'h00;
    mem[0] = 8'h11; mem[1] = 8'h22; mem[2] = 8'h33; mem[3] = 8'h44;
    mem[4] = 8'h55; mem[5] = 8'h66; mem[6] = 8'h77; mem[7] = 8'h88;
    prog_ch0(16'h0000, 16'h0003, 8'h08);
    push_n = 0; tc_n = 0; sentinel_seen = 0; acc_count = 0; rsp_count = 0;
    drq[0] = 1;
    settle(120);
    drq[0] = 0;
    check(push_n == 4, "E1: a programmed count of 3 did not move 4 bytes");
    check(pushed[0] === 8'h11, "E1: the first byte the device got is not mem[0]");
    check(pushed[1] === 8'h22, "E1: the second byte is not mem[1]");
    check(pushed[2] === 8'h33, "E1: the third byte is not mem[2]");
    check(pushed[3] === 8'h44, "E1: the fourth byte is not mem[3]");
    check(sentinel_seen == 0,
          "E1: the device was handed the backend's sentinel -- the read was sampled before the completion");
    check(rsp_count >= 4, "E1: the backend never completed a read");
    check(tc_n == 1, "E1: terminal count was not reported exactly once");
    check(acc_count == 4, "E1: the backend accepted a number of requests other than 4");

    for (i = 0; i < 256; i = i + 1) mem[i] = 8'h00;
    prog_ch0(16'h0010, 16'h0003, 8'h04);
    push_n = 0; tc_n = 0; rsp_count = 0; out_n = 0;
    out_seq[0] = 8'hC1; out_seq[1] = 8'hC2; out_seq[2] = 8'hC3; out_seq[3] = 8'hC4;
    drq[0] = 1;
    settle(160);
    drq[0] = 0;
    check(mem[16] == 8'hC1, "E2: the first byte did not reach memory at 0x10");
    check(mem[17] == 8'hC2, "E2: the second byte did not reach memory at 0x11");
    check(mem[18] == 8'hC3, "E2: the third byte did not reach memory at 0x12");
    check(mem[19] == 8'hC4, "E2: the fourth byte did not reach memory at 0x13");
    check(rsp_count == 0,
          "E2: the backend completed a response for a write -- a write must finish at the accept");

    for (i = 0; i < 256; i = i + 1) mem[i] = 8'h00;
    mem[0] = 8'h7E;
    prog_ch0(16'h0000, 16'h0000, 8'h08);
    push_n = 0; tc_n = 0;
    drq[0] = 1; settle(120); drq[0] = 0;
    check(push_n == 1, "E3: a programmed count of 0 did not move exactly one byte (N+1)");
    check(tc_n == 1, "E3: a one-byte block did not report terminal count once");

    mem[3] = 8'hA1; mem[4] = 8'hA2;
    prog_ch0(16'h0004, 16'h0001, 8'h28);
    push_n = 0;
    drq[0] = 1; settle(120); drq[0] = 0;
    check(push_n == 2, "E4: a decrementing block did not move two bytes");
    check(pushed[0] === 8'hA2, "E4: the first byte of a decrementing block is not mem[4]");
    check(pushed[1] === 8'hA1, "E4: the second byte of a decrementing block is not mem[3]");

    reg_rd(5'd8);
    check(rd_val[0] == 1'b1, "E5: channel 0's terminal count is not in the status");
    reg_rd(5'd1);
    check(rd_val == 8'hFF, "E5: the counter does not wrap to 0xFFFF after a block");
    reg_wr(5'd15, 8'h01);
    push_n = 0;
    drq[0] = 1; settle(80); drq[0] = 0;
    check(push_n == 0, "E5: the engine transferred with the channel masked");

    mem[0] = 8'hE1; mem[1] = 8'hE2;
    prog_ch0(16'h0000, 16'h0001, 8'h18);
    push_n = 0;
    drq[0] = 1; settle(132); drq[0] = 0;
    check(push_n >= 2 && (push_n % 2) == 0,
          "E6: an autoinitializing channel did not transfer whole two-byte blocks");
    check(pushed[0] === 8'hE1, "E6: the first byte of the block is not mem[0]");
    check(pushed[1] === 8'hE2, "E6: the second byte of the block is not mem[1]");
    check(push_n >= 4,
          "E6: only one block ran, so terminal count masked the channel and autoinitialize did not survive it");
    check(pushed[2] === 8'hE1,
          "E6: the second block did not restart at mem[0] -- the address did not reload");

    reg_rd(5'd1);
    check(rd_val == 8'h01, "E6: autoinitialize did not reload the count low half");
    reg_rd(5'd1);
    check(rd_val == 8'h00, "E6: the count high half is not zero, or the flip-flop did not advance");
    reg_rd(5'd0);
    check(rd_val == 8'h00, "E6: autoinitialize did not reload the address, or the pointer is not shared across registers");
    reg_rd(5'd0);
    check(rd_val == 8'h00, "E6: the address high half is not zero");
    reg_rd(5'd8);
    check(rd_val[0] == 1'b1, "E6: the autoinitialize block did not report terminal count");

    check(tc_late == 0,
          "D2: dev_tc fired outside the final dack/strobe cycle (EOP and DACK are not coherent)");

    for (i = 0; i < 256; i = i + 1) mem[i] = 8'h00;
    mem[0] = 8'h5C;
    prog_ch0(16'h0000, 16'h0000, 8'h08);
    reg_wr(5'd12, 8'h00);
    push_n = 0;
    drq[0] = 1;
    reg_wr_at_fin(5'd1, 8'h33);
    settle(30);
    drq[0] = 0;
    settle(10);
    check(push_n == 1, "E7a: the one-byte block did not move exactly one byte");
    reg_rd(5'd8);
    check(rd_val[0] == 1'b1,
          "E7a: the fresh terminal count lost to the count write's TC clear (set must win)");
    reg_wr(5'd12, 8'h00);
    reg_rd(5'd1);
    check(rd_val == 8'h33, "E7a: the count write in the S_FIN cycle was dropped (low half)");
    reg_rd(5'd1);
    check(rd_val == 8'hFF, "E7a: the count wrap at TC lost its high half");

    prog_ch0(16'h0000, 16'h0000, 8'h08);
    reg_wr(5'd12, 8'h00);
    push_n = 0;
    drq[0] = 1;
    reg_wr_at_fin(5'd0, 8'h5A);
    settle(30);
    drq[0] = 0;
    settle(10);
    check(push_n == 1, "E7b: the one-byte block did not move exactly one byte");
    reg_wr(5'd12, 8'h00);
    reg_rd(5'd0);
    check(rd_val == 8'h5A, "E7b: the address write in the S_FIN cycle was dropped (low half)");
    reg_rd(5'd0);
    check(rd_val == 8'h00, "E7b: the S_FIN advance bled into the CPU-written lane");

    mem[0] = 8'h31; mem[1] = 8'h32;
    prog_ch0(16'h0000, 16'h0000, 8'h08);
    push_n = 0;
    drq[0] = 1;
    reg_wr_at_fin(5'd14, 8'h00);
    settle(30);
    drq[0] = 0;
    settle(10);
    check(push_n >= 2,
          "E7c: R_CLEARMSK in the S_FIN cycle was dropped (the TC mask ate the CPU's unmask)");

    prog_ch0(16'hFFFF, 16'h0000, 8'h08);
    reg_wr(5'd19, 8'hFF);
    push_n = 0; req_n = 0;
    drq[0] = 1;
    reg_wr_at_fin(5'd19, 8'h0A);
    settle(30);
    drq[0] = 0;
    settle(10);
    check(push_n == 1, "E7d: the one-byte block did not move exactly one byte");
    check(req_addr[0] === 32'h00FFFFFF, "E7d: the setup byte did not run at 0xFFFFFF");
    reg_wr(5'd1, 8'h00); reg_wr(5'd1, 8'h00);
    reg_wr(5'd14, 8'h00);
    req_n = 0;
    drq[0] = 1;
    settle(60);
    drq[0] = 0;
    settle(10);
    check(req_n >= 1, "E7d: the second block never touched memory");
    check(req_addr[0] === 32'h000A0000,
          "E7d: the bank write in the S_FIN cycle kept the carried upper bits (NP2kai dmac_o21 zeroes adrs.b[31:24], io/dmac.c:242)");

    // E8: 0x29's bound mode for the channel. Modes 0 and 2 wrap the address inside its 64 KiB bank and
    // leave the bank, modes 1 and 3 carry into it (docs/probes/XAUTO2-XE10-DMAK.TXT:36-46, WRAP
    // m=0..3 from bank 03 and m=0/1 from bank 04: wrap_ok/carry_ok and the bank read p23=03/04);
    // mode 1 carries inside the bank's low nibble, mode 3 through all of it (MAME
    // src/mame/nec/pc9801.cpp:1344-1354 dma_read_byte, `case 1:` and `case 3:`).
    begin : e8_bound
      integer m, b, k;
      reg [7:0] bank, bank_nx;
      reg [31:0] want;
      for (b = 0; b < 3; b = b + 1) begin
        bank = (b == 0) ? 8'h03 : (b == 1) ? 8'h04 : 8'h0F;
        for (m = 0; m < 4; m = m + 1) begin
          bank_nx = !m[0] ? bank : !m[1] ? ((bank & 8'hF0) | ((bank + 8'h01) & 8'h0F)) : bank + 8'h01;
          prog_ch0(16'hFFFE, 16'h0003, 8'h04);
          reg_wr(5'd19, bank);
          reg_wr(5'd20, {4'h0, m[1:0], 2'b00});
          push_n = 0; req_n = 0; out_n = 0; tc_n = 0;
          out_seq[0] = 8'hD1; out_seq[1] = 8'hD2; out_seq[2] = 8'hD3; out_seq[3] = 8'hD4;
          drq[0] = 1; settle(160); drq[0] = 0; settle(10);
          check(req_n == 4 && tc_n == 1, "E8: the four-byte block did not run to terminal count");
          for (k = 0; k < 4; k = k + 1) begin
            want = (k < 2) ? {8'h00, bank, 16'hFFFE + 16'(k)} : {8'h00, bank_nx, 16'(k - 2)};
            if (req_addr[k] !== want) begin
              $display("FAIL: E8 bank %02x 0x29 mode %0d byte %0d went to %08x, expected %08x",
                       bank, m, k, req_addr[k], want);
              fails = fails + 1;
            end
          end
          reg_wr(5'd12, 8'h00);
          reg_rd(5'd0);
          check(rd_val == 8'h02, "E8: the address low byte after the block is not 02");
          reg_rd(5'd0);
          check(rd_val == 8'h00, "E8: the address high byte after the block is not 00");
          reg_rd(5'd19);
          // Full 8-bit readback with dma_1m_mask=0 (docs/probes/LNX-XE10-DMABK_439.TXT).
          if (rd_val !== bank_nx) begin
            $display("FAIL: E8 bank %02x 0x29 mode %0d: 0x27 reads %02x after the block, expected %02x",
                     bank, m, rd_val, bank_nx);
            fails = fails + 1;
          end
        end
      end
      // Channel 2, as the capture's rows run it, with channel 0 left in the opposite class.
      for (m = 0; m < 2; m = m + 1) begin
        reg_wr(5'd13, 8'h00);
        reg_wr(5'd8, 8'h40);
        reg_wr(5'd12, 8'h00);
        reg_wr(5'd11, 8'h06);
        reg_wr(5'd4, 8'hFE); reg_wr(5'd4, 8'hFF);
        reg_wr(5'd5, 8'h03); reg_wr(5'd5, 8'h00);
        reg_wr(5'd17, 8'h03);
        reg_wr(5'd20, {4'h0, 1'b0, m[0], 2'b10});
        reg_wr(5'd20, {4'h0, 1'b1, !m[0], 2'b00});
        reg_wr(5'd14, 8'h00);
        req_n = 0; out_n = 0; tc_n = 0;
        drq[2] = 1; settle(160); drq[2] = 0; settle(10);
        want = m[0] ? 32'h00040000 : 32'h00030000;
        if (req_n != 4 || req_addr[2] !== want) begin
          $display("FAIL: E8 channel 2 0x29 mode %0d (channel 0 in mode %0d): byte 2 went to %08x, expected %08x",
                   m, m[0] ? 2 : 3, req_addr[2], want);
          fails = fails + 1;
        end
      end
      reg_wr(5'd20, 8'h00);
      reg_wr(5'd20, 8'h02);
    end

  // ==== VERDICT ====
    if (fails == 0) begin
      $display("DMAC engine: transfers complete against a backend whose accept and completion are different pulses");
      $display("TB_PC9821_DMAC_ENGINE: PASS");
      $finish;
    end else begin
      $fatal(1, "the DMAC engine bench failed %0d check(s)", fails);
    end
  end

  initial begin
    #8_000_000;
    $fatal(1, "the DMAC engine bench did not finish in 8 ms of simulated time");
  end

endmodule
