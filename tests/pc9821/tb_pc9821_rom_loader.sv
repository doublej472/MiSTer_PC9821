`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ROM_LOADER:
// The ROM loader: it holds the first word, accepts the write sequence, and signals completion; a malformed download fails closed and a good download after it recovers (ready, error clear); the last word of the 1 MiB reserve, 0xFFFFE, is accepted and the first word past it refused; a download that ends below the 1 MiB pack (tools/images/pack_layout.py PACK_SIZE) - 64 words, or every word up to 0xFFFFC with the last word 0xFFFFE never sent - raises load_error with rom_ready and cpu_run low, and a whole pack after it recovers; its registered cpu_run equals rom_ready && !load_error in every cycle.

module tb_pc9821_rom_loader;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] shadow_base = 32'h0215_8000;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait;
  wire mem_valid;
  reg mem_ready = 0;
  wire [31:0] mem_addr, mem_din;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_write, rom_ready, load_error, saw_download, cpu_run;

  // ==== DUT ====
  pc9821_rom_loader dut (.*);

  // Small-pack instance where LAST_WORD (0x20002) lands inside TOP_BANK_OFF (0x20000..0x28000) so it
  // traverses S_PACK -> S_GAP -> S_SHADOW.
  localparam [26:0] TEE_PACK_BYTES = 27'h002_0004;
  localparam [26:0] TEE_LAST_WORD  = 27'h002_0002;
  reg         tee_rst = 1, tee_dl = 0, tee_wr = 0, tee_mready = 0;
  reg  [26:0] tee_addr = 0;
  reg  [15:0] tee_dout = 0;
  wire        tee_wait, tee_mvalid, tee_mwrite, tee_rdy, tee_err, tee_saw, tee_run;
  wire [31:0] tee_maddr, tee_mdin;
  wire [3:0]  tee_mbe;
  wire [7:0]  tee_mburst;
  pc9821_rom_loader #(.PACK_BYTES(TEE_PACK_BYTES)) dut_tee (
      .clk(clk), .reset(tee_rst),
      .pack_base(pack_base), .shadow_base(shadow_base),
      .ioctl_download(tee_dl), .ioctl_index(16'd0), .ioctl_wr(tee_wr),
      .ioctl_addr(tee_addr), .ioctl_dout(tee_dout), .ioctl_wait(tee_wait),
      .mem_valid(tee_mvalid), .mem_ready(tee_mready),
      .mem_addr(tee_maddr), .mem_din(tee_mdin), .mem_be(tee_mbe),
      .mem_burstcount(tee_mburst), .mem_write(tee_mwrite),
      .rom_ready(tee_rdy), .load_error(tee_err),
      .saw_download(tee_saw), .cpu_run(tee_run)
  );

  integer errors = 0;
  localparam [26:0] LAST_WORD = 27'h00F_FFFE;

    // The registered gate (docs/dev/timing.md, the download gate): cpu_run is the loader's own register
  // and must equal rom_ready && !load_error in EVERY cycle, the downloads and resets included.
  integer run_mismatch = 0;
  always @(posedge clk) begin
    if (cpu_run !== (rom_ready && !load_error)) run_mismatch = run_mismatch + 1;
    if (tee_run !== (tee_rdy && !tee_err)) run_mismatch = run_mismatch + 1;
  end
  integer accepted = 0;
  integer acc_before_last;
  reg [31:0] got_addr[0:7];
  reg [31:0] got_data[0:7];
  reg [3:0] got_be[0:7];

  always @(posedge clk) begin
    if (mem_valid && mem_ready) begin
      got_addr[accepted] = mem_addr;
      got_data[accepted] = mem_din;
      got_be[accepted] = mem_be;
      accepted = accepted + 1;
    end
  end

  integer    tee_writes = 0;
  reg [31:0] last_tee_addr;
  reg [31:0] last_tee_data;
  always @(posedge clk) begin
    if (mem_valid && mem_ready &&
        (mem_addr >= shadow_base) && (mem_addr < (shadow_base + 32'h0000_8000))) begin
      tee_writes   = tee_writes + 1;
      last_tee_addr = mem_addr;
      last_tee_data = mem_din;
    end
  end

  reg     tee_watch = 0, tee_saw_low = 0, tee_wait_dropped = 0;
  integer tee_order_violations = 0;
  wire pack_top  = (mem_addr >= (pack_base + 32'h0002_0000)) &&
                   (mem_addr <  (pack_base + 32'h0002_8000));
  wire shadow_wr = (mem_addr >= shadow_base) && (mem_addr < (shadow_base + 32'h0000_8000));
  always @(posedge clk) begin
    if (mem_valid && mem_ready && pack_top) begin
      tee_watch        <= 1'b1;
      tee_saw_low      <= 1'b0;
      tee_wait_dropped <= 1'b0;
    end else if (tee_watch) begin
      if (!mem_valid)  tee_saw_low      <= 1'b1;
      if (!ioctl_wait) tee_wait_dropped <= 1'b1;
      if (mem_valid && mem_ready && shadow_wr) begin
        tee_watch <= 1'b0;
        if (!tee_saw_low || tee_wait_dropped)
          tee_order_violations <= tee_order_violations + 1;
      end
    end
  end
  // ==== STIMULUS ====

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk);
      ioctl_wr = 0;
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    ioctl_download = 1;

    send_word(27'h0000000, 16'h1234);
    #1;
    if (!ioctl_wait || !mem_valid) begin
      $display("FAIL loader did not hold first word");
      errors = errors + 1;
    end
    fork
      begin
        send_word(27'h0000002, 16'hABCD);
      end
      begin
        repeat (3) @(negedge clk);
        mem_ready = 1;
      end
    join
    repeat (3) @(posedge clk);

    send_word(27'h0000006, 16'h5678);
    send_word(LAST_WORD, 16'hFFFF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (3) @(posedge clk);

    if (accepted != 4 ||
        got_addr[0] !== 32'h02000000 || got_data[0] !== 32'h00001234 || got_be[0] !== 4'b0011 ||
        got_addr[1] !== 32'h02000000 || got_data[1] !== 32'hABCD0000 || got_be[1] !== 4'b1100 ||
        got_addr[2] !== 32'h02000004 || got_data[2] !== 32'h56780000 || got_be[2] !== 4'b1100 ||
        got_addr[3] !== 32'h020FFFFC || got_data[3] !== 32'hFFFF0000 || got_be[3] !== 4'b1100) begin
      $display("FAIL write sequence accepted=%0d", accepted);
      errors = errors + 1;
    end
    if (!rom_ready || load_error || !saw_download ||
        mem_burstcount != 8'd1 || !mem_write) begin
      $display("FAIL successful completion state ready=%b error=%b", rom_ready, load_error);
      errors = errors + 1;
    end

    repeat (2) @(posedge clk);
    reset = 1;
    repeat (2) @(posedge clk);
    reset = 0;
    repeat (4) @(posedge clk);
    if (!rom_ready || load_error) begin
      $display("FAIL core reset lost loaded pack ready=%b err=%b",
               rom_ready, load_error);
      errors = errors + 1;
    end

    pack_base = 32'h0100_0000;
    ioctl_download = 1;
    send_word(27'h0000000, 16'h4321);
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!rom_ready || load_error) begin
      $display("FAIL re-download at new pack base ready=%b err=%b",
               rom_ready, load_error);
      errors = errors + 1;
    end
    if (got_addr[4] !== 32'h0100_0000 || got_data[4] !== 32'h0000_4321) begin
      $display("FAIL re-download address %08x data %08x",
               got_addr[4], got_data[4]);
      errors = errors + 1;
    end

    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000001, 16'hDEAD);
    send_word(27'h0100000, 16'hBEEF);
    ioctl_download = 0;
    repeat (3) @(posedge clk);
    if (!load_error || rom_ready || accepted != 6) begin
      $display("FAIL malformed pack containment ready=%b error=%b accepted=%0d",
               rom_ready, load_error, accepted);
      errors = errors + 1;
    end

    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h000_2_0E90, 16'h5A5A);
    while (ioctl_wait) @(negedge clk);
    // The reserve's LAST legal word (0xFFFFE, the 1 MiB pack's final word) is accepted - one
    // backend write, no error - where the first word past it (0x100000, above) is refused.
    acc_before_last = accepted;
    send_word(LAST_WORD, 16'hC3C3);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (accepted != acc_before_last + 1 || load_error) begin
      $display("FAIL the reserve's last word 0xFFFFE: %0d backend write(s), error=%b (want 1, 0)",
               accepted - acc_before_last, load_error);
      errors = errors + 1;
    end
    if (!rom_ready || load_error) begin
      $display("FAIL a good download after a malformed one did not recover: ready=%b error=%b",
               rom_ready, load_error);
      errors = errors + 1;
    end
    if (tee_writes != 1 || last_tee_addr !== (shadow_base + 32'h0000_0E90) ||
        last_tee_data !== 32'h0000_5A5A) begin
      $display("FAIL shadow tee count=%0d addr=%08x data=%08x, want 1/%08x/00005A5A",
               tee_writes, last_tee_addr, last_tee_data, shadow_base + 32'h0000_0E90);
      errors = errors + 1;
    end else begin
      $display("SHADOW TEE pack[0x20E90]=5A5A also written at shadow[0x0E90]");
    end
    if (tee_order_violations != 0) begin
      $display("FAIL tee is not two separate requests: mem_valid not low between them, or ioctl_wait released early (%0d violations)",
               tee_order_violations);
      errors = errors + 1;
    end else begin
      $display("TWO REQUESTS mem_valid dropped between the pack and shadow writes; ioctl_wait held until both were accepted");
    end

    ioctl_index = 16'd1;
    ioctl_download = 1;
    ioctl_wr = 1;
    ioctl_addr = 0;
    @(posedge clk);
    #1;
    if (ioctl_wait || mem_valid) begin
      $display("FAIL unrelated ioctl index was consumed or stalled");
      errors = errors + 1;
    end
    @(negedge clk);
    ioctl_wr = 0;
    ioctl_download = 0;
    repeat (2) @(negedge clk);

    ioctl_index = 16'd0;
    ioctl_download = 1;
    @(negedge clk);
    for (integer t = 0; t < 64; t = t + 1)
      send_word(t * 2, 16'h1234);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL a download that ended below the 1 MiB pack was accepted: ready=%b error=%b cpu_run=%b (want 0, 1, 0)",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end
    // A download that stops one word short of the pack (its last word 0xFFFFE never sent) fails the same.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1234);
    send_word(LAST_WORD - 27'd2, 16'h1234);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL a download ending at 0xFFFFC (one word short) was accepted: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end
    // A whole pack after the short one recovers.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1234);
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (load_error || !rom_ready || !cpu_run) begin
      $display("FAIL a whole pack after a short one did not recover: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end
    // A reset overlapping an early end of download before LAST_WORD must not report ready.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1234);
    while (ioctl_wait) @(negedge clk);
    @(negedge clk);
    reset = 1;
    @(posedge clk);
    @(negedge clk);
    ioctl_download = 0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL reset overlapping short download accepted pack: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end
    // Recover with a full download again.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1234);
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (load_error || !rom_ready || !cpu_run) begin
      $display("FAIL recovery after reset-short download failed: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    // V-RTL-04a: Reset during S_PACK of LAST_WORD must NOT allow rom_ready/cpu_run to assert.
    mem_ready = 0;
    ioctl_download = 1;
    @(negedge clk);
    ioctl_addr = LAST_WORD;
    ioctl_dout = 16'hBEEF;
    ioctl_wr   = 1;
    @(negedge clk);
    ioctl_wr   = 0;
    // Now in S_PACK with mem_ready=0; pulse reset to abort the write.
    reset = 1;
    @(posedge clk);
    @(negedge clk);
    reset = 0;
    ioctl_download = 0;
    mem_ready = 1;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL V-RTL-04a reset during S_PACK of LAST_WORD accepted pack: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    // V-RTL-04b: Mid-download reset pulse with selected held HIGH must latch load_error and require
    // selected to drop before a new sel_edge clears it.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1111);
    while (ioctl_wait) @(negedge clk);
    @(negedge clk);
    reset = 1;
    @(posedge clk);
    @(negedge clk);
    reset = 0;
    // Keep ioctl_download=1 and send LAST_WORD; download was corrupted by reset and must still error.
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL V-RTL-04b mid-download reset with selected held high cleared error: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end
    // Dropping selected and starting a fresh full download must recover cleanly.
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h2222);
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (load_error || !rom_ready || !cpu_run) begin
      $display("FAIL V-RTL-04b fresh download after selected drop did not recover: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    // V-RTL-04c: Reset during S_GAP and S_SHADOW of final word (tee_needed=1) must fail closed.
    repeat (2) @(negedge clk);
    tee_rst = 0;
    tee_mready = 1;
    tee_dl = 1;
    @(negedge clk);
    tee_addr = TEE_LAST_WORD;
    tee_dout = 16'h55AA;
    tee_wr   = 1;
    @(negedge clk);
    tee_wr   = 0;
    // After 1 posedge: S_IDLE->S_PACK; after next posedge with tee_mready=1: S_PACK->S_GAP!
    @(negedge clk);
    tee_rst = 1; // reset during S_GAP
    @(posedge clk);
    @(negedge clk);
    tee_rst = 0;
    tee_dl = 0;
    repeat (4) @(posedge clk);
    if (!tee_err || tee_rdy || tee_run) begin
      $display("FAIL V-RTL-04c reset during S_GAP of LAST_WORD accepted pack: ready=%b err=%b run=%b",
               tee_rdy, tee_err, tee_run);
      errors = errors + 1;
    end
    // Now test reset during S_SHADOW of final word.
    @(negedge clk);
    tee_dl = 1;
    @(negedge clk);
    tee_addr = TEE_LAST_WORD;
    tee_dout = 16'hAA55;
    tee_wr   = 1;
    @(negedge clk);
    tee_wr   = 0;
    // S_IDLE->S_PACK (edge 1), S_PACK->S_GAP (edge 2 with mready=1), S_GAP->S_SHADOW (edge 3 with mready=0)
    @(negedge clk);
    tee_mready = 0;
    @(negedge clk);
    tee_rst = 1; // reset during S_SHADOW
    @(posedge clk);
    @(negedge clk);
    tee_rst = 0;
    tee_dl = 0;
    tee_mready = 1;
    repeat (4) @(posedge clk);
    if (!tee_err || tee_rdy || tee_run) begin
      $display("FAIL V-RTL-04c reset during S_SHADOW of LAST_WORD accepted pack: ready=%b err=%b run=%b",
               tee_rdy, tee_err, tee_run);
      errors = errors + 1;
    end
    // Full un-interrupted download on dut_tee must succeed.
    @(negedge clk);
    tee_dl = 1;
    @(negedge clk);
    tee_addr = TEE_LAST_WORD;
    tee_dout = 16'hCAFE;
    tee_wr   = 1;
    @(negedge clk);
    tee_wr   = 0;
    while (tee_wait) @(negedge clk);
    tee_dl = 0;
    repeat (4) @(posedge clk);
    if (tee_err || !tee_rdy || !tee_run) begin
      $display("FAIL V-RTL-04c clean recovery on dut_tee failed: ready=%b err=%b run=%b",
               tee_rdy, tee_err, tee_run);
      errors = errors + 1;
    end

    // V-RTL-05 (FAIL-FIRST): Back-to-back download where selected drops while LAST_WORD write is in flight
    // (mem_ready=0), and a new short download starts BEFORE that write drains. The stale completion from the
    // first download must NOT set got_last for the second download (fail-closed: load_error=1, rom_ready=0,
    // cpu_run=0).
    @(negedge clk);
    mem_ready      = 0;
    ioctl_index    = 16'd0;
    ioctl_download = 1;
    @(negedge clk);
    ioctl_addr = LAST_WORD;
    ioctl_dout = 16'hFACE;
    ioctl_wr   = 1;
    @(negedge clk);
    ioctl_wr   = 0;
    // Now in S_PACK with last_pending=1 and mem_valid=1 (mem_ready=0). Drop selected before mem_ready!
    ioctl_download = 0;
    @(posedge clk);
    @(negedge clk);
    // Start a brand-new download while the old LAST_WORD write is STILL in flight (mem_ready=0)!
    ioctl_download = 1;
    @(posedge clk); // sel_edge fires while state==S_PACK and last_pending==1!
    @(negedge clk);
    // Now drain the stale write while the new download is active.
    mem_ready = 1;
    while (ioctl_wait) @(negedge clk);
    // Send only word 0 (short second download — never sends LAST_WORD) and end download.
    send_word(27'h0000000, 16'h1357);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL V-RTL-05 stale last_pending completion corrupted short back-to-back download: ready=%b error=%b cpu_run=%b (want 0, 1, 0)",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    // V-RTL-05b (FAIL-FIRST): Coincident sel_edge and mem_ready completing the old download's LAST_WORD.
    @(negedge clk);
    mem_ready      = 0;
    ioctl_download = 1;
    @(negedge clk);
    ioctl_addr = LAST_WORD;
    ioctl_dout = 16'hBABE;
    ioctl_wr   = 1;
    @(negedge clk);
    ioctl_wr   = 0;
    ioctl_download = 0;
    @(posedge clk);
    @(negedge clk);
    // Start new download AND assert mem_ready on the exact same cycle (sel_edge && write_done).
    ioctl_download = 1;
    mem_ready      = 1;
    @(posedge clk);
    @(negedge clk);
    // End the new download immediately with zero words (short!).
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (!load_error || rom_ready || cpu_run) begin
      $display("FAIL V-RTL-05b coincident sel_edge+write_done corrupted empty back-to-back download: ready=%b error=%b cpu_run=%b (want 0, 1, 0)",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    // Clean full download after V-RTL-05 must still recover cleanly.
    @(negedge clk);
    ioctl_download = 1;
    @(negedge clk);
    send_word(27'h0000000, 16'h1234);
    send_word(LAST_WORD, 16'hFFFF);
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (4) @(posedge clk);
    if (load_error || !rom_ready || !cpu_run) begin
      $display("FAIL V-RTL-05 recovery download failed: ready=%b error=%b cpu_run=%b",
               rom_ready, load_error, cpu_run);
      errors = errors + 1;
    end

    if (run_mismatch != 0) begin
      $display("FAIL cpu_run differed from rom_ready && !load_error in %0d cycles", run_mismatch);
      errors = errors + 1;
    end
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_ROM_LOADER: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_ROM_LOADER: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ROM_LOADER: TIMEOUT");
  end

endmodule
