// Resamples two stereo audio streams (CD-DA and auxiliary I2S/synth) on `clk`: a 15-tap
// droop-compensation FIR at each source's rate, followed by linear interpolation once per
// 10-cycle output frame. The CD stream's fractional phase comes from an external 88.2 kHz
// fractional-N divider (`cd_tog`, `cd_cnt`); the auxiliary stream's phase is tracked by an
// internal DPLL/NCO locked to `mt_stb` (proportional 2^-8, integral 2^-17 per word).
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain (`CLK_AUDIO_RATE`, default `0`, must be
//      set explicitly by caller; elaboration-guarded for `CLK_AUDIO_RATE > 96_000`, `CD_WRAP <= 65536`,
//      and 17-bit `CD_MU_MUL`).
//      Resetless: internal state and simulation RAMs power up to `0`; NCO step initializes to nominal
//      48 kHz (`2^32 * 48000 / CLK_AUDIO_RATE`).
//   2. Handshake:
//      - `cd_ce` and `mt_stb` are 1-`clk` input sample strobes (no backpressure). A strobe must
//        never arrive while that source's previous job is still pending (`>= 72` `clk` cycles
//        worst-case spacing if both sources collide; checked by sim-only `$fatal`).
//      - Live input hold: `cd_l`/`cd_r` and `mt_l`/`mt_r` are read live from the input ports when
//        the shared 15-tap FIR engine enters `S_WRL`/`S_WRR`; if the other source's 35-cycle job
//        is running when a strobe arrives, inputs must remain stable for at least ~37 `clk` cycles
//        after the strobe (normally held until the next strobe).
//      - Outputs `y_cd_l`, `y_cd_r`, `y_mt_l`, `y_mt_r` are free-running on a 10-`clk` frame (`fc`
//        `0..9`): each output updates at most once per 10 `clk` cycles at its fixed frame slot.
//   3. Latency / mode asymmetry:
//      - CD stream: `cd_ce` commits the newest filtered pair on the strobe edge; `cd_cnt` must
//        remain `< CD_WRAP` (`40960` at `24.576 MHz`; checked by sim-only `$fatal`).
//      - Auxiliary stream: NCO wraps (`mt_adv`) commit filtered pairs and hold the last output if
//        `mt_stb` pauses (`stall_mt`); NCO step clamps to `[30 kHz, 96 kHz]`.
//      - CD jobs have arbitration priority over auxiliary jobs when both are pending.
//   4. Packing / valid ranges:
//      - `cd_l`, `cd_r`, `mt_l`, `mt_r`: signed 16-bit two's-complement stereo inputs.
//      - `cd_tog`: 88.2 kHz divider toggle (`1` on first half-period after `cd_ce`, `0` on second);
//        `cd_cnt[15:0]`: unsigned divider remainder `0 .. CD_WRAP - 1`.
//      - `y_cd_l`, `y_cd_r`, `y_mt_l`, `y_mt_r`: signed 18-bit two's-complement outputs with
//        peak magnitude `<= 81920` (15-tap L1 norm `2.198 * 32768 = 72024 <= 81920`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_audio_interp #(
    parameter integer CLK_AUDIO_RATE = 0
) (
    input  wire               clk,
    input  wire               cd_ce,       // 1-clk CD sample strobe (cd_l/cd_r hold >= 37 clk)
    input  wire               cd_tog,      // 88.2 kHz CD divider toggle
    input  wire [15:0]        cd_cnt,      // 88.2 kHz CD divider count (0 .. CD_WRAP-1)
    input  wire signed [15:0] cd_l,
    input  wire signed [15:0] cd_r,
    input  wire               mt_stb,      // 1-clk auxiliary sample strobe (mt_l/mt_r hold >= 37 clk)
    input  wire signed [15:0] mt_l,
    input  wire signed [15:0] mt_r,
    output wire signed [17:0] y_cd_l,
    output wire signed [17:0] y_cd_r,
    output wire signed [17:0] y_mt_l,
    output wire signed [17:0] y_mt_r
);
  function automatic integer gcd(input integer a, input integer b);
    integer x, y, t;
    begin
      x = a; y = b;
      while (y != 0) begin t = x % y; x = y; y = t; end
      gcd = x;
    end
  endfunction

  localparam integer SAFE_CLK_AUDIO_RATE = (CLK_AUDIO_RATE > 96_000) ? CLK_AUDIO_RATE : 24_576_000;
  localparam integer CD_DIV_G_RAW        = gcd(SAFE_CLK_AUDIO_RATE, 88200);
  localparam integer CD_WRAP_RAW         = SAFE_CLK_AUDIO_RATE / CD_DIV_G_RAW;
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  localparam [63:0]  CD_WRAP_2_64        = (CD_WRAP_RAW + 64'd0) * 64'd2;
  localparam [63:0]  CD_MU_MUL_RAW       = (64'd4_294_967_296 + CD_WRAP_2_64 - 64'd1) / CD_WRAP_2_64;
  localparam [31:0]  INC_INIT            = (64'd4_294_967_296 * 64'd48_000) / (SAFE_CLK_AUDIO_RATE + 64'd0);
  localparam signed [33:0] INC_MIN       = (64'd4_294_967_296 * 64'd30_000) / (SAFE_CLK_AUDIO_RATE + 64'd0);
  localparam signed [33:0] INC_MAX       = (64'd4_294_967_296 * 64'd96_000) / (SAFE_CLK_AUDIO_RATE + 64'd0);
  localparam [16:0]  CD_WRAP             = (CD_WRAP_RAW <= 65536) ? CD_WRAP_RAW[16:0] : 17'd40960;
  localparam [16:0]  CD_MU_MUL           = (CD_MU_MUL_RAW <= 64'd131071) ? CD_MU_MUL_RAW[16:0] : 17'd52429;
  /* verilator lint_on WIDTHTRUNC */
  /* verilator lint_on WIDTHEXPAND */

  generate
    if (CLK_AUDIO_RATE <= 96_000 || CD_WRAP_RAW > 65536 || CD_MU_MUL_RAW > 64'd131071) begin : g_bad_clk_audio_rate
      pc9821_audio_interp_requires_valid_clk_audio_rate u_err ();
    end
  endgenerate

  // Q16, c[0] + 2*sum(c[1..7]) = 65536: the least-squares inverse of sinc^2(f/fs) over 0..20 kHz at fs = 44.1 kHz.
  function automatic signed [17:0] coef(input [2:0] k);
    case (k)
      3'd0:    coef = 18'sd90184;
      3'd1:    coef = -18'sd16273;
      3'd2:    coef = 18'sd5668;
      3'd3:    coef = -18'sd2536;
      3'd4:    coef = 18'sd1285;
      3'd5:    coef = -18'sd662;
      3'd6:    coef = 18'sd350;
      default: coef = -18'sd156;
    endcase
  endfunction

  /* verilator lint_off PROCASSINIT */
  reg  [3:0] fc = 4'd0;                  // frame slot
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) fc <= (fc == 4'd9) ? 4'd0 : fc + 4'd1;
  wire even = !fc[0];

  /* verilator lint_off PROCASSINIT */
  reg [31:0] phi = 32'd0;
  reg [31:0] inc = INC_INIT;             // 2^32 * 48 kHz / CLK_AUDIO_RATE (0x0080_0000 at 24.576 MHz)
  reg  [1:0] nwrap = 2'd0;               // wraps since the last strobe
  /* verilator lint_on PROCASSINIT */
  wire signed [32:0] perr = $signed({1'b0, phi}) - 33'sh0_8000_0000;
  /* verilator lint_off UNUSEDSIGNAL */
  wire signed [32:0] p_corr = (perr + 33'sd128) >>> 8;
  wire signed [32:0] i_corr = (perr + 33'sd33554432) >>> 26;
  /* verilator lint_on UNUSEDSIGNAL */
  // Single 33-bit phase update (R4): folding the proportional correction into the carry prevents
  // coincident mt_stb && mt_adv from underflowing phi back across 2^32 into a second mt_adv.
  wire [32:0] phi_upd = {1'b0, phi} + {1'b0, inc} - (mt_stb ? {p_corr[31], p_corr[31:0]} : 33'd0);
  wire        mt_adv  = phi_upd[32];
  // A wrap in the strobe's cycle belongs to the interval the strobe closes.
  wire [2:0]  nw_all = {1'b0, nwrap} + {2'b0, mt_adv};
  wire signed [31:0] fd_corr = (nw_all == 3'd0) ? 32'sd16384 : (nw_all >= 3'd2) ? -32'sd16384 : 32'sd0;
  // Clamp NCO step to ~30 kHz..96 kHz (nominal 48 kHz = 0x0080_0000, 44.1 kHz = 0x0075_999A at 24.576 MHz)
  // so stray or non-audio strobes cannot underflow or wrap inc.
  wire signed [33:0] inc_next_s = $signed({2'b00, inc}) - $signed({{2{i_corr[31]}}, i_corr[31:0]}) +
                                  $signed({{2{fd_corr[31]}}, fd_corr});
  wire [31:0] inc_clamped = (inc_next_s < INC_MIN) ? INC_MIN[31:0] :
                            (inc_next_s > INC_MAX) ? INC_MAX[31:0] : inc_next_s[31:0];

  always @(posedge clk) begin
    phi <= phi_upd[31:0];
    if (mt_stb) begin
      inc   <= inc_clamped;
      nwrap <= 2'd0;
    end else begin
      nwrap <= (nw_all >= 3'd2) ? 2'd2 : nw_all[1:0];
    end
  end

  // acc = time since the sample in 1/DIV_STEP CLK_AUDIO units; mu = floor(acc * 2^14 / (2*CD_WRAP))
  // via reciprocal multiply by CD_MU_MUL = ceil(2^32 / (2*CD_WRAP)) (52429 at 24.576 MHz -> acc / 5).
  wire [16:0] cd_acc = cd_tog ? {1'b0, cd_cnt} : {1'b0, cd_cnt} + CD_WRAP;
  /* verilator lint_off PROCASSINIT */
  reg  [16:0] cd_acc_q = 17'd0;
  reg  [13:0] mu_cd = 14'd0;
  /* verilator lint_on PROCASSINIT */
  /* verilator lint_off UNUSEDSIGNAL */
  wire [33:0] cd_mul = cd_acc_q * CD_MU_MUL;
  /* verilator lint_on UNUSEDSIGNAL */
  always @(posedge clk) begin
    cd_acc_q <= cd_acc;
    mu_cd    <= cd_mul[31:18];
  end
  wire [13:0] mu_mt = phi[31:18];

  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] hist [0:63];   // {src, lr, index}
  (* ramstyle = "M10K, no_rw_check" *) reg [17:0] ring [0:15];   // {src, lr, slot}
  // synthesis translate_off
  integer ii;
  initial begin
    for (ii = 0; ii < 64; ii = ii + 1) hist[ii] = 16'd0;
    for (ii = 0; ii < 16; ii = ii + 1) ring[ii] = 18'd0;
  end
  // synthesis translate_on

  localparam [1:0] S_IDLE = 2'd0, S_WRL = 2'd1, S_WRR = 2'd2, S_MAC = 2'd3;
  /* verilator lint_off PROCASSINIT */
  reg        pend_cd = 1'b0, pend_mt = 1'b0;
  reg  [1:0] st = S_IDLE;
  reg        src = 1'b0;
  reg        lr = 1'b0;
  reg  [2:0] k = 3'd0;
  reg  [3:0] base = 4'd0;
  reg  [3:0] wp_cd = 4'd0, wp_mt = 4'd0;
  /* verilator lint_on PROCASSINIT */
  wire       take    = (st == S_IDLE) && (pend_cd || pend_mt);
  wire       take_cd = take && pend_cd;              // CD first
  wire       take_mt = take && !pend_cd;
  // R3/R7: a strobe in the take's cycle wins.
  always @(posedge clk) begin
    pend_cd <= (pend_cd && !take_cd) || cd_ce;
    pend_mt <= (pend_mt && !take_mt) || mt_stb;
  end

  wire [3:0] wp_s   = src ? wp_mt : wp_cd;
  wire [3:0] w_idx  = wp_s + 4'd1;
  wire       h_we   = (st == S_WRL) || (st == S_WRR);
  wire [5:0] h_wa   = {src, st == S_WRR, w_idx};
  wire [15:0] h_wd  = (st == S_WRR) ? (src ? mt_r : cd_r) : (src ? mt_l : cd_l);
  wire       issue  = (st == S_MAC) && even;
  wire       job_end = issue && lr && (k == 3'd7);
  always @(posedge clk) begin
    if (h_we) hist[h_wa] <= h_wd;
    case (st)
      S_IDLE: if (take) begin src <= !pend_cd; st <= S_WRL; end
      S_WRL:  st <= S_WRR;
      S_WRR:  begin
        if (src) wp_mt <= w_idx; else wp_cd <= w_idx;
        base <= w_idx;
        k    <= 3'd0;
        lr   <= 1'b0;
        st   <= S_MAC;
      end
      default: if (issue) begin
        k <= k + 3'd1;
        if (k == 3'd7) lr <= 1'b1;
        if (job_end) st <= S_IDLE;
      end
    endcase
  end

  // Near tap in an even slot, far tap in the next.
  /* verilator lint_off PROCASSINIT */
  reg        p1_v = 1'b0, p1_src = 1'b0, p1_lr = 1'b0;
  reg  [2:0] p1_k = 3'd0;
  reg  [3:0] p1_far = 4'd0;
  reg        p2_v = 1'b0, p2_src = 1'b0, p2_lr = 1'b0;
  reg  [2:0] p2_k = 3'd0;
  reg signed [15:0] h_q;
  reg signed [15:0] f_near = 16'sd0;
  /* verilator lint_on PROCASSINIT */
  wire [3:0] near_idx = base - 4'd7 + {1'b0, k};
  wire [5:0] h_ra = even ? {src, lr, near_idx} : {p1_src, p1_lr, p1_far};
  always @(posedge clk) begin
    h_q <= $signed(hist[h_ra]);
    if (even) begin
      p1_v   <= issue;
      p1_src <= src;
      p1_lr  <= lr;
      p1_k   <= k;
      p1_far <= base - 4'd7 - {1'b0, k};
    end else begin
      f_near <= h_q;
      p2_v   <= p1_v;
      p2_src <= p1_src;
      p2_lr  <= p1_lr;
      p2_k   <= p1_k;
    end
  end

  /* verilator lint_off PROCASSINIT */
  reg  [1:0] done_cd = 2'd0, done_mt = 2'd0;   // words done
  reg  [1:0] ptr_cd = 2'd0, ptr_mt = 2'd0;     // the pair is ptr-2, ptr-1
  reg        stall_cd = 1'b1, stall_mt = 1'b1;  // no new word: hold ptr-1
  /* verilator lint_on PROCASSINIT */
  wire       r_we;
  wire       r_src;
  wire       fr_lr;
  wire [1:0] done_cd_n = done_cd + {1'b0, r_we && !r_src && fr_lr};
  wire [1:0] done_mt_n = done_mt + {1'b0, r_we &&  r_src && fr_lr};
  // R4: a commit in the cycle a pair completes takes that pair.
  always @(posedge clk) begin
    done_cd <= done_cd_n;
    done_mt <= done_mt_n;
    if (cd_ce) begin
      ptr_cd   <= done_cd_n;
      stall_cd <= (done_cd_n == ptr_cd);
    end
    if (mt_adv) begin
      ptr_mt   <= done_mt_n;
      stall_mt <= (done_mt_n == ptr_mt);
    end
  end

  // Evaluation e = 0..3 is CD L, CD R, MT L, MT R.
  wire       a_rd = (fc == 4'd9) || (fc == 4'd1) || (fc == 4'd3) || (fc == 4'd5);
  wire [1:0] a_e  = (fc == 4'd9) ? 2'd0 : 2'(({1'b0, fc} + 5'd1) >> 1);
  wire       a_s  = a_e[1];
  wire [1:0] a_ptr   = a_s ? ptr_mt : ptr_cd;
  wire       a_stall = a_s ? stall_mt : stall_cd;
  /* verilator lint_off PROCASSINIT */
  reg  [1:0] s_ptr = 2'd0;
  reg [13:0] s_mu = 14'd0;
  reg signed [17:0] r_q;
  reg signed [17:0] e_pa = 18'sd0;
  /* verilator lint_on PROCASSINIT */
  wire [1:0] b_e = fc[2:1];
  wire [3:0] r_ra = a_rd ? {a_e, a_ptr - (a_stall ? 2'd1 : 2'd2)} : {b_e, s_ptr - 2'd1};
  always @(posedge clk) begin
    r_q <= $signed(ring[r_ra]);
    if (a_rd) begin
      s_ptr <= a_ptr;
      s_mu  <= a_s ? mu_mt : mu_cd;
    end
    if (even) e_pa <= r_q;
  end

  // FIR: two products accumulated. Evaluation: e + ((b - e) * mu + 2^13) / 2^14.
  wire       ev_ld = (fc == 4'd1) || (fc == 4'd3) || (fc == 4'd5) || (fc == 4'd7);
  /* verilator lint_off PROCASSINIT */
  reg signed [15:0] f_x = 16'sd0, f_z = 16'sd0;
  reg signed [17:0] f_c = 18'sd0;
  reg        m_fir = 1'b0, m_src = 1'b0, m_lr = 1'b0, m_first = 1'b0, m_last = 1'b0;
  reg        q_fir = 1'b0, q_src = 1'b0, q_lr = 1'b0, q_last = 1'b0;
  reg signed [17:0] e_b = 18'sd0, e_e = 18'sd0;
  reg        [13:0] e_mu = 14'd0;
  reg        m_ev = 1'b0, q_ev = 1'b0;
  reg  [1:0] m_e = 2'd0, q_e = 2'd0;
  /* verilator lint_off UNUSEDSIGNAL */
  reg signed [34:0] acc = 35'sd0;
  reg signed [36:0] e_y = 37'sd0;
  /* verilator lint_on UNUSEDSIGNAL */
  reg signed [17:0] y0 = 18'sd0, y1 = 18'sd0, y2 = 18'sd0, y3 = 18'sd0;
  /* verilator lint_on PROCASSINIT */
  wire signed [18:0] e_o = {e_e, 1'b1};
  wire signed [18:0] e_d = 19'(e_b) - 19'(e_e);
  wire signed [14:0] e_m = $signed({1'b0, e_mu});
  always @(posedge clk) begin
    m_fir <= 1'b0;
    m_ev  <= 1'b0;
    if (even) begin
      m_fir   <= p2_v;
      m_src   <= p2_src;
      m_lr    <= p2_lr;
      m_first <= (p2_k == 3'd0);
      m_last  <= (p2_k == 3'd7);
      f_x     <= f_near;
      f_z     <= (p2_k == 3'd0) ? 16'sd0 : h_q;
      f_c     <= coef(p2_k);
    end else if (ev_ld) begin
      m_ev   <= 1'b1;
      m_e    <= fc[2:1];
      e_b    <= r_q;
      e_e    <= e_pa;
      e_mu   <= s_mu;
    end
    if (m_fir) acc <= (m_first ? 35'sd32768 : acc) + f_x * f_c + f_z * f_c;
    e_y     <= e_o * 15'sd8192 + e_d * e_m;
    q_fir   <= m_fir;
    q_src   <= m_src;
    q_lr    <= m_lr;
    q_last  <= m_last;
    q_ev    <= m_ev;
    q_e     <= m_e;
  end

  assign r_we  = q_fir && q_last;
  assign r_src = q_src;
  assign fr_lr = q_lr;
  // |acc| < 2^33: the taps' absolute sum is 2.198 * 65536.
  wire signed [17:0] r_wd = acc[33:16];
  wire signed [17:0] y_new = e_y[31:14];   // between the pair's two words
  always @(posedge clk) begin
    if (r_we) ring[{r_src, fr_lr, r_src ? done_mt : done_cd}] <= r_wd;
    if (q_ev) case (q_e)
      2'd0:    y0 <= y_new;
      2'd1:    y1 <= y_new;
      2'd2:    y2 <= y_new;
      default: y3 <= y_new;
    endcase
  end
  assign y_cd_l = y0;
  assign y_cd_r = y1;
  assign y_mt_l = y2;
  assign y_mt_r = y3;

  // synthesis translate_off
  // R8: a strobe never finds its own previous job pending.
  always @(posedge clk) begin
    if (cd_ce && pend_cd)
      $fatal(1, "pc9821_audio_interp: CD strobe with the previous CD job still pending");
    if (mt_stb && pend_mt)
      $fatal(1, "pc9821_audio_interp: MT32 strobe with the previous MT32 job still pending");
    if (issue && !(st == S_MAC))
      $fatal(1, "pc9821_audio_interp: tap issued outside a job");
    if ({1'b0, cd_cnt} >= CD_WRAP)
      $fatal(1, "pc9821_audio_interp: cd_cnt %0d outside the divider's range", cd_cnt);
  end
  // synthesis translate_on
endmodule

`default_nettype wire
