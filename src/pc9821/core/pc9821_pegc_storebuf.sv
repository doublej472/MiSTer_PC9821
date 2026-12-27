// Posted PEGC store buffer, drained as gather-RMW sessions (src/memory/sdram.v); docs/dev/trade-candidates.md T21.

`default_nettype none

module pc9821_pegc_storebuf #(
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
  localparam integer AGE_W = $clog2(HOLD_CYCLES + 1);
  localparam integer GENT_W = 27 + 32 + 4;

  reg  [16:0] ent_addr [0:DEPTH-1];
  reg   [7:0] hi_r;
  reg  [31:0] ent_data [0:DEPTH-1];
  reg   [3:0] ent_be   [0:DEPTH-1];
  reg [AGE_W-1:0] ent_age [0:DEPTH-1];
  reg   [DEPTH-1:0] ent_aged;          // ent_age has reached HOLD_CYCLES
  reg   [2:0] wp, rp;
  reg   [3:0] count;
  reg         pres_locked;
  reg         pres_pass;
  reg         pres_pair;
  reg   [3:0] pres_n;
  reg         hold_force_r;
  reg  [16:0] last_addr;
  wire [DEPTH-1:0] nx_adj;
  wire [DEPTH-1:0] nx_row_lg;
  wire [DEPTH-1:0] nx_row_sm;
  reg  [DEPTH-1:0] nx_adj_r, nx_row_lg_r, nx_row_sm_r;
  reg  [16:0] prev_addr;
  reg         nx_fresh;
  reg   [2:0] nx_fresh_i;
  wire        fresh_adj = ({1'b0, last_addr} == ({1'b0, prev_addr} + 18'd1));
  wire        fresh_lg  = (last_addr[16:9] == prev_addr[16:9]);
  wire        fresh_sm  = (last_addr[16:8] == prev_addr[16:8]);
  wire [DEPTH-1:0] fresh_m = nx_fresh ? (DEPTH'(1) << nx_fresh_i) : {DEPTH{1'b0}};
  assign nx_adj    = (nx_adj_r    & ~fresh_m) | ({DEPTH{fresh_adj}} & fresh_m);
  assign nx_row_lg = (nx_row_lg_r & ~fresh_m) | ({DEPTH{fresh_lg}}  & fresh_m);
  assign nx_row_sm = (nx_row_sm_r & ~fresh_m) | ({DEPTH{fresh_sm}}  & fresh_m);

  localparam integer NB   = 4;
  localparam integer NBL  = 2;
  generate
    if (HOLD_CYCLES < 1) begin : gen_hold_check
      initial $error("pc9821_pegc_storebuf: HOLD_CYCLES=%0d must be at least 1", HOLD_CYCLES);
    end
    if (GATHER_K > NB) begin : gen_k_check
      initial $error("pc9821_pegc_storebuf: GATHER_K=%0d exceeds the %0d-entry head window (the controller's GATHER_K is 4)", GATHER_K, NB);
    end
  endgenerate
  wire [NBL-1:0] rpb = rp[NBL-1:0];
  reg  [16:0] bk_addr [0:NB-1];
  reg  [31:0] bk_data [0:NB-1];
  reg   [3:0] bk_be   [0:NB-1];
  always @* begin : bank_read
    integer b;
    reg bpos;
    for (b = 0; b < NB; b = b + 1) begin
      bpos = rp[2] ^ (b[NBL-1:0] < rpb);
      bk_addr[b] = bpos ? ent_addr[(b + NB)] : ent_addr[b];
      bk_data[b] = bpos ? ent_data[(b + NB)] : ent_data[b];
      bk_be[b]   = bpos ? ent_be[(b + NB)]   : ent_be[b];
    end
  end
  reg  [16:0] win_addr [0:NB-1];
  reg  [31:0] win_data [0:NB-1];
  reg   [3:0] win_be   [0:NB-1];
  always @* begin : win_rot
    integer j;
    reg [NBL-1:0] bsel;
    for (j = 0; j < NB; j = j + 1) begin
      bsel = rpb + NBL'(j);
      win_addr[j] = bk_addr[bsel];
      win_data[j] = bk_data[bsel];
      win_be[j]   = bk_be[bsel];
    end
  end

  wire postable  = in_peg_route && in_write && (in_burstcount[7:1] == 7'd0);
  wire peg_stall = in_peg_route && !postable && (count != 4'd0);

  /* verilator lint_off UNUSEDSIGNAL */
  function [15:0] rowkey(input [16:0] da);
    begin
      rowkey = sdram_size[1] ? {8'd0, da[16:9]} : {7'd0, da[16:8]};
    end
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  wire [DEPTH-1:0] nx_row = sdram_size[1] ? nx_row_lg : nx_row_sm;
  reg  [3:0] grp_run;
  always @* begin : grp_sel
    integer gi;
    grp_run = 4'd0;
    for (gi = 0; gi < GATHER_K; gi = gi + 1)
      if ((gi < count) && (grp_run == 4'(gi)) && ((gi == 0) || nx_row[3'(rp + 3'(gi - 1))]))
        grp_run = 4'(gi + 1);
  end

  wire pair_ok = (count >= 4'd2) && (win_be[0] == 4'hF) && (win_be[1] == 4'hF) && nx_adj[rp];

  wire age_out = ent_aged[rp];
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

  wire       post_drain = pres_locked ? !pres_pass : drain_ready;
  wire [3:0] post_n     = pres_locked ? pres_n : (pair_ok ? 4'd2 : grp_run);
  wire [3:0] post_cnt   = post_drain ? post_n : 4'd0;
  reg  [DEPTH-1:0] match_hit;
  reg              match_ok;
  always @* begin : post_match
    integer mi;
    reg [2:0] off;
    match_hit = {DEPTH{1'b0}};
    for (mi = 0; mi < DEPTH; mi = mi + 1) begin
      off = 3'(mi) - rp;
      match_hit[mi] = (ent_addr[mi] == in_addr[18:2]) && ({1'b0, off} >= post_cnt) &&
                      ({1'b0, off} < count);
    end
    match_ok = |match_hit;
  end

  wire can_combine = match_ok;
  wire can_alloc   = (count < 4'(DEPTH));
  assign busy = (count != 4'd0);

  wire mem_accept   = mem_valid && mem_ready;
  wire drain_accept = mem_accept && !use_pass;
  wire post_accept  = in_valid && postable && can_alloc;

  wire alloc_now = post_accept && !can_combine;
  wire [3:0] cnt_dec  = drain_accept ? n_now : 4'd0;
  wire [3:0] cnt_base = count - cnt_dec;

  assign in_ready = postable ? can_alloc
                             : (mem_ready && use_pass && !pass_withdrawn);

  assign mem_addr      = use_pass ? in_addr : {5'd0, hi_r, win_addr[0], 2'b00};
  assign mem_din       = use_pass ? in_din  : win_data[0];
  assign mem_din_hi    = win_data[1];
  assign mem_be        = use_pass ? in_be   : win_be[0];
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
    for (ej = 1; ej < NB; ej = ej + 1)
      gextra[(ej-1)*GENT_W +: GENT_W] = {{hi_r, win_addr[ej], 2'b00}, win_data[ej], win_be[ej]};
  end
  assign mem_gath_extra = gextra;

  wire block_now = (in_valid && postable && !can_alloc) ||
                   (in_valid && in_peg_route && !postable && (count != 4'd0));

  integer i;
  always @(posedge clk) begin
    if (reset) begin
      wp <= 3'd0; rp <= 3'd0; count <= 4'd0;
      pres_locked <= 1'b0; pres_pass <= 1'b0; pres_pair <= 1'b0; pres_n <= 4'd0;
      hold_force_r <= 1'b0;
      for (i = 0; i < DEPTH; i = i + 1) ent_age[i] <= {AGE_W{1'b0}};
      ent_aged <= {DEPTH{1'b0}};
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
        ent_addr[wp] <= in_addr[18:2];
        hi_r         <= in_addr[26:19];
      end
      wp           <= alloc_now ? (wp + 3'd1) : wp;
      prev_addr    <= alloc_now ? last_addr : prev_addr;
      last_addr    <= alloc_now ? in_addr[18:2] : last_addr;
      for (i = 0; i < DEPTH; i = i + 1) begin
        if (post_accept && (3'(i) == wp)) begin
          ent_data[i] <= in_din;
          ent_be[i]   <= in_be;
        end else if (post_accept && match_hit[i]) begin
          if (in_be[0]) ent_data[i][7:0]   <= in_din[7:0];
          if (in_be[1]) ent_data[i][15:8]  <= in_din[15:8];
          if (in_be[2]) ent_data[i][23:16] <= in_din[23:16];
          if (in_be[3]) ent_data[i][31:24] <= in_din[31:24];
          ent_be[i] <= ent_be[i] | in_be;
        end
      end

      for (i = 0; i < DEPTH; i = i + 1) begin
        if (post_accept && (3'(i) == wp)) begin
          ent_age[i]  <= {AGE_W{1'b0}};
          ent_aged[i] <= 1'b0;
        end else if (!ent_aged[i]) begin
          ent_age[i]  <= ent_age[i] + 1'b1;
          ent_aged[i] <= (ent_age[i] == AGE_W'(HOLD_CYCLES - 1));
        end
      end

      count <= alloc_now ? (cnt_base + 4'd1) : cnt_base;
    end
  end

  always @(posedge clk) begin
    nx_fresh   <= !reset && alloc_now;
    nx_fresh_i <= 3'(wp - 3'd1);
    if (nx_fresh) begin
      nx_adj_r[nx_fresh_i]    <= fresh_adj;
      nx_row_lg_r[nx_fresh_i] <= fresh_lg;
      nx_row_sm_r[nx_fresh_i] <= fresh_sm;
    end
  end

`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && in_valid && postable && (in_addr[31:27] != 5'd0))
      $fatal(1, "pc9821_pegc_storebuf: a postable store at %08h is beyond the 128 MiB the entries hold", in_addr);
    if (!reset && in_valid && postable && (count != 4'd0) && (in_addr[26:19] != hi_r))
      $fatal(1, "pc9821_pegc_storebuf: a postable store at %08h is outside the 512 KiB window of the buffered stores (%02h)", in_addr, hi_r);
  end
  always @(posedge clk) begin
    if (!reset && mem_accept && mem_write && use_pass && (mem_burstcount == 8'd2))
      $fatal(1, "pc9821_pegc_storebuf: a passthrough write presented burstcount 2 -- only the pair drain may ask for the two-word write");
    if (!reset && drain_accept && pair_now &&
        ({1'b0, win_addr[1]} != ({1'b0, win_addr[0]} + 18'd1)))
      $fatal(1, "pc9821_pegc_storebuf: a pair drain left non-adjacent dwords");
    if (!reset && drain_accept && mem_gath && (n_now > 4'(GATHER_K)))
      $fatal(1, "pc9821_pegc_storebuf: a gather drain carried %0d entries over GATHER_K=%0d", n_now, GATHER_K);
    if (!reset && post_accept && can_combine) begin : chk_merge
      integer ci;
      for (ci = 0; ci < DEPTH; ci = ci + 1)
        if (match_hit[ci] && (({1'b0, 3'(ci)} - {1'b0, rp}) < pres_cnt))
          $fatal(1, "pc9821_pegc_storebuf: a store merged into presented entry %0d (window %0d) -- the drain payload is not frozen",
                 ci, pres_cnt);
      if ($countones(match_hit) > 1)
        $fatal(1, "pc9821_pegc_storebuf: a store matched two held entries -- rule 2 allows one dword per entry");
    end
  end
`endif

endmodule

`default_nettype wire
