// The Speak Board's 256 KiB ADPCM-B RAM (MAME bus/pc98_cbus/speakboard.cpp `map(0x000000, 0x03ffff).ram();`), kept in
// SDRAM and served to the YM2608 from six resident words (docs/dev/pc9821-port-status.md, "Sound"). The chip's
// address only steps by one, stays, or jumps to the start address or to 0 (jt08_adpcm_drvB.v STATE_POST,
// jt08_adpcmb_cnt.v), and both targets are word aligned. So the words it can name next are cw (its last), cw+1, s_cur
// (the start word), s_nxt (the start word a queued write will make) and word 0, and each is filled before the chip
// gets there.

`default_nettype none

module pc9821_adpcmb_ram (
    input  wire        clk,
    input  wire        reset,

    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [31:0] buf_base,      // 256 KiB aligned; only [31:18] is used
    /* verilator lint_on UNUSEDSIGNAL */

    input  wire [17:0] ram_addr,
    input  wire        ram_oe,        // level
    input  wire        ram_wr,        // level
    input  wire  [7:0] ram_wdata,
    output reg   [7:0] ram_din,
    output reg         ram_rdy,
    // The start address as word indices: now, and after the next queued write.
    input  wire [15:0] s_cur,
    input  wire [15:0] s_nxt,
    // Every word the next access can name is resident; ready_start adds s_nxt's. A 0x108 read waits for ready_next, a
    // control write (extended 0x00-0x03) for ready_start.
    output reg         ready_next,
    output reg         ready_start,
    // A chip write may go ahead.
    output wire        wr_room,

    output reg         sdram_valid,
    input  wire        sdram_ready,
    output reg         sdram_write,
    output wire [31:0] sdram_addr,
    output reg  [31:0] sdram_din,
    input  wire [31:0] sdram_dout,
    input  wire        sdram_resp_valid,
    output reg   [3:0] sdram_be,
    output wire  [7:0] sdram_burstcount
);

  assign sdram_burstcount = 8'd1;

  localparam integer NE = 5;          // tagged entries; entry ZE holds word 0
  localparam [2:0]   ZE = 3'd5;

  reg        oe_q, wr_q;
  wire       oe_rise = ram_oe && !oe_q;
  wire       wr_rise = ram_wr && !wr_q;
  wire       strobe  = oe_rise || wr_rise;
  wire [15:0] s_word = ram_addr[17:2];
  wire [1:0]  s_lane = ram_addr[1:0];

  reg        e_al  [0:NE-1];          // allocated: e_tag names its word
  reg [15:0] e_tag [0:NE-1];
  reg  [3:0] e_vb  [0:NE];            // bytes present
  reg [NE:0] e_d;                     // newer than SDRAM

  reg [15:0] cw;          // the word of the chip's last access
  reg        cw_last;     // its last byte
  reg        cw_rd;       // a read
  reg        miss;        // a read waits for its fill
  reg  [1:0] rd_lane;

  reg [15:0] s_nxt_q;
  always @(posedge clk) s_nxt_q <= s_nxt;

  // 1 cw+1, 2 s_nxt, 3 s_cur, 4 cw
  wire [15:0] rq [1:4];
  assign rq[1] = cw + 16'd1;
  assign rq[2] = s_nxt_q;
  assign rq[3] = s_cur;
  assign rq[4] = cw;

  // The strobe's word, else the first required word with no known entry.
  reg  [NE:0] mq [1:4];
  reg  [4:1]  kn;
  reg  [15:0] sq, cq;
  wire [4:1]  kv = {kn[4], kn[3] && (cq == s_cur), kn[2] && (sq == s_nxt_q), kn[1]};
  reg  [2:0]  sc;
  always @* begin
    sc = 3'd4;
    if      (!kv[1]) sc = 3'd1;
    else if (!kv[2]) sc = 3'd2;
    else if (!kv[3]) sc = 3'd3;
  end
  wire        sc_go = !strobe && (kv != 4'hF);
  wire [15:0] op    = strobe ? s_word : rq[sc];
  reg  [NE:0] cv;
  integer     ci;
  always @* begin
    cv = {(NE+1){1'b0}};
    if (op == 16'd0) cv[ZE] = 1'b1;
    else
      for (ci = 0; ci < NE; ci = ci + 1)
        if (e_al[ci] && (e_tag[ci] == op)) cv[ci] = 1'b1;
  end

  reg  [NE:0] e_v;        // all four bytes present
  reg  [NE:0] mv [1:4];
  reg  [4:1]  held, rfull;
  reg  [NE-1:0] need;
  integer     ri;
  always @* begin
    for (ri = 0; ri <= NE; ri = ri + 1) e_v[ri] = &e_vb[ri];
    need = {NE{1'b0}};
    for (ri = 1; ri <= 4; ri = ri + 1) begin
      mv[ri]    = kv[ri] ? mq[ri] : {(NE+1){1'b0}};
      held[ri]  = |mv[ri];
      rfull[ri] = |(mv[ri] & e_v);
      need      = need | mq[ri][NE-1:0];
    end
  end

  function automatic [2:0] enc(input [NE:0] v);
    integer k;
    begin
      enc = 3'd0;
      for (k = NE; k >= 0; k = k - 1) if (v[k]) enc = k[2:0];
    end
  endfunction

  wire [2:0] h_idx = enc(cv);
  wire       h_any = |cv;
  wire       h_ok  = h_any && e_vb[h_idx][s_lane];
  wire [2:0] c_idx = enc(mq[4]);
  wire       c_ok  = held[4] && e_vb[c_idx][rd_lane];

  (* ramstyle = "M10K, no_rw_check" *) reg [3:0][7:0] mem [0:7];
  reg  [31:0] m_q;
  wire        m_we;
  wire  [2:0] m_wa;
  wire  [3:0] m_wbe;
  wire [31:0] m_wd;
  wire  [2:0] m_ra;
  always @(posedge clk) begin
    if (m_we && m_wbe[0]) mem[m_wa][0] <= m_wd[7:0];
    if (m_we && m_wbe[1]) mem[m_wa][1] <= m_wd[15:8];
    if (m_we && m_wbe[2]) mem[m_wa][2] <= m_wd[23:16];
    if (m_we && m_wbe[3]) mem[m_wa][3] <= m_wd[31:24];
    m_q <= mem[m_ra];
  end

  reg        wt_v;
  reg  [2:0] wt_idx;
  reg  [1:0] wt_lane;
  reg  [7:0] wt_b;

  localparam [1:0] B_IDLE = 2'd0, B_WLD = 2'd1, B_WR = 2'd2, B_RD = 2'd3;
  reg  [1:0] bstate;
  reg        f_on;            // a fill's response is owed
  reg  [2:0] f_ent;
  reg [15:0] sd_word;
  assign     sdram_addr = {buf_base[31:18], sd_word, 2'b00};
  wire       f_resp = f_on && sdram_resp_valid;

  assign m_we  = f_resp || wt_v;
  assign m_wa  = f_resp ? f_ent : wt_idx;
  assign m_wbe = f_resp ? ~e_vb[f_ent] : (4'b0001 << wt_lane);
  assign m_wd  = f_resp ? sdram_dout : {4{wt_b}};

  reg        rd_want, rd_go;
  wire [2:0] rd_idx  = oe_rise ? h_idx : c_idx;
  wire       rd_take = ((oe_rise && h_ok) || rd_want) && !(m_we && (m_wa == rd_idx));
  // The word still being written goes last.
  wire [NE:0] wb_late = e_d & ~(mq[4] & {(NE+1){!cw_rd && !cw_last}});
  wire [NE:0] wb_cand = (|wb_late) ? wb_late : e_d;
  wire [2:0] wb_idx  = enc(wb_cand);
  assign     m_ra    = rd_take ? rd_idx : wb_idx;

  // Fill order: a required word, then write-backs, then cw+1 and cw. Word 0 is filled first after reset and never
  // evicted.
  reg  [NE:0] fv;
  reg         f_urgent;
  always @* begin
    fv = {(NE+1){1'b0}};
    f_urgent = 1'b1;
    if      (miss  && held[4] && !rfull[4]) fv = mv[4];
    else if (cw_rd && held[1] && !rfull[1]) fv = mv[1];
    else if (held[2] && !rfull[2])          fv = mv[2];
    else if (held[3] && !rfull[3])          fv = mv[3];
    else begin
      f_urgent = 1'b0;
      if      (held[1] && !rfull[1])      fv = mv[1];
      else if (held[4] && !rfull[4])      fv = mv[4];
    end
  end
  wire [2:0] f_idx  = enc(fv);
  wire       f_go   = (bstate == B_IDLE) && !f_on && (|fv) && (f_urgent || !(|e_d));
  wire       wb_go  = (bstate == B_IDLE) && !f_on && !f_go && (|e_d) && !rd_take &&
                      !(m_we && (m_wa == wb_idx)) && !(wt_v && (wt_idx == wb_idx));
  wire  [2:0] go_idx  = f_go ? f_idx : wb_idx;
  wire [15:0] go_word = (go_idx == ZE) ? 16'd0 : e_tag[go_idx];

  // Into an entry with no required word, nothing to write back and no fill.
  reg        a_want;
  reg  [2:0] a_r;
  reg  [2:0] a_vict;
  reg        a_ok;
  integer    ai;
  reg  [2:0] a_first;
  always @* begin
    a_want  = !(&held);
    a_first = 3'd4;
    for (ai = 4; ai >= 1; ai = ai - 1)
      if (!held[ai]) a_first = ai[2:0];
    a_r = (miss && !held[4]) ? 3'd4 : a_first;
    a_vict = 3'd0;
    a_ok   = 1'b0;
    for (ai = NE - 1; ai >= 0; ai = ai - 1)
      if (!e_al[ai] || (!need[ai] && !e_d[ai] &&
                        !((f_on || (bstate == B_RD)) && (f_ent == ai[2:0])))) begin
        a_vict = ai[2:0];
        a_ok   = 1'b1;
      end
  end
  wire a_go = a_want && a_ok && !strobe && !wt_v && (kv == 4'hF);

  assign wr_room = !miss && !wt_v && (!cw_last || held[1]);
  wire ready_next_d = !miss && rfull[4] && rfull[3] && (!cw_last || rfull[1]);

  wire       w_set   = wr_rise && h_any;
  wire       f_grant = (bstate == B_RD) && sdram_ready;
  reg  [4:1] kn_n;
  integer    kr;
  always @* begin
    for (kr = 1; kr <= 4; kr = kr + 1)
      kn_n[kr] = a_go   ? (a_r == kr[2:0]) :
                 sc_go  ? (kv[kr] || (sc == kr[2:0])) :
                 strobe ? ((kr == 4) || ((kr != 1) && kv[kr])) :
                          kv[kr];
  end
  // Set wins over a write-back in the same cycle.
  reg  [3:0] e_vb_n [0:NE];
  reg [NE:0] e_d_n;
  integer    ki;
  always @* begin
    for (ki = 0; ki <= NE; ki = ki + 1) begin
      e_vb_n[ki] = ((f_resp && (f_ent == ki[2:0]))  ? 4'hF :
                      (a_go   && (a_vict == ki[2:0])) ? 4'd0 : e_vb[ki]) |
                     ((w_set  && (h_idx == ki[2:0])) ? (4'b0001 << s_lane) : 4'd0);
      e_d_n[ki]  = (w_set && (h_idx == ki[2:0])) ||
                     (e_d[ki] && !(wb_go && (wb_idx == ki[2:0])));
    end
  end

  integer n;
  always @(posedge clk) begin
    if (reset) begin
      oe_q <= 1'b0; wr_q <= 1'b0;
      for (n = 0; n < NE; n = n + 1) begin
        e_al[n] <= 1'b0; e_tag[n] <= 16'd0;
      end
      for (n = 0; n <= NE; n = n + 1) e_vb[n] <= 4'd0;
      e_d <= {(NE+1){1'b0}};
      cw <= 16'd0; cw_last <= 1'b0; cw_rd <= 1'b0; miss <= 1'b0;
      for (n = 1; n <= 4; n = n + 1) mq[n] <= {(NE+1){1'b0}};
      kn <= 4'd0; sq <= 16'd0; cq <= 16'd0;
      wt_v <= 1'b0; wt_idx <= 3'd0; wt_lane <= 2'd0; wt_b <= 8'd0;
      rd_want <= 1'b0; rd_go <= 1'b0; rd_lane <= 2'd0;
      bstate <= B_IDLE; f_on <= 1'b0; f_ent <= 3'd0; sd_word <= 16'd0;
      ram_din <= 8'h00; ram_rdy <= 1'b0; ready_next <= 1'b0; ready_start <= 1'b0;
      sdram_valid <= 1'b0; sdram_write <= 1'b0; sdram_din <= 32'd0; sdram_be <= 4'd0;
    end else begin
      oe_q <= ram_oe;
      wr_q <= ram_wr;
      ready_next  <= ready_next_d;
      ready_start <= ready_next_d && rfull[2] && (s_nxt == s_nxt_q);

      kn <= kn_n;
      for (n = 1; n <= 4; n = n + 1)
        if (a_go && (a_r == n[2:0]))
          mq[n] <= {{NE{1'b0}}, 1'b1} << a_vict;
        else if ((sc_go && (sc == n[2:0])) || (strobe && (n == 4)))
          mq[n] <= cv;
      if ((a_go && (a_r == 3'd2)) || (sc_go && (sc == 3'd2))) sq <= s_nxt_q;
      if ((a_go && (a_r == 3'd3)) || (sc_go && (sc == 3'd3))) cq <= s_cur;
      if (strobe) begin
        cw      <= s_word;
        cw_last <= (s_lane == 2'd3);
        cw_rd   <= oe_rise;
      end
      if (a_go) begin
        e_al[a_vict]  <= 1'b1;
        e_tag[a_vict] <= rq[a_r];
      end
      for (n = 0; n <= NE; n = n + 1) e_vb[n] <= e_vb_n[n];
      e_d <= e_d_n;

      // A missing word waits for its fill.
      rd_go <= rd_take;
      if (oe_rise) begin
        ram_rdy <= 1'b0;
        rd_lane <= s_lane;
        if (!h_ok) miss <= 1'b1;
        rd_want <= (h_ok || rd_want) && !rd_take;
      end else if (!ram_oe) begin
        ram_rdy <= 1'b0;
        miss    <= 1'b0;
        rd_want <= 1'b0;
      end else if (rd_go) begin
        ram_din <= m_q[{rd_lane, 3'b000} +: 8];
        ram_rdy <= 1'b1;
        rd_want <= rd_want && !rd_take;
      end else if (miss && c_ok && !rd_want) begin
        rd_want <= 1'b1;
        miss    <= 1'b0;
      end else
        rd_want <= rd_want && !rd_take;

      // One clock later when a fill takes the port.
      wt_v <= w_set || (wt_v && f_resp);
      if (w_set) begin
        wt_idx  <= h_idx;
        wt_lane <= s_lane;
        wt_b    <= ram_wdata;
      end
      f_on <= !f_resp && (f_on || f_grant);

      case (bstate)
        B_IDLE: begin
          sdram_valid <= f_go;
          if (f_go) begin
            f_ent       <= f_idx;
            sdram_write <= 1'b0;
            sdram_be    <= 4'hF;
            sd_word     <= go_word;
            bstate      <= B_RD;
          end else if (wb_go) begin
            sdram_be    <= e_vb[wb_idx];
            sd_word     <= go_word;
            bstate      <= B_WLD;
          end
        end
        B_WLD: begin
          sdram_valid <= 1'b1;
          sdram_write <= 1'b1;
          sdram_din   <= m_q;
          bstate      <= B_WR;
        end
        B_WR: if (sdram_ready) begin
          sdram_valid <= 1'b0;
          bstate      <= B_IDLE;
        end
        B_RD: if (sdram_ready) begin
          sdram_valid <= 1'b0;
          bstate      <= B_IDLE;
        end
        default: bstate <= B_IDLE;
      endcase
    end
  end

  // synthesis translate_off
  // R8: a chip read always finds its word and a chip write an entry. SPB_RAM_ALLOW_MISS drops the assertion.
  always @(posedge clk) begin
    if (!reset) begin
`ifndef SPB_RAM_ALLOW_MISS
      if (oe_rise && !h_ok)
        $fatal(1, "pc9821_adpcmb_ram: the chip read word %04x, not resident: the RAM-ready wait was needed", s_word);
`endif
      if (wr_rise && !h_any)
        $fatal(1, "pc9821_adpcmb_ram: the chip wrote word %04x, which has no entry", s_word);
      if (wr_rise && wt_v)
        $fatal(1, "pc9821_adpcmb_ram: a write strobe with the previous byte still owed");
      if (wr_rise && oe_rise)
        $fatal(1, "pc9821_adpcmb_ram: read and write strobes in one cycle");
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
