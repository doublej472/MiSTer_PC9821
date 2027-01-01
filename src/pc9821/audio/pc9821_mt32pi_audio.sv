// Audio-clock-domain leaf for the MT32-Pi link: 2-FF async I2S pin synchronization, cable-cross
// detection, right-word I2S strobe extraction, and OSD toast code encoding (`clk_audio` domain).
//
// Note on frozen framework RTL: `sys/mt32pi.sv` is frozen per AGENTS.md, so its internal cable-cross
// and I2S WS-edge detection cannot be modified to export a strobe without an upstream `sys/` change.
// Isolating the synchronized mirror here keeps the duplication confined to one audited leaf.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock `clk_audio` (24.576 MHz nominal); no parameters.
//    - Synchronous active-high `reset_audio` suppresses `pi_stb` while asserted and for 2 `clk_audio`
//      cycles after deassertion (`rst_pipe`) so a warm reset clearing `sys/mt32pi.sv`'s `mt32_i2s_l/r`
//      (`sys/mt32pi.sv:136-140`) never emits a spurious zero-sample strobe as the 2-FF pin sync drains.
//    - Cable-rate (`rate_*`, `crossed`) and pin-debounce (`bclk_*`, `ws_*`) state remain intentionally
//      resetless and persist across `reset_audio`; all internal state registers carry explicit
//      power-up initializers (`0`, so `crossed` powers up `1` on equal zero rate counts). Zero
//      output-port initializers.
// 2. Handshake:
//    - Async I2S pins (`pin_bclk_straight`, `pin_ws_straight`, `pin_bclk_crossed`, `pin_ws_crossed`):
//      raw asynchronous pins synchronized uniformly into `clk_audio` via a 4-bit 2-FF `synchronizer`
//      before rate-detection, muxing, and debouncing.
//    - `pi_stb`: 1-cycle `clk_audio` pulse per stereo frame when WS transitions 1 -> 0 on a debounced
//      rising BCLK edge (matching `sys/mt32pi.sv:88,91,110-134`), suppressed while `reset_audio` or
//      its 2-cycle drain window is active.
//    - `pi_mode[7:0]`, `pi_rom[7:0]`, `pi_sf[2:0]`: held `clk_audio` levels from `sys/mt32pi.sv`.
//    - `pi_newmode`, `lcd_update`: toggle-coded `clk_audio` inputs owned by `sys/mt32pi.sv` (packed
//      onto `ev_audio` without being consumed here).
// 3. Latency & Mode Asymmetry:
//    - `pi_stb` fires exactly 2 `clk_audio` cycles after `sys/mt32pi.sv:133` commits `mt32_i2s_r`
//      (2-FF `i2s_pin_sync` + 2-stage debounce + 1-cycle `stb` register vs raw-pin debounce in
//      `sys/mt32pi.sv:110-134`), ensuring `pi_l`/`pi_r` are settled even under +/-1-cycle async skew.
//    - `ev_audio[5:0]` is 0-cycle combinational from `pi_mode`/`pi_rom`/`pi_sf`/`pi_newmode`/`lcd_update`.
// 4. Packing / Valid Ranges & Invariants:
//    - `pi_mode`: `8'hA0` (reset), `8'hA1` (Munt), `8'hA2` (FluidSynth), any other value -> `TOAST_MT32_UNKNOWN`.
//    - `pi_rom`: `8'd0` (v1), `8'd1` (v2), `8'd2` (CM-32L), any other value -> `TOAST_MT32_UNKNOWN`.
//    - `pi_sf[2:0]`: `3'd0..3'd7` (SoundFont index 0..7; upper 5 bits of `mt32_sf` ignored).
//    - `ev_audio[5:0]` = `{lcd_update, pi_newmode, info_audio[3:0]}`.
//    - `info_audio[3:0]` is always within `TOAST_MT32_MIN..TOAST_MT32_MAX` (`4'd1..4'd12`),
//      asserted X-safely in simulation.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_mt32pi_audio (
    input  wire       clk_audio,
    input  wire       reset_audio,
    input  wire       pin_bclk_straight,
    input  wire       pin_ws_straight,
    input  wire       pin_bclk_crossed,
    input  wire       pin_ws_crossed,
    input  wire [7:0] pi_mode,
    input  wire [7:0] pi_rom,
    input  wire [2:0] pi_sf,
    input  wire       pi_newmode,
    input  wire       lcd_update,
    output wire       pi_stb,
    output wire [5:0] ev_audio
);

  import pc9821_osd_pkg::*;

  // Synchronize all 4 raw async I2S pins (BCLK/WS straight & crossed) uniformly into clk_audio.
  wire [3:0] i2s_pin_sync_q;
  synchronizer #(.DATA_WIDTH(4)) i2s_pin_sync (
      .clk(clk_audio),
      .in ({pin_bclk_straight, pin_ws_straight, pin_bclk_crossed, pin_ws_crossed}),
      .out(i2s_pin_sync_q)
  );

  // Mirror of sys/mt32pi.sv:88 `crossed <= (clk_rate[0].cnt <= clk_rate[1].cnt)` and
  // :91/:110-134 right-word commit edge, driven strictly from the 2-FF synchronized pins.
  /* verilator lint_off PROCASSINIT */   // internal power-up values (tools/check/check_powerup_init.py)
  reg  [1:0] rate_sr  = 2'd0;
  reg  [1:0] rate_clk = 2'd0;
  reg  [1:0] rate_old = 2'd0;
  reg  [4:0] rate_tmp [0:1];
  reg  [4:0] rate_cnt [0:1];
  reg        crossed  = 1'b0;
  reg        bclk_sr  = 1'b0;
  reg        bclk     = 1'b0;
  reg        bclk_old = 1'b0;
  reg        ws_sr    = 1'b0;
  reg        ws       = 1'b0;
  reg        ws_old   = 1'b0;
  reg        ws_next  = 1'b0;
  reg        stb      = 1'b0;
  reg  [1:0] rst_pipe = 2'd0;
  /* verilator lint_on PROCASSINIT */

  initial begin
    rate_tmp[0] = 5'd0;
    rate_tmp[1] = 5'd0;
    rate_cnt[0] = 5'd0;
    rate_cnt[1] = 5'd0;
  end

  wire [1:0] rate_sync = {i2s_pin_sync_q[3], i2s_pin_sync_q[1]};
  integer ri;
  always @(posedge clk_audio) begin
    for (ri = 0; ri < 2; ri = ri + 1) begin
      rate_sr[ri]  <= rate_sync[ri];
      if (rate_sr[ri] == rate_sync[ri]) rate_clk[ri] <= rate_sr[ri];
      rate_old[ri] <= rate_clk[ri];
      if (!rate_old[ri] && rate_clk[ri]) begin
        rate_cnt[ri] <= rate_tmp[ri];
        rate_tmp[ri] <= 5'd0;
      end else begin
        if (rate_tmp[ri] != 5'd31) rate_tmp[ri] <= rate_tmp[ri] + 5'd1;
        else rate_cnt[ri] <= 5'd31;
      end
    end
    crossed <= (rate_cnt[0] <= rate_cnt[1]);
  end

  wire ws_sync   = crossed ? i2s_pin_sync_q[0] : i2s_pin_sync_q[2];
  wire bclk_sync = crossed ? i2s_pin_sync_q[1] : i2s_pin_sync_q[3];
  wire bclk_rise = bclk && !bclk_old;
  // Suppress strobes during reset_audio and for 2 clk_audio cycles after release so edges
  // emerging from the 2-FF pin sync after sys/mt32pi.sv:136-140 zeroed mt32_i2s_l/r do not fire.
  wire rst_mask  = reset_audio | (|rst_pipe);

  always @(posedge clk_audio) begin
    rst_pipe <= {rst_pipe[0], reset_audio};
    bclk_sr  <= bclk_sync;
    if (bclk_sr == bclk_sync) bclk <= bclk_sr;
    bclk_old <= bclk;
    ws_sr    <= ws_sync;
    if (ws_sr == ws_sync) ws <= ws_sr;
    if (bclk_rise) ws_old <= ws;
    ws_next  <= !rst_mask && !ws_next && bclk_rise && (ws_old != ws);
    stb      <= !rst_mask && ws_next && !ws;
  end

  assign pi_stb = stb && !rst_mask;

  // Mode/ROM/SoundFont report -> CONF_STR_INFO 1-based toast index (1..12).
  wire [3:0] info_audio = (pi_mode == 8'hA2)                   ? TOAST_MT32_SF0 + {1'b0, pi_sf} :
                          (pi_mode == 8'hA1 && pi_rom == 8'd0) ? TOAST_MT32_V1 :
                          (pi_mode == 8'hA1 && pi_rom == 8'd1) ? TOAST_MT32_V2 :
                          (pi_mode == 8'hA1 && pi_rom == 8'd2) ? TOAST_MT32_CM32L :
                                                                 TOAST_MT32_UNKNOWN;

  assign ev_audio = {lcd_update, pi_newmode, info_audio};

  // synthesis translate_off
  always @(posedge clk_audio) begin
    if (!$isunknown(info_audio) && (info_audio < TOAST_MT32_MIN || info_audio > TOAST_MT32_MAX))
      $fatal(1, "pc9821_mt32pi_audio: info code %0d outside %0d..%0d",
             info_audio, TOAST_MT32_MIN, TOAST_MT32_MAX);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
