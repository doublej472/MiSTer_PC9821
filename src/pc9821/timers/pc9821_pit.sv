// Intel 8254 programmable interval timer at 0x71-0x77, clocked at INPUT_CLOCK_HZ (default
// 2.4576 MHz). Under the Xe10's BIOS channel 0 reads status 30h and wraps at 65536:
// docs/probes/XE10Y-XE10-RUN3-KATA.TXT:37 `PIT_CH0_STATUS was=30` docs/probes/XE10T-XE10.TXT:20
// `PITEDGE edges=19 art=155647 vmax=65535 vmin=0`.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-low `rst_n`.
//    - Parameters: `SYS_CLOCK_HZ` (default 0, must be > 0), `INPUT_CLOCK_HZ` (default 2457600,
//      must be > 0 and `< SYS_CLOCK_HZ`); all three bounds are guarded at elaboration with safe
//      clamped localparams before `gcd()`.
//    - Reset state: all 3 channels reset with `count=0`, `reload=0`, `rw_mode=2'd3`, `mode=3'd0`,
//      `bcd=0`, `running=0`, `loaded=0`, `null_count=1`, `out0=out1=out2=1'b0`, `pit_phase=0`.
// 2. Handshake:
//    - Register port (`cs`, `addr[1:0]`, `wr`, `rd`, `din`, `dout`): 1-cycle synchronous `cs && wr`
//      or `cs && rd` strobes; simultaneous `cs && rd && wr` while `rst_n` is forbidden (sim-only
//      `$fatal`).
//    - Read side effects (`cs && rd && addr != 2'd3`): pops pending status latch (`read_stat_pend`)
//      first; otherwise toggles `read_hi` (in `rw_mode == 2'd3`) and releases `read_latched` /
//      `read_latch_2nd`.
//    - `dout`: combinational, returning `8'hFF` whenever `!cs`, `!rd`, or `addr == 2'd3`.
//    - `out0`, `out1`, `out2`: registered channel outputs (reset to `0`).
// 3. Latency & Mode Asymmetry:
//    - `dout`: 0-cycle combinational.
//    - Clock divider: exact-average fractional Bresenham accumulator (`INPUT_CLOCK_HZ / SYS_CLOCK_HZ`)
//      producing `pit_tick` with up to 1 `clk` cycle of instantaneous tick jitter.
//    - Same-cycle tick + write output conflict: tick transition applies immediately and a
//      conflicting write transition is deferred by 1 cycle (`out_pend`).
//    - PC-9821 channel asymmetry & Xe10 8254 edge cases:
//      - Channel 0 (`addr == 2'd0`): no GATE input edge — count writes in Mode 1 or Mode 5 are
//        ignored (do not load or start counting; `docs/probes/XAUTO2-XE10-IRQS.TXT`).
//      - Channels 1 and 2 (`addr == 2'd1`, `2'd2`): load immediately on count write in all modes;
//        Mode 5 falls back to the Mode 4 one-shot strobe branch (`default:`).
//      - Single-byte count writes (`rw_mode == 2'd1` LSB-only or `2'd2` MSB-only) zero the other
//        byte of the counter/reload register (`docs/probes/XE10Y-XE10-K3M.TXT`).
//      - A second counter latch command (or read-back count latch) issued before the prior latch is
//        completely read is ignored (`docs/probes/KIT13-XE10-PITX.TXT`); byte read phase (`read_hi`)
//        advances on word reads and resets only on a mode-word write (`docs/probes/PIT-fixed.TXT`).
//      - Mode 0 LSB write (`rw_mode == 2'd3`) stops counting and drives `OUT` low until MSB write
//        (`docs/probes/KIT13-XE10-PITX.TXT`).
//      - Mode 2 count write while running & loaded stages `reload` (`null_count=1`) until terminal
//        count (`docs/probes/XAUTO2-XE10-IRQS.TXT`); Mode 2 count of `1` cycles `1, 0, 1` with `OUT`
//        low at `0` (`docs/probes/KIT14-XE10-PITY.TXT`).
//      - Mode 3 count of `1` immediately drives `OUT` low and holds it low while counting 65536
//        (10000 BCD) down by 2 (`docs/probes/KIT14-XE10-PITY.TXT`).
//      - BCD counters hold 4 decimal digits and wrap `0x0000 -> 0x9999` (`docs/probes/KIT13-XE10-PITX.TXT`).
// 4. Packing & Valid Ranges:
//    - `addr[1:0]`: `0` = ch0, `1` = ch1, `2` = ch2, `3` = control/read-back (`0x77`, write-only;
//      reads `8'hFF` on Xe10).
//    - Control word (`addr == 2'd3`, `din[7:6] != 2'd3`): `{SC[7:6], RW[5:4], M[3:1], BCD[0]}`
//      (`M == 6 -> 2`, `M == 7 -> 3`).
//    - Read-Back (`addr == 2'd3`, `din[7:6] == 2'd3`): `{2'b11, ~cnt_latch, ~stat_latch, ch2, ch1,
//      ch0, 1'b0}`.
//    - Status byte (when status latched): `{OUT[7], NULL_COUNT[6], RW[5:4], M[3:1], BCD[0]}`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pit #(
    parameter SYS_CLOCK_HZ   = 0,
    parameter INPUT_CLOCK_HZ = 2457600
) (
    input wire clk,
    input wire rst_n,

    input  wire       cs,
    input  wire [1:0] addr,
    input  wire       wr,
    input  wire       rd,
    input  wire [7:0] din,
    output wire [7:0] dout,

    output wire out0,
    output wire out1,
    output wire out2
);

  reg [15:0] count[0:2];
  reg [15:0] reload[0:2];
  reg [1:0] rw_mode[0:2];
  reg [2:0] mode[0:2];
  // Status returns control bits 5:0 as written (NP2kai io/pit.c pit_setflag).
  reg mode_hi[0:2];
  reg bcd[0:2];
  // Modes 1/4/5 fire once per count write (NP2kai io/pit.c systimer).
  reg armed[0:2];
  reg running[0:2];
  reg lsb_written[0:2];
  // The first byte of a count waits here. In mode 2 a new count loads at the terminal count, NULL COUNT set until
  // then (8254 datasheet): docs/probes/XAUTO2-XE10-IRQS.TXT:27 `X IRQS PRL lsb=512,512,512,511,512
  // msb=513,1040,1040,1039,1041 st=B4F4B4`
  reg [7:0] lsb_hold[0:2];
  reg loaded[0:2];
  reg pend_load[0:2];
  reg cur_one[0:2];
  reg m3_odd[0:2];
  reg output_ff[0:2];
  // The raw count; a mode set drops the latch, so count_element takes the live mode.
  reg [15:0] read_latch[0:2];
  reg read_latch_odd[0:2];
  reg read_latched[0:2];
  // NP2kai PIT_FLAG_L, io/pit.c:331-335
  reg read_latch_2nd[0:2];
  // The byte phase moves on word reads and resets on a mode set only, on the Xe10 too (NP2kai io/pit.c:224-249,
  // :358).
  reg read_hi[0:2];
  reg read_stat_pend[0:2];
  // OUT and NULL COUNT. A mode set drops a latched status, so the control bits read live.
  reg [1:0] read_status[0:2];
  reg null_count[0:2];

  function automatic integer gcd(input integer a, input integer b);
    integer t;
    begin
      while (b != 0) begin
        t = b;
        b = a % b;
        a = t;
      end
      gcd = a;
    end
  endfunction

  localparam integer SAFE_IN_HZ  = (INPUT_CLOCK_HZ > 0) ? INPUT_CLOCK_HZ : 1;
  localparam integer SAFE_SYS_HZ = (SYS_CLOCK_HZ > 0)   ? SYS_CLOCK_HZ   : 2;
  localparam integer DIV_GCD     = gcd(SAFE_IN_HZ, SAFE_SYS_HZ);
  localparam integer INC_VAL     = SAFE_IN_HZ / DIV_GCD;
  localparam integer MOD_VAL     = SAFE_SYS_HZ / DIV_GCD;
  localparam integer PHASE_W     = (MOD_VAL > 1) ? $clog2(MOD_VAL + 1) : 2;
  generate
    if (INPUT_CLOCK_HZ <= 0) begin : g_bad_input_clk
      pc9821_pit_requires_input_clock_hz_gt_0 u_err ();
    end
    if (SYS_CLOCK_HZ <= 0) begin : g_bad_sysclk
      pc9821_pit_requires_sys_clock_hz_gt_0 u_err ();
    end
    if ((INPUT_CLOCK_HZ > 0) && (SYS_CLOCK_HZ > 0) && (INC_VAL >= MOD_VAL)) begin : g_input_too_fast
      pc9821_pit_input_clock_needs_to_be_below_clk_sys too_fast ();
    end
  endgenerate

  reg [PHASE_W-1:0] pit_phase;
  localparam [PHASE_W-1:0] PHASE_LAST = PHASE_W'(MOD_VAL - INC_VAL);
  localparam [PHASE_W-1:0] PHASE_STEP = PHASE_W'(INC_VAL);
  localparam [PHASE_W-1:0] PHASE_WRAP = PHASE_W'(INC_VAL - MOD_VAL);
  wire pit_tick = (pit_phase >= PHASE_LAST);
  wire [PHASE_W-1:0] pit_phase_n = pit_phase + (pit_tick ? PHASE_WRAP : PHASE_STEP);

  // A BCD counter holds four decimal digits and runs down from 9999 (8254 data sheet):
  // docs/probes/KIT13-XE10-PITX.TXT:34 `X PITX PBCD cnt=0989,0979,0971`
  function automatic [15:0] bcd_inc(input [15:0] v);
    integer i;
    reg carry;
    begin
      carry = 1'b1;
      for (i = 0; i < 4; i = i + 1) begin
        bcd_inc[i*4 +: 4] = !carry ? v[i*4 +: 4] : (v[i*4 +: 4] >= 4'd9) ? 4'd0 : v[i*4 +: 4] + 4'd1;
        carry = carry && (v[i*4 +: 4] >= 4'd9);
      end
    end
  endfunction

  function automatic [15:0] bcd_half(input [15:0] v);
    integer i;
    begin
      for (i = 0; i < 3; i = i + 1)
        bcd_half[i*4 +: 4] = {1'b0, v[i*4+1 +: 3]} + (v[(i+1)*4] ? 4'd5 : 4'd0);
      bcd_half[15:12] = {1'b0, v[15:13]};
    end
  endfunction

  function automatic [15:0] bcd_double(input [15:0] v);
    integer i;
    reg [15:0] adj;
    begin
      for (i = 0; i < 4; i = i + 1)
        adj[i*4 +: 4] = (v[i*4 +: 4] >= 4'd5) ? v[i*4 +: 4] + 4'd3 : v[i*4 +: 4];
      bcd_double = adj << 1;
    end
  endfunction

  // A mode-3 count of 1 counts as 65536 (MAME pit8253.cpp load_count, NP2kai setsystimerevent), as 10000 in BCD.
  function automatic [15:0] mode3_hlo(input [15:0] value, input is_bcd);
    begin
      if (is_bcd)
        mode3_hlo = (value[15:1] == 15'd0) ? 16'h5000 : bcd_half(value);
      else
        mode3_hlo = (value[15:1] == 15'd0) ? 16'h8000 : {1'b0, value[15:1]};
    end
  endfunction

  // QEMU hw/timer/i8254-pc98.c:100-103 `count - ((2 * d) % count)`.
  function automatic [15:0] count_element(
      input [15:0] cnt,
      input        odd,
      input [2:0]  md,
      input        is_bcd
  );
    reg [15:0] dbl;
    reg [15:0] dec;
    reg  [3:0] z;
    reg  [3:0] fix;
    integer i;
    begin
      if (md != 3'd3) begin
        count_element = cnt;
      end else begin
        dbl = is_bcd ? bcd_double(cnt) : {cnt[14:0], 1'b0};
        dec = dbl - {15'd0, odd};
        for (i = 0; i < 4; i = i + 1)
          z[i] = (dbl[i*4 +: 4] == 4'd0);
        fix = (is_bcd && odd) ? {&z[3:0], &z[2:0], &z[1:0], z[0]} : 4'd0;
        for (i = 0; i < 4; i = i + 1)
          count_element[i*4 +: 4] = {dec[i*4+3], dec[i*4+2] & ~fix[i],
                                     dec[i*4+1] & ~fix[i], dec[i*4]};
      end
    end
  endfunction

  // Set in mode 3 while the high phase of an odd count runs: its elements read one lower.
  wire [2:0] odd_high;
  genvar gc;
  generate for (gc = 0; gc < 3; gc = gc + 1) begin : g_odd_high
    assign odd_high[gc] = output_ff[gc] && m3_odd[gc];
  end endgenerate

  // A count of 1 holds a mode-3 OUT low as it counts 65536 down by 2, and runs mode 2 as 1, 0, 1 with OUT low at 0:
  // docs/probes/KIT14-XE10-PITY.TXT:28 `X PITY PM3C1_0 sc=F6 sl=F6 sm=36 cnt=FFEC,FFDA,FFCA`
  // docs/probes/KIT14-XE10-PITY.TXT:32 `X PITY PM2C1_0 n00=120 n01=2 n10=3 n11=131 nx=0`
  wire [2:0] count_one;
  wire [2:0] m2_term;
  generate for (gc = 0; gc < 3; gc = gc + 1) begin : g_count_one
    assign count_one[gc] = (reload[gc][15:1] == 15'd0) && reload[gc][0];
    assign m2_term[gc]   = cur_one[gc] ? (count[gc] == 16'd0) : (count[gc] == 16'd1);
  end endgenerate

  // One adder per channel: the count less one, or mode 3's precomputed half period (+1 for odd high phase), unified
  // across binary and BCD. The other modes wrap without a reload (8254 datasheet); mode 2 reloads at m2_term.
  function automatic [15:0] pit_tick_next(
      input [15:0] cnt,
      input [15:0] rld,
      input [2:0]  md,
      input        out_ff,
      input        is_bcd,
      input        odd_m3
  );
    reg        half;
    reg        inc;
    reg  [3:0] z;
    reg  [3:0] ge9;
    reg  [3:0] c_in;
    reg [15:0] adj_rld;
    reg [15:0] sum;
    reg  [3:0] fix_d;
    integer i;
    begin
      half = (md == 3'd3) && (cnt[15:1] == 15'd0);
      inc  = !out_ff && odd_m3;
      for (i = 0; i < 4; i = i + 1) begin
        z[i]   = (cnt[i*4 +: 4] == 4'd0);
        ge9[i] = (rld[i*4 +: 4] >= 4'd9);
      end
      c_in[0] = inc;
      c_in[1] = inc && ge9[0];
      c_in[2] = inc && ge9[0] && ge9[1];
      c_in[3] = inc && ge9[0] && ge9[1] && ge9[2];
      for (i = 0; i < 4; i = i + 1)
        adj_rld[i*4 +: 4] = rld[i*4 +: 4] | {4{is_bcd && c_in[i] && ge9[i]}};
      sum = (half ? adj_rld : cnt) + (half ? {15'd0, inc} : 16'hFFFF);
      fix_d = (!half && is_bcd) ? {&z[3:0], &z[2:0], &z[1:0], z[0]} : 4'd0;
      for (i = 0; i < 4; i = i + 1)
        pit_tick_next[i*4 +: 4] = {sum[i*4+3], sum[i*4+2] & ~fix_d[i],
                                   sum[i*4+1] & ~fix_d[i], sum[i*4]};
    end
  endfunction

  integer ch;
  integer ri;
  /* verilator lint_off BLKSEQ */
  reg write_load;
  reg [15:0] write_val;
  reg [15:0] write_h_lo;
  reg [15:0] write_h_hi;
  reg        write_odd;
  reg t_out_ev  [0:2];
  reg t_out_val [0:2];
  reg w_out_ev  [0:2];
  reg w_out_val [0:2];
  reg arm_load  [0:2];
  reg arm_clear [0:2];
  reg        t_cnt_ev   [0:2];
  reg [15:0] t_cnt_val  [0:2];
  reg        t_one_ev   [0:2];
  reg        t_one_val  [0:2];
  reg        t_pend_clr [0:2];
  reg        w_cnt_ev   [0:2];
  reg [15:0] w_cnt_val  [0:2];
  reg        w_one_ev   [0:2];
  reg        w_one_val  [0:2];
  reg        w_pend_ev  [0:2];
  reg        w_pend_val [0:2];
  reg        w_null_ev  [0:2];
  reg        w_null_val [0:2];
  reg out_pend     [0:2];
  reg out_pend_val [0:2];
  always @(posedge clk) begin
    write_load = 1'b0;
    write_val  = 16'd0;
    write_h_lo = 16'd0;
    write_h_hi = 16'd0;
    write_odd  = 1'b0;
    for (ch = 0; ch < 3; ch = ch + 1) begin
      t_out_ev[ch]   = 1'b0;
      t_out_val[ch]  = 1'b0;
      w_out_ev[ch]   = 1'b0;
      w_out_val[ch]  = 1'b0;
      arm_load[ch]   = 1'b0;
      arm_clear[ch]  = 1'b0;
      t_cnt_ev[ch]   = 1'b0;
      t_cnt_val[ch]  = 16'd0;
      t_one_ev[ch]   = 1'b0;
      t_one_val[ch]  = 1'b0;
      t_pend_clr[ch] = 1'b0;
      w_cnt_ev[ch]   = 1'b0;
      w_cnt_val[ch]  = 16'd0;
      w_one_ev[ch]   = 1'b0;
      w_one_val[ch]  = 1'b0;
      w_pend_ev[ch]  = 1'b0;
      w_pend_val[ch] = 1'b0;
      w_null_ev[ch]  = 1'b0;
      w_null_val[ch] = 1'b0;
    end
    if (!rst_n) begin
      for (ch = 0; ch < 3; ch = ch + 1) begin
        count[ch]        <= 16'h0;
        reload[ch]       <= 16'h0;
        rw_mode[ch]      <= 2'd3;
        mode[ch]         <= 3'd0;
        mode_hi[ch]      <= 1'b0;
        bcd[ch]          <= 1'b0;
        armed[ch]        <= 1'b0;
        running[ch]      <= 1'b0;
        lsb_written[ch]  <= 1'b0;
        lsb_hold[ch]     <= 8'h00;
        loaded[ch]       <= 1'b0;
        pend_load[ch]    <= 1'b0;
        cur_one[ch]      <= 1'b0;
        m3_odd[ch]       <= 1'b0;
        output_ff[ch]    <= 1'b0;
        read_latched[ch] <= 1'b0;
        read_latch[ch]   <= 16'h0;
        read_latch_odd[ch] <= 1'b0;
        read_hi[ch]      <= 1'b0;
        read_latch_2nd[ch] <= 1'b0;
        read_stat_pend[ch] <= 1'b0;
        read_status[ch]  <= 2'b00;
        null_count[ch]   <= 1'b1;
        out_pend[ch]     <= 1'b0;
        out_pend_val[ch] <= 1'b0;
      end
      pit_phase <= {PHASE_W{1'b0}};
    end else begin
      pit_phase <= pit_phase_n;

      if (pit_tick) begin
        for (ch = 0; ch < 3; ch = ch + 1) begin
          if (running[ch]) begin
            if ((mode[ch] == 3'd2) && m2_term[ch]) begin
              t_cnt_ev[ch]  = 1'b1;
              t_cnt_val[ch] = reload[ch];
              t_one_ev[ch]  = 1'b1;
              t_one_val[ch] = count_one[ch];
              if (pend_load[ch]) t_pend_clr[ch] = 1'b1;
            end else begin
              t_cnt_ev[ch]  = 1'b1;
              t_cnt_val[ch] = pit_tick_next(count[ch], reload[ch], mode[ch], output_ff[ch], bcd[ch], m3_odd[ch]);
            end
            case (mode[ch])
              // Counts on through the terminal count (QEMU hw/timer/i8254-pc98.c:97, NP2kai).
              3'd0, 3'd1: begin
                if ((count[ch] == 16'd1) && (output_ff[ch] != 1'b1)) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = 1'b1;
                end
              end
              3'd2: begin
                if (((count[ch] == 16'd1) ? 1'b0 : 1'b1) != output_ff[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = (count[ch] != 16'd1);
                end
              end
              3'd3: begin
                if ((count[ch] <= 16'd1) && !cur_one[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = ~output_ff[ch];
                end
              end
              // Mode 4: OUT is low for one clock, once per count (8254).
              default: begin
                if ((count[ch] == 16'd1) && armed[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = 1'b0;
                  arm_clear[ch] = 1'b1;
                end else if (!output_ff[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = 1'b1;
                end
              end
            endcase
          end
        end
      end

      if (cs && rd && addr != 2'd3) begin
        // The status byte comes before the count (8254).
        if (read_stat_pend[addr]) begin
          read_stat_pend[addr] <= 1'b0;
        end else case (rw_mode[addr])
          2'd1, 2'd2: begin
            read_latched[addr]   <= 1'b0;
            read_latch_2nd[addr] <= 1'b0;
          end
          default: begin
            // NP2kai io/pit.c:331-358
            read_hi[addr] <= ~read_hi[addr];
            if (read_latched[addr]) begin
              read_latched[addr]   <= 1'b0;
              read_latch_2nd[addr] <= 1'b1;
            end else begin
              read_latch_2nd[addr] <= 1'b0;
            end
          end
        endcase
      end

      if (cs && wr) begin
        if (addr == 2'd3) begin
          // Read-back: NP2kai io/pit.c:480-487, QEMU hw/timer/i8254.c:143-159.
          if (din[7:6] == 2'd3) begin
            for (ri = 0; ri < 3; ri = ri + 1) begin
              if (din[ri+1]) begin
                if (!din[5] && !(read_latched[ri] || read_latch_2nd[ri])) begin
                  // NP2kai latchcmd(), io/pit.c:233-236
                  read_latched[ri]   <= 1'b1;
                  read_latch[ri]     <= count[ri];
                  read_latch_odd[ri] <= odd_high[ri];
                  read_latch_2nd[ri] <= 1'b0;
                end
                if (!din[4] && !read_stat_pend[ri]) begin
                  // Bit 7 OUT (QEMU hw/timer/i8254.c:150-155), bit 6 NULL COUNT (NP2kai io/pit.c:247,307).
                  read_stat_pend[ri] <= 1'b1;
                  read_status[ri]    <= {output_ff[ri], null_count[ri]};
                end
              end
            end
          end else begin
            ch = {30'd0, din[7:6]};
            if (din[5:4] == 2'd0) begin
              // A latch before the last one is read is ignored (8254 data sheet): docs/probes/KIT13-XE10-PITX.TXT:42
              // `X PITX PLAT v1=D00C v2=0C53`
              if (!(read_latched[ch] || read_latch_2nd[ch])) begin
                // NP2kai latchcmd(), io/pit.c:224-239
                read_latched[ch]   <= 1'b1;
                read_latch[ch]     <= count[ch];
                read_latch_odd[ch] <= odd_high[ch];
                read_latch_2nd[ch] <= 1'b0;
              end
            end else begin
              rw_mode[ch] <= din[5:4];
              mode[ch] <= (din[3:1] >= 3'd6) ? (din[3:1] - 3'd4) : din[3:1];
              mode_hi[ch] <= din[3] && din[2];
              arm_clear[ch] = 1'b1;
              bcd[ch] <= din[0];
              lsb_written[ch] <= 1'b0;
              loaded[ch]      <= 1'b0;
              w_pend_ev[ch]   = 1'b1; w_pend_val[ch] = 1'b0;
              // NP2kai pit_setflag, io/pit.c:246-249; QEMU keeps count_latched.
              read_hi[ch] <= 1'b0;
              read_latched[ch]   <= 1'b0;
              read_latch_2nd[ch] <= 1'b0;
              read_stat_pend[ch] <= 1'b0;
              w_null_ev[ch] = 1'b1; w_null_val[ch] = 1'b1;
              w_out_ev[ch]  = 1'b1;
              // A mode set must not stop the channel: ITF self-test BANK4@0x373, NP2kai pit.c:244-254. OUT goes high
              // except in mode 0 (8254).
              w_out_val[ch] = (din[3:1] != 3'd0);
            end
          end
        end else begin
          ch = {30'd0, addr[1:0]};
          case (rw_mode[ch])
            // A one-byte count zeroes the other byte (QEMU hw/timer/i8254.c `pit_load_count(s, val << 8)`, NP2kai):
            // docs/probes/XE10Y-XE10-K3M.TXT:33 `case=L1234_56 st0=10 irr0=0 out_art=10`
            // docs/probes/XE10Y-XE10-K3M.TXT:36 `case=M12F0_01 st0=20 irr0=0 out_art=33`
            2'd1: begin
              write_load  = 1'b1;
              write_val   = {8'h00, din};
            end
            2'd2: begin
              write_load  = 1'b1;
              write_val   = {din, 8'h00};
            end
            2'd3: begin
              if (!lsb_written[ch]) begin
                lsb_hold[ch]    <= din;
                lsb_written[ch] <= 1'b1;
                // Mode 0: "Writing the first byte disables counting. OUT is set low immediately" (8254 data sheet):
                // docs/probes/KIT13-XE10-PITX.TXT:40 `X PITX PRL0 c1=0CC8 c2=0CC8 st=30`
                if (mode[ch] == 3'd0) begin
                  running[ch]   <= 1'b0;
                  w_out_ev[ch]  = 1'b1;
                  w_out_val[ch] = 1'b0;
                end
              end else begin
                lsb_written[ch]  <= 1'b0;
                write_load        = 1'b1;
                write_val         = {din, lsb_hold[ch]};
              end
            end
            default: ;
          endcase

          // Channel 0 in modes 1/5 never takes a count, having no GATE edge (8254 datasheet):
          // docs/probes/XAUTO2-XE10-IRQS.TXT:31 `X IRQS PMODE m=1 c=6B54,6846,6207,589E st=F2F2F2F2`
          // docs/probes/XAUTO2-XE10-IRQS.TXT:35 `X IRQS PMODE m=5 c=6B3D,682C,61EE,5889 st=FAFAFAFA` Channels 1/2
          // have no capture and load at the write, as NP2kai.
          if (write_load && (ch == 0) && ((mode[ch] == 3'd1) || (mode[ch] == 3'd5)))
            write_load = 1'b0;

          if (write_load && (mode[ch] == 3'd2) && running[ch] && loaded[ch]) begin
            reload[ch]    <= write_val;
            w_pend_ev[ch] = 1'b1; w_pend_val[ch] = 1'b1;
            w_null_ev[ch] = 1'b1; w_null_val[ch] = 1'b1;
          end else if (write_load) begin
            write_h_lo = mode3_hlo(write_val, bcd[ch]);
            write_odd  = write_val[0] && (write_val[15:1] != 15'd0);
            write_h_hi = write_odd ? (bcd[ch] ? bcd_inc(write_h_lo) : (write_h_lo + 16'd1)) : write_h_lo;
            reload[ch]    <= (mode[ch] == 3'd3) ? write_h_lo : write_val;
            w_one_ev[ch]  = 1'b1; w_one_val[ch]  = (write_val == 16'd1);
            m3_odd[ch]    <= write_odd;
            loaded[ch]    <= 1'b1;
            w_pend_ev[ch] = 1'b1; w_pend_val[ch] = 1'b0;
            running[ch]   <= 1'b1;
            arm_load[ch]  = 1'b1;
            // NP2kai pit_setcount, io/pit.c:285-307
            w_null_ev[ch] = 1'b1; w_null_val[ch] = 1'b0;
            w_cnt_ev[ch]  = 1'b1; w_cnt_val[ch]  = (mode[ch] == 3'd3) ? write_h_hi : write_val;
            // A mode-2/3 count write leaves OUT alone (NP2kai pit_o71), but a mode-3 count of 1 takes it low:
            // docs/probes/KIT14-XE10-PITY.TXT:30 `X PITY PM3L1_0 sc=D6 sl=16 sm=EE`
            if ((mode[ch] == 3'd0) || (mode[ch] == 3'd1) || ((mode[ch] == 3'd3) && (write_val == 16'd1))) begin
              w_out_ev[ch] = 1'b1; w_out_val[ch] = 1'b0;
            end
          end
        end
      end

      for (ch = 0; ch < 3; ch = ch + 1) begin
        count[ch]      <= w_cnt_ev[ch]  ? w_cnt_val[ch]  : t_cnt_ev[ch]   ? t_cnt_val[ch] : count[ch];
        cur_one[ch]    <= w_one_ev[ch]  ? w_one_val[ch]  : t_one_ev[ch]   ? t_one_val[ch] : cur_one[ch];
        pend_load[ch]  <= w_pend_ev[ch] ? w_pend_val[ch] : t_pend_clr[ch] ? 1'b0          : pend_load[ch];
        null_count[ch] <= w_null_ev[ch] ? w_null_val[ch] : t_pend_clr[ch] ? 1'b0          : null_count[ch];
        armed[ch]      <= arm_load[ch] || (armed[ch] && !arm_clear[ch]);
        if (t_out_ev[ch]) begin
          output_ff[ch] <= t_out_val[ch];
          if (w_out_ev[ch]) begin
            out_pend[ch]     <= (w_out_val[ch] != t_out_val[ch]);
            out_pend_val[ch] <= w_out_val[ch];
          end else begin
            out_pend[ch]     <= out_pend[ch] && (out_pend_val[ch] != t_out_val[ch]);
          end
        end else if (w_out_ev[ch]) begin
          output_ff[ch] <= w_out_val[ch];
          out_pend[ch]  <= 1'b0;
        end else if (out_pend[ch]) begin
          output_ff[ch] <= out_pend_val[ch];
          out_pend[ch]  <= 1'b0;
        end
      end
    end
  end
  /* verilator lint_on BLKSEQ */

  reg [7:0] dout_reg;
  wire [1:0]  raddr     = (addr == 2'd3) ? 2'd0 : addr;
  wire        read_held = read_latched[raddr] || read_latch_2nd[raddr];
  wire [15:0] read_w = count_element(read_held ? read_latch[raddr] : count[raddr],
                                     read_held ? read_latch_odd[raddr] : odd_high[raddr], mode[raddr], bcd[raddr]);
  always @(*) begin
    if (cs && rd) begin
      if (addr == 2'd3) begin
        // Write-only: the Xe10 reads 0xFF.
        dout_reg = 8'hFF;
      end else if (read_stat_pend[addr]) begin
        dout_reg = {read_status[addr], rw_mode[addr], mode[addr][2] | mode_hi[addr], mode[addr][1:0], bcd[addr]};
      end else begin
        case (rw_mode[addr])
          2'd1:    dout_reg = read_w[7:0];
          2'd2:    dout_reg = read_w[15:8];
          default: dout_reg = read_hi[addr] ? read_w[15:8] : read_w[7:0];
        endcase
      end
    end else begin
      dout_reg = 8'hFF;
    end
  end
  assign dout = dout_reg;

  assign out0 = output_ff[0];
  assign out1 = output_ff[1];
  assign out2 = output_ff[2];

  // synthesis translate_off
  always @(posedge clk)
    if (rst_n && cs && rd && wr)
      $fatal(1, "pc9821_pit: rd and wr together on port %0d", addr);
  // synthesis translate_on

endmodule

`default_nettype wire
