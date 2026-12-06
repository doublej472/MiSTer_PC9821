`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_Z486_TLB_WINDOW: paging_tlb's REGISTERED lookup port - since upstream's one-port TLB its ONLY four-way lookup port (walker, demand and prefetch share it as on the i486; the live demand port this bench also checked was REMOVED with it) - never hands back a translation the array does not hold. When the data array was read one cycle early, in the cycle after a walker insert the port held the PRE-insert word while the valid bits were post-insert: when the insert replaced the same VPN's entry (a CR3 switch or an INVLPG+PTE edit, where invalidate_all resets PLRU to 000 and way 0 can still carry that VPN's old tag) the pair reported a HIT with the old physical frame, the old permission bits and the old VGA class. The bench drives the port contract directly, with a golden transcribed from the module's documented update rules (in-place match else PLRU victim; CR3 clears every valid bit and resets PLRU; INVLPG clears only the tag-matched way), over seven directed sequences: the CR3 re-walk of the same VPN, an INVLPG re-walk that changes the permission bits, a re-walk that replaces a DIFFERENT VPN's way (the probing lookup must then miss), a four-way fill whose fifth insert evicts by PLRU, and the VGA-class change - all with the window probe in the cycle right after the insert. Every cycle the port must EITHER equal the documented post-edge state field for field (hit/frame/writable/user/dirty/is_vga_mem) OR take the no-hit form, and OUTSIDE the window it must equal the documented state exactly, so the refusal may not be blanket: a probe of another set in the window keeps its hit and an INVLPG cycle needs no refusal at all. FAIL-FIRST: on the pre-window-guard RTL the same bench reports the stale HIT (frame=old, want=new) in each of the three same-set re-walk sequences. Blind spots stated in the header: not a hardware bench, the walker/paging_unit FSM and the VIPT sidecar are outside it.

`default_nettype none

module tb_pc9821_z486_tlb_window;
  import z486_pkg::*;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset_n = 0;
  integer errors = 0;

  initial begin #2_000_000; $fatal(1, "watchdog: the TLB window schedule did not finish"); end

  // ==== DUT ====
  typedef struct packed {
    logic [31:0] addr;
    logic [19:0] uvpn;
    logic [19:0] upfn;
    logic [19:0] i_vpn;
    logic        uv;
    logic        i_all;
    logic        i_page;
    logic        uw;
    logic        uu;
    logic        ud;
  } step_t;

  localparam integer MAXS = 512;
  step_t  sched [0:MAXS-1];
  integer nsteps = 0;

  reg  [31:0] lin = 0, nxt = 0;
  reg         uv = 0, i_all = 0, i_page = 0;
  reg  [19:0] uvpn = 0, upfn = 0, i_vpn = 0;
  reg         uw = 1, uu = 0, ud = 0;
  reg  [31:0] k = 0;

  wire        dut_hit, dut_wr, dut_us, dut_di, dut_vga;
  wire [31:0] dut_phys;

  paging_tlb dut (
    .clk(clk), .reset_n(reset_n),
    .linear_addr(lin),
    .hit(dut_hit), .physical_addr(dut_phys), .writable(dut_wr), .user(dut_us),
    .dirty(dut_di), .is_vga_mem(dut_vga), .is_pcd(),
    .vipt_preread(1'b0), .vipt_linear_addr(32'h0),
    .vipt_hit(), .vipt_physical_addr(), .vipt_writable(), .vipt_user(),
    .vipt_dirty(), .vipt_is_vga_mem(),
    .vipt_refill_valid(1'b0), .vipt_refill_linear(32'h0), .vipt_refill_pfn(20'h0),
    .vipt_refill_writable(1'b0), .vipt_refill_user(1'b0), .vipt_refill_dirty(1'b0),
    .vipt_refill_pcd(1'b0),
    .update_valid(uv), .update_vpn(uvpn), .update_pfn(upfn),
    .update_writable(uw), .update_user(uu), .update_dirty(ud),
    .update_pcd(1'b0), .update_pwt(1'b0),
    .invalidate_all(i_all), .invalidate_page(i_page), .invalidate_vpn(i_vpn),
    .tlbt_req(1'b0), .tlbt_tr6(32'd0), .tlbt_tr7(32'd0),
    .tlbt_done(), .tlbt_lookup_done(), .tlbt_tr6_out(), .tlbt_tr7_out()
  );

  always_ff @(posedge clk) begin
    if (!reset_n) begin
      k     <= 0;
      lin   <= sched[0].addr;
      nxt   <= sched[1].addr;
      uv    <= sched[0].uv;
      uvpn  <= sched[0].uvpn;
      upfn  <= sched[0].upfn;
      uw    <= sched[0].uw; uu <= sched[0].uu; ud <= sched[0].ud;
      i_all <= sched[0].i_all; i_page <= sched[0].i_page; i_vpn <= sched[0].i_vpn;
    end else if (k + 1 < nsteps) begin
      k   <= k + 1;
      lin <= nxt;
      nxt <= (k + 2 < nsteps) ? sched[k + 2].addr : sched[k + 1].addr;
      uv    <= sched[k + 1].uv;
      uvpn  <= sched[k + 1].uvpn;
      upfn  <= sched[k + 1].upfn;
      uw    <= sched[k + 1].uw; uu <= sched[k + 1].uu; ud <= sched[k + 1].ud;
      i_all <= sched[k + 1].i_all; i_page <= sched[k + 1].i_page;
      i_vpn <= sched[k + 1].i_vpn;
    end
  end

  // ==== CHECKS ====
  reg        g_v   [0:7][0:3];
  reg [16:0] g_tag [0:7][0:3];
  reg [19:0] g_pfn [0:7][0:3];
  reg        g_w   [0:7][0:3];
  reg        g_u   [0:7][0:3];
  reg        g_d   [0:7][0:3];
  reg [2:0]  g_plru [0:7];
  integer    gs, gw_i;

  reg [16:0] s_tag [0:3];
  reg [19:0] s_pfn [0:3];
  reg        s_w [0:3], s_u [0:3], s_d [0:3];

  always_ff @(posedge clk) begin
    if (!reset_n) begin
      for (gs = 0; gs < 8; gs = gs + 1) begin
        g_plru[gs] <= 3'b000;
        for (gw_i = 0; gw_i < 4; gw_i = gw_i + 1) begin
          g_v[gs][gw_i] <= 1'b0;
          g_tag[gs][gw_i] <= 17'h0;
          g_pfn[gs][gw_i] <= 20'h0;
          g_w[gs][gw_i] <= 1'b0; g_u[gs][gw_i] <= 1'b0; g_d[gs][gw_i] <= 1'b0;
        end
      end
      for (gw_i = 0; gw_i < 4; gw_i = gw_i + 1) begin
        s_tag[gw_i] <= 17'h0; s_pfn[gw_i] <= 20'h0;
        s_w[gw_i] <= 1'b0; s_u[gw_i] <= 1'b0; s_d[gw_i] <= 1'b0;
      end
    end else begin
      for (gw_i = 0; gw_i < 4; gw_i = gw_i + 1) begin
        s_tag[gw_i] <= g_tag[uvpn[2:0]][gw_i];
        s_pfn[gw_i] <= g_pfn[uvpn[2:0]][gw_i];
        s_w[gw_i] <= g_w[uvpn[2:0]][gw_i];
        s_u[gw_i] <= g_u[uvpn[2:0]][gw_i];
        s_d[gw_i] <= g_d[uvpn[2:0]][gw_i];
      end

      if (i_all) begin
        for (gs = 0; gs < 8; gs = gs + 1) begin
          g_plru[gs] <= 3'b000;
          g_v[gs][0] <= 1'b0; g_v[gs][1] <= 1'b0;
          g_v[gs][2] <= 1'b0; g_v[gs][3] <= 1'b0;
        end
      end else if (i_page) begin
        for (gw_i = 0; gw_i < 4; gw_i = gw_i + 1)
          if (g_v[i_vpn[2:0]][gw_i] && (g_tag[i_vpn[2:0]][gw_i] == i_vpn[19:3]))
            g_v[i_vpn[2:0]][gw_i] <= 1'b0;
      end else begin
        if (golden_hit) begin
          case (golden_way)
            2'd0: begin g_plru[lin[14:12]][0] <= 1'b1; g_plru[lin[14:12]][1] <= 1'b1; end
            2'd1: begin g_plru[lin[14:12]][0] <= 1'b1; g_plru[lin[14:12]][1] <= 1'b0; end
            2'd2: begin g_plru[lin[14:12]][0] <= 1'b0; g_plru[lin[14:12]][2] <= 1'b1; end
            2'd3: begin g_plru[lin[14:12]][0] <= 1'b0; g_plru[lin[14:12]][2] <= 1'b0; end
          endcase
        end
        if (uv) begin
          g_v[uvpn[2:0]][golden_victim[1:0]] <= 1'b1;
          g_tag[uvpn[2:0]][golden_victim[1:0]] <= uvpn[19:3];
          g_pfn[uvpn[2:0]][golden_victim[1:0]] <= upfn;
          g_w[uvpn[2:0]][golden_victim[1:0]] <= uw;
          g_u[uvpn[2:0]][golden_victim[1:0]] <= uu;
          g_d[uvpn[2:0]][golden_victim[1:0]] <= ud;
          case (golden_victim)
            3'd0: begin g_plru[uvpn[2:0]][0] <= 1'b1; g_plru[uvpn[2:0]][1] <= 1'b1; end
            3'd1: begin g_plru[uvpn[2:0]][0] <= 1'b1; g_plru[uvpn[2:0]][1] <= 1'b0; end
            3'd2: begin g_plru[uvpn[2:0]][0] <= 1'b0; g_plru[uvpn[2:0]][2] <= 1'b1; end
            default: begin g_plru[uvpn[2:0]][0] <= 1'b0; g_plru[uvpn[2:0]][2] <= 1'b0; end
          endcase
        end
      end
    end
  end

  reg        golden_hit;
  reg [1:0]  golden_way;
  reg [2:0]  golden_victim;
  always_comb begin : golden_lookup
    integer kk;
    reg     m;
    golden_hit = 1'b0;
    golden_way = 2'd0;
    m = 1'b0;
    for (kk = 0; kk < 4; kk = kk + 1) begin
      if (!m && g_v[lin[14:12]][kk[1:0]] && (g_tag[lin[14:12]][kk[1:0]] == lin[31:15])) begin
        m = 1'b1;
        golden_way = kk[1:0];
      end
    end
    golden_hit = m;
    golden_victim = m ? {1'b0, golden_way} :
                    (g_plru[uvpn[2:0]][0] ? (g_plru[uvpn[2:0]][2] ? 3'd3 : 3'd2)
                                          : (g_plru[uvpn[2:0]][1] ? 3'd1 : 3'd0));
  end

  reg        g_hit, g_wr, g_us, g_di, g_vga;
  reg [31:0] g_phys;
  always_comb begin : golden_answer
    integer kk;
    reg     m;
    g_hit = 1'b0;
    g_phys = lin; g_wr = 1'b1; g_us = 1'b0; g_di = 1'b0; g_vga = 1'b0;
    m = 1'b0;
    for (kk = 0; kk < 4; kk = kk + 1) begin
      if (!m && g_v[lin[14:12]][kk[1:0]] && (g_tag[lin[14:12]][kk[1:0]] == lin[31:15])) begin
        m = 1'b1;
        g_phys = {g_pfn[lin[14:12]][kk[1:0]], lin[11:0]};
        g_wr = g_w[lin[14:12]][kk[1:0]];
        g_us = g_u[lin[14:12]][kk[1:0]];
        g_di = g_d[lin[14:12]][kk[1:0]];
        g_vga = (g_pfn[lin[14:12]][kk[1:0]][19:5] == 15'h5);
      end
    end
    g_hit = m;
  end

  reg        o_hit, o_wr, o_us, o_di, o_vga;
  reg [31:0] o_phys;
  always_comb begin : stale_oracle
    integer kk;
    reg     m;
    o_hit = 1'b0;
    o_phys = lin; o_wr = 1'b1; o_us = 1'b0; o_di = 1'b0; o_vga = 1'b0;
    m = 1'b0;
    for (kk = 0; kk < 4; kk = kk + 1) begin
      if (!m && g_v[lin[14:12]][kk[1:0]] && (s_tag[kk[1:0]] == lin[31:15])) begin
        m = 1'b1;
        o_phys = {s_pfn[kk[1:0]], lin[11:0]};
        o_wr = s_w[kk[1:0]]; o_us = s_u[kk[1:0]]; o_di = s_d[kk[1:0]];
        o_vga = (s_pfn[kk[1:0]][19:5] == 15'h5);
      end
    end
    o_hit = m;
  end

  integer wnd_cycles = 0;
  integer wnd_hits = 0;
  integer oracle_wrong = 0;

  task automatic fail(input string what);
    begin
      errors = errors + 1;
      $display("FAIL [tlb-window] %s at cycle %0d: lin=%08x hit=%b phys=%08x wr=%b us=%b di=%b vga=%b | array hit=%b phys=%08x wr=%b us=%b di=%b vga=%b",
               what, k, lin, dut_hit, dut_phys, dut_wr, dut_us, dut_di, dut_vga,
               g_hit, g_phys, g_wr, g_us, g_di, g_vga);
      if (errors > 16) begin
        $display("TB_PC9821_Z486_TLB_WINDOW: FAIL (too many mismatches)");
        $fatal(1, "the registered TLB port handed back a stale translation");
      end
    end
  endtask

  task automatic check_cycle();
    reg        window_now;
    reg        refused, exact;
    reg        orc_wrong;
    begin
      window_now = (k >= 1) && sched[k - 1].uv &&
                   (sched[k - 1].addr[14:12] == sched[k].addr[14:12]);

      exact   = (dut_hit === g_hit) && (dut_phys === g_phys) && (dut_wr === g_wr) &&
                (dut_us === g_us) && (dut_di === g_di) && (dut_vga === g_vga);
      refused = !dut_hit && (dut_phys === lin) && dut_wr && !dut_us && !dut_di && !dut_vga;

      if (window_now) begin
        wnd_cycles = wnd_cycles + 1;
        if (dut_hit) wnd_hits = wnd_hits + 1;
        orc_wrong = !(sched[k - 1].i_all || sched[k - 1].i_page) && o_hit &&
                    (!g_hit || (o_phys !== g_phys) || (o_wr !== g_wr) ||
                     (o_us !== g_us) || (o_di !== g_di) || (o_vga !== g_vga));
        if (orc_wrong) begin
          oracle_wrong = oracle_wrong + 1;
          if (dut_hit && (dut_phys === o_phys) && (dut_wr === o_wr) &&
              (dut_us === o_us) && (dut_di === o_di) && (dut_vga === o_vga))
            fail("STALE HIT: the port answered with the pre-write word the insert replaced");
        end
        if (!(exact || refused))
          fail("the window answer is neither the documented state nor the no-hit form");
      end else begin
        if (!exact)
          fail("outside the window the port must BE the documented state (a refusal here loses a hit)");
      end
    end
  endtask

  // ==== STIMULUS ====
  localparam [19:0] VPN_A  = 20'h3_2443;
  localparam [19:0] VPN_A2 = 20'h3_244b;
  localparam [19:0] VPN_A3 = 20'h3_2453;
  localparam [19:0] VPN_A4 = 20'h3_245b;
  localparam [19:0] VPN_A5 = 20'h3_2463;
  localparam [19:0] VPN_B  = 20'h3_2441;
  localparam [19:0] VPN_C  = 20'h3_2442;
  localparam [31:0] LIN_A  = {VPN_A,  12'h0c8};
  localparam [31:0] LIN_A2 = {VPN_A2, 12'h0c8};
  localparam [31:0] LIN_A3 = {VPN_A3, 12'h0d0};
  localparam [31:0] LIN_A4 = {VPN_A4, 12'h0e0};
  localparam [31:0] LIN_A5 = {VPN_A5, 12'h0f0};
  localparam [31:0] LIN_B  = {VPN_B,  12'h010};
  localparam [31:0] LIN_C  = {VPN_C,  12'h020};
  localparam [19:0] PFN_OLD = 20'h0_0123;
  localparam [19:0] PFN_NEW = 20'h0_0456;
  localparam [19:0] PFN_A   = 20'h0_0789;
  localparam [19:0] PFN_B   = 20'h0_0abc;
  localparam [19:0] PFN_C   = 20'h0_0def;
  localparam [19:0] PFN_D   = 20'h0_0111;
  localparam [19:0] PFN_E   = 20'h0_0222;
  localparam [19:0] PFN_VGA = 20'h0_000b0;

  task automatic push_step(input [31:0] a, input [19:0] vpn, input [19:0] pfn,
                           input logic u, input logic w, input logic us, input logic d,
                           input logic ia, input logic ip, input [19:0] ivpn);
    begin
      if (nsteps >= MAXS)
        $fatal(1, "the TLB window schedule overflowed %0d steps", MAXS);
      sched[nsteps].addr = a;
      sched[nsteps].uvpn = vpn;
      sched[nsteps].upfn = pfn;
      sched[nsteps].uv   = u;
      sched[nsteps].uw   = w;
      sched[nsteps].uu   = us;
      sched[nsteps].ud   = d;
      sched[nsteps].i_all = ia;
      sched[nsteps].i_page = ip;
      sched[nsteps].i_vpn = ivpn;
      nsteps = nsteps + 1;
    end
  endtask

  task automatic idle(input [31:0] a, input integer n);
    integer kk;
    begin
      for (kk = 0; kk < n; kk = kk + 1)
        push_step(a, a[31:12], 20'h0, 1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0, 20'h0);
    end
  endtask

  task automatic ins(input [31:0] a, input [19:0] pfn,
                     input logic w, input logic us, input logic d);
    begin
      push_step(a, a[31:12], pfn, 1'b1, w, us, d, 1'b0, 1'b0, 20'h0);
    end
  endtask

  task automatic flush_all(input [31:0] a);
    begin
      push_step(a, a[31:12], 20'h0, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 20'h0);
    end
  endtask

  task automatic flush_page(input [31:0] a, input [19:0] vpn);
    begin
      push_step(a, a[31:12], 20'h0, 1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1, vpn);
    end
  endtask

  task automatic seq_cr3_rewalk();
    begin
      flush_all(LIN_A);
      idle(LIN_A, 2);
      ins(LIN_A, PFN_OLD, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 2);
      flush_all(LIN_A);
      idle(LIN_A, 1);
      ins(LIN_A, PFN_NEW, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 3);
    end
  endtask

  task automatic seq_invlpg_permissions();
    begin
      flush_all(LIN_A);
      ins(LIN_A, PFN_OLD, 1'b1, 1'b1, 1'b1);
      idle(LIN_A, 1);
      idle(LIN_A, 1);
      flush_page(LIN_A, VPN_A);
      idle(LIN_A, 1);
      ins(LIN_A, PFN_NEW, 1'b0, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 2);
    end
  endtask

  task automatic seq_replaced_vpn();
    begin
      flush_all(LIN_A);
      ins(LIN_A, PFN_A, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 1);
      flush_all(LIN_A);
      idle(LIN_A, 1);
      ins(LIN_A2, PFN_B, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A2, 1);
      idle(LIN_A, 2);
      idle(LIN_A2, 2);
    end
  endtask

  task automatic seq_other_set_keeps_hit();
    begin
      flush_all(LIN_B);
      ins(LIN_B, PFN_C, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 2);
      ins(LIN_A, PFN_D, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 1);
      idle(LIN_A, 1);
      idle(LIN_B, 2);
    end
  endtask

  task automatic seq_invlpg_other_set();
    begin
      flush_all(LIN_B);
      ins(LIN_B, PFN_C, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 2);
      flush_page(LIN_C, VPN_C);
      idle(LIN_B, 1);
      flush_all(LIN_B);
      idle(LIN_B, 2);
    end
  endtask

  task automatic seq_four_ways_evict();
    begin
      flush_all(LIN_A);
      ins(LIN_A,  PFN_A, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 1);
      ins(LIN_A2, PFN_B, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 1);
      ins(LIN_A3, PFN_C, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 1);
      ins(LIN_A4, PFN_D, 1'b1, 1'b0, 1'b0);
      idle(LIN_B, 1);
      ins(LIN_A5, PFN_E, 1'b1, 1'b0, 1'b0);
      idle(LIN_A5, 1);
      idle(LIN_A, 2);
      idle(LIN_A2, 1);
      idle(LIN_A3, 1);
      idle(LIN_A4, 1);
      idle(LIN_A5, 2);
    end
  endtask

  task automatic seq_vga_class();
    begin
      flush_all(LIN_A);
      ins(LIN_A, PFN_OLD, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 1);
      flush_all(LIN_A);
      idle(LIN_A, 1);
      ins(LIN_A, PFN_VGA, 1'b1, 1'b0, 1'b0);
      idle(LIN_A, 1);
      idle(LIN_A, 2);
    end
  endtask

  task automatic build_schedule();
    begin
      seq_cr3_rewalk();
      seq_invlpg_permissions();
      seq_replaced_vpn();
      seq_other_set_keeps_hit();
      seq_invlpg_other_set();
      seq_four_ways_evict();
      seq_vga_class();
    end
  endtask

  // ==== VERDICT ====
  initial begin
    build_schedule();
    reset_n = 0;
    repeat (4) @(negedge clk);
    reset_n = 1;
    while (k < nsteps - 1) begin
      @(posedge clk);
      #1;
      check_cycle();
    end

    if (wnd_cycles < 8) begin
      errors = errors + 1;
      $display("FAIL [tlb-window] only %0d windows driven: the stimulus stopped reaching the window",
               wnd_cycles);
    end
    if (oracle_wrong < 3) begin
      errors = errors + 1;
      $display("FAIL [tlb-window] only %0d window cycles where the stale word is WRONG: the stimulus no longer reaches the bug",
               oracle_wrong);
    end

    if (errors != 0) begin
      $display("TB_PC9821_Z486_TLB_WINDOW: FAIL (%0d mismatches)", errors);
      $fatal(1, "the registered TLB port handed back a stale translation");
    end
    $display("z486_tlb_window: %0d cycles, %0d window cycles, %0d refused in the window, %0d answered in the window, %0d of the windows would have answered with a stale frame",
             nsteps, wnd_cycles, wnd_cycles - wnd_hits, wnd_hits, oracle_wrong);
    $display("TB_PC9821_Z486_TLB_WINDOW: PASS");
    $finish;
  end
endmodule

`default_nettype wire
