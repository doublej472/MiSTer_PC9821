// The GRCG: tile fills and compares on all four GVRAM planes at once. 0x7C = mode, 0x7E = the next of four tile bytes
// B, R, G, E. An access through any plane window reaches all four planes (master.lib graph_clear).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock clk, active-high synchronous reset (clears mode, dmode, tile[0..3], tile_cnt,
//      FSM to G_IDLE, cl_valid_r to 0, and dout_q to 32'hFFFF_FFFF).
//    - SYS_CLOCK_HZ > 0 (elaboration-guarded). At SYS_CLOCK_HZ >= 80_000_000, PRESENT_REG=1
//      disables 0-cycle cl_cap so all store presentations register through cl_hold_*.
// 2. Handshakes:
//    - Register write port (port_we, port_addr, port_din): write-only (port 0x7C reads open-bus
//      0xFF on Xe10, not the mode byte; `docs/probes/RDBACK.TXT`, `docs/probes/XE10T-XE10-AUDIT.TXT`).
//      8'h7C writes mode, latches dmode when port_din[7]=1, and resets tile_cnt=0; 8'h7E writes
//      tile[tile_cnt] and increments tile_cnt (B->R->G->E). expand_gate=mode[7]; expand_gate_nx is
//      a combinational lookahead reflecting a current-cycle 0x7C write (0 during reset);
//      tcr_gate=mode[7] alone (independent of mode[6]; `docs/probes/KIT13-XE10-GDCMH.TXT`).
//    - CPU/visitor port (route_gate, cpu_valid/write/addr/din/din_z/din_f/be -> cpu_dout/ready/
//      resp_valid, rd_hold):
//      * Posted writes (cpu_write=1, dmode[3:0] != 4'hF): store_accept fires in G_IDLE, pulsing
//        cpu_ready 1 cycle later (store_ready_q) while G_STW or G_TDW drains to GVRAM.
//      * All-planes-disabled no-op writes (dmode[3:0] == 4'hF): transition G_IDLE -> G_RESP ->
//        G_IDLE (1-cycle cpu_ready, no GVRAM access).
//      * TCR reads (cpu_write=0, tcr_gate=1): G_IDLE -> G_TB -> G_TBW (1 cl_done beat per column
//        in the cpu_be span) -> G_RESP (holds while rd_hold=1, asserting cpu_ready when !rd_hold)
//        -> G_RESP2 (1-cycle cpu_resp_valid + cpu_dout) -> G_HOLD -> G_IDLE; cpu_be==4'b0 skips
//        G_TB/G_TBW straight to G_RESP.
//    - Column-access seam to pc9821_gvram_arb (cl_ready, cl_rdata, cl_done, cl_tile, cl_arm,
//      cl_cap*, cl_hold*):
//      * Capture phase (cl_cap=1, write-only, PRESENT_REG=0): 0-cycle store presentation.
//      * Held phase (cl_hold_valid=1, registered): write stores (cl_hold_write=1) use
//        cl_hold_plane_mask and cl_hold_be; TCR read bursts (cl_hold_write=0, cl_hold_burst=1)
//        use cl_hold_tcr_be (aliases be_q).
//      * cl_arm pulses on store_accept in both PRESENT_REG modes for Xe10 hold pacing.
//      * cl_done advances G_STW, G_TDW, and G_TBW beats (sim-asserted never outside those states).
//    - Telemetry: dbg_busy, dbg_rmw, dbg_write, dbg_grcg_store.
// 3. Mode asymmetry & preconditions:
//    - cpu_din_z[k] MUST equal (cpu_din[8*k+:8]==8'h00) and cpu_din_f[k] MUST equal (==8'hFF)
//      whenever cpu_valid && cpu_write && route_gate (enforced by sim-only $fatal).
//    - tdw_burst (dmode[3:0]==4'h0, aligned 16-bit pair(s), and 0xFF datum bytes in RMW) issues
//      1 or 2 (pair_both) 2-word bursts using cl_tile on both beats.
// 4. Packing & valid ranges:
//    - cpu_addr[15:0] = {page, offset[14:0]}; cl_tile[31:0] = {E, G, R, B} = {tile[3..0]}
//      (captured at store_accept so later 0x7E writes do not corrupt an in-flight store).
//    - cl_cap_plane_mask / cl_hold_plane_mask: active-high plane write mask (~dmode[3:0]).
//    - cl_hold_datum0[3:0] / cl_hold_mergeable[3:0]: per-byte ==8'h00 and intermediate-byte
//      (!=8'h00 && !=8'hFF) masks for RMW lane skip/merge.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_grcg #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input wire clk,
    input wire reset,

    // 0x7C reads open bus (docs/probes/RDBACK.TXT:152, XE10T-XE10-AUDIT.TXT W007C `w1=FFFF`); NP2kai returns the
    // mode.
    input wire       port_we,
    input wire [7:0] port_addr,
    input wire [7:0] port_din,

    output wire expand_gate,
    output wire expand_gate_nx,

    output wire tcr_gate,

    // mode[7] for a CPU access; for a GDC draw, what it latched at its start (NP2kai io/gdc_pset.c:130-137).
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

    // Column-access seam to pc9821_gvram_arb:
    // - Capture phase (cl_cap=1, write-only, PRESENT_REG=0 when SYS_CLOCK_HZ < 80 MHz):
    //   combinational 0-cycle store presentation on cl_cap_* (write plane mask on
    //   cl_cap_plane_mask = ~dmode[3:0], CPU byte-enables on cl_cap_be).
    // - Held phase (cl_hold_valid=1, registered): write stores (cl_hold_write=1) use
    //   cl_hold_plane_mask (active-high plane write mask) and cl_hold_be (walk lanes);
    //   TCR read bursts (cl_hold_write=0, cl_hold_burst=1) use cl_hold_tcr_be (CPU
    //   byte-enables defining the burst column span; aliases be_q with zero extra FFs).
    // - cl_arm pulses on store_accept in both PRESENT_REG modes so the arbiter arms
    //   Xe10 hold pacing once per CPU store.
    input  wire        cl_ready,
    input  wire [31:0] cl_rdata,
    input  wire        cl_done,
    input  wire        rd_hold,
    output wire [31:0] cl_tile,
    output wire        cl_arm,
    // Capture-phase store presentation (valid when cl_cap=1)
    output wire        cl_cap,
    output wire        cl_cap_rmw,
    output wire        cl_cap_burst,
    output wire        cl_cap_pair_high,
    output wire [15:0] cl_cap_addr,
    output wire  [3:0] cl_cap_plane_mask,
    output wire [31:0] cl_cap_wdata,
    output wire  [3:0] cl_cap_be,
    // Held-phase presentation (valid when cl_hold_valid=1)
    output wire        cl_hold_valid,
    output wire        cl_hold_write,
    output wire        cl_hold_rmw,
    output wire        cl_hold_burst,
    output wire [15:0] cl_hold_addr,
    output wire  [3:0] cl_hold_plane_mask,
    output wire  [3:0] cl_hold_tcr_be,
    output wire [31:0] cl_hold_wdata,
    output wire  [3:0] cl_hold_be,
    output wire  [3:0] cl_hold_datum0,
    output wire  [3:0] cl_hold_mergeable,

    output wire        dbg_busy,
    output wire        dbg_rmw,
    output wire        dbg_write,
    output wire        dbg_grcg_store
);

  generate if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
    pc9821_grcg_requires_positive_sys_clock_hz u_err ();
  end endgenerate

  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0] mode;
  /* verilator lint_on UNUSEDSIGNAL */
  // A GDC draw keeps its TDW/RMW function after the GRCG is turned off (NP2kai io/gdc_pset.c:130-137).
  /* verilator lint_off UNUSEDSIGNAL */   // bits 5:4 have no function
  reg [6:0] dmode;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [7:0] tile [0:3];
  reg [1:0] tile_cnt;

  assign expand_gate = mode[7];
  assign expand_gate_nx = reset ? 1'b0
                        : ((port_we && (port_addr == 8'h7C)) ? port_din[7] : mode[7]);
  // Bit 7 alone gates the compare on the Xe10 (docs/probes/KIT13-XE10-GDCMH.TXT:49 `X GDCM TCR m=C0 b=60`, :54 `m=40
  // b=F0`), where NP2kai reads plainly under C0 (i386c/cpumem.c:495).
  assign tcr_gate    = mode[7];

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
  reg  [3:0] cl_plane_mask_r;
  reg [31:0] cl_tile_r;

  integer i;

  wire [31:0] tile_w = {tile[3], tile[2], tile[1], tile[0]};
  // The tile at the store counts, not a later one: Viper CTR (SGS386 0040:0298) stores, then loads four tiles at once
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

  // A disabled plane adds nothing to the compare (NP2kai TCRRD).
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

  // Register the GRCG presentation path at >= 80 MHz to close clk_sys timing.
  localparam integer PRESENT_REG = (SYS_CLOCK_HZ >= 80_000_000) ? 1 : 0;
  wire cap_store = (PRESENT_REG == 0) && store_accept;
  assign cl_arm  = store_accept;
  assign cl_tile = cap_store ? tile_w : cl_tile_r;
  assign cl_cap_burst  = tdw_burst;
  assign cl_cap_pair_high = pair_high;
  assign cl_cap_addr        = {cpu_addr[15], cpu_addr[14:2], tdw_burst && pair_high ? 2'b10 : 2'b00};
  assign cl_cap_plane_mask  = ~dmode[3:0];
  assign cl_cap_wdata       = tdw_burst ? 32'hFFFF_FFFF : cpu_din;
  assign cl_cap_be          = cpu_be;
  assign cl_hold_valid      = cl_valid_r;
  assign cl_hold_write      = cl_write_r;
  assign cl_hold_burst      = cl_burst_r;
  assign cl_hold_addr       = cl_addr_r;
  assign cl_hold_plane_mask = cl_plane_mask_r;
  assign cl_hold_tcr_be     = be_q;
  assign cl_hold_wdata      = cl_wdata_r;
  wire cl_valid = cap_store | cl_hold_valid;
  wire cl_valid_set = store_accept |
                      ((gstate == G_TDW) && cl_done && !tdw_p1 && p_both_q) |
                      (gstate == G_TB);
  wire cl_valid_clear = cl_valid && cl_ready;
  wire [3:0] cap_din0 = cpu_din_z;
  wire [3:0] cap_dinmid = ~cpu_din_z & ~cpu_din_f;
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
      cl_datum0_r     <= 4'b1111;
      cl_mergeable_r  <= 4'b0000;
      cl_plane_mask_r <= 4'hF;
      cl_burst_r      <= 1'b0;
      cl_tile_r       <= 32'd0;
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
            cl_addr_r       <= {cpu_addr[15], cpu_addr[14:2], pair_high ? 2'b10 : 2'b00};
            cl_plane_mask_r <= 4'hF;
            cl_wdata_r      <= 32'hFFFF_FFFF;
            cl_datum0_r <= 4'b0000;
            cl_mergeable_r <= 4'b0000;
            cl_tile_r      <= tile_w;
            gstate    <= G_TDW;
          end else begin
            cl_write_r <= 1'b1;
            cl_burst_r <= 1'b0;
            cl_addr_r  <= {cpu_addr[15], cpu_addr[14:2], 2'b00};
            cl_wdata_r <= cpu_din;
            cl_datum0_r <= cap_din0;
            cl_mergeable_r  <= cap_dinmid;
            cl_plane_mask_r <= ~dmode[3:0];
            cl_tile_r       <= tile_w;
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
          cl_write_r     <= 1'b0;
          cl_burst_r     <= 1'b1;
          cl_addr_r      <= {addr_q[15], addr_q[14:2], tcr_first};
          cl_wdata_r     <= 32'd0;
          cl_datum0_r    <= 4'b1111;
          cl_mergeable_r <= 4'b0000;
          gstate         <= G_TBW;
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

  // synthesis translate_off
  wire [3:0] exp_din_z = {cpu_din[31:24] == 8'h00, cpu_din[23:16] == 8'h00,
                          cpu_din[15:8]  == 8'h00, cpu_din[7:0]   == 8'h00};
  wire [3:0] exp_din_f = {cpu_din[31:24] == 8'hFF, cpu_din[23:16] == 8'hFF,
                          cpu_din[15:8]  == 8'hFF, cpu_din[7:0]   == 8'hFF};
  always @(posedge clk) begin
    if (!reset && cpu_valid && cpu_write && route_gate &&
        ((cpu_din_z !== exp_din_z) || (cpu_din_f !== exp_din_f)))
      $fatal(1, "pc9821_grcg: cpu_din_z=%b/cpu_din_f=%b mismatch cpu_din=0x%08x (want %b/%b)",
             cpu_din_z, cpu_din_f, cpu_din, exp_din_z, exp_din_f);
    if (!reset && cl_done && (gstate != G_STW) && (gstate != G_TDW) && (gstate != G_TBW))
      $fatal(1, "pc9821_grcg: cl_done asserted outside active state (gstate=%0d)", gstate);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
