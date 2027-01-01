`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_RESP_MUX: pc9821_cpu_resp_mux selects all three CPU response arms (memory, I/O, and PIC INTA) with 0-cycle combinational latency, enforces strict z_io > zc_inta > memory priority, drives both z_ready and z_resp_valid from inta_ready on the INTA arm while passing ready/resp_valid independently on memory and I/O, isolates zc_inta (mux select) from z_inta (edge telemetry), emits a 1-cycle inta_pulse and 1-cycle-delayed z_inta_d across single, back-to-back, and multi-cycle held z_inta assertions, saturates inta_count at 8'hFF without wrapping, and clears inta_count and z_inta_d cleanly on synchronous reset even while z_inta is high.

`default_nettype none

module tb_pc9821_cpu_resp_mux;
  reg clk   = 1'b0;
  always #5 clk = ~clk;

  reg        reset              = 1'b1;
  reg        z_io               = 1'b0;
  reg        z_inta             = 1'b0;
  reg        zc_inta            = 1'b0;
  reg [31:0] mem_cpu_dout       = 32'h0;
  reg        mem_cpu_ready      = 1'b0;
  reg        mem_cpu_resp_valid = 1'b0;
  reg [31:0] io_cpu_dout        = 32'h0;
  reg        io_cpu_ready       = 1'b0;
  reg        io_cpu_resp_valid  = 1'b0;
  reg [31:0] inta_din           = 32'h0;
  reg        inta_ready         = 1'b0;

  wire [31:0] z_din;
  wire        z_ready;
  wire        z_resp_valid;
  wire [7:0]  inta_count;
  wire        z_inta_d;
  wire        inta_pulse;

  // ==== DUT ====
  pc9821_cpu_resp_mux dut (
      .clk               (clk),
      .reset             (reset),
      .z_io              (z_io),
      .z_inta            (z_inta),
      .zc_inta           (zc_inta),
      .mem_cpu_dout      (mem_cpu_dout),
      .mem_cpu_ready     (mem_cpu_ready),
      .mem_cpu_resp_valid(mem_cpu_resp_valid),
      .io_cpu_dout       (io_cpu_dout),
      .io_cpu_ready      (io_cpu_ready),
      .io_cpu_resp_valid (io_cpu_resp_valid),
      .inta_din          (inta_din),
      .inta_ready        (inta_ready),
      .z_din             (z_din),
      .z_ready           (z_ready),
      .z_resp_valid      (z_resp_valid),
      .inta_count        (inta_count),
      .z_inta_d          (z_inta_d),
      .inta_pulse        (inta_pulse)
  );

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_CPU_RESP_MUX: watchdog timeout");
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL cpu_resp_mux: %0s", msg);
      errors = errors + 1;
    end
  endtask

  integer i, r, rv;

  initial begin
    // 1. Reset clears telemetry registers even if z_inta is high during reset.
    reset  = 1'b1;
    z_inta = 1'b1;
    repeat (3) @(posedge clk);
    #1;
    check(inta_count === 8'd0 && z_inta_d === 1'b0,
          $sformatf("reset clears inta_count=%0d z_inta_d=%b", inta_count, z_inta_d));

    @(negedge clk);
    reset  = 1'b0;
    z_inta = 1'b0;
    @(posedge clk);
    #1;
    check(inta_count === 8'd0 && z_inta_d === 1'b0 && inta_pulse === 1'b0,
          "idle out of reset stays 0");

    // 2. Combinational response mux: all 3 arms, priority z_io > zc_inta > mem, and INTA asymmetry.
    mem_cpu_dout = 32'h1122_3344;
    io_cpu_dout  = 32'h5566_7788;
    inta_din     = 32'h0000_0015;

    // 2a. Memory arm (z_io=0, zc_inta=0): passes mem_cpu_ready and mem_cpu_resp_valid independently.
    z_io = 1'b0; zc_inta = 1'b0;
    io_cpu_ready = 1'b1; io_cpu_resp_valid = 1'b1; inta_ready = 1'b1;
    for (r = 0; r < 2; r = r + 1) begin
      for (rv = 0; rv < 2; rv = rv + 1) begin
        mem_cpu_ready      = r[0];
        mem_cpu_resp_valid = rv[0];
        #1;
        check(z_din === 32'h1122_3344 && z_ready === r[0] && z_resp_valid === rv[0],
              $sformatf("mem arm r=%0d rv=%0d -> din=%08x rdy=%b rv=%b",
                        r, rv, z_din, z_ready, z_resp_valid));
      end
    end

    // 2b. INTA arm (z_io=0, zc_inta=1): BOTH z_ready and z_resp_valid track inta_ready.
    z_io = 1'b0; zc_inta = 1'b1;
    mem_cpu_ready = 1'b1; mem_cpu_resp_valid = 1'b0;
    io_cpu_ready  = 1'b1; io_cpu_resp_valid  = 1'b1;
    inta_ready = 1'b0;
    #1;
    check(z_din === 32'h0000_0015 && z_ready === 1'b0 && z_resp_valid === 1'b0,
          "inta arm inta_ready=0 drives z_ready=0 z_resp_valid=0");
    mem_cpu_ready = 1'b0; mem_cpu_resp_valid = 1'b1;
    inta_ready = 1'b1;
    #1;
    check(z_din === 32'h0000_0015 && z_ready === 1'b1 && z_resp_valid === 1'b1,
          "inta arm inta_ready=1 drives both z_ready=1 and z_resp_valid=1");

    // 2c. I/O arm (z_io=1, zc_inta=0) and priority (z_io=1, zc_inta=1): z_io beats zc_inta.
    for (i = 0; i < 2; i = i + 1) begin
      z_io    = 1'b1;
      zc_inta = i[0];
      mem_cpu_ready = 1'b1; mem_cpu_resp_valid = 1'b1; inta_ready = 1'b1;
      for (r = 0; r < 2; r = r + 1) begin
        for (rv = 0; rv < 2; rv = rv + 1) begin
          io_cpu_ready      = r[0];
          io_cpu_resp_valid = rv[0];
          #1;
          check(z_din === 32'h5566_7788 && z_ready === r[0] && z_resp_valid === rv[0],
                $sformatf("io arm (zc_inta=%0d) r=%0d rv=%0d -> din=%08x rdy=%b rv=%b",
                          i, r, rv, z_din, z_ready, z_resp_valid));
        end
      end
    end

    // 2d. Domain separation: zc_inta=1 with z_inta=0 must NOT pulse inta_pulse or increment count;
    //     z_inta=1 with zc_inta=0, z_io=0 must NOT divert mux from memory.
    @(negedge clk);
    z_io = 1'b0; zc_inta = 1'b1; z_inta = 1'b0;
    mem_cpu_ready = 1'b1; mem_cpu_resp_valid = 1'b0; inta_ready = 1'b0;
    @(posedge clk);
    #1;
    check(inta_pulse === 1'b0 && inta_count === 8'd0 && z_inta_d === 1'b0,
          "zc_inta alone does not trigger inta_pulse or count");

    // 3. Multi-cycle held z_inta: single rising-edge pulse, count increments once, mux stays on mem.
    @(negedge clk);
    z_io = 1'b0; zc_inta = 1'b0; z_inta = 1'b1;
    #1;
    check(z_din === 32'h1122_3344 && z_ready === 1'b1 && z_resp_valid === 1'b0,
          "z_inta alone does not divert mux away from memory");
    check(inta_pulse === 1'b1 && z_inta_d === 1'b0,
          "rising z_inta asserts combinational inta_pulse=1 while z_inta_d=0");
    @(posedge clk);
    #1;
    check(z_inta_d === 1'b1 && inta_pulse === 1'b0 && inta_count === 8'd1,
          $sformatf("after 1st edge of held z_inta: z_inta_d=%b pulse=%b count=%0d",
                    z_inta_d, inta_pulse, inta_count));
    repeat (4) begin
      @(posedge clk);
      #1;
      check(z_inta_d === 1'b1 && inta_pulse === 1'b0 && inta_count === 8'd1,
            "held z_inta does not re-pulse or double-count");
    end

    // Drop z_inta low for 1 cycle -> z_inta_d follows low.
    @(negedge clk);
    z_inta = 1'b0;
    #1;
    check(inta_pulse === 1'b0, "falling z_inta keeps inta_pulse=0");
    @(posedge clk);
    #1;
    check(z_inta_d === 1'b0 && inta_pulse === 1'b0 && inta_count === 8'd1,
          "z_inta_d drops 1 cycle after z_inta falls");

    // 4. Back-to-back 1-cycle z_inta pulses separated by 1 low cycle + 8'hFF saturation.
    //    We already have count == 1; drive 259 more rising edges (total 260 edges).
    for (i = 2; i <= 260; i = i + 1) begin
      @(negedge clk);
      z_inta = 1'b1;
      #1;
      check(inta_pulse === 1'b1 && z_inta_d === 1'b0,
            $sformatf("edge %0d: inta_pulse=1 before posedge", i));
      @(posedge clk);
      #1;
      check(z_inta_d === 1'b1 && inta_pulse === 1'b0,
            $sformatf("edge %0d: z_inta_d=1 and pulse=0 after posedge", i));
      if (i <= 255) begin
        check(inta_count === i[7:0],
              $sformatf("edge %0d: inta_count=%0d exp=%0d", i, inta_count, i));
      end else begin
        check(inta_count === 8'hFF,
              $sformatf("edge %0d: inta_count=%0d expected saturation at 255", i, inta_count));
      end
      @(negedge clk);
      z_inta = 1'b0;
      @(posedge clk);
      #1;
      check(z_inta_d === 1'b0, $sformatf("edge %0d: z_inta_d cleared on low cycle", i));
    end

    // 5. Synchronous reset asserted while z_inta == 1 and inta_count == 8'hFF.
    @(negedge clk);
    z_inta = 1'b1;
    @(posedge clk);
    #1;
    check(z_inta_d === 1'b1 && inta_count === 8'hFF, "pre-reset saturated with z_inta=1");
    @(negedge clk);
    reset  = 1'b1;
    z_inta = 1'b1;
    @(posedge clk);
    #1;
    check(inta_count === 8'd0 && z_inta_d === 1'b0,
          "reset while z_inta=1 clears inta_count and z_inta_d");
    // Release reset while z_inta remains 1: fresh epoch treats z_inta=1 against z_inta_d=0 as edge 1.
    @(negedge clk);
    reset  = 1'b0;
    z_inta = 1'b1;
    #1;
    check(inta_pulse === 1'b1, "post-reset held z_inta sees fresh rising edge against cleared z_inta_d");
    @(posedge clk);
    #1;
    check(inta_count === 8'd1 && z_inta_d === 1'b1 && inta_pulse === 1'b0,
          "post-reset epoch counts 1 and latches z_inta_d=1");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CPU_RESP_MUX: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_CPU_RESP_MUX: FAIL (%0d errors)", errors);
    end
  end
endmodule

`default_nettype wire
