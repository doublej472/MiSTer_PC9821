`timescale 1ns/1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_JOIN: the PC-9801-86 join folded into the analog stage's own multiplier (pc9821_snd86_analog: the YM2608 output times its select-000 gain and the PCM post-filter's word times its select-101 gain, each product floored, summed in 20 bits, then the line-out stage) gives the output words of the chain it replaces (pc9821_snd86_analog with the separate shared-multiplier pc9821_snd86_join, kept verbatim as the reference) exactly four clk_sys cycles later on every cycle, with no jitter, with the YM2608 output moving only on the edge after a 7.9872 MHz clock enable (pc9821_opna's cadence) and the DAC words, phase and 0xA466 attenuations moving at random cycles, at 90 MHz (the shipping clk_sys) and 50 MHz (the system benches' clock): (1) the output words move only on the round's commit, a fixed count of cycles after the strobe, never on any other cycle; (2) with each attenuation holding from the reference's join_stb to the strobe, every output word equals the reference's four cycles earlier; (3) with the attenuations moving at any cycle, the bus each round joins is the YM2608 words and the attenuations present at the edge before the strobe and the post-filter's words of the previous round, opna times the select-000 gain word >>> 17 plus pcm times the select-101 gain word >>> 17 in 20 bits, the gain words the eased gains the strobe loads; on random values over the analog stage's whole accepted YM2608 and DAC ranges (its OPNA_PEAK and PCM_PEAK) and every attenuation pair, the bus passing both ends of its reachable range (+71,863 and -71,865: the clamped FM+ADPCM rail, the AC SSG peak and the PCM rail) at each clock.

// ==== REFERENCE ====
// The chain this one replaces, kept verbatim as the reference: pc9821_snd86_analog with its join in a
// separate module (pc9821_snd86_join, four products through one shared multiplier in a round started
// by the analog stage's join_stb, read by its strobe).

module tbref_snd86_analog (
    input  wire               clk,
    input  wire               cen,       // pc9821_opna cen_out (7.9872 MHz)
    input  wire signed [17:0] pcm_a_l,   // pc9821_pcm86_dac a/b
    input  wire signed [17:0] pcm_a_r,
    input  wire signed [17:0] pcm_b_l,
    input  wire signed [17:0] pcm_b_r,
    input  wire        [11:0] pcm_phase, // pc9821_pcm86 snd_phase[11:0]
    output wire signed [17:0] pcm_l,     // to pc9821_snd86_join pcm_l/r
    output wire signed [17:0] pcm_r,
    output wire               join_stb,  // to pc9821_snd86_join stb: the clock enable before the strobe
    input  wire signed [19:0] bus_l,     // pc9821_snd86_join sum_l/r
    input  wire signed [19:0] bus_r,
    output wire signed [19:0] out_l,
    output wire signed [19:0] out_r
);
    // BEGIN gen_snd86_filter.py iir
    // y = G * (x0 + x1) / 2 - A1 * y1 (E), y = G * (x0 + 2 x1 + x2) / 4 - A1 * y1 - A2 * y2 (C), Q16.
    localparam signed [17:0] E_G = 18'sd14392;
    localparam signed [17:0] E_A1 = -18'sd51144;
    localparam signed [17:0] C_G = 18'sd3258;
    localparam signed [17:0] C_A1 = -18'sd109845;
    localparam signed [17:0] C_A2 = 18'sd47567;
    // END gen_snd86_filter.py iir
    localparam integer F = 8;   // fraction bits of the filter states

    // The strobe: pc9821_opna's clock enable divided by 16.
    /* verilator lint_off PROCASSINIT */
    reg  [3:0] cdiv = 4'd0;
    reg        stb = 1'b0;
    reg        jstb = 1'b0;
    /* verilator lint_on PROCASSINIT */
    wire       stb_n = cen && (cdiv == 4'd15);
    always @(posedge clk) begin
        if (cen) cdiv <= cdiv + 4'd1;
        stb  <= stb_n;
        jstb <= cen && (cdiv == 4'd14);
    end
    assign join_stb = jstb;

    // At each strobe: the hold's pair and position, and the bus. The filter states live in sram,
    // per channel {c, slot}: the hold's last two outputs (0, 1), the line-out stage's last two
    // inputs (2, 3) and outputs (4, 5), the post-filter's last output (6), each pair indexed by the
    // strobe's parity q (the newer of the pair at q after this strobe's write).
    /* verilator lint_off PROCASSINIT */
    reg signed [17:0] ha_l = 0, ha_r = 0;
    reg signed [18:0] hd_l = 0, hd_r = 0;
    reg        [11:0] hmu = 0;
    reg signed [19:0] s0_l = 0, s0_r = 0;
    reg signed [19:0] yc_l_q = 0;      // the left word, presented with the right one
    reg               q = 1'b0;
    reg        [4:0]  step = 5'd31;
    reg signed [17:0] pcm_l_q = 0, pcm_r_q = 0;
    reg signed [19:0] out_l_q = 0, out_r_q = 0;
    /* verilator lint_on PROCASSINIT */
    (* ramstyle = "M10K" *) reg signed [26:0] sram [0:15];
    integer si;
    initial for (si = 0; si < 16; si = si + 1) sram[si] = 27'sd0;

    // Steps 0..19 after a strobe, ten per channel (left, then right), one product or write each:
    //   0 hold; 1-5 line-out (x0, x1, x2, y1, y2); 6 store x0; 7-9 post-filter (x0, x1, y1).
    // src: 0 sram, 1 the bus, 2 the hold's difference. dst: 0 hold, 1 post-filter, 2 line-out,
    // 3 store the bus. first/last bracket one accumulation.
    localparam [1:0] D_HOLD = 2'd0, D_E = 2'd1, D_C = 2'd2, D_S0 = 2'd3;
    wire       u_c = (step >= 5'd10);
    wire [4:0] u   = u_c ? step - 5'd10 : step;
    reg  [1:0] op_src, op_dst;
    reg  [2:0] op_slot, op_sh;
    reg signed [17:0] op_b;
    reg        op_first, op_last, op_mac;
    always @* begin
        op_src = 2'd0; op_dst = D_HOLD; op_slot = 3'd0; op_sh = 3'd0; op_b = 18'sd0;
        op_first = 1'b0; op_last = 1'b0; op_mac = 1'b1;
        case (u)
            5'd0: begin op_src = 2'd2; op_b = $signed({6'd0, hmu}); op_first = 1; op_last = 1; op_slot = {2'd0, q}; end
            5'd1: begin op_src = 2'd1; op_b = C_G; op_sh = 3'(F - 2); op_first = 1; op_dst = D_C; end
            5'd2: begin op_slot = {2'd1, !q}; op_b = C_G; op_sh = 3'(F - 1); op_dst = D_C; end
            5'd3: begin op_slot = {2'd1, q};  op_b = C_G; op_sh = 3'(F - 2); op_dst = D_C; end
            5'd4: begin op_slot = {2'd2, !q}; op_b = -C_A1; op_dst = D_C; end
            5'd5: begin op_slot = {2'd2, q};  op_b = -C_A2; op_last = 1; op_dst = D_C; end
            5'd6: begin op_slot = {2'd1, q};  op_mac = 0; op_last = 1; op_dst = D_S0; end
            5'd7: begin op_slot = {2'd0, q};  op_b = E_G; op_sh = 3'(F - 1); op_first = 1; op_dst = D_E; end
            5'd8: begin op_slot = {2'd0, !q}; op_b = E_G; op_sh = 3'(F - 1); op_dst = D_E; end
            default: begin op_slot = 3'd6; op_b = -E_A1; op_last = 1; op_dst = D_E; end
        endcase
    end
    wire issue = (step <= 5'd19);

    // sram read, operands, the shared multiplier's product, then the accumulator.
    /* verilator lint_off PROCASSINIT */
    reg signed [26:0] rd = 0;
    reg        [1:0]  r_src = 0, r_dst = 0, m_dst = 0, p_dst = 0;
    reg        [2:0]  r_slot = 0, m_slot = 0, p_slot = 0, r_sh = 0, m_sh = 0, p_sh = 0;
    reg signed [17:0] r_b = 0, m_b = 0;
    reg               r_v = 0, r_first = 0, r_last = 0, r_mac = 0, r_c = 0;
    reg               m_v = 0, m_first = 0, m_last = 0, m_mac = 0, m_c = 0;
    reg               p_v = 0, p_first = 0, p_last = 0, p_mac = 0, p_c = 0;
    reg signed [26:0] m_a = 0;
    reg signed [44:0] p = 0;
    reg signed [47:0] acc = 0;
    /* verilator lint_on PROCASSINIT */
    wire signed [26:0] r_a = (r_src == 2'd1) ? 27'(r_c ? s0_r : s0_l) :
                             (r_src == 2'd2) ? 27'(r_c ? hd_r : hd_l) : rd;
    always @(posedge clk) begin
        step    <= stb ? 5'd0 : (issue ? step + 5'd1 : step);
        rd      <= sram[{u_c, op_slot}];
        r_v     <= issue;
        r_src   <= op_src;
        r_dst   <= op_dst;
        r_slot  <= op_slot;
        r_sh    <= op_sh;
        r_b     <= op_b;
        r_first <= op_first;
        r_last  <= op_last;
        r_mac   <= op_mac;
        r_c     <= u_c;
        m_v     <= r_v;
        m_a     <= r_a;
        m_b     <= r_b;
        m_dst   <= r_dst;
        m_slot  <= r_slot;
        m_sh    <= r_sh;
        m_first <= r_first;
        m_last  <= r_last;
        m_mac   <= r_mac;
        m_c     <= r_c;
        p       <= m_a * m_b;
        p_v     <= m_v;
        p_dst   <= m_dst;
        p_slot  <= m_slot;
        p_sh    <= m_sh;
        p_first <= m_first;
        p_last  <= m_last;
        p_mac   <= m_mac;
        p_c     <= m_c;
    end

    wire signed [47:0] acc_n = (p_first ? 48'sd0 : acc) + (48'(p) <<< p_sh);
    /* verilator lint_off UNUSEDSIGNAL */
    wire signed [47:0] r16 = (acc_n + 48'sd32768) >>> 16;   // the filters' Q16 coefficients
    wire signed [47:0] r12 = (acc_n + 48'sd2048) >>> 12;    // the hold's 12-bit position
    wire signed [25:0] ye_n  = r16[25:0];
    wire signed [26:0] yc_n  = r16[26:0];
    wire signed [17:0] foh_n = 18'((p_c ? ha_r : ha_l) + 18'(r12));
    wire signed [25:0] ye_rd = (ye_n + 26'sd128) >>> F;   // the outputs take the low 18 and 20 bits
    wire signed [26:0] yc_rd = (yc_n + 27'sd128) >>> F;
    /* verilator lint_on UNUSEDSIGNAL */
    wire signed [26:0] wd = (p_dst == D_HOLD) ? 27'(foh_n) :
                            (p_dst == D_E)    ? 27'(ye_n)  :
                            (p_dst == D_C)    ? yc_n       : 27'(p_c ? s0_r : s0_l);

    always @(posedge clk) begin
        if (stb_n) hmu <= pcm_phase;
        if (stb) begin
            ha_l <= pcm_a_l;
            ha_r <= pcm_a_r;
            hd_l <= 19'(pcm_b_l) - 19'(pcm_a_l);
            hd_r <= 19'(pcm_b_r) - 19'(pcm_a_r);
            s0_l <= bus_l;
            s0_r <= bus_r;
            q    <= !q;
        end
        if (p_v && p_mac) acc <= acc_n;
        if (p_v && p_last) sram[{p_c, p_slot}] <= wd;
        if (p_v && p_last && p_dst == D_E) begin
            if (p_c) pcm_r_q <= ye_rd[17:0];
            else     pcm_l_q <= ye_rd[17:0];
        end
        if (p_v && p_last && p_dst == D_C) begin
            if (p_c) begin
                out_r_q <= yc_rd[19:0];
                out_l_q <= yc_l_q;
            end else
                yc_l_q <= yc_rd[19:0];
        end
    end
    assign pcm_l = pcm_l_q;
    assign pcm_r = pcm_r_q;
    assign out_l = out_l_q;
    assign out_r = out_r_q;

endmodule

module tbref_snd86_join (
    input  wire               clk,
    input  wire               stb,      // pc9821_snd86_analog join_stb
    input  wire signed [19:0] opna_l,   // pc9821_opna snd_l/r
    input  wire signed [19:0] opna_r,
    input  wire        [17:0] opna_g,   // the select-000 gain word the round takes
    input  wire signed [17:0] pcm_l,    // pc9821_snd86_analog pcm_l/r
    input  wire signed [17:0] pcm_r,
    input  wire        [16:0] pcm_g,    // the select-101 gain word the round takes
    output wire signed [19:0] sum_l,
    output wire signed [19:0] sum_r
);

localparam integer PCM_GAIN_SHIFT = 17;

/* verilator lint_off PROCASSINIT */
reg        [16:0] pcm_g_q  = 17'd0;
reg        [17:0] opna_g_q = 18'd131072;
reg        [2:0]  k        = 3'd4;      // the round's operand step, 0..3; 4 idle
reg signed [38:0] p        = 39'sd0;
reg               p_v      = 1'b0;
reg        [1:0]  p_k      = 2'd0;
reg signed [19:0] acc      = 20'sd0;
reg signed [19:0] sum_l_n  = 20'sd0;
reg signed [19:0] sum_l_q  = 20'sd0;
reg signed [19:0] sum_r_q  = 20'sd0;
/* verilator lint_on PROCASSINIT */

// Step k's operands: the YM2608 left, the PCM left, the YM2608 right, the PCM right.
wire signed [19:0] op_a = k[0] ? 20'(k[1] ? pcm_r : pcm_l) : (k[1] ? opna_r : opna_l);
wire signed [18:0] op_b = k[0] ? $signed({2'b00, pcm_g_q}) : $signed({1'b0, opna_g_q});
wire signed [19:0] pj   = 20'(p >>> PCM_GAIN_SHIFT);

wire       [16:0] pcm_g_n  = pcm_g;
wire       [17:0] opna_g_n = opna_g;

always @(posedge clk) begin
    if (stb) begin
        pcm_g_q  <= pcm_g_n;
        opna_g_q <= opna_g_n;
    end
    k   <= stb ? 3'd0 : (k[2] ? k : k + 3'd1);
    p   <= op_a * op_b;
    p_v <= !k[2];
    p_k <= k[1:0];
    if (p_v) begin
        case (p_k)
            2'd0: acc <= pj;
            2'd1: sum_l_n <= acc + pj;
            2'd2: acc <= pj;
            default: begin
                sum_l_q <= sum_l_n;
                sum_r_q <= acc + pj;
            end
        endcase
    end
end

// synthesis translate_off
// R8: a strobe never finds the previous round in flight, and the sources hold through the round's
// operand reads.
/* verilator lint_off PROCASSINIT */
reg signed [19:0] chk_ol = 0, chk_or = 0;
reg signed [17:0] chk_pl = 0, chk_pr = 0;
/* verilator lint_on PROCASSINIT */
always @(posedge clk) begin
    if (stb && (!k[2] || p_v))
        $fatal(1, "pc9821_snd86_join: strobe with the previous round in flight");
    if (!k[2] && k != 3'd0 && {opna_l, opna_r, pcm_l, pcm_r} != {chk_ol, chk_or, chk_pl, chk_pr})
        $fatal(1, "pc9821_snd86_join: a source moved inside the round");
    chk_ol <= opna_l;
    chk_or <= opna_r;
    chk_pl <= pcm_l;
    chk_pr <= pcm_r;
end
// synthesis translate_on

assign sum_l = sum_l_q;
assign sum_r = sum_r_q;

endmodule

// The DUT (pc9821_snd86_analog, the join folded into its own multiplier) and the reference chain, on
// one clock.
module tb_pc9821_snd86_join_chain #(
  parameter longint SYS_HZ = 90_000_000,
  parameter int     SEED   = 1,
  parameter int     NSTB   = 3000          // analog strobes per phase
) (
  output reg        done,
  output int        errors,
  output int        n_cmp,                 // output words compared
  output int        n_moves,               // output moves
  output int        n_win_att,             // phase-2 strobes whose attenuation moved between the strobes the two chains take it at
  output int        bus_max,
  output int        bus_min
);
  real HALF_NS = 1.0e9 / SYS_HZ / 2.0;
  reg clk = 0;
  always #(HALF_NS) clk = ~clk;

  // pc9821_opna's clock enable: the DDS carry, registered (src/opna/pc9821_opna.sv).
  localparam [31:0] CEN_STEP = (64'd4_294_967_296 * 64'd7_987_200) / SYS_HZ;
  reg  [31:0] cen_acc = CEN_STEP;
  reg         cen = 1'b0;
  wire [32:0] cen_sum = {1'b0, cen_acc} + {1'b0, CEN_STEP};
  always @(posedge clk) begin
    cen_acc <= cen_sum[31:0];
    cen     <= cen_sum[32];
  end

  // ==== STIMULUS ====
  reg signed [19:0] opna_l = 0, opna_r = 0;
  reg signed [17:0] a_l = 0, a_r = 0, b_l = 0, b_r = 0;
  reg        [11:0] phase = 0;
  reg        [3:0]  pcm_att = 0, opna_att = 0;
  int  phase_n = 1;                        // 1: attenuations hold from the reference's join_stb to the DUT's strobe; 2: free
  int  seed = SEED;

  wire signed [17:0] rp_l, rp_r;
  wire signed [19:0] rbus_l, rbus_r, rout_l, rout_r, dout_l, dout_r;
  wire               rjstb;

  // Public contract constants of pc9821_snd86_analog.
  localparam integer OPNA_PEAK = 65536;
  localparam integer PCM_PEAK  = 98304;
  localparam integer GAIN_EASE = 9;

  function automatic [16:0] ref_pcm_gain(input [3:0] att);
    case (att)
      4'h0:    ref_pcm_gain = 17'd95232;
      4'h1:    ref_pcm_gain = 17'd85730;
      4'h2:    ref_pcm_gain = 17'd75090;
      4'h3:    ref_pcm_gain = 17'd63648;
      4'h4:    ref_pcm_gain = 17'd51854;
      4'h5:    ref_pcm_gain = 17'd40736;
      4'h6:    ref_pcm_gain = 17'd31098;
      4'h7:    ref_pcm_gain = 17'd23064;
      4'h8:    ref_pcm_gain = 17'd16483;
      4'h9:    ref_pcm_gain = 17'd11570;
      4'hA:    ref_pcm_gain = 17'd8059;
      4'hB:    ref_pcm_gain = 17'd5549;
      4'hC:    ref_pcm_gain = 17'd3759;
      4'hD:    ref_pcm_gain = 17'd1440;
      4'hE:    ref_pcm_gain = 17'd60;
      default: ref_pcm_gain = 17'd4;
    endcase
  endfunction

  function automatic [17:0] ref_opna_gain(input [3:0] att);
    case (att)
      4'h0:    ref_opna_gain = 18'd131072;
      4'h1:    ref_opna_gain = 18'd117994;
      4'h2:    ref_opna_gain = 18'd103350;
      4'h3:    ref_opna_gain = 18'd87601;
      4'h4:    ref_opna_gain = 18'd71369;
      4'h5:    ref_opna_gain = 18'd56067;
      4'h6:    ref_opna_gain = 18'd42802;
      4'h7:    ref_opna_gain = 18'd31744;
      4'h8:    ref_opna_gain = 18'd22686;
      4'h9:    ref_opna_gain = 18'd15924;
      4'hA:    ref_opna_gain = 18'd11092;
      4'hB:    ref_opna_gain = 18'd7638;
      4'hC:    ref_opna_gain = 18'd5173;
      4'hD:    ref_opna_gain = 18'd1982;
      4'hE:    ref_opna_gain = 18'd83;
      default: ref_opna_gain = 18'd5;
    endcase
  endfunction

  // Independent strobe divider tracking the public cen/16 contract.
  reg [3:0] ref_cdiv = 4'd0;
  reg       ref_stb  = 1'b0;
  wire      ref_stb_n = cen && (ref_cdiv == 4'd15);
  wire      next_rjstb = cen && (ref_cdiv == 4'd14);

  // Independent eased-gain model matching the 0xA466 easing law (sampled at stb_n).
  reg [17+GAIN_EASE:0] ref_ga = 27'(18'd131072) << GAIN_EASE;
  reg [17+GAIN_EASE:0] ref_gb = 27'(17'd95232)  << GAIN_EASE;
  wire [17:0] ref_og_t = ref_opna_gain(opna_att);
  wire [16:0] ref_pg_t = ref_pcm_gain(pcm_att);
  wire signed [18+GAIN_EASE:0] ref_od = $signed({1'b0, ref_og_t, {GAIN_EASE{1'b0}}}) - $signed({1'b0, ref_ga});
  wire signed [18:0] ref_os = 19'(ref_od >>> GAIN_EASE);
  wire [17+GAIN_EASE:0] ref_ga_n = (ref_os == 19'sd0 || ref_os == -19'sd1)
                                   ? {ref_og_t, {GAIN_EASE{1'b0}}}
                                   : 27'($signed({1'b0, ref_ga}) + 28'(ref_os));
  wire signed [18+GAIN_EASE:0] ref_pd = $signed({2'b00, ref_pg_t, {GAIN_EASE{1'b0}}}) - $signed({1'b0, ref_gb});
  wire signed [18:0] ref_ps = 19'(ref_pd >>> GAIN_EASE);
  wire [17+GAIN_EASE:0] ref_gb_n = (ref_ps == 19'sd0 || ref_ps == -19'sd1)
                                   ? {1'b0, ref_pg_t, {GAIN_EASE{1'b0}}}
                                   : 27'($signed({1'b0, ref_gb}) + 28'(ref_ps));
  wire [17:0] g_og = ref_ga_n[17+GAIN_EASE:GAIN_EASE];
  wire [16:0] g_pg = ref_gb_n[16+GAIN_EASE:GAIN_EASE];

  always @(posedge clk) begin
    if (cen) ref_cdiv <= ref_cdiv + 4'd1;
    ref_stb <= ref_stb_n;
    if (ref_stb_n) begin
      ref_ga <= ref_ga_n;
      ref_gb <= ref_gb_n;
    end
  end

  function automatic signed [19:0] join1(input signed [19:0] o, input signed [17:0] p,
                                         input [17:0] og, input [16:0] pg);
    reg signed [38:0] ox;
    reg signed [35:0] px;
    begin
      ox = o * $signed({1'b0, og});
      px = p * $signed({1'b0, pg});
      join1 = 20'(ox >>> 17) + 20'(px >>> 17);
    end
  endfunction

  // Phase 2 reference bus: samples opna and attenuations on ref_stb_n, matching the DUT's contract.
  reg signed [19:0] p2_bus_l = 0, p2_bus_r = 0;
  always @(posedge clk) begin
    if (ref_stb_n) begin
      p2_bus_l <= join1(opna_l, rp_l, g_og, g_pg);
      p2_bus_r <= join1(opna_r, rp_r, g_og, g_pg);
    end
  end
  wire signed [19:0] ana_bus_l = (phase_n == 1) ? rbus_l : p2_bus_l;
  wire signed [19:0] ana_bus_r = (phase_n == 1) ? rbus_r : p2_bus_r;

  // ==== DUT ====
  pc9821_snd86_analog dut (
    .clk(clk), .cen(cen), .pcm_a_l(a_l), .pcm_a_r(a_r), .pcm_b_l(b_l), .pcm_b_r(b_r),
    .pcm_phase(phase), .opna_l(opna_l), .opna_r(opna_r), .opna_att(opna_att), .pcm_att(pcm_att),
    .out_l(dout_l), .out_r(dout_r));
  tbref_snd86_analog ref_ana (
    .clk(clk), .cen(cen), .pcm_a_l(a_l), .pcm_a_r(a_r), .pcm_b_l(b_l), .pcm_b_r(b_r),
    .pcm_phase(phase), .pcm_l(rp_l), .pcm_r(rp_r), .join_stb(rjstb),
    .bus_l(ana_bus_l), .bus_r(ana_bus_r), .out_l(rout_l), .out_r(rout_r));
  tbref_snd86_join ref_join (
    .clk(clk), .stb(rjstb), .opna_l(opna_l), .opna_r(opna_r), .opna_g(g_og),
    .pcm_l(rp_l), .pcm_r(rp_r), .pcm_g(g_pg), .sum_l(rbus_l), .sum_r(rbus_r));

  // Drive: the YM2608 output on the edge after a clock enable (on about one in three), the DAC words
  // and phase at random cycles; the attenuations at random cycles, in phase 1 only outside the
  // reference's join_stb .. the DUT's strobe (where the two chains take them at different edges).
  // A random word inside the analog stage's accepted range [-p, p].
  function automatic signed [19:0] in_range(input integer p);
    in_range = 20'($signed(32'($unsigned($random(seed)) % (2 * p + 1))) - p);
  endfunction
  reg win = 1'b0;
  always @(posedge clk) begin
    if (cen && ($unsigned($random(seed)) % 3 == 0)) begin
      opna_l <= in_range(OPNA_PEAK);
      opna_r <= in_range(OPNA_PEAK);
    end
    if ($unsigned($random(seed)) % 37 == 0) begin
      a_l <= 18'(in_range(PCM_PEAK)); a_r <= 18'(in_range(PCM_PEAK));
      b_l <= 18'(in_range(PCM_PEAK)); b_r <= 18'(in_range(PCM_PEAK));
      phase <= 12'($random(seed));
    end
    if ((phase_n == 2) ? ($unsigned($random(seed)) % 7 == 0)
                       : ((!win && !rjstb && !next_rjstb || ref_stb) && $unsigned($random(seed)) % 23 == 0)) begin
      pcm_att  <= 4'($random(seed));
      opna_att <= 4'($random(seed));
    end
    win <= rjstb ? 1'b1 : (ref_stb ? 1'b0 : win);
  end

  // ==== CHECKS ====
  localparam int LAG = 4;                   // the DUT's output: the reference's, four cycles on
  int since = 999, nstb = 0, commit_at = -1;
  reg signed [19:0] pd_l = 0, pd_r = 0;
  reg signed [19:0] rh_l [0:LAG-1];
  reg signed [19:0] rh_r [0:LAG-1];
  reg        [3:0]  r_oa = 0, r_pa = 0;
  int  k;
  task automatic bad(input string what);
    begin
      errors++;
      if (errors <= 6) $display("FAIL %0d MHz phase %0d strobe %0d: %s", SYS_HZ / 1000000, phase_n, nstb, what);
    end
  endtask
  initial begin
    done = 0; errors = 0; n_cmp = 0; n_moves = 0; n_win_att = 0; bus_max = 0; bus_min = 0;
    for (k = 0; k < LAG; k++) begin rh_l[k] = 0; rh_r[k] = 0; end
  end
  always @(posedge clk) begin
    since = ref_stb ? 0 : since + 1;
    if ($isunknown({dout_l, dout_r})) bad("X on the output");
    // (1) the output moves only on the round's commit, a fixed count of cycles after the strobe.
    if (dout_l !== pd_l || dout_r !== pd_r) begin
      n_moves++;
      if (commit_at < 0) commit_at = since;
      else if (since != commit_at) bad($sformatf("the output moved %0d cycles after the strobe, %0d before", since, commit_at));
    end
    // (2) & (3) both phase 1 (held att) and phase 2 (free-moving att, sampled at stb_n):
    //     every public output word equals the reference chain's, LAG cycles on, on every cycle.
    n_cmp++;
    if (dout_l !== rh_l[LAG-1] || dout_r !== rh_r[LAG-1])
      bad($sformatf("output %0d/%0d, the reference %0d cycles back %0d/%0d", dout_l, dout_r, LAG, rh_l[LAG-1], rh_r[LAG-1]));
    if (rjstb) begin r_oa = opna_att; r_pa = pcm_att; end
    if (ref_stb_n) begin
      reg signed [19:0] jb_l, jb_r;
      nstb++;
      jb_l = join1(opna_l, rp_l, g_og, g_pg);
      jb_r = join1(opna_r, rp_r, g_og, g_pg);
      if (jb_l > bus_max) bus_max = jb_l;
      if (jb_r > bus_max) bus_max = jb_r;
      if (jb_l < bus_min) bus_min = jb_l;
      if (jb_r < bus_min) bus_min = jb_r;
      if (phase_n == 2 && (opna_att != r_oa || pcm_att != r_pa)) n_win_att++;
    end
    pd_l = dout_l; pd_r = dout_r;
    for (k = LAG - 1; k > 0; k--) begin rh_l[k] = rh_l[k-1]; rh_r[k] = rh_r[k-1]; end
    rh_l[0] = rout_l; rh_r[0] = rout_r;
    if (nstb == NSTB && phase_n == 1) begin phase_n = 2; nstb = 0; end
    else if (nstb == NSTB && phase_n == 2) done = 1;
  end
endmodule

module tb_pc9821_snd86_join;
  wire d90, d50;
  int  e90, e50, c90, c50, m90, m50, w90, w50, x90, x50, n90, n50;
  tb_pc9821_snd86_join_chain #(.SYS_HZ(90_000_000), .SEED(32'h5EED_86A0)) c_90 (
    .done(d90), .errors(e90), .n_cmp(c90), .n_moves(m90), .n_win_att(w90), .bus_max(x90), .bus_min(n90));
  tb_pc9821_snd86_join_chain #(.SYS_HZ(50_000_000), .SEED(32'h5EED_86A5)) c_50 (
    .done(d50), .errors(e50), .n_cmp(c50), .n_moves(m50), .n_win_att(w50), .bus_max(x50), .bus_min(n50));

  initial begin
    int errors;
    wait (d90 && d50);
    #100;
    // ==== VERDICT ====
    errors = e90 + e50;
    $display("TB_PC9821_SND86_JOIN: 90 MHz %0d cycles compared, %0d output moves, %0d attenuation moves between the chains' edges; 50 MHz %0d, %0d, %0d; commit %0d/%0d cycles after the strobe",
             c90, m90, w90, c50, m50, w50, c_90.commit_at, c_50.commit_at);
    if (c90 < 100000 || c50 < 50000 || m90 < 2500 || m50 < 2500) begin
      errors++; $display("FAIL snd86_join: too few cycles or output moves to judge");
    end
    if (x90 <= 71863 || x50 <= 71863 || n90 >= -71865 || n50 >= -71865) begin
      errors++; $display("FAIL snd86_join: the bus read %0d..%0d (90 MHz), %0d..%0d (50 MHz), inside the reachable range", n90, x90, n50, x50);
    end
    if (w90 < 100 || w50 < 100) begin
      errors++; $display("FAIL snd86_join: phase 2 moved too few attenuations between the chains' edges");
    end
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_JOIN: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_JOIN: PASS");
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_SND86_JOIN: watchdog expired");
  end
endmodule

`default_nettype wire
