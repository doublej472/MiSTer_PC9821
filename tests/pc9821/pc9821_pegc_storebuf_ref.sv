// TEST REFERENCE: a frozen copy of src/pc9821/core/pc9821_pegc_storebuf.sv before its area rewrite, kept as the equivalence reference of tb_pc9821_pegc_storebuf_equiv; not maintained.
`default_nettype none

module pc9821_pegc_storebuf_ref #(
    parameter integer HOLD_CYCLES = 50,
    parameter integer GATHER_K = 4
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        in_valid,
    input  wire        in_write,
    input  wire [31:0] in_addr,
    input  wire [31:0] in_din,
    input  wire  [3:0] in_be,
    input  wire  [7:0] in_burstcount,
    input  wire        in_peg_route,
    output wire        in_ready,
    input  wire        in_rd_block,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire  [1:0] sdram_size,
    /* verilator lint_on UNUSEDSIGNAL */

    output wire [31:0] mem_addr,
    output wire [31:0] mem_din,
    output wire [31:0] mem_din_hi,
    output wire  [3:0] mem_be,
    output wire  [7:0] mem_burstcount,
    output wire        mem_valid,
    output wire        mem_write,
    output wire        mem_gath,
    output wire [440:0] mem_gath_extra,
    input  wire        mem_ready,

    output wire        busy
);

  localparam integer DEPTH = 8;
  localparam integer GENT_W = 27 + 32 + 4;

  reg  [29:0] ent_addr [0:DEPTH-1];
  reg  [31:0] ent_data [0:DEPTH-1];
  reg   [3:0] ent_be   [0:DEPTH-1];
  reg   [7:0] ent_age  [0:DEPTH-1];
  reg   [2:0] wp, rp;
  reg   [3:0] count;
  reg         pres_locked;
  reg         pres_pass;
  reg         pres_pair;
  reg   [3:0] pres_n;
  reg         hold_force_r;

  wire [2:0]  rp2    = rp + 3'd1;

  wire postable  = in_peg_route && in_write && (in_burstcount[7:1] == 7'd0);
  wire peg_stall = in_peg_route && !postable && (count != 4'd0);

  /* verilator lint_off UNUSEDSIGNAL */
  function [15:0] rowkey(input [29:0] da);
    begin
      rowkey = sdram_size[1] ? da[24:9] : {1'b0, da[22:8]};
    end
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  reg  [3:0] grp_run;
  always @* begin : grp_sel
    integer gi;
    reg [15:0] rk;
    grp_run = 4'd0;
    rk      = rowkey(ent_addr[rp]);
    for (gi = 0; gi < GATHER_K; gi = gi + 1)
      if ((gi < count) && (grp_run == 4'(gi)) && (rowkey(ent_addr[rp + 3'(gi)]) == rk))
        grp_run = 4'(gi + 1);
  end

  wire pair_ok = (count >= 4'd2) && (ent_be[rp] == 4'hF) && (ent_be[rp2] == 4'hF) &&
                 ({ent_addr[rp2], 2'b00} == ({ent_addr[rp], 2'b00} + 32'd4));

  wire age_out = (ent_age[rp] >= 8'(HOLD_CYCLES));
  wire grp_complete = pair_ok || (grp_run == 4'(GATHER_K)) || (count > grp_run) ||
                      age_out || hold_force_r;
  wire drain_ready = (count != 4'd0) && grp_complete;

  wire pass_req   = in_valid && !postable && !peg_stall && !in_rd_block;
  wire pass_withdrawn = pres_locked && pres_pass && in_rd_block;
  wire use_pass   = pres_locked ? pres_pass : pass_req;
  wire drain_pres = pres_locked ? !pres_pass : (!pass_req && drain_ready);
  wire pair_now   = pres_locked ? pres_pair : (pair_ok && !pass_req);
  wire [3:0] n_now = pres_locked ? pres_n
                                 : (pair_ok && !pass_req) ? 4'd2
                                   : (pass_req ? 4'd0 : grp_run);
  wire [3:0] pres_cnt = drain_pres ? n_now : 4'd0;

  reg  [2:0] match_idx;
  reg        match_ok;
  always @* begin : post_match
    integer mi;
    reg [2:0] off;
    match_ok  = 1'b0;
    match_idx = 3'd0;
    for (mi = 0; mi < DEPTH; mi = mi + 1) begin
      off = 3'(mi) - rp;
      if ((ent_addr[mi] == in_addr[31:2]) && ({1'b0, off} >= pres_cnt) &&
          ({1'b0, off} < count)) begin
        match_ok  = 1'b1;
        match_idx = 3'(mi);
      end
    end
  end

  wire can_combine = match_ok;
  wire can_alloc   = (count < 4'(DEPTH));
  assign busy = (count != 4'd0);

  wire mem_accept   = mem_valid && mem_ready;
  wire drain_accept = mem_accept && !use_pass;
  wire post_accept  = in_valid && postable && can_alloc;

  assign in_ready = postable ? can_alloc
                             : (mem_ready && use_pass && !pass_withdrawn);

  assign mem_addr      = use_pass ? in_addr : {ent_addr[rp], 2'b00};
  assign mem_din       = use_pass ? in_din  : ent_data[rp];
  assign mem_din_hi    = (use_pass || !pair_now) ? 32'd0 : ent_data[rp2];
  assign mem_be        = use_pass ? in_be   : ent_be[rp];
  assign mem_gath      = !use_pass && !pair_now;
  assign mem_burstcount = use_pass ? in_burstcount
                          : pair_now ? 8'd2
                            : mem_gath ? {4'd0, n_now} : 8'd1;
  assign mem_write     = use_pass ? in_write : 1'b1;
  assign mem_valid     = pass_withdrawn ? 1'b0 :
                         (pres_locked || pass_req || drain_ready);

  reg [440:0] gextra;
  always @* begin : gath_pack
    integer ej;
    gextra = 441'd0;
    for (ej = 1; ej < 8; ej = ej + 1)
      if (ej < n_now)
        gextra[(ej-1)*GENT_W +: GENT_W] = {{ent_addr[rp + 3'(ej)][24:0], 2'b00},
                                           ent_data[rp + 3'(ej)], ent_be[rp + 3'(ej)]};
  end
  assign mem_gath_extra = use_pass ? 441'd0 : gextra;

  wire block_now = (in_valid && postable && !can_alloc) ||
                   (in_valid && in_peg_route && !postable && (count != 4'd0));

  wire [31:0] be_mask   = {{8{in_be[3]}}, {8{in_be[2]}}, {8{in_be[1]}}, {8{in_be[0]}}};
  wire [31:0] merge_dat = (in_din & be_mask) | (ent_data[match_idx] & ~be_mask);

  integer i;
  always @(posedge clk) begin
    if (reset) begin
      wp <= 3'd0; rp <= 3'd0; count <= 4'd0;
      pres_locked <= 1'b0; pres_pass <= 1'b0; pres_pair <= 1'b0; pres_n <= 4'd0;
      hold_force_r <= 1'b0;
      for (i = 0; i < DEPTH; i = i + 1) ent_age[i] <= 8'd0;
    end else begin
      hold_force_r <= block_now;

      if (mem_accept) begin
        pres_locked <= 1'b0;
      end else if (pass_withdrawn) begin
        pres_locked <= 1'b0;
      end else if (mem_valid && !pres_locked) begin
        pres_locked <= 1'b1;
        pres_pass   <= pass_req;
        pres_pair   <= pair_now;
        pres_n      <= n_now;
      end

      if (drain_accept) rp <= rp + n_now[2:0];

      if (post_accept) begin
        if (can_combine) begin
          ent_data[match_idx] <= merge_dat;
          ent_be[match_idx]   <= ent_be[match_idx] | in_be;
        end else begin
          ent_addr[wp] <= in_addr[31:2];
          ent_data[wp] <= in_din;
          ent_be[wp]   <= in_be;
          wp           <= wp + 3'd1;
        end
      end

      for (i = 0; i < DEPTH; i = i + 1) begin
        if (post_accept && !can_combine && (3'(i) == wp))
          ent_age[i] <= 8'd0;
        else if (ent_age[i] != 8'hFF)
          ent_age[i] <= ent_age[i] + 8'd1;
      end

      count <= count + (post_accept && !can_combine ? 4'd1 : 4'd0)
                     - (drain_accept ? n_now : 4'd0);
    end
  end

`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && mem_accept && mem_write && pres_pass && (mem_burstcount == 8'd2))
      $fatal(1, "pc9821_pegc_storebuf: a passthrough write presented burstcount 2 -- only the pair drain may ask for the two-word write");
    if (!reset && drain_accept && pair_now &&
        ({ent_addr[rp2], 2'b00} != ({ent_addr[rp], 2'b00} + 32'd4)))
      $fatal(1, "pc9821_pegc_storebuf: a pair drain left non-adjacent dwords");
    if (!reset && drain_accept && mem_gath && (n_now > 4'(GATHER_K)))
      $fatal(1, "pc9821_pegc_storebuf: a gather drain carried %0d entries over GATHER_K=%0d", n_now, GATHER_K);
    if (!reset && post_accept && can_combine &&
        (({1'b0, match_idx} - {1'b0, rp}) < pres_cnt))
      $fatal(1, "pc9821_pegc_storebuf: a store merged into presented entry %0d (window %0d) -- the drain payload is not frozen",
             match_idx, pres_cnt);
  end
`endif

endmodule

`default_nettype wire
