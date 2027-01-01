`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PCM86_DAC: pc9821_audio_fir_engine computes exact rounded MAC convolutions in both parallel mirrored/saturating mode (including saturation rails and queued start-while-busy) and serial non-mirrored mode, and pc9821_pcm86_dac's 8x polyphase interpolator (the PC-9801-86 YM3433B/PCM61P stage) achieves unity DC gain on both channels, maintains exact prev/curr first-order-hold pair continuity across every sub-phase step, and matches its 384-tap prototype impulse response bit-for-bit across all 8 polyphase branches.

module tb_pc9821_pcm86_dac;
  reg clk = 1'b0;
  always #10 clk = ~clk;

  // ==== DUT ====
  // Instance 1: pc9821_audio_fir_engine in parallel mirrored + saturating mode (5 taps, CMIRROR=2, SHIFT=14).
  reg                p_wr_en = 1'b0;
  reg         [3:0]  p_wr_addr = 4'd0;
  reg  signed [19:0] p_wr_l = 20'sd0, p_wr_r = 20'sd0;
  reg                p_start = 1'b0;
  reg         [3:0]  p_start_addr = 4'd0;
  wire        [2:0]  p_caddr;
  reg  signed [17:0] p_cdata = 18'sd0;
  wire               p_busy, p_done;
  wire signed [19:0] p_out_l, p_out_r;

  // Symmetric 5-tap coefficients: h[0]=h[4]=1024, h[1]=h[3]=4096, h[2]=16384 (mirrored around CMIRROR=2).
  reg signed [17:0] p_coef [0:7];
  initial begin
    p_coef[0] = 18'sd1024;
    p_coef[1] = 18'sd4096;
    p_coef[2] = 18'sd16384;
    p_coef[3] = 18'sd0; p_coef[4] = 18'sd0; p_coef[5] = 18'sd0; p_coef[6] = 18'sd0; p_coef[7] = 18'sd0;
  end
  always @(posedge clk) p_cdata <= p_coef[p_caddr];

  pc9821_audio_fir_engine #(
      .TAPS(5), .STRIDE(1), .RAM_AW(4), .CMIRROR(2), .COEF_AW(3), .SHIFT(14),
      .DW(20), .OW(20), .HOLD_OUT(1), .SAT(1), .MIRROR(1), .SERIAL(0)
  ) u_fir_par (
      .clk(clk),
      .wr_en(p_wr_en), .wr_addr(p_wr_addr), .wr_l(p_wr_l), .wr_r(p_wr_r),
      .start(p_start), .start_addr(p_start_addr), .phase(3'd0),
      .coef_addr(p_caddr), .coef_data(p_cdata),
      .busy(p_busy), .done(p_done), .out_l(p_out_l), .out_r(p_out_r)
  );

  // Instance 2: pc9821_audio_fir_engine in serial non-mirrored mode (4 taps, STRIDE=2, SHIFT=15, SAT=0).
  reg                s_wr_en = 1'b0;
  reg         [3:0]  s_wr_addr = 4'd0;
  reg  signed [19:0] s_wr_l = 20'sd0, s_wr_r = 20'sd0;
  reg                s_start = 1'b0;
  reg         [3:0]  s_start_addr = 4'd0;
  reg         [2:0]  s_phase = 3'd0;
  wire        [2:0]  s_caddr;
  reg  signed [17:0] s_cdata = 18'sd0;
  wire               s_busy, s_done;
  wire signed [19:0] s_out_l, s_out_r;

  reg signed [17:0] s_coef [0:7];
  initial begin
    // Phase 0: taps [0,2,4,6] = 8192, 4096, -2048, 1024; Phase 1: taps [1,3,5,7] = 16384, -8192, 4096, -1024.
    s_coef[0] = 18'sd8192;  s_coef[1] = 18'sd16384;
    s_coef[2] = 18'sd4096;  s_coef[3] = -18'sd8192;
    s_coef[4] = -18'sd2048; s_coef[5] = 18'sd4096;
    s_coef[6] = 18'sd1024;  s_coef[7] = -18'sd1024;
  end
  always @(posedge clk) s_cdata <= s_coef[s_caddr];

  pc9821_audio_fir_engine #(
      .TAPS(4), .STRIDE(2), .RAM_AW(4), .CMIRROR(7), .COEF_AW(3), .SHIFT(15),
      .DW(20), .OW(20), .HOLD_OUT(1), .SAT(0), .MIRROR(0), .SERIAL(1)
  ) u_fir_ser (
      .clk(clk),
      .wr_en(s_wr_en), .wr_addr(s_wr_addr), .wr_l(s_wr_l), .wr_r(s_wr_r),
      .start(s_start), .start_addr(s_start_addr), .phase(s_phase),
      .coef_addr(s_caddr), .coef_data(s_cdata),
      .busy(s_busy), .done(s_done), .out_l(s_out_l), .out_r(s_out_r)
  );

  // Instance 3: pc9821_pcm86_dac (8x polyphase interpolator over serial 48-tap FIR).
  reg  signed [15:0] dac_in_l = 16'sd0, dac_in_r = 16'sd0;
  reg         [2:0]  dac_sub_phase = 3'd0;
  wire signed [17:0] dac_prev_l, dac_prev_r, dac_curr_l, dac_curr_r;

  pc9821_pcm86_dac u_dac (
      .clk(clk),
      .pcm_in_l(dac_in_l), .pcm_in_r(dac_in_r),
      .sub_phase(dac_sub_phase),
      .prev_l(dac_prev_l), .prev_r(dac_prev_r),
      .curr_l(dac_curr_l), .curr_r(dac_curr_r)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL pcm86_dac: %0s @ %0t", msg, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic p_write(input [3:0] addr, input signed [19:0] l, input signed [19:0] r);
    begin
      @(negedge clk);
      p_wr_en = 1'b1; p_wr_addr = addr; p_wr_l = l; p_wr_r = r;
      @(posedge clk);
      @(negedge clk);
      p_wr_en = 1'b0;
    end
  endtask

  task automatic s_write(input [3:0] addr, input signed [19:0] l, input signed [19:0] r);
    begin
      @(negedge clk);
      s_wr_en = 1'b1; s_wr_addr = addr; s_wr_l = l; s_wr_r = r;
      @(posedge clk);
      @(negedge clk);
      s_wr_en = 1'b0;
    end
  endtask

  // Step pc9821_pcm86_dac by one 8x sub-phase (waiting 120 clocks so the 103-cycle serial FIR completes)
  // and assert FOH pair continuity (prev equals the previous curr on every step).
  reg signed [17:0] last_curr_l = 18'sd0, last_curr_r = 18'sd0;
  task automatic dac_step(input [2:0] next_ph, input signed [15:0] xl, input signed [15:0] xr);
    begin
      last_curr_l = dac_curr_l;
      last_curr_r = dac_curr_r;
      @(negedge clk);
      dac_in_l      = xl;
      dac_in_r      = xr;
      dac_sub_phase = next_ph;
      @(posedge clk); #1;
      check(dac_prev_l === last_curr_l && dac_prev_r === last_curr_r,
            $sformatf("DAC FOH continuity at ph=%0d: prev=(%0d,%0d) want (%0d,%0d)",
                      next_ph, dac_prev_l, dac_prev_r, last_curr_l, last_curr_r));
      repeat (119) @(posedge clk);
    end
  endtask

  // Derive the 384-tap Kaiser-windowed sinc prototype independently from its math spec
  // (L=8, TAPS=48, cutoff=0.50 fs, beta=9.0, Q16, each branch trimmed to sum to 65536).
  localparam real PI = 3.14159265358979323846;
  reg signed [17:0] proto_ref [0:383];

  function automatic real bessel_i0(input real x);
    real sum, term, half_x;
    integer n;
    begin
      half_x = x * 0.5;
      sum  = 1.0;
      term = 1.0;
      for (n = 1; n <= 24; n = n + 1) begin
        term = term * (half_x / $itor(n)) * (half_x / $itor(n));
        sum  = sum + term;
      end
      bessel_i0 = sum;
    end
  endfunction

  task automatic derive_proto;
    real    h [0:383];
    real    hsum, idx, arg, u, w, s_val, i0_b;
    integer i, jj, kk, best_k, abs_v, best_abs, bsum, qv;
    begin
      i0_b = bessel_i0(9.0);
      hsum = 0.0;
      for (i = 0; i < 384; i = i + 1) begin
        idx = $itor(i) - 191.5;
        arg = idx / 8.0; // 2 * 0.50 / 8 * idx
        s_val = (arg == 0.0) ? 1.0 : ($sin(PI * arg) / (PI * arg));
        u = (2.0 * $itor(i) / 383.0) - 1.0;
        w = bessel_i0(9.0 * $sqrt(1.0 - u * u)) / i0_b;
        h[i] = (1.0 / 8.0) * s_val * w;
        hsum = hsum + h[i];
      end
      for (i = 0; i < 384; i = i + 1) begin
        w = h[i] * 8.0 / hsum * 65536.0;
        qv = (w >= 0.0) ? $rtoi(w + 0.5) : -$rtoi(-w + 0.5);
        proto_ref[i] = 18'(qv);
      end
      for (jj = 0; jj < 8; jj = jj + 1) begin
        best_k   = 0;
        best_abs = -1;
        bsum     = 0;
        for (kk = 0; kk < 48; kk = kk + 1) begin
          qv = int'(proto_ref[jj + 8 * kk]);
          bsum = bsum + qv;
          abs_v = (qv < 0) ? -qv : qv;
          if (abs_v > best_abs) begin
            best_abs = abs_v;
            best_k   = kk;
          end
        end
        proto_ref[jj + 8 * best_k] = proto_ref[jj + 8 * best_k] + 18'(65536 - bsum);
      end
    end
  endtask

  // ==== STIMULUS ====
  integer k, j, m, wait_c, done_cnt;
  reg signed [19:0] first_l, first_r, second_l, second_r;
  reg signed [63:0] ref_l, ref_r;
  reg signed [17:0] proto_c;

  initial begin
    derive_proto();
    repeat (4) @(posedge clk);

    // 1. Parallel FIR mirrored convolution: write x[0..4] = L(100,200,300,400,500), R(-100,-200,0,200,100).
    // base=4 -> tap k reads ram[4-k]: k=0->x[4], k=1->x[3], k=2->x[2], k=3->x[1], k=4->x[0].
    // h = [1024, 4096, 16384, 4096, 1024], SHIFT=14 (divisor 16384, round +8192):
    // L = (1024*500 + 4096*400 + 16384*300 + 4096*200 + 1024*100 + 8192) >>> 14 = (7987200+8192)>>14 = 488.
    // R = (1024*100 + 4096*200 + 16384*0 + 4096*(-200) + 1024*(-100) + 8192) >>> 14 = 0.
    p_write(4'd0, 20'sd100,  -20'sd100);
    p_write(4'd1, 20'sd200,  -20'sd200);
    p_write(4'd2, 20'sd300,   20'sd0);
    p_write(4'd3, 20'sd400,   20'sd200);
    p_write(4'd4, 20'sd500,   20'sd100);

    @(negedge clk); p_start = 1'b1; p_start_addr = 4'd4;
    @(posedge clk);
    @(negedge clk); p_start = 1'b0;

    wait_c = 0;
    while (!p_done && wait_c < 40) begin @(posedge clk); #1; wait_c = wait_c + 1; end
    check(p_done === 1'b1, "parallel FIR completed with done pulse");
    check(p_out_l === 20'sd488, $sformatf("parallel FIR mirrored L=%0d want 488", p_out_l));
    check(p_out_r === 20'sd0,   $sformatf("parallel FIR mirrored R=%0d want 0", p_out_r));

    // 2. Parallel FIR saturation rails (SAT=1) + queued start-while-busy (pend).
    // Fill ram[8..12] with full-scale L=+400000, R=-400000 -> sum = 26624/16384 * 400000 = 650000 > 524287 -> rails!
    for (k = 8; k <= 12; k = k + 1)
      p_write(k[3:0], 20'sd400000, -20'sd400000);

    // Start run A (addr=12, saturating), wait until busy=1, then queue run B (addr=4, L=488, R=0) while busy!
    @(negedge clk); p_start = 1'b1; p_start_addr = 4'd12;
    @(posedge clk);
    @(negedge clk); p_start = 1'b0;
    wait_c = 0;
    while (!p_busy && wait_c < 10) begin @(posedge clk); #1; wait_c = wait_c + 1; end
    check(p_busy === 1'b1, "parallel FIR asserted busy");

    @(negedge clk); p_start = 1'b1; p_start_addr = 4'd4;
    @(posedge clk);
    @(negedge clk); p_start = 1'b0;

    done_cnt = 0;
    for (wait_c = 0; wait_c < 50 && done_cnt < 2; wait_c = wait_c + 1) begin
      @(posedge clk); #1;
      if (p_done) begin
        if (done_cnt == 0) begin first_l = p_out_l; first_r = p_out_r; end
        else               begin second_l = p_out_l; second_r = p_out_r; end
        done_cnt = done_cnt + 1;
      end
    end
    check(done_cnt == 2, $sformatf("queued start-while-busy produced %0d done pulses, want 2", done_cnt));
    check(first_l  ===  20'sd524287, $sformatf("SAT=1 +rail L=%0d want 524287", first_l));
    check(first_r  === -20'sd524288, $sformatf("SAT=1 -rail R=%0d want -524288", first_r));
    check(second_l ===  20'sd488 && second_r === 20'sd0,
          $sformatf("queued second run produced (%0d,%0d) want (488,0)", second_l, second_r));

    // 3. Serial non-mirrored FIR (SERIAL=1, STRIDE=2, SHIFT=15): phase 0 and phase 1.
    s_write(4'd0,  20'sd1000, -20'sd2000);
    s_write(4'd1,  20'sd3000,  20'sd1000);
    s_write(4'd2, -20'sd2000,  20'sd4000);
    s_write(4'd3,  20'sd4000, -20'sd3000);
    // Phase 0 at base=3: k=0..3 reads ram[3,2,1,0], coef [8192,4096,-2048,1024]
    // L = (8192*4000 + 4096*(-2000) - 2048*3000 + 1024*1000 + 16384) >>> 15 = (19456000+16384)>>15 = 594.
    // R = (8192*(-3000) + 4096*4000 - 2048*1000 + 1024*(-2000) + 16384) >>> 15 = (-12288000+16384)>>15 = -375.
    @(negedge clk); s_start = 1'b1; s_start_addr = 4'd3; s_phase = 3'd0;
    @(posedge clk);
    @(negedge clk); s_start = 1'b0;
    wait_c = 0;
    while (!s_done && wait_c < 40) begin @(posedge clk); #1; wait_c = wait_c + 1; end
    check(s_done === 1'b1, "serial FIR phase 0 completed");
    check(s_out_l === 20'sd594 && s_out_r === -20'sd375,
          $sformatf("serial FIR ph0 got (%0d,%0d) want (594,-375)", s_out_l, s_out_r));

    // Phase 1 at base=3: coef [16384,-8192,4096,-1024]
    // L = (16384*4000 - 8192*(-2000) + 4096*3000 - 1024*1000 + 16384) >>> 15 = (93184000+16384)>>15 = 2844.
    // R = (16384*(-3000) - 8192*4000 + 4096*1000 - 1024*(-2000) + 16384) >>> 15 = (-75776000+16384)>>15 = -2312.
    @(negedge clk); s_start = 1'b1; s_start_addr = 4'd3; s_phase = 3'd1;
    @(posedge clk);
    @(negedge clk); s_start = 1'b0;
    wait_c = 0;
    while (!s_done && wait_c < 40) begin @(posedge clk); #1; wait_c = wait_c + 1; end
    check(s_done === 1'b1, "serial FIR phase 1 completed");
    check(s_out_l === 20'sd2844 && s_out_r === -20'sd2312,
          $sformatf("serial FIR ph1 got (%0d,%0d) want (2844,-2312)", s_out_l, s_out_r));

    // 4. pc9821_pcm86_dac DC unity gain across all 8 polyphase branches (60 samples to fill 48-tap delay line).
    // Start by aligning sub_phase to 7 so the next step (0) triggers push=1.
    dac_step(3'd7, 16'sd0, 16'sd0);
    for (k = 0; k < 56; k = k + 1) begin
      for (j = 0; j < 8; j = j + 1)
        dac_step(j[2:0], 16'sd16384, -16'sd12000);
    end
    // Check all 8 branches at steady-state DC.
    for (j = 0; j < 8; j = j + 1) begin
      dac_step(j[2:0], 16'sd16384, -16'sd12000);
      check((dac_curr_l >= 18'sd16380) && (dac_curr_l <= 18'sd16388),
            $sformatf("DAC DC L at ph=%0d: got %0d want ~16384", j, dac_curr_l));
      check((dac_curr_r >= -18'sd12004) && (dac_curr_r <= -18'sd11996),
            $sformatf("DAC DC R at ph=%0d: got %0d want ~-12000", j, dac_curr_r));
    end

    // 5. pc9821_pcm86_dac impulse response bit-exact check against its 384-tap PROTO across all 8 branches.
    // Flush delay line to 0 for 52 sample periods.
    for (k = 0; k < 52; k = k + 1) begin
      for (j = 0; j < 8; j = j + 1)
        dac_step(j[2:0], 16'sd0, 16'sd0);
    end
    check(dac_curr_l === 18'sd0 && dac_curr_r === 18'sd0,
          $sformatf("DAC zero flush got (%0d,%0d) want (0,0)", dac_curr_l, dac_curr_r));

    // Inject one impulse sample (xl = 16384, xr = -8192) on sample n=0 (pushed on j=0), then zeros for n=1..48.
    // Note: curr_l/curr_r capture branch (j-1)'s FIR result when sub_phase steps to j.
    for (k = 0; k < 48; k = k + 1) begin
      for (j = 0; j < 8; j = j + 1) begin
        dac_step(j[2:0], (k == 0) ? 16'sd16384 : 16'sd0, (k == 0) ? -16'sd8192 : 16'sd0);
        // The sample just captured in curr_l/curr_r belongs to the previous sub_phase (m = 8*k + j - 1).
        if (k > 0 || j > 0) begin
          m = k * 8 + j - 1;
          proto_c = proto_ref[m];
          ref_l = (64'($signed(proto_c)) * 64'sd16384 + 64'sd32768) >>> 16;
          ref_r = (64'($signed(proto_c)) * -64'sd8192 + 64'sd32768) >>> 16;
          check(dac_curr_l === ref_l[17:0] && dac_curr_r === ref_r[17:0],
                $sformatf("DAC impulse m=%0d: got (%0d,%0d) want (%0d,%0d)",
                          m, dac_curr_l, dac_curr_r, ref_l[17:0], ref_r[17:0]));
        end
      end
    end
    // Capture the final 384th tap (m = 383) on the next step to j=0.
    dac_step(3'd0, 16'sd0, 16'sd0);
    proto_c = proto_ref[383];
    ref_l = (64'($signed(proto_c)) * 64'sd16384 + 64'sd32768) >>> 16;
    ref_r = (64'($signed(proto_c)) * -64'sd8192 + 64'sd32768) >>> 16;
    check(dac_curr_l === ref_l[17:0] && dac_curr_r === ref_r[17:0],
          $sformatf("DAC impulse m=383: got (%0d,%0d) want (%0d,%0d)",
                    dac_curr_l, dac_curr_r, ref_l[17:0], ref_r[17:0]));

    // 6. Stopband image rejection at P0S70 (f0 = 7/16 fs = 19294.4 Hz at 44101.5 Hz; first sampling
    //    image fs1- = 9/16 fs = 24807.1 Hz; Xe10 measured fs1- = -101.1/-101.6 dB in
    //    docs/probes/XAUD-XE10-HF-wide.txt:15,33; interpolator spec is flat passband & >= 90 dB stopband).
    begin : hfw_p0s70_image_check
      integer n_in, ph_j, m_out;
      real    s_in, ang, y_val;
      real    re7, im7, re9, im9, re23, im23, re25, im25;
      real    mag7, mag9, mag23, mag25, gain_f0, rej_fs1m_db, rej_fs1p_db, rej_fs2m_db;
      reg signed [15:0] x_q;
      integer q_tmp;
      // Settle 64 input samples of P0S70 (exact 16-sample period = 128 output 8x samples).
      for (n_in = 0; n_in < 64; n_in = n_in + 1) begin
        s_in  = 28000.0 * $sin(2.0 * PI * 7.0 * $itor(n_in) / 16.0);
        q_tmp = (s_in >= 0.0) ? $rtoi(s_in + 0.5) : -$rtoi(-s_in + 0.5);
        x_q   = 16'(q_tmp);
        for (ph_j = 0; ph_j < 8; ph_j = ph_j + 1)
          dac_step(ph_j[2:0], x_q, x_q);
      end
      re7 = 0.0; im7 = 0.0; re9 = 0.0; im9 = 0.0;
      re23 = 0.0; im23 = 0.0; re25 = 0.0; im25 = 0.0;
      m_out = 0;
      for (n_in = 64; n_in < 80; n_in = n_in + 1) begin
        s_in  = 28000.0 * $sin(2.0 * PI * 7.0 * $itor(n_in) / 16.0);
        q_tmp = (s_in >= 0.0) ? $rtoi(s_in + 0.5) : -$rtoi(-s_in + 0.5);
        x_q   = 16'(q_tmp);
        for (ph_j = 0; ph_j < 8; ph_j = ph_j + 1) begin
          dac_step(ph_j[2:0], x_q, x_q);
          y_val = $itor(dac_curr_l);
          ang   = 2.0 * PI * $itor(m_out) / 128.0;
          re7  = re7  + y_val * $cos(7.0  * ang); im7  = im7  - y_val * $sin(7.0  * ang);
          re9  = re9  + y_val * $cos(9.0  * ang); im9  = im9  - y_val * $sin(9.0  * ang);
          re23 = re23 + y_val * $cos(23.0 * ang); im23 = im23 - y_val * $sin(23.0 * ang);
          re25 = re25 + y_val * $cos(25.0 * ang); im25 = im25 - y_val * $sin(25.0 * ang);
          m_out = m_out + 1;
        end
      end
      mag7  = $sqrt(re7  * re7  + im7  * im7);
      mag9  = $sqrt(re9  * re9  + im9  * im9);
      mag23 = $sqrt(re23 * re23 + im23 * im23);
      mag25 = $sqrt(re25 * re25 + im25 * im25);
      gain_f0     = mag7 / (64.0 * 28000.0);
      rej_fs1m_db = 20.0 * $log10((mag9  > 1.0e-9 ? mag9  : 1.0e-9) / mag7);
      rej_fs1p_db = 20.0 * $log10((mag23 > 1.0e-9 ? mag23 : 1.0e-9) / mag7);
      rej_fs2m_db = 20.0 * $log10((mag25 > 1.0e-9 ? mag25 : 1.0e-9) / mag7);
      $display("NOTE pcm86_dac P0S70 (XAUD-XE10-HF-wide): gain=%.5f fs1-=%.2f dB fs1+=%.2f dB fs2-=%.2f dB",
               gain_f0, rej_fs1m_db, rej_fs1p_db, rej_fs2m_db);
      check(gain_f0 >= 0.99 && gain_f0 <= 1.01,
            $sformatf("P0S70 passband gain %.5f out of [0.99, 1.01]", gain_f0));
      check(rej_fs1m_db <= -89.0,
            $sformatf("P0S70 fs1- (0.5625 fs) image %.2f dB > -89 dB", rej_fs1m_db));
      check(rej_fs1p_db <= -87.0,
            $sformatf("P0S70 fs1+ (1.4375 fs) image %.2f dB > -87 dB", rej_fs1p_db));
      check(rej_fs2m_db <= -95.0,
            $sformatf("P0S70 fs2- (1.5625 fs) image %.2f dB > -95 dB", rej_fs2m_db));
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_DAC: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_PCM86_DAC: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_PCM86_DAC: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM86_DAC: TIMEOUT");
  end
endmodule
