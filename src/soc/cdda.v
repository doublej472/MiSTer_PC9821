// SPDX-License-Identifier: BSD-2-Clause
// Copyright (c) 2014, Aleksander Osman; Copyright (C) 2017-2020 Alexey Melnikov;
// and the ao486_MiSTer contributors. From ao486_MiSTer rtl/soc/cdda.v
// (https://github.com/MiSTer-devel/ao486_MiSTer). Licence text: NOTICE, part 4.

/* verilator lint_off PROCASSINIT */   // the CLK_AUDIO half has no reset, only initial values
/* verilator lint_off SIMILARNAME */   // upstream ao486 names
/* verilator lint_off IMPLICITSTATIC */  // upstream ao486 code
module cdda #(parameter CLK_AUDIO_RATE, parameter RING_WORDS = 6144)
(
    input             CLK,
    output reg        CDDA_REQ,
    // LOCAL CHANGE (PC-9821 core): CDDA_REQ4 = the ring has room for four sectors. CDDA_PLAYED pulses once per 588
    // samples taken out (the drive's played position). CDDA_FLUSH empties the ring; it is held for a whole core
    // reset.
    output reg        CDDA_REQ4 = 0,
    output reg        CDDA_PLAYED = 0,
    input             CDDA_FLUSH,
    input             CDDA_WR,
    input      [31:0] CDDA_DATA,
    input       [3:0] VOLUME_L,
    input       [3:0] VOLUME_R,

    input             CLK_AUDIO,
    output reg        AUDIO_CE = 0,
    output reg [15:0] AUDIO_L = 0,
    output reg [15:0] AUDIO_R = 0,
    // LOCAL CHANGE (PC-9821 core): the 44.1 kHz divider's state, for pc9821_audio_interp. DIV_CNT counts 1/DIV_STEP
    // CLK_AUDIO cycles since the last toggle.
    output            DIV_TOG,
    output     [15:0] DIV_CNT
);

  localparam SECTOR_SIZE  = 2352*8/32;
  // LOCAL CHANGE (PC-9821 core): the ring holds 6144 stereo samples (139 ms), not ao486's 2048.
  localparam BUFFER_SIZE  = RING_WORDS;
  localparam BUFFER_WIDTH = $clog2(BUFFER_SIZE);

  // The divider runs in units of gcd(88200, CLK_AUDIO_RATE): step 147, wrap 40960 at 24.576 MHz.
  function automatic integer gcd(input integer a, input integer b);
    integer x, y, t;
    begin
      x = a; y = b;
      while (y != 0) begin t = x % y; x = y; y = t; end
      gcd = x;
    end
  endfunction
  localparam integer DIV_G    = gcd(CLK_AUDIO_RATE, 88200);
  localparam integer DIV_STEP = 88200 / DIV_G;
  localparam integer DIV_WRAP = CLK_AUDIO_RATE / DIV_G;
  localparam integer CNT_W    = $clog2(DIV_WRAP + DIV_STEP);
  /* verilator lint_off WIDTHTRUNC */   // CNT_W bits hold both values
  localparam [CNT_W-1:0] DIV_STEP_V = DIV_STEP;
  localparam [CNT_W-1:0] DIV_WRAP_V = DIV_WRAP;
  /* verilator lint_on WIDTHTRUNC */

  // This domain has no reset: without these initial values the divider and the ring stay X in a 4-state simulation.
  reg         clk_44100 = 0;
  reg  [CNT_W-1:0] clk_44100_cnt = 0;
  // LOCAL CHANGE (PC-9821 core): the divider's state out.
  assign DIV_TOG = clk_44100;
  generate if (CNT_W >= 16) begin : g_div_cnt
    assign DIV_CNT = clk_44100_cnt[15:0];
  end else begin : g_div_cnt_narrow
    assign DIV_CNT = {{(16-CNT_W){1'b0}}, clk_44100_cnt};
  end endgenerate
  // 88200 = 2 x 44100, one step per toggle of clk_44100.
  wire [CNT_W-1:0] clk_44100_cnt_next = clk_44100_cnt + DIV_STEP_V;
  wire [15:0] audio_l_clk_audio, audio_r_clk_audio;
  reg [15:0] audio_l = 0;
  reg [15:0] audio_r = 0;
  // LOCAL CHANGE (PC-9821 core): banks of 2048 x 32, so that Quartus maps 21 M10K and not the 32 of one 6144-deep
  // array.
  localparam NBANK = BUFFER_SIZE / 2048;
  // Two to four whole banks. Any other size fails elaboration on a module that does not exist (Quartus 17 has no
  // elaboration-time $error).
  generate if ((RING_WORDS % 2048) != 0 || RING_WORDS < 4096 || RING_WORDS > 8192) begin : g_ring_words
    cdda_RING_WORDS_must_be_4096_6144_or_8192 bad_ring_words ();
  end endgenerate
  wire [31:0] bank_q [0:NBANK-1];
  reg   [1:0] read_bank_q = 0;
  wire [31:0] buffer_q = bank_q[read_bank_q];
  // LOCAL CHANGE (PC-9821 core): a write into the slot being read is bypassed, as the RAM returns the old word.
  reg         head_byp = 0;
  reg  [31:0] head_byp_data = 0;
  wire [31:0] head_q = head_byp ? head_byp_data : buffer_q;

  cdc_vector_handshake_continuous #(
      .DATA_WIDTH(16*2)
  ) audio_cdc (
      .clk_in(CLK),
      .clk_out(CLK_AUDIO),
      .data_in({audio_l, audio_r}),
      .data_out({audio_l_clk_audio, audio_r_clk_audio})
  );

  always @(posedge CLK_AUDIO) begin
    reg old_clk = 0;

    clk_44100_cnt <= clk_44100_cnt_next;
    if (clk_44100_cnt_next >= DIV_WRAP_V) begin
      clk_44100 <= ~clk_44100;
      clk_44100_cnt <= clk_44100_cnt_next - DIV_WRAP_V;
    end

    AUDIO_CE <= 0;
    old_clk <= clk_44100;
    if(~old_clk & clk_44100) begin
      AUDIO_CE <= 1;
      AUDIO_L <= $signed(audio_l_clk_audio) >>> ~VOLUME_L;
      AUDIO_R <= $signed(audio_r_clk_audio) >>> ~VOLUME_R;
    end
  end

  reg        wr_req = 0;

  reg [BUFFER_WIDTH-1:0] read_addr = 0, write_addr = 0;
  reg   [BUFFER_WIDTH:0] filled_cnt = 0;
  reg              [9:0] played_cnt = 0;   // samples of this sector taken out, 0..587
  initial filled_cnt = 0;
  /* verilator lint_on PROCASSINIT */
  /* verilator lint_on SIMILARNAME */

  // Not SystemVerilog under Quartus: no casts.
  /* verilator lint_off WIDTHTRUNC */   // each value fits
  localparam [BUFFER_WIDTH-1:0] LAST_ADDR = BUFFER_SIZE - 1;
  localparam [BUFFER_WIDTH:0]   REQ1_MAX  = BUFFER_SIZE - SECTOR_SIZE - 8;
  localparam [BUFFER_WIDTH:0]   REQ4_MAX  = BUFFER_SIZE - 4 * SECTOR_SIZE - 8;
  localparam [BUFFER_WIDTH+1:0] RING_CAP  = BUFFER_SIZE;
  /* verilator lint_on WIDTHTRUNC */
  wire [BUFFER_WIDTH-1:0] write_addr_inc = (write_addr == LAST_ADDR) ? {BUFFER_WIDTH{1'b0}} : write_addr + 1'd1;
  wire [BUFFER_WIDTH-1:0] read_addr_inc  = (read_addr  == LAST_ADDR) ? {BUFFER_WIDTH{1'b0}} : read_addr + 1'd1;

  always @(posedge CLK) begin
    reg old_clk = 0;
    reg clk_d1 = 0, clk_d2 = 0;
    reg old_wr = 0, rd_req = 0;

    rd_req <= 0;
    wr_req <= 0;
    CDDA_PLAYED <= 0;
    if(wr_req) write_addr <= write_addr_inc;

    old_wr <= CDDA_WR;
    head_byp      <= wr_req && (write_addr == read_addr);
    head_byp_data <= CDDA_DATA;
    clk_d1 <= clk_44100;
    clk_d2 <= clk_d1;
    if(clk_d2 == clk_d1) old_clk <= clk_d2;

    if(CDDA_FLUSH) begin
      // A write being stored in this cycle is skipped with the rest.
      read_addr  <= wr_req ? write_addr_inc : write_addr;
      filled_cnt <= 0;
      played_cnt <= 0;
      if((clk_d2 == clk_d1) && old_clk && ~clk_d2) begin
        audio_l <= 0;
        audio_r <= 0;
      end
    end
    else begin
      // Counts a write still being stored.
      if(~old_wr && CDDA_WR && ({1'b0, filled_cnt} + {{(BUFFER_WIDTH+1){1'b0}}, wr_req}) < RING_CAP) wr_req <= 1;

      if((clk_d2 == clk_d1) && old_clk && ~clk_d2) begin
        if(filled_cnt == 0) begin
          audio_l <= 0;
          audio_r <= 0;
        end
        else begin
          rd_req <= 1;
          audio_l <= head_q[15:0];
          audio_r <= head_q[31:16];
          read_addr <= read_addr_inc;
        end
      end

      filled_cnt <= filled_cnt + wr_req - rd_req;
      if(rd_req) begin
        if(played_cnt == 10'd587) begin played_cnt <= 0; CDDA_PLAYED <= 1; end
        else played_cnt <= played_cnt + 1'd1;
      end
    end

    // One sector (588) or four (2352), with 8 samples of slack for writes still in the pipeline.
    CDDA_REQ  <= (filled_cnt <= REQ1_MAX);
    CDDA_REQ4 <= (filled_cnt <= REQ4_MAX);
  end

  always @(posedge CLK) read_bank_q <= read_addr[BUFFER_WIDTH-1:11];

  genvar gb;
  generate for (gb = 0; gb < NBANK; gb = gb + 1) begin : g_bank
    reg [31:0] mem [0:2047];
    /* verilator lint_off PROCASSINIT */
    reg [31:0] q = 0;
    /* verilator lint_on PROCASSINIT */
    always @(posedge CLK) begin
      q <= mem[read_addr[10:0]];
      if (wr_req && write_addr[BUFFER_WIDTH-1:11] == gb) mem[write_addr[10:0]] <= CDDA_DATA;
    end
    assign bank_q[gb] = q;
  end endgenerate

/* verilator lint_on IMPLICITSTATIC */

// synthesis translate_off
// LOCAL CHANGE (PC-9821 core): the producer's contract, checked in simulation (proof: tools/formal/check_cdpath_contracts.py).
/* verilator lint_off PROCASSINIT */   // simulation-only checker state, seeded like the ring's own registers
reg        chk_old_wr = 1'b0, chk_wr_taken = 1'b0;
reg [31:0] chk_data_q = 32'd0;
/* verilator lint_on PROCASSINIT */
always @(posedge CLK) begin
  chk_old_wr   <= CDDA_WR;
  chk_data_q   <= CDDA_DATA;
  chk_wr_taken <= ~chk_old_wr && CDDA_WR && !CDDA_FLUSH && ({1'b0, filled_cnt} + {{(BUFFER_WIDTH+1){1'b0}}, wr_req}) < RING_CAP;
  if (~chk_old_wr && CDDA_WR && !CDDA_FLUSH && ({1'b0, filled_cnt} + {{(BUFFER_WIDTH+1){1'b0}}, wr_req}) >= RING_CAP)
    $fatal(1, "cdda %m: a CDDA_WR edge into a full ring (filled %0d of %0d): the producer overran CDDA_REQ/CDDA_REQ4", filled_cnt, RING_CAP);
  if (wr_req && chk_wr_taken && CDDA_DATA !== chk_data_q)
    $fatal(1, "cdda %m: CDDA_DATA changed in the cycle after its write edge (%08h then %08h)", chk_data_q, CDDA_DATA);
  if ({1'b0, filled_cnt} > RING_CAP)
    $fatal(1, "cdda %m: filled_cnt %0d past RING_CAP %0d", filled_cnt, RING_CAP);
  if (played_cnt > 10'd587)
    $fatal(1, "cdda %m: played_cnt %0d past 587", played_cnt);
end
// synthesis translate_on

endmodule
