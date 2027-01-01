`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MT32PI_CDC_GUARD: pc9821_mt32pi_link synchronizes and debounces asynchronous USER_IN I2S pins (BCLK, WS, rate-detect) into clk_audio: sweeping async I2S phase offsets across a full clk_audio period on both straight and crossed cables delivers exactly one single-cycle pi_stb pulse per stereo pair with exact pi_l/pi_r sample alignment (zero off-by-one mismatch), and narrow async glitches on WS or BCLK near posedge clk_audio (including a 1-cycle WS dip during Left-word completion) produce zero spurious pi_stb pulses.
`default_nettype none

module tb_pc9821_mt32pi_cdc_guard;
  localparam real CYCLE_SYS_NS   = 1000.0 / 90.0;
  localparam real CYCLE_AUDIO_NS = 1000.0 / 24.576;

  reg clk_sys = 1'b0, clk_audio = 1'b0;
  always #(CYCLE_SYS_NS / 2.0)   clk_sys   = ~clk_sys;
  always #(CYCLE_AUDIO_NS / 2.0) clk_audio = ~clk_audio;

  reg reset = 1'b1;

  // Cable mode: 0 = straight (BCLK=6, WS=5, SDAT=2), 1 = crossed (BCLK=4, WS=2, SDAT=5)
  reg cable_crossed = 1'b0;
  reg bclk_drv = 1'b0, ws_drv = 1'b0, sdat_drv = 1'b0;

  wire [6:0] user_in = cable_crossed
      ? {1'b0, sdat_drv, bclk_drv, 1'b1, ws_drv,   1'b1, 1'b1}
      : {bclk_drv, ws_drv, 1'b0,   1'b1, sdat_drv, 1'b1, 1'b1};

  // ==== DUT ====
  wire [15:0] pi_l, pi_r;
  wire        pi_stb;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(90_000_000)) dut (
      .clk_sys       (clk_sys),
      .clk_audio     (clk_audio),
      .clk_vid       (1'b0),
      .vid_ce        (1'b0),
      .vid_vs        (1'b0),
      .vid_de        (1'b0),
      .rgb_in        (24'd0),
      .rgb_out       (),
      .osd_info      (2'd0),
      .info_req      (),
      .info          (),
      .reset         (reset),
      .osd_off       (1'b0),
      .osd_fluidsynth(1'b0),
      .osd_rom       (2'd0),
      .osd_soundfont (3'd0),
      .mpu_tx        (1'b1),
      .uart_midi     (1'b0),
      .level_code    (5'd31),
      .user_in       (user_in),
      .user_out      (),
      .use_pi        (),
      .mpu_present   (),
      .uart_tx       (),
      .present       (),
      .vol_code      (),
      .pi_l          (pi_l),
      .pi_r          (pi_r),
      .pi_stb        (pi_stb)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== CHECKS ====
  integer fails = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin
      fails = fails + 1;
      $display("TB_PC9821_MT32PI_CDC_GUARD: FAIL %s", what);
    end
  endtask

  // Monitor pi_stb pulses, width, and captured sample values on every clk_audio edge.
  reg        monitor_en = 1'b0;
  reg        prev_stb   = 1'b0;
  integer    stb_count  = 0;
  reg [15:0] cap_l      = 16'd0;
  reg [15:0] cap_r      = 16'd0;
  always @(posedge clk_audio) begin
    if (monitor_en) begin
      if (pi_stb) begin
        if (prev_stb)
          check(1'b0, "pi_stb stayed high for two consecutive clk_audio cycles");
        stb_count = stb_count + 1;
        cap_l     = pi_l;
        cap_r     = pi_r;
      end
      prev_stb <= pi_stb;
    end else begin
      prev_stb <= 1'b0;
    end
  end

  // Async I2S half-period (8 * clk_audio = 325.5 ns, 1.536 MHz BCLK, 48 kHz stereo at 32 BCLK/frame).
  localparam real BCLK_HALF_NS = 325.52;

  task automatic drive_i2s_word_async(input [15:0] w, input bit w_ws, input bit next_ws);
    integer i;
    begin
      for (i = 15; i >= 0; i = i - 1) begin
        bclk_drv = 1'b0;
        sdat_drv = w[i];
        ws_drv   = (i == 0) ? next_ws : w_ws;
        #(BCLK_HALF_NS);
        bclk_drv = 1'b1;
        #(BCLK_HALF_NS);
      end
    end
  endtask

  task automatic drive_stereo_pair_phase(
      input real       phase_ns,
      input [15:0]     wl,
      input [15:0]     wr,
      input string     tag
  );
    begin
      @(posedge clk_audio);
      #(phase_ns);
      stb_count  = 0;
      monitor_en = 1'b1;
      drive_i2s_word_async(wl, 1'b0, 1'b1);
      drive_i2s_word_async(wr, 1'b1, 1'b0);
      // Wait for pipeline drain (well before next frame, still within right-word hold).
      repeat (10) @(posedge clk_audio);
      monitor_en = 1'b0;
      check(stb_count == 1, $sformatf("%s: got %0d pi_stb pulses, want 1", tag, stb_count));
      check(cap_l === wl && cap_r === wr,
            $sformatf("%s: captured %04x/%04x at pi_stb, want %04x/%04x", tag, cap_l, cap_r, wl, wr));
    end
  endtask

  // Drive a stereo pair with a narrow async low glitch on WS during Left-word completion (where WS=1).
  task automatic drive_stereo_with_ws_glitch(
      input integer glitch_delay_clks,
      input [15:0]  wl,
      input [15:0]  wr
  );
    integer i;
    begin
      @(posedge clk_audio);
      #2.0;
      stb_count  = 0;
      monitor_en = 1'b1;
      // Left word bits 15..1
      for (i = 15; i >= 1; i = i - 1) begin
        bclk_drv = 1'b0;
        sdat_drv = wl[i];
        ws_drv   = 1'b0;
        #(BCLK_HALF_NS);
        bclk_drv = 1'b1;
        #(BCLK_HALF_NS);
      end
      // Left word bit 0: WS transitions 0->1 before BCLK rise
      bclk_drv = 1'b0;
      sdat_drv = wl[0];
      ws_drv   = 1'b1;
      #(BCLK_HALF_NS);
      bclk_drv = 1'b1;
      // Inject a single-cycle (20 ns) async low glitch on WS straddling the next posedge clk_audio.
      repeat (glitch_delay_clks) @(posedge clk_audio);
      #30.0;
      ws_drv = 1'b0;
      #20.0; // straddles exactly one posedge clk_audio (period 40.69 ns: t+30 to t+50 crosses t+40.69)
      ws_drv = 1'b1;
      #(BCLK_HALF_NS);
      // Right word (all 16 bits, WS transitions 1->0 on bit 0)
      drive_i2s_word_async(wr, 1'b1, 1'b0);
      repeat (10) @(posedge clk_audio);
      monitor_en = 1'b0;
      // Note: sys/mt32pi.sv (frozen) samples raw i2s_ws for its own shift register, so this test
      // checks pc9821_mt32pi_link's own synchronized strobe invariant: exactly 1 pi_stb per pair.
      check(stb_count == 1,
            $sformatf("WS glitch @+%0d clks: got %0d pi_stb pulses, want 1", glitch_delay_clks, stb_count));
    end
  endtask

  integer k;
  reg [15:0] wl_v, wr_v;
  real ph;

  initial begin
    repeat (20) @(posedge clk_sys);
    reset = 1'b0;
    repeat (20) @(posedge clk_sys);

    // ---- 1. Straight cable: warm up rate detector & initial WS state
    cable_crossed = 1'b0;
    repeat (4) begin
      drive_i2s_word_async(16'h0000, 1'b0, 1'b1);
      drive_i2s_word_async(16'h0000, 1'b1, 1'b0);
    end
    repeat (12) @(posedge clk_audio);

    // Sweep 16 phase offsets across full clk_audio period (40.69 ns), including edges right near posedge clk_audio.
    for (k = 0; k < 16; k = k + 1) begin
      ph   = (k == 0) ? 0.1 : (k == 15) ? (CYCLE_AUDIO_NS - 0.1) : (k * (CYCLE_AUDIO_NS / 16.0));
      wl_v = 16'h1000 + 16'(k * 16'h0311);
      wr_v = 16'hA500 ^ 16'(k * 16'h0723);
      drive_stereo_pair_phase(ph, wl_v, wr_v, $sformatf("straight ph=%0.2fns", ph));
    end

    // ---- 2. Async WS glitch immunity across offsets 0..5 clk_audio cycles after Left-word BCLK rise
    for (k = 0; k <= 5; k = k + 1) begin
      wl_v = 16'h2400 + 16'(k * 16'h0101);
      wr_v = 16'hC300 + 16'(k * 16'h0203);
      drive_stereo_with_ws_glitch(k, wl_v, wr_v);
    end

    // ---- 3. Narrow async BCLK runt pulses near posedge clk_audio produce zero spurious pi_stb
    bclk_drv = 1'b0;
    ws_drv   = 1'b0;
    repeat (12) @(posedge clk_audio);
    stb_count  = 0;
    monitor_en = 1'b1;
    for (k = 0; k < 12; k = k + 1) begin
      @(posedge clk_audio);
      #(k * 3.0 + 1.0);
      ws_drv   = k[0];
      bclk_drv = 1'b1;
      #18.0; // narrow runt (< half clk_audio period)
      bclk_drv = 1'b0;
      repeat (6) @(posedge clk_audio);
    end
    monitor_en = 1'b0;
    check(stb_count == 0, $sformatf("narrow async BCLK runts produced %0d spurious pi_stb pulses", stb_count));

    // ---- 4. Crossed cable: warm up rate detector to switch crossed=1, then sweep 8 phase offsets
    cable_crossed = 1'b1;
    bclk_drv = 1'b0;
    ws_drv   = 1'b0;
    sdat_drv = 1'b0;
    repeat (40) @(posedge clk_audio);
    repeat (6) begin
      drive_i2s_word_async(16'h0000, 1'b0, 1'b1);
      drive_i2s_word_async(16'h0000, 1'b1, 1'b0);
    end
    repeat (12) @(posedge clk_audio);
    for (k = 0; k < 8; k = k + 1) begin
      ph   = k * (CYCLE_AUDIO_NS / 8.0) + 0.2;
      wl_v = 16'h5500 + 16'(k * 16'h0137);
      wr_v = 16'h3C00 ^ 16'(k * 16'h0519);
      drive_stereo_pair_phase(ph, wl_v, wr_v, $sformatf("crossed ph=%0.2fns", ph));
    end

    // ---- 5. Warm reset during an active I2S stereo frame must suppress pi_stb (no zero sample)
    cable_crossed = 1'b0;
    repeat (40) @(posedge clk_audio);
    repeat (4) begin
      drive_i2s_word_async(16'h0000, 1'b0, 1'b1);
      drive_i2s_word_async(16'h0000, 1'b1, 1'b0);
    end
    repeat (12) @(posedge clk_audio);
    @(posedge clk_sys);
    reset = 1'b1;
    repeat (20) @(posedge clk_audio); // ensure reset_audio is high across the whole frame
    stb_count  = 0;
    monitor_en = 1'b1;
    drive_i2s_word_async(16'h1357, 1'b0, 1'b1);
    drive_i2s_word_async(16'h2468, 1'b1, 1'b0);
    repeat (12) @(posedge clk_audio);
    monitor_en = 1'b0;
    check(stb_count == 0,
          $sformatf("warm reset during I2S frame produced %0d spurious pi_stb pulses (want 0)", stb_count));
    @(posedge clk_sys);
    reset = 1'b0;
    repeat (20) @(posedge clk_audio);
    // Warm up one dummy stereo frame so sys/mt32pi's bit counter realigns after reset.
    drive_i2s_word_async(16'h0000, 1'b0, 1'b1);
    drive_i2s_word_async(16'h0000, 1'b1, 1'b0);
    repeat (12) @(posedge clk_audio);
    drive_stereo_pair_phase(5.0, 16'h4321, 16'h8765, "post-reset recovery");

    // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_MT32PI_CDC_GUARD: FAIL (%0d)", fails);
    $display("TB_PC9821_MT32PI_CDC_GUARD: PASS");
    $finish;
  end

  initial begin
    #(50_000_000);
    $fatal(1, "TB_PC9821_MT32PI_CDC_GUARD: TIMEOUT");
  end
endmodule

`default_nettype wire
