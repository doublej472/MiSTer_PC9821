
module pc9821_cpu_clk #(
    parameter int SIM_ENA_ROUTE_PS = 0
) (
    input  wire clk,
    input  wire ce_next,
    output wire ce,
    output wire gclk
);
/* verilator lint_off PROCASSINIT */
reg ce_q    = 1'b1;
reg ce_fall = 1'b1;
always @(posedge clk) ce_q    <= ce_next;
always @(negedge clk) ce_fall <= ce_next;
assign ce = ce_q;
`ifdef VERILATOR
    wire ena_routed;
    if (SIM_ENA_ROUTE_PS == 0) begin : g_route0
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
