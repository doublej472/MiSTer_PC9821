
// Glitch-free gated CPU clock generator backed by Cyclone V `cyclonev_clkena`.
//
// Port contract:
// - Clock / reset: single ungated `clk` input; no reset port. All internal enable stages
//   (`ce_q`, `ce_fall`, and `cyclonev_clkena` / sim `ena_reg`) power up to `1'b1`.
//   FPGA synthesis depends on the Intel/Altera Cyclone V `cyclonev_clkena` primitive;
//   the structural `` `ifdef VERILATOR `` branch models the 2-stage falling-edge enable
//   and optional routing delay for simulation.
// - Handshake: `ce_next` MUST be a registered level in the `clk` domain (launching on `posedge clk`,
//   stable across both `negedge N` where `ce_fall` captures it and `posedge N+1` where `ce_q`
//   captures it), producing registered platform-side `ce` and gated clock `gclk` (held low when
//   disabled).
// - Latency / mode asymmetry: timing alignment for a `ce_next` value launched on posedge N:
//     negedge N   : `ce_fall <= ce_next` (stage 1: gives full-period route into clock block)
//     posedge N+1 : `ce <= ce_next`      (platform observes `ce` during cycle N+1)
//     negedge N+1 : `ena_reg <= ce_fall` (stage 2: internal to `cyclonev_clkena`)
//     posedge N+2 : `gclk` rises iff `ce` was `1` during cycle N+1 (`gclk = clk & ena_reg`).
// - Packing / valid ranges: all ports 1-bit active-high; `SIM_ENA_ROUTE_PS` is the
//   simulation-only route delay in picoseconds on the full-period negedge-to-negedge path from
//   `ce_fall` to `ena_reg`, valid in `[0, T_clk - t_setup)` (negative values are elaboration-
//   guarded; ignored in synthesis).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_clk #(
    parameter int SIM_ENA_ROUTE_PS = 0
) (
    input  wire clk,
    input  wire ce_next,
    output wire ce,
    output wire gclk
);
  generate
    if (SIM_ENA_ROUTE_PS < 0) begin : g_bad_sim_ena_route_ps
      pc9821_cpu_clk_requires_sim_ena_route_ps_ge_0 bad_sim_ena_route_ps ();
    end
  endgenerate

  /* verilator lint_off PROCASSINIT */
  reg ce_q    = 1'b1;
  reg ce_fall = 1'b1;
  always @(posedge clk) ce_q    <= ce_next;
  always @(negedge clk) ce_fall <= ce_next;
  assign ce = ce_q;
`ifdef VERILATOR
  wire ena_routed;
  if (SIM_ENA_ROUTE_PS <= 0) begin : g_route0
    assign ena_routed = ce_fall;
  end else begin : g_route
    assign #(SIM_ENA_ROUTE_PS * 1ps) ena_routed = ce_fall;
  end
  reg ena_reg = 1'b1;
  always @(negedge clk) ena_reg <= ena_routed;
  /* verilator lint_on PROCASSINIT */
  assign gclk = clk & ena_reg;
`else
  /* verilator lint_on PROCASSINIT */
  cyclonev_clkena #(
      .clock_type("Global Clock"),
      .ena_register_mode("falling edge"),
      .ena_register_power_up("high"),
      .disable_mode("low"),
      .test_syn("high")
  ) u_clkena (
      .inclk(clk), .ena(ce_fall), .enaout(), .outclk(gclk)
  );
`endif
endmodule

`default_nettype wire
