// 8254 PIT: ports 0x71/0x73/0x75 channels 0-2, 0x77 control; input clock 2.4576 MHz.
// Channel 0 under the Xe10's BIOS reads status 30h and wraps through 65536, 19 wraps in 0.5 s:
//   docs/probes/XE10Y-XE10-RUN3-KATA.TXT:37 `PIT_CH0_STATUS was=30`
//   docs/probes/XE10T-XE10.TXT:20 `PITEDGE edges=19 art=155647 vmax=65535 vmin=0`

`default_nettype none

module pc9821_pit #(
    parameter SYS_CLOCK_HZ   = 25000000,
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
  // Status returns the control word bits 5:0 verbatim: NP2kai io/pit.c pit_setflag.
  reg mode_hi[0:2];
  reg bcd[0:2];
  // Modes 1/4/5 fire once per count write: NP2kai io/pit.c systimer re-arms only modes 2/3.
  reg armed[0:2];
  reg running[0:2];
  reg lsb_written[0:2];
  // A two-byte count's first byte is held apart from the reload, and a mode-2 count written after
  // the channel loaded waits for the terminal count with NULL COUNT set:
  //   docs/probes/XAUTO2-XE10-IRQS.TXT:27 `X IRQS PRL lsb=512,512,512,511,512 msb=513,1040,1040,1039,1041 st=B4F4B4`
  // 8254 datasheet mode 2: a new count written during counting is loaded at the end of the current period.
  reg [7:0] lsb_hold[0:2];
  reg loaded[0:2];
  reg pend_load[0:2];
  reg [15:0] pend_val[0:2];
  reg output_ff[0:2];
  reg [15:0] read_latch[0:2];
  reg read_latched[0:2];
  // NP2kai PIT_FLAG_L, io/pit.c:331-335.
  reg read_latch_2nd[0:2];
  // Byte phase moves only on word reads, resets only on a mode-set: NP2kai PIT_FLAG_R,
  // io/pit.c:358, :248-249, untouched by latch :224-239; the Xe10 latch does not restore it either.
  reg read_hi[0:2];
  reg read_stat_pend[0:2];
  reg [7:0] read_status[0:2];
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

  localparam integer DIV_GCD = gcd(INPUT_CLOCK_HZ, SYS_CLOCK_HZ);
  localparam integer INC_VAL = INPUT_CLOCK_HZ / DIV_GCD;
  localparam integer MOD_VAL = SYS_CLOCK_HZ / DIV_GCD;
  localparam integer PHASE_W = $clog2(MOD_VAL + 1);
  generate if (INC_VAL >= MOD_VAL) begin : g_input_too_fast
    pc9821_pit_input_clock_needs_to_be_below_clk_sys too_fast ();
  end endgenerate

  reg [PHASE_W-1:0] pit_phase;
  wire [PHASE_W:0] pit_sum = {1'b0, pit_phase} + INC_VAL[PHASE_W-1:0];
  wire [PHASE_W:0] pit_diff = pit_sum - MOD_VAL[PHASE_W:0];
  wire pit_tick = !pit_diff[PHASE_W];
  wire [PHASE_W-1:0] pit_phase_n = pit_tick ? pit_diff[PHASE_W-1:0] : pit_sum[PHASE_W-1:0];

  // A mode-3 count of 1 acts as 65536: MAME pit8253.cpp load_count ("determined experimentally"),
  // NP2kai io/pit.c setsystimerevent.
  function automatic [15:0] mode3_half(input [15:0] value, input high_phase);
    reg [16:0] full_count;
    begin
      full_count = (value[15:1] == 15'd0) ? 17'h10000 : {1'b0, value};
      mode3_half = full_count[16:1] + (high_phase ? {15'd0, full_count[0]} : 16'd0);
    end
  endfunction

  // Mode-3 read-back: QEMU hw/timer/i8254-pc98.c:100-103 `count - ((2 * d) % count)`.
  function automatic [15:0] count_element(
      input [15:0] cnt,
      input        rld_odd,
      input [2:0]  md,
      input        high_phase
  );
    begin
      count_element = (md == 3'd3)
          ? ({cnt[14:0], 1'b0} - {15'd0, high_phase && rld_odd})
          : cnt;
    end
  endfunction

  wire [15:0] elem0 = count_element(count[0], reload[0][0] && (reload[0][15:1] != 15'd0), mode[0], output_ff[0]);
  wire [15:0] elem1 = count_element(count[1], reload[1][0] && (reload[1][15:1] != 15'd0), mode[1], output_ff[1]);
  wire [15:0] elem2 = count_element(count[2], reload[2][0] && (reload[2][15:1] != 15'd0), mode[2], output_ff[2]);
  wire [15:0] elem_ri [0:2];
  assign elem_ri[0] = elem0;
  assign elem_ri[1] = elem1;
  assign elem_ri[2] = elem2;

  function automatic [15:0] pit_tick_next(
      input [15:0] cnt,
      input [15:0] rld,
      input [2:0]  md,
      input        out_ff
  );
    begin
      if (cnt > 16'd1) begin
        pit_tick_next = cnt - 16'd1;
      end else if (md == 3'd3) begin
        pit_tick_next = mode3_half(rld, ~out_ff);
      end else if (cnt == 16'd0) begin
        pit_tick_next = 16'hFFFF;
      end else if (md == 3'd2) begin
        pit_tick_next = rld;
      end else begin
        // Modes 0/1/4/5 wrap, no reload: 8254 datasheet.
        pit_tick_next = 16'd0;
      end
    end
  endfunction

  integer ch;
  integer ri;
  /* verilator lint_off BLKSEQ */
  reg write_load;
  reg [15:0] write_val;
  reg t_out_ev  [0:2];
  reg t_out_val [0:2];
  reg w_out_ev  [0:2];
  reg w_out_val [0:2];
  reg arm_load  [0:2];
  reg arm_clear [0:2];
  reg out_pend     [0:2];
  reg out_pend_val [0:2];
  always @(posedge clk) begin
    write_load = 1'b0;
    write_val  = 16'd0;
    for (ch = 0; ch < 3; ch = ch + 1) begin
      t_out_ev[ch]  = 1'b0;
      t_out_val[ch] = 1'b0;
      w_out_ev[ch]  = 1'b0;
      w_out_val[ch] = 1'b0;
      arm_load[ch]  = 1'b0;
      arm_clear[ch] = 1'b0;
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
        pend_val[ch]     <= 16'h0;
        output_ff[ch]    <= 1'b0;
        read_latched[ch] <= 1'b0;
        read_latch[ch]   <= 16'h0;
        read_hi[ch]      <= 1'b0;
        read_latch_2nd[ch] <= 1'b0;
        read_stat_pend[ch] <= 1'b0;
        read_status[ch]  <= 8'h00;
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
            count[ch] <= pit_tick_next(count[ch], reload[ch], mode[ch], output_ff[ch]);
            if (pend_load[ch] && (mode[ch] == 3'd2) && (count[ch] == 16'd1)) begin
              count[ch]      <= pend_val[ch];
              reload[ch]     <= pend_val[ch];
              pend_load[ch]  <= 1'b0;
              null_count[ch] <= 1'b0;
            end
            case (mode[ch])
              // Mode 0 keeps counting through the terminal count: QEMU hw/timer/i8254-pc98.c:97 and NP2kai.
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
                if (count[ch] <= 16'd1) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = ~output_ff[ch];
                end
              end
              // 8254 mode 4: OUT low for one CLK at terminal count, no new strobe until a new count.
              default: begin
                if ((count[ch] == 16'd1) && armed[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = 1'b0;
                  arm_clear[ch] = 1'b1;
                end else if ((count[ch] == 16'd0) && !output_ff[ch]) begin
                  t_out_ev[ch] = 1'b1; t_out_val[ch] = 1'b1;
                end
              end
            endcase
          end
        end
      end

      if (cs && rd && addr != 2'd3) begin
        // 8254 returns the latched status byte before the count.
        if (read_stat_pend[addr]) begin
          read_stat_pend[addr] <= 1'b0;
        end else case (rw_mode[addr])
          2'd1, 2'd2: begin
            read_latched[addr]   <= 1'b0;
            read_latch_2nd[addr] <= 1'b0;
          end
          default: begin
            // Byte phase vs latch consumption: NP2kai PIT_FLAG_R/PIT_FLAG_L, io/pit.c:331-358.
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
          // Read-back command: NP2kai io/pit.c:480-487; QEMU hw/timer/i8254.c:143-159; counters per `dat & (2 << chnum)`, :482-486.
          if (din[7:6] == 2'd3) begin
            for (ri = 0; ri < 3; ri = ri + 1) begin
              if (din[ri+1]) begin
                if (!din[5]) begin
                  // NP2kai latchcmd(): clears PIT_FLAG_L only, io/pit.c:233-236.
                  read_latched[ri]   <= 1'b1;
                  read_latch[ri]     <= elem_ri[ri];
                  read_latch_2nd[ri] <= 1'b0;
                end
                if (!din[4]) begin
                  // Status bit 6 NULL COUNT: NP2kai io/pit.c:247,307; bit 7 OUT: QEMU hw/timer/i8254.c:150-155.
                  read_stat_pend[ri] <= 1'b1;
                  read_status[ri]    <= {output_ff[ri], null_count[ri],
                                         rw_mode[ri], mode[ri][2] | mode_hi[ri],
                                         mode[ri][1:0], bcd[ri]};
                end
              end
            end
          end else begin
            ch = {30'd0, din[7:6]};
            if (din[5:4] == 2'd0) begin
              // NP2kai latchcmd(), io/pit.c:224-239.
              read_latched[ch]   <= 1'b1;
              read_latch[ch]     <= elem_ri[ch];
              read_latch_2nd[ch] <= 1'b0;
            end else begin
              rw_mode[ch] <= din[5:4];
              mode[ch] <= (din[3:1] >= 3'd6) ? (din[3:1] - 3'd4) : din[3:1];
              mode_hi[ch] <= din[3] && din[2];
              arm_clear[ch] = 1'b1;
              bcd[ch] <= din[0];
              lsb_written[ch] <= 1'b0;
              loaded[ch]      <= 1'b0;
              pend_load[ch]   <= 1'b0;
              // Mode-set clears the byte phase and latch state: NP2kai pit_setflag io/pit.c:246-249.
              // QEMU hw/timer/i8254.c pit_ioport_write keeps count_latched.
              read_hi[ch] <= 1'b0;
              read_latched[ch]   <= 1'b0;
              read_latch_2nd[ch] <= 1'b0;
              read_stat_pend[ch] <= 1'b0;
              null_count[ch] <= 1'b1;
              w_out_ev[ch]  = 1'b1;
              // Mode-set must not stop the channel: ITF timer self-test BANK4@0x373; NP2kai pit.c:244-254.
              // OUT high after the control word except mode 0: 8254 datasheet.
              w_out_val[ch] = (din[3:1] != 3'd0);
            end
          end
        end else begin
          ch = {30'd0, addr[1:0]};
          case (rw_mode[ch])
            // A one-byte count write zeroes the other byte; Xe10 timing:
            //   docs/probes/XE10Y-XE10-K3M.TXT:33 `case=L1234_56 st0=10 irr0=0 out_art=10`
            //   docs/probes/XE10Y-XE10-K3M.TXT:36 `case=M12F0_01 st0=20 irr0=0 out_art=33`
            // QEMU hw/timer/i8254.c `pit_load_count(s, val << 8)`; NP2kai io/pit.c `pitch->value = value << 8`.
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
              end else begin
                lsb_written[ch]  <= 1'b0;
                write_load        = 1'b1;
                write_val         = {din, lsb_hold[ch]};
              end
            end
            default: ;
          endcase

          // Channel 0 in modes 1/5 never takes a count: NULL stays 1, OUT high, the old count runs on:
          //   docs/probes/XAUTO2-XE10-IRQS.TXT:31 `X IRQS PMODE m=1 c=6B54,6846,6207,589E st=F2F2F2F2`
          //   docs/probes/XAUTO2-XE10-IRQS.TXT:35 `X IRQS PMODE m=5 c=6B3D,682C,61EE,5889 st=FAFAFAFA`
          // 8254 datasheet: modes 1/5 load on a GATE rising edge; MAME pc9801.cpp never drives a GATE.
          // Channels 1/2 have no capture; they keep NP2kai's load at the write (no gate).
          if (write_load && (ch == 0) && ((mode[ch] == 3'd1) || (mode[ch] == 3'd5)))
            write_load = 1'b0;

          if (write_load && (mode[ch] == 3'd2) && running[ch] && loaded[ch]) begin
            pend_load[ch]  <= 1'b1;
            pend_val[ch]   <= write_val;
            null_count[ch] <= 1'b1;
          end else if (write_load) begin
            reload[ch] <= write_val;
            loaded[ch] <= 1'b1;
            pend_load[ch] <= 1'b0;
            running[ch] <= 1'b1;
            arm_load[ch] = 1'b1;
            // NP2kai pit_setcount, io/pit.c:285-307.
            null_count[ch] <= 1'b0;
            count[ch] <= (mode[ch] == 3'd3) ? mode3_half(write_val, 1'b1) : write_val;
            // A mode-2/3 count write leaves OUT alone: NP2kai pit_o71, io/pit.c.
            // Mode 1 counts from the load (NP2kai has no gate).
            if ((mode[ch] == 3'd0) || (mode[ch] == 3'd1)) begin
              w_out_ev[ch] = 1'b1; w_out_val[ch] = 1'b0;
            end
          end
        end
      end

      for (ch = 0; ch < 3; ch = ch + 1) begin
        armed[ch] <= arm_load[ch] || (armed[ch] && !arm_clear[ch]);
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
  wire [15:0] read_w = (read_latched[addr] || read_latch_2nd[addr]) ? read_latch[addr]
                     : elem_ri[addr];
  always @(*) begin
    if (cs && rd) begin
      if (addr == 2'd3) begin
        // Write-only on the real part: the Xe10 reads 0xFF; NP2kai agrees (NULL handler).
        dout_reg = 8'hFF;
      end else if (read_stat_pend[addr]) begin
        dout_reg = read_status[addr];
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

endmodule

`default_nettype wire
