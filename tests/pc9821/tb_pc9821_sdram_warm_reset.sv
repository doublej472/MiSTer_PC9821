`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_WARM_RESET: a platform reset that leaves the clock running (split_sdram_backend's warm_reset) never breaks the SDRAM's rules and never loses its contents. At 90 MHz CL2 in every geometry (32, 64 and 128 MB) with both DQM wirings (ADQM=1 and 0), and at 100 and 120 MHz CL3 on 128 MB, the reset's arrival is swept one clock at a time across single, partial, two-word and gather stores, bursts of reads with rows opened ahead, mixed traffic from all four requesters, and traffic that meets a due refresh, with holds from one clock to 130 us (past tRAS(max) and across many tREFI); it is required to have landed in every state the controller can be in. Judged: the strict XSDS module model at the -7 grade records no violation (tRAS(max) of 120 us among them); no chip waits more than 64 ms / 8192 between AUTO REFRESH commands, holds included; a store whose ready was seen is in the memory, whole, and one whose ready was not is absent, whole; no ready or response reaches a requester during the reset, nor after it for a request made before it; a request held through the reset is not served inside it; the first request afterwards is served without another 200 us wait and no second MODE REGISTER SET appears. A reset of both kinds then still gives the whole 200 us hold and power-up sequence.
// Judge: the MiSTer community XSDS module model (xsds_128mbyte_sdram_model.sv, CONTROLLER_GUIDE rules) at the -7 grade, AS4C32M16SB datasheet Rev 1.4 Table 16 and Note 11 (power-up sequence).

`default_nettype none

module tb_pc9821_sdram_warm_reset_rig #(
  parameter integer   FREQ = 90_000_000,
  parameter bit       ADQM = 1'b1,
  parameter bit [1:0] SIZE = 2'd3
);
  localparam real    TCK_NS = 1e9 / FREQ;
  localparam integer US     = FREQ / 1_000_000;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  // Pin clock and read return as tb_pc9821_sdram_strict.sv's rig sets them (tools/fit/profile_gen.py IO_MODEL).
  localparam real PIN_LEAD_NS  = (FREQ == 120_000_000) ? 3.546 : (FREQ == 100_000_000) ? 6.046 : TCK_NS - 3.743;
  localparam real DQ_RETURN_NS = 4.704;

  reg sdram_clk = 1'b0;
  initial begin
    #(PIN_LEAD_NS);
    forever #(TCK_NS / 2.0) sdram_clk = ~sdram_clk;
  end

  reg  cold = 1'b1;
  reg  warm = 1'b1;
  wire busy;

  wire [15:0] SDRAM_DQ, MODULE_DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_DQM, SDRAM_BA;
  wire        SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_CKE, SDRAM_nCS;

  integer errors = 0;
  integer checks = 0;
  bit     done   = 1'b0;

  task automatic fail(input string what);
    begin
      errors = errors + 1;
      if (errors <= 12)
        $display("FAIL (%0d MHz, size %0d, ADQM %0d) %s at %0t", US, SIZE, ADQM, what, $time);
    end
  endtask

  // ==== DUT ====
  reg          valid [0:3];
  reg          wr    [0:3];
  reg   [31:0] addr  [0:3];
  reg   [31:0] din   [0:3];
  reg   [3:0]  be    [0:3];
  reg   [7:0]  bc    [0:3];
  reg   [31:0] din_hi = 32'd0;
  reg          gath = 1'b0;
  reg  [440:0] gath_extra = 441'd0;
  wire   [3:0] ready, resp;
  wire  [31:0] dout [0:3];
  initial for (int p = 0; p < 4; p++) begin
    valid[p] = 1'b0; wr[p] = 1'b0; addr[p] = 32'd0; din[p] = 32'd0; be[p] = 4'hF; bc[p] = 8'd1;
  end

  sdram_backend #(
      .SYS_CLOCK_HZ(FREQ), .ADQM(ADQM), .FAST_GRADE(1'b0), .GATHER_K(4), .DQ_IN_DDIO(1'b1), .OUT_DDIO(1'b1)
  ) dut (
      .clk(clk), .reset(cold), .warm_reset(warm), .refresh_allowed(1'b1), .sdram_size(SIZE), .busy(busy),
      .mem0_valid(valid[0]), .mem0_ready(ready[0]), .mem0_write(wr[0]), .mem0_addr(addr[0][26:0]), .mem0_din(din[0]),
      .mem0_din_hi(din_hi), .mem0_gath(gath), .mem0_gath_extra(gath_extra), .mem0_dout(dout[0]),
      .mem0_resp_valid(resp[0]), .mem0_be(be[0]), .mem0_burst(bc[0][3:0]),
      .mem1_valid(valid[1]), .mem1_ready(ready[1]), .mem1_addr(addr[1][26:0]),
      .mem1_dout(dout[1]), .mem1_resp_valid(resp[1]), .mem1_burst(bc[1][3:0]),
      .mem2_valid(valid[2]), .mem2_ready(ready[2]), .mem2_write(wr[2]), .mem2_addr(addr[2][26:0]), .mem2_din(din[2]),
      .mem2_dout(dout[2]), .mem2_resp_valid(resp[2]), .mem2_be(be[2]),
      .mem3_valid(valid[3]), .mem3_ready(ready[3]), .mem3_addr(addr[3][26:0]),
      .mem3_dout(dout[3]), .mem3_resp_valid(resp[3]), .mem3_burst(bc[3][3:0]),
      .sdram_dq(SDRAM_DQ), .sdram_a(SDRAM_A), .sdram_ba(SDRAM_BA), .sdram_dqm(SDRAM_DQM),
      .sdram_nwe(SDRAM_nWE), .sdram_nras(SDRAM_nRAS), .sdram_ncas(SDRAM_nCAS), .sdram_ncs(SDRAM_nCS),
      .sdram_cke(SDRAM_CKE)
  );

  // The board straps DQML/DQMH to A11/A12, so the model has no DQM port.
  xsds_128mbyte_sdram_model #(
      .DEBUG(1'b0), .STRICT_TIMING(1'b1), .WARN_TREFI(1'b0), .INIT_UNWRITTEN_TO_X(1'b0), .GRADE(7)
  ) model (
      .Clk(sdram_clk), .Cs1_n(SDRAM_nCS), .Ras_n(SDRAM_nRAS), .Cas_n(SDRAM_nCAS), .We_n(SDRAM_nWE),
      .Ba(SDRAM_BA), .Addr(SDRAM_A), .Dq(MODULE_DQ)
  );

  wire        ctl_wr_pin = ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} == 3'b100);
  assign MODULE_DQ = ctl_wr_pin ? SDRAM_DQ : 16'hzzzz;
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
  assign SDRAM_DQ = (ret_oe && !ctl_wr_pin) ? ret_dq : 16'hzzzz;

  // ==== CHECKS ====
  // At the pins.
  // 8192 AUTO REFRESH per chip per 64 ms (AS4C32M16SB datasheet Rev 1.4); CS# picks the chip.
  localparam real    T_REF_INTERVAL_NS = 64_000_000.0 / 8192.0;
  localparam integer CHIPS = (SIZE == 2'd3) ? 2 : 1;
  wire [2:0] pin_cmd = {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE};
  realtime ref_last [0:1];
  realtime ref_maxgap [0:1];
  integer  ref_count [0:1];
  integer  mrs_count [0:1];
  realtime cold_t = 0.0;
  integer  hold_bad = 0, dq_clash = 0;
  integer  ref_age = 0;        // clocks since chip 0's last AUTO REFRESH
  integer  ref_period = 0;     // the last interval between two
  initial for (int c = 0; c < 2; c++) begin
    ref_last[c] = 0.0; ref_maxgap[c] = 0.0; ref_count[c] = 0; mrs_count[c] = 0;
  end
  always @(posedge clk) if (cold) cold_t = $realtime;
  always @(posedge sdram_clk) begin : pin_watch
    int c;
    c = SDRAM_nCS;
    ref_age = ref_age + 1;
    if (pin_cmd == 3'b001) begin
      if (ref_count[c] != 0 && ($realtime - ref_last[c]) > ref_maxgap[c]) ref_maxgap[c] = $realtime - ref_last[c];
      ref_last[c] = $realtime;
      ref_count[c] = ref_count[c] + 1;
      if (c == 0) begin ref_period = ref_age; ref_age = 0; end
    end
    if (pin_cmd == 3'b000) mrs_count[c] = mrs_count[c] + 1;
    if (pin_cmd != 3'b111 && ($realtime - PIN_LEAD_NS - cold_t) > TCK_NS / 2.0 &&
        ($realtime - PIN_LEAD_NS - cold_t) < 200_000.0) hold_bad = hold_bad + 1;
    if ((ctl_wr_pin && module_oe) || (!ctl_wr_pin && !ret_oe && (SDRAM_DQ !== 16'hzzzz))) dq_clash = dq_clash + 1;
  end

  // Pin-level black-box coverage of the SDRAM phases the warm reset landed in.
  integer cov_idle = 0, cov_act = 0, cov_rd = 0, cov_wr = 0, cov_ref = 0;
  integer cov_preact = 0, cov_ref_due = 0;
  reg     warm_q = 1'b1;
  reg [2:0] open_banks [0:1]; // open bank bitmask per chip (4 banks -> bit[bank])
  reg [3:0] bank_open [0:1];
  reg       rd_active = 1'b0;
  reg       wr_active = 1'b0;
  reg       ref_active = 1'b0;
  reg       preact_now = 1'b0;
  integer   since_release = 0, first_ready = -1;
  initial begin bank_open[0] = 4'b0; bank_open[1] = 4'b0; end
  always @(posedge clk) begin
    warm_q <= warm;
    preact_now <= 1'b0;
    if (cold) begin
      bank_open[0] <= 4'b0; bank_open[1] <= 4'b0;
      rd_active <= 1'b0; wr_active <= 1'b0; ref_active <= 1'b0;
    end else begin
      case (pin_cmd)
        3'b011: begin // ACT
          if (rd_active) preact_now <= 1'b1;
          bank_open[SDRAM_nCS][SDRAM_BA] <= 1'b1;
          ref_active <= 1'b0;
        end
        3'b101: begin // READ
          rd_active <= 1'b1; wr_active <= 1'b0; ref_active <= 1'b0;
          if (SDRAM_A[10]) bank_open[SDRAM_nCS][SDRAM_BA] <= 1'b0;
        end
        3'b100: begin // WRITE
          wr_active <= 1'b1; rd_active <= 1'b0; ref_active <= 1'b0;
          if (SDRAM_A[10]) bank_open[SDRAM_nCS][SDRAM_BA] <= 1'b0;
        end
        3'b010: begin // PRECHARGE
          if (SDRAM_A[10]) bank_open[SDRAM_nCS] <= 4'b0;
          else             bank_open[SDRAM_nCS][SDRAM_BA] <= 1'b0;
        end
        3'b001: begin // AUTO REFRESH
          ref_active <= 1'b1; rd_active <= 1'b0; wr_active <= 1'b0;
          bank_open[SDRAM_nCS] <= 4'b0;
        end
        default: begin
          if (!busy) begin rd_active <= 1'b0; wr_active <= 1'b0; ref_active <= 1'b0; end
        end
      endcase
      if (warm && !warm_q) begin
        if (!busy) cov_idle = cov_idle + 1;
        if (pin_cmd == 3'b011 || (bank_open[0] != 4'b0) || (bank_open[1] != 4'b0)) cov_act = cov_act + 1;
        if (rd_active || pin_cmd == 3'b101) cov_rd = cov_rd + 1;
        if (wr_active || pin_cmd == 3'b100) cov_wr = cov_wr + 1;
        if (ref_active || pin_cmd == 3'b001) cov_ref = cov_ref + 1;
        if (preact_now || (rd_active && pin_cmd == 3'b011)) cov_preact = cov_preact + 1;
        if (busy && ref_period > 0 && ref_age >= ref_period - 20) cov_ref_due = cov_ref_due + 1;
      end
    end
  end

  // ==== REQUESTERS ====
  localparam integer GENT_W = 27 + 32 + 4;
  localparam [26:0] ROW_B  = SIZE[1] ? 27'd2048 : 27'd1024;          // bytes in a row
  localparam [26:0] BANK_B = ROW_B * 27'd8192;
  logic [31:0] shadow [int unsigned];
  int unsigned touched [$];
  typedef struct { bit known; logic [31:0] d; } exp_t;
  exp_t        expq [0:3][$];
  bit          in_reset = 1'b1;

  function automatic logic [31:0] merge(input logic [31:0] o, input logic [31:0] n, input logic [3:0] e);
    merge = {e[3] ? n[31:24] : o[31:24], e[2] ? n[23:16] : o[23:16], e[1] ? n[15:8] : o[15:8], e[0] ? n[7:0] : o[7:0]};
  endfunction
  task automatic put(input int unsigned a, input logic [31:0] d, input logic [3:0] e);
    int unsigned k;
    begin
      k = a >> 2;
      if (e == 4'hF || shadow.exists(k)) shadow[k] = merge(shadow.exists(k) ? shadow[k] : 32'd0, d, e);
    end
  endtask

  // One clock: sample the answers of the last edge, retire what was served.
  task automatic tick();
    exp_t e;
    begin
      @(negedge clk);
      since_release = since_release + 1;
      for (int p = 0; p < 4; p++) begin
        if (resp[p]) begin
          if (expq[p].size() == 0) fail($sformatf("port %0d got a response it has no request for", p));
          else begin
            e = expq[p].pop_front();
            if (e.known && dout[p] !== e.d) fail($sformatf("port %0d read %08x, want %08x", p, dout[p], e.d));
          end
        end
        if (ready[p]) begin
          if (first_ready < 0) first_ready = since_release;
          if (!valid[p] || in_reset) fail($sformatf("port %0d got a ready %s", p, in_reset ? "inside the reset" : "without a request"));
          else if (!wr[p]) begin
            for (int i = 0; i < int'(bc[p]); i++) begin
              e.known = (shadow.exists((addr[p] >> 2) + i) != 0);
              e.d = e.known ? shadow[(addr[p] >> 2) + i] : 32'd0;
              expq[p].push_back(e);
            end
          end else if (p == 0 && gath) begin
            put(addr[0], din[0], be[0]);
            for (int i = 1; i < int'(bc[0]); i++)
              put(32'(gath_extra[(i-1)*GENT_W + 36 +: 27]), gath_extra[(i-1)*GENT_W + 4 +: 32], gath_extra[(i-1)*GENT_W +: 4]);
          end else begin
            put(addr[p], din[p], be[p]);
            if (p == 0 && bc[0] == 8'd2) put(addr[0] + 32'd4, din_hi, 4'hF);
          end
          valid[p] = 1'b0;
        end
      end
    end
  endtask

  task automatic idle_ports();
    for (int p = 0; p < 4; p++) valid[p] = 1'b0;
  endtask

  // Row r of the bench's own rows, spread over the banks and, at 128 MB, the chips.
  function automatic [26:0] row_at(input integer r);
    row_at = 27'((r % 4) * BANK_B) + 27'((32 + r / 4) * ROW_B) + ((SIZE == 2'd3 && (r % 3) == 1) ? 27'h400_0000 : 27'd0);
  endfunction
  localparam integer ROWS_USED = 24;
  integer seq_n = 0;

  task automatic note(input [31:0] a, input integer n);
    for (int i = 0; i < n; i++) touched.push_back((a >> 2) + i);
  endtask

  // The next request of port p in traffic pattern pat.
  task automatic issue(input integer pat, input integer p);
    integer n, kind;
    logic [26:0] r;
    begin
      n = seq_n; seq_n = seq_n + 1;
      r = row_at((n * 5 + p) % ROWS_USED);
      kind = -1;
      case (pat)
        0: if (p == 0) kind = 0;
        1: if (p == 0) kind = 1;
        2: if (p == 0) kind = 2;
        3: if (p == 0) kind = 3;
        4: kind = 4;
        default: kind = (p == 0) ? (n % 5) : (p == 2) ? (n % 2) : 4;
      endcase
      if (p == 0) begin gath = 1'b0; bc[0] = 8'd1; end
      if (kind >= 0) begin
        valid[p] = 1'b1; wr[p] = (kind != 4); be[p] = 4'hF; bc[p] = 8'd1;
        din[p] = 32'hA500_0000 ^ (32'(n) * 32'h0101_0107);
        addr[p] = 32'(r + 27'((n % 16) * 4));
        case (kind)
          1: begin
            case (n % 7)
              0: be[p] = 4'b0001; 1: be[p] = 4'b0110; 2: be[p] = 4'b0011; 3: be[p] = 4'b1100;
              4: be[p] = 4'b1000; 5: be[p] = 4'b0000; default: be[p] = 4'b1011;
            endcase
          end
          2: begin
            bc[p] = 8'd2; din_hi = ~din[p];
            if (n % 2 == 1) addr[p] = 32'(r + ROW_B - 27'd4);                        // split at the row's end
            if (n % 8 == 3) addr[p] = 32'(BANK_B - 27'd4);                           // into the next bank
            if (SIZE == 2'd3 && n % 8 == 7) addr[p] = 32'h03FF_FFFC;                 // into the next chip
          end
          3: begin
            bc[p] = 8'(1 + (n % 4)); gath = 1'b1; be[p] = 4'(1 + (n % 15));
            for (int i = 1; i < 4; i++)
              gath_extra[(i-1)*GENT_W +: GENT_W] = {27'(r + 27'(((n % 16) + i * 3) * 4)), ~din[p] + 32'(i), 4'((n * 3 + i) % 16)};
          end
          4: begin
            if (p == 2) begin
              bc[p] = 8'd1;
            end else begin
              bc[p] = (n % 3 == 0) ? 8'd15 : (n % 3 == 1) ? 8'd4 : 8'd1;
              if (n % 4 == 2) begin bc[p] = 8'd6; addr[p] = 32'(r + ROW_B - 27'd12); end   // split after three dwords
            end
          end
          default: ;
        endcase
        if (wr[p]) begin
          if (kind == 3) for (int i = 0; i < int'(bc[p]); i++) note(32'(r + 27'(((n % 16) + i * 3) * 4)), 1);
          else note(addr[p], int'(bc[p]));
        end
      end
    end
  endtask

  task automatic read_word(input integer p, input int unsigned k);
    integer g;
    begin
      valid[p] = 1'b1; wr[p] = 1'b0; addr[p] = 32'(k << 2); be[p] = 4'hF; bc[p] = 8'd1;
      if (p == 0) gath = 1'b0;
      g = 0;
      while (valid[p] && g < 60_000) begin tick(); g = g + 1; end
      if (valid[p]) begin fail($sformatf("no accept for port %0d's read", p)); valid[p] = 1'b0; end
    end
  endtask
  task automatic write_word(input [31:0] a, input [31:0] d);
    integer g;
    begin
      valid[0] = 1'b1; wr[0] = 1'b1; addr[0] = a; din[0] = d; be[0] = 4'hF; bc[0] = 8'd1; gath = 1'b0;
      g = 0;
      while (valid[0] && g < 60_000) begin tick(); g = g + 1; end
      if (valid[0]) $fatal(1, "TB_PC9821_SDRAM_WARM_RESET: FAIL (no accept for a write, %0d MHz size %0d ADQM %0d)", US, SIZE, ADQM);
    end
  endtask
  task automatic drain();
    integer g;
    begin
      g = 0;
      while ((expq[0].size() + expq[1].size() + expq[2].size() + expq[3].size()) != 0 && g < 400) begin tick(); g = g + 1; end
      for (int p = 0; p < 4; p++) if (expq[p].size() != 0) begin
        fail($sformatf("port %0d is owed %0d response(s)", p, expq[p].size()));
        expq[p].delete();
      end
      checks = checks + 1;
    end
  endtask

  // ==== ONE RESET ====
  // Service resumes well inside the 200 us of a power-up hold.
  localparam integer SERVICE_MAX = 2 * US;
  task automatic trial(input integer pat, input integer t, input integer hold, input bit aim);
    bit held_req;
    begin
      touched.delete();
      held_req = (t % 5) == 0;
      for (int i = 0; i < t; i++) begin
        for (int p = 0; p < 4; p++) if (!valid[p]) issue(pat, p);
        tick();
      end
      for (int i = 0; aim && i < 100 && !(rd_active && pin_cmd == 3'b011); i++) begin
        for (int p = 0; p < 4; p++) if (!valid[p]) issue(pat, p);
        tick();
      end
      // The requesters are reset on the same edge.
      warm = 1'b1; in_reset = 1'b1;
      idle_ports(); gath = 1'b0;
      for (int p = 0; p < 4; p++) expq[p].delete();
      if (held_req) begin
        valid[2] = 1'b1; wr[2] = 1'b1; addr[2] = 32'(row_at(t % ROWS_USED)); din[2] = 32'hDEAD_0000; be[2] = 4'hF; bc[2] = 8'd1;
      end
      repeat (hold) tick();
      warm = 1'b0; in_reset = 1'b0; since_release = 0; first_ready = -1;
      idle_ports();
      if ((t % 3) == 2) repeat (t % 40) tick();
      if ((t % 2) == 0 && touched.size() == 0) touched.push_back(32'(row_at(t % ROWS_USED)) >> 2);
      // Read back everything the traffic could have written, then one row it did not.
      foreach (touched[i]) read_word((t + i) % 4, touched[i]);
      for (int i = 0; i < 4; i++) read_word(i, (32'(row_at((t + i) % ROWS_USED)) >> 2) + 32'd17);
      checks = checks + 1;
      if (first_ready < 0 || first_ready > SERVICE_MAX) fail($sformatf("first service %0d clocks after the reset", first_ready));
      drain();
    end
  endtask

  integer sweep, hold_n;
  task automatic run();
    integer h;
    integer holds [0:7];
    begin
      holds[0] = 1; holds[1] = 3; holds[2] = 2; holds[3] = 9; holds[4] = 33; holds[5] = 5; holds[6] = 70; holds[7] = 4;
      // Power-up: the platform's reset outlasts the clock's, inside the 200 us hold or past the whole sequence.
      repeat (8) @(negedge clk);
      cold = 1'b0;
      repeat ((SIZE == 2'd2) ? 300 * US : 40 * US) @(negedge clk);
      warm = 1'b0; in_reset = 1'b0;
      for (int r = 0; r < ROWS_USED; r++) begin
        for (int i = 0; i < 32; i++) write_word(32'(row_at(r) + 27'(i * 4)), 32'hC0DE_0000 + 32'(r * 64 + i));
        for (int i = 1; i < 4; i++) write_word(32'(row_at(r) + ROW_B - 27'(i * 4)), 32'hE0D0_0000 + 32'(r * 64 + i));
        for (int i = 0; i < 4; i++) write_word(32'(row_at(r) + ROW_B + 27'(i * 4)), 32'hF0D0_0000 + 32'(r * 64 + i));
      end
      hold_n = 0;
      for (int pat = 0; pat < 8; pat++) begin
        sweep = (pat == 6) ? 110 : (pat == 7) ? 40 : 60;
        for (int t = 1; t <= sweep; t++) begin
          // Pattern 6 starts just short of the next refresh, the others just after one. Pattern 7 is 4 with a one-clock reset in the
          // clock a row is being opened ahead.
          while (!((pat == 6) ? (ref_age == ref_period - 30) : (ref_age >= 25 && ref_age < ref_period - 200))) tick();
          h = (pat == 7) ? 1 : ((t % 11) == (pat % 11)) ? 130 * US : holds[hold_n % 8];
          hold_n = hold_n + 1;
          trial((pat == 6) ? 5 : (pat == 7) ? 4 : pat, t, h, pat == 7);
        end
      end

      // Every word of the bench's rows.
      foreach (shadow[k]) read_word(int'(k % 4), k);
      drain();
      for (int c = 0; c < CHIPS; c++) begin
        checks = checks + 2;
        if (ref_count[c] < 2 || ref_maxgap[c] > T_REF_INTERVAL_NS || ($realtime - ref_last[c]) > T_REF_INTERVAL_NS)
          fail($sformatf("chip %0d: AUTO REFRESH gap %0.1f ns, limit %0.1f ns", c, ref_maxgap[c], T_REF_INTERVAL_NS));
        if (mrs_count[c] != 1) fail($sformatf("chip %0d: %0d power-up sequences, want 1", c, mrs_count[c]));
        $display("NOTE (%0d MHz, size %0d, ADQM %0d) chip %0d: %0d AUTO REFRESH, widest gap %0.1f ns", US, SIZE, ADQM, c, ref_count[c], ref_maxgap[c]);
      end
      checks = checks + 6;
      if (cov_idle == 0 || cov_act == 0 || cov_rd == 0 || cov_wr == 0 || cov_ref == 0)
        fail($sformatf("reset sweep missed SDRAM phases (idle=%0d act=%0d rd=%0d wr=%0d ref=%0d)",
                       cov_idle, cov_act, cov_rd, cov_wr, cov_ref));
      // At CL3 a row's tRP ends after the read has drained, so the controller never opens one ahead there.
      if (FREQ < 100_000_000 && cov_preact == 0)
        fail($sformatf("no reset landed during a pre-ACT while a read was active (%0d)", cov_preact));
      if (cov_ref_due == 0) fail("no reset landed with a refresh due during an access");
      if (dq_clash != 0) fail($sformatf("controller and module drove DQ together in %0d clocks", dq_clash));

      // The clock is lost: the whole power-up sequence again.
      hold_bad = 0;
      cold = 1'b1; warm = 1'b1; in_reset = 1'b1;
      repeat (3) tick();
      cold = 1'b0;
      repeat (3) tick();
      warm = 1'b0; in_reset = 1'b0;
      write_word(32'(row_at(0)), 32'h600D_C10C);
      read_word(0, 32'(row_at(0)) >> 2);
      drain();
      checks = checks + 2;
      if (hold_bad != 0) fail($sformatf("%0d command(s) inside the 200 us hold after the clock was lost", hold_bad));
      for (int c = 0; c < 2; c++) if (mrs_count[c] != 2) fail($sformatf("chip %0d: %0d power-up sequences after the clock was lost, want 2", c, mrs_count[c]));

      checks = checks + 1;
      if (model.module_error_count() != 0) fail($sformatf("the strict XSDS model recorded %0d violation(s)", model.module_error_count()));
      $display("TB_PC9821_SDRAM_WARM_RESET %0d MHz size %0d ADQM %0d: %0d resets, %0d check(s), %0d mismatch(es), model violations %0d",
               US, SIZE, ADQM, hold_n, checks, errors, model.module_error_count());
      done = 1'b1;
    end
  endtask
endmodule

module tb_pc9821_sdram_warm_reset;
  // ==== DUT ====
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd3), .ADQM(1'b1)) a3 ();
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd2), .ADQM(1'b1)) a2 ();
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd1), .ADQM(1'b1)) a1 ();
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd3), .ADQM(1'b0)) n3 ();
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd2), .ADQM(1'b0)) n2 ();
  tb_pc9821_sdram_warm_reset_rig #(.SIZE(2'd1), .ADQM(1'b0)) n1 ();
  tb_pc9821_sdram_warm_reset_rig #(.FREQ(100_000_000)) m3 ();
  tb_pc9821_sdram_warm_reset_rig #(.FREQ(120_000_000)) h3 ();

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_SDRAM_WARM_RESET: FAIL (watchdog)");
  end

  // ==== VERDICT ====
  integer total;
  initial begin
    fork
      a3.run(); a2.run(); a1.run(); n3.run(); n2.run(); n1.run(); m3.run(); h3.run();
    join
    total = a3.errors + a2.errors + a1.errors + n3.errors + n2.errors + n1.errors + m3.errors + h3.errors;
    if (total == 0 && a3.done && a2.done && a1.done && n3.done && n2.done && n1.done && m3.done && h3.done) begin
      $display("TB_PC9821_SDRAM_WARM_RESET: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_SDRAM_WARM_RESET: FAIL (%0d error(s))", total);
  end

endmodule

`default_nettype wire
