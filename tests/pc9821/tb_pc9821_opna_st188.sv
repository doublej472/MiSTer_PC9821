`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_ST188: on the core's 86-board glue a 0x188 read returns in bits 6:2 those of the last byte read through 0x18A, as the real Xe10's XE10T /OPNA2 rows show, driven with the probe's own port sequences (tools/hwprobe/xe10t/sec_opna2.inc): IDC, after SSG 0x0B <- A5 is read back through 0x18A and 0x0B <- 00 written, the status reads 0x24 in bits 6:2 with 0xA460 bit 0 closed and open (docs/probes/XE10T-XE10-OPNA2.TXT `IDC b=0188 ext=0 ... wa5=A5 st=27`, `ext=1 ... wa5=A5 st=27`), and B2B_SSG, the status right after an unpolled 0x0B/0x0C write pair carries in bits 6:2 the trial before's 0x0C read-back (`B2B_SSG i=1 v1=12 v2=23 st=A3` after `r0c=22` ... `i=7 v1=18 v2=29 st=A9` after `r0c=28`), with each register reading back its value; and the Linux busybits rows (docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt, tools/xe10/snd86/scripts/busybits.py), from its set-up (0x100 <- 01, 00, 0x110 <- 80, 00, 0x108 <- FF): FFR, with the extension closed a 0x18A read the board answers FF for select 10, 11, 18, 22, 29 or B4 leaves bits 6:2 at the known byte's (24 or 58) while 0E and 0F's FF sets them to 7C; EXR, 0x18C reads BRDY (08) at idle with bit 6 the last read byte's (48 after the 0x108 read's FF), except the second 0x18C read of xsel=08, which the Xe10 gave as 08 after a cold power-on (`st18C=48,08`) and as 48 in the earlier warm take (`git show c5ae008c0:docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt` `st18C=48,48`), so either is accepted there (todo/audio/opna-busy-write-loss.md point 5); L3, with 0x100 = 00 every 0x108 read answers the byte last written (5A, 00, FF three times each); MSK, 0x110 <- 1C hides BRDY (40) and 0x110 <- 00 shows it (48); and a reset leaves the 0x108 latch, which the die model gives no reset (FAIL-FIRST: the core cleared it).
// ==== DUT ====

module tb_pc9821_opna_st188;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 1'b0;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait;
  wire       irq;
  wire signed [19:0] snd_l, snd_r;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr;
  wire  [7:0] ram_wdata;
  wire [15:0] ram_s_cur, ram_s_nxt;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(extend), .spb(1'b0),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(8'h00), .ram_rdy(1'b1), .ram_wr_room(1'b1),
    .ram_s_cur(ram_s_cur), .ram_s_nxt(ram_s_nxt),
    .ram_ready_next(1'b1), .ram_ready_start(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS: the probe's port helpers (sec_opna2.inc o2_wait, o2_put, o2_get) ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic o2_wait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  task automatic o2_put(input [7:0] r, input [7:0] d);
    begin
      o2_wait; p_out(16'h0188, r);
      o2_wait; p_out(16'h018A, d);
    end
  endtask
  task automatic o2_get(input [7:0] r, output [7:0] d);
    begin
      o2_wait; p_out(16'h0188, r);
      o2_wait; p_in(16'h018A, d);
    end
  endtask

  // ==== CHECKS ====
  // The machine's B2B_SSG st bytes, trials 1-7 (docs/probes/XE10T-XE10-OPNA2.TXT:421-427).
  function automatic [7:0] mach_b2b_st(input integer i);
    case (i)
      1, 2:    mach_b2b_st = 8'hA3;
      3, 4, 5: mach_b2b_st = 8'hA7;
      6:       mach_b2b_st = 8'hA5;
      default: mach_b2b_st = 8'hA9;
    endcase
  endfunction

  task automatic o2_xput(input [7:0] r, input [7:0] d);
    begin
      o2_wait; p_out(16'h018C, r);
      o2_wait; p_out(16'h018E, d);
    end
  endtask
  // busybits.py known(): SSG 0x0B <- A5 or 5A, read back through 0x18A, then 0x188 twice.
  task automatic bb_known(input integer k);
    reg [7:0] d;
    begin
      o2_put(8'h0B, (k % 2 == 0) ? 8'hA5 : 8'h5A);
      o2_get(8'h0B, d);
      p_in(16'h0188, d);
      p_in(16'h0188, d);
      o2_wait;
    end
  endtask

  // The Xe10's busybits rows (docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt), as {select, 0x18A byte, 0x188 byte}.
  function automatic [23:0] mach_ffr(input integer k);
    case (k)
      0: mach_ffr = 24'h00_00_00;   1: mach_ffr = 24'h07_3F_3C;   2: mach_ffr = 24'h0E_FF_7C;
      3: mach_ffr = 24'h0F_FF_7C;   4: mach_ffr = 24'h10_FF_24;   5: mach_ffr = 24'h11_FF_58;
      6: mach_ffr = 24'h18_FF_24;   7: mach_ffr = 24'h22_FF_58;   8: mach_ffr = 24'h29_FF_24;
      9: mach_ffr = 24'h30_30_30;  10: mach_ffr = 24'hB4_FF_24;  default: mach_ffr = 24'hFF_01_00;
    endcase
  endfunction
  // {select, 0x18E byte, first 0x188, first 0x18C, second 0x188, second 0x18C}
  function automatic [47:0] mach_exr(input integer k);
    case (k)
      0: mach_exr = 48'h00_00_00_08_08_08;   1: mach_exr = 48'h01_01_00_08_08_08;
      2: mach_exr = 48'h08_FF_7C_48_48_08;   3: mach_exr = 48'h0E_0E_0C_08_08_08;
      4: mach_exr = 48'h10_10_10_08_08_08;   default: mach_exr = 48'h29_29_28_08_08_08;
    endcase
  endfunction
  // The second 0x18C read of the earlier warm take, where it differs (c5ae008c0 `xsel=08 ... st18C=48,48`).
  function automatic [7:0] mach_exr_e2_take1(input integer k);
    reg [47:0] r;
    begin
      r = mach_exr(k);
      mach_exr_e2_take1 = (k == 2) ? 8'h48 : r[7:0];
    end
  endfunction

  reg [7:0]  v, st, r0b, r0c, a, s1, e1, s2, e2;
  reg [23:0] f;
  reg [47:0] x;
  integer    ext, i;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    // ==== IDC (o2_idc), closed then open ====
    for (ext = 0; ext < 2; ext = ext + 1) begin
      extend = (ext != 0);
      repeat (4) @(negedge clk);
      o2_get(8'hFF, v);
      p_in(16'h018A, v);
      o2_get(8'h0E, v);
      o2_get(8'h0F, v);
      o2_get(8'h10, v);
      o2_get(8'h20, v);
      o2_put(8'h0B, 8'h5A);
      o2_get(8'h0B, v);
      o2_put(8'h0B, 8'hA5);
      o2_get(8'h0B, v);
      if (v !== 8'hA5) fail("IDC: SSG 0x0B does not read back A5");
      o2_put(8'h0B, 8'h00);
      o2_wait;
      p_in(16'h0188, st);
      $display("  IDC ext=%0d st=%02x (machine 27)", ext, st);
      if ((st & 8'h7C) !== (8'h27 & 8'h7C))
        fail((ext != 0) ? "IDC ext=1: 0x188 bits 6:2 are not the machine's (wa5=A5 st=27)"
                 : "IDC ext=0: 0x188 bits 6:2 are not the machine's (wa5=A5 st=27)");
    end

    // ==== B2B_SSG (o2_b2b), extension open ====
    for (i = 0; i < 8; i = i + 1) begin
      o2_put(8'h0B, 8'h00);
      o2_put(8'h0C, 8'h00);
      o2_wait;
      p_out(16'h0188, 8'h0B);
      p_out(16'h018A, 8'h11 + i[7:0]);
      p_out(16'h0188, 8'h0C);
      p_out(16'h018A, 8'h22 + i[7:0]);
      p_in(16'h0188, st);
      o2_get(8'h0B, r0b);
      o2_get(8'h0C, r0c);
      $display("  B2B_SSG i=%0d st=%02x r0b=%02x r0c=%02x", i, st, r0b, r0c);
      if (r0b !== 8'h11 + i[7:0] || r0c !== 8'h22 + i[7:0])
        fail("B2B_SSG: a register does not read back its value (machine r0b/r0c = v1/v2)");
      if (i >= 1 && ((st & 8'h7C) !== (mach_b2b_st(i) & 8'h7C)))
        fail("B2B_SSG: 0x188 bits 6:2 are not the machine's (the trial before's r0c)");
    end

    // ==== busybits set-up (extension open) ====
    extend = 1'b1;
    repeat (4) @(negedge clk);
    o2_put(8'h07, 8'h3F);
    o2_xput(8'h00, 8'h01); o2_xput(8'h00, 8'h00);
    o2_xput(8'h10, 8'h80); o2_xput(8'h10, 8'h00);
    o2_xput(8'h08, 8'hFF);

    // ==== busybits FFR: extension closed, each select's 0x18A read, then 0x188 ====
    extend = 1'b0;
    repeat (4) @(negedge clk);
    for (i = 0; i < 12; i = i + 1) begin
      f = mach_ffr(i);
      bb_known(i);
      p_out(16'h0188, f[23:16]);
      p_in(16'h018A, a);
      p_in(16'h0188, s1);
      p_in(16'h0188, s2);
      $display("  FFR sel=%02x 18A=%02x st=%02x,%02x (machine %02x %02x)", f[23:16], a, s1, s2, f[15:8], f[7:0]);
      if (a !== f[15:8]) fail("FFR: the 0x18A byte is not the machine's");
      if (s1 !== f[7:0] || s2 !== f[7:0]) fail("FFR: 0x188 after the select's read is not the machine's");
    end

    // ==== busybits EXR: extension open, a 0x18E read, then 0x188 and 0x18C twice ====
    extend = 1'b1;
    repeat (4) @(negedge clk);
    for (i = 0; i < 6; i = i + 1) begin
      x = mach_exr(i);
      bb_known(i);
      p_out(16'h018C, x[47:40]);
      p_in(16'h018E, a);
      p_in(16'h0188, s1); p_in(16'h018C, e1);
      p_in(16'h0188, s2); p_in(16'h018C, e2);
      $display("  EXR xsel=%02x 18E=%02x st188=%02x,%02x st18C=%02x,%02x (machine %02x %02x,%02x %02x,%02x)",
               x[47:40], a, s1, s2, e1, e2, x[39:32], x[31:24], x[15:8], x[23:16], x[7:0]);
      if (a !== x[39:32]) fail("EXR: the 0x18E byte is not the machine's");
      if (s1 !== x[31:24] || s2 !== x[15:8]) fail("EXR: a 0x188 byte is not the machine's");
      if (e1 !== x[23:16] || (e2 !== x[7:0] && e2 !== mach_exr_e2_take1(i)))
        fail("EXR: a 0x18C byte is not the machine's (BRDY, bit 6)");
    end

    // ==== busybits L3: 0x100 = 00, 0x108 <- W, three 0x108 reads ====
    for (i = 0; i < 3; i = i + 1) begin
      v = (i == 0) ? 8'h5A : (i == 1) ? 8'h00 : 8'hFF;
      o2_xput(8'h08, v);
      o2_wait;
      p_out(16'h018C, 8'h08);
      p_in(16'h018E, s1); p_in(16'h018E, s2); p_in(16'h018E, a);
      $display("  L3 w=%02x 18E=%02x,%02x,%02x (machine the byte written)", v, s1, s2, a);
      if (s1 !== v || s2 !== v || a !== v) fail("L3: a 0x108 read is not the byte last written");
    end

    // ==== busybits MSK: 0x110 <- 1C, then 00 ====
    for (i = 0; i < 2; i = i + 1) begin
      o2_xput(8'h10, (i == 0) ? 8'h1C : 8'h00);
      o2_wait;
      p_in(16'h018C, e1); p_in(16'h018C, e2);
      $display("  MSK m=%s 18C=%02x,%02x (machine %s)", (i == 0) ? "1C" : "00", e1, e2, (i == 0) ? "40,40" : "48,48");
      if (e1 !== ((i == 0) ? 8'h40 : 8'h48) || e2 !== e1) fail("MSK: 0x18C is not the machine's");
    end

    // ==== L3 across a reset: the die's latch has no reset term (YM2608-LLE fmopna_impl.c:4011-4022 `if (write8 ||
    // w25)` is its only load), so the byte written before the reset still answers. No capture covers it. ====
    o2_xput(8'h08, 8'hC3);
    o2_wait;
    @(negedge clk); reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);
    p_out(16'h018C, 8'h08);
    p_in(16'h018E, a);
    $display("  L3 after a reset 18E=%02x (the die model: C3)", a);
    if (a !== 8'hC3) fail("L3: a reset cleared the 0x108 latch, which the die's has no reset for");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_ST188: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_ST188: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_OPNA_ST188: TIMEOUT");
  end

endmodule
