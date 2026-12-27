// ==== WHAT THIS PROVES ====
// TB_PC9821_HDD_IMAGE_EQUIV: The HDI / fixed-VHD detector with its header and footer fields in one set of registers, one fixed-word check, one subtracter and the footer's checksum folded into a 17-bit byte sum is cycle-for-cycle identical to the detector before that rewrite (pc9821_hdd_image_ref.sv, the module as of d63611e7): over thousands of random mounts on both drives, separately and in one cycle, of images whose front header and tail footer are valid, near-valid (one word flipped, replaced, zeroed or set to all ones, with and without the footer checksum recomputed) or random, at sizes that are exact, a sector off, not a whole sector and past 2^41 bytes, with guest requests to both drives, ejects, remounts during a probe, resets of the module and of the ATA alone and failed probes mixed in, every output matches on every clock. The engine model keeps pc9821_block_io's contract: an answer without an error follows all 256 words of the sector, each once. The run fails unless every verdict was reached on both drives.

// ==== DUT ====
// pc9821_hdd_image and pc9821_hdd_image_ref on the same inputs. The reference's requests drive the one engine model.

// ==== CHECKS ====
// CHK-1 every output of the two modules is equal on every clock.
// CHK-2 each drive reached an HDI verdict, a fixed-VHD verdict, and a raw verdict after each probe.

// ==== VERDICT ====
// PASS when no clock differs and CHK-2 holds.

`timescale 1ns/1ps

module tb_pc9821_hdd_image_equiv;
  localparam integer MOUNTS = 12000;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  // ---- inputs shared by both modules ----
  reg         img_mounted = 0, img_mounted1 = 0, ata_reset = 0, req_unit = 0;
  reg         img_readonly = 0;
  reg  [63:0] img_size = 0;
  reg         req_read = 0, req_write = 0;
  reg  [31:0] req_lba = 0;
  reg         a_req_done = 0, a_req_error = 0, a_buf_we = 0;
  reg  [ 7:0] a_buf_addr = 0;
  reg  [15:0] a_buf_data = 0;

  // ---- outputs ----
  wire        d_mounted, d_readonly, d_req_done, d_req_error, d_busy, d_buf_we;
  wire [31:0] d_capacity, d_capacity1;
  wire        d_mounted1, d_readonly1, d_unit;
  wire [ 7:0] d_buf_addr;
  wire [15:0] d_buf_data;
  wire        d_rd, d_wr, d_win;
  wire [31:0] d_lba;
  wire        r_mounted, r_readonly, r_req_done, r_req_error, r_busy, r_buf_we;
  wire [31:0] r_capacity, r_capacity1;
  wire        r_mounted1, r_readonly1, r_unit;
  wire [ 7:0] r_buf_addr;
  wire [15:0] r_buf_data;
  wire        r_rd, r_wr, r_win;
  wire [31:0] r_lba;

  pc9821_hdd_image dut (
    .clk(clk), .rst_n(rst_n), .ata_reset(ata_reset), .quiet(2'b00), .img_mounted1(img_mounted1),
    .img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
    .mounted(d_mounted), .readonly(d_readonly), .capacity(d_capacity),
    .mounted1(d_mounted1), .readonly1(d_readonly1), .capacity1(d_capacity1),
    .req_read(req_read), .req_write(req_write), .req_lba(req_lba), .req_unit(req_unit),
    .req_done(d_req_done), .req_error(d_req_error), .busy(d_busy),
    .buf_we(d_buf_we), .buf_addr(d_buf_addr), .buf_data(d_buf_data),
    .a_req_read(d_rd), .a_req_write(d_wr), .a_req_lba(d_lba), .a_req_window(d_win), .a_req_unit(d_unit),
    .a_req_done(a_req_done), .a_req_error(a_req_error),
    .a_buf_we(a_buf_we), .a_buf_addr(a_buf_addr), .a_buf_data(a_buf_data)
  );
  pc9821_hdd_image_ref ref_m (
    .clk(clk), .rst_n(rst_n), .ata_reset(ata_reset), .quiet(2'b00), .img_mounted1(img_mounted1),
    .img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
    .mounted(r_mounted), .readonly(r_readonly), .capacity(r_capacity),
    .mounted1(r_mounted1), .readonly1(r_readonly1), .capacity1(r_capacity1),
    .req_read(req_read), .req_write(req_write), .req_lba(req_lba), .req_unit(req_unit),
    .req_done(r_req_done), .req_error(r_req_error), .busy(r_busy),
    .buf_we(r_buf_we), .buf_addr(r_buf_addr), .buf_data(r_buf_data),
    .a_req_read(r_rd), .a_req_write(r_wr), .a_req_lba(r_lba), .a_req_window(r_win), .a_req_unit(r_unit),
    .a_req_done(a_req_done), .a_req_error(a_req_error),
    .a_buf_we(a_buf_we), .a_buf_addr(a_buf_addr), .a_buf_data(a_buf_data)
  );

  // ---- a deterministic generator (xorshift32); 8-bit slices are drawn from it ----
  reg [31:0] rs = 32'h1234_5678;
  function automatic [31:0] nxt(input [31:0] x);
    reg [31:0] y;
    begin
      y = x ^ (x << 13);
      y = y ^ (y >> 17);
      nxt = y ^ (y << 5);
    end
  endfunction
  task automatic rnd(output [31:0] v);
    begin rs = nxt(rs); v = rs; end
  endtask
  function automatic integer rr(input integer n);   // 0..n-1
    begin
      rs = nxt(rs);
      rr = integer'(rs[30:0] % n);
    end
  endfunction

  // ---- the image model: front sector 0 and tail sector, 256 words each ----
  reg [15:0] fsec [0:511];     // 256 words per drive
  reg [15:0] tsec [0:511];
  integer    mb = 0;           // the drive being built, times 256
  integer errors = 0;
  integer cyc = 0;

  task automatic put32le(input integer w, input [31:0] v);   // little-endian DWORD at word w
    begin fsec[mb + w] = v[15:0]; fsec[mb + w + 1] = v[31:16]; end
  endtask

  task automatic mutate_word(input integer which, input integer w);   // which: 0 front, 1 tail
    reg [31:0] v;
    reg [15:0] cur16;
    begin
      rnd(v);
      cur16 = which ? tsec[mb + w] : fsec[mb + w];
      case (v[2:0])
        0: cur16 = v[23:8];
        1: cur16 = cur16 ^ (16'd1 << v[19:16]);
        2: cur16 = 16'h0000;
        3: cur16 = 16'hFFFF;
        4: cur16 = cur16 + 16'd1;
        5: cur16 = cur16 - 16'd1;
        6: cur16 = {cur16[7:0], cur16[15:8]};
        default: cur16 = cur16 ^ {8'd0, v[15:8]};
      endcase
      if (which) tsec[mb + w] = cur16; else fsec[mb + w] = cur16;
    end
  endtask

  // The footer's checksum: ones' complement of the sum of every byte but the checksum's own.
  task automatic fix_csum;
    integer k;
    reg [31:0] sum;
    begin
      sum = 0;
      for (k = 0; k < 256; k = k + 1)
        if (k != 32 && k != 33) sum = sum + {24'd0, tsec[mb + k][7:0]} + {24'd0, tsec[mb + k][15:8]};
      sum = ~sum;
      // big-endian dword at bytes 64..67: byte 64 = sum[31:24]; a word carries its first byte low.
      tsec[mb + 32] = {sum[23:16], sum[31:24]};
      tsec[mb + 33] = {sum[7:0], sum[15:8]};
    end
  endtask

  task automatic be64(input integer w, input [63:0] v);   // big-endian QWORD at word w..w+3
    integer k;
    begin
      for (k = 0; k < 4; k = k + 1)
        tsec[mb + w + k] = {v[63 - 16*k - 8 -: 8], v[63 - 16*k -: 8]};
    end
  endtask

  // Build the next image: its size, its front sector and its tail sector.
  reg [63:0] new_size;
  task automatic make_image;
    reg [31:0] v;
    integer k, mode, spt, hds, cyl, mut;
    reg [31:0] hs, ds;
    reg [63:0] cur;
    begin
      for (k = 0; k < 256; k = k + 1) begin
        rnd(v); fsec[mb + k] = v[15:0];
        rnd(v); tsec[mb + k] = v[15:0];
      end
      // ---- the size ----
      mode = rr(10);
      spt = 1 + rr(40); hds = 1 + rr(16); cyl = 1 + rr(300);
      hs = (rr(4) == 0) ? 32'd512 * (1 + rr(8)) : 32'd4096;
      if (rr(8) == 0) hs = 32'h0010_0000 + (rr(5) - 2) * 32'd512;   // the largest header size
      if (rr(8) == 0) begin cyl = 16'hFFFF; spt = 255; hds = 255; end   // 32-bit overflow of DataSize
      ds = 32'(spt * hds * cyl) * 32'd512;
      case (mode)
        0, 1, 2, 3: new_size = {32'd0, hs} + {32'd0, ds};      // an HDI-shaped size
        4: begin rnd(v); new_size = {32'd0, v[15:0] + 16'd4} * 64'd512; end
        5: begin rnd(v); new_size = {32'd0, v} * 64'd512; end    // up to 2^41
        6: begin rnd(v); new_size = {v[20:0], 11'd0} + (rr(4) - 1) * 64'd512; end
        7: begin rnd(v); new_size = (64'd1 << (40 + rr(6))) + (rr(3) - 1) * 64'd512; end // 2^40..2^45
        8: begin rnd(v); new_size = {v, v} ; end                 // anything, not a sector multiple
        default: begin rnd(v); new_size = {32'd0, hs} + {32'd0, ds} + v[8:0]; end   // HDI size + a partial sector
      endcase
      if (rr(12) == 0) new_size = 64'd512 * (1 + rr(3));
      if (rr(6) == 0) new_size = new_size + rr(512);              // not a whole sector
      if (rr(6) == 0) new_size = new_size + (64'd1 << (33 + rr(10)));   // sector count past 2^24 .. 2^42
      // ---- the front header (little-endian DWORDs) ----
      if (rr(10) < 7) begin
        for (k = 0; k < 16; k = k + 1) fsec[mb + k] = 16'd0;
        put32le(0, 32'd0);
        put32le(2, 32'd40);
        put32le(4, hs);
        put32le(6, ds);
        put32le(8, 32'd512);
        put32le(10, spt);
        put32le(12, hds);
        put32le(14, cyl);
        mut = rr(10);
        if (mut < 5) begin                       // 0..4: leave it alone (a valid header when the size matches)
        end else if (mut < 9) mutate_word(0, rr(16));
        else begin mutate_word(0, rr(16)); mutate_word(0, rr(16)); end
      end
      // ---- the tail footer (big-endian fields) ----
      if (rr(10) < 7) begin
        for (k = 0; k < 36; k = k + 1) tsec[mb + k] = 16'd0;
        // "conectix" in memory order, a word carrying its first byte low
        tsec[mb + 0] = 16'h6F63; tsec[mb + 1] = 16'h656E; tsec[mb + 2] = 16'h7463; tsec[mb + 3] = 16'h7869;
        be64(8, 64'hFFFF_FFFF_FFFF_FFFF);
        cur = (rr(8) == 0) ? new_size : new_size - 64'd512;      // mostly the right payload size
        cur = cur + (rr(5) - 2) * 64'd512;                        // one or two sectors either side
        if (rr(6) == 0) begin rnd(v); cur = {32'd0, v} << (9 + rr(2)); end   // independent of the size
        if (rr(12) == 0) cur = cur ^ (64'd1 << rr(48));
        if (rr(12) == 0) cur = 64'd0;
        be64(24, cur);
        tsec[mb + 30] = 16'h0000; tsec[mb + 31] = (rr(10) == 0) ? 16'h0300 : 16'h0200;   // disk type 2 (or 3)
        fix_csum;
        mut = rr(10);
        if (mut < 4) begin
        end else if (mut < 7) begin mutate_word(1, rr(36)); if (rr(2) == 0) fix_csum; end
        else if (mut < 9) begin mutate_word(1, rr(256)); if (rr(2) == 0) fix_csum; end
        else begin k = 32 + rr(2); tsec[mb + k] = tsec[mb + k] ^ (16'd1 << rr(16)); end   // one checksum bit wrong
      end
    end
  endtask

  // ---- the engine model, driven by the REFERENCE's request ----
  integer eng_state = 0;      // 0 idle, 1 latency, 2 stream, 3 done
  integer eng_lat = 0, eng_w = 0, eng_err = 0, eng_u = 0;
  reg     eng_win = 0, eng_read = 0;
  reg [31:0] eng_lba = 0;
  reg [31:0] gw;

  always @(negedge clk) begin
    a_req_done  <= 1'b0;
    a_req_error <= 1'b0;
    a_buf_we    <= 1'b0;
    if (!rst_n) eng_state = 0;   // pc9821_block_share takes the same reset
    else case (eng_state)
      0: if (r_rd || r_wr) begin
           eng_read = r_rd; eng_win = r_win; eng_lba = r_lba; eng_u = integer'(r_unit);
           eng_lat = 1 + rr(6); eng_err = (rr(24) == 0); eng_state = 1;
         end
      1: begin
           if (eng_lat <= 1) begin eng_w = 0; eng_state = eng_read ? 2 : 3; end
           else eng_lat = eng_lat - 1;
         end
      2: begin
           if (rr(8) != 0) begin                              // else a stall cycle: no word
             a_buf_we   <= 1'b1;
             a_buf_addr <= eng_w[7:0];
             if (!eng_win) a_buf_data <= (eng_lba == 32'd0) ? fsec[eng_u * 256 + eng_w] : tsec[eng_u * 256 + eng_w];
             else begin rnd(gw); a_buf_data <= gw[15:0]; end
             if (eng_w == 255) eng_state = 3; else eng_w = eng_w + 1;
           end
         end
      3: begin a_req_done <= 1'b1; a_req_error <= eng_err[0]; eng_state = 0; end
    endcase
  end

  // ---- compare ----
  task automatic cmp_fail(input [255:0] what);
    begin
      if (errors < 8) $display("    MISMATCH cycle %0d: %0s", cyc, what);
      errors = errors + 1;
    end
  endtask
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (d_mounted !== r_mounted)     cmp_fail("mounted");
    if (d_readonly !== r_readonly)   cmp_fail("readonly");
    if (d_capacity !== r_capacity)   cmp_fail("capacity");
    if (d_req_done !== r_req_done)   cmp_fail("req_done");
    if (d_req_error !== r_req_error) cmp_fail("req_error");
    if (d_busy !== r_busy)           cmp_fail("busy");
    if (d_buf_we !== r_buf_we)       cmp_fail("buf_we");
    if (d_buf_addr !== r_buf_addr)   cmp_fail("buf_addr");
    if (d_buf_data !== r_buf_data)   cmp_fail("buf_data");
    if (d_rd !== r_rd)               cmp_fail("a_req_read");
    if (d_wr !== r_wr)               cmp_fail("a_req_write");
    if (d_lba !== r_lba)             cmp_fail("a_req_lba");
    if (d_win !== r_win)             cmp_fail("a_req_window");
    if (d_unit !== r_unit)           cmp_fail("a_req_unit");
    if (d_mounted1 !== r_mounted1)   cmp_fail("mounted1");
    if (d_readonly1 !== r_readonly1) cmp_fail("readonly1");
    if (d_capacity1 !== r_capacity1) cmp_fail("capacity1");
  end

  // ---- vacuity: which verdicts were reached (the reference's own wires, read-only) ----
  integer n_hdi [0:1], n_vhd [0:1], n_raw_front [0:1], n_raw_tail [0:1];
  wire ref_unit = ref_m.probe_unit;
  always @(posedge clk) begin
    if (ref_m.hdi_take) n_hdi[ref_unit] = n_hdi[ref_unit] + 1;
    if (ref_m.raw_take && !ref_m.probe_kind[ref_unit]) n_raw_front[ref_unit] = n_raw_front[ref_unit] + 1;
    if (ref_m.raw_take && ref_m.probe_kind[ref_unit]) n_raw_tail[ref_unit] = n_raw_tail[ref_unit] + 1;
    if (ref_m.fits_take && ref_m.vhd_ok) n_vhd[ref_unit] = n_vhd[ref_unit] + 1;
  end

  // ---- the driver ----
  integer m, t, u, g;
  reg [31:0] v;
  // pc9821_ata issues a request only after the last one's done (or a reset).
  reg owed = 1'b0;
  always @(posedge clk)
    if (req_read || req_write) owed <= 1'b1;
    else if (!rst_n || ata_reset || d_req_done) owed <= 1'b0;
  task automatic mount(input [1:0] which, input [63:0] size);
    begin
      {img_mounted1, img_mounted} = which;
      img_size = size;
      img_readonly = rr(2) != 0;
      @(negedge clk);
      {img_mounted1, img_mounted} = 2'b00;
    end
  endtask
  initial begin
    for (t = 0; t < 512; t = t + 1) begin fsec[t] = 0; tsec[t] = 0; end
    for (t = 0; t < 2; t = t + 1) begin n_hdi[t] = 0; n_vhd[t] = 0; n_raw_front[t] = 0; n_raw_tail[t] = 0; end
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
    for (m = 0; m < MOUNTS; m = m + 1) begin
      u  = rr(2);
      mb = u * 256;
      make_image;
      @(negedge clk);
      if (rr(8) == 0) for (t = 0; t < 256; t = t + 1) begin
        fsec[256 - mb + t] = fsec[mb + t];
        tsec[256 - mb + t] = tsec[mb + t];
      end
      if (rr(8) == 0) mount(2'b11, new_size);
      else mount(2'b01 << u, (rr(40) == 0) ? 64'd0 : (rr(60) == 0 ? 64'd100 : new_size));
      case (rr(10))
        0: begin repeat (rr(500)) @(negedge clk); mount(2'b01 << rr(2), new_size + 64'd512); end
        1: begin repeat (rr(500)) @(negedge clk); rst_n = 0; repeat (1 + rr(3)) @(negedge clk); rst_n = 1; end
        2: begin repeat (rr(500)) @(negedge clk); mount(2'b01 << rr(2), 64'd0); end
        3: begin repeat (rr(500)) @(negedge clk);
                 ata_reset = 1; repeat (1 + rr(3)) @(negedge clk); ata_reset = 0; end
        default: ;
      endcase
      for (t = 0; t < 3; t = t + 1) begin
        repeat (20 + rr(150)) @(negedge clk);
        rnd(v);
        req_unit = rr(2) != 0;
        for (g = 0; owed && g < 20000; g = g + 1) @(negedge clk);
        // pc9821_ata's range check: only a sector below the unit's capacity is requested.
        req_lba  = (req_unit ? d_capacity1 : d_capacity) == 32'd0 ? 32'd0 : v % (req_unit ? d_capacity1 : d_capacity);
        if (!owed && (req_unit ? d_capacity1 : d_capacity) != 32'd0) begin
          if (rr(2) == 0) req_read = 1; else req_write = 1;
          @(negedge clk);
          req_read = 0; req_write = 0;
        end
      end
      repeat (900) @(negedge clk);
    end
    repeat (50) @(negedge clk);
    for (u = 0; u < 2; u = u + 1) begin
      $display("  drive %0d verdicts: hdi=%0d vhd=%0d raw-after-front=%0d raw-after-tail=%0d",
               u, n_hdi[u], n_vhd[u], n_raw_front[u], n_raw_tail[u]);
      if (n_hdi[u] < 100 || n_vhd[u] < 100 || n_raw_front[u] < 50 || n_raw_tail[u] < 100) begin
        $display("    vacuous");
        errors = errors + 1;
      end
    end
    if (errors == 0) begin
      $display("TB_PC9821_HDD_IMAGE_EQUIV: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_HDD_IMAGE_EQUIV: FAIL (%0d errors)", errors);
  end

  initial begin
    #(10 * MOUNTS * 4000);
    $fatal(1, "TB_PC9821_HDD_IMAGE_EQUIV: TIMEOUT");
  end
endmodule
