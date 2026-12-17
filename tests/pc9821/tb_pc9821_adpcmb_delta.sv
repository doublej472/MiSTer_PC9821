`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The ADPCM-B decoder adds each nibble's whole delta, (2 * code + 1) * step / 8 up to 15 * 24576 / 8 = 46080, before the single 16-bit clamp of the sum (ymfm ymfm_adpcm.cpp:470-476 adpcm_b_channel::clock, NP2kai sound/adpcmg.c:216-226): after the step has walked to its 24576 clamp with the sample railed at +32767, code F gives -13313 and code 7 from there +32767, and every sample of a 4096-nibble pseudo-random stream (with long same-sign runs that rail the sample and peg the step) equals that law's, the step clamped to 127..24576 after each nibble by 57, 57, 57, 57, 77, 102, 128, 153 / 64 (ymfm_adpcm.cpp:478-480). FAIL-FIRST: before the LOCAL FIX (PC-98 core, ADPCM-B delta) in jt10_adpcmb a delta past 32767 was cut to 32767, so code F from the rail gave 0.
//
// EXPECTED VALUES are computed in-bench from the references' decode, not from this RTL: ymfm
// ymfm_adpcm.cpp:470-476 `int32_t delta = (2 * bitfield(data, 0, 3) + 1) * m_adpcm_step / 8;
// if (bitfield(data, 3)) delta = -delta; m_accumulator = clamp(m_accumulator + delta, -32768,
// 32767);` and :478-480 `s_step_scale[8] = { 57, 57, 57, 57, 77, 102, 128, 153 };
// m_adpcm_step = clamp((m_adpcm_step * s_step_scale[...]) / 64, STEP_MIN, STEP_MAX);`; NP2kai
// adpcmg.c:216-226 takes the delta from the step before the nibble's update and clamps only the
// sum. The decoder starts at sample 0, step 127 (ymfm adpcm_b_channel::reset / key-on). The
// bench drives jt10_adpcmb alone, one nibble per advance, and reads its sample after each.

module tb_pc9821_adpcmb_delta;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        rst_n = 0;
  reg  [3:0] data = 4'd0;
  reg        adv = 0;
  wire       dsign;
  wire [15:0] dx;
  wire signed [15:0] pcm;

  // ==== DUT ====
  jt10_adpcmb dut (
    .rst_n(rst_n), .clk(clk), .cen(1'b1),
    .data(data), .chon(1'b1), .adv(adv), .clr(1'b0),
    .dsign(dsign), .dx(dx), .pcm(pcm)
  );

  integer errors = 0, bad = 0, railed = 0, cut_rows = 0;
  integer m_acc, m_step, m_delta;
  integer i;
  reg [15:0] lfsr = 16'hACE1;

  // ==== CHECKS ====
  task automatic ref_nibble(input [3:0] nib);
    integer s;
    begin
      m_delta = ((2 * nib[2:0] + 1) * m_step) / 8;
      if (nib[3]) m_delta = -m_delta;
      m_acc = m_acc + m_delta;
      if (m_acc > 32767) m_acc = 32767;
      if (m_acc < -32768) m_acc = -32768;
      case (nib[2:0])
        3'd4: s = 77; 3'd5: s = 102; 3'd6: s = 128; 3'd7: s = 153;
        default: s = 57;
      endcase
      m_step = (m_step * s) / 64;
      if (m_step < 127) m_step = 127;
      if (m_step > 24576) m_step = 24576;
    end
  endtask

  // One nibble into the decoder and the reference; compare the sample.
  task automatic nibble(input [3:0] nib, input [8*32-1:0] what);
    integer prev_acc;
    begin
      prev_acc = m_acc;
      ref_nibble(nib);
      @(negedge clk); data = nib; adv = 1;
      @(negedge clk); adv = 0;
      repeat (8) @(negedge clk);
      if (m_delta > 32767 || m_delta < -32767) cut_rows = cut_rows + 1;
      if (prev_acc == 32767 || prev_acc == -32768) railed = railed + 1;
      if (pcm !== m_acc[15:0]) begin
        if (bad < 6)
          $display("FAIL: %0s: code %x from %0d: sample %0d, the references' %0d (delta %0d)",
                   what, nib, prev_acc, pcm, m_acc, m_delta);
        bad = bad + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;
    repeat (4) @(negedge clk);
    m_acc = 0; m_step = 127;

    // Walk the step to its clamp with code 7, railing the sample at +32767.
    for (i = 0; i < 16; i = i + 1) nibble(4'h7, "walk up");
    $display("after the walk: sample %0d step %0d (references %0d / %0d)", pcm, dut.step1, m_acc, m_step);
    nibble(4'hF, "code F from the rail");
    $display("code F from +32767 at step 24576: sample %0d (the references' -13313)", pcm);
    if (pcm !== -16'sd13313) begin
      $display("FAIL: code F from the +32767 rail at step 24576 gives %0d, the references' -13313", pcm);
      errors = errors + 1;
    end
    nibble(4'h7, "code 7 back");

    // A pseudo-random stream with same-sign runs.
    for (i = 0; i < 4096; i = i + 1) begin
      lfsr = {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
      if (i[9:8] == 2'd1)      nibble({1'b0, 1'b1, lfsr[1:0]}, "positive run");
      else if (i[9:8] == 2'd2) nibble({1'b1, 1'b1, lfsr[1:0]}, "negative run");
      else                     nibble(lfsr[3:0], "random");
    end
    $display("%0d nibbles checked, %0d with a delta past 32767, %0d from a rail, %0d off the references",
             4096 + 18, cut_rows, railed, bad);
    if (cut_rows < 50 || railed < 50) begin
      $display("FAIL: the stream did not reach the large deltas or the rails often enough (stimulus)");
      errors = errors + 1;
    end
    if (bad != 0) errors = errors + 1;

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ADPCMB_DELTA: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ADPCMB_DELTA: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_ADPCMB_DELTA: TIMEOUT");
  end
endmodule
