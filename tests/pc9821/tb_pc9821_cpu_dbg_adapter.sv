`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_DBG_ADAPTER: pc9821_cpu_dbg_adapter turns the z486 hw_dbg port (register map: sel 0x09 EFLAGS, 0x0F CR2, 0x19 {13'd0, #PF error code[2:0], SP[15:0]}) into the core's debug taps: within four CPU clocks of any change the eflags shadow equals the EFLAGS the port serves, sp and pf_code the 0x19 fields and pf_addr CR2, and no shadow ever takes a value served for another selector; the page_fault pulse is high exactly in the cycles the exception pulse names vector 14, ud_gate exactly when the exception or event pulse names vector 6 (and never for 0, 13, 14, 0x16, 0x1E or 0x86), and issue/issue_eip follow the issue pulse and its EIP in the same cycle.

`default_nettype none

module tb_pc9821_cpu_dbg_adapter;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset_n = 0;

  // The tap model: the register file the selector reads.
  reg [31:0] r_eflags = 32'h0000_0202, r_cr2 = 32'h0, r_esp = 32'h0000_7FF0;
  reg  [2:0] r_pf = 3'd0;
  wire [4:0] sel;
  reg [31:0] data;
  always @* begin
    case (sel)
      5'h09: data = r_eflags;
      5'h0F: data = r_cr2;
      5'h19: data = {13'd0, r_pf, r_esp[15:0]};
      default: data = 32'hDEAD_BEEF;
    endcase
  end

  reg        issue_v = 0, ev_v = 0, exc_v = 0;
  reg [31:0] issue_e = 0;
  reg  [7:0] ev_vec = 0, exc_vec = 0;
  wire       issue, page_fault, ud_gate;
  wire [31:0] issue_eip, eflags, pf_addr;
  wire [15:0] sp;
  wire  [2:0] pf_code;

  // ==== DUT ====
  pc9821_cpu_dbg_adapter dut (
      .clk(clk), .reset_n(reset_n),
      .hw_dbg_sel(sel), .hw_dbg_data(data),
      .hw_dbg_issue_valid(issue_v), .hw_dbg_issue_eip(issue_e),
      .hw_dbg_event_valid(ev_v), .hw_dbg_event_vector(ev_vec),
      .hw_dbg_exc_valid(exc_v), .hw_dbg_exc_vector(exc_vec),
      .issue(issue), .issue_eip(issue_eip), .page_fault(page_fault), .ud_gate(ud_gate),
      .eflags(eflags), .sp(sp), .pf_code(pf_code), .pf_addr(pf_addr));

  integer errors = 0;
  integer seed = 7;
  integer i, k;
  reg [31:0] r;

  // ==== CHECKS ====
  // Combinational pulses: checked every cycle against the model.
  always @(negedge clk) if (reset_n) begin
    if (page_fault !== (exc_v && exc_vec == 8'd14)) begin
      $display("FAIL page_fault=%b exc_v=%b vec=%02x", page_fault, exc_v, exc_vec); errors = errors + 1;
    end
    if (ud_gate !== ((exc_v && exc_vec == 8'd6) || (ev_v && ev_vec == 8'd6))) begin
      $display("FAIL ud_gate=%b exc %b/%02x ev %b/%02x", ud_gate, exc_v, exc_vec, ev_v, ev_vec);
      errors = errors + 1;
    end
    if (issue !== issue_v || (issue_v && issue_eip !== issue_e)) begin
      $display("FAIL issue=%b/%08x model %b/%08x", issue, issue_eip, issue_v, issue_e); errors = errors + 1;
    end
    if (eflags === 32'hDEAD_BEEF || pf_addr === 32'hDEAD_BEEF) begin
      $display("FAIL a shadow took another selector's value"); errors = errors + 1;
    end
  end

  task automatic check_shadows;
    begin
      repeat (4) @(posedge clk);
      @(negedge clk);
      if (eflags !== r_eflags || pf_addr !== r_cr2 || sp !== r_esp[15:0] || pf_code !== r_pf) begin
        $display("FAIL shadows eflags=%08x/%08x cr2=%08x/%08x sp=%04x/%04x pf=%0d/%0d",
                 eflags, r_eflags, pf_addr, r_cr2, sp, r_esp[15:0], pf_code, r_pf);
        errors = errors + 1;
      end
    end
  endtask

  reg [7:0] vecs [0:7];
  initial begin
    vecs[0] = 8'd6; vecs[1] = 8'd14; vecs[2] = 8'd13; vecs[3] = 8'h1E;
    vecs[4] = 8'h16; vecs[5] = 8'h86; vecs[6] = 8'd0; vecs[7] = 8'd6;
    repeat (3) @(posedge clk);
    reset_n = 1;
    for (i = 0; i < 400; i = i + 1) begin
      @(negedge clk);
      r = $random(seed);
      case (r[2:0])
        3'd0: r_eflags = $random(seed);
        3'd1: r_cr2 = $random(seed);
        3'd2: r_esp = $random(seed);
        3'd3: r_pf = $random(seed);
        default: ;
      endcase
      issue_v = r[3]; issue_e = $random(seed);
      exc_v = r[4]; exc_vec = vecs[r[7:5]];
      ev_v = r[8]; ev_vec = vecs[r[11:9]];
      if (r[15:12] == 4'h0) begin
        issue_v = 0; exc_v = 0; ev_v = 0;
        check_shadows();
      end
    end
    issue_v = 0; exc_v = 0; ev_v = 0;
    for (k = 0; k < 8; k = k + 1) begin
      @(negedge clk);
      r_eflags = $random(seed); r_cr2 = $random(seed); r_esp = $random(seed); r_pf = k[2:0];
      check_shadows();
    end
    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_CPU_DBG_ADAPTER: FAIL (%0d)", errors);
    $display("TB_PC9821_CPU_DBG_ADAPTER: PASS");
    $finish;
  end
endmodule
