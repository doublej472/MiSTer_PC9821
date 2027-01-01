// Posted PEGC store buffer, drained as gather-RMW sessions (src/memory/sdram.v).
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Parameters
//    HOLD_CYCLES (>= 1, default 50) and GATHER_K (1..4, default 4) are elaboration-
//    guarded via generate undefined-module checks.
// 2. Handshake:
//    - Upstream (in_* -> in_ready): valid/ready request port. Postable PEGC stores
//      accept immediately while count < DEPTH (combining into an unpresented entry
//      on dword match); non-postable requests pass through to mem_* (draining
//      buffered stores first if in_peg_route=1).
//    - Downstream (mem_* -> mem_ready): valid/ready SDRAM Port 0 master. Once
//      mem_valid asserts without mem_ready, pres_locked freezes the presented payload
//      until mem_ready (or pass_withdrawn).
//    - Status: busy (count != 0); pass_locked (pres_locked && pres_pass);
//      pass_orphaned (pass_locked && !in_valid, latched until mem_accept or
//      pass_withdrawn, suppressing in_ready so an orphaned passthrough cannot
//      falsely ack a later request).
// 3. Latency & mode asymmetry:
//    - Postable 512 KiB window rule: postable iff in_peg_route && in_write &&
//      (in_burstcount[7:1] == 0) && same_win, where same_win requires count==0 or
//      in_addr[26:19]==hi_r. A PEGC write to another 512 KiB window (or burst >= 2)
//      asserts peg_stall and drains existing entries before passing through.
//    - in_rd_block withdrawal: suppresses new passthroughs (pass_req=0) and withdraws
//      a locked passthrough (pass_withdrawn=1 -> mem_valid=0, in_ready=0, clears
//      pres_locked); buffered drains are unaffected.
//    - Burstcount rules: passthrough writes MUST NOT present burstcount==2 (reserved
//      for pair drains, asserted); other burstcounts pass through unchanged.
//    - Pair vs gather encodings:
//      * Pair drain (mem_gath=0, mem_burstcount=8'd2, mem_write=1): 2 adjacent
//        full-dword entries on mem_addr/mem_din (word 0) and mem_din_hi (word 1).
//      * Gather drain (mem_gath=1, mem_burstcount={4'd0, n_now}, mem_write=1):
//        1..GATHER_K same-row entries; entry 0 on mem_addr/mem_din/mem_be, entries
//        1..3 packed in mem_gath_extra[sdram_pkg::GATH_EXTRA_W-1:0] as GENT_W-bit tuples
//        {{hi_r, win_addr[ej], 2'b00}, win_data[ej], win_be[ej]} (upper bits 0).
// 4. Packing & valid ranges:
//    - in_addr[31:0]: postable stores require in_addr[31:27]==0 (128 MiB max, asserted).
//    - sdram_size[1:0]: bit [1] selects row geometry for gather grouping
//      (1 = 64/128 MB 512-dword row [16:9], 0 = 32 MB 256-dword row [16:8]; [0] unused).

`timescale 1ns / 1ps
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
    output wire [sdram_pkg::GATH_EXTRA_W-1:0] mem_gath_extra,
    input  wire        mem_ready,

    output wire        busy,
    output wire        pass_locked,
    output wire        pass_orphaned
);

  localparam integer DEPTH = 8;
  localparam integer AGE_W = ($clog2(HOLD_CYCLES + 1) < 1) ? 1 : $clog2(HOLD_CYCLES + 1);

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
  reg  [31:0] pass_addr_q;
  reg  [31:0] pass_din_q;
  reg   [3:0] pass_be_q;
  reg   [7:0] pass_bc_q;
  reg         pass_wr_q;
  reg         pass_orphaned_q;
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
    if (HOLD_CYCLES < 1) begin : g_bad_hold_cycles
      pc9821_pegc_storebuf_requires_hold_cycles_ge_1 bad_hold_cycles ();
    end
    if (GATHER_K < 1 || GATHER_K > NB) begin : g_bad_gather_k
      pc9821_pegc_storebuf_requires_gather_k_in_1_to_4 bad_gather_k ();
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

  wire same_win  = (count == 4'd0) || (in_addr[26:19] == hi_r);
  wire postable  = in_peg_route && in_write && (in_burstcount[7:1] == 7'd0) && same_win;
  wire peg_stall = in_peg_route && !postable && (count != 4'd0);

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

  wire pass_lat = pres_locked && pres_pass;
  assign pass_locked   = pass_lat;
  assign pass_orphaned = pass_orphaned_q || (pass_lat && !in_valid);

  assign in_ready = postable ? can_alloc
                             : (mem_ready && use_pass && !pass_withdrawn && !pass_orphaned);

  assign mem_addr      = pass_lat ? pass_addr_q : (use_pass ? in_addr : {5'd0, hi_r, win_addr[0], 2'b00});
  assign mem_din       = pass_lat ? pass_din_q  : (use_pass ? in_din  : win_data[0]);
  assign mem_din_hi    = win_data[1];
  assign mem_be        = pass_lat ? pass_be_q   : (use_pass ? in_be   : win_be[0]);
  assign mem_gath      = !use_pass && !pair_now;
  assign mem_burstcount = pass_lat ? pass_bc_q
                          : use_pass ? in_burstcount
                            : pair_now ? 8'd2
                              : mem_gath ? {4'd0, n_now} : 8'd1;
  assign mem_write     = pass_lat ? pass_wr_q   : (use_pass ? in_write : 1'b1);
  assign mem_valid     = pass_withdrawn ? 1'b0 :
                         (pres_locked || pass_req || drain_ready);

  reg [sdram_pkg::GATH_EXTRA_W-1:0] gextra;
  always @* begin : gath_pack
    integer ej;
    gextra = {sdram_pkg::GATH_EXTRA_W{1'b0}};
    for (ej = 1; ej < NB; ej = ej + 1)
      gextra[(ej-1)*sdram_pkg::GENT_W +: sdram_pkg::GENT_W] = {{hi_r, win_addr[ej], 2'b00}, win_data[ej], win_be[ej]};
  end
  assign mem_gath_extra = gextra;

  wire block_now = (in_valid && postable && !can_alloc) ||
                   (in_valid && in_peg_route && !postable && (count != 4'd0));

  integer i;
  always @(posedge clk) begin
    if (reset) begin
      wp <= 3'd0; rp <= 3'd0; count <= 4'd0;
      pres_locked <= 1'b0; pres_pass <= 1'b0; pres_pair <= 1'b0; pres_n <= 4'd0;
      pass_addr_q <= 32'd0; pass_din_q <= 32'd0; pass_be_q <= 4'd0;
      pass_bc_q <= 8'd0; pass_wr_q <= 1'b0; pass_orphaned_q <= 1'b0;
      hold_force_r <= 1'b0;
      for (i = 0; i < DEPTH; i = i + 1) ent_age[i] <= {AGE_W{1'b0}};
      ent_aged <= {DEPTH{1'b0}};
    end else begin
      hold_force_r <= block_now;

      if (mem_accept) begin
        pres_locked     <= 1'b0;
        pass_orphaned_q <= 1'b0;
      end else if (pass_withdrawn) begin
        pres_locked     <= 1'b0;
        pass_orphaned_q <= 1'b0;
      end else if (mem_valid && !pres_locked) begin
        pres_locked     <= 1'b1;
        pres_pass       <= pass_req;
        pres_pair       <= pair_now;
        pres_n          <= n_now;
        pass_orphaned_q <= 1'b0;
        if (pass_req) begin
          pass_addr_q <= in_addr;
          pass_din_q  <= in_din;
          pass_be_q   <= in_be;
          pass_bc_q   <= in_burstcount;
          pass_wr_q   <= in_write;
        end
      end else if (pass_lat && !in_valid) begin
        pass_orphaned_q <= 1'b1;
      end

      if (drain_accept) rp <= rp + n_now[2:0];

      if (post_accept) begin
        ent_addr[wp] <= in_addr[18:2];
        if (cnt_base == 4'd0) hi_r <= in_addr[26:19];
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

  // synthesis translate_off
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
        if (match_hit[ci] && ({1'b0, 3'(3'(ci) - rp)} < pres_cnt))
          $fatal(1, "pc9821_pegc_storebuf: a store merged into presented entry %0d (window %0d) -- the drain payload is not frozen",
                 ci, pres_cnt);
      if ($countones(match_hit) > 1)
        $fatal(1, "pc9821_pegc_storebuf: a store matched two held entries -- rule 2 allows one dword per entry");
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
