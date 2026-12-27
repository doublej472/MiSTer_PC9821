
module pc9821_cpu_bus_bridge (
    input  wire        clk,
    input  wire        reset_n,
    input  wire        cpu_ce,

    input  wire        c_valid,
    input  wire        c_inta,
    output wire        p_valid,
    output wire        p_inta,
    input  wire        p_ready,
    output wire        c_ready,
    input  wire        p_resp_valid,
    input  wire [31:0] p_din,
    output wire        c_resp_valid,
    output wire [31:0] c_din,

    input  wire        p_flush_req,
    output wire        c_flush_req,
    input  wire        c_flush_busy,
    output wire        p_flush_busy,
    input  wire        c_flush_done,
    output wire        p_flush_done,

    input  wire        p_snoop_valid,
    input  wire [31:0] p_snoop_addr,
    output wire        c_snoop_valid,
    output wire [31:0] c_snoop_addr,
    output wire        p_snoop_busy,

    input  wire        c_triple_fault,
    output wire        p_triple_fault,
    input  wire [2:0]  c_dbg_pulse,
    output wire [2:0]  p_dbg_pulse
);

  reg acc_pend;
  always @(posedge clk) begin
    if (cpu_ce)                  acc_pend <= 1'b0;
    else if (p_valid && p_ready) acc_pend <= 1'b1;
  end
  assign p_valid = c_valid && !acc_pend;
  assign p_inta  = c_inta  && !acc_pend;
  assign c_ready = p_ready || acc_pend;

  // At most one line fill's four dwords wait (src/z486/memory.sv burstcount); count is 3 bits, the pointers 2.
  localparam integer RESP_DEPTH = 4;
  reg [31:0] fifo_q [0:3];
  reg [1:0]  rd_ptr, wr_ptr;
  reg [2:0]  count;
  wire       fifo_empty = (count == 3'd0);
  wire       push = p_resp_valid && (!cpu_ce || !fifo_empty);
  wire       pop  = cpu_ce && !fifo_empty;
  always @(posedge clk) begin
    if (push) fifo_q[wr_ptr] <= p_din;
  end
  always @(posedge clk) begin
    if (!reset_n) begin
      rd_ptr <= 2'd0;
      wr_ptr <= 2'd0;
      count  <= 3'd0;
    end else begin
      if (push) wr_ptr <= wr_ptr + 2'd1;
      if (pop)  rd_ptr <= rd_ptr + 2'd1;
      count <= count + {2'd0, push} - {2'd0, pop};
    end
  end
  assign c_resp_valid = fifo_empty ? p_resp_valid : 1'b1;
  assign c_din        = fifo_empty ? p_din : fifo_q[rd_ptr];

  reg flush_pend;
  always @(posedge clk) flush_pend <= c_flush_req & ~cpu_ce;
  assign c_flush_req  = p_flush_req | flush_pend;
  assign p_flush_busy = c_flush_busy | flush_pend;
  assign p_flush_done = c_flush_done & cpu_ce;

  reg        snoop_pend;
  reg [31:0] snoop_addr_q;
  always @(posedge clk) begin
    if (p_snoop_valid) begin
      snoop_pend   <= 1'b1;
      snoop_addr_q <= p_snoop_addr;
    end else if (snoop_pend && cpu_ce)
      snoop_pend   <= 1'b0;
  end
  localparam [2:0] SNOOP_RUN_MAX = 3'd5;
  reg       snoop_rest;
  reg [2:0] snoop_run;
  always @(posedge clk) begin
    if (!reset_n) begin
      snoop_rest <= 1'b0;
      snoop_run  <= 3'd0;
    end else if (cpu_ce) begin
      snoop_rest <= snoop_pend && (snoop_run == SNOOP_RUN_MAX - 3'd1);
      snoop_run  <= snoop_pend ? snoop_run + 3'd1 : 3'd0;
    end
  end
  assign c_snoop_valid = snoop_pend;
  assign c_snoop_addr  = snoop_addr_q;
  assign p_snoop_busy  = snoop_pend | snoop_rest;

  assign p_triple_fault = c_triple_fault & cpu_ce;
  assign p_dbg_pulse    = c_dbg_pulse & {3{cpu_ce}};

  // synthesis translate_off
  always @(posedge clk) begin
    if (reset_n && push && !pop && count == 3'(RESP_DEPTH))
      $fatal(1, "pc9821_cpu_bus_bridge: a fifth response beat while four wait for the CPU (more than one read's beats outstanding)");
    if (p_flush_req && flush_pend)
      $fatal(1, "pc9821_cpu_bus_bridge: a flush request while the previous one still waits for the CPU");
    if (p_snoop_valid && snoop_pend)
      $fatal(1, "pc9821_cpu_bus_bridge: a DMA snoop while the previous one still waits for the CPU (the platform accepted two writes inside one disabled run - the DMA-write back-pressure failed)");
    if (p_snoop_valid && snoop_rest)
      $fatal(1, "pc9821_cpu_bus_bridge: a DMA snoop while the CPU's rest edge after a run of snooped edges is still owed (the DMA-write back-pressure failed)");
    if (reset_n && cpu_ce && snoop_rest && snoop_pend)
      $fatal(1, "pc9821_cpu_bus_bridge: a snoop on the CPU's rest edge (more than SNOOP_RUN_MAX consecutive enabled edges carried a snoop)");
  end
// synthesis translate_on

endmodule
