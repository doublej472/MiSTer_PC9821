`timescale 1ns/1ps

// tb_pc9821_calendar_timeset - the uPD4990A TIMESET command (opcode 2) and the month|weekday field it
// writes, driven by the machine's OWN writer, byte for byte (bios/xe10/BANK7.BIN @0x5D62: opcode 1 SHIFT,
// 48 data bits, opcode 2 time set, opcode 0 hold; docs/probes/TRS.TXT is the machine running it). The
// field layout is NP2kai's: NP2kai io/upd4990.c cmd 3 does `calendar_get(reg + REGLEN-6)` and calendar.c
// date2bcd fills reg[2..7] = year, (month<<4)|week, day, hour, minute, second; the chip shifts reg[7] out
// first, so the WIRE order is seconds-first, then month|weekday, then year.

// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_TIMESET: The uPD4990A TIMESET command (opcode 2) loads the counters from the 48-bit input stream the machine's own writer sends - bios/xe10/BANK7.BIN@0x5D62 (and docs/probes/TRS.TXT running it), opcode 1 SHIFT, 48 data bits, opcode 2 - and the time reads back through the ITF's own 48-clock reader unchanged. The payload bits are presented the way that writer presents them: the 3-bit field is held at 7, the serial command channel, with only bit 5 (DATA) changing (0x07/0x27), so an input accumulator gated on the field drops every payload bit and the time never loads. It pins the two field decodes the old code got wrong: the month lives in the HIGH nibble of the month|weekday byte at [39:36] (not the year's low BCD digit at [43:40]), so a write is no longer dropped when the year ends in 0; and the month is stored and re-emitted as its DECIMAL value (NP2kai's `(month << 4) | week`), so October, November and December round-trip as 0xA/0xB/0xC where the old low-nibble slice gave 0/1/2. A time set in October, November or December then CARRIES like a framework-loaded date (2026-10-31 23:59:59 rolls to November 1, 2026-11-30 to December 1, 2026-12-31 to January 1 of 2027): the stored month is internal packed BCD (0x10/0x12), which the round-trip reads cannot see, so a month stored as its binary value 0xA/0xC re-emits correctly yet breaks the day and year carry. THE CHIP REFUSES NO SET: the Xe10's own fourteen XE10Z /CAL sets (docs/probes/XE10Z-XE10.TXT:234-247) are replayed after the probe's BASE set, and every byte of each read at once and one and two seconds later is the capture's - a seconds units digit past 9 clears and carries into the tens and a tens past 5 carries a minute (5A reads 00 with the minute 30 -> 31, 3F reads 40), the other fields fold without a carry (minute 60 -> 00, hour 24 -> 00, day 2A -> 20, month 13 -> 1, year A0 -> 00, weekday 7 -> 0), day 32, day 00 and month 0 load as sent, and a day at or past its month's length rolls to 01 (day 32 in June, Feb 30 2020); FAIL-FIRST, the core refused eight of the rows and loaded four unfolded. Kit 14's 91 /CALS2 FOLD and FOLD2 sets (docs/probes/KIT14-XE10-CALS2.TXT) replay the same way, read at once, a second later and, where the capture has it, two: a units digit with bits 3 and 1 set (A, B, E, F) clears while C and D load and count on to D and the next ten; seconds carry the cleared digit into the tens and the minute, keeping the units (65 reads 05 with the minute carried); minute and seconds tens keep three bits with 6 and 7 cleared; hour tens keep two bits and tens 2 or 3 with units bit 2 set clear the hour (28, 29, 30-33, 38, 39 load); a day units digit with bits 3 and 1 set keeps bit 0 (1B reads 11); month D and F read 1, E loads; the weekday keeps three bits with 7 cleared; both year digits clear at bits 3 and 1 (C0, D0 load). FAIL-FIRST: 41 of the 91 rows read otherwise. And the set restarts the second: a set 20 ms before a tick of the running second still reads its own time 100 ms later, as the capture's 28 reads 1.1 s apart each moved exactly one second (FAIL-FIRST: the running divider ticked first). A set of any length loads the shift register DATA reaches through the 4-bit command register: the Xe10's 40-bit sets after five top bytes and its two 1-bit sets after BASE read as docs/probes/LNX-XE10-CAL40.TXT (FAIL-FIRST: the core ignored both).

module tb_pc9821_calendar_timeset;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;

  reg  [55:0] rtc_bcd = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 0;

  reg         cmd_we = 0, mode_we = 0, tick_we = 0, tick_rd = 0;
  reg  [7:0]  cmd_din = 0, mode_din = 0, tick_din = 0;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq;
  integer     errors = 0;

  // ==== DUT ====
  localparam integer HZ = 4096;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd),
      .cdat(cdat), .irq(irq));
  // ==== STIMULUS ====

  task tick_once;
    begin
      send_serial(4'd0); // REGISTER HOLD -> cdat carries 1 Hz wave
      if (!cdat) @(posedge cdat);
      @(negedge cdat);
      repeat (2) @(posedge clk);
      @(negedge clk);
    end
  endtask

  task fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  task cal_write(input [7:0] d);
    begin
      @(negedge clk);
      cmd_din = d; cmd_we = 1;
      @(negedge clk);
      cmd_we = 0;
    end
  endtask

  task cal_mode(input [7:0] d);
    begin
      @(negedge clk);
      mode_din = d; mode_we = 1;
      @(negedge clk);
      mode_we = 0;
    end
  endtask

  // The firmware's send routine (BANK7@0x5DA2): the 3-bit field is held at 7, each opcode bit goes out on
  // DATA (bit 5) LSB-first with a CLK rising edge, then a STB pulse latches the command from the serial
  // register.
  task send_serial(input [3:0] opcode);
    integer i;
    reg [3:0] ah;
    reg [7:0] al;
    begin
      ah = opcode;
      for (i = 0; i < 4; i = i + 1) begin
        al = ah[0] ? 8'h27 : 8'h07;
        cal_write(al);
        cal_write(al | 8'h10);
        ah = ah >> 1;
      end
      al = al & 8'hEF;
      cal_write(al);
      cal_write(al | 8'h08);
      cal_write(al & 8'hF7);
    end
  endtask

  // One payload bit, exactly as the machine's own writer presents it (BANK7@0x5D76-0x5D8E): the field held
  // at 7 - the serial command channel - with the bit on DATA (bit 5), then a CLK rise and fall.
  task send_data_bit(input b);
    begin
      cal_write(b ? 8'h27 : 8'h07);
      cal_write(b ? 8'h37 : 8'h17);
      cal_write(b ? 8'h27 : 8'h07);
    end
  endtask

  // The 48 payload bits: LSB-first per byte, seconds byte first, month|weekday then year, the order the
  // reader walks out (BANK7@0x5D22; NP2kai date2bcd).
  task send_time(input [7:0] sec, input [7:0] min, input [7:0] hour,
                 input [7:0] day, input [7:0] mw,  input [7:0] year);
    integer i, k;
    reg [7:0] f [0:5];
    begin
      f[0] = sec; f[1] = min; f[2] = hour; f[3] = day; f[4] = mw; f[5] = year;
      for (i = 0; i < 6; i = i + 1)
        for (k = 0; k < 8; k = k + 1)
          send_data_bit(f[i][k]);
    end
  endtask

  task timeset(input [7:0] sec, input [7:0] min, input [7:0] hour,
               input [7:0] day, input [7:0] mw,  input [7:0] year);
    begin
      send_serial(4'd1);
      send_time(sec, min, hour, day, mw, year);
      send_serial(4'd2);
      send_serial(4'd0);
    end
  endtask

  // SHIFT, the first n bits of `data` LSB first, TIME SET, REGISTER HOLD: tools/xe10/rows/cal_common.py set_bits.
  task set_bits(input integer n, input [47:0] data);
    integer i;
    begin
      send_serial(4'd1);
      for (i = 0; i < n; i = i + 1) send_data_bit(data[i]);
      send_serial(4'd2);
      send_serial(4'd0);
    end
  endtask

  // The ITF's reader (BANK7@0x5D22): TIMEREAD latches the counters and SHIFT arms the walk, then 8 clocks
  // per byte assemble with the shr/rcr pair so the first bit out lands in bit 0.
  task read_clock(output [7:0] sec, output [7:0] min, output [7:0] hour,
                  output [7:0] day, output [7:0] mw,  output [7:0] year);
    integer i, k;
    reg [7:0] b;
    reg [7:0] got [0:5];
    begin
      send_serial(4'd3);
      send_serial(4'd1);
      for (i = 0; i < 6; i = i + 1) begin
        b = 8'h00;
        for (k = 0; k < 8; k = k + 1) begin
          b[k] = cdat;
          cal_write(8'h17);
          cal_write(8'h07);
        end
        got[i] = b;
      end
      sec = got[0]; min = got[1]; hour = got[2];
      day = got[3]; mw  = got[4]; year = got[5];
    end
  endtask

  reg [7:0] s, m, h, d, mw, y;
  // XE10Z /CAL rows P0..P13, docs/probes/XE10Z-XE10.TXT:234-247, as the capture prints them (wire order:
  // sec, min, hour, day, month|weekday, year).
  reg [47:0] xz_set [0:13];
  reg [47:0] xz_r0 [0:13];
  reg [47:0] xz_r1 [0:13];
  reg [47:0] xz_r2 [0:13];
  initial begin
    xz_set[0] = 48'h58592331C599; xz_r0[0] = 48'h58592331C599; xz_r1[0] = 48'h59592331C599; xz_r2[0] = 48'h000000011600;
    xz_set[1] = 48'h5A3012156320; xz_r0[1] = 48'h003112156320; xz_r1[1] = 48'h013112156320; xz_r2[1] = 48'h023112156320;
    xz_set[2] = 48'h3F3012156320; xz_r0[2] = 48'h403012156320; xz_r1[2] = 48'h413012156320; xz_r2[2] = 48'h423012156320;
    xz_set[3] = 48'h586012156320; xz_r0[3] = 48'h580012156320; xz_r1[3] = 48'h590012156320; xz_r2[3] = 48'h000112156320;
    xz_set[4] = 48'h585924156320; xz_r0[4] = 48'h585900156320; xz_r1[4] = 48'h595900156320; xz_r2[4] = 48'h000001156320;
    xz_set[5] = 48'h585923326320; xz_r0[5] = 48'h585923326320; xz_r1[5] = 48'h595923326320; xz_r2[5] = 48'h000000017420;
    xz_set[6] = 48'h003012006320; xz_r0[6] = 48'h003012006320; xz_r1[6] = 48'h013012006320; xz_r2[6] = 48'h023012006320;
    xz_set[7] = 48'h585923302120; xz_r0[7] = 48'h585923302120; xz_r1[7] = 48'h595923302120; xz_r2[7] = 48'h000000013220;
    xz_set[8] = 48'h585923282121; xz_r0[8] = 48'h585923282121; xz_r1[8] = 48'h595923282121; xz_r2[8] = 48'h000000013221;
    xz_set[9] = 48'h5859232A6320; xz_r0[9] = 48'h585923206320; xz_r1[9] = 48'h595923206320; xz_r2[9] = 48'h000000216420;
    xz_set[10] = 48'h00301215D320; xz_r0[10] = 48'h003012151320; xz_r1[10] = 48'h013012151320; xz_r2[10] = 48'h023012151320;
    xz_set[11] = 48'h003012150320; xz_r0[11] = 48'h003012150320; xz_r1[11] = 48'h013012150320; xz_r2[11] = 48'h023012150320;
    xz_set[12] = 48'h0030121563A0; xz_r0[12] = 48'h003012156300; xz_r1[12] = 48'h013012156300; xz_r2[12] = 48'h023012156300;
    xz_set[13] = 48'h003012156720; xz_r0[13] = 48'h003012156020; xz_r1[13] = 48'h013012156020; xz_r2[13] = 48'h023012156020;
  end

  // Kit 14 /CALS2 FOLD and FOLD2 rows, docs/probes/KIT14-XE10-CALS2.TXT:28-208, as the capture prints
  // them.
  localparam integer K14_N = 91;
  reg [47:0] k14_set [0:K14_N-1];
  reg [47:0] k14_r0 [0:K14_N-1];
  reg [47:0] k14_r1 [0:K14_N-1];
  reg [47:0] k14_r2 [0:K14_N-1];
  reg        k14_has2 [0:K14_N-1];
  initial begin
    k14_set[0] = 48'h1B3012156320; k14_r0[0] = 48'h203012156320; k14_r1[0] = 48'h213012156320; k14_r2[0] = 48'h0; k14_has2[0] = 1'b0;
    k14_set[1] = 48'h1C3012156320; k14_r0[1] = 48'h1C3012156320; k14_r1[1] = 48'h1D3012156320; k14_r2[1] = 48'h0; k14_has2[1] = 1'b0;
    k14_set[2] = 48'h1D3012156320; k14_r0[2] = 48'h1D3012156320; k14_r1[2] = 48'h203012156320; k14_r2[2] = 48'h0; k14_has2[2] = 1'b0;
    k14_set[3] = 48'h1E3012156320; k14_r0[3] = 48'h203012156320; k14_r1[3] = 48'h213012156320; k14_r2[3] = 48'h0; k14_has2[3] = 1'b0;
    k14_set[4] = 48'h007012156320; k14_r0[4] = 48'h000012156320; k14_r1[4] = 48'h010012156320; k14_r2[4] = 48'h0; k14_has2[4] = 1'b0;
    k14_set[5] = 48'h008012156320; k14_r0[5] = 48'h000012156320; k14_r1[5] = 48'h010012156320; k14_r2[5] = 48'h0; k14_has2[5] = 1'b0;
    k14_set[6] = 48'h009012156320; k14_r0[6] = 48'h001012156320; k14_r1[6] = 48'h011012156320; k14_r2[6] = 48'h0; k14_has2[6] = 1'b0;
    k14_set[7] = 48'h00A012156320; k14_r0[7] = 48'h002012156320; k14_r1[7] = 48'h012012156320; k14_r2[7] = 48'h0; k14_has2[7] = 1'b0;
    k14_set[8] = 48'h00B012156320; k14_r0[8] = 48'h003012156320; k14_r1[8] = 48'h013012156320; k14_r2[8] = 48'h0; k14_has2[8] = 1'b0;
    k14_set[9] = 48'h00C012156320; k14_r0[9] = 48'h004012156320; k14_r1[9] = 48'h014012156320; k14_r2[9] = 48'h0; k14_has2[9] = 1'b0;
    k14_set[10] = 48'h00D012156320; k14_r0[10] = 48'h005012156320; k14_r1[10] = 48'h015012156320; k14_r2[10] = 48'h0; k14_has2[10] = 1'b0;
    k14_set[11] = 48'h00E012156320; k14_r0[11] = 48'h000012156320; k14_r1[11] = 48'h010012156320; k14_r2[11] = 48'h0; k14_has2[11] = 1'b0;
    k14_set[12] = 48'h00F012156320; k14_r0[12] = 48'h000012156320; k14_r1[12] = 48'h010012156320; k14_r2[12] = 48'h0; k14_has2[12] = 1'b0;
    k14_set[13] = 48'h003025156320; k14_r0[13] = 48'h003000156320; k14_r1[13] = 48'h013000156320; k14_r2[13] = 48'h0; k14_has2[13] = 1'b0;
    k14_set[14] = 48'h003026156320; k14_r0[14] = 48'h003000156320; k14_r1[14] = 48'h013000156320; k14_r2[14] = 48'h0; k14_has2[14] = 1'b0;
    k14_set[15] = 48'h003027156320; k14_r0[15] = 48'h003000156320; k14_r1[15] = 48'h013000156320; k14_r2[15] = 48'h0; k14_has2[15] = 1'b0;
    k14_set[16] = 48'h003028156320; k14_r0[16] = 48'h003028156320; k14_r1[16] = 48'h013028156320; k14_r2[16] = 48'h0; k14_has2[16] = 1'b0;
    k14_set[17] = 48'h003029156320; k14_r0[17] = 48'h003029156320; k14_r1[17] = 48'h013029156320; k14_r2[17] = 48'h0; k14_has2[17] = 1'b0;
    k14_set[18] = 48'h00302A156320; k14_r0[18] = 48'h003020156320; k14_r1[18] = 48'h013020156320; k14_r2[18] = 48'h0; k14_has2[18] = 1'b0;
    k14_set[19] = 48'h00302B156320; k14_r0[19] = 48'h003020156320; k14_r1[19] = 48'h013020156320; k14_r2[19] = 48'h0; k14_has2[19] = 1'b0;
    k14_set[20] = 48'h00302C156320; k14_r0[20] = 48'h003000156320; k14_r1[20] = 48'h013000156320; k14_r2[20] = 48'h0; k14_has2[20] = 1'b0;
    k14_set[21] = 48'h00302D156320; k14_r0[21] = 48'h003000156320; k14_r1[21] = 48'h013000156320; k14_r2[21] = 48'h0; k14_has2[21] = 1'b0;
    k14_set[22] = 48'h00302E156320; k14_r0[22] = 48'h003000156320; k14_r1[22] = 48'h013000156320; k14_r2[22] = 48'h0; k14_has2[22] = 1'b0;
    k14_set[23] = 48'h00302F156320; k14_r0[23] = 48'h003000156320; k14_r1[23] = 48'h013000156320; k14_r2[23] = 48'h0; k14_has2[23] = 1'b0;
    k14_set[24] = 48'h003030156320; k14_r0[24] = 48'h003030156320; k14_r1[24] = 48'h013030156320; k14_r2[24] = 48'h0; k14_has2[24] = 1'b0;
    k14_set[25] = 48'h003031156320; k14_r0[25] = 48'h003031156320; k14_r1[25] = 48'h013031156320; k14_r2[25] = 48'h0; k14_has2[25] = 1'b0;
    k14_set[26] = 48'h003032156320; k14_r0[26] = 48'h003032156320; k14_r1[26] = 48'h013032156320; k14_r2[26] = 48'h0; k14_has2[26] = 1'b0;
    k14_set[27] = 48'h003033156320; k14_r0[27] = 48'h003033156320; k14_r1[27] = 48'h013033156320; k14_r2[27] = 48'h0; k14_has2[27] = 1'b0;
    k14_set[28] = 48'h003034156320; k14_r0[28] = 48'h003000156320; k14_r1[28] = 48'h013000156320; k14_r2[28] = 48'h0; k14_has2[28] = 1'b0;
    k14_set[29] = 48'h003035156320; k14_r0[29] = 48'h003000156320; k14_r1[29] = 48'h013000156320; k14_r2[29] = 48'h0; k14_has2[29] = 1'b0;
    k14_set[30] = 48'h003036156320; k14_r0[30] = 48'h003000156320; k14_r1[30] = 48'h013000156320; k14_r2[30] = 48'h0; k14_has2[30] = 1'b0;
    k14_set[31] = 48'h003037156320; k14_r0[31] = 48'h003000156320; k14_r1[31] = 48'h013000156320; k14_r2[31] = 48'h0; k14_has2[31] = 1'b0;
    k14_set[32] = 48'h003038156320; k14_r0[32] = 48'h003038156320; k14_r1[32] = 48'h013038156320; k14_r2[32] = 48'h0; k14_has2[32] = 1'b0;
    k14_set[33] = 48'h003039156320; k14_r0[33] = 48'h003039156320; k14_r1[33] = 48'h013039156320; k14_r2[33] = 48'h0; k14_has2[33] = 1'b0;
    k14_set[34] = 48'h00303A156320; k14_r0[34] = 48'h003030156320; k14_r1[34] = 48'h013030156320; k14_r2[34] = 48'h0; k14_has2[34] = 1'b0;
    k14_set[35] = 48'h00303B156320; k14_r0[35] = 48'h003030156320; k14_r1[35] = 48'h013030156320; k14_r2[35] = 48'h0; k14_has2[35] = 1'b0;
    k14_set[36] = 48'h00303C156320; k14_r0[36] = 48'h003000156320; k14_r1[36] = 48'h013000156320; k14_r2[36] = 48'h0; k14_has2[36] = 1'b0;
    k14_set[37] = 48'h00303D156320; k14_r0[37] = 48'h003000156320; k14_r1[37] = 48'h013000156320; k14_r2[37] = 48'h0; k14_has2[37] = 1'b0;
    k14_set[38] = 48'h00303E156320; k14_r0[38] = 48'h003000156320; k14_r1[38] = 48'h013000156320; k14_r2[38] = 48'h0; k14_has2[38] = 1'b0;
    k14_set[39] = 48'h00303F156320; k14_r0[39] = 48'h003000156320; k14_r1[39] = 48'h013000156320; k14_r2[39] = 48'h0; k14_has2[39] = 1'b0;
    k14_set[40] = 48'h00301215E320; k14_r0[40] = 48'h00301215E320; k14_r1[40] = 48'h01301215E320; k14_r2[40] = 48'h0; k14_has2[40] = 1'b0;
    k14_set[41] = 48'h00301215F320; k14_r0[41] = 48'h003012151320; k14_r1[41] = 48'h013012151320; k14_r2[41] = 48'h0; k14_has2[41] = 1'b0;
    k14_set[42] = 48'h003012156820; k14_r0[42] = 48'h003012156020; k14_r1[42] = 48'h013012156020; k14_r2[42] = 48'h0; k14_has2[42] = 1'b0;
    k14_set[43] = 48'h003012156920; k14_r0[43] = 48'h003012156120; k14_r1[43] = 48'h013012156120; k14_r2[43] = 48'h0; k14_has2[43] = 1'b0;
    k14_set[44] = 48'h003012156A20; k14_r0[44] = 48'h003012156220; k14_r1[44] = 48'h013012156220; k14_r2[44] = 48'h0; k14_has2[44] = 1'b0;
    k14_set[45] = 48'h003012156B20; k14_r0[45] = 48'h003012156320; k14_r1[45] = 48'h013012156320; k14_r2[45] = 48'h0; k14_has2[45] = 1'b0;
    k14_set[46] = 48'h003012156C20; k14_r0[46] = 48'h003012156420; k14_r1[46] = 48'h013012156420; k14_r2[46] = 48'h0; k14_has2[46] = 1'b0;
    k14_set[47] = 48'h003012156D20; k14_r0[47] = 48'h003012156520; k14_r1[47] = 48'h013012156520; k14_r2[47] = 48'h0; k14_has2[47] = 1'b0;
    k14_set[48] = 48'h003012156E20; k14_r0[48] = 48'h003012156620; k14_r1[48] = 48'h013012156620; k14_r2[48] = 48'h0; k14_has2[48] = 1'b0;
    k14_set[49] = 48'h003012156F20; k14_r0[49] = 48'h003012156020; k14_r1[49] = 48'h013012156020; k14_r2[49] = 48'h0; k14_has2[49] = 1'b0;
    k14_set[50] = 48'h0030121563B0; k14_r0[50] = 48'h003012156300; k14_r1[50] = 48'h013012156300; k14_r2[50] = 48'h0; k14_has2[50] = 1'b0;
    k14_set[51] = 48'h0030121563C0; k14_r0[51] = 48'h0030121563C0; k14_r1[51] = 48'h0130121563C0; k14_r2[51] = 48'h0; k14_has2[51] = 1'b0;
    k14_set[52] = 48'h0030121563D0; k14_r0[52] = 48'h0030121563D0; k14_r1[52] = 48'h0130121563D0; k14_r2[52] = 48'h0; k14_has2[52] = 1'b0;
    k14_set[53] = 48'h0030121563E0; k14_r0[53] = 48'h003012156300; k14_r1[53] = 48'h013012156300; k14_r2[53] = 48'h0; k14_has2[53] = 1'b0;
    k14_set[54] = 48'h0030121563F0; k14_r0[54] = 48'h003012156300; k14_r1[54] = 48'h013012156300; k14_r2[54] = 48'h0; k14_has2[54] = 1'b0;
    k14_set[55] = 48'h00301215632A; k14_r0[55] = 48'h003012156320; k14_r1[55] = 48'h013012156320; k14_r2[55] = 48'h0; k14_has2[55] = 1'b0;
    k14_set[56] = 48'h00301215632B; k14_r0[56] = 48'h003012156320; k14_r1[56] = 48'h013012156320; k14_r2[56] = 48'h0; k14_has2[56] = 1'b0;
    k14_set[57] = 48'h00301215632C; k14_r0[57] = 48'h00301215632C; k14_r1[57] = 48'h01301215632C; k14_r2[57] = 48'h0; k14_has2[57] = 1'b0;
    k14_set[58] = 48'h00301215632D; k14_r0[58] = 48'h00301215632D; k14_r1[58] = 48'h01301215632D; k14_r2[58] = 48'h0; k14_has2[58] = 1'b0;
    k14_set[59] = 48'h00301215632E; k14_r0[59] = 48'h003012156320; k14_r1[59] = 48'h013012156320; k14_r2[59] = 48'h0; k14_has2[59] = 1'b0;
    k14_set[60] = 48'h00301215632F; k14_r0[60] = 48'h003012156320; k14_r1[60] = 48'h013012156320; k14_r2[60] = 48'h0; k14_has2[60] = 1'b0;
    k14_set[61] = 48'h001B12156320; k14_r0[61] = 48'h001012156320; k14_r1[61] = 48'h011012156320; k14_r2[61] = 48'h0; k14_has2[61] = 1'b0;
    k14_set[62] = 48'h001C12156320; k14_r0[62] = 48'h001C12156320; k14_r1[62] = 48'h011C12156320; k14_r2[62] = 48'h0; k14_has2[62] = 1'b0;
    k14_set[63] = 48'h001D12156320; k14_r0[63] = 48'h001D12156320; k14_r1[63] = 48'h011D12156320; k14_r2[63] = 48'h0; k14_has2[63] = 1'b0;
    k14_set[64] = 48'h001E12156320; k14_r0[64] = 48'h001012156320; k14_r1[64] = 48'h011012156320; k14_r2[64] = 48'h0; k14_has2[64] = 1'b0;
    k14_set[65] = 48'h00301B156320; k14_r0[65] = 48'h003010156320; k14_r1[65] = 48'h013010156320; k14_r2[65] = 48'h0; k14_has2[65] = 1'b0;
    k14_set[66] = 48'h00301C156320; k14_r0[66] = 48'h00301C156320; k14_r1[66] = 48'h01301C156320; k14_r2[66] = 48'h0; k14_has2[66] = 1'b0;
    k14_set[67] = 48'h00301D156320; k14_r0[67] = 48'h00301D156320; k14_r1[67] = 48'h01301D156320; k14_r2[67] = 48'h0; k14_has2[67] = 1'b0;
    k14_set[68] = 48'h00301E156320; k14_r0[68] = 48'h003010156320; k14_r1[68] = 48'h013010156320; k14_r2[68] = 48'h0; k14_has2[68] = 1'b0;
    k14_set[69] = 48'h5959231B6320; k14_r0[69] = 48'h595923116320; k14_r1[69] = 48'h000000126420; k14_r2[69] = 48'h0; k14_has2[69] = 1'b0;
    k14_set[70] = 48'h5959231C6320; k14_r0[70] = 48'h5959231C6320; k14_r1[70] = 48'h0000001D6420; k14_r2[70] = 48'h0; k14_has2[70] = 1'b0;
    k14_set[71] = 48'h5959231D6320; k14_r0[71] = 48'h5959231D6320; k14_r1[71] = 48'h000000206420; k14_r2[71] = 48'h0; k14_has2[71] = 1'b0;
    k14_set[72] = 48'h5959231E6320; k14_r0[72] = 48'h595923106320; k14_r1[72] = 48'h000000116420; k14_r2[72] = 48'h0; k14_has2[72] = 1'b0;
    k14_set[73] = 48'h59592330B320; k14_r0[73] = 48'h59592330B320; k14_r1[73] = 48'h00000001C420; k14_r2[73] = 48'h0; k14_has2[73] = 1'b0;
    k14_set[74] = 48'h59592331C320; k14_r0[74] = 48'h59592331C320; k14_r1[74] = 48'h000000011421; k14_r2[74] = 48'h0; k14_has2[74] = 1'b0;
    k14_set[75] = 48'h59592331D320; k14_r0[75] = 48'h595923311320; k14_r1[75] = 48'h000000012420; k14_r2[75] = 48'h0; k14_has2[75] = 1'b0;
    k14_set[76] = 48'h595923150320; k14_r0[76] = 48'h595923150320; k14_r1[76] = 48'h000000160420; k14_r2[76] = 48'h010000160420; k14_has2[76] = 1'b1;
    k14_set[77] = 48'h595923310320; k14_r0[77] = 48'h595923310320; k14_r1[77] = 48'h000000011420; k14_r2[77] = 48'h010000011420; k14_has2[77] = 1'b1;
    k14_set[78] = 48'h595923006320; k14_r0[78] = 48'h595923006320; k14_r1[78] = 48'h000000016420; k14_r2[78] = 48'h010000016420; k14_has2[78] = 1'b1;
    k14_set[79] = 48'h595923326320; k14_r0[79] = 48'h595923326320; k14_r1[79] = 48'h000000017420; k14_r2[79] = 48'h0; k14_has2[79] = 1'b0;
    k14_set[80] = 48'h595923336320; k14_r0[80] = 48'h595923336320; k14_r1[80] = 48'h000000017420; k14_r2[80] = 48'h0; k14_has2[80] = 1'b0;
    k14_set[81] = 48'h595923346320; k14_r0[81] = 48'h595923346320; k14_r1[81] = 48'h000000017420; k14_r2[81] = 48'h0; k14_has2[81] = 1'b0;
    k14_set[82] = 48'h595923356320; k14_r0[82] = 48'h595923356320; k14_r1[82] = 48'h000000017420; k14_r2[82] = 48'h0; k14_has2[82] = 1'b0;
    k14_set[83] = 48'h595923366320; k14_r0[83] = 48'h595923366320; k14_r1[83] = 48'h000000017420; k14_r2[83] = 48'h0; k14_has2[83] = 1'b0;
    k14_set[84] = 48'h595923376320; k14_r0[84] = 48'h595923376320; k14_r1[84] = 48'h000000017420; k14_r2[84] = 48'h0; k14_has2[84] = 1'b0;
    k14_set[85] = 48'h595923386320; k14_r0[85] = 48'h595923386320; k14_r1[85] = 48'h000000017420; k14_r2[85] = 48'h0; k14_has2[85] = 1'b0;
    k14_set[86] = 48'h595923396320; k14_r0[86] = 48'h595923396320; k14_r1[86] = 48'h000000017420; k14_r2[86] = 48'h0; k14_has2[86] = 1'b0;
    k14_set[87] = 48'h603012156320; k14_r0[87] = 48'h003112156320; k14_r1[87] = 48'h013112156320; k14_r2[87] = 48'h0; k14_has2[87] = 1'b0;
    k14_set[88] = 48'h653012156320; k14_r0[88] = 48'h053112156320; k14_r1[88] = 48'h063112156320; k14_r2[88] = 48'h0; k14_has2[88] = 1'b0;
    k14_set[89] = 48'h703012156320; k14_r0[89] = 48'h003112156320; k14_r1[89] = 48'h013112156320; k14_r2[89] = 48'h0; k14_has2[89] = 1'b0;
    k14_set[90] = 48'h793012156320; k14_r0[90] = 48'h093112156320; k14_r1[90] = 48'h103112156320; k14_r2[90] = 48'h0; k14_has2[90] = 1'b0;
  end

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(negedge clk);
    rtc_load = 1;
    @(negedge clk);
    rtc_load = 0;
    repeat (4) @(posedge clk);

    read_clock(s, m, h, d, mw, y);
    if (s !== 8'h56 || m !== 8'h34 || h !== 8'h12 ||
        d !== 8'h12 || mw !== 8'h95 || y !== 8'h26)
      fail("the framework RTC did not read back before any time set");

    timeset(8'h34, 8'h12, 8'h23, 8'h28, 8'hA5, 8'h20);
    read_clock(s, m, h, d, mw, y);
    $display("timset Oct: sec=%02x min=%02x hour=%02x day=%02x mw=%02x year=%02x",
             s, m, h, d, mw, y);
    if (s !== 8'h34) fail("TIMESET did not load seconds");
    if (m !== 8'h12) fail("TIMESET did not load minutes");
    if (h !== 8'h23) fail("TIMESET did not load the hour");
    if (d !== 8'h28) fail("TIMESET did not load the day");
    if (mw !== 8'hA5) fail("October did not round-trip as month 0xA (year ended in 0)");
    if (y !== 8'h20) fail("TIMESET did not load the year");

    timeset(8'h03, 8'h02, 8'h01, 8'h05, 8'hB2, 8'h26);
    read_clock(s, m, h, d, mw, y);
    $display("timset Nov: sec=%02x min=%02x hour=%02x day=%02x mw=%02x year=%02x",
             s, m, h, d, mw, y);
    if (s !== 8'h03 || m !== 8'h02 || h !== 8'h01 || d !== 8'h05 ||
        mw !== 8'hB2 || y !== 8'h26)
      fail("November did not round-trip as month 0xB");

    timeset(8'h00, 8'h00, 8'h00, 8'h31, 8'hC6, 8'h26);
    read_clock(s, m, h, d, mw, y);
    $display("timset Dec: sec=%02x min=%02x hour=%02x day=%02x mw=%02x year=%02x",
             s, m, h, d, mw, y);
    if (s !== 8'h00 || m !== 8'h00 || h !== 8'h00 || d !== 8'h31 ||
        mw !== 8'hC6 || y !== 8'h26)
      fail("December did not round-trip as month 0xC");

    // A month of 0 is LOADED as sent: the Xe10's chip refuses no set (XE10Z /CAL P11,
    // docs/probes/XE10Z-XE10.TXT:245 `set=003012150320 r0=003012150320`).
    timeset(8'h07, 8'h07, 8'h07, 8'h07, 8'h05, 8'h26);
    read_clock(s, m, h, d, mw, y);
    if (mw !== 8'h05 || d !== 8'h07 || y !== 8'h26 || s !== 8'h07)
      fail("a TIMESET with month 0 was not loaded as sent (XE10Z P11)");
    timeset(8'h00, 8'h00, 8'h00, 8'h31, 8'hC6, 8'h26);

    // A short set loads what the shift register holds (docs/probes/LNX-XE10-CAL40.TXT, decoded wire order
    // sec min hour day month|weekday year). After a 48-bit set 37 26 15 14 52 <top> and a read, the 40-bit set
    // 30 45 12 15 63 reads 10 30 05 12 15 63 for every top byte (cases S40_00 to S40_99): the bits land one byte
    // up, the hour folds, and the seconds take 1 in the tens. After BASE 00 00 10 10 A1 10, a 1-bit set of 1
    // reads 00 00 00 08 85 88 and of 0 reads 00 00 00 08 85 08 (cases S1_1, S1_0).
    begin : short_sets
      integer t;
      reg [7:0] tops [0:4];
      tops[0] = 8'h00; tops[1] = 8'h01; tops[2] = 8'h10; tops[3] = 8'h98; tops[4] = 8'h99;
      for (t = 0; t < 5; t = t + 1) begin
        set_bits(48, {tops[t], 8'h52, 8'h14, 8'h15, 8'h26, 8'h37});
        read_clock(s, m, h, d, mw, y);
        set_bits(40, {8'h00, 8'h63, 8'h15, 8'h12, 8'h45, 8'h30});
        read_clock(s, m, h, d, mw, y);
        if ({s, m, h, d, mw, y} !== 48'h10_30_05_12_15_63) begin
          $display("S40 top=%02x read %02x %02x %02x %02x %02x %02x", tops[t], s, m, h, d, mw, y);
          fail("a 40-bit set did not read 10 30 05 12 15 63 (LNX-XE10-CAL40.TXT S40)");
        end
      end
      set_bits(48, 48'h10_A1_10_10_00_00);
      set_bits(1, 48'h1);
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== 48'h00_00_00_08_85_88) begin
        $display("S1_1 read %02x %02x %02x %02x %02x %02x", s, m, h, d, mw, y);
        fail("a 1-bit set of 1 after BASE did not read 00 00 00 08 85 88 (LNX-XE10-CAL40.TXT S1_1)");
      end
      set_bits(48, 48'h10_A1_10_10_00_00);
      set_bits(1, 48'h0);
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== 48'h00_00_00_08_85_08) begin
        $display("S1_0 read %02x %02x %02x %02x %02x %02x", s, m, h, d, mw, y);
        fail("a 1-bit set of 0 after BASE did not read 00 00 00 08 85 08 (LNX-XE10-CAL40.TXT S1_0)");
      end
    end

    timeset(8'h59, 8'h59, 8'h23, 8'h31, 8'hA5, 8'h26);
    tick_once;
    read_clock(s, m, h, d, mw, y);
    if (d !== 8'h01 || mw[7:4] !== 4'hB || y !== 8'h26 || h !== 8'h00)
      fail("a TIMESET 2026-10-31 23:59:59 did not roll to November 1");

    timeset(8'h59, 8'h59, 8'h23, 8'h31, 8'hC5, 8'h26);
    tick_once;
    read_clock(s, m, h, d, mw, y);
    if (d !== 8'h01 || mw[7:4] !== 4'h1 || y !== 8'h27)
      fail("a TIMESET 2026-12-31 23:59:59 did not roll to January 1 of 2027");

    timeset(8'h59, 8'h59, 8'h23, 8'h30, 8'hB5, 8'h26);
    tick_once;
    read_clock(s, m, h, d, mw, y);
    if (d !== 8'h01 || mw[7:4] !== 4'hC || y !== 8'h26)
      fail("a TIMESET 2026-11-30 (30-day month) did not roll to December 1");

    // THE XE10'S OWN SETS (XE10Z /CAL, docs/probes/XE10Z-XE10.TXT:234-247): for each row the probe's BASE set
    // (10:00:00, day 10, month A weekday 1, year 10), then the row's pattern, then a read at once (r0) and one
    // and two seconds later (r1, r2; the probe reads at +1.1 s and +2.2 s, here one forced tick apart).
    for (integer r = 0; r < 14; r = r + 1) begin
      timeset(8'h00, 8'h00, 8'h10, 8'h10, 8'hA1, 8'h10);
      timeset(xz_set[r][47:40], xz_set[r][39:32], xz_set[r][31:24],
              xz_set[r][23:16], xz_set[r][15:8],  xz_set[r][7:0]);
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== xz_r0[r]) begin
        $display("XE10Z P%0d: set %012x r0 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                 r, xz_set[r], s, m, h, d, mw, y, xz_r0[r]);
        fail("an XE10Z /CAL set did not read back (r0) as the Xe10's");
      end
      tick_once;
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== xz_r1[r]) begin
        $display("XE10Z P%0d: r1 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                 r, s, m, h, d, mw, y, xz_r1[r]);
        fail("an XE10Z /CAL set did not count (r1) as the Xe10's");
      end
      tick_once;
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== xz_r2[r]) begin
        $display("XE10Z P%0d: r2 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                 r, s, m, h, d, mw, y, xz_r2[r]);
        fail("an XE10Z /CAL set did not count (r2) as the Xe10's");
      end
    end

    // Kit 14 /CALS2, the same BASE set before each row; r2 only where the capture has it.
    for (integer r = 0; r < K14_N; r = r + 1) begin
      timeset(8'h00, 8'h00, 8'h10, 8'h10, 8'hA1, 8'h10);
      timeset(k14_set[r][47:40], k14_set[r][39:32], k14_set[r][31:24],
              k14_set[r][23:16], k14_set[r][15:8],  k14_set[r][7:0]);
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== k14_r0[r]) begin
        $display("CALS2 %012x: r0 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                 k14_set[r], s, m, h, d, mw, y, k14_r0[r]);
        fail("a kit 14 CALS2 set did not read back (r0) as the Xe10's");
      end
      tick_once;
      read_clock(s, m, h, d, mw, y);
      if ({s, m, h, d, mw, y} !== k14_r1[r]) begin
        $display("CALS2 %012x: r1 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                 k14_set[r], s, m, h, d, mw, y, k14_r1[r]);
        fail("a kit 14 CALS2 set did not count (r1) as the Xe10's");
      end
      if (k14_has2[r]) begin
        tick_once;
        read_clock(s, m, h, d, mw, y);
        if ({s, m, h, d, mw, y} !== k14_r2[r]) begin
          $display("CALS2 %012x: r2 %02x%02x%02x%02x%02x%02x, the Xe10 read %012x",
                   k14_set[r], s, m, h, d, mw, y, k14_r2[r]);
          fail("a kit 14 CALS2 set did not count (r2) as the Xe10's");
        end
      end
    end

    // Every one of the Xe10's 28 reads 1.1 s apart after a set moved exactly one second
    // (docs/probes/XE10Z-XE10.TXT:234-247), whatever the set's phase in the running second.
    // Wait until ~20 ms before the running second expires (in HOLD, cdat rises at 0.5 s = HZ/2;
    // timeset's STB lands ~332 cycles into the call), then issue TIMESET and verify 100 ms later
    // it has not ticked.
    timeset(8'h00, 8'h30, 8'h12, 8'h15, 8'h63, 8'h20);
    if (!cdat) @(posedge cdat);
    repeat (HZ / 2 - 332 - (HZ / 50)) @(posedge clk);
    timeset(8'h20, 8'h30, 8'h12, 8'h15, 8'h63, 8'h20);
    repeat (HZ / 10) @(posedge clk);
    read_clock(s, m, h, d, mw, y);
    if (s !== 8'h20) fail("a set did not restart the second: it moved within 100 ms");

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_TIMESET: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CALENDAR_TIMESET: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_TIMESET: timeout");
  end

endmodule
