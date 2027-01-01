`timescale 1ns/1ps
`default_nettype none

// Sim-only bus-functional model (BFM) for z486 inside pc9821_system testbenches.
// Matches tests/pc9821/z486_stub.sv and src/z486/z486.sv port/parameter contracts
// identically while allowing single- and multi-DUT benches to issue real CPU bus cycles
// (I/O, memory, line read, 2-cycle INTA) and observe z486 public input pins through
// z486_bfm_pkg with zero hierarchical peeks or pokes into pc9821_system.

package z486_bfm_pkg;
  localparam int MAX_INST = 4;

  int    num_inst = 0;
  string inst_path[MAX_INST];

  // Per-instance request channel (driven by testbench, consumed by z486 BFM on clk).
  logic         req_tog   [MAX_INST] = '{default: 1'b0};
  logic         req_write [MAX_INST] = '{default: 1'b0};
  logic         req_io    [MAX_INST] = '{default: 1'b0};
  logic         req_line  [MAX_INST] = '{default: 1'b0};
  logic [31:2]  req_addr  [MAX_INST] = '{default: 30'd0};
  logic  [3:0]  req_be    [MAX_INST] = '{default: 4'h0};
  logic  [7:0]  req_burst [MAX_INST] = '{default: 8'd1};
  logic [31:0]  req_wdata [MAX_INST] = '{default: 32'd0};

  // Per-instance response channel (driven by z486 BFM on clk, observed by testbench).
  logic         rsp_tog         [MAX_INST] = '{default: 1'b0};
  logic [31:0]  rsp_rdata       [MAX_INST] = '{default: 32'd0};
  logic [127:0] rsp_line        [MAX_INST] = '{default: 128'd0};
  int           rsp_wait_cycles [MAX_INST] = '{default: 0};

  // Per-instance two-cycle INTA channel (toggle inta_req_tog to run INTA1+INTA2 and read vector).
  logic         inta_req_tog [MAX_INST] = '{default: 1'b0};
  logic         inta_ack_tog [MAX_INST] = '{default: 1'b0};
  logic  [7:0]  inta_vec     [MAX_INST] = '{default: 8'h00};
  logic         auto_inta_en [MAX_INST] = '{default: 1'b0};

  // Per-instance CPU-pin observations (public ports of z486 driven by pc9821_system).
  logic         obs_reset_n     [MAX_INST] = '{default: 1'b0};
  logic         obs_intr        [MAX_INST] = '{default: 1'b0};
  logic         obs_nmi         [MAX_INST] = '{default: 1'b0};
  logic         obs_a20_enable  [MAX_INST] = '{default: 1'b0};
  logic         obs_snoop_valid [MAX_INST] = '{default: 1'b0};
  logic [31:0]  obs_snoop_addr  [MAX_INST] = '{default: 32'd0};
  logic         obs_cache_flush [MAX_INST] = '{default: 1'b0};
  logic         obs_win0_unmap  [MAX_INST] = '{default: 1'b0};
  logic [31:0]  obs_ram_top     [MAX_INST] = '{default: 32'd0};
  int           obs_inta_acks   [MAX_INST] = '{default: 0};

  function automatic int register_inst(input string path);
    int id;
    begin
      if (num_inst >= MAX_INST)
        $fatal(1, "z486_bfm_pkg: exceeded MAX_INST (%0d) while registering %s", MAX_INST, path);
      id = num_inst;
      inst_path[id] = path;
      num_inst = num_inst + 1;
      return id;
    end
  endfunction

  function automatic bit str_contains(input string hay, input string needle);
    int hlen, nlen, i, j;
    bit matched;
    begin
      hlen = hay.len();
      nlen = needle.len();
      if (nlen == 0) return 1'b1;
      if (nlen > hlen) return 1'b0;
      for (i = 0; i <= hlen - nlen; i = i + 1) begin
        matched = 1'b1;
        for (j = 0; j < nlen; j = j + 1) begin
          if (hay.getc(i + j) != needle.getc(j)) begin
            matched = 1'b0;
            break;
          end
        end
        if (matched) return 1'b1;
      end
      return 1'b0;
    end
  endfunction

  function automatic int find_inst(input string substr);
    int i;
    begin
      for (i = 0; i < num_inst; i = i + 1) begin
        if (str_contains(inst_path[i], substr)) return i;
      end
      $fatal(1, "z486_bfm_pkg: no registered z486 instance matches '%s' (num_inst=%0d)",
             substr, num_inst);
      return -1;
    end
  endfunction

  task automatic bfm_reset_inst(input int id);
    begin
      req_tog[id]      = 1'b0;
      rsp_tog[id]      = 1'b0;
      inta_req_tog[id] = 1'b0;
      inta_ack_tog[id] = 1'b0;
      auto_inta_en[id] = 1'b0;
    end
  endtask
endpackage

module z486 #(
    parameter PROTECT_UMA_ROM = 0,
    parameter DCACHE_SET_BITS = 7,
    parameter ICACHE_SET_BITS = 7,
    parameter ENABLE_X87 = 0,
    parameter ENABLE_DEVICE_MMIO = 0,
    parameter [31:0] DEVICE_MMIO_MASK = 32'hff00_0000,
    parameter [31:0] A20_MASK_OFF = 32'hffef_ffff,
    parameter [31:0] A20_MASK_ON  = 32'hffff_ffff,
    parameter        VGA_ENABLE = 0,
    parameter        VGA_PRE_WRAP = 1,
    parameter [1:0]  VGA_CLASS = 2'd1,
    parameter [31:0] VGA_BASE = 32'h000a_0000,
    parameter [31:0] VGA_TOP  = 32'h000b_ffff,
    parameter        APERTURE_ENABLE = 0,
    parameter [1:0]  APERTURE_CLASS = 2'd1,
    parameter [31:0] APERTURE_BASE = 32'h000a_0000,
    parameter [31:0] APERTURE_TOP  = 32'h000f_ffff,
    parameter        DEVWIN_ENABLE = 0,
    parameter [1:0]  DEVWIN_CLASS = 2'd2,
    parameter [31:0] DEVWIN_BASE = 32'h000e_0000,
    parameter [31:0] DEVWIN_TOP  = 32'h000e_7fff,
    parameter        DEVWIN1_ENABLE = 0,
    parameter [31:0] DEVWIN1_BASE = 32'h00f0_0000,
    parameter [31:0] DEVWIN1_TOP  = 32'h00f7_ffff,
    parameter        ALIAS_ENABLE = 0,
    parameter [1:0]  ALIAS_CLASS = 2'd1,
    parameter [31:0] ALIAS0_BASE = 32'h00f0_0000,
    parameter [31:0] ALIAS0_TOP  = 32'h00ff_ffff,
    parameter [31:0] ALIAS1_BASE = 32'hfff0_0000,
    parameter [31:0] ALIAS1_TOP  = 32'hfff7_ffff,
    parameter [31:0] ALIAS2_BASE = 32'hffff_8000,
    parameter [31:0] ALIAS2_TOP  = 32'hffff_ffff,
    parameter        WIN0_ENABLE = 0,
    parameter [1:0]  WIN0_CLASS = 2'd2,
    parameter [31:0] WIN0_BASE = 32'h0008_0000,
    parameter [31:0] WIN0_TOP  = 32'h0009_ffff,
    parameter        NO_ALLOC_ENABLE = 0,
    parameter [1:0]  NO_ALLOC_CLASS = 2'd2,
    parameter [31:0] NO_ALLOC_BOUND = 32'h0800_0000,
    parameter        RAM_BOUND_ENABLE = 0,
    parameter        LFB_DEVICE_PAGE = 1,
    parameter        AT_IO_UNORDERED = 1,
    parameter bit    ENABLE_HW_DEBUG = 1'b0,
    parameter        ENABLE_DEBUG_TELEMETRY = 0,
    parameter [1:0]  FILL_MODE = 2'd0
) (
    input  wire         clk,
    input  wire         reset_n,
    input  wire         device_mmio_enable,
    input  wire [31:0]  device_mmio_base,
    input  wire [31:0]  ram_cache_top,
    input  wire         win0_unmapped,

    output wire [31:2]  addr,
    output wire  [3:0]  be,
    output wire  [7:0]  burstcount,
    output wire         line_read,
    input  wire [31:0]  din,
    input  wire [127:0] line_din,
    output wire [31:0]  dout,
    output wire         valid,
    input  wire         ready,
    output wire         write,
    output wire         io,
    input  wire         resp_valid,
    input  wire         line_resp_valid,

    input  wire         intr,
    input  wire         nmi,
    output wire         inta,

    input  wire [31:0]  snoop_addr,
    input  wire         snoop_valid,

    input  wire         cache_flush,
    output wire         cache_flush_busy,
    output wire         cache_flush_done,

    input  wire         a20_enable,
    input  wire         fast_off_req,
    input  wire         cache_off_req,
    input  wire         x87_off_req,
    input  wire         single_step,

    output wire [15:0]  dbg_CS,
    output wire [31:0]  dbg_EIP,
    output wire [31:0]  dbg_CS_base,
    output wire         dbg_pe,
    output wire         dbg_vm,
    output wire [31:0]  dbg_x87_state,

    output wire         x87_ferr,
    input  wire         x87_ignne,

    input  wire  [4:0]  hw_dbg_sel,
    output wire [31:0]  hw_dbg_data,
    output wire         hw_dbg_issue_valid,
    output wire [31:0]  hw_dbg_issue_eip,
    output wire [15:0]  hw_dbg_issue_cs,
    output wire [11:0]  hw_dbg_uip,
    output wire         hw_dbg_event_valid,
    output wire  [7:0]  hw_dbg_event_vector,
    output wire         hw_dbg_exc_valid,
    output wire  [7:0]  hw_dbg_exc_vector,
    output wire         hw_dbg_halted,
    output wire         hw_dbg_fetch_valid,
    output wire [31:0]  hw_dbg_fetch_eip,

    output reg          triple_fault_reset
);
  /* verilator lint_off UNUSEDSIGNAL */
  wire _unused_ok = &{1'b0, device_mmio_enable, device_mmio_base, fast_off_req,
                      cache_off_req, x87_off_req, single_step, x87_ignne, hw_dbg_sel};
  /* verilator lint_on UNUSEDSIGNAL */

  int my_id = -1;
  initial begin
    my_id = z486_bfm_pkg::register_inst($sformatf("%m"));
  end

  reg [31:2] addr_r       = 30'd0;
  reg  [3:0] be_r         = 4'd0;
  reg  [7:0] burst_r      = 8'd1;
  reg        line_read_r  = 1'b0;
  reg [31:0] dout_r       = 32'd0;
  reg        valid_r      = 1'b0;
  reg        write_r      = 1'b0;
  reg        io_r         = 1'b0;
  reg        inta_r       = 1'b0;

  assign addr        = addr_r;
  assign be          = be_r;
  assign burstcount  = burst_r;
  assign line_read   = line_read_r;
  assign dout        = dout_r;
  assign valid       = valid_r;
  assign write       = write_r;
  assign io          = io_r;
  assign inta        = inta_r;

  assign dbg_CS        = 16'd0;
  assign dbg_EIP       = 32'd0;
  assign dbg_CS_base   = 32'd0;
  assign dbg_pe        = 1'b0;
  assign dbg_vm        = 1'b0;
  assign dbg_x87_state = 32'd0;
  assign x87_ferr      = 1'b0;
  assign hw_dbg_data   = 32'd0;
  assign hw_dbg_issue_valid  = 1'b0;
  assign hw_dbg_issue_eip    = 32'd0;
  assign hw_dbg_issue_cs     = 16'd0;
  assign hw_dbg_uip          = 12'd0;
  assign hw_dbg_event_valid  = 1'b0;
  assign hw_dbg_event_vector = 8'd0;
  assign hw_dbg_exc_valid    = 1'b0;
  assign hw_dbg_exc_vector   = 8'd0;
  assign hw_dbg_halted       = 1'b0;
  assign hw_dbg_fetch_valid  = 1'b0;
  assign hw_dbg_fetch_eip    = 32'd0;
  assign cache_flush_busy    = 1'b0;
  assign cache_flush_done    = cache_flush;

  localparam [2:0] B_IDLE     = 3'd0,
                   B_ADDR     = 3'd1,
                   B_RESP     = 3'd2,
                   B_INTA1    = 3'd3,
                   B_INTA_GAP = 3'd4,
                   B_INTA2    = 3'd5;

  reg [2:0] b_st       = B_IDLE;
  reg       seen_req   = 1'b0;
  reg       seen_inta  = 1'b0;
  reg [1:0] inta_gap   = 2'd0;
  reg [5:0] sched_clk  = 6'd0;
  int       wait_cnt   = 0;

  always @(posedge clk) begin
    triple_fault_reset <= 1'b0;
    if (my_id >= 0 && my_id < z486_bfm_pkg::MAX_INST) begin
      z486_bfm_pkg::obs_reset_n[my_id]     <= reset_n;
      z486_bfm_pkg::obs_intr[my_id]        <= intr;
      z486_bfm_pkg::obs_nmi[my_id]         <= nmi;
      z486_bfm_pkg::obs_a20_enable[my_id]  <= a20_enable;
      z486_bfm_pkg::obs_snoop_valid[my_id] <= snoop_valid;
      z486_bfm_pkg::obs_snoop_addr[my_id]  <= snoop_addr;
      z486_bfm_pkg::obs_cache_flush[my_id] <= cache_flush;
      z486_bfm_pkg::obs_win0_unmap[my_id]  <= win0_unmapped;
      z486_bfm_pkg::obs_ram_top[my_id]     <= ram_cache_top;

      if (!reset_n) begin
        if (b_st == B_ADDR || b_st == B_RESP)
          z486_bfm_pkg::rsp_tog[my_id] <= seen_req;
        if (b_st == B_INTA1 || b_st == B_INTA_GAP || b_st == B_INTA2)
          z486_bfm_pkg::inta_ack_tog[my_id] <= seen_inta;
        b_st        <= B_IDLE;
        valid_r     <= 1'b0;
        write_r     <= 1'b0;
        io_r        <= 1'b0;
        line_read_r <= 1'b0;
        inta_r      <= 1'b0;
        inta_gap    <= 2'd0;
        sched_clk   <= 6'd0;
        wait_cnt    <= 0;
        seen_req    <= z486_bfm_pkg::req_tog[my_id];
        seen_inta   <= z486_bfm_pkg::inta_req_tog[my_id];
        z486_bfm_pkg::obs_inta_acks[my_id] <= 0;
      end else begin
        if (inta_r && ready)
          z486_bfm_pkg::obs_inta_acks[my_id] <= z486_bfm_pkg::obs_inta_acks[my_id] + 1;

        if (z486_bfm_pkg::auto_inta_en[my_id]) begin
          sched_clk <= (sched_clk == 6'd49) ? 6'd0 : sched_clk + 6'd1;
          inta_r    <= ((sched_clk >= 6'd8)  && (sched_clk < 6'd10)) ||
                       ((sched_clk >= 6'd20) && (sched_clk < 6'd22));
        end else begin
          // Bus + 2-cycle INTA transaction FSM.
          case (b_st)
            B_IDLE: begin
              valid_r <= 1'b0;
              inta_r  <= 1'b0;
              if (z486_bfm_pkg::req_tog[my_id] != seen_req) begin
                seen_req    <= z486_bfm_pkg::req_tog[my_id];
                addr_r      <= z486_bfm_pkg::req_addr[my_id];
                be_r        <= z486_bfm_pkg::req_be[my_id];
                burst_r     <= z486_bfm_pkg::req_burst[my_id];
                line_read_r <= z486_bfm_pkg::req_line[my_id];
                dout_r      <= z486_bfm_pkg::req_wdata[my_id];
                write_r     <= z486_bfm_pkg::req_write[my_id];
                io_r        <= z486_bfm_pkg::req_io[my_id];
                valid_r     <= 1'b1;
                wait_cnt    <= 0;
                b_st        <= B_ADDR;
              end else if (z486_bfm_pkg::inta_req_tog[my_id] != seen_inta) begin
                seen_inta <= z486_bfm_pkg::inta_req_tog[my_id];
                io_r      <= 1'b0;
                write_r   <= 1'b0;
                valid_r   <= 1'b0;
                inta_r    <= 1'b1;
                b_st      <= B_INTA1;
              end
            end

            B_ADDR: begin
              wait_cnt <= wait_cnt + 1;
              if (ready) begin
                valid_r <= 1'b0;
                if (write_r) begin
                  z486_bfm_pkg::rsp_wait_cycles[my_id] <= wait_cnt + 1;
                  z486_bfm_pkg::rsp_tog[my_id]         <= seen_req;
                  b_st                                 <= B_IDLE;
                end else if (!line_read_r && resp_valid) begin
                  z486_bfm_pkg::rsp_rdata[my_id]       <= din;
                  z486_bfm_pkg::rsp_wait_cycles[my_id] <= wait_cnt + 1;
                  z486_bfm_pkg::rsp_tog[my_id]         <= seen_req;
                  b_st                                 <= B_IDLE;
                end else if (line_read_r && line_resp_valid) begin
                  z486_bfm_pkg::rsp_line[my_id]        <= line_din;
                  z486_bfm_pkg::rsp_wait_cycles[my_id] <= wait_cnt + 1;
                  z486_bfm_pkg::rsp_tog[my_id]         <= seen_req;
                  b_st                                 <= B_IDLE;
                end else begin
                  b_st <= B_RESP;
                end
              end
            end

            B_RESP: begin
              wait_cnt <= wait_cnt + 1;
              if (!line_read_r && resp_valid) begin
                z486_bfm_pkg::rsp_rdata[my_id]       <= din;
                z486_bfm_pkg::rsp_wait_cycles[my_id] <= wait_cnt + 1;
                z486_bfm_pkg::rsp_tog[my_id]         <= seen_req;
                b_st                                 <= B_IDLE;
              end else if (line_read_r && line_resp_valid) begin
                z486_bfm_pkg::rsp_line[my_id]        <= line_din;
                z486_bfm_pkg::rsp_wait_cycles[my_id] <= wait_cnt + 1;
                z486_bfm_pkg::rsp_tog[my_id]         <= seen_req;
                b_st                                 <= B_IDLE;
              end
            end

            B_INTA1: begin
              if (ready) begin
                inta_r   <= 1'b0;
                inta_gap <= 2'd2;
                b_st     <= B_INTA_GAP;
              end
            end

            B_INTA_GAP: begin
              if (inta_gap == 2'd0) begin
                inta_r <= 1'b1;
                b_st   <= B_INTA2;
              end else begin
                inta_gap <= inta_gap - 2'd1;
              end
            end

            B_INTA2: begin
              if (ready) begin
                inta_r <= 1'b0;
                z486_bfm_pkg::inta_vec[my_id]     <= din[7:0];
                z486_bfm_pkg::inta_ack_tog[my_id] <= seen_inta;
                b_st <= B_IDLE;
              end
            end

            default: b_st <= B_IDLE;
          endcase
        end
      end
    end
  end

endmodule

`default_nettype wire
