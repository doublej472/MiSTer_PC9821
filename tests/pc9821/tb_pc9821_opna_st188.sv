`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_ST188: on the core's 86-board glue a 0x188 read returns in bits 6:2 those of the last byte read through 0x18A, as the real Xe10's XE10T /OPNA2 rows show, driven with the probe's own port sequences (tools/hwprobe/xe10t/sec_opna2.inc): IDC, after SSG 0x0B <- A5 is read back through 0x18A and 0x0B <- 00 written, the status reads 0x24 in bits 6:2 with 0xA460 bit 0 closed and open (docs/probes/XE10T-XE10-OPNA2.TXT `IDC b=0188 ext=0 ... wa5=A5 st=27`, `ext=1 ... wa5=A5 st=27`), and B2B_SSG, the status right after an unpolled 0x0B/0x0C write pair carries in bits 6:2 the trial before's 0x0C read-back (`B2B_SSG i=1 v1=12 v2=23 st=A3` after `r0c=22` ... `i=7 v1=18 v2=29 st=A9` after `r0c=28`), with each register reading back its value.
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
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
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

  reg [7:0] v, st, r0b, r0c;
  integer   ext, i;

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
