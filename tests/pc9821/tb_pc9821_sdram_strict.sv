`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_STRICT:
// The platform's SDRAM controller, at the platform's OWN settings (ADQM=1 so the byte mask rides A11/A12, FAST_GRADE=0, a 128 MB module and GATHER_K=4), at EVERY preset clock - 90 MHz CL2 (base, the shipping build), 100 MHz CL3 (mediumoc) and 120 MHz CL3 (heavyoc) - and at 50 MHz CL2 (the integrated boot tier's clock, where tWR is one clock and a store's tDAL three), one rig per clock running the same program, the 90 MHz one with the module size arriving from the HPS only after the controller's power-up init has finished (so the second chip must have been initialised without it) - is driven against the MiSTer community's STRICT XSDS module model set to the -7 speed grade (the slowest part of the supported set, AS4C32M16SB datasheet Rev 1.4 Table 16: tRCD/tRP 21, tRC/tRFC 63, tRRD/tMRD/tWR 14, tRAS 42 ns), with CKE tied to VCC and DQML/DQMH strapped to A11/A12, and the MODULE ITSELF is the judge: every command it sees is decoded against the CONTROLLER_GUIDE's protocol and AC-timing rules plus the model's local checks (tMRD to any command, tRAS for both auto-precharge forms with no tRAS lockout, tRP before AUTO REFRESH, tCK at the programmed CAS latency), every AUTO REFRESH is recorded per chip, and a single violation anywhere in the run fails this bench through the model's own error count rather than through anything this bench believes. The traffic is a real one: the power-up hold the model requires, a dword write/read-back walk across BOTH chips and across rows and banks, byte-masked writes (the mask-on-address path the XSDS board forces), a burst read spanning a row boundary, a port-0 gather session, a store and a gather session whose byte enables are all 0 (each must write nothing and still close its row before the next ACT to that bank), and bursts across the 64 MB chip boundary (a 4-dword and a 15-dword read and a two-word write that start in chip 0's last row and continue in chip 1's first, every word checked against single-dword writes and against distinct data at chip 0's first row, so a second segment on the wrong chip select reads or writes the wrong word). The module is clocked the MiSTer way - by the forwarded SDRAM_CLK, lagging the controller clock by the pin-clock lead the configuration's STA I/O model implies, with read data returning through the FPGA's I/O path - so the controller's DQ capture register samples the module where the fit's STA places that capture, about 1 ns before the module's CAS-latency edge. Each chip's AUTO REFRESH commands, read off the module's own pins (RAS#/CAS#/WE# = 0/0/1, the chip by Cs1_n), arrive at least twice in the run and never more than 64 ms / 8192 = 7812.5 ns apart (nor that long before the run ends; on the late-size rig chip 1 is counted from the moment the size names it, since nothing can address it before), since the model only warns on tREFI. The run ends with the longest accesses, 15-dword reads whose first row holds one dword, accepted on every clock around a due refresh, alone and with a second one waiting (FAIL-FIRST: the old margin let the gap reach 7840 ns).
// Judge: the MiSTer community XSDS module model (xsds_128mbyte_sdram_model.sv, CONTROLLER_GUIDE rules) at the -7 grade, AS4C32M16SB datasheet Rev 1.4 Table 16.

`default_nettype none

module tb_pc9821_sdram_strict_rig #(
  parameter  integer FREQ         = 90_000_000,
  parameter  bit     SIZE_LATE    = 1'b0,
  parameter  integer DBG_CL       = 0,
  parameter  integer DBG_TRCD_TRP = 0,
  parameter  integer MODEL_GRADE  = 7
);
  localparam real    TCK_NS = 1e9 / FREQ;
  localparam integer POWERUP_CYCLES = (FREQ / 1_000_000) * 230;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  // Pin clock and read return: SDRAM_CLK is a forwarded, phase-shifted copy (Genesis_MiSTer rtl/sdram.sv:248-249), read data returns through dq_r (sys/sys.tcl:97 `FAST_INPUT_REGISTER ON -to SDRAM_DQ[*]`); PIN_LEAD and DQ_RETURN from tools/fit/profile_gen.py IO_MODEL.
  parameter  integer PIN_LEAD_PS  = -1;
  parameter  integer DQ_RETURN_PS = 4704;
  localparam real    PIN_LEAD_NS  = (PIN_LEAD_PS >= 0)      ? PIN_LEAD_PS / 1000.0
                                  : (FREQ == 120_000_000)   ? 3.546
                                  : (FREQ == 100_000_000)   ? 6.046
                                  :                           TCK_NS - 3.743;
  localparam real    DQ_RETURN_NS = DQ_RETURN_PS / 1000.0;

  reg sdram_clk = 1'b0;
  initial begin
    #(PIN_LEAD_NS);
    forever #(TCK_NS / 2.0) sdram_clk = ~sdram_clk;
  end

  reg resetn          = 1'b0;
  reg nce             = 1'b0;
  reg refresh_allowed = 1'b1;
  reg  [1:0] sdram_size = SIZE_LATE ? 2'd0 : 2'd3;
  wire busy;

  wire [15:0] SDRAM_DQ;
  wire [15:0] MODULE_DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_DQM;
  wire  [1:0] SDRAM_BA;
  wire        SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_CKE;
  wire        SDRAM_nCS;

  integer errors = 0;
  integer checks = 0;
  bit     done   = 1'b0;

  // ==== DUT ====
  reg         valid0 = 1'b0;
  wire        ready0;
  reg         wr0    = 1'b0;
  reg  [26:0] addr0  = 27'd0;
  reg  [31:0] din0   = 32'd0;
  reg  [31:0] din0_hi = 32'd0;
  reg         gath0  = 1'b0;
  reg [440:0] gath0_extra = 441'd0;
  wire [31:0] dout0;
  wire        resp_valid0, burst_done0;
  reg   [3:0] be0 = 4'hF;
  reg   [3:0] burst_cnt0 = 4'd1;

  reg         valid1 = 1'b0, valid2 = 1'b0, valid3 = 1'b0;
  wire        ready1, ready2, ready3;
  reg         wr1 = 1'b0, wr2 = 1'b0, wr3 = 1'b0;
  reg  [26:0] addr1 = 27'd0, addr2 = 27'd0, addr3 = 27'd0;
  reg  [31:0] din1 = 32'd0, din2 = 32'd0, din3 = 32'd0;
  wire [31:0] dout1, dout2, dout3;
  reg   [3:0] be1 = 4'hF, be2 = 4'hF, be3 = 4'hF;
  wire        resp_valid1, resp_valid2, resp_valid3;
  reg   [3:0] burst_cnt1 = 4'd1, burst_cnt2 = 4'd1, burst_cnt3 = 4'd1;
  wire        burst_done1, burst_done2, burst_done3;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] dq_cap_seen = dut.g_dq_ddio.dq_cap_h;
  wire  [2:0] cmd_cell_seen = dut.g_out_ddio.cmd_cell;
  /* verilator lint_on UNUSEDSIGNAL */

  sdram #(
      .SYS_CLOCK_HZ(FREQ), .ADQM(1'b1), .FAST_GRADE(1'b0),
      .GATHER_K(4),
      .DQ_IN_DDIO(1'b1),
      .OUT_DDIO(1'b1),
      .DBG_CL(DBG_CL),
      .DBG_TRCD_TRP(DBG_TRCD_TRP)
  ) dut (
      .SDRAM_DQ(SDRAM_DQ), .SDRAM_A(SDRAM_A), .SDRAM_DQM(SDRAM_DQM), .SDRAM_BA(SDRAM_BA),
      .SDRAM_nWE(SDRAM_nWE), .SDRAM_nRAS(SDRAM_nRAS), .SDRAM_nCAS(SDRAM_nCAS),
      .SDRAM_nCS(SDRAM_nCS), .SDRAM_CKE(SDRAM_CKE),
      .clk(clk), .resetn(resetn), .nce(nce), .refresh_allowed(refresh_allowed), .busy(busy),
      .sdram_size(sdram_size),
      .valid0(valid0), .ready0(ready0), .wr0(wr0), .addr0(addr0), .din0(din0),
      .din0_hi(din0_hi), .gath0(gath0), .gath0_extra(gath0_extra),
      .dout0(dout0), .be0(be0), .resp_valid0(resp_valid0),
      .burst_cnt0(burst_cnt0), .burst_done0(burst_done0),
      .valid1(valid1), .ready1(ready1), .wr1(wr1), .addr1(addr1), .din1(din1), .dout1(dout1),
      .be1(be1), .resp_valid1(resp_valid1), .burst_cnt1(burst_cnt1), .burst_done1(burst_done1),
      .valid2(valid2), .ready2(ready2), .wr2(wr2), .addr2(addr2), .din2(din2), .dout2(dout2),
      .be2(be2), .resp_valid2(resp_valid2), .burst_cnt2(burst_cnt2), .burst_done2(burst_done2),
      .valid3(valid3), .ready3(ready3), .wr3(wr3), .addr3(addr3), .din3(din3), .dout3(dout3),
      .be3(be3), .resp_valid3(resp_valid3), .burst_cnt3(burst_cnt3), .burst_done3(burst_done3)
  );

  // Requirement: 8192 AUTO REFRESH per chip per 64 ms (xsds_128mbyte_sdram_model.sv:39 "Each chip independently requires 8192 AUTO REFRESH commands per 64 ms", AS4C32M16SB datasheet); Cs1_n picks the chip (xsds_128mbyte_sdram_model.sv:30 "Cs1_n IS the high chip-select bit").
  localparam real T_REF_INTERVAL_NS = 64_000_000.0 / 8192.0;
  realtime ref_last [0:1];
  realtime ref_maxgap [0:1];
  integer  ref_count [0:1];
  initial begin
    ref_count[0] = 0; ref_count[1] = 0;
    ref_maxgap[0] = 0.0; ref_maxgap[1] = 0.0;
  end
  always @(posedge sdram_clk)
    if (!SDRAM_nRAS && !SDRAM_nCAS && SDRAM_nWE) begin
      if (ref_count[SDRAM_nCS] != 0 && ($realtime - ref_last[SDRAM_nCS]) > ref_maxgap[SDRAM_nCS])
        ref_maxgap[SDRAM_nCS] = $realtime - ref_last[SDRAM_nCS];
      ref_last[SDRAM_nCS] = $realtime;
      ref_count[SDRAM_nCS] = ref_count[SDRAM_nCS] + 1;
    end

  // Power-up DQM check (AS4C32M16SB Rev 1.4 Note 11): DQM (A[12:11] and SDRAM_DQM) must be high
  // on every power-up NOP edge before the first non-NOP command (PRECHARGE ALL).
  reg     first_cmd_seen = 1'b0;
  integer dqm_low_nops   = 0;
  integer wb_late_oe     = 0;
  always @(posedge sdram_clk) begin
    if (!first_cmd_seen) begin
      if ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} != 3'b111)
        first_cmd_seen <= 1'b1;
      else if ((SDRAM_A[12:11] !== 2'b11) || (SDRAM_DQM !== 2'b11))
        dqm_low_nops <= dqm_low_nops + 1;
    end
  end
  // WRITE_BURST must release DQ immediately after its last write half, not hold it through tDAL or
  // across WRITE_BURST_ACT.
  always @(posedge clk) begin
    if (resetn && (((dut.state == 4'd10) && !dut.dq_oen) ||
        ((dut.state == 4'd9) && (dut.cycle > ({1'b0, dut.T_RCD} + {2'b0, dut.wr_seg_h})) && !dut.dq_oen)))
      wb_late_oe <= wb_late_oe + 1;
  end

  // The board straps DQML/DQMH to A11/A12, so the model has no DQM port.
  xsds_128mbyte_sdram_model #(
      .DEBUG(1'b0), .STRICT_TIMING(1'b1), .WARN_TREFI(1'b1), .INIT_UNWRITTEN_TO_X(1'b0),
      .GRADE(MODEL_GRADE)
  ) model (
      .Clk(sdram_clk), .Cs1_n(SDRAM_nCS), .Ras_n(SDRAM_nRAS), .Cas_n(SDRAM_nCAS), .We_n(SDRAM_nWE),
      .Ba(SDRAM_BA), .Addr(SDRAM_A), .Dq(MODULE_DQ)
  );

  assign MODULE_DQ = dut.dq_oen ? 16'hzzzz : dut.dq_out;
  wire        module_oe = model.u_chip0.dq_oe | model.u_chip1.dq_oe;
  reg  [15:0] ret_dq = 16'h0000;
  reg         ret_oe = 1'b0;
  typedef struct { realtime t; logic [15:0] v; logic oe; } dq_ev_t;
  dq_ev_t dq_line [$];
  always @(MODULE_DQ or module_oe) dq_line.push_back('{$realtime + DQ_RETURN_NS, MODULE_DQ, module_oe});
  initial forever begin
    wait (dq_line.size() != 0);
    if (dq_line[0].t > $realtime) #(dq_line[0].t - $realtime);
    ret_dq = dq_line[0].v;
    ret_oe = dq_line[0].oe;
    void'(dq_line.pop_front());
  end
  assign SDRAM_DQ = (ret_oe && dut.dq_oen) ? ret_dq : 16'hzzzz;

  // ==== STIMULUS ====
  task automatic settle(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(negedge clk);
    end
  endtask

  task automatic wr_dword(input [26:0] a, input [31:0] d, input [3:0] be);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; din0 = d; be0 = be; wr0 = 1'b1; burst_cnt0 = 4'd1; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 5000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_STRICT: no accept for the write at %07x (%0d MHz)", a, FREQ / 1_000_000);
      @(negedge clk);
      valid0 = 1'b0; wr0 = 1'b0;
      settle(8);
    end
  endtask

  task automatic wr_pair(input [26:0] a, input [31:0] d0, input [31:0] d1);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; din0 = d0; din0_hi = d1; be0 = 4'hF; wr0 = 1'b1; burst_cnt0 = 4'd2; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 5000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_STRICT: no accept for the pair at %07x (%0d MHz)", a, FREQ / 1_000_000);
      @(negedge clk);
      valid0 = 1'b0; wr0 = 1'b0; burst_cnt0 = 4'd1;
      settle(12);
    end
  endtask

  reg [31:0] rbuf [0:15];
  task automatic rd_burst(input [26:0] a, input [3:0] n);
    integer g;
    integer got;
    begin
      @(negedge clk);
      addr0 = a; be0 = 4'hF; wr0 = 1'b0; burst_cnt0 = n; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 5000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_STRICT: no accept for the read at %07x (%0d MHz)", a, FREQ / 1_000_000);
      @(negedge clk);
      valid0 = 1'b0;
      got = 0;
      for (g = 0; g < 16; g = g + 1) rbuf[g] = 32'h0;
      g = 0;
      while ((got < n) && (g < 8000)) begin
        @(negedge clk);
        if (resp_valid0) begin
          rbuf[got] = dout0;
          got = got + 1;
        end
        g = g + 1;
      end
      if (got < n)
        $fatal(1, "TB_PC9821_SDRAM_STRICT: read of %0d word(s) at %07x returned only %0d (%0d MHz)", n, a, got, FREQ / 1_000_000);
      g = 0;
      while (!burst_done0 && g < 8000) begin @(negedge clk); g = g + 1; end
      settle(4);
    end
  endtask

  task automatic rd_dwords(input [26:0] a, input [3:0] n, output [31:0] w0, output [31:0] w1);
    begin
      rd_burst(a, n);
      w0 = rbuf[0];
      w1 = rbuf[1];
    end
  endtask

  task automatic chk32(input [31:0] got, input [31:0] want, input [8*100-1:0] tag);
    begin
      checks = checks + 1;
      if (got !== want) begin
        $display("FAIL %0s (%0d MHz): got %08x, want %08x", tag, FREQ / 1_000_000, got, want);
        errors = errors + 1;
      end
    end
  endtask

  localparam integer GENT_W = 27 + 32 + 4;
  task automatic gather_write(input [26:0] a, input [31:0] d0, input [3:0] be_a,
                              input [31:0] d1, input [3:0] be_b);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; din0 = d0; be0 = be_a;
      gath0_extra = 441'd0;
      gath0_extra[0 +: GENT_W] = {a + 27'd4, d1, be_b};
      wr0 = 1'b1; burst_cnt0 = 4'd2; gath0 = 1'b1;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 5000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_STRICT: no accept for the gather at %07x (%0d MHz)", a, FREQ / 1_000_000);
      @(negedge clk);
      valid0 = 1'b0; wr0 = 1'b0; gath0 = 1'b0;
      settle(40);
    end
  endtask

  reg [31:0] r0, r1;
  integer i;
  integer g;

  // ==== CHECKS ====
  task automatic run();
    begin
    settle(POWERUP_CYCLES);
    resetn = 1'b1;
    settle(POWERUP_CYCLES + 4000);
    g = 0;
    while (busy && g < 100_000) begin @(negedge clk); g = g + 1; end
    if (busy) $fatal(1, "TB_PC9821_SDRAM_STRICT: the controller never left its power-up init (%0d MHz)", FREQ / 1_000_000);
    if (SIZE_LATE) begin
      settle(50);
      sdram_size = 2'd3;
      ref_count[1] = 1; ref_maxgap[1] = 0.0; ref_last[1] = $realtime;
      settle(4);
    end

    for (i = 0; i < 16; i = i + 1) begin
      wr_dword(27'(27'h000_1000 + (i * 27'h0100)), 32'hA5A5_0000 + i, 4'hF);
      rd_dwords(27'(27'h000_1000 + (i * 27'h0100)), 4'd1, r0, r1);
      chk32(r0, 32'hA5A5_0000 + i, "chip 0 dword walk");
    end
    for (i = 0; i < 16; i = i + 1) begin
      wr_dword(27'(27'h400_1000 + (i * 27'h0100)), 32'h5A5A_0000 + i, 4'hF);
      rd_dwords(27'(27'h400_1000 + (i * 27'h0100)), 4'd1, r0, r1);
      chk32(r0, 32'h5A5A_0000 + i, "chip 1 dword walk");
    end

    wr_dword(27'h000_8000, 32'h1122_3344, 4'hF);
    wr_dword(27'h000_8000, 32'h0000_AA00, 4'b0010);
    rd_dwords(27'h000_8000, 4'd1, r0, r1);
    chk32(r0, 32'h1122_AA44, "byte-masked write keeps its neighbours");

    wr_dword(27'h000_9000, 32'hDEAD_BEEF, 4'hF);
    wr_dword(27'h000_9004, 32'hFEED_FACE, 4'hF);
    rd_dwords(27'h000_9000, 4'd2, r0, r1);
    chk32(r0, 32'hDEAD_BEEF, "burst read word 0");
    chk32(r1, 32'hFEED_FACE, "burst read word 1");

    wr_dword(27'h000_A000, 32'hFFFF_FFFF, 4'hF);
    wr_dword(27'h000_A004, 32'hFFFF_FFFF, 4'hF);
    gather_write(27'h000_A000, 32'h0000_0011, 4'b0001, 32'h0022_0000, 4'b0100);
    rd_dwords(27'h000_A000, 4'd2, r0, r1);
    chk32(r0, 32'hFFFF_FF11, "gather entry 0 (byte 0 only)");
    chk32(r1, 32'hFF22_FFFF, "gather entry 1 (byte 2 only)");

    wr_dword(27'h000_8000, 32'hFFFF_FFFF, 4'b0000);
    rd_dwords(27'h000_8800, 4'd1, r0, r1);
    rd_dwords(27'h000_8000, 4'd1, r0, r1);
    chk32(r0, 32'h1122_AA44, "a store with no byte enabled writes nothing");
    gather_write(27'h000_A000, 32'h0000_0000, 4'b0000, 32'h0000_0000, 4'b0000);
    rd_dwords(27'h000_A800, 4'd1, r0, r1);
    rd_dwords(27'h000_A000, 4'd2, r0, r1);
    chk32(r0, 32'hFFFF_FF11, "an all-masked gather writes nothing (entry 0)");
    chk32(r1, 32'hFF22_FFFF, "an all-masked gather writes nothing (entry 1)");

    for (i = 0; i < 12; i = i + 1) begin
      wr_dword(27'(27'h000_0000 + i * 4), 32'h0C00_0000 + i, 4'hF);
      wr_dword(27'(27'h400_0000 + i * 4), 32'hC1C1_0000 + i, 4'hF);
    end
    for (i = 0; i < 4; i = i + 1)
      wr_dword(27'(27'h3FF_FFF0 + i * 4), 32'hC0C0_FF00 + i, 4'hF);
    rd_burst(27'h3FF_FFF8, 4'd4);
    chk32(rbuf[0], 32'hC0C0_FF02, "chip-boundary 4-dword read, word 0 (chip 0)");
    chk32(rbuf[1], 32'hC0C0_FF03, "chip-boundary 4-dword read, word 1 (chip 0)");
    chk32(rbuf[2], 32'hC1C1_0000, "chip-boundary 4-dword read, word 2 (chip 1)");
    chk32(rbuf[3], 32'hC1C1_0001, "chip-boundary 4-dword read, word 3 (chip 1)");
    rd_burst(27'h3FF_FFF0, 4'd15);
    for (i = 0; i < 4; i = i + 1)
      chk32(rbuf[i], 32'hC0C0_FF00 + i, "chip-boundary 15-dword read, chip 0 part");
    for (i = 4; i < 15; i = i + 1)
      chk32(rbuf[i], 32'hC1C1_0000 + (i - 4), "chip-boundary 15-dword read, chip 1 part");
    wr_pair(27'h3FF_FFFC, 32'hB0B0_0001, 32'hB1B1_0002);
    rd_dwords(27'h3FF_FFFC, 4'd1, r0, r1);
    chk32(r0, 32'hB0B0_0001, "chip-boundary pair, word 0 (chip 0)");
    rd_dwords(27'h400_0000, 4'd1, r0, r1);
    chk32(r0, 32'hB1B1_0002, "chip-boundary pair, word 1 (chip 1)");
    rd_dwords(27'h000_0000, 4'd1, r0, r1);
    chk32(r0, 32'h0C00_0000, "chip-boundary pair left chip 0's row 0 alone");

    for (i = 0; i < 400; i = i + 1) begin
      @(negedge clk);
      valid0 = 1'b1; wr0 = 1'b0; addr0 = 27'(27'h000_2000 + (i & 27'h3F) * 27'h40);
      burst_cnt0 = 4'd15; be0 = 4'hF; gath0 = 1'b0;
      valid1 = 1'b1; wr1 = 1'b1; addr1 = 27'(27'h000_C000 + (i & 27'h3F) * 27'h40);
      din1 = 32'hC0DE_0000 + i; be1 = 4'b0101; burst_cnt1 = 4'd1;
      valid2 = 1'b1; wr2 = 1'b1; addr2 = 27'(27'h000_E000 + (i & 27'h1F) * 27'h40);
      din2 = 32'h0000_5A00; be2 = 4'b0010; burst_cnt2 = 4'd1; gath0 = 1'b0;
      gath0_extra = 441'd0;
      gath0_extra[0 +: GENT_W] = {27'(27'h000_E000 + (i & 27'h1F) * 27'h40 + 27'h4), 32'h0000_00A5, 4'b1000};
      valid3 = 1'b1; wr3 = 1'b0; addr3 = 27'(27'h400_3000 + (i & 27'h3F) * 27'h20);
      burst_cnt3 = 4'd2; be3 = 4'hF;
      for (g = 0; g < 400; g = g + 1) begin
        @(negedge clk);
        if (ready0) valid0 = 1'b0;
        if (ready1) valid1 = 1'b0;
        if (ready2) valid2 = 1'b0;
        if (ready3) valid3 = 1'b0;
        if (!valid0 && !valid1 && !valid2 && !valid3) g = 400;
      end
      valid0 = 1'b0; valid1 = 1'b0; valid2 = 1'b0; valid3 = 1'b0;
      wr1 = 1'b0; wr2 = 1'b0;
      settle(60);
    end
    // The longest accesses, accepted on every clock around the one where the next refresh comes due: a 15-dword read whose
    // first row holds one dword, alone and with a second one waiting on another port and bank.
    for (i = 0; i < 48; i = i + 1) begin
      g = ref_count[0];
      while (ref_count[0] == g) @(negedge clk);
      settle(FREQ / 128_000 - 85 + (i % 24) * 2 + (i / 24));
      addr0 = 27'h000_27FC; be0 = 4'hF; wr0 = 1'b0; burst_cnt0 = 4'd15; gath0 = 1'b0; valid0 = 1'b1;
      addr1 = 27'h000_57FC; be1 = 4'hF; wr1 = 1'b0; burst_cnt1 = 4'd15; valid1 = (i % 2) == 1;
      while (valid0 || valid1) begin
        @(negedge clk);
        if (ready0) valid0 = 1'b0;
        if (ready1) valid1 = 1'b0;
      end
      settle(60);
    end
    burst_cnt0 = 4'd1; burst_cnt1 = 4'd1;

    checks = checks + 1;
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    if (busy) begin
      $display("FAIL contention (%0d MHz): the controller is still busy 200 clocks after the load drained", FREQ / 1_000_000);
      errors = errors + 1;
    end

    for (i = 0; i < 2; i = i + 1) begin
      checks = checks + 1;
      if (ref_count[i] < 2) begin
        $display("FAIL refresh (%0d MHz): chip %0d saw %0d AUTO REFRESH command(s) in the run", FREQ / 1_000_000, i, ref_count[i]);
        errors = errors + 1;
      end else if (ref_maxgap[i] > T_REF_INTERVAL_NS || ($realtime - ref_last[i]) > T_REF_INTERVAL_NS) begin
        $display("FAIL refresh (%0d MHz): chip %0d's AUTO REFRESH gap %0.1f ns (to the end %0.1f ns) exceeds 64 ms / 8192 = %0.1f ns",
                 FREQ / 1_000_000, i, ref_maxgap[i], $realtime - ref_last[i], T_REF_INTERVAL_NS);
        errors = errors + 1;
      end else
        $display("NOTE sdram_strict %0d MHz: chip %0d: %0d AUTO REFRESH, widest gap %0.1f ns", FREQ / 1_000_000, i, ref_count[i], ref_maxgap[i]);
    end

    checks = checks + 1;
    if (dqm_low_nops != 0) begin
      $display("FAIL power-up DQM (%0d MHz): DQM was not 11 on %0d power-up NOP edge(s)", FREQ / 1_000_000, dqm_low_nops);
      errors = errors + 1;
    end
    checks = checks + 1;
    if (wb_late_oe != 0) begin
      $display("FAIL WRITE_BURST DQ release (%0d MHz): dq_oen stayed low for %0d cycle(s) after the last write half", FREQ / 1_000_000, wb_late_oe);
      errors = errors + 1;
    end
    checks = checks + 1;
    if (model.module_error_count() != 0) begin
      $display("FAIL (%0d MHz): the strict XSDS model recorded %0d protocol/timing violation(s)", FREQ / 1_000_000, model.module_error_count());
      errors = errors + 1;
    end
    $display("TB_PC9821_SDRAM_STRICT %0d MHz (CL%0d grade-%0d): %0d check(s), %0d mismatch(es), model violations %0d",
             FREQ / 1_000_000, (DBG_CL != 0) ? DBG_CL : ((FREQ < 100_000_000) ? 2 : 3), MODEL_GRADE,
             checks, errors, model.module_error_count());
    done = 1'b1;
    end
  endtask
endmodule

module tb_pc9821_sdram_strict;
  // ==== DUT ====
  tb_pc9821_sdram_strict_rig #(.FREQ(90_000_000), .SIZE_LATE(1'b1)) r90 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(95_000_000)) r95 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(100_000_000)) r100 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(100_000_000), .DBG_CL(2), .DBG_TRCD_TRP(0), .MODEL_GRADE(7)) r100_cl2 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(100_000_000), .DBG_CL(2), .DBG_TRCD_TRP(2), .MODEL_GRADE(6)) r100_cl2_g6 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(120_000_000)) r120 ();
  tb_pc9821_sdram_strict_rig #(.FREQ(50_000_000))  r50 ();

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_SDRAM_STRICT: FAIL (watchdog; done 90=%0d 95=%0d 100=%0d 100cl2=%0d 100cl2g6=%0d 120=%0d 50=%0d)",
           r90.done, r95.done, r100.done, r100_cl2.done, r100_cl2_g6.done, r120.done, r50.done);
  end

  // ==== VERDICT ====
  initial begin
    fork
      r90.run();
      r95.run();
      r100.run();
      r100_cl2.run();
      r100_cl2_g6.run();
      r120.run();
      r50.run();
    join
    if (r90.done && r95.done && r100.done && r100_cl2.done && r100_cl2_g6.done && r120.done && r50.done &&
        (r90.errors == 0) && (r95.errors == 0) && (r100.errors == 0) && (r100_cl2.errors == 0) &&
        (r100_cl2_g6.errors == 0) && (r120.errors == 0) && (r50.errors == 0)) begin
      $display("TB_PC9821_SDRAM_STRICT: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_SDRAM_STRICT: FAIL (errors 90=%0d 95=%0d 100=%0d 100cl2=%0d 100cl2g6=%0d 120=%0d 50=%0d)",
             r90.errors, r95.errors, r100.errors, r100_cl2.errors, r100_cl2_g6.errors, r120.errors, r50.errors);
    end
  end

endmodule

`default_nettype wire
