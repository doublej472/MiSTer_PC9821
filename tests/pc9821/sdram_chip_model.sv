`timescale 1ns/1ps


module sdram_chip_model #(
    parameter integer CAS = 2,
    parameter integer LATENCY = CAS,
    parameter integer T_RP = 2,
    parameter integer T_WR = 2,
    parameter integer REFRESH_INTERVAL = 0,
    parameter integer FREQ_HZ = 0,
    parameter integer GRADE = 7,
    parameter integer CHIP_SEL = 0
) (
    input               clk,
    inout      [15:0]   DQ,
    input      [12:0]   A,
    input      [1:0]    BA,
    input               nRAS,
    input               nCAS,
    input               nWE,
    input               nCS
);
    localparam [2:0] CMD_MRS = 3'b000,
                     CMD_REF = 3'b001,
                     CMD_PRE = 3'b010,
                     CMD_ACT = 3'b011,
                     CMD_WR  = 3'b100,
                     CMD_RD  = 3'b101,
                     CMD_NOP = 3'b111;

    wire       chip_sel = (CHIP_SEL != 0) ? nCS : !nCS;
    wire [2:0] cmd = chip_sel ? {nRAS, nCAS, nWE} : CMD_NOP;

    // AC minimums (ns, -6/-7): AS4C32M16SB datasheet Rev 1.4, Table 16: tRC 60/63, tRFC 60/63, tRCD 18/21, tRP 18/21, tRRD 12/14, tMRD 12/14, tRAS 42/42, tWR 12/14.
    localparam integer DS_TRC  = (GRADE == 6) ? 60 : 63;
    localparam integer DS_TRFC = (GRADE == 6) ? 60 : 63;
    localparam integer DS_TRCD = (GRADE == 6) ? 18 : 21;
    localparam integer DS_TRP  = (GRADE == 6) ? 18 : 21;
    localparam integer DS_TRRD = (GRADE == 6) ? 12 : 14;
    localparam integer DS_TMRD = (GRADE == 6) ? 12 : 14;
    localparam integer DS_TRAS = 42;
    localparam integer DS_TWR  = (GRADE == 6) ? 12 : 14;
    localparam bit     AC_ON   = (FREQ_HZ > 0);
    initial if ((GRADE != 6) && (GRADE != 7))
        $fatal(1, "sdram_chip_model: GRADE is %0d; Table 16 has the -6 and -7 columns only", GRADE);
    function automatic bit ac_ok(input longint cycles, input integer ns);
        ac_ok = (cycles * 64'd1_000_000_000) >= (longint'(ns) * longint'(FREQ_HZ));
    endfunction
    longint now = 0;
    always @(posedge clk) now <= now + 1;
    longint act_at   [0:3];
    longint pre_at   [0:3];
    integer pre_kind [0:3];
    longint act_any  = -64'd1000;
    longint ref_at   = -64'd1000;
    longint mrs_at   = -64'd1000;
    function automatic bit pre_done(input integer b, input longint t);
        if (pre_kind[b] == 0)      pre_done = 1'b1;
        else if (pre_kind[b] == 2) pre_done = ac_ok(t - pre_at[b], DS_TWR + DS_TRP);
        else                       pre_done = ac_ok(t - pre_at[b], DS_TRP);
    endfunction

    wire [1:0] wr_dqm = A[12:11];

    reg [4095:0] seen_bank;
    reg [15:0]   mem [0:33554431];
    reg          mrs_seen = 0;

    reg [12:0] row_a [0:3];
    reg  [3:0] row_v = 4'b0000;

    reg  [4:0] pre_left [0:3];
    localparam [31:0] PRE_TICKS_RD   = (CAS - 1) + T_RP - 1;
    localparam [31:0] PRE_TICKS_WR   = T_WR + T_RP - 1;
    localparam [31:0] PRE_TICKS_PRE  = T_RP - 1;
    integer  p;
    initial begin
        for (p = 0; p < 4; p = p + 1) pre_left[p] = 5'd0;
        for (p = 0; p < 4; p = p + 1) begin
            act_at[p] = -64'd1000; pre_at[p] = -64'd1000; pre_kind[p] = 0;
        end
        ref_gap  = 32'd0;
        ref_seen = 1'b0;
        cbr_seen = 0;
    end

    reg [31:0] ref_gap;
    reg        ref_seen;
    integer    cbr_seen;

    reg      rd_v [0:LATENCY-1];
    reg [15:0] rd_word [0:LATENCY-1];
    integer  i;

    reg [15:0] dq_out_r;
    reg [15:0] bus_data;
    reg        dq_oen_r;

    integer  k;
    reg      any_rd;
    always @* begin
        any_rd = 1'b0;
        for (k = 0; k < LATENCY; k = k + 1) any_rd = any_rd | rd_v[k];
    end
    assign DQ = any_rd ? (rd_v[LATENCY-1] ? rd_word[LATENCY-1] : bus_data) : 16'hZZZZ;

    wire [24:0] key_w = {BA, row_a[BA], A[9:0]};

    always @(posedge clk) begin
        for (i = LATENCY-1; i > 0; i = i - 1) begin
            rd_v[i]    <= rd_v[i-1];
            rd_word[i] <= rd_word[i-1];
        end
        rd_v[0]    <= 1'b0;
        rd_word[0] <= 16'h0000;

        for (i = 0; i < 4; i = i + 1)
            if (pre_left[i] != 5'd0) pre_left[i] <= pre_left[i] - 5'd1;

        if (AC_ON && (cmd != CMD_NOP) && !ac_ok(now - mrs_at, DS_TMRD))
            $fatal(1, "sdram_chip_model%0d: command %b %0d clock(s) after MODE REGISTER SET (tMRD %0d ns)",
                   CHIP_SEL, cmd, now - mrs_at, DS_TMRD);
        if (AC_ON && ((cmd == CMD_ACT) || (cmd == CMD_REF) || (cmd == CMD_MRS)) && !ac_ok(now - ref_at, DS_TRFC))
            $fatal(1, "sdram_chip_model%0d: command %b %0d clock(s) after AUTO REFRESH (tRFC %0d ns)",
                   CHIP_SEL, cmd, now - ref_at, DS_TRFC);

        if (cmd == CMD_ACT) begin
            if (cbr_seen < 2)
                $fatal(1, "sdram_chip_model%0d: ACTIVATE after only %0d init AUTO REFRESH cycles (AS4C32M16SB datasheet Note 11 requires >= 2)",
                       CHIP_SEL, cbr_seen);
            if (!mrs_seen)
                $fatal(1, "sdram_chip_model%0d: ACTIVATE before any MODE REGISTER SET (AS4C32M16SB datasheet Note 11)", CHIP_SEL);
            if (row_v[BA])
                $fatal(1, "sdram_chip_model: ACTIVATE to bank %0d whose row is still open (a precharge was skipped)", BA);
            if (!AC_ON && (pre_left[BA] != 5'd0))
                $fatal(1, "sdram_chip_model: ACTIVATE to bank %0d %0d cycle(s) before its precharge completed (tRP violated)",
                       BA, pre_left[BA]);
            if (AC_ON && !pre_done(BA, now))
                $fatal(1, "sdram_chip_model%0d: ACTIVATE to bank %0d before its precharge completed (tRP %0d ns from the precharge's start)",
                       CHIP_SEL, BA, DS_TRP);
            if (AC_ON && !ac_ok(now - act_at[BA], DS_TRC))
                $fatal(1, "sdram_chip_model%0d: ACTIVATE to bank %0d %0d clock(s) after its previous ACTIVATE (tRC %0d ns)",
                       CHIP_SEL, BA, now - act_at[BA], DS_TRC);
            if (AC_ON && !ac_ok(now - act_any, DS_TRRD))
                $fatal(1, "sdram_chip_model%0d: ACTIVATE %0d clock(s) after another bank's ACTIVATE (tRRD %0d ns)",
                       CHIP_SEL, now - act_any, DS_TRRD);
            seen_bank[BA] <= 1'b1;
            row_a[BA]     <= A;
            row_v[BA]     <= 1'b1;
            act_at[BA]    = now;
            act_any       = now;
        end else if (cmd == CMD_PRE) begin
            for (i = 0; i < 4; i = i + 1)
                if (A[10] || (BA == i[1:0])) begin
                    if (AC_ON && row_v[i] && !ac_ok(now - act_at[i], DS_TRAS))
                        $fatal(1, "sdram_chip_model%0d: PRECHARGE of bank %0d %0d clock(s) after its ACTIVATE (tRAS %0d ns)",
                               CHIP_SEL, i, now - act_at[i], DS_TRAS);
                    pre_at[i] = now; pre_kind[i] = 1;
                end
            if (A[10]) begin
                row_v <= 4'b0000;
                for (i = 0; i < 4; i = i + 1) pre_left[i] <= PRE_TICKS_PRE[4:0];
            end else begin
                row_v[BA]    <= 1'b0;
                pre_left[BA] <= PRE_TICKS_PRE[4:0];
            end
        end else if (cmd == CMD_WR) begin
            if (!row_v[BA])
                $fatal(1, "sdram_chip_model%0d: WRITE to bank %0d, which has no open row", CHIP_SEL, BA);
            if (AC_ON && !ac_ok(now - act_at[BA], DS_TRCD))
                $fatal(1, "sdram_chip_model%0d: WRITE to bank %0d %0d clock(s) after its ACTIVATE (tRCD %0d ns)",
                       CHIP_SEL, BA, now - act_at[BA], DS_TRCD);
            if (any_rd)
                $fatal(1, "sdram_chip_model%0d: WRITE while this chip still drives (or will drive) read data on DQ (bus contention)",
                       CHIP_SEL);
            mem[key_w] <= {wr_dqm[1] ? mem[key_w][15:8] : DQ[15:8],
                           wr_dqm[0] ? mem[key_w][7:0]  : DQ[7:0]};
            if (A[10]) begin
                if (AC_ON && !ac_ok(now - act_at[BA], DS_TRAS - DS_TWR))
                    $fatal(1, "sdram_chip_model%0d: WRITE with auto-precharge to bank %0d %0d clock(s) after its ACTIVATE: the precharge would begin tWR (%0d ns) later, inside tRAS (%0d ns)",
                           CHIP_SEL, BA, now - act_at[BA], DS_TWR, DS_TRAS);
                row_v[BA]    <= 1'b0;
                pre_left[BA] <= PRE_TICKS_WR[4:0];
                pre_at[BA] = now; pre_kind[BA] = 2;
            end
        end else if (cmd == CMD_RD) begin
            if (!row_v[BA])
                $fatal(1, "sdram_chip_model%0d: READ of bank %0d, which has no open row", CHIP_SEL, BA);
            if (AC_ON && !ac_ok(now - act_at[BA], DS_TRCD))
                $fatal(1, "sdram_chip_model%0d: READ of bank %0d %0d clock(s) after its ACTIVATE (tRCD %0d ns)",
                       CHIP_SEL, BA, now - act_at[BA], DS_TRCD);
            rd_v[0]    <= 1'b1;
            rd_word[0] <= mem[key_w];
            if (A[10]) begin
                if (AC_ON && !ac_ok(now + 1 - act_at[BA], DS_TRAS))
                    $fatal(1, "sdram_chip_model%0d: READ with auto-precharge of bank %0d %0d clock(s) after its ACTIVATE: the precharge would begin inside tRAS (%0d ns)",
                           CHIP_SEL, BA, now - act_at[BA], DS_TRAS);
                row_v[BA]    <= 1'b0;
                pre_left[BA] <= PRE_TICKS_RD[4:0];
                pre_at[BA] = now + 1; pre_kind[BA] = 1;
            end
        end else if (cmd == CMD_MRS) begin
            if (row_v != 4'b0000)
                $fatal(1, "sdram_chip_model%0d: MODE REGISTER SET while bank(s) %b are open", CHIP_SEL, row_v);
            for (i = 0; i < 4; i = i + 1)
                if (AC_ON && !pre_done(i, now))
                    $fatal(1, "sdram_chip_model%0d: MODE REGISTER SET before bank %0d's precharge completed (tRP)", CHIP_SEL, i);
            mrs_seen <= 1'b1;
            mrs_at   = now;
        end else if (cmd == CMD_REF) begin
            if (row_v != 4'b0000)
                $fatal(1, "sdram_chip_model%0d: AUTO REFRESH while bank(s) %b are open", CHIP_SEL, row_v);
            for (i = 0; i < 4; i = i + 1)
                if (AC_ON && !pre_done(i, now))
                    $fatal(1, "sdram_chip_model%0d: AUTO REFRESH before bank %0d's precharge completed (tRP %0d ns)",
                           CHIP_SEL, i, DS_TRP);
            ref_at = now;
        end

        if (cmd == CMD_REF) begin
            if (ref_seen && (REFRESH_INTERVAL > 0) && (ref_gap > REFRESH_INTERVAL))
                $fatal(1, "sdram_chip_model: %0d cycles since the last AutoRefresh (limit %0d): a pending refresh was dropped or starved",
                       ref_gap, REFRESH_INTERVAL);
            ref_seen  <= 1'b1;
            ref_gap   <= 32'd1;
            cbr_seen  <= cbr_seen + 1;
        end else if (ref_seen) begin
            if ((REFRESH_INTERVAL > 0) && (ref_gap > REFRESH_INTERVAL))
                $fatal(1, "sdram_chip_model: %0d cycles since the last AutoRefresh (limit %0d): refresh starved",
                       ref_gap, REFRESH_INTERVAL);
            ref_gap <= ref_gap + 32'd1;
        end

        if (rd_v[LATENCY-1]) bus_data <= rd_word[LATENCY-1];
    end
endmodule
