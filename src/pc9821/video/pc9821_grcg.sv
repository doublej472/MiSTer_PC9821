// PC-9821 GRCG (Graphic Charger): the four-plane GVRAM fill/compare engine. 0x7C = mode, 0x7E = the next
// of four tile bytes B,R,G,E. TCR reads use mode 0x80 (NP2kai vacctbl sends them to memtcr0/1_rd*).
// An access through any of the four plane windows aliases to all four planes at the same offset
// (master.lib graph_clear arms TDW and rep stosw's through BLUE).

`default_nettype none

module pc9821_grcg #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input wire clk,
    input wire reset,

    // The 0x7C read is open bus 0xFF: the port is write-only (docs/probes/RDBACK.TXT:152; NP2kai crtc_i7c
    // returns grcg.modereg, io/crtc.c:46-50, the weaker source). A word read at 0x7C is 0xFFFF
    // (docs/probes/XE10T-XE10-AUDIT.TXT W007C `w1=FFFF`; NP2kai minus_term gives 0x00FF, io/iocore16.tbl).
    input wire       port_we,
    input wire [7:0] port_addr,
    input wire [7:0] port_din,

    output wire expand_gate,
    output wire expand_gate_nx,

    // NP2kai sends a read in mode 0x80 to memtcr0/1_rd* and one in 0xC0 (RMW) to the plain path; the rule is at the assign.
    output wire tcr_gate,

    // The GRCG route the share presents with the access: mode[7] for a CPU access, the route a GDC
    // draw latched at its start for a GDC visit (NP2kai gdcpset_prepare, io/gdc_pset.c:130-137).
    input  wire route_gate,

    input  wire        cpu_valid,
    input  wire        cpu_write,
    input  wire [15:0] cpu_addr,
    input  wire [31:0] cpu_din,
    input  wire [3:0]  cpu_din_z,
    input  wire [3:0]  cpu_din_f,
    input  wire [3:0]  cpu_be,
    output wire [31:0] cpu_dout,
    output wire        cpu_ready,
    output wire        cpu_resp_valid,

    output reg         cl_valid,
    input  wire        cl_ready,
    output reg         cl_write,
    output reg  [15:0] cl_addr,
    output wire [3:0]  cl_be,
    output reg  [31:0] cl_wdata,
    output reg  [3:0]  cl_wbe,
    output reg         cl_burst,
    output reg  [63:0] cl_wdata2,
    output wire [31:0] cl_tile,
    output wire        cl_rmw,
    output wire        cl_cap,
    output wire        cl_arm,
    output wire        cl_cap_rmw,
    output wire  [3:0] cl_hold_be,
    output wire        cl_hold_rmw,
    output wire  [3:0] cl_hold_datum0,
    output wire  [3:0] cl_hold_mergeable,
    output wire        cl_cap_burst,
    output wire        cl_cap_pair_high,
    output wire [15:0] cl_cap_addr,
    output wire  [3:0] cl_cap_wbe,
    output wire [31:0] cl_cap_wdata,
    output wire [63:0] cl_cap_wdata2,
    output wire  [3:0] cl_cap_be,
    output wire        cl_hold_valid,
    output wire        cl_hold_write,
    output wire        cl_hold_burst,
    output wire [15:0] cl_hold_addr,
    output wire  [3:0] cl_hold_wbe,
    output wire [31:0] cl_hold_wdata,
    output wire [63:0] cl_hold_wdata2,
    input  wire [31:0] cl_rdata,
    input  wire        cl_done,
    input  wire        rd_hold,

    output wire        dbg_busy,
    output wire        dbg_rmw,
    output wire        dbg_write,
    output wire        dbg_grcg_store
);

  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] mode;
  /* verilator lint_on UNUSEDSIGNAL */
  // mode[6:0] of the last 0x7C write that armed the GRCG: a GDC draw keeps the TDW/RMW function it
  // started with after the GRCG is turned off (NP2kai picks withtdw/withrmw once per draw from
  // grcg.gdcwithgrcg, io/gdc_pset.c:130-137); while mode[7] is set it equals mode[6:0].
  /* verilator lint_off UNUSEDSIGNAL */   // bits 5:4 carry no function, kept so the register mirrors mode[6:0]
  reg [6:0] dmode;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [7:0] tile [0:3];
  reg [1:0] tile_cnt;

  assign expand_gate = mode[7];
  assign expand_gate_nx = reset ? 1'b0
                        : ((port_we && (port_addr == 8'h7C)) ? port_din[7] : mode[7]);
  // A read under 0x7C = F0 compares on the Xe10: docs/probes/XAUTO2-XE10-GDCM.TXT:45 `X GDCM TCR m=F0 b=60`
  // (m=80 reads 60, :40); NP2kai sends a 0xC0 read to the plain path (i386c/cpumem.c:495), and no capture has C0.
  assign tcr_gate    = mode[7] & (~mode[6] | mode[5] | mode[4]);

  localparam [3:0] G_IDLE  = 4'd0,
                   G_STW   = 4'd2,
                   G_TDW   = 4'd4,
                   G_TB    = 4'd5,
                   G_TBW   = 4'd13,
                   G_RESP  = 4'd6,
                   G_RESP2 = 4'd11,
                   G_HOLD  = 4'd7;

  reg [3:0]  gstate;
  reg [2:0]  tcr_i;
  reg        tdw_p1;
  reg        p_both_q;
  reg [3:0]  be_q;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] addr_q;
  /* verilator lint_on UNUSEDSIGNAL */
  reg        rmw_q;
  reg        wr_q;
  reg [31:0] dout_q;

  reg        cl_valid_r;
  reg        cl_write_r;
  reg        cl_burst_r;
  reg [15:0] cl_addr_r;
  reg [31:0] cl_wdata_r;
  reg  [3:0] cl_datum0_r;
  reg  [3:0] cl_mergeable_r;
  reg  [3:0] cl_wbe_r;
  reg [63:0] cl_wdata2_r;

  integer i;

  // Per-plane tile: {E,G,R,B} = tile[3..0].
  wire [31:0] tile_w = {tile[3], tile[2], tile[1], tile[0]};
  // The walk's tile is the tile in effect at the capture: Viper CTR (SGS386 0040:0298) issues `stosb`
  // then four `out 0x7E` tile loads, and NP2kai memtdw/memrmw write grcg.tile at the store
  // (tb_pc9821_grcg_tile_order).

  wire [1:0] tcr_first = be_q[0] ? 2'd0 : be_q[1] ? 2'd1 : be_q[2] ? 2'd2 : 2'd3;
  wire [1:0] tcr_last  = be_q[3] ? 2'd3 : be_q[2] ? 2'd2 : be_q[1] ? 2'd1 : 2'd0;
  wire [2:0] tcr_n     = {1'b0, tcr_last} - {1'b0, tcr_first} + 3'd1;
  wire [1:0] tcr_lane  = tcr_first + tcr_i[1:0];

  wire [3:0]  be_seen  = cpu_be;
  wire pair0_ok = (be_seen[1:0] == 2'b11) && (!dmode[6] || (cpu_din_f[0] && cpu_din_f[1]));
  wire pair1_ok = (be_seen[3:2] == 2'b11) && (!dmode[6] || (cpu_din_f[2] && cpu_din_f[3]));
  wire pair_low  = pair0_ok && (be_seen[3:2] == 2'b00);
  wire pair_high = pair1_ok && (be_seen[1:0] == 2'b00);
  wire pair_both = (be_seen == 4'b1111) && pair0_ok && pair1_ok;
  wire tdw_burst = cpu_write && (dmode[3:0] == 4'h0) && (pair_low || pair_high || pair_both);

  // TCR: a disabled plane contributes nothing to the OR (NP2kai TCRRD `if (!(modereg & bit))`), the result is inverted.
  wire [7:0]  tcr_byte = ~( (mode[0] ? 8'h00 : (cl_rdata[7:0]   ^ tile[0]))
                          | (mode[1] ? 8'h00 : (cl_rdata[15:8]  ^ tile[1]))
                          | (mode[2] ? 8'h00 : (cl_rdata[23:16] ^ tile[2]))
                          | (mode[3] ? 8'h00 : (cl_rdata[31:24] ^ tile[3])) );

  assign cpu_dout       = dout_q;
  assign cpu_resp_valid = (gstate == G_RESP2) && !wr_q;
  wire store_accept = (gstate == G_IDLE) && cpu_valid && route_gate && cpu_write &&
                      (dmode[3:0] != 4'hF);
  reg  store_ready_q;
  wire   resp_held      = rd_hold && !wr_q;
  assign cpu_ready      = store_ready_q || ((gstate == G_RESP) && !resp_held);

  // docs/dev/trade-candidates.md T28: at a clk_sys of 80 MHz or more a store is presented from its latched form.
  localparam integer PRESENT_REG = (SYS_CLOCK_HZ >= 80_000_000) ? 1 : 0;
  wire cap_store = (PRESENT_REG == 0) && store_accept;
  assign cl_arm  = store_accept;
  assign cl_tile = cap_store ? tile_w : cl_wdata2_r[31:0];
  assign cl_cap_burst  = tdw_burst;
  assign cl_cap_pair_high = pair_high;
  assign cl_cap_addr   = {cpu_addr[15], cpu_addr[14:2], tdw_burst && pair_high ? 2'b10 : 2'b00};
  assign cl_cap_wbe    = ~dmode[3:0];
  assign cl_cap_wdata  = tdw_burst ? 32'hFFFF_FFFF : cpu_din;
  assign cl_cap_wdata2 = {tile_w, tile_w};
  assign cl_cap_be     = cpu_be;
  assign cl_hold_valid  = cl_valid_r;
  assign cl_hold_write  = cl_write_r;
  assign cl_hold_burst  = cl_burst_r;
  assign cl_hold_addr   = cl_addr_r;
  assign cl_hold_wbe    = cl_wbe_r;
  assign cl_hold_wdata  = cl_wdata_r;
  assign cl_hold_wdata2 = cl_wdata2_r;
  assign cl_valid  = cap_store | cl_hold_valid;
  wire cl_valid_set = store_accept |
                      ((gstate == G_TDW) && cl_done && !tdw_p1 && p_both_q) |
                      (gstate == G_TB);
  wire cl_valid_clear = cl_valid && cl_ready;
  assign cl_write  = cap_store ? 1'b1 : cl_hold_write;
  assign cl_burst  = cap_store ? cl_cap_burst : cl_hold_burst;
  assign cl_addr   = cap_store ? cl_cap_addr : cl_hold_addr;
  assign cl_wbe    = cap_store ? cl_cap_wbe : cl_hold_wbe;
  assign cl_wdata  = cap_store ? cl_cap_wdata : cl_hold_wdata;
  wire [3:0] cap_din0 = cpu_din_z;
  wire [3:0] cap_dinmid = ~cpu_din_z & ~cpu_din_f;
  assign cl_wdata2 = cap_store ? cl_cap_wdata2 : cl_hold_wdata2;
  assign cl_be  = cap_store ? cl_cap_be : be_q;
  assign cl_rmw = cap_store ? dmode[6] : rmw_q;
  assign cl_cap = cap_store;
  assign cl_cap_rmw = dmode[6];
  assign cl_hold_be = be_q;
  assign cl_hold_rmw = rmw_q;
  assign cl_hold_datum0 = cl_datum0_r;
  assign cl_hold_mergeable = cl_mergeable_r;

  assign dbg_busy  = (gstate != G_IDLE);
  assign dbg_rmw   = rmw_q;
  assign dbg_write = wr_q;
  assign dbg_grcg_store = (gstate == G_IDLE) && cpu_valid && route_gate && cpu_write;

  always @(posedge clk) begin
    if (reset) begin
      mode     <= 8'h00;
      dmode    <= 7'h00;
      tile_cnt <= 2'd0;
      for (i = 0; i < 4; i = i + 1) tile[i] <= 8'h00;
      gstate   <= G_IDLE;
      tcr_i    <= 3'd0;
      tdw_p1   <= 1'b0;
      p_both_q <= 1'b0;
      store_ready_q <= 1'b0;
      be_q     <= 4'd0;
      addr_q   <= 16'd0;
      rmw_q    <= 1'b0;
      wr_q     <= 1'b0;
      dout_q   <= 32'hFFFF_FFFF;
      cl_valid_r <= 1'b0;
      cl_write_r <= 1'b0;
      cl_addr_r  <= 16'd0;
      cl_wdata_r <= 32'd0;
      cl_datum0_r <= 4'b1111;
      cl_mergeable_r <= 4'b0000;
      cl_wbe_r   <= 4'hF;
      cl_burst_r <= 1'b0;
      cl_wdata2_r <= 64'd0;
    end else begin
      if (port_we) begin
        case (port_addr)
          8'h7C: begin
            mode     <= port_din;
            if (port_din[7]) dmode <= port_din[6:0];
            tile_cnt <= 2'd0;
          end
          8'h7E: begin
            tile[tile_cnt] <= port_din;
            tile_cnt <= tile_cnt + 2'd1;
          end
          default: ;
        endcase
      end

      store_ready_q <= store_accept;

      case (gstate)
        G_IDLE: if (cpu_valid && route_gate && (cpu_write || tcr_gate)) begin
          be_q   <= cpu_be;
          addr_q <= cpu_addr;
          rmw_q  <= dmode[6];
          wr_q   <= cpu_write;
          dout_q <= cpu_write ? 32'hFFFF_FFFF : 32'd0;
          tcr_i  <= 3'd0;
          if (!cpu_write) gstate <= (cpu_be == 4'd0) ? G_RESP : G_TB;
          else if (dmode[3:0] == 4'hF) gstate <= G_RESP;
          else if (tdw_burst) begin
            tdw_p1     <= pair_high ? 1'b1 : 1'b0;
            p_both_q   <= pair_both;
            cl_write_r  <= 1'b1;
            cl_burst_r  <= 1'b1;
            cl_addr_r   <= {cpu_addr[15], cpu_addr[14:2], pair_high ? 2'b10 : 2'b00};
            cl_wbe_r    <= 4'hF;
            cl_wdata_r  <= 32'hFFFF_FFFF;
            cl_datum0_r <= 4'b0000;
            cl_mergeable_r <= 4'b0000;
            cl_wdata2_r <= {tile_w, tile_w};
            gstate    <= G_TDW;
          end else begin
            cl_write_r <= 1'b1;
            cl_burst_r <= 1'b0;
            cl_addr_r  <= {cpu_addr[15], cpu_addr[14:2], 2'b00};
            cl_wdata_r <= cpu_din;
            cl_datum0_r <= cap_din0;
            cl_mergeable_r <= cap_dinmid;
            cl_wbe_r   <= ~dmode[3:0];
            cl_wdata2_r <= {tile_w, tile_w};
            gstate   <= G_STW;
          end
        end

        G_STW: if (cl_done) gstate <= G_IDLE;

        G_TDW: if (cl_done) begin
          if (!tdw_p1 && p_both_q) begin
            tdw_p1    <= 1'b1;
            cl_addr_r  <= {addr_q[15], addr_q[14:2], 2'b10};
          end else begin
            cl_burst_r <= 1'b0;
            gstate   <= G_IDLE;
          end
        end

        G_TB: begin
          cl_write_r <= 1'b0;
          cl_burst_r <= 1'b1;
          cl_addr_r  <= {addr_q[15], addr_q[14:2], tcr_first};
          cl_wbe_r   <= be_q;
          cl_wdata_r <= 32'd0;
          cl_datum0_r <= 4'b1111;
          cl_mergeable_r <= 4'b0000;
          gstate   <= G_TBW;
        end
        G_TBW: if (cl_done) begin
          if (be_q[tcr_lane]) dout_q[{tcr_lane, 3'b000} +: 8] <= tcr_byte;
          if (tcr_i == tcr_n - 3'd1) begin
            cl_burst_r <= 1'b0;
            gstate   <= G_RESP;
          end else tcr_i <= tcr_i + 3'd1;
        end

        G_RESP:  gstate <= wr_q ? G_IDLE : resp_held ? G_RESP : G_RESP2;
        G_RESP2: gstate <= G_HOLD;
        G_HOLD:  gstate <= G_IDLE;
        default: gstate <= G_IDLE;
      endcase

      cl_valid_r <= (cl_valid_set | cl_valid_r) & ~cl_valid_clear;
    end
  end

endmodule

`default_nettype wire
