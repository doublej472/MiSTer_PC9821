`timescale 1ns/1ns

// ==== WHAT THIS PROVES ====
// Line fills and external invalidations at the memory.sv boundary, whatever
// the memory's latency:
//
//   1. Bus contract: a read's response may arrive in the cycle the read is
//      accepted (valid && ready) or in any later one.  Every response shape
//      (a whole line on line_resp_valid, beats on resp_valid with gaps) at
//      every latency from 0 completes the request with the right data, for
//      D-cache fills and I-cache fills.  A platform that gates the CPU's clock
//      presents the accept and the first beat together whenever the CPU's
//      clock period exceeds the memory's latency.
//   2. Coherency: an external write to a line, signalled on snoop_valid, is
//      seen by every read requested after the invalidation, whether the line
//      was cached, or its fill was in flight or ended in the invalidation's
//      own cycle; and an invalidation is never lost to a fill of another set.
//   3. The CPU's own stores are never lost across those fills.
//
// Every word holds a counter its one writer increments: the CPU writes words
// 0 and 1 of a line, the external master words 2 and 3.  A CPU word must read
// back as the last store; an external word must be no older than memory was a
// few cycles before the request.  The expected values come from the bench's
// own memory, never from the DUT.  +seed=<n> and +ops=<n> change the run; each
// phase needs a minimum of the events it is about, so it cannot pass vacuously.

module tb_fill_response;
  localparam int LINES = 64;          // 8 tags over the 8 sets
  localparam int HIST  = 4;           // request -> must see an invalidation this old

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset_n = 0;

  reg  [31:0] req_addr = 32'h0, req_wdata = 32'h0;
  reg   [3:0] req_be = 4'hF;
  reg         req_write = 1'b0, req_valid = 1'b0;
  wire        req_accepted, req_complete, read_complete;
  wire [31:0] rdata;
  reg  [31:0] icache_addr = 32'h0;
  reg         icache_valid = 1'b0;
  wire        icache_accepted, icache_complete;
  wire [127:0] icache_line;
  reg  [31:0] snoop_addr = 32'h0;
  reg         snoop_valid = 1'b0;

  wire  [31:2] addr;
  wire   [3:0] be;
  wire   [7:0] burstcount;
  wire         line_read, valid, write, io, inta;
  wire  [31:0] dout;
  reg          ready = 1'b0;
  wire  [31:0] din;
  wire         resp_valid, line_resp_valid;
  wire [127:0] line_din;

  memory #(
    .DCACHE_SET_BITS(3),
    .ICACHE_SET_BITS(3)
  ) dut (
    .clk(clk),
    .reset_n(reset_n),
    .a20_enable(1'b1),
    .cache_enable(1'b1),
    .cache_cd(1'b0),
    .cache_nw(1'b0),
    .x87_off(1'b0),
    .win0_unmapped(1'b0),
    .ram_cache_top(32'hffff_ffff),
    .device_mmio_enable(1'b0),
    .device_mmio_base(32'h0),

    .dcache_req_valid(req_valid),
    .dcache_req_phys_addr_raw(req_addr),
    .dcache_req_preread_offset(req_addr[11:0]),
    .dcache_req_preread_priority(req_valid),
    .dcache_req_write(req_write),
    .dcache_req_be(req_be),
    .dcache_req_wdata(req_wdata),
    .dcache_direct_wdata(req_wdata),
    .dcache_req_is_io(1'b0),
    .dcache_req_is_inta(1'b0),
    .dcache_req_is_x87(1'b0),
    .dcache_req_is_vga_mem(1'b0),
    .dcache_req_accepted(req_accepted),
    .dcache_req_complete(req_complete),
    .dcache_read_complete(read_complete),
    .dcache_rdata(rdata),

    .fast_store_valid(1'b0),
    .fast_store_phys_addr_raw(32'h0),
    .fast_store_be(4'h0),
    .fast_store_wdata(32'h0),
    .fast_store_accepted(),
    .dcache_wr_ready(),
    .dcache_stores_drained(),

    .dcache_vipt_probe_valid(1'b0),
    .dcache_vipt_probe_offset(12'h000),
    .dcache_vipt_probe_ready(),
    .dcache_vipt_probe_accepted(),
    .dcache_vipt_probe_direct_accepted(),
    .dcache_vipt_resolve_valid(1'b0),
    .dcache_vipt_resolve_phys_addr_raw(32'h0),
    .dcache_vipt_resolve_hit(),
    .dcache_vipt_resolve_data(),
    .dcache_vipt_resolve_fill(1'b0),
    .dcache_vipt_fill_start(),
    .dcache_vipt_fill_resp_valid(),
    .dcache_vipt_fill_resp_data(),

    .x87_req_selected(),
    .x87_req_accepted(1'b0),
    .x87_req_complete(1'b0),
    .x87_read_complete(1'b0),
    .x87_rdata(32'h0),

    .icache_req_valid(icache_valid),
    .icache_req_phys_addr_raw(icache_addr),
    .icache_req_accepted(icache_accepted),
    .icache_req_complete(icache_complete),
    .icache_rdata(icache_line),
    .icache_resp_uncached(),

    .snoop_addr(snoop_addr),
    .snoop_valid(snoop_valid),

    .cache_flush(1'b0),
    .cache_flush_insn(1'b0),
    .cache_flush_busy(),
    .cache_flush_done(),

    .addr(addr),
    .be(be),
    .burstcount(burstcount),
    .line_read(line_read),
    .din(din),
    .line_din(line_din),
    .dout(dout),
    .valid(valid),
    .ready(ready),
    .write(write),
    .io(io),
    .resp_valid(resp_valid),
    .line_resp_valid(line_resp_valid),
    .inta(inta)
  );

  // ---- memory -------------------------------------------------------------
  reg [31:0] mem [0:LINES*4-1];
  reg [31:0] mem_h [1:HIST][0:LINES*4-1];
  function automatic int widx(input [31:0] a); return int'(a[9:2]); endfunction

  // ---- responder: the data is memory's at the accept ------------------------
  int  lat_mode = 0;                  // 0: random 0..3, else the fixed latency + 1
  int  gap_max = 2;
  bit  use_lines = 1'b0;
  reg          busy = 1'b0;
  reg  [127:0] snap = 128'h0;
  reg    [2:0] left = 3'd0;
  reg    [1:0] nxt = 2'd0;
  int          waitc = 0, lat_now = 0;
  bit          line_now = 1'b0;
  wire rd_accept = reset_n && valid && ready && !write;
  wire [5:0] ln = addr[9:4];
  wire [127:0] mem_ln = {mem[{ln,2'd3}], mem[{ln,2'd2}], mem[{ln,2'd1}], mem[{ln,2'd0}]};
  wire whole = line_now && line_read;
  wire now = rd_accept && (lat_now == 0);
  wire later = busy && (waitc == 0);
  reg  busy_line = 1'b0;
  assign line_resp_valid = (now && whole) || (later && busy_line);
  assign resp_valid      = (now && !whole) || (later && !busy_line);
  assign line_din        = now ? mem_ln : snap;
  assign din             = now ? mem_ln[{addr[3:2], 5'd0} +: 32] : snap[{nxt, 5'd0} +: 32];
  int accept_beats = 0, accept_lines = 0;

  always @(posedge clk) begin
    if (now && whole) accept_lines++;
    if (now && !whole && burstcount == 8'd4) accept_beats++;
    if (rd_accept) begin
      snap <= mem_ln;
      busy_line <= whole;
      nxt <= addr[3:2] + {1'b0, now};
      left <= whole ? 3'd1 : burstcount[2:0] - {2'd0, now};
      busy <= !(now && (whole || burstcount == 8'd1));
      waitc <= now ? $urandom_range(0, gap_max) : lat_now - 1;
    end else if (later) begin
      nxt <= nxt + 2'd1;
      left <= left - 3'd1;
      if (left == 3'd1) busy <= 1'b0;
      waitc <= $urandom_range(0, gap_max);
    end else if (busy)
      waitc <= waitc - 1;
    // Never ready over an unfinished read; stalled at random otherwise.
    ready <= !(rd_accept && !(now && (whole || burstcount == 8'd1))) &&
             !(busy && !(later && left == 3'd1)) && ($urandom_range(0, 3) != 0);
    lat_now <= (lat_mode != 0) ? lat_mode - 1 : $urandom_range(0, 3);
    line_now <= use_lines && ($urandom_range(0, 1) == 1);
  end

  // ---- the external master: a write to words 2/3 and its invalidation --------
  int  ext_rate = 0;                  // one write in ext_rate cycles; 0 = none
  bit  ext_chase = 1'b0;              // prefer the line last read by the CPU side
  reg [5:0] last_ln = 6'd0;
  int  ext_writes = 0, same_set_fill = 0, other_set_last = 0;
  logic [5:0] xl;
  logic [7:0] xw;
  always @(posedge clk) begin
    snoop_valid <= 1'b0;
    if (rd_accept) last_ln <= ln;
    for (int h = HIST; h > 1; h--) mem_h[h] <= mem_h[h-1];
    mem_h[1] <= mem;
    if (reset_n && valid && ready && write)
      for (int b = 0; b < 4; b++)
        if (be[b]) mem[addr[9:2]][8*b +: 8] <= dout[8*b +: 8];
    if (reset_n && ext_rate != 0 && $urandom_range(1, ext_rate) == 1) begin
      xl = (ext_chase && $urandom_range(0, 1) == 1) ? last_ln : 6'($urandom);
      xw = {xl, 1'b1, 1'($urandom)};
      mem[xw] <= mem[xw] + 32'd1;
      snoop_addr <= {22'd0, xw, 2'b00};
      snoop_valid <= 1'b1;
      ext_writes++;
    end
    if (dut.cache_unit_inst.dcache_inst.state == 3'd3 &&
        dut.cache_unit_inst.dcache_inst.snoop_valid_r) begin
      if (dut.cache_unit_inst.dcache_inst.snoop_set_r == dut.cache_unit_inst.dcache_inst.fill_set)
        same_set_fill++;
      else if (dut.cache_unit_inst.dcache_inst.fill_last_word &&
               (dut.cache_unit_inst.dcache_inst.mem_resp_valid ||
                dut.cache_unit_inst.dcache_inst.wide_fill_install))
        other_set_last++;
    end
  end

  // ---- the CPU side -------------------------------------------------------
  reg [31:0] cpu_last [0:LINES*4-1];
  int reads = 0, fetches = 0, writes = 0;
  string phase = "";

  task automatic fail(input string what);
    $display("FAIL [%s] %s at %0t", phase, what, $time);
    $fatal(1, "FILL RESPONSE TEST FAILED");
  endtask

  task automatic d_op(input [7:0] w, input bit wr);
    logic [31:0] lo, got;
    int n;
    @(negedge clk);
    lo = mem_h[HIST][w];
    req_addr = {22'd0, w, 2'b00}; req_write = wr; req_be = 4'hF;
    req_wdata = cpu_last[w] + 32'd1; req_valid = 1'b1;
    n = 0;
    #1;
    while (!req_accepted) begin
      @(negedge clk); #1; n++;
      if (n > 2000) fail($sformatf("%s of %03x was never accepted", wr ? "write" : "read", {w, 2'b00}));
    end
    if (wr) begin
      cpu_last[w] = cpu_last[w] + 32'd1;
      writes++;
      @(posedge clk); #1 req_valid = 1'b0; req_write = 1'b0;
    end else begin
      got = rdata;
      if (!read_complete) begin
        @(posedge clk); #1 req_valid = 1'b0;
        @(negedge clk); #1;
        while (!read_complete) begin
          @(negedge clk); #1; n++;
          if (n > 2000) fail($sformatf("read of %03x never completed", {w, 2'b00}));
        end
        got = rdata;
      end else begin
        @(posedge clk); #1 req_valid = 1'b0;
      end
      reads++;
      if (w[1]) begin
        if (got < lo || got > mem[w])
          fail($sformatf("D read of %03x returned %0d, memory held %0d before the request and %0d now (a stale line)",
                         {w, 2'b00}, got, lo, mem[w]));
      end else if (got !== cpu_last[w])
        fail($sformatf("D read of %03x returned %0d, the CPU last stored %0d", {w, 2'b00}, got, cpu_last[w]));
    end
  endtask

  task automatic i_op(input [5:0] l);
    logic [31:0] lo2, lo3;
    int n;
    @(negedge clk);
    lo2 = mem_h[HIST][{l, 2'd2}]; lo3 = mem_h[HIST][{l, 2'd3}];
    icache_addr = {22'd0, l, 4'h0}; icache_valid = 1'b1;
    n = 0;
    #1;
    while (!icache_complete) begin
      if (icache_accepted) begin @(posedge clk); #1 icache_valid = 1'b0; end
      @(negedge clk); #1; n++;
      if (n > 2000) fail($sformatf("fetch of line %03x never completed", {l, 4'h0}));
    end
    if (icache_line[95:64] < lo2 || icache_line[95:64] > mem[{l, 2'd2}] ||
        icache_line[127:96] < lo3 || icache_line[127:96] > mem[{l, 2'd3}])
      fail($sformatf("fetch of line %03x returned %0d/%0d, memory held %0d/%0d before the request (a stale line)",
                     {l, 4'h0}, icache_line[95:64], icache_line[127:96], lo2, lo3));
    fetches++;
    @(posedge clk); #1 icache_valid = 1'b0;
  endtask

  int ops = 200000;
  task automatic run(input string name, input int n);
    logic [7:0] w;
    phase = name;
    for (int k = 0; k < n; k++) begin
      w = 8'($urandom);
      // Few lines per set keep hits common; all 8 tags keep evictions common.
      if ($urandom_range(0, 3) != 0) w[7:6] = 2'b00;
      case ($urandom_range(0, 7))
        0, 1:    i_op(w[7:2]);
        2:       d_op({w[7:2], 1'b0, w[0]}, 1'b1);
        default: d_op(w, 1'b0);
      endcase
      if ($urandom_range(0, 3) == 0) repeat ($urandom_range(1, 6)) @(posedge clk);
    end
    $display("  ok  %-34s reads=%0d fetches=%0d writes=%0d accept-cycle beats=%0d lines=%0d | external writes=%0d on a fill's set=%0d on another set at its install=%0d",
             name, reads, fetches, writes, accept_beats, accept_lines, ext_writes, same_set_fill, other_set_last);
  endtask

  initial begin
    int seed;
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    void'($value$plusargs("ops=%d", ops));
    void'($urandom(seed));
    for (int k = 0; k < LINES*4; k++) begin
      mem[k] = 32'd1; cpu_last[k] = 32'd1;
      for (int h = 1; h <= HIST; h++) mem_h[h][k] = 32'd1;
    end
    repeat (5) @(posedge clk);
    reset_n = 1'b1;
    repeat (24) @(posedge clk);

    // 1. Every fixed latency, beats then lines, no external writer.
    for (int l = 0; l < 4; l++)
      for (int u = 0; u < 2; u++) begin
        lat_mode = l + 1; use_lines = (u == 1);
        run($sformatf("latency %0d %s", l, u ? "lines and beats" : "beats"), ops / 20);
      end
    if (accept_beats < 100 || accept_lines < 50) fail("too few responses in the accept cycle");

    // 2. Random latency under an external writer, spread and chasing fills.
    lat_mode = 0;
    for (int u = 0; u < 2; u++) begin
      use_lines = (u == 1);
      ext_rate = 12; ext_chase = 1'b0; run("external writes, spread", ops);
      ext_rate = 5;  ext_chase = 1'b1; run("external writes, chasing the fills", ops);
    end
    if (same_set_fill < 500 || other_set_last < 500) fail("too few invalidations during a fill");
    $display("FILL RESPONSE TEST PASS");
    $finish;
  end
endmodule
