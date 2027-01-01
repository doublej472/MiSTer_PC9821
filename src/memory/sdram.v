// SDRAM controller for x16 MiSTer modules of 32, 64 or 128 MB -- nand2mario
// Four round-robin requesters; port 0 alone can also write a two-word pair, or a gather session of up to GATHER_K
// partial stores to one row. Supported x16 parts meet -7 limits (tRCD/tRP 21, tRC 68, tWR 15, tRAS 42 ns).
//
// Port-group contract:
//   1. Clock / reset: single clock `clk` at `SYS_CLOCK_HZ` Hz. Active-low synchronous `resetn` runs the full
//      200 us power-up and dual-chip init sequence (clock loss only). Active-high synchronous `warm_reset`
//      latches `drop <= resetn && (warm_reset || (drop && ((state != IDLE) || pnd_valid)))`: it drains any
//      in-flight request and reserved pre-ACT row while keeping SDRAM contents and refresh running, and
//      `drop` persists after `warm_reset` deasserts until `state == IDLE && !pnd_valid`, blocking new accepts
//      and suppressing `readyN`/`resp_validN`/`burst_doneN` until the drain completes. Power-up exception:
//      `busy_buf`, `busy_r`, `dq_oen`, `cmd` (NOP), `a`/`dqm_a` (DQM high), and `nce_r` hold power-up values
//      on internal regs from configuration until the first clock.
//   2. Handshake: `validN`/`readyN` hold contract per port N in 0..3 — the requester holds `validN` and its
//      request payload (`wrN`, `addrN`, `dinN`, `beN`, `burst_cntN`, plus `din0_hi`/`gath0`/`gath0_extra` on
//      port 0) unchanged until the 1-cycle `readyN` accept pulse. `nce` inhibits new accepts (including
//      `pnd_take` and pre-ACT) and new AUTO REFRESH launches in `IDLE` while allowing any already in-flight
//      access or refresh to finish. `refresh_allowed` gates AUTO REFRESH in `IDLE` (must not stay low long
//      enough to violate `tREFI = 64 ms / 8192 = 7.8125 us`). `busy` is `1` during power-up/init and while any
//      request or refresh is in flight (`0` in `IDLE`), except under `nce`: `nce_r` registers `nce` by 1 cycle
//      and `busy = ~nce_r ? busy_buf : busy_r` freezes `busy` at its 1-cycle-registered pre-`nce` copy while
//      `nce_r == 1`; `busy == 0` is therefore NOT an accept enable (e.g. `nce`, `warm_reset`/`drop`, or a due
//      refresh can still block accepts).
//   3. Latency / mode asymmetry: `readyN` pulses on accept (1 cycle), not completion. `resp_validN` (1 cycle,
//      with `doutN` valid in that cycle only) and `burst_doneN` (1 cycle, coincident with the final beat's
//      `resp_validN`) fire on reads only; writes produce neither. Exact read latency from the `readyN` accept
//      cycle to the first `resp_validN` beat is `rd_cas0 + CAS + 4` cycles for a normal `IDLE -> ACT -> READ`
//      accept (where `rd_cas0 = T_RCD + ((RD_GUARD && seg_halfs == 2) ? RD_SHIFT2 : 0)`), or
//      `(rd_cas0 - (pnd_age + 1)) + CAS + 4` cycles for a pre-ACT reserved `pnd_take` (`CAS + 4` when
//      `pnd_age + 1 >= T_RCD + rd_shift`); subsequent beats within a row arrive every 2 cycles (so an in-row
//      N-dword burst finishes `2*(N-1)` cycles after beat 0), and a row-crossing split read adds
//      `rd_cas0_2 + CAS + 2` extra cycles between row 1's last beat and row 2's first beat (gap
//      `rd_cas0_2 + CAS + 4` instead of 2). Port 0 alone supports 2-word full-be writes (`wr0 && !gath0 &&
//      burst_cnt0 == 2`, which requires `be0 == 4'hF`, checked by sim-only `$fatal`; any other non-gather
//      `burst_cnt0` writes 1 dword) and single-row gather-RMW (`gath0 == 1`, which requires `wr0 == 1` and
//      `1 <= burst_cnt0 <= GATHER_K`, with `0` fatal unlike reads; when `ADQM == 0`, no later gather entry may
//      merge a partial half already touched by an earlier entry in the same session, all checked by sim-only
//      `$fatal`); ports 1..3 execute single-word writes regardless of `burst_cntN`. Port 3 carries a bounded
//      starvation deadline (`SB_WAIT_MAX = 3` accepts).
//   4. Packing / valid ranges: `0 < SYS_CLOCK_HZ <= 133_000_000` (elaboration-guarded along with timing-shape
//      and LFSR feasibility: `T_RAS_WR_I <= T_RCD_I + 1`, `T_RAS_I <= T_RCD_I + 4`,
//      `T_RCD_I + T_DAL_I + 2 - EXIT_TRIM >= T_RC_I`, `T_RP_I <= CAS_I + 2`, `RST_TERM < 32767`),
//      `1 <= GATHER_K <= 8`, `DBG_CL in {0, 2, 3}`, `DBG_TRCD_TRP >= 0`, `GENT_W == 63`, `GATH_EXTRA_W == 441`
//      (all elaboration-guarded), and boolean (`1'b0`/`1'b1`) `ADQM`, `FAST_GRADE`, `DQ_IN_DDIO`, `OUT_DDIO`.
//      `sdram_size` selects geometry (1/2/3 = 32/64/128 MB; 0 = 32 MB). `addrN` is a 27-bit byte address
//      (`[1:0]` ignored) within the selected capacity; 32-bit words are little-endian across two 16-bit SDRAM
//      halves (`[15:0]` low half, `[31:16]` high half); for non-gather requests `burst_cntN == 0` acts as 1
//      dword (reads 1..15 dwords; gather writes require `1 <= burst_cnt0 <= GATHER_K`, `be0 == 4'hF` for
//      2-word non-gather writes). `gath0_extra` packs 7 x 63-bit slots `{addr[26:0], din[31:0], be[3:0]}`
//      (entries 1..GATHER_K-1), all in entry 0's physical row.

`timescale 1ns / 1ps
`default_nettype none

module sdram
#(
    parameter         SYS_CLOCK_HZ = 0,
    // 1: the byte mask rides A[12:11] (XSDS DQM wiring). 0: a partial store is a read-modify-write.
    parameter         ADQM = 1'b0,
    parameter         FAST_GRADE = 1'b0,  // 1: -6 speed grade, 0: -7
    // the most entries one gather session carries (1..GATHER_MAX)
    parameter integer GATHER_K = 4,
    // DQ_IN_DDIO and OUT_DDIO, 1: instantiated I/O cells; 0: fabric registers the fitter packs, which crashes Quartus
    // 17.0.2 on some netlists (keep instantiated altddio_in/out cells on shipping fits).
    parameter         DQ_IN_DDIO = 1'b0,
    parameter         OUT_DDIO = 1'b0,
    // Measurement builds only: forced CAS latency and tRCD/tRP cycles; 0 = derived.
    parameter integer DBG_CL = 0,
    parameter integer DBG_TRCD_TRP = 0,
    // Gather-entry layout (must match sdram_pkg::GENT_W / sdram_pkg::GATH_EXTRA_W).
    parameter integer GENT_W = 63,
    parameter integer GATH_EXTRA_W = 441
)
(
    inout      wire [15:0] SDRAM_DQ,
    output     wire [12:0] SDRAM_A,
    output     wire [1:0]  SDRAM_DQM,
    output     wire [1:0]  SDRAM_BA,
    output            wire SDRAM_nWE,
    output            wire SDRAM_nRAS,
    output            wire SDRAM_nCAS,
    output            wire SDRAM_nCS,
    output            wire SDRAM_CKE,

    input             wire clk,
    input             wire resetn,         // the clock was lost: full power-up sequence (AS4C32M16SB Rev 1.4, Note 11)
    input             wire warm_reset,     // drop the requesters' work, keep the SDRAM running
    input             wire nce,            // 1: accept no request and no refresh
    input             wire refresh_allowed,
    output            wire busy,
    input       wire [1:0] sdram_size,    // 1/2/3 = 32/64/128 MB; 0 = 32 MB geometry

    // A request and its payload are held until the one-cycle ready.
    input             wire valid0,
    output            wire ready0,
    input             wire wr0,          // 1: write, 0: read
    input      wire [26:0] addr0,        // [1:0] ignored
    input      wire [31:0] din0,
    input      wire [31:0] din0_hi,      // word 1 of the two-word write
    // gath0: burst_cnt0 partial stores to one row. Entry 0 is addr0/din0/be0; the others follow in gath0_extra,
    // {addr[26:0], din[31:0], be[3:0]} each.
    input             wire gath0,
    input      wire [GATH_EXTRA_W-1:0] gath0_extra,   // (GATHER_MAX - 1) x GENT_W
    output     wire [31:0] dout0,        // valid in the resp_valid0 cycle only
    input       wire [3:0] be0,
    output            wire resp_valid0,
    input       wire [3:0] burst_cnt0,   // dwords; a read takes up to 15
    output            wire burst_done0,

    input             wire valid1,
    output            wire ready1,
    input             wire wr1,
    input      wire [26:0] addr1,
    input      wire [31:0] din1,
    output     wire [31:0] dout1,
    input       wire [3:0] be1,
    output            wire resp_valid1,
    input       wire [3:0] burst_cnt1,
    output            wire burst_done1,

    input             wire valid2,
    output            wire ready2,
    input             wire wr2,
    input      wire [26:0] addr2,
    input      wire [31:0] din2,
    output     wire [31:0] dout2,
    input       wire [3:0] be2,
    output            wire resp_valid2,
    input       wire [3:0] burst_cnt2,
    output            wire burst_done2,

    // Port 3: requester with bounded starvation deadline (SB_WAIT_MAX = 3)
    input             wire valid3,
    output            wire ready3,
    input             wire wr3,
    input      wire [26:0] addr3,
    input      wire [31:0] din3,
    output     wire [31:0] dout3,
    input       wire [3:0] be3,
    output            wire resp_valid3,
    input       wire [3:0] burst_cnt3,
    output            wire burst_done3
);

  localparam integer GATHER_MAX = 8;

  generate
    if (SYS_CLOCK_HZ <= 0) begin : g_bad_sys_clock_hz
      sdram_requires_sys_clock_hz_gt_0 bad_sys_clock_hz ();
    end
    if ((GATHER_K < 1) || (GATHER_K > GATHER_MAX)) begin : g_bad_gather_k
      sdram_requires_gather_k_in_1_to_8 bad_gather_k ();
    end
    if ((DBG_CL != 0) && (DBG_CL != 2) && (DBG_CL != 3)) begin : g_bad_dbg_cl
      sdram_requires_dbg_cl_0_2_or_3 bad_dbg_cl ();
    end
    if (DBG_TRCD_TRP < 0) begin : g_bad_dbg_trcd_trp
      sdram_requires_dbg_trcd_trp_ge_0 bad_dbg_trcd_trp ();
    end
    if (GENT_W != (27 + 32 + 4)) begin : g_bad_gent_w
      sdram_requires_gent_w_eq_63 bad_gent_w ();
    end
    if (GATH_EXTRA_W != ((GATHER_MAX - 1) * GENT_W)) begin : g_bad_gath_extra_w
      sdram_requires_gath_extra_w_eq_441 bad_gath_extra_w ();
    end
  endgenerate

  function integer ns_to_cycles;
    input integer ns;
    integer prod;
    begin
      prod = ns * ((SYS_CLOCK_HZ + 999) / 1000);
      ns_to_cycles = (prod + 1_000_000 - 1) / 1_000_000;
      if (ns_to_cycles < 1)
        ns_to_cycles = 1;
    end
  endfunction

  // -6: AS4C32M16SB datasheet Rev 1.4, Table 16. -7: slowest supported x16 SDRAM limits.
  localparam integer T_RP_NS = FAST_GRADE ? 18 : 21;
  localparam integer T_RCD_NS = FAST_GRADE ? 18 : 21;
  localparam integer T_RC_NS = FAST_GRADE ? 60 : 68;
  localparam integer T_WR_NS = FAST_GRADE ? 12 : 15;
  // tRAS and the part's own tWR (Table 16): the earliest an auto-precharge may begin after a write, so T_WR_NS's 15
  // ns must not be used here (auto-precharge still requires tRAS from ACT).
  localparam integer T_RAS_NS   = 42;
  localparam integer T_WR_DS_NS = FAST_GRADE ? 12 : 14;

  // CL2's shortest clock is 10 ns (Table 16); at 100 MHz CL2 failed on DE10-Nano hardware, so use CL3 >= 100 MHz.
  localparam integer CAS_I   = (DBG_CL != 0) ? DBG_CL : (SYS_CLOCK_HZ < 100_000_000) ? 2 : 3;
  localparam integer T_WR_I  = ns_to_cycles(T_WR_NS);
  localparam integer T_MRD_I = 2;
  localparam integer T_RP_I  = (DBG_TRCD_TRP != 0) ? DBG_TRCD_TRP : ns_to_cycles(T_RP_NS);
  localparam integer T_RCD_I = (DBG_TRCD_TRP != 0) ? DBG_TRCD_TRP : ns_to_cycles(T_RCD_NS);
  localparam integer T_RC_I  = ns_to_cycles(T_RC_NS);
  localparam integer T_DAL_I = T_WR_I + T_RP_I;

  // tRAS guards. An auto-precharge begins one clock after its READ, or tWR after its WRITE data, and must not begin
  // inside tRAS of the ACT. RD_SHIFTn and WR_SHIFT1 delay an access of n halves (or a one-half write) that would.
  localparam integer T_RAS_I    = ns_to_cycles(T_RAS_NS);
  localparam integer T_RAS_WR_I = ns_to_cycles(T_RAS_NS - T_WR_DS_NS);
  localparam integer RD_SHIFT1  = (T_RAS_I > T_RCD_I + 1) ? (T_RAS_I - T_RCD_I - 1) : 0;
  localparam integer RD_SHIFT2  = (T_RAS_I > T_RCD_I + 2) ? (T_RAS_I - T_RCD_I - 2) : 0;
  localparam integer WR_SHIFT1  = (T_RAS_WR_I > T_RCD_I) ? (T_RAS_WR_I - T_RCD_I) : 0;
  localparam         RD_GUARD   = (RD_SHIFT2 != 0);

  // EXIT_TRIM leaves a write state one clock early, so the next ACT lands exactly tDAL after the last WRITE. A
  // refresh issues one clock sooner than an ACT, so rp_hold holds it. Off where the DQ release or tRC would not fit.
  localparam integer EXIT_TRIM  = ((T_DAL_I >= 3) && (T_RCD_I + T_DAL_I + 1 >= T_RC_I)) ? 1 : 0;
  // Extra clocks before a split write's second ACT, where tRCD + tDAL + 1 falls short of tRC.
  localparam integer SPLIT_ACT_WAIT = (T_RCD_I + T_DAL_I + 1 < T_RC_I) ? (T_RC_I - T_RCD_I - T_DAL_I - 1) : 0;

  // Every value fits 4 bits (the largest: tRC, 10 clocks at 133 MHz), so the WIDTHEXPAND waivers below are exact.
  localparam [3:0] CAS   = CAS_I[3:0];
  localparam [3:0] T_MRD = T_MRD_I[3:0];
  localparam [3:0] T_RP  = T_RP_I[3:0];
  localparam [3:0] T_RCD = T_RCD_I[3:0];
  localparam [3:0] T_RC  = T_RC_I[3:0];

  generate
    if (SYS_CLOCK_HZ > 133_000_000) begin : gen_freq_check
      sdram_requires_sys_clock_hz_le_133mhz freq_check ();
    end
    // The shapes the guards assume safe: a two-half write and a four-half read segment.
    // FAST_GRADE=1 at 101-111 MHz has T_RCD=2 and T_RAS_WR=4, failing elaboration here.
    if ((T_RAS_WR_I > T_RCD_I + 1) || (T_RAS_I > T_RCD_I + 4)) begin : gen_tras_check
      sdram_tRAS_unsupported_for_clock_and_grade tras_check ();
    end
    // tRC between a store's ACT and the next one.
    if (T_RCD_I + T_DAL_I + 2 - EXIT_TRIM < T_RC_I) begin : gen_trc_check
      sdram_store_exit_breaks_trc trc_check ();
    end
    // A read's exits start the next row command CAS + 3 clocks after its last READ without checking tRP.
    if (T_RP_I > CAS_I + 2) begin : gen_rp_check
      sdram_trp_exceeds_cas_plus_2 rp_check ();
    end
  endgenerate

  /* verilator lint_off PROCASSINIT */   // no reset arm: must power up busy, or a request
  // is accepted before the 200 us initialisation.
  reg busy_buf = 1'b1;
  reg nce_r    = 1'b0;
  reg busy_r   = 1'b1;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) nce_r <= nce;
  always @(posedge clk) busy_r <= busy;
  assign busy = ~nce_r ? busy_buf : busy_r;

  /* verilator lint_off PROCASSINIT */   // power-up value: DQ released
  reg        dq_oen = 1'b1;   // 1: Hi-Z
  /* verilator lint_on PROCASSINIT */
  reg [15:0] dq_out;
  wire [15:0] dq_in = SDRAM_DQ;

  // The only register that reads the DQ pins, so the capture sits in the I/O cell. The SDC names it
  // (tools/profile/profile_gen.py, render_sdc).
  wire [15:0] dq_r;
  generate if (DQ_IN_DDIO) begin : g_dq_ddio
`ifdef VERILATOR
    reg [15:0] dq_cap_h;
    always @(posedge clk) dq_cap_h <= dq_in;
    assign dq_r = dq_cap_h;
`else
    /* the falling-edge half has no reader; the SDC cuts its input path */
    altddio_in #(
        .intended_device_family("Cyclone V"),
        .invert_input_clocks("OFF"),
        .lpm_hint("UNUSED"),
        .lpm_type("altddio_in"),
        .power_up_high("OFF"),
        .width(16)
    ) dq_cap (
        .datain(dq_in), .inclock(clk), .dataout_h(dq_r), .dataout_l(),
        .aclr(1'b0), .aset(1'b0), .inclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );
`endif
  end else begin : g_dq_ff
    reg [15:0] dq_r_ff;
    always @(posedge clk) dq_r_ff <= dq_in;
    assign dq_r = dq_r_ff;
  end endgenerate

  // cmd must power up as NOP: 3'b000 is a Mode Register Set, and the pins carry it from configuration until the first
  // clock.
  /* verilator lint_off PROCASSINIT */   // power-up values (AS4C32M16SB Rev 1.4 Note 11: DQM high through 200 us wait)
  reg [2:0]  cmd = 3'b111;   // NOP
  reg [12:0] a = 13'h1800;
  // A twin of a[12:11] for the DQM pins: every full-width write of `a` goes through ax(). Keep it: one register
  // driving both pin groups crashes Quartus 17.0.2's fitter.
  (* dont_merge *) reg [1:0] dqm_a = 2'b11;
  /* verilator lint_on PROCASSINIT */
  function [14:0] ax(input [12:0] v);
    ax = {v[12:11], v};
  endfunction
  reg [1:0]  sd_ba;
  reg        sd_ncs;
`ifdef VERILATOR
  always @(posedge clk)
    if (dqm_a !== a[12:11])
      $fatal(1, "sdram: dqm_a %b != a[12:11] %b (the DQM twin must equal it every cycle)",
             dqm_a, a[12:11]);
`endif

  reg [3:0] ready_pulse;
  assign ready0 = ready_pulse[0];
  assign ready1 = ready_pulse[1];
  assign ready2 = ready_pulse[2];
  assign ready3 = ready_pulse[3];

  reg  [31:0] dout_word;             // the last completed word, for every port
  reg   [3:0] resp_valid_q;

  assign resp_valid0 = resp_valid_q[0];
  assign resp_valid1 = resp_valid_q[1];
  assign resp_valid2 = resp_valid_q[2];
  assign resp_valid3 = resp_valid_q[3];

  assign dout0  = dout_word;
  assign dout1  = dout_word;
  assign dout2  = dout_word;
  assign dout3  = dout_word;

  reg burst_done_pulse;
  assign burst_done0 = (req_id_buf == 2'd0) ? burst_done_pulse : 1'b0;
  assign burst_done1 = (req_id_buf == 2'd1) ? burst_done_pulse : 1'b0;
  assign burst_done2 = (req_id_buf == 2'd2) ? burst_done_pulse : 1'b0;
  assign burst_done3 = (req_id_buf == 2'd3) ? burst_done_pulse : 1'b0;

  reg [3:0] state;
  localparam INIT     = 4'd0;
  localparam CONFIG   = 4'd1;
  localparam IDLE     = 4'd2;
  localparam ACT      = 4'd3;
  localparam READ     = 4'd4;
  localparam RMW_READ = 4'd5;
  localparam WRITE    = 4'd6;
  localparam REFRESH  = 4'd7;
  localparam RMW_ACT  = 4'd8;
  localparam WRITE_BURST = 4'd9;   // port 0's two-word write
  localparam WRITE_BURST_ACT= 4'd10;  // its second row
  localparam GATH_RD = 4'd11;      // gather session: the half reads, row left open
  localparam GATH_WR = 4'd12;      // the merged half writes

  // RAS# CAS# WE#
  localparam CMD_SetModeReg  = 3'b000;
  localparam CMD_AutoRefresh = 3'b001;
  localparam CMD_PreCharge   = 3'b010;
  localparam CMD_BankActivate= 3'b011;
  localparam CMD_Write       = 3'b100;
  localparam CMD_Read        = 3'b101;
  localparam CMD_NOP         = 3'b111;

  localparam [2:0] BURST_LEN   = 3'b000;   // 1
  localparam       BURST_MODE  = 1'b0;     // sequential
  localparam [10:0] MODE_REG   = {4'b0000, CAS[2:0], BURST_MODE, BURST_LEN};

  // tREFI = 64 ms / 8192 rows. The target sits below it by the longest wait from the counter expiring to REFRESH on
  // the pins: a 15-dword read split after its first dword (including RD_SHIFT2 when active), or a gather session
  // (tb_pc9821_sdram_strict).
  localparam integer REFRESH_DELAY_READS = 3 + (T_RCD_I + RD_SHIFT2 + CAS_I + 2*1 - 1)
                                        + (T_RCD_I + CAS_I + 2*14 - 1) + 2 + 4;
  localparam integer REFRESH_DELAY_GATH = T_RCD_I + CAS_I + 4*GATHER_K + T_DAL_I + 1;
  localparam integer REFRESH_DELAY  = (REFRESH_DELAY_GATH > REFRESH_DELAY_READS)
                                        ? REFRESH_DELAY_GATH : REFRESH_DELAY_READS;
  localparam integer REFRESH_RAW    = (SYS_CLOCK_HZ/1000) * 64 / 8192;
  localparam integer REFRESH_TARGET = REFRESH_RAW - REFRESH_DELAY;
  // A slow test clock has fewer cycles in tREFI than the margin.
  localparam integer REFRESH_CYCLES = (REFRESH_TARGET < 1) ? REFRESH_RAW : REFRESH_TARGET;
  localparam integer REFRESH_CNT_W = (REFRESH_CYCLES < 2) ? 1 : $clog2(REFRESH_CYCLES + 1);

  reg cfg_now;
  reg [3:0] cfg_cbr;         // init refreshes issued to this chip

  reg [4:0]  cycle;             // clocks since the ACT (saturates)
  /* verilator lint_off UNUSEDSIGNAL */   // only [25:2] are read
  reg [26:0] addr_buf;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [31:0] din_buf;
  reg [31:0] din_hi_buf;
  reg [3:0]  be_buf;
  reg [1:0]  req_id_buf;
  reg        req_wr_buf;
  reg [3:0]  burst_buf;
  reg        wr_split;          // the pair starts in the row's last column
  reg        wr_second;         // writing the pair's second row
  reg [2:0]  wr_seg_h;          // halves in the current row segment
  // Port 0 only: the other ports have no second payload word, so any count writes one word there.
  wire [3:0] ef_wr_burst = ((req_id_buf == 2'd0) && !req_gath_buf && (burst_buf == 4'd2)) ? 4'd2 : 4'd1;
  reg        req_gath_buf;
  reg        req_large_buf;
  reg        req_chip_buf;
  reg        init_chip;

  // Pre-ACT: the next read's row opens while a read drains.
  reg        pnd_valid;         // a row is open for the request latched below
  reg        pnd_go;            // issue that ACT this cycle
  reg  [1:0] pnd_id;
  reg [26:0] pnd_addr;
  reg        pnd_chip;
  reg        pnd_large;
  reg  [4:0] pnd_age;           // clocks since the pre-ACT
  // Latched from the request at the reservation; asserted unchanged at the take (pnd_take_contract).
  reg  [3:0] pnd_burst;
  // synthesis translate_off
  reg  [3:0] pb_burst_chk;      // simulation check
  reg        pnd_take_d;
  // synthesis translate_on

  reg [REFRESH_CNT_W-1:0] refresh_cnt;
  reg        need_refresh;

  // Read pipeline, in 16-bit halves
  reg [4:0]  rd_total_halfs;
  reg [4:0]  rd_seg_halfs;      // halves in the burst's first row
  reg        rd_row2;           // the second row is open
  reg [4:0]  rd_issued;
  reg [4:0]  rd_received;
  reg [8:0]  rd_col_base;
  // `cycle` at the first CAS: T_RCD, or later for a reserved row
  reg [4:0]  rd_cas0;
  reg [15:0] rd_lo16;
  reg [1:0]  rmw_issued;
  reg [1:0]  rmw_received;
  reg [1:0]  rmw_total_reads;
  reg [1:0]  rmw_read_halfs;
  reg [31:0] rmw_old_data;
  reg [1:0]  wr_halfs;          // {high, low}

  // Gather session: read slot s is the s-th partly enabled half, write slot s the s-th touched half, low half first.
  reg  [8:0] gk_col  [0:GATHER_MAX-1];
  reg [31:0] gk_din  [0:GATHER_MAX-1];
  reg  [3:0] gk_be   [0:GATHER_MAX-1];
  reg [31:0] gk_old  [0:GATHER_MAX-1];
  reg  [5:0] gk_ri, gk_rc;        // read slots issued / captured
  reg  [5:0] gk_wc;               // clocks in the write phase
  reg  [3:0] gk_rmap [0:2*GATHER_MAX-1];   // {entry[2:0], half}
  reg  [3:0] gk_wmap [0:2*GATHER_MAX-1];
  reg  [5:0] gk_rtot, gk_wtot;
  // the maps are formed the cycle after the accept (registered to break accept-to-pin timing)
  reg        gk_map_d;
  // set by a trimmed write exit (EXIT_TRIM) or where tRCD + tDAL + 1 < tRC (SPLIT_ACT_WAIT)
  reg        rp_hold;
  // synthesis translate_off
  reg  [3:0] gk_rmap_chk [0:2*GATHER_MAX-1];
  reg  [3:0] gk_wmap_chk [0:2*GATHER_MAX-1];
  reg  [5:0] gk_rtot_chk, gk_wtot_chk;
  // synthesis translate_on

  // The merged word per entry: the read halves with the enabled bytes replaced.
  wire [31:0] gk_mword [0:GATHER_MAX-1];
  generate
    genvar gme;
    for (gme = 0; gme < GATHER_MAX; gme = gme + 1) begin : gen_gk_mword
      if (gme < GATHER_K) begin : gen_live
        assign gk_mword[gme] = {
            gk_be[gme][3] ? gk_din[gme][31:24] : gk_old[gme][31:24],
            gk_be[gme][2] ? gk_din[gme][23:16] : gk_old[gme][23:16],
            gk_be[gme][1] ? gk_din[gme][15:8]  : gk_old[gme][15:8],
            gk_be[gme][0] ? gk_din[gme][7:0]   : gk_old[gme][7:0]};
      end else begin : gen_pad
        assign gk_mword[gme] = 32'd0;
      end
    end
  endgenerate
  wire  [3:0] gk_ws    = gk_wmap[gk_wc[3:0]];
  wire  [2:0] gk_ws_e  = gk_ws[3:1];
  wire        gk_ws_h  = gk_ws[0];
  wire [15:0] gk_wdat  = gk_ws_h ? gk_mword[gk_ws_e][31:16] : gk_mword[gk_ws_e][15:0];

  // ADQM: each slot is one masked write of the entry's own half; nothing is read.
  wire [2:0]  gk_ws_gi  = gk_ws_e;
  wire [15:0] gk_gd_dat  = gk_ws_h ? gk_din[gk_ws_gi][31:16] : gk_din[gk_ws_gi][15:0];
  wire [1:0]  gk_gd_mask = gk_ws_h ? {~gk_be[gk_ws_gi][3], ~gk_be[gk_ws_gi][2]}
                                   : {~gk_be[gk_ws_gi][1], ~gk_be[gk_ws_gi][0]};

  // The first merged write: T_RCD if nothing was read, else once the last read has left the DQ bus. Write j needs
  // capture j, which lands j clocks later too.
  wire  [5:0] gk_w0 = (gk_rtot == 6'd0) ? ({2'b0, T_RCD} + ((!ADQM && (gk_wtot == 6'd1)) ? WR_SHIFT1[5:0] : 6'd0))
                      : {2'b0, T_RCD} + {2'b0, CAS} + ((gk_rtot > 6'd3) ? gk_rtot : 6'd3);
  wire        gk_on = (state == GATH_RD) || (state == GATH_WR);

  // The next write slot's fields, one cycle early; not gk_wdat, which a read can change.
  wire  [5:0] gk_wn    = (state == GATH_WR) ? (gk_wc + 6'd1) : 6'd0;
  wire  [3:0] gk_wn_m  = gk_wmap[gk_wn[3:0]];
  wire  [2:0] gk_wn_gi = gk_wn_m[3:1];
  wire  [8:0] gk_wn_col = gk_col[gk_wn_m[3:1]];
  reg  [15:0] gk_la_dat;
  reg   [1:0] gk_la_mask;
  reg   [9:0] gk_la_col16;
  reg         gk_la_last;         // the session's last write
  always @(posedge clk) begin
    gk_la_dat   <= gk_wn_m[0] ? gk_din[gk_wn_gi][31:16] : gk_din[gk_wn_gi][15:0];
    gk_la_mask  <= gk_wn_m[0] ? {~gk_be[gk_wn_gi][3], ~gk_be[gk_wn_gi][2]}
                              : {~gk_be[gk_wn_gi][1], ~gk_be[gk_wn_gi][0]};
    gk_la_col16 <= {req_large_buf ? gk_wn_col : {1'b0, gk_wn_col[7:0]}, gk_wn_m[0]};
    gk_la_last  <= (gk_wn == (gk_wtot - 6'd1));
  end

  // Pin-arm look-ahead flops, checked by la_contract; la_gw reads gk_wtot, set only in ACT.
  reg        la_c0, la_crp, la_crc, la_crcmrd, la_c2rc;   // cycle == 0 / T_RP / T_RC / T_RC+T_MRD / 2 T_RC
  reg        la_cwr0, la_crcd1, la_cge_rcd;               // cycle == wr_c0 / T_RCD+1, cycle >= T_RCD
  reg  [4:0] la_wb_h;                                     // WRITE_BURST's half index
  reg        la_wb_on, la_wb_last;
  reg        la_rd_iss, la_rd_split, la_rd_drain, la_rd_ap;
  reg  [9:0] la_rd_col16;
  reg        la_rmw_iss;
  reg        la_gw;

  // {bank,row} + 1 into the next bank and chip, for an access that crosses a row.
  /* verilator lint_off UNUSEDSIGNAL */   // only the {bank,row} field is read
  function [14:0] rc_of(input [26:0] ad, input lg);
    rc_of = {lg ? ad[25:24] : ad[24:23],
             lg ? ad[23:11] : ad[22:10]} + 15'd1;
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  reg  [14:0] rc_next_buf;
  reg         rc_chip_buf;
  reg         rc_acc_d;     // the cycle after an accept
  reg         rc_sz3_buf;   // two-chip geometry
  // synthesis translate_off
  reg  [14:0] rc_next_chk;  // simulation check: the accept-time form
  reg         rc_chip_chk;
  // synthesis translate_on

  function [31:0] byte_merge(input [31:0] old_data, input [31:0] new_data, input [3:0] be);
    byte_merge = {be[3] ? new_data[31:24] : old_data[31:24],
                  be[2] ? new_data[23:16] : old_data[23:16],
                  be[1] ? new_data[15:8]  : old_data[15:8],
                  be[0] ? new_data[7:0]   : old_data[7:0]};
  endfunction

  // need_refresh clears only when a refresh is issued: clearing it on the counter's wrap would drop a blocked one.
  wire refresh_go = (state == IDLE) && ~nce && !pnd_take && need_refresh && refresh_allowed && !rp_hold;
  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  always @(posedge clk) begin
    if (!resetn) begin
      need_refresh<= 1'b0;
    end else begin
      if (refresh_cnt == REFRESH_CYCLES)
        need_refresh <= 1'b1;
      else if (refresh_go)
        need_refresh <= 1'b0;
    end
  end

  /* verilator lint_on WIDTHEXPAND */

  reg [1:0] rr_ptr;
  wire [3:0] req_vec = {valid3, valid2, valid1, valid0};
  wire [3:0] rr_at_or_after = (rr_ptr == 2'd0) ? req_vec :
                              (rr_ptr == 2'd1) ? (req_vec & 4'b1110) :
                              (rr_ptr == 2'd2) ? (req_vec & 4'b1100) :
                                                 (req_vec & 4'b1000);
  wire [3:0] rr_sel = (rr_at_or_after != 4'b0000) ? rr_at_or_after : req_vec;
  wire [1:0] rr_id = rr_sel[0] ? 2'd0 :
                     rr_sel[1] ? 2'd1 :
                     rr_sel[2] ? 2'd2 :
                     rr_sel[3] ? 2'd3 : 2'd0;
  // Set by a warm reset until the access it caught has finished; that access gets no ready and no response.
  reg        drop;
  wire       accept_en = !warm_reset && !drop;

  // The scanout's deadline: passed over SB_WAIT_MAX times, it wins the next slot.
  localparam [1:0] SB_WAIT_MAX = 2'd3;
  reg  [1:0] sb_wait;      // accepts since the scanout was last served
  wire       sb_deadline = valid3 && (sb_wait == SB_WAIT_MAX);
  wire [1:0] arb_pick    = sb_deadline ? 2'd3 : rr_id;
  wire       arb_new     = (|req_vec) && accept_en;
  // Before a refresh: the reserved row is open, and AUTO REFRESH needs every bank precharged.
  wire       pnd_take    = (state == IDLE) && !nce && pnd_valid;
  wire       arb_take    = (state == IDLE) && !nce && !pnd_valid &&
                           !(need_refresh && refresh_allowed) && arb_new;
  wire [1:0] take_id     = pnd_take ? pnd_id : arb_pick;

  // The reserved port's address and read mode must not have moved by the take.
  // synthesis translate_off
  wire [26:0] pnd_live_addr = (pnd_id == 2'd0) ? addr0 : (pnd_id == 2'd1) ? addr1 :
                              (pnd_id == 2'd2) ? addr2 : addr3;
  wire        pnd_live_wr   = (pnd_id == 2'd0) ? wr0 : (pnd_id == 2'd1) ? wr1 :
                              (pnd_id == 2'd2) ? wr2 : wr3;
  wire  [3:0] pnd_live_burst = (pnd_id == 2'd0) ? burst_cnt0 : (pnd_id == 2'd1) ? burst_cnt1 :
                               (pnd_id == 2'd2) ? burst_cnt2 : burst_cnt3;
  always @(posedge clk) begin
    if (resetn && accept_en && pnd_take) begin
      if (pnd_live_addr !== pnd_addr)
        $fatal(1, "sdram: pre-ACT reservation taken with a moved payload: reserved=%h live=%h",
               pnd_addr, pnd_live_addr);
      if (pnd_live_wr !== 1'b0)
        $fatal(1, "sdram: pre-ACT read reservation taken with wr%0d=%b (expected 1'b0)",
               pnd_id, pnd_live_wr);
    end
  end

  // A gather is port 0's, a write of 1..GATHER_K entries, all in entry 0's physical row: the session opens one row
  // only.
  /* verilator lint_off UNUSEDSIGNAL */   // ga[9:0] is the column
  function [15:0] gk_rowkey(input [26:0] ga);
    begin
      gk_rowkey = {((sdram_size == 2'd3) && ga[26]),
                   (sdram_size[1] ? ga[25:24] : ga[24:23]),
                   (sdram_size[1] ? ga[23:11] : ga[22:10])};
    end
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  /* verilator lint_off WIDTHEXPAND */
  always @(posedge clk) begin : gk_contract
    integer gi;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [GENT_W-1:0] lent;
    /* verilator lint_on UNUSEDSIGNAL */
    if (resetn && !warm_reset && ready_pulse[0] && gath0) begin
      if (!wr0 || (burst_cnt0 == 4'd0) || (burst_cnt0 > GATHER_K[3:0]))
        $fatal(1, "sdram: gather request is wr0=%b with burst_cnt0=%0d (want a write of 1..%0d entries)",
               wr0, burst_cnt0, GATHER_K);
      for (gi = 1; gi < GATHER_K; gi = gi + 1) begin
        if (gi < ((burst_cnt0 == 4'd0) ? 4'd1 : burst_cnt0)) begin
          lent = gath0_extra[(gi-1)*GENT_W +: GENT_W];
          if (gk_rowkey(lent[62:36]) !== gk_rowkey(addr0))
            $fatal(1, "sdram: gather entry %0d is in row %h but entry 0 is in row %h -- one ACT cannot serve both",
                   gi, gk_rowkey(lent[62:36]), gk_rowkey(addr0));
        end
      end
    end
  end
  /* verilator lint_on WIDTHEXPAND */

  // ADQM = 0 gather sessions read every partial half before writing any, so a later entry cannot merge a partial
  // half over a half an earlier entry in the same session already touched.
  /* verilator lint_off WIDTHEXPAND */
  always @(posedge clk) begin : gk_contract_adqm0
    integer ai, aj, ah;
    reg [3:0] mn;
    /* verilator lint_off UNUSEDSIGNAL */
    reg [GENT_W-1:0] ei, ej;
    /* verilator lint_on UNUSEDSIGNAL */
    reg [8:0] ci, cj;
    reg [3:0] bi, bj;
    reg [1:0] bhi, bhj;
    if (!ADQM && resetn && !warm_reset && ready_pulse[0] && gath0) begin
      mn = (burst_cnt0 == 4'd0) ? 4'd1 : burst_cnt0;
      for (ai = 1; ai < GATHER_K; ai = ai + 1) begin
        if (ai < mn) begin
          ei = gath0_extra[(ai-1)*GENT_W +: GENT_W];
          ci = sdram_size[1] ? ei[46:38] : {1'b0, ei[45:38]};
          bi = ei[3:0];
          for (aj = 0; aj < ai; aj = aj + 1) begin
            if (aj == 0) begin
              cj = sdram_size[1] ? addr0[10:2] : {1'b0, addr0[9:2]};
              bj = be0;
            end else begin
              ej = gath0_extra[(aj-1)*GENT_W +: GENT_W];
              cj = sdram_size[1] ? ej[46:38] : {1'b0, ej[45:38]};
              bj = ej[3:0];
            end
            for (ah = 0; ah < 2; ah = ah + 1) begin
              bhi = ah[0] ? bi[3:2] : bi[1:0];
              bhj = ah[0] ? bj[3:2] : bj[1:0];
              if ((ci == cj) && (bhi != 2'b00) && (bhi != 2'b11) && (bhj != 2'b00))
                $fatal(1, "sdram: ADQM=0 gather entry %0d merges partial half %0d of col %h already touched by entry %0d",
                       ai, ah, ci, aj);
            end
          end
        end
      end
    end
  end
  /* verilator lint_on WIDTHEXPAND */

  // The pair write drives DQM 00 on every half, so both words must be full.
  always @(posedge clk)
    if (resetn && !warm_reset && ready_pulse[0] && wr0 && !gath0 && (burst_cnt0 == 4'd2) && (be0 != 4'hF))
      $fatal(1, "sdram: port 0 two-word write with be0=%h; the pair path writes all four bytes of both words", be0);
  // synthesis translate_on

  // synthesis translate_off
  // Request contract: the capacity sdram_size names (its port: 1/2/3 = 32/64/128 MB; 0 = 32 MB geometry).
  localparam [27:0] CAP_32M = 28'h200_0000;
  localparam [27:0] CAP_64M = 28'h400_0000;
  localparam [27:0] CAP_128M = 28'h800_0000;
  wire [27:0] cap_bytes = (sdram_size == 2'd3) ? CAP_128M : (sdram_size == 2'd2) ? CAP_64M : CAP_32M;
  wire [3:0]        c_valid = {valid3, valid2, valid1, valid0};
  wire [3:0]        c_wr    = {wr3, wr2, wr1, wr0};
  wire [3:0][26:0]  c_addr  = {addr3, addr2, addr1, addr0};
  wire [3:0][3:0]   c_burst = {burst_cnt3, burst_cnt2, burst_cnt1, burst_cnt0};
  reg  [3:0]        c_valid_q;
  reg  [3:0]        c_wr_q;
  reg  [3:0][4:0]   c_n_q;
  reg  [3:0][7:0]   c_owed;
  always @(posedge clk) begin : req_contract
    integer p;
    reg [4:0] n;
    // A warm reset drops the beats still owed while preserving SDRAM contents.
    if (!resetn || warm_reset) begin
      c_valid_q <= '0;
      c_wr_q    <= '0;
      c_n_q     <= '0;
      c_owed    <= '0;
    end else begin
      c_valid_q <= c_valid;
      c_wr_q    <= c_wr;
      for (p = 0; p < 4; p = p + 1) begin
        n = c_wr[p] ? ((p == 0 && !gath0 && c_burst[p] == 4'd2) ? 5'd2 : 5'd1)
                    : ((c_burst[p] == 4'd0) ? 5'd1 : {1'b0, c_burst[p]});
        c_n_q[p] <= n;
        if (c_valid[p] && ({1'b0, c_addr[p][26:2], 2'b00} + {21'd0, n, 2'b00} > cap_bytes))
          $fatal(1, "sdram: port %0d request at %h of %0d dword(s) leaves the %0d-byte capacity of sdram_size %0d",
                 p, c_addr[p], n, cap_bytes, sdram_size);
        if (ready_pulse[p] && !c_valid_q[p])
          $fatal(1, "sdram: port %0d ready without a request presented the cycle before", p);
        if (resp_valid_q[p] && c_owed[p] == 8'd0)
          $fatal(1, "sdram: port %0d resp_valid with no accepted read beat owed", p);
        c_owed[p] <= c_owed[p] - {7'd0, resp_valid_q[p]}
                     + ((ready_pulse[p] && !c_wr_q[p]) ? {3'd0, c_n_q[p]} : 8'd0);
      end
    end
  end
  // synthesis translate_on

  always @(posedge clk)
    drop <= resetn && (warm_reset || (drop && ((state != IDLE) || pnd_valid)));

  always @(posedge clk) begin
    if (!resetn || !valid3) sb_wait <= 2'd0;
    else if (pnd_take || arb_take)
      sb_wait <= (take_id == 2'd3) ? 2'd0 :
                 ((sb_wait == SB_WAIT_MAX) ? SB_WAIT_MAX : sb_wait + 2'd1);
  end
  // synthesis translate_off
  always @(posedge clk) begin
    if (resetn && (pnd_take || arb_take) && sb_deadline && (take_id != 2'd3))
      $fatal(1, "sdram: non-scanout port %0d won arbitration while scanout deadline was active", take_id);
  end
  // synthesis translate_on

  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  // Next state (*_n), registered once: the output cells load the next values.
  reg [12:0] a_n;
  reg [26:0] addr_buf_n;
  reg [3:0] be_buf_n;
  reg [3:0] burst_buf_n;
  reg burst_done_pulse_n;
  reg busy_buf_n;
  reg [3:0] cfg_cbr_n;
  reg [2:0] cmd_n;
  reg [4:0] cycle_n;
  reg data_resp_pulse_n;
  reg [31:0] din_buf_n;
  reg [31:0] din_hi_buf_n;
  reg [31:0] dout_word_n;
  reg dq_oen_n;
  reg [15:0] dq_out_n;
  reg [1:0] dqm_a_n;
  reg [3:0] gk_be_n [0:GATHER_MAX-1];
  reg [8:0] gk_col_n [0:GATHER_MAX-1];
  reg [31:0] gk_din_n [0:GATHER_MAX-1];
  reg gk_map_d_n;
  reg rp_hold_n;
  reg [31:0] gk_old_n [0:GATHER_MAX-1];
  reg [5:0] gk_rc_n;
  reg [5:0] gk_ri_n;
  reg [3:0] gk_rmap_n [0:2*GATHER_MAX-1];
  reg [5:0] gk_rtot_n;
  reg [5:0] gk_wc_n;
  reg [3:0] gk_wmap_n [0:2*GATHER_MAX-1];
  reg [5:0] gk_wtot_n;
  reg init_chip_n;
  reg [26:0] pnd_addr_n;
  reg [4:0] pnd_age_n;
  reg [3:0] pnd_burst_n;
  reg pnd_chip_n;
  reg pnd_go_n;
  reg [1:0] pnd_id_n;
  reg pnd_large_n;
  reg pnd_valid_n;
  reg rc_acc_d_n;
  reg rc_chip_buf_n;
  reg [14:0] rc_next_buf_n;
  reg rc_sz3_buf_n;
  reg [4:0] rd_cas0_n;
  reg [8:0] rd_col_base_n;
  reg [4:0] rd_issued_n;
  reg [15:0] rd_lo16_n;
  reg [4:0] rd_received_n;
  reg rd_row2_n;
  reg [4:0] rd_seg_halfs_n;
  reg [4:0] rd_total_halfs_n;
  reg [3:0] ready_pulse_n;
  reg [REFRESH_CNT_W-1:0] refresh_cnt_n;
  reg req_chip_buf_n;
  reg req_gath_buf_n;
  reg [1:0] req_id_buf_n;
  reg req_large_buf_n;
  reg req_wr_buf_n;
  reg [1:0] rmw_issued_n;
  reg [31:0] rmw_old_data_n;
  reg [1:0] rmw_read_halfs_n;
  reg [1:0] rmw_received_n;
  reg [1:0] rmw_total_reads_n;
  reg [1:0] rr_ptr_n;
  reg [1:0] sd_ba_n;
  reg sd_ncs_n;
  reg [3:0] state_n;
  reg [1:0] wr_halfs_n;
  reg wr_second_n;
  reg [2:0] wr_seg_h_n;
  reg wr_split_n;
  // synthesis translate_off
  reg [3:0] gk_rmap_chk_n [0:2*GATHER_MAX-1];
  reg [5:0] gk_rtot_chk_n;
  reg [3:0] gk_wmap_chk_n [0:2*GATHER_MAX-1];
  reg [5:0] gk_wtot_chk_n;
  reg [3:0] pb_burst_chk_n;
  reg rc_chip_chk_n;
  reg [14:0] rc_next_chk_n;
  // synthesis translate_on

  always @* begin
    automatic reg new_req;
    reg [1:0] req_id;
    reg [26:0] req_addr;
    reg [31:0] req_din;
    reg [3:0] req_be;
    reg req_wr;
    reg [3:0] req_burst;
    reg req_gath;

    begin : fsm_hold
      integer hi;
      a_n = a;
      addr_buf_n = addr_buf;
      be_buf_n = be_buf;
      burst_buf_n = burst_buf;
      burst_done_pulse_n = burst_done_pulse;
      busy_buf_n = busy_buf;
      cfg_cbr_n = cfg_cbr;
      cmd_n = cmd;
      cycle_n = cycle;
      din_buf_n = din_buf;
      din_hi_buf_n = din_hi_buf;
      dout_word_n = dout_word;
      dq_oen_n = dq_oen;
      dq_out_n = dq_out;
      dqm_a_n = dqm_a;
      for (hi = 0; hi < GATHER_MAX; hi = hi + 1) gk_be_n[hi] = gk_be[hi];
      for (hi = 0; hi < GATHER_MAX; hi = hi + 1) gk_col_n[hi] = gk_col[hi];
      for (hi = 0; hi < GATHER_MAX; hi = hi + 1) gk_din_n[hi] = gk_din[hi];
      gk_map_d_n = gk_map_d;
      for (hi = 0; hi < GATHER_MAX; hi = hi + 1) gk_old_n[hi] = gk_old[hi];
      gk_rc_n = gk_rc;
      gk_ri_n = gk_ri;
      for (hi = 0; hi < 2*GATHER_MAX; hi = hi + 1) gk_rmap_n[hi] = gk_rmap[hi];
      gk_rtot_n = gk_rtot;
      gk_wc_n = gk_wc;
      for (hi = 0; hi < 2*GATHER_MAX; hi = hi + 1) gk_wmap_n[hi] = gk_wmap[hi];
      gk_wtot_n = gk_wtot;
      init_chip_n = init_chip;
      pnd_addr_n = pnd_addr;
      pnd_age_n = pnd_age;
      pnd_burst_n = pnd_burst;
      pnd_chip_n = pnd_chip;
      pnd_go_n = pnd_go;
      pnd_id_n = pnd_id;
      pnd_large_n = pnd_large;
      pnd_valid_n = pnd_valid;
      rc_acc_d_n = rc_acc_d;
      rc_chip_buf_n = rc_chip_buf;
      rc_next_buf_n = rc_next_buf;
      rc_sz3_buf_n = rc_sz3_buf;
      rd_cas0_n = rd_cas0;
      rd_col_base_n = rd_col_base;
      rd_issued_n = rd_issued;
      rd_lo16_n = rd_lo16;
      rd_received_n = rd_received;
      rd_row2_n = rd_row2;
      rd_seg_halfs_n = rd_seg_halfs;
      rd_total_halfs_n = rd_total_halfs;
      ready_pulse_n = ready_pulse;
      refresh_cnt_n = refresh_cnt;
      req_chip_buf_n = req_chip_buf;
      req_gath_buf_n = req_gath_buf;
      req_id_buf_n = req_id_buf;
      req_large_buf_n = req_large_buf;
      req_wr_buf_n = req_wr_buf;
      rmw_issued_n = rmw_issued;
      rmw_old_data_n = rmw_old_data;
      rmw_read_halfs_n = rmw_read_halfs;
      rmw_received_n = rmw_received;
      rmw_total_reads_n = rmw_total_reads;
      rr_ptr_n = rr_ptr;
      sd_ba_n = sd_ba;
      sd_ncs_n = sd_ncs;
      state_n = state;
      wr_halfs_n = wr_halfs;
      wr_second_n = wr_second;
      wr_seg_h_n = wr_seg_h;
      wr_split_n = wr_split;
      // synthesis translate_off
      for (hi = 0; hi < 2*GATHER_MAX; hi = hi + 1) gk_rmap_chk_n[hi] = gk_rmap_chk[hi];
      gk_rtot_chk_n = gk_rtot_chk;
      for (hi = 0; hi < 2*GATHER_MAX; hi = hi + 1) gk_wmap_chk_n[hi] = gk_wmap_chk[hi];
      gk_wtot_chk_n = gk_wtot_chk;
      pb_burst_chk_n = pb_burst_chk;
      rc_chip_chk_n = rc_chip_chk;
      rc_next_chk_n = rc_next_chk;
      // synthesis translate_on
    end

    cmd_n               = CMD_NOP;
    data_resp_pulse_n  = 1'b0;
    burst_done_pulse_n  = 1'b0;
    ready_pulse_n    = 4'b0000;
    rc_acc_d_n       = 1'b0;
    gk_map_d_n       = 1'b0;
    rp_hold_n        = 1'b0;

    cycle_n = (cycle == 5'd31) ? cycle : (cycle + 5'd1);
    refresh_cnt_n = refresh_cnt + 1'b1;

    new_req = arb_new;
    req_id  = arb_pick;
    case (req_id)
      2'd0: begin
        req_addr = addr0;
        req_din = din0;
        req_be = be0;
        req_wr = wr0;
        req_burst = burst_cnt0;
        req_gath = gath0;
      end
      2'd1: begin
        req_addr = addr1;
        req_din = din1;
        req_be = be1;
        req_wr = wr1;
        req_burst = burst_cnt1;
        req_gath = 1'b0;
      end
      2'd2: begin
        req_addr = addr2;
        req_din = din2;
        req_be = be2;
        req_wr = wr2;
        req_burst = burst_cnt2;
        req_gath = 1'b0;
      end
      default: begin
        req_addr = addr3;
        req_din = din3;
        req_be = be3;
        req_wr = wr3;
        req_burst = burst_cnt3;
        req_gath = 1'b0;
      end
    endcase;

    case (state)
      INIT: begin
        if (cfg_now) begin
          state_n  = CONFIG;
          cycle_n  = 5'd0;
          cfg_cbr_n = 4'd0;
        end
        {dqm_a_n, a_n} = ax(13'h1800);
        busy_buf_n = 1'b1;
        dq_oen_n   = 1'b1;
      end

      CONFIG: begin
        sd_ncs_n = init_chip;
        // cfg_cbr: `cycle` restarts at 0 after every refresh below and would precharge again.
        if (la_c0 && (cfg_cbr == 4'd0)) begin
          cmd_n   = CMD_PreCharge;
          a_n[10] = 1'b1;                // all banks
        end
        // Eight refreshes, before the Mode Register Set. The AS4C32M16SB needs two (datasheet Rev 1.4, Note 11);
        // other SDR parts ask for eight (AS4C64M8SD, section 3.2).
        if ((cfg_cbr < 4'd8) && ((cfg_cbr == 4'd0) ? la_crp : la_crc)) begin
          cmd_n     = CMD_AutoRefresh;
          cfg_cbr_n = cfg_cbr + 4'd1;
          cycle_n   = 5'd0;
        end
        if ((cfg_cbr == 4'd8) && la_crc) begin
          cmd_n          = CMD_SetModeReg;
          {dqm_a_n, a_n} = ax({2'b00, MODE_REG});
        end
        // Both chip selects are initialised whatever sdram_size says: the HPS may report the size later.
        if ((cfg_cbr == 4'd8) && la_crcmrd) begin
          if (!init_chip) begin
            init_chip_n = 1'b1;
            cfg_cbr_n = 4'd0;
            cycle_n = 5'd0;
          end else begin
            init_chip_n = 1'b0;
            sd_ncs_n = 1'b0;
            state_n = IDLE;
            busy_buf_n = 1'b0;
            refresh_cnt_n = 0;
          end
        end
      end

      IDLE: if (~nce) begin
        busy_buf_n = 1'b0;
        if (pnd_take) begin
          // `cycle` runs on from the pre-ACT, so T_RCD counts from that ACT.
          automatic reg [8:0] pb_col0 = pnd_large ? pnd_addr[10:2] : {1'b0, pnd_addr[9:2]};
          automatic reg [3:0] pb_burst = (pnd_burst == 0) ? 4'd1 : pnd_burst;
          automatic reg [9:0] pb_left = (pnd_large ? 10'd512 : 10'd256) - {1'b0, pb_col0};
          addr_buf_n       = pnd_addr;
          din_hi_buf_n     = din0_hi;
          req_id_buf_n     = pnd_id;
          req_large_buf_n  = pnd_large;
          req_chip_buf_n   = pnd_chip;
          rc_acc_d_n       = 1'b1;
          rc_sz3_buf_n     = (sdram_size == 2'd3);
          // synthesis translate_off
          rc_next_chk_n    = rc_of(pnd_addr, pnd_large);
          rc_chip_chk_n    = pnd_chip ^ ((sdram_size == 2'd3) && (rc_of(pnd_addr, pnd_large) == 15'd0));
          // synthesis translate_on
          req_wr_buf_n     = 1'b0;
          ready_pulse_n[pnd_id] = 1'b1;
          rr_ptr_n         = pnd_id + 2'd1;
          busy_buf_n       = 1'b1;
          rd_col_base_n    = pnd_large ? pnd_addr[10:2] : {1'b0, pnd_addr[9:2]};
          rd_total_halfs_n = {(pnd_burst == 0) ? 4'd1 : pnd_burst, 1'b0};
          // synthesis translate_off
          pb_burst_chk_n   = pnd_live_burst;
          // synthesis translate_on
          rd_seg_halfs_n   = (pb_left >= {6'd0, pb_burst}) ? {pb_burst, 1'b0}
                                                          : (pb_left[3:0] << 1);
          rd_row2_n        = 1'b0;
          rd_issued_n      = 5'd0;
          rd_received_n    = 5'd0;
          cycle_n          = (pnd_age == 5'd31) ? pnd_age : (pnd_age + 5'd1);
          begin : take_cas0
            automatic reg [4:0] tk_c0 = {1'b0, T_RCD} + ((RD_GUARD && (((pb_left >= {6'd0, pb_burst})
                                            ? {pb_burst, 1'b0} : (pb_left[3:0] << 1)) == 5'd2))
                                            ? RD_SHIFT2[4:0] : 5'd0);
            automatic reg [4:0] tk_nx = (pnd_age == 5'd31) ? pnd_age : (pnd_age + 5'd1);
            rd_cas0_n = (tk_nx > tk_c0) ? tk_nx : tk_c0;
          end
          pnd_valid_n      = 1'b0;
          state_n          = READ;
        end else if (need_refresh && refresh_allowed) begin
          if (!rp_hold) begin
            cmd_n         = CMD_AutoRefresh;
            sd_ncs_n   = 1'b0;
            refresh_cnt_n = 0;
            busy_buf_n    = 1'b1;
            cycle_n       = 5'd1;
            state_n       = REFRESH;
          end
        end else if (new_req) begin
          addr_buf_n       = req_addr;
          din_buf_n        = req_din;
          din_hi_buf_n     = din0_hi;
          be_buf_n         = req_be;
          req_id_buf_n     = req_id;
          req_large_buf_n  = sdram_size[1];
          req_chip_buf_n   = (sdram_size == 2'd3) && req_addr[26];
          rc_acc_d_n       = 1'b1;
          rc_sz3_buf_n     = (sdram_size == 2'd3);
          // synthesis translate_off
          rc_next_chk_n    = rc_of(req_addr, sdram_size[1]);
          rc_chip_chk_n    = ((sdram_size == 2'd3) && req_addr[26])
                          ^ ((sdram_size == 2'd3) && (rc_of(req_addr, sdram_size[1]) == 15'd0));
          // synthesis translate_on
          req_wr_buf_n     = req_wr;
          req_gath_buf_n   = req_gath;
          burst_buf_n      = req_burst;
          // The requester may change its payload after this cycle.
          if (req_gath) begin : gk_latch
            integer li;
            /* verilator lint_off UNUSEDSIGNAL */   // the row bits are for the assertion above
            reg [GENT_W-1:0] lent;
            /* verilator lint_on UNUSEDSIGNAL */
            for (li = 0; li < GATHER_K; li = li + 1) begin
              if (li == 0) begin
                // Entry 0 is always port 0's, so it skips the request mux.
                gk_col_n[0] = addr0[10:2];
                gk_din_n[0] = din0;
                gk_be_n[0]  = be0;
                gk_old_n[0] = 32'd0;
              end else begin
                lent = gath0_extra[(li-1)*GENT_W +: GENT_W];
                gk_col_n[li] = lent[46:38];        // addr[10:2]
                gk_din_n[li] = lent[35:4];
                gk_be_n[li]  = lent[3:0];
                gk_old_n[li] = 32'd0;
              end
            end
            gk_ri_n = 6'd0;
            gk_rc_n = 6'd0;
            gk_wc_n = 6'd0;

            gk_map_d_n = 1'b1;
            // synthesis translate_off
            // simulation check: the accept-time form
            begin : gk_map_latch
              integer mi, mh, mra, mwa;
              reg [3:0] mbe_i, mbe_h, mn_ns;
              mra = 0; mwa = 0;
              for (mi = 0; mi < 2*GATHER_MAX; mi = mi + 1) begin
                gk_rmap_chk_n[mi] = 4'd0;
                gk_wmap_chk_n[mi] = 4'd0;
              end
              mn_ns = (req_burst == 4'd0) ? 4'd1 : req_burst;
              for (mi = 0; mi < GATHER_K; mi = mi + 1) begin
                if (mi == 0) mbe_i = req_be;
                else         mbe_i = gath0_extra[(mi-1)*GENT_W +: 4];
                for (mh = 0; mh < 2; mh = mh + 1) begin
                  mbe_h = mh[0] ? mbe_i[3:2] : mbe_i[1:0];
                  if ((mi < mn_ns) && (mbe_h != 2'b00)) begin
                    gk_wmap_chk_n[mwa] = {mi[2:0], mh[0]};
                    mwa = mwa + 1;
                    if (mbe_h != 2'b11) begin
                      gk_rmap_chk_n[mra] = {mi[2:0], mh[0]};
                      mra = mra + 1;
                    end
                  end
                end
              end
              gk_rtot_chk_n = ADQM ? 6'd0 : mra[5:0];
              gk_wtot_chk_n = mwa[5:0];
              if (ADQM && (mwa < 2)) begin   // the padding gk_map_form adds
                gk_wmap_chk_n[1] = (mwa == 1) ? {gk_wmap_chk_n[0][3:1], ~gk_wmap_chk_n[0][0]} : 4'b0001;
                if (mwa == 0) gk_wmap_chk_n[0] = 4'b0000;
                gk_wtot_chk_n = 6'd2;
              end else if (!ADQM && (mwa == 0)) begin
                gk_rmap_chk_n[0] = 4'b0000;
                gk_wmap_chk_n[0] = 4'b0000;
                gk_rtot_chk_n    = 6'd1;
                gk_wtot_chk_n    = 6'd1;
              end
            end
            // synthesis translate_on
          end
          ready_pulse_n[req_id] = 1'b1;
          rr_ptr_n         = req_id + 2'd1;
          busy_buf_n  = 1'b1;
          state_n     = ACT;
        end
      end

      // Driven from the request latched in IDLE.
      ACT: begin
        cmd_n       = CMD_BankActivate;
        sd_ncs_n = req_chip_buf;
        sd_ba_n  = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
        {dqm_a_n, a_n}         = ax(req_large_buf ? addr_buf[23:11] : addr_buf[22:10]);
        cycle_n     = 5'd1;

        if (req_wr_buf) begin
          if (req_gath_buf) begin
            state_n = GATH_RD;
          end else if (ef_wr_burst > 4'd1) begin
            // A pair starting in the row's last column is written as one word per row.
            automatic reg [8:0] wcol  = req_large_buf ? addr_buf[10:2]
                                                      : {1'b0, addr_buf[9:2]};
            automatic reg [9:0] wleft = (req_large_buf ? 10'd512 : 10'd256)
                                        - {1'b0, wcol};
            automatic reg [2:0] wseg  = (wleft >= {6'd0, ef_wr_burst})
                                        ? ({1'b0, ef_wr_burst[1:0]} << 1) : 3'd2;
            wr_split_n  = (wleft < {6'd0, ef_wr_burst});
            wr_second_n = 1'b0;
            wr_seg_h_n  = wseg;
            state_n     = WRITE_BURST;
          end else if (ADQM) begin
            // Both halves are always written, an unselected one with DQM = 11: the auto-precharge rides the second,
            // which meets tRAS, and a store with no byte enabled still closes its row.
            wr_halfs_n = 2'b11;
            state_n    = WRITE;
          end else if (be_buf == 4'b0011) begin
            wr_halfs_n = 2'b01;
            state_n    = WRITE;
          end else if (be_buf == 4'b1100) begin
            wr_halfs_n = 2'b10;
            state_n    = WRITE;
          end else if (be_buf != 4'b1111) begin
            rmw_issued_n   = 2'd0;
            rmw_received_n = 2'd0;
            rmw_old_data_n = 32'd0;
            if (be_buf[1:0] != 2'b00 && be_buf[3:2] == 2'b00) begin
              rmw_read_halfs_n  = 2'b01;
              rmw_total_reads_n = 2'd1;
              wr_halfs_n        = 2'b01;
            end else if (be_buf[3:2] != 2'b00 && be_buf[1:0] == 2'b00) begin
              rmw_read_halfs_n  = 2'b10;
              rmw_total_reads_n = 2'd1;
              wr_halfs_n        = 2'b10;
            end else begin
              rmw_read_halfs_n  = 2'b11;
              rmw_total_reads_n = 2'd2;
              wr_halfs_n        = 2'b11;
            end
            state_n        = RMW_READ;
          end else begin
            wr_halfs_n = 2'b11;
            state_n = WRITE;
          end
        end else begin
          automatic reg [3:0] eff_burst;
          automatic reg [8:0] col0;
          automatic reg [9:0] row_left;   // dwords from col0 to the end of its row
          // A 32 MB chip has 256 dword columns, a 64 MB chip 512.
          eff_burst       = (burst_buf == 0) ? 1 : burst_buf;
          col0            = req_large_buf ? addr_buf[10:2] : {1'b0, addr_buf[9:2]};
          row_left        = (req_large_buf ? 10'd512 : 10'd256) - col0;
          rd_col_base_n     = col0;
          rd_total_halfs_n  = {eff_burst,1'b0};
          // At most one row crossing: a burst is 15 dwords at most, a row at least 256.
          rd_seg_halfs_n    = (row_left >= {6'd0, eff_burst}) ? {eff_burst,1'b0}
                                                            : (row_left[3:0] << 1);
          rd_row2_n         = 1'b0;
          rd_issued_n       = 5'd0;
          rd_received_n     = 5'd0;
          rd_cas0_n         = {1'b0, T_RCD} + ((RD_GUARD && (((row_left >= {6'd0, eff_burst})
                                  ? {eff_burst, 1'b0} : (row_left[3:0] << 1)) == 5'd2))
                                  ? RD_SHIFT2[4:0] : 5'd0);
          state_n           = READ;
        end
      end

      READ: begin
        // tRP before the pre-ACT, measured from the last data out, as the split read's second ACT does.
        automatic reg [5:0] rp_need = {1'b0, rd_total_halfs} + T_RP + CAS - 6'd2
                                    + {1'b0, rd_cas0};
        automatic reg       rd_finish = (cycle >= (rd_cas0 + CAS + 2)) &&
                                        (rd_received < rd_issued) &&
                                        ((rd_received + 5'd1) == rd_total_halfs);
        if (la_rd_iss) begin
          if (la_rd_split) begin
            // The first row is read out: open the next one.
            if (la_rd_drain) begin
              cmd_n         = CMD_BankActivate;
              sd_ncs_n   = rc_chip_buf;
              sd_ba_n    = rc_next_buf[14:13];
              {dqm_a_n, a_n}           = ax(rc_next_buf[12:0]);
              rd_col_base_n = 9'd0;
              rd_row2_n     = 1'b1;
              // A reserved read's rd_cas0 can exceed T_RCD; the second segment's does not.
              rd_cas0_n     = {1'b0, T_RCD} + ((RD_GUARD && ((rd_total_halfs - rd_seg_halfs) == 5'd2))
                                              ? RD_SHIFT2[4:0] : 5'd0);
              cycle_n       = 5'd1;
            end
          end else begin
            // la_rd_col16: the column, restarting at 0 in the second row.
            automatic reg [9:0] col16 = la_rd_col16;
            cmd_n      = CMD_Read;
            sd_ncs_n = rd_row2 ? rc_chip_buf : req_chip_buf;
            sd_ba_n = rd_row2 ? rc_next_buf[14:13]
                                : (req_large_buf ? addr_buf[25:24] : addr_buf[24:23]);
            // Each segment's last half auto-precharges, so the first row is closed before the second ACT.
            {dqm_a_n, a_n}         = ax(req_large_buf
                       ? {2'b00, la_rd_ap, col16}
                       : {2'b00, la_rd_ap, 1'b0, col16[8:0]});
            rd_issued_n = rd_issued + 5'd1;
          end
        end

        if ((cycle >= (rd_cas0 + CAS + 2)) && (rd_received < rd_issued)) begin
          if (!rd_received[0]) begin
            rd_lo16_n = dq_r;
          end else begin
            dout_word_n = {dq_r, rd_lo16};
            data_resp_pulse_n = 1'b1;

            if (rd_received + 5'd1 == rd_total_halfs) begin
              burst_done_pulse_n = 1'b1;
              busy_buf_n = 1'b0;
              state_n    = IDLE;
            end
          end
          rd_received_n = rd_received + 5'd1;
        end

        // The pre-ACT: another port's read, with tRC and tRP met and no refresh pending.
        if (!rd_finish && !pnd_valid && !pnd_go && !nce && !need_refresh && arb_new && !req_wr &&
            (req_id != req_id_buf) &&
            (rd_issued >= rd_total_halfs) && (cycle >= T_RC) && ({1'b0, cycle} >= rp_need)) begin
          pnd_addr_n  = req_addr;
          pnd_id_n    = req_id;
          pnd_chip_n  = (sdram_size == 2'd3) && req_addr[26];
          pnd_large_n = sdram_size[1];
          pnd_burst_n = req_burst;
          pnd_go_n    = 1'b1;
        end
        if (pnd_go) begin
          cmd_n       = CMD_BankActivate;
          sd_ncs_n = pnd_chip;
          sd_ba_n  = pnd_large ? pnd_addr[25:24] : pnd_addr[24:23];
          {dqm_a_n, a_n}         = ax(pnd_large ? pnd_addr[23:11] : pnd_addr[22:10]);
          pnd_go_n    = 1'b0;
          pnd_valid_n = 1'b1;
          pnd_age_n   = 5'd1;
        end else if (pnd_valid) begin
          pnd_age_n = (pnd_age == 5'd31) ? pnd_age : (pnd_age + 5'd1);
        end
      end

      // ADQM = 0: read the dword and merge the bytes here.
      RMW_READ: begin
        automatic reg [4:0] rmw_c0 = {1'b0, T_RCD} + ((rmw_total_reads == 2'd1) ? RD_SHIFT1[4:0]
                                                                                  : RD_SHIFT2[4:0]);
        if (la_rmw_iss) begin
          automatic reg [9:0] col16;
          automatic reg       half_sel;
          half_sel = (rmw_read_halfs == 2'b10) ? 1'b1 :
                     (rmw_read_halfs == 2'b01) ? 1'b0 :
                     rmw_issued[0];
          cmd_n      = CMD_Read;
          sd_ncs_n = req_chip_buf;
          sd_ba_n = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          col16    = {req_large_buf ? addr_buf[10:2] : {1'b0, addr_buf[9:2]}, half_sel};
          {dqm_a_n, a_n}        = ax(req_large_buf
                    ? {2'b00, (rmw_issued == rmw_total_reads-1), col16}
                    : {2'b00, (rmw_issued == rmw_total_reads-1), 1'b0, col16[8:0]});
          rmw_issued_n = rmw_issued + 2'd1;
        end

        if ((cycle >= (rmw_c0 + CAS + 2)) && (rmw_received < rmw_issued)) begin
          automatic reg       half_sel;
          automatic reg [31:0] old_word;
          half_sel = (rmw_read_halfs == 2'b10) ? 1'b1 :
                     (rmw_read_halfs == 2'b01) ? 1'b0 :
                     rmw_received[0];
          old_word = rmw_old_data;

          if (!half_sel) begin
            old_word[15:0] = dq_r;
          end else begin
            old_word[31:16] = dq_r;
          end

          rmw_old_data_n = old_word;

          if (rmw_received + 2'd1 == rmw_total_reads) begin
            din_buf_n = byte_merge(old_word, din_buf, be_buf);
            be_buf_n  = (wr_halfs == 2'b01) ? 4'b0011 :
                       (wr_halfs == 2'b10) ? 4'b1100 : 4'b1111;
            state_n   = RMW_ACT;
            cycle_n   = 5'd0;
          end
          rmw_received_n = rmw_received + 2'd1;
        end
      end

      RMW_ACT: begin
        if (la_c0) begin
          cmd_n      = CMD_BankActivate;
          sd_ncs_n = req_chip_buf;
          sd_ba_n = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          {dqm_a_n, a_n}        = ax(req_large_buf ? addr_buf[23:11] : addr_buf[22:10]);
          cycle_n    = 5'd1;
          state_n    = WRITE;
        end
      end

      WRITE: begin
        // Two halves unless ADQM = 0 writes one.
        automatic reg [4:0] wr_c0 = (!ADQM && (wr_halfs != 2'b11)) ? (T_RCD + WR_SHIFT1[4:0])
                                                                    : {1'b0, T_RCD};
        if (la_cwr0 && wr_halfs[0]) begin
          cmd_n      = CMD_Write;
          sd_ncs_n = req_chip_buf;
          sd_ba_n = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          // A12 = UDQM, A11 = LDQM, 1 = masked
          {dqm_a_n, a_n}        = ax(req_large_buf
                    ? {(ADQM ? {~be_buf[1], ~be_buf[0]} : 2'b00), !wr_halfs[1]/*AP if final*/, addr_buf[10:2], 1'b0}
                    : {(ADQM ? {~be_buf[1], ~be_buf[0]} : 2'b00), !wr_halfs[1]/*AP if final*/, 1'b0, addr_buf[9:2], 1'b0});
          dq_out_n   = din_buf[15:0];
          dq_oen_n   = 1'b0;
        end

        if ((la_cwr0 && !wr_halfs[0] && wr_halfs[1]) ||
            (la_crcd1 && wr_halfs == 2'b11)) begin
          cmd_n      = CMD_Write;
          sd_ncs_n = req_chip_buf;
          sd_ba_n = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          {dqm_a_n, a_n}        = ax(req_large_buf
                    ? {(ADQM ? {~be_buf[3], ~be_buf[2]} : 2'b00), 1'b1/*AP*/, addr_buf[10:2], 1'b1}
                    : {(ADQM ? {~be_buf[3], ~be_buf[2]} : 2'b00), 1'b1/*AP*/, 1'b0, addr_buf[9:2], 1'b1});
          dq_out_n   = din_buf[31:16];
          dq_oen_n   = 1'b0;
        end

        if ((cycle == (wr_c0+1) && wr_halfs != 2'b11) ||
            (cycle == (T_RCD+2) && wr_halfs == 2'b11)) begin
          dq_oen_n = 1'b1;
        end

        // Leaves tDAL before the next ACT; see EXIT_TRIM.
        if (cycle == (((!ADQM && (wr_halfs != 2'b11) && (WR_SHIFT1 > 1))
                       ? (T_RCD + T_DAL_I + WR_SHIFT1[4:0] - 5'd1) : (T_RCD + T_DAL_I)) - EXIT_TRIM[4:0])) begin
          busy_buf_n = 1'b0;
          rp_hold_n  = (EXIT_TRIM != 0) || (SPLIT_ACT_WAIT != 0);
          state_n    = IDLE;
        end
      end

      // Port 0's pair: four halves at consecutive columns, auto-precharge on the last of each row segment.
      WRITE_BURST: begin
        /* verilator lint_off WIDTHTRUNC */
        /* verilator lint_off UNUSEDSIGNAL */   // h[4:3] are tested as la_wb_on/la_wb_last
        automatic reg [4:0] h  = la_wb_h;
        /* verilator lint_on UNUSEDSIGNAL */
        automatic reg [4:0] hl = {2'b0, wr_seg_h};
        automatic reg wk = wr_second | h[1];     // the word of the pair
        automatic reg [8:0] cb = wr_second ? 9'd0 : (req_large_buf ? addr_buf[10:2]
                                                                   : {1'b0, addr_buf[9:2]});
        automatic reg       last_half = la_wb_last;
        /* verilator lint_on WIDTHTRUNC */
        automatic reg [31:0] wdat;
        wdat = wk ? din_hi_buf : din_buf;

        // A split segment restarts at column 0.
        if (la_wb_on) begin
          cmd_n       = CMD_Write;
          sd_ncs_n = wr_second ? rc_chip_buf : req_chip_buf;
          sd_ba_n  = wr_second ? rc_next_buf[14:13]
                                 : (req_large_buf ? addr_buf[25:24] : addr_buf[24:23]);
          {dqm_a_n, a_n}         = ax(req_large_buf
                     ? {2'b00, last_half, (cb + {7'd0, h[2:1]}), h[0]}
                     : {2'b00, last_half, 1'b0, (cb[7:0] + {6'd0, h[2:1]}), h[0]});
          dq_out_n    = h[0] ? wdat[31:16] : wdat[15:0];
          dq_oen_n    = 1'b0;
        end
        if (cycle == ({1'b0, T_RCD} + hl)) dq_oen_n = 1'b1;

        // The split's second ACT comes one clock sooner than one through IDLE, so that exit is not trimmed.
        if (cycle == (T_RCD + hl + (T_DAL_I - 2) - (((EXIT_TRIM != 0) && !(wr_split && !wr_second)) ? 5'd1 : 5'd0))) begin
          if (wr_split && !wr_second) begin
            wr_second_n = 1'b1;
            cycle_n     = 5'd0;
            state_n     = WRITE_BURST_ACT;
          end else begin
            dq_oen_n   = 1'b1;
            busy_buf_n = 1'b0;
            rp_hold_n  = (EXIT_TRIM != 0) || (SPLIT_ACT_WAIT != 0);
            state_n    = IDLE;
          end
        end
      end

      WRITE_BURST_ACT: begin
        if ((SPLIT_ACT_WAIT == 0) ? la_c0 : (cycle == SPLIT_ACT_WAIT[4:0])) begin
          cmd_n       = CMD_BankActivate;
          sd_ncs_n = rc_chip_buf;
          sd_ba_n  = rc_next_buf[14:13];
          {dqm_a_n, a_n}         = ax(rc_next_buf[12:0]);
          cycle_n     = 5'd1;
          state_n     = WRITE_BURST;
        end
      end

      REFRESH: begin
        // On a 128 MB module chip 1 refreshes T_RC after chip 0.
        if (la_crc && (sdram_size == 2'd3)) begin
          cmd_n = CMD_AutoRefresh;
          sd_ncs_n = 1'b1;
        end
        if ((sdram_size == 2'd3) ? la_c2rc : la_crc) begin
          sd_ncs_n = 1'b0;
          state_n    = IDLE;
          busy_buf_n = 1'b0;
        end
      end

      // No auto-precharge: the row stays open for the merged writes.
      GATH_RD: begin
        if (la_cge_rcd && (gk_ri < gk_rtot)) begin : gk_issue
          automatic reg [3:0] rmap_v;
          automatic reg [8:0] gcol;
          automatic reg [9:0] col16;
          rmap_v = gk_rmap[gk_ri[3:0]];
          gcol   = gk_col[rmap_v[3:1]];
          col16  = {req_large_buf ? gcol : {1'b0, gcol[7:0]}, rmap_v[0]};
          cmd_n      = CMD_Read;
          sd_ncs_n = req_chip_buf;
          sd_ba_n = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          {dqm_a_n, a_n}        = ax(req_large_buf
                    ? {2'b00, 1'b0, col16}
                    : {2'b00, 1'b0, 1'b0, col16[8:0]});
          gk_ri_n    = gk_ri + 6'd1;
        end
        if ((gk_ri == gk_rtot) && (cycle >= (gk_w0 - 6'd1))) begin
          gk_wc_n = 6'd0;
          state_n = GATH_WR;
        end
      end

      GATH_WR: begin
        if (la_gw) begin : gk_wissue
          automatic reg [3:0] wmap_v;
          automatic reg [8:0] gcol;
          automatic reg [9:0] col16;
          wmap_v = gk_wmap[gk_wc[3:0]];
          gcol   = gk_col[wmap_v[3:1]];
          col16  = {req_large_buf ? gcol : {1'b0, gcol[7:0]}, wmap_v[0]};
          cmd_n       = CMD_Write;
          sd_ncs_n = req_chip_buf;
          sd_ba_n  = req_large_buf ? addr_buf[25:24] : addr_buf[24:23];
          // gk_la_* are the look-ahead forms.
          {dqm_a_n, a_n}         = ax(req_large_buf
                     ? {(ADQM ? gk_la_mask : 2'b00), gk_la_last, gk_la_col16}
                     : {(ADQM ? gk_la_mask : 2'b00), gk_la_last, 1'b0, gk_la_col16[8:0]});
          dq_out_n    = ADQM ? gk_la_dat : gk_wdat;
`ifdef VERILATOR
          if (resetn && ((gk_la_col16 !== col16) || (gk_la_last !== (gk_wc == (gk_wtot - 6'd1))) ||
                         (ADQM && ((gk_la_dat !== gk_gd_dat) || (gk_la_mask !== gk_gd_mask)))))
            $fatal(1, "sdram: S1-a look-ahead slot %0d disagrees: col %h/%h last %b dat %h/%h mask %b/%b",
                   gk_wc, gk_la_col16, col16, gk_la_last, gk_la_dat, gk_gd_dat, gk_la_mask, gk_gd_mask);
`endif
          dq_oen_n    = 1'b0;
        end
        if (gk_wc == gk_wtot) dq_oen_n = 1'b1;
        // Leaves tDAL before the next ACT; see EXIT_TRIM.
        if (gk_wc == (gk_wtot + T_DAL_I - 6'd2 - EXIT_TRIM[5:0])) begin
          busy_buf_n = 1'b0;
          rp_hold_n  = (EXIT_TRIM != 0) || (SPLIT_ACT_WAIT != 0);
          state_n    = IDLE;
        end
        gk_wc_n = gk_wc + 6'd1;
      end

      default: state_n = IDLE;
    endcase

    if (gk_map_d) begin : gk_map_form
      integer mi, mh, mra, mwa;
      reg [3:0] mbe_i, mbe_h, mn_ns;
      mra = 0; mwa = 0;
      for (mi = 0; mi < 2*GATHER_MAX; mi = mi + 1) begin
        gk_rmap_n[mi] = 4'd0;
        gk_wmap_n[mi] = 4'd0;
      end
      mn_ns = (burst_buf == 4'd0) ? 4'd1 : burst_buf;
      for (mi = 0; mi < GATHER_K; mi = mi + 1) begin
        mbe_i = gk_be[mi];
        for (mh = 0; mh < 2; mh = mh + 1) begin
          mbe_h = mh[0] ? mbe_i[3:2] : mbe_i[1:0];
          if ((mi < mn_ns) && (mbe_h != 2'b00)) begin
            gk_wmap_n[mwa] = {mi[2:0], mh[0]};
            mwa = mwa + 1;
            if (mbe_h != 2'b11) begin
              gk_rmap_n[mra] = {mi[2:0], mh[0]};
              mra = mra + 1;
            end
          end
        end
      end
      gk_rtot_n = ADQM ? 6'd0 : mra[5:0];
      gk_wtot_n = mwa[5:0];
      // ADQM: fewer than two touched halves are padded to two slots with a fully masked write, so the auto-precharge
      // closes the row and meets tRAS.
      if (ADQM && (mwa < 2)) begin
        gk_wmap_n[1] = (mwa == 1) ? {gk_wmap_n[0][3:1], ~gk_wmap_n[0][0]} : 4'b0001;
        if (mwa == 0) gk_wmap_n[0] = 4'b0000;
        gk_wtot_n   = 6'd2;
      end else if (!ADQM && (mwa == 0)) begin
        // ADQM = 0 with no byte enabled: read entry 0's low half and write it back unchanged with auto-precharge
        // so the open row closes before the next ACT or AUTO REFRESH.
        gk_rmap_n[0] = 4'b0000;
        gk_wmap_n[0] = 4'b0000;
        gk_rtot_n    = 6'd1;
        gk_wtot_n    = 6'd1;
      end
    end

    if (rc_acc_d) begin : rc_form
      automatic reg [14:0] rc_n = rc_of(addr_buf, req_large_buf);
      rc_next_buf_n = rc_n;
      rc_chip_buf_n = req_chip_buf ^ (rc_sz3_buf && (rc_n == 15'd0));
    end

    // Capture runs on into GATH_WR: the last reads land while the first halves are written (gk_w0).
    if (gk_on && (cycle >= (T_RCD + CAS + 2)) && (gk_rc < gk_ri)) begin : gk_capture
      automatic reg [3:0] rmap_v;
      automatic reg [31:0] od;
      rmap_v = gk_rmap[gk_rc[3:0]];
      od     = gk_old[rmap_v[3:1]];
      gk_old_n[rmap_v[3:1]] = rmap_v[0] ? {dq_r, od[15:0]} : {od[31:16], dq_r};
      gk_rc_n = gk_rc + 6'd1;
    end

    if (!accept_en) begin
      ready_pulse_n      = 4'b0000;
      data_resp_pulse_n  = 1'b0;
      burst_done_pulse_n = 1'b0;
    end

    if (!resetn) begin
      state_n      = INIT;
      busy_buf_n   = 1'b1;
      dq_oen_n     = 1'b1;
      sd_ba_n   = 2'b00;
      sd_ncs_n  = 1'b0;
      {dqm_a_n, a_n}          = ax(13'h1800);
      cmd_n        = CMD_NOP;

      cycle_n      = 5'd0;
      cfg_cbr_n    = 4'd0;
      refresh_cnt_n= {REFRESH_CNT_W{1'b0}};
      rmw_issued_n = 2'd0;
      rmw_received_n = 2'd0;
      rmw_total_reads_n = 2'd0;
      rmw_read_halfs_n = 2'b00;
      rmw_old_data_n = 32'd0;
      wr_halfs_n = 2'b11;
      wr_split_n = 1'b0;
      wr_second_n = 1'b0;
      wr_seg_h_n = 3'd0;
      req_gath_buf_n = 1'b0;
      gk_ri_n = 6'd0;
      gk_rc_n = 6'd0;
      gk_wc_n = 6'd0;
      req_large_buf_n = 1'b0;
      req_chip_buf_n = 1'b0;
      rc_next_buf_n  = 15'd0;
      rc_chip_buf_n  = 1'b0;
      rc_acc_d_n     = 1'b0;
      rc_sz3_buf_n   = 1'b0;
      gk_map_d_n     = 1'b0;
      rp_hold_n      = 1'b0;
      // synthesis translate_off
      rc_next_chk_n  = 15'd0;
      rc_chip_chk_n  = 1'b0;
      // synthesis translate_on
      init_chip_n = 1'b0;
      pnd_valid_n = 1'b0;
      pnd_go_n    = 1'b0;
      pnd_id_n    = 2'd0;
      pnd_addr_n  = 27'd0;
      pnd_chip_n  = 1'b0;
      pnd_large_n = 1'b0;
      pnd_burst_n = 4'd0;
      pnd_age_n   = 5'd0;
      // synthesis translate_off
      pb_burst_chk_n = 4'd0;
      // synthesis translate_on

      ready_pulse_n = 4'b0000;
      rr_ptr_n      = 2'd0;

      rd_total_halfs_n = 5'd0;
      rd_seg_halfs_n   = 5'd0;
      rd_row2_n        = 1'b0;
      rd_issued_n      = 5'd0;
      rd_received_n    = 5'd0;
      rd_cas0_n        = 5'd0;

      data_resp_pulse_n = 1'b0;
      burst_done_pulse_n = 1'b0;
    end
  end
  /* verilator lint_on WIDTHEXPAND */

  /* verilator lint_off PROCASSINIT */   // busy_buf, cmd, a, dqm_a and dq_oen keep their
  // power-up values until the first clock
  always @(posedge clk) begin : fsm_reg
    integer ri;
    a <= a_n;
    addr_buf <= addr_buf_n;
    be_buf <= be_buf_n;
    burst_buf <= burst_buf_n;
    burst_done_pulse <= burst_done_pulse_n;
    busy_buf <= busy_buf_n;
    cfg_cbr <= cfg_cbr_n;
    cmd <= cmd_n;
    cycle <= cycle_n;
    resp_valid_q <= {4{data_resp_pulse_n}} & (4'b0001 << req_id_buf);
    din_buf <= din_buf_n;
    din_hi_buf <= din_hi_buf_n;
    dout_word <= dout_word_n;
    dq_oen <= dq_oen_n;
    dq_out <= dq_out_n;
    dqm_a <= dqm_a_n;
    for (ri = 0; ri < GATHER_MAX; ri = ri + 1) gk_be[ri] <= gk_be_n[ri];
    for (ri = 0; ri < GATHER_MAX; ri = ri + 1) gk_col[ri] <= gk_col_n[ri];
    for (ri = 0; ri < GATHER_MAX; ri = ri + 1) gk_din[ri] <= gk_din_n[ri];
    gk_map_d <= gk_map_d_n;
    rp_hold <= rp_hold_n;
    for (ri = 0; ri < GATHER_MAX; ri = ri + 1) gk_old[ri] <= gk_old_n[ri];
    gk_rc <= gk_rc_n;
    gk_ri <= gk_ri_n;
    for (ri = 0; ri < 2*GATHER_MAX; ri = ri + 1) gk_rmap[ri] <= gk_rmap_n[ri];
    gk_rtot <= gk_rtot_n;
    gk_wc <= gk_wc_n;
    for (ri = 0; ri < 2*GATHER_MAX; ri = ri + 1) gk_wmap[ri] <= gk_wmap_n[ri];
    gk_wtot <= gk_wtot_n;
    init_chip <= init_chip_n;
    pnd_addr <= pnd_addr_n;
    pnd_age <= pnd_age_n;
    pnd_burst <= pnd_burst_n;
    pnd_chip <= pnd_chip_n;
    pnd_go <= pnd_go_n;
    pnd_id <= pnd_id_n;
    pnd_large <= pnd_large_n;
    pnd_valid <= pnd_valid_n;
    rc_acc_d <= rc_acc_d_n;
    rc_chip_buf <= rc_chip_buf_n;
    rc_next_buf <= rc_next_buf_n;
    rc_sz3_buf <= rc_sz3_buf_n;
    rd_cas0 <= rd_cas0_n;
    rd_col_base <= rd_col_base_n;
    rd_issued <= rd_issued_n;
    rd_lo16 <= rd_lo16_n;
    rd_received <= rd_received_n;
    rd_row2 <= rd_row2_n;
    rd_seg_halfs <= rd_seg_halfs_n;
    rd_total_halfs <= rd_total_halfs_n;
    ready_pulse <= ready_pulse_n;
    refresh_cnt <= refresh_cnt_n;
    req_chip_buf <= req_chip_buf_n;
    req_gath_buf <= req_gath_buf_n;
    req_id_buf <= req_id_buf_n;
    req_large_buf <= req_large_buf_n;
    req_wr_buf <= req_wr_buf_n;
    rmw_issued <= rmw_issued_n;
    rmw_old_data <= rmw_old_data_n;
    rmw_read_halfs <= rmw_read_halfs_n;
    rmw_received <= rmw_received_n;
    rmw_total_reads <= rmw_total_reads_n;
    rr_ptr <= rr_ptr_n;
    sd_ba <= sd_ba_n;
    sd_ncs <= sd_ncs_n;
    state <= state_n;
    wr_halfs <= wr_halfs_n;
    wr_second <= wr_second_n;
    wr_seg_h <= wr_seg_h_n;
    wr_split <= wr_split_n;
    // synthesis translate_off
    for (ri = 0; ri < 2*GATHER_MAX; ri = ri + 1) gk_rmap_chk[ri] <= gk_rmap_chk_n[ri];
    gk_rtot_chk <= gk_rtot_chk_n;
    for (ri = 0; ri < 2*GATHER_MAX; ri = ri + 1) gk_wmap_chk[ri] <= gk_wmap_chk_n[ri];
    gk_wtot_chk <= gk_wtot_chk_n;
    pb_burst_chk <= pb_burst_chk_n;
    rc_chip_chk <= rc_chip_chk_n;
    rc_next_chk <= rc_next_chk_n;
    // synthesis translate_on
  end
  /* verilator lint_on PROCASSINIT */

  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  /* verilator lint_off WIDTHTRUNC */    // 5 bits, as in the arms
  wire [4:0] la_h_n   = cycle_n - T_RCD;
  wire [4:0] wr_c0_n  = (!ADQM && (wr_halfs_n != 2'b11)) ? (T_RCD + WR_SHIFT1[4:0]) : {1'b0, T_RCD};
  wire [4:0] rmw_c0_n = {1'b0, T_RCD} + ((rmw_total_reads_n == 2'd1) ? RD_SHIFT1[4:0] : RD_SHIFT2[4:0]);
  /* verilator lint_on WIDTHTRUNC */
  always @(posedge clk) begin : la_reg
    la_c0       <= (cycle_n == 5'd0);
    la_crp      <= (cycle_n == T_RP);
    la_crc      <= (cycle_n == T_RC);
    la_crcmrd   <= (cycle_n == (T_RC+T_MRD));
    la_c2rc     <= (cycle_n == (T_RC + T_RC));
    la_cwr0     <= (cycle_n == wr_c0_n);
    la_crcd1    <= (cycle_n == (T_RCD+1));
    la_cge_rcd  <= (cycle_n >= T_RCD);
    la_wb_h     <= la_h_n;
    la_wb_on    <= (cycle_n >= T_RCD) && (la_h_n < {2'b0, wr_seg_h_n});
    la_wb_last  <= (la_h_n == ({2'b0, wr_seg_h_n} - 5'd1));
    la_rd_iss   <= (RD_GUARD ? (cycle_n >= rd_cas0_n) : (cycle_n >= T_RCD)) && (rd_issued_n < rd_total_halfs_n);
    la_rd_split <= (rd_issued_n == rd_seg_halfs_n) && !rd_row2_n;
    la_rd_drain <= (rd_received_n == rd_issued_n);
    la_rd_col16 <= rd_row2_n ? ({5'b0, rd_issued_n} - {5'b0, rd_seg_halfs_n})
                             : ({rd_col_base_n, 1'b0} + {5'b0, rd_issued_n});
    la_rd_ap    <= (rd_issued_n == rd_total_halfs_n-1) || (rd_issued_n == (rd_seg_halfs_n-1));
    la_rmw_iss  <= (cycle_n >= rmw_c0_n) && (rmw_issued_n < rmw_total_reads_n);
    la_gw       <= (gk_wc_n < gk_wtot);
  end
  /* verilator lint_on WIDTHEXPAND */

`ifdef VERILATOR
  /* verilator lint_off PROCASSINIT */   // 0 until the first edge
  reg la_live = 1'b0;
  /* verilator lint_on PROCASSINIT */
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  wire [4:0] la_h_c   = cycle - T_RCD;
  wire [4:0] wr_c0_c  = (!ADQM && (wr_halfs != 2'b11)) ? (T_RCD + WR_SHIFT1[4:0]) : {1'b0, T_RCD};
  wire [4:0] rmw_c0_c = {1'b0, T_RCD} + ((rmw_total_reads == 2'd1) ? RD_SHIFT1[4:0] : RD_SHIFT2[4:0]);
  /* verilator lint_on WIDTHTRUNC */
  wire [9:0] la_col_c = rd_row2 ? ({5'b0, rd_issued} - {5'b0, rd_seg_halfs})
                                : ({rd_col_base, 1'b0} + {5'b0, rd_issued});
  always @(posedge clk) begin : la_contract
    la_live <= 1'b1;
    if (la_live && (
        (la_c0 !== (cycle == 5'd0)) || (la_crp !== (cycle == T_RP)) || (la_crc !== (cycle == T_RC)) ||
        (la_crcmrd !== (cycle == (T_RC+T_MRD))) || (la_c2rc !== (cycle == (T_RC + T_RC))) ||
        (la_cwr0 !== (cycle == wr_c0_c)) || (la_crcd1 !== (cycle == (T_RCD+1))) ||
        (la_cge_rcd !== (cycle >= T_RCD)) || (la_wb_h !== la_h_c) ||
        (la_wb_on !== ((cycle >= T_RCD) && (la_h_c < {2'b0, wr_seg_h}))) ||
        (la_wb_last !== (la_h_c == ({2'b0, wr_seg_h} - 5'd1))) ||
        (la_rd_iss !== ((RD_GUARD ? (cycle >= rd_cas0) : (cycle >= T_RCD)) && (rd_issued < rd_total_halfs))) ||
        (la_rd_split !== ((rd_issued == rd_seg_halfs) && !rd_row2)) ||
        (la_rd_drain !== (rd_received == rd_issued)) || (la_rd_col16 !== la_col_c) ||
        (la_rd_ap !== ((rd_issued == rd_total_halfs-1) || (rd_issued == (rd_seg_halfs-1)))) ||
        (la_rmw_iss !== ((cycle >= rmw_c0_c) && (rmw_issued < rmw_total_reads))) ||
        ((state == GATH_WR) && (la_gw !== (gk_wc < gk_wtot)))))
      $fatal(1, "sdram: an S1-b look-ahead flop differs from its live form (state %0d cycle %0d)", state, cycle);
  end
  /* verilator lint_on WIDTHEXPAND */
`endif

  // The output pins. With OUT_DDIO each pin has its own altddio_out cell with equal halves, and each DQ output enable
  // one fabric register outside the cell. Do not change that form (Quartus 17.0.2 fitter constraint).
  // tools/check/check_sdram_pins.py checks it in every fit.
  assign SDRAM_CKE = 1'b1;
  generate if (OUT_DDIO) begin : g_out_ddio
    wire  [2:0] cmd_next = cmd_n;
    wire [13:0] ca_next  = {sd_ncs_n, sd_ba_n, a_n[10:0]};
    wire  [3:0] dqm_next = {a_n[12:11], dqm_a_n};
    wire  [2:0] cmd_pins;
    wire [13:0] ca_pins;
    wire  [3:0] dqm_pins;
    wire [15:0] dq_pins;
    wire [15:0] oen_pins;   // 1 = Hi-Z
    // dont_merge keeps the 16 apart, each beside its pin
    /* verilator lint_off PROCASSINIT */   // DQ released at power-up
    (* dont_merge *) reg [15:0] dq_oe_q = 16'hFFFF;
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk) dq_oe_q <= {16{dq_oen_n}};
    assign oen_pins = dq_oe_q;
    assign {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = cmd_pins;
    assign {SDRAM_nCS, SDRAM_BA, SDRAM_A[10:0]} = ca_pins;
    assign {SDRAM_A[12:11], SDRAM_DQM} = dqm_pins;
    genvar oi;
    for (oi = 0; oi < 16; oi = oi + 1) begin : g_dq_pin
      assign SDRAM_DQ[oi] = oen_pins[oi] ? 1'bZ : dq_pins[oi];
    end
`ifdef VERILATOR
    /* verilator lint_off PROCASSINIT */   // power-up values
    reg  [2:0] cmd_cell = 3'b111;
    reg [13:0] ca_cell  = 14'd0;
    reg  [3:0] dqm_cell = 4'b1111;
    reg [15:0] dq_cell  = 16'd0;
    always @(posedge clk) begin
      cmd_cell <= cmd_next;
      ca_cell  <= ca_next;
      dqm_cell <= dqm_next;
      dq_cell  <= dq_out_n;
    end
    /* verilator lint_on PROCASSINIT */
    assign cmd_pins = cmd_cell;
    assign ca_pins  = ca_cell;
    assign dqm_pins = dqm_cell;
    assign dq_pins  = dq_cell;
    /* verilator lint_off PROCASSINIT */   // 0 until the first edge
    reg cells_live = 1'b0;
    always @(posedge clk) cells_live <= 1'b1;
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk)
      if (cells_live && ((cmd_pins !== cmd) || (ca_pins !== {sd_ncs, sd_ba, a[10:0]}) ||
          (dqm_pins !== {a[12:11], dqm_a}) ||
          (dq_pins !== dq_out) || (oen_pins !== {16{dq_oen}})))
        $fatal(1, "sdram: an output cell differs from its register (cmd %b/%b ca %h/%h dqm %b/%b dq %h/%h oen %h/%b)",
               cmd_pins, cmd, ca_pins, {sd_ncs, sd_ba, a[10:0]}, dqm_pins, {a[12:11], dqm_a}, dq_pins, dq_out, oen_pins, dq_oen);
`else
    altddio_out #(
        .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
        .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
        .power_up_high("ON"), .width(3)
    ) cmd_out (
        .datain_h(cmd_next), .datain_l(cmd_next), .outclock(clk), .dataout(cmd_pins),
        .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );
    altddio_out #(
        .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
        .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
        .power_up_high("OFF"), .width(14)
    ) ca_out (
        .datain_h(ca_next), .datain_l(ca_next), .outclock(clk), .dataout(ca_pins),
        .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );
    // DQM and ADQM-tied A[12:11] must power up HIGH through the 200 us power-up wait (AS4C32M16SB Rev 1.4 Note 11).
    altddio_out #(
        .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
        .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
        .power_up_high("ON"), .width(4)
    ) dqm_out (
        .datain_h(dqm_next), .datain_l(dqm_next), .outclock(clk), .dataout(dqm_pins),
        .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );
    altddio_out #(
        .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
        .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
        .power_up_high("OFF"), .width(16)
    ) dq_out_cell (
        .datain_h(dq_out_n), .datain_l(dq_out_n), .outclock(clk), .dataout(dq_pins),
        .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );
`endif
  end else begin : g_out_ff
    assign {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = cmd;
    assign SDRAM_nCS = sd_ncs;
    assign SDRAM_BA  = sd_ba;
    assign SDRAM_A   = a;
    assign SDRAM_DQM = dqm_a;
    assign SDRAM_DQ  = dq_oen ? {16{1'bZ}} : dq_out;
  end endgenerate

  // 200 us from reset to the first command
  localparam integer RST_TERM = (SYS_CLOCK_HZ/1000)*200/1000;
  // rst_lfsr is a 15-bit XNOR LFSR (x^15 + x^14 + 1, period 32767) from 0; RST_LFSR_END is its state after RST_TERM
  // steps, the binary count's RST_TERM.
  localparam integer RST_W    = 15;
  function [14:0] rst_lfsr_after(input integer n);
    integer hi, lo;
    reg [14:0] s;
    begin
      s = 15'd0;
      for (hi = 0; hi < 64; hi = hi + 1)
        for (lo = 0; lo < 512; lo = lo + 1)
          if ((hi * 512 + lo) < n) s = {s[13:0], ~(s[14] ^ s[13])};
      rst_lfsr_after = s;
    end
  endfunction
  localparam [14:0] RST_LFSR_END = rst_lfsr_after(RST_TERM);
  generate
    if (RST_TERM >= 32767) begin : gen_rst_check
      sdram_reset_term_exceeds_lfsr_period rst_check ();
    end
  endgenerate
  reg  [RST_W-1:0] rst_lfsr;
  reg           rst_done, rst_done_p1;

  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  always @(posedge clk) begin
    rst_done_p1 <= rst_done;
    cfg_now     <= rst_done & ~rst_done_p1;

    if (rst_lfsr != RST_LFSR_END) begin
      rst_lfsr  <= {rst_lfsr[13:0], ~(rst_lfsr[14] ^ rst_lfsr[13])};
      rst_done <= 1'b0;
    end else begin
      rst_done <= 1'b1;
    end

    if (!resetn) begin
      rst_lfsr     <= {RST_W{1'b0}};
      rst_done    <= 1'b0;
      rst_done_p1 <= 1'b0;
      cfg_now     <= 1'b0;
    end
  end
  /* verilator lint_on WIDTHEXPAND */

  // synthesis translate_off
  // Registered row-wrap/gather maps equal the accept-time form except in the cycle after the accept,
  // and nothing reads them then.
  always @(posedge clk) begin : gk_contract2
    integer ci;
    if (resetn && gk_map_d && (state != ACT))
      $fatal(1, "sdram: the cycle after a gather accept is state %0d, not ACT", state);
    if (resetn && !gk_map_d && req_gath_buf && ((state == GATH_RD) || (state == GATH_WR))) begin
      if ((gk_rtot != gk_rtot_chk) || (gk_wtot != gk_wtot_chk))
        $fatal(1, "sdram: gather totals %0d/%0d differ from the accept-time form %0d/%0d",
               gk_rtot, gk_wtot, gk_rtot_chk, gk_wtot_chk);
      for (ci = 0; ci < 2*GATHER_MAX; ci = ci + 1)
        if ((gk_rmap[ci] != gk_rmap_chk[ci]) || (gk_wmap[ci] != gk_wmap_chk[ci]))
          $fatal(1, "sdram: gather slot %0d map %h/%h differs from the accept-time form %h/%h",
                 ci, gk_rmap[ci], gk_wmap[ci], gk_rmap_chk[ci], gk_wmap_chk[ci]);
    end
  end

  always @(posedge clk) begin : rc_contract
    if (resetn && !rc_acc_d && ((rc_next_buf != rc_next_chk) || (rc_chip_buf != rc_chip_chk)))
      $fatal(1, "sdram: rc_next_buf/rc_chip_buf %h/%b differ from the accept-time form %h/%b",
             rc_next_buf, rc_chip_buf, rc_next_chk, rc_chip_chk);
    if (resetn && rc_acc_d && !((state == ACT) ||
        ((state == READ) && !rd_row2 && (rd_issued == 5'd0) && (rd_seg_halfs != 5'd0))))
      $fatal(1, "sdram: the cycle after an accept is state %0d (rd_row2=%b issued=%0d seg=%0d) - a reader of rc_* could see the unformed value",
             state, rd_row2, rd_issued, rd_seg_halfs);
  end

  // A reserved take's read length is the one its port presents at the take.
  always @(posedge clk) begin : pnd_take_contract
    pnd_take_d <= resetn && accept_en && pnd_take;
    if (pnd_take_d && (rd_total_halfs !== {(pb_burst_chk == 4'd0) ? 4'd1 : pb_burst_chk, 1'b0}))
      $fatal(1, "sdram: reserved take's read length %0d halves differs from the port's live burst count %0d",
             rd_total_halfs, pb_burst_chk);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
