// CD-DA and MT32-Pi reconstruction on CLK_AUDIO: a 15-tap droop-compensation FIR at each source's
// rate, then linear interpolation between the two newest compensated words, evaluated once per
// 10-cycle mixer frame at the source's exact phase. One multiply-accumulator runs the FIR for CD
// L/R and MT32 L/R, another the evaluations.
// CD phase: cdda's divider residue (147/81920 of a sample per CLK_AUDIO). MT32 phase: an NCO
// locked to the Pi's word strobe (proportional 2^-8, integral 2^-17 per word, a one-step frequency
// kick on a cycle slip).
`default_nettype none

module pc9821_audio_interp (
    input  wire               clk,
    input  wire               cd_ce,       // cdda AUDIO_CE: cd_l/cd_r hold the new pair
    input  wire               cd_tog,      // cdda clk_44100
    input  wire [15:0]        cd_cnt,      // cdda clk_44100_cnt
    input  wire signed [15:0] cd_l,
    input  wire signed [15:0] cd_r,
    input  wire               mt_stb,      // pc9821_mt32pi_link pi_stb: mt_l/mt_r hold the new pair
    input  wire signed [15:0] mt_l,
    input  wire signed [15:0] mt_r,
    output wire signed [17:0] y_cd_l,
    output wire signed [17:0] y_cd_r,
    output wire signed [17:0] y_mt_l,
    output wire signed [17:0] y_mt_r
);
    // Symmetric taps c[0] (centre) .. c[7], Q16, c[0] + 2*sum(c[1..7]) = 65536: the least-squares
    // inverse of the linear-interpolation droop sinc^2(f/fs) over 0..20 kHz at fs = 44.1 kHz.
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
    reg  [3:0] fc = 4'd0;                  // frame slot, free-running like pc9821_audio_volume's ch
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk) fc <= (fc == 4'd9) ? 4'd0 : fc + 4'd1;
    wire even = !fc[0];

    // ---------------------------------------------------------------- MT32 NCO
    /* verilator lint_off PROCASSINIT */
    reg [31:0] phi = 32'd0;
    reg [31:0] inc = 32'h0080_0000;        // 2^32 * 48 kHz / 24.576 MHz
    reg  [1:0] nwrap = 2'd0;               // NCO wraps since the last strobe, saturating at 2
    /* verilator lint_on PROCASSINIT */
    wire [32:0] phi_n  = {1'b0, phi} + {1'b0, inc};
    wire        mt_adv = phi_n[32];
    wire signed [32:0] perr = $signed({1'b0, phi}) - 33'sh0_8000_0000;
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [32:0] p_corr = (perr + 33'sd128) >>> 8;
    wire signed [32:0] i_corr = (perr + 33'sd33554432) >>> 26;
    /* verilator lint_on UNUSEDSIGNAL */
    // The strobe and a wrap in one cycle: the wrap belongs to the interval the strobe closes.
    wire [2:0]  nw_all = {1'b0, nwrap} + {2'b0, mt_adv};
    wire signed [31:0] fd_corr = (nw_all == 3'd0) ? 32'sd16384 : (nw_all >= 3'd2) ? -32'sd16384 : 32'sd0;
    always @(posedge clk) begin
        if (mt_stb) begin
            phi   <= phi_n[31:0] - p_corr[31:0];
            inc   <= inc - i_corr[31:0] + fd_corr;
            nwrap <= 2'd0;
        end else begin
            phi   <= phi_n[31:0];
            nwrap <= (nw_all >= 3'd2) ? 2'd2 : nw_all[1:0];
        end
    end

    // ---------------------------------------------------------------- CD phase
    // acc = time since the sample instant in 1/147 CLK_AUDIO units, 0..81919; mu = acc / 5 in
    // units of 2^-14 sample. Two stages, so mu restarts in the cycle the pair commits (cd_ce's
    // cycle + 1, cd_ce being cdda's toggle cycle + 1).
    // The accepted range: cd_cnt < CD_WRAP, cdda's DIV_WRAP at CLK_AUDIO 24.576 MHz
    // (src/soc/cdda.v:68 `localparam integer DIV_WRAP = CLK_AUDIO_RATE / DIV_G;`;
    // tools/formal/check_cd_phase_range.py proves the divider keeps it and cd_mul below 2^32 inside it).
    localparam [16:0] CD_WRAP = 17'd40960;
    wire [16:0] cd_acc = cd_tog ? {1'b0, cd_cnt} : {1'b0, cd_cnt} + CD_WRAP;
    /* verilator lint_off PROCASSINIT */
    reg  [16:0] cd_acc_q = 17'd0;
    reg  [13:0] mu_cd = 14'd0;
    /* verilator lint_on PROCASSINIT */
    /* verilator lint_off UNUSEDSIGNAL */
    wire [33:0] cd_mul = cd_acc_q * 17'd52429;
    /* verilator lint_on UNUSEDSIGNAL */
    always @(posedge clk) begin
        cd_acc_q <= cd_acc;
        mu_cd    <= cd_mul[31:18];
    end
    wire [13:0] mu_mt = phi[31:18];

    // ---------------------------------------------------------------- jobs: write the pair, then FIR L and R
    (* ramstyle = "MLAB, no_rw_check" *) reg [15:0] hist [0:63];   // {src, lr, index}
    (* ramstyle = "MLAB, no_rw_check" *) reg [17:0] ring [0:15];   // {src, lr, slot}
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
    wire       take_cd = take && pend_cd;              // CD first when both are pending
    wire       take_mt = take && !pend_cd;
    // docs/dev/single-cycle-event-discipline.md R3/R7: a strobe sets its pending flag; the take clears
    // it; a strobe in the take's cycle wins.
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

    // FIR pipeline: near tap read in an even slot, far tap in the next (odd) slot, the pre-added
    // pair into the multiplier at the end of the following even slot, the product in the odd one.
    /* verilator lint_off PROCASSINIT */
    reg        p1_v = 1'b0, p1_src = 1'b0, p1_lr = 1'b0;
    reg  [2:0] p1_k = 3'd0;
    reg  [3:0] p1_far = 4'd0;
    reg        p2_v = 1'b0, p2_src = 1'b0, p2_lr = 1'b0;
    reg  [2:0] p2_k = 3'd0;
    reg signed [15:0] h_q = 16'sd0, f_near = 16'sd0;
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

    // ---------------------------------------------------------------- commit and evaluation
    /* verilator lint_off PROCASSINIT */
    reg  [1:0] done_cd = 2'd0, done_mt = 2'd0;   // compensated words completed (ring slots)
    reg  [1:0] ptr_cd = 2'd0, ptr_mt = 2'd0;     // pair: slots ptr-2, ptr-1
    reg        stall_cd = 1'b1, stall_mt = 1'b1; // no new word since the last commit: hold slot ptr-1
    /* verilator lint_on PROCASSINIT */
    wire       r_we;
    wire       r_src;
    wire       fr_lr;
    wire [1:0] done_cd_n = done_cd + {1'b0, r_we && !r_src && fr_lr};
    wire [1:0] done_mt_n = done_mt + {1'b0, r_we &&  r_src && fr_lr};
    // docs/dev/single-cycle-event-discipline.md R4: a commit in the cycle a pair completes takes the
    // completed pair.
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

    // Evaluation e = 0..3 (CD L, CD R, MT L, MT R): slot ptr-2 read in slot 2e-1 (mod 10) with the
    // source's pointer and phase captured there, slot ptr-1 in slot 2e, (b - a) * mu into the
    // multiplier at the end of slot 2e+1, the output at the end of slot 2e+3.
    wire       a_rd = (fc == 4'd9) || (fc == 4'd1) || (fc == 4'd3) || (fc == 4'd5);
    wire [1:0] a_e  = (fc == 4'd9) ? 2'd0 : 2'(({1'b0, fc} + 5'd1) >> 1);
    wire       a_s  = a_e[1];
    wire [1:0] a_ptr   = a_s ? ptr_mt : ptr_cd;
    wire       a_stall = a_s ? stall_mt : stall_cd;
    /* verilator lint_off PROCASSINIT */
    reg  [1:0] s_ptr = 2'd0;
    reg [13:0] s_mu = 14'd0;
    reg signed [17:0] r_q = 18'sd0, e_pa = 18'sd0;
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

    // ---------------------------------------------------------------- the multipliers
    // FIR: the pair's two products, accumulated from the rounding constant. Evaluation:
    // e + ((b - e) * mu + 2^13) / 2^14 as one sum, (2e + 1) * 2^13 + (b - e) * mu.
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
    /* verilator lint_off UNUSEDSIGNAL */   // each sum's word is a slice of it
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
    // |acc| < 2^33: the taps' absolute sum is 2.198 * 65536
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
    // docs/dev/single-cycle-event-discipline.md R8: a strobe never finds its own previous job still
    // pending (each source's words hold until its next strobe, and a job is written before then).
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
