`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The portable RAM's four contracts, any of which silently corrupts a consumer elsewhere: port B's read enable is a HOLD rather than a free-running read (the module's own reason to have an enable at all -- the GDC scanout and the 86-PCM drain both depend on the data phase following only the address that was presented), a write returns the written byte on that port's output in the same cycle, both ports share one array, and INIT_EN lands INIT_LEN bytes at INIT_OFFSET and nothing else, and INIT2_EN does the same for a second disjoint run (the battery-backed configuration record firmware refuses to boot without).

module tb_pc9821_dpram;
  reg clk_a = 0, clk_b = 0;
  always #5 clk_a = ~clk_a;
  always #3 clk_b = ~clk_b;

  localparam AW = 6, DW = 8;

  reg              wren_a = 0, wren_b = 0, en_b = 0;
  reg  [AW-1:0]    address_a = 0, address_b = 0;
  reg  [DW-1:0]    data_a = 0, data_b = 0;
  wire [DW-1:0]    q_a;
  wire [DW-1:0]    q_b;

  // ==== DUT ====
  pc9821_dpram #(
      .AW(AW), .DW(DW),
      .INIT_EN(1'b1), .INIT_BYTES(256'hDEAD_BEEF_0000_0000_0000_0000_0302_0100),
      .INIT_LEN(4), .INIT_OFFSET(6'd5),
      .INIT2_EN(1'b1), .INIT2_BYTES(256'h0000_0000_0000_0000_0000_0000_0000_A55A),
      .INIT2_LEN(2), .INIT2_OFFSET(6'd40)
  ) dut (
      .clock_a(clk_a), .address_a(address_a), .data_a(data_a), .wren_a(wren_a), .q_a(q_a),
      .clock_b(clk_b), .en_b(en_b), .address_b(address_b), .data_b(data_b), .wren_b(wren_b),
      .q_b(q_b)
  );

  // ==== CHECKS ====

  integer errors = 0;

  task rd_b(input [AW-1:0] a, input [7:0] want, input [127:0] what);
    begin
      @(negedge clk_b);
      address_b = a; en_b = 1;
      @(posedge clk_b); #1;
      if (q_b !== want) begin
        $display("FAIL %0s: q_b=%02x at address %0d, expected %02x", what, q_b, a, want);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    repeat (4) @(posedge clk_b);

    rd_b(6'd5, 8'h00, "INIT byte 0 at offset 5");
    rd_b(6'd6, 8'h01, "INIT byte 1 at offset 6");
    rd_b(6'd7, 8'h02, "INIT byte 2 at offset 7");
    rd_b(6'd8, 8'h03, "INIT byte 3 at offset 8");
    rd_b(6'd4, 8'h00, "byte BELOW INIT_OFFSET (must not be seeded)");
    rd_b(6'd9, 8'h00, "byte ABOVE INIT_LEN (must not be seeded)");
    rd_b(6'd40, 8'h5A, "INIT2 byte 0 at offset 40");
    rd_b(6'd41, 8'hA5, "INIT2 byte 1 at offset 41");
    rd_b(6'd39, 8'h00, "byte BELOW INIT2_OFFSET (must not be seeded)");
    rd_b(6'd42, 8'h00, "byte ABOVE INIT2_LEN (must not be seeded)");

    @(negedge clk_b);
    address_a = 6'd20; data_a = 8'h5A; wren_a = 1;
    @(posedge clk_a); #1;
    if (q_a !== 8'h5A) begin
      $display("FAIL port A write-through: q_a=%02x, expected 5A", q_a);
      errors = errors + 1;
    end
    @(negedge clk_b); wren_a = 0;

    rd_b(6'd20, 8'h5A, "byte written on port A read back on port B");

    @(negedge clk_b);
    address_b = 6'd21; data_b = 8'hA5; wren_b = 1;
    @(posedge clk_b); #1;
    if (q_b !== 8'hA5) begin
      $display("FAIL port B write-through: q_b=%02x, expected A5", q_b);
      errors = errors + 1;
    end
    @(negedge clk_b); wren_b = 0;
    rd_b(6'd21, 8'hA5, "port B reads back its own write");

    @(negedge clk_b);
    address_b = 6'd5; en_b = 0;
    repeat (4) @(posedge clk_b); #1;
    if (q_b !== 8'hA5) begin
      $display("FAIL en_b low did not hold: q_b=%02x, expected the previous A5 (a free-running read returned the newly addressed byte %02x)", q_b, 8'h00);
      errors = errors + 1;
    end
    rd_b(6'd5, 8'h00, "en_b re-enabled read at the address presented while disabled");

    @(negedge clk_b); en_b = 0;
    address_a = 6'd20; @(posedge clk_a); #1;
    if (q_a !== 8'h5A) begin
      $display("FAIL port A read-back at 20: q_a=%02x, expected 5A", q_a);
      errors = errors + 1;
    end
    address_a = 6'd5; @(posedge clk_a); #1;
    if (q_a !== 8'h00) begin
      $display("FAIL port A read at the seeded location 5: q_a=%02x, expected 00", q_a);
      errors = errors + 1;
    end

    // Port B write with en_b == 0 must still write and update q_b (write-through overrides en_b).
    @(negedge clk_b);
    address_b = 6'd22; data_b = 8'h3C; en_b = 1'b0; wren_b = 1'b1;
    @(posedge clk_b); #1;
    if (q_b !== 8'h3C) begin
      $display("FAIL port B wren_b with en_b=0 write-through: q_b=%02x, expected 3C", q_b);
      errors = errors + 1;
    end
    @(negedge clk_b); wren_b = 1'b0;
    rd_b(6'd22, 8'h3C, "port B write with en_b=0 committed to RAM");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_DPRAM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_DPRAM: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_DPRAM: TIMEOUT");
  end

endmodule
