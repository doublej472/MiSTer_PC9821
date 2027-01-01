// PC-9801-86 (or Speak Board, `spb`) glue around the vendored YM2608 (OPNA): one chip behind
// a two-address host port pair, banked by an A1 pin.
//   0x188 read chip status         | write register-select latch, low bank
//   0x18A read SSG/register shadow | write the selected register
//   0x18C read extended status     | write extended register-select
//   0x18E read extended data       | write extended data
// 0x18C/0x18E answer 0xFF until 0xA460 bit 0 enables the extension (NP2kai board86.c,
// pcm86io.c); 0x18A reads follow NP2kai's board shadow (opna_i18a), which master.lib's
// read-modify-write of SSG register 7 depends on (rec98 libs/master.lib/js_start.asm:67-72, quoted
// at the SSG shadow below). 0x188 is the chip's own status, so bit 7 is its BUSY and clears in
// bounded time: drivers poll it before each write (e.g. MDRV2 3.4F polls BUSY).
// Clocking: the chip's 7.9872 MHz as a 32-bit DDS carry on clk (NP2kai OPNA_CLOCK doubled).
// Register writes are latched and presented to the chip at its own rate, because the vendored
// FM register file is a sample-rate operator scan that drops a write not held until its slot
// (the directly-latched SSG/ADPCM banks are immune).
//
// Port-group contract:
//   1. Clock / reset / parameters: single `clk` domain; synchronous active-high `reset`.
//      `SYS_CLOCK_HZ` must be `> 7_987_200` (elaboration-guarded; default `0` requires explicit
//      override). Internal chip reset `op_rst` stays high for 16 `cen` pulses after `reset` drops
//      (clearing on the 17th `cen` pulse); the 256-byte register shadow sweeps its reset image
//      over 256 `clk` cycles after `reset` (transparent on `-86` via `ssg_ok`; gated by
//      `io_wr_wait` while `spb == 1`). `spb` is static across an entire reset epoch and must not
//      toggle while `!reset`; `spb => extend` is a mandatory precondition (`extend` must be `1`
//      whenever `spb == 1` while `!reset`, matching Speak Board's permanently open extended bank;
//      both checked by sim-only `$fatal`).
//   2. Handshake:
//      - Host I/O (`reg_sel[1:0]`, `io_wr`, `io_rd`, `io_din`, `io_dout`, `io_rd_wait`,
//        `io_rd_hold`, `io_wr_wait`): `io_wr` and `io_rd` are mutually exclusive single-cycle
//        strobes (checked by sim-only `$fatal`), gated externally by chip select. `reg_sel[1:0]`
//        is `{A1, A0}` (`2'b00` = base select/status, `2'b01` = base data/shadow, `2'b10` =
//        extended select/status, `2'b11` = extended data) and must remain stable across wait/hold.
//        `io_wr_wait` is gated by `op_sel` (`!reg_sel[1] || extend`) only — external chip-select
//        must gate `io_wr_wait`, `io_rd_hold`, and `io_rd_wait`. Asserting `io_wr` while
//        `io_wr_wait == 1` silently drops the write (`host_wr = io_wr && op_sel && !io_wr_wait`);
//        callers must hold the write and retry once `io_wr_wait` drops. On `io_rd`, `io_rd_wait`
//        asserts combinationally (`io_rd && op_sel`) so the bus captures `io_dout` one cycle
//        later; `io_rd_hold` holds a status read (or `spb` `0x108` data read) until queued
//        flag-class writes / `0x108` reads settle, after which `io_dout` is valid on the cycle
//        `io_rd_hold` drops.
//      - ADPCM-B sample RAM (`ram_addr`, `ram_oe`, `ram_wr`, `ram_wdata`, `ram_rdata`, `ram_rdy`,
//        `ram_wr_room`, `ram_s_cur`, `ram_s_nxt`, `ram_ready_next`, `ram_ready_start`): active
//        only while `spb == 1` (`ram_oe`/`ram_wr` forced `0` when `spb == 0`). `ram_oe` and
//        `ram_wr` are mutually exclusive active-high level strobes (`!(ram_oe && ram_wr)`,
//        checked by sim-only `$fatal`) whose rising edge launches one access; `ram_oe` remains
//        held until `ram_rdy` asserts. `ram_wr_room` is combinational (`!miss && !wt_v &&
//        (!cw_last || held[1])` in `pc9821_adpcmb_ram`) and gates queued `0x108` writes (`spb &&
//        dr_go && dr_ramw` requires `ram_wr_room == 1`, checked by sim-only `$fatal`).
//        `ram_ready_next` is 1-`clk` registered and gates queued `0x108` reads. `ram_ready_start`
//        has 2-`clk` worst-case handshake latency from a `ram_s_nxt` change (`s_nxt_q` registers
//        `ram_s_nxt` on edge N; `ready_start` registers `ready_next_d && rfull[2] &&
//        (s_nxt == s_nxt_q)` on edge N+1, plus tag re-scan/fill if needed) and gates queued
//        `0x100..0x103` control writes (`ram_s_nxt` must remain stable for >= 1 `clk` before
//        `dr_ctl` fires, checked by sim-only `$fatal`).
//      - Rhythm ROM loader (`rhythm_we`, `rhythm_waddr`, `rhythm_wdata`): synchronous write port
//        on `clk` into the 4096x16 ADPCM-A rhythm ROM; no backpressure.
//   3. Latency / mode asymmetry:
//      - `extend = 0`: `0x018C`/`0x018E` reads return `8'hFF` and writes are ignored
//        (`docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`, `docs/probes/ADPCMB-XE10.TXT`); base-bank writes
//        to `0x10..0x1F`, `0x22`, `0x29`, and `0xB4..0xB7` are dropped without keying off or
//        muting active voices/LFO (`docs/probes/RHYEN-XE10.TXT`, `docs/probes/ADPCMB-XE10.TXT`,
//        `docs/probes/ADPCMB-steps-XE10.txt`). On `-86` `0x018A` reads, `0x10..0x1F`, `0x22`,
//        `0x29`, `0xB4..0xB7` return `8'hFF` when `extend = 0` and echo `last_data` when
//        `extend = 1`; other `0x20..0xFE` selects echo `last_data` in both states
//        (`docs/probes/XE10T-XE10-OPNA2.TXT`, `docs/probes/KIT1-XE10-YM29.TXT`,
//        `docs/probes/KIT2-XE10-OPNA4.TXT`).
//      - `-86` status open-bus latch (`spb = 0`): `0x0188` bits `6:2` and `0x018C` bit `6` carry
//        the corresponding bits of the last data byte read through `0x018A`/`0x018C`/`0x018E`
//        (`xs_bus`); closed `0x018C`/`0x018E` `0xFF` reads and closed `0x018A` `0xFF` reads
//        (`reads_ff_closed`) do not update `xs_bus` (`docs/probes/KIT2-XE10-OPNA4.TXT`,
//        `docs/probes/XE10T-XE10-OPNA2.TXT`, `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`,
//        `docs/probes/XAUTO2-XE10-OPNIRQ2.TXT`, `docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`).
//      - `spb = 1`: `0x0188` reads merged extended status, `0x018A`/`0x018E` read back the full
//        base register shadow (and `spb_r10f` for `0x10F`), and ADPCM-B accesses use the external
//        sample RAM port; `io_wr_wait` holds writes during the 256-cycle post-reset shadow sweep.
//      - Queued writes drain on host-free cycles (`128`-deep queue; guest-visible status bit 7
//        BUSY rises at >= 64 words and `io_wr_wait` stalls at 128 words — faster than real Xe10,
//        where BUSY rises a few us after data writes and lasts ~28.5-30.1 us while address writes
//        are never busy; `docs/probes/XE10T-XE10-OPNA2.TXT`, `docs/probes/XE10T-XE10-OPNA3.TXT`).
//      - Timer & IRQ immediate seam: timer registers/resets (`0x24..0x27`), `0x110` timer masks
//        (bits `1:0` written with bit 7 clear hold the chip's Timer B/A flags clear as levels
//        rather than merely masking `0x18C` reads; `docs/probes/KIT1-XE10-OPNA.TXT`,
//        `docs/probes/KIT2-XE10-OPNA4.TXT`), and `0x29` bits `4:0` (level IRQ enables;
//        `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`) take effect on the accepted host write.
//      - ADPCM-B `0x108` & power-on SSG R7: queued `0x108` memory writes fire on `cen` so EOS
//        tracks written bytes (`docs/probes/XE10T-XE10-OPNA2.TXT`); on `-86`, `0x108` reads return
//        the last written byte (`adb_l3` outside memory mode, chip post-write latch in memory
//        mode; `docs/probes/XE10T-XE10-OPNA2.TXT`, `docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`).
//        SSG register `0x07` powers up and resets to `8'h00` (not `8'hBF`; `docs/probes/OPNA.TXT`,
//        `docs/probes/XAUD-XE10-decode.txt`).
//   4. Packing / valid ranges:
//      - `reg_sel[1:0]`: `{A1, A0}` (`2'b00`/`2'b01` base bank, `2'b10`/`2'b11` extended bank);
//        full 2-bit range valid.
//      - `joystick[5:0]`: active-low `{btn2, btn1, right, left, down, up}`, read at SSG `0x0E`
//        when SSG `0x0F` bit 6 (`INSL`) is clear (upper bits `[7:6]` read `2'b11`).
//      - `snd_l`, `snd_r`: signed 20-bit unclamped stereo mix (16-bit clamped FM+ADPCM junction
//        plus zero-mean AC-coupled SSG at `psg * 33/16` matching measured `-8.79 dB` `-86` SSG:FM
//        board balance in `docs/probes/SNDTEST-balance-2026-09-25.txt`, bounded well within
//        `+-65536`).
//      - `irq`: active-high level timer/ADPCM interrupt. `cen_out`: 1-cycle 7.9872 MHz pulse.
//      - `ram_addr[17:0]`: 18-bit byte address (`0x00000..0x3FFFF`, 256 KiB ADPCM-B sample RAM,
//        used only when `spb == 1`); `ram_addr[17:2]` selects the 32-bit dword and `ram_addr[1:0]`
//        selects the little-endian byte lane `0..3`. `ram_wdata[7:0]`/`ram_rdata[7:0]`: 8-bit
//        sample RAM byte.
//      - `ram_s_cur[15:0]`, `ram_s_nxt[15:0]`: 16-bit 32-bit-dword indices (`0..65535`, i.e.,
//        `byte_addr >> 2`: `{st[12:0], 3'b000}` when `x8`/`rom` granularity is set, else `st[15:0]`).
//      - `rhythm_waddr[11:0]`, `rhythm_wdata[15:0]`: 4096 little-endian 16-bit words (an all-zero
//        rhythm ROM is NOT silence — ADPCM-A nibble 0 produces a DC-carrying sawtooth).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_opna #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        reset,        // synchronous, active high

    // Host device bus (external decoder supplies chip-select; reg_sel = {A1, A0} selects the 4 ports).
    input  wire  [1:0] reg_sel,
    input  wire        io_wr,
    input  wire        io_rd,
    input  wire  [7:0] io_din,
    output reg   [7:0] io_dout,
    output wire        io_rd_wait,
    // Read hold: HIGH while a status read (0x188, or 0x18C with the extension open) must wait
    // for queued/settling flag-class writes (`flg_pend`) or queued/settling 0x108 reads
    // (`rr_pend || rr_settle`), or while `spb == 1` holds any read (including 0x108 data reads)
    // until `rr_pend` drains. The bus master keeps the read waiting while asserted and captures
    // `io_dout` on the cycle it drops. Low whenever none of those holds is active.
    output wire        io_rd_hold,
    // Write back-pressure: asserted when the register-write queue cannot accept
    // a write this cycle (gated by op_sel only; caller must qualify with chip-select).
    // Holding the guest write until this clears stalls a no-polling burst instead of
    // silently dropping writes past the queue.
    output wire        io_wr_wait,

    // 0xA460 bit 0: the -86's extension enable.
    input  wire        extend,

    // Speak Board mode select (held static for an entire reset epoch). Three behaviours differ
    // (NP2kai cbus/boardspb.c): 0x188 reads merged extended status, 0x18A/0x18E read back the
    // register file shadow, and the ADPCM-B memory bus reaches the external sample RAM port.
    // The pan bits reach the chip as the guest wrote them: NP2kai's OPNA_HAS_VR register swap
    // (sound/opna.c `case 0x40: case 0x80: cData ^= 0xc0;`) is undone by its default output
    // reverse (sound/fmboard.c `cross ^= pConfig->spb_x;`, spb_x = 1 in pccore.c's defaults,
    // `soundmng_setreverse((pConfig->snd_x ^ cross) & 0x1);`), and MAME routes the chip's
    // outputs 1 and 2 to left and right (bus/pc98_cbus/speakboard.cpp).
    input  wire        spb,
    // External ADPCM-B sample RAM port, used only while spb is set.
    // ram_oe/ram_wr are exclusive level strobes (rising edge launches one access; ram_oe held
    // until ram_rdy); ram_wr_room is combinational; ram_ready_next is 1-clk registered;
    // ram_ready_start has 2-clk worst-case handshake latency from ram_s_nxt change.
    output wire [17:0] ram_addr,
    output wire        ram_oe,
    output wire        ram_wr,
    output wire  [7:0] ram_wdata,
    input  wire  [7:0] ram_rdata,
    input  wire        ram_rdy,
    input  wire        ram_wr_room,
    // The chip's start address as 32-bit dword indices (`byte_addr >> 2`), now and after the
    // queued word fires, from the glue's chip-side shadow; and the RAM's answer that the words
    // the chip can read next are resident.
    output wire [15:0] ram_s_cur,
    output wire [15:0] ram_s_nxt,
    input  wire        ram_ready_next,
    input  wire        ram_ready_start,

    // Board joystick switches: register 0x0E returns these six active-low lines
    // -- up, down, left, right, button 1, button 2 (NP2kai sound/fmboard.c fmboard_getjoy,
    // cbus/board86.c:60-68).
    input  wire  [5:0] joystick,

    // Stereo output: the WIDE FM+ADPCM+SSG sum. `jtopna` delivers the FM+ADPCM
    // sum already clamped at its junction (jt08_acc restores ymfm's clamp16 on
    // the complete FM+ADPCM-A+ADPCM-B sum, ymfm_opn.cpp:1410-1414, then sign-
    // extends it to 20 bits) and leaves the SSG on a separate word; the two are
    // added here with the SSG at psg_snd * 33/16: the upstream PC-88 board-mix
    // baseline (psg_snd << 2) times the -86 board's MEASURED SSG:FM trim (see
    // THE JOIN at the sum itself for the derivation and the captures). The SSG
    // is AC-COUPLED before the join: a 1-pole high-pass modelling the -86
    // board's C7C1 series coupling capacitor, which removes the SSG's unipolar
    // DC so it joins the mix zero-mean. The result is delivered in 20 bits
    // (clamped FM+ADPCM [+-32,767] + zero-mean SSG, three channels spanning
    // 0..6,329 before the coupling). The SSG is added AFTER the FM clamp, exactly as ymfm adds
    // it after its clamp16. Final saturation happens at the 16-bit DAC output stage
    // (NP2kai's _saturation_s16).
    output wire signed [19:0] snd_l,
    output wire signed [19:0] snd_r,

    // Timer / ADPCM IRQ, active high (slave IR4 / system IRQ12, vector 0x14).
    output wire        irq,

    // 7.9872 MHz single-cycle clock enable pulse.
    output wire        cen_out,

    // Rhythm ROM write port (4096x16 ADPCM-A sample ROM). With no user-supplied image the
    // ROM reads as zeros, which is NOT silence: an all-zero ADPCM-A nibble is code 0 at
    // step 0 (+2 delta per sample), turning every drum into a loud DC-carrying sawtooth.
    input  wire        rhythm_we,
    input  wire [11:0] rhythm_waddr,
    input  wire [15:0] rhythm_wdata
);

  generate
    if (SYS_CLOCK_HZ <= 7_987_200) begin : g_bad_sysclk
      pc9821_opna_requires_sys_clock_hz_gt_7987200 u_err ();
    end
  endgenerate

  // ------------------------------------------------------------------
  // Clock enable: 7.9872 MHz on clk, CEN_STEP = 2**32 * 7.9872e6 / SYS_CLOCK_HZ.
  // ------------------------------------------------------------------
  localparam integer SAFE_SYS_CLOCK_HZ = (SYS_CLOCK_HZ > 7_987_200) ? SYS_CLOCK_HZ : 50_000_000;
  /* verilator lint_off WIDTHEXPAND */
  /* verilator lint_off WIDTHTRUNC */
  localparam [31:0] CEN_STEP =
      (64'd4_294_967_296 * 64'd7_987_200) / (SAFE_SYS_CLOCK_HZ + 64'd0);
  /* verilator lint_on WIDTHTRUNC */
  /* verilator lint_on WIDTHEXPAND */

  // `cen` is a REGISTER, not the adder's carry. It fans out to the whole chip's enables, and
  // jt12_div loads its own from cen_nx (below), so a combinational carry out of a 32-bit add
  // would sit in front of that fan-out. The accumulator therefore runs ONE STEP AHEAD:
  // cen_acc_ahead holds acc(t+1) = acc(t) + CEN_STEP of the plain DDS (acc(0) = 0), and the
  // carry of acc(t+1) + CEN_STEP is registered into cen for cycle t+1. The pulse train is the
  // plain DDS's clock for clock (out of reset cen = carry(0 + CEN_STEP) = 0, which the reset
  // value states): tb_pc9821_opna_cen checks it against the combinational form.
  reg  [31:0] cen_acc_ahead;
  reg         cen;
  wire [32:0] cen_sum = {1'b0, cen_acc_ahead} + {1'b0, CEN_STEP};

  always @(posedge clk) begin
    if (reset) begin
      cen_acc_ahead <= CEN_STEP;
      cen           <= 1'b0;
    end else begin
      cen_acc_ahead <= cen_sum[31:0];
      cen           <= cen_sum[32];
    end
  end
  // The value `cen` takes at the next edge, for jt12_div's rising-edge clock enables (its LOCAL
  // PATCH, src/opna/jt12/hdl/jt12_div.v): the six enables it used to register on the FALLING
  // edge from `cen` (a half-cycle path off the chip's ~1000-load enable net) are loaded one edge
  // earlier from this, a full-cycle path, with the same value at every rising edge.
  wire        cen_nx = !reset && cen_sum[32];
  assign cen_out = cen;

  // ------------------------------------------------------------------
  // Reset: jt12 wants rst held for at least six clk&cen cycles
  // (jt12/hdl/jt08.v:26 `rst should be at least 6 clk&cen cycles long`),
  // so stretch it on the chip's own clock enable.
  // ------------------------------------------------------------------
  reg [4:0] rst_cnt;
  // op_rst is a REGISTER clocked by this same clk and stretched for 16 cen cycles, and jt12
  // consumes it as an asynchronous reset (`always @(posedge clk, posedge rst)`). That is safe
  // precisely because the source is a clean flop output: assertion AND deassertion are both
  // synchronous to clk, so there is no window in which the reset can be sampled mid-transition.
  // The warning fires because the same signal is used synchronously here and asynchronously
  // there - not because anything is unsynchronised.
  /* verilator lint_off SYNCASYNCNET */   // registered reset, synchronous release - see above
  reg       op_rst;
  /* verilator lint_on SYNCASYNCNET */

  always @(posedge clk) begin
    if (reset) begin
      rst_cnt <= 5'd16;
      op_rst  <= 1'b1;
    end else if (cen) begin
      if (rst_cnt != 5'd0) begin
        rst_cnt <= rst_cnt - 5'd1;
        op_rst  <= 1'b1;
      end else begin
        op_rst  <= 1'b0;
      end
    end
  end
  // The value op_rst takes at the next edge (the always block above, as one expression), for
  // jt12_rst's rising-edge synchroniser (its LOCAL PATCH, src/opna/jt12/hdl/jt12_rst.v): the
  // ADPCM reset it used to register on the FALLING edge from op_rst (a half-cycle path to the
  // ADPCM blocks) is loaded one edge earlier from this, with the same value at every rising edge.
  wire      op_rst_nx = reset ? 1'b1 : (cen ? (rst_cnt != 5'd0) : op_rst);

  // ------------------------------------------------------------------
  // Register-write buffer. See the header: the vendored FM register file can
  // only absorb one operator write per operator scan, so host writes are
  // queued and handed to the chip one at a time, spaced by the chip's own
  // BUSY window. The directly-latched banks ride the same queue (their
  // register-select must still reach the chip before their data), which only
  // costs latency.
  // ------------------------------------------------------------------
  // The host port's own addressing: reg_sel = {A1, A0}, where bit 0 (A0) selects
  // address/data and bit 1 (A1) selects the extended bank (0x188/0x18A = 2'b00/2'b01,
  // 0x18C/0x18E = 2'b10/2'b11 in the parent PC-98 I/O map).
  wire [1:0] op_addr   = reg_sel;
  wire       op_ext    = reg_sel[1];
  // 0x18C/0x18E gated by 0xA460[0] (NP2kai cbus/board86.c `if (g_opna[0].s.extend)`): closed, 0x18C
  // reads FF (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT) and FM channel 4's TL written through the pair does
  // not reach 0x140 (docs/probes/ADPCMB-XE10.TXT g_xw); a closed write after an open select: no capture.
  wire       op_sel    = !op_ext || extend;

  // 128 words = 64 select/data pairs. A polling guest sees BUSY only once this is half
  // full (wrq_busy, below), so the depth is what lets a burst run at the bus's own rate the
  // way the machine's does (it reads BUSY clear after every write), and the upper half is
  // what a guest that ignores BUSY fills before io_wr_wait stalls it. 128 x 12 is still
  // one M10K (its 512 x 20 shape).
  localparam integer WRQ_DEPTH = 128;  // power of two
  localparam integer WRQ_BITS  = 7;    // log2(WRQ_DEPTH)
  // The gap after a stretched chip write, in `cen` cycles: 36 clock enables = 216 cen,
  // 27.0 us. clk_en = cen/6 at the reset prescaler (jt12_div.v:67-70 `opn_pres = 4'd6-4'd1`;
  // cen/3, cen/2 after 0x2D-0x2F).
  //   * The hold the register file needs is 25 enables (150 cen): it commits a pending
  //     operator write when its scan reaches the slot (jt12_reg.v
  //     `wire update_op_I  = cur == req_opch_I;`), the scan visits each of its 24 slots
  //     once per 24 clock enables, and the pending latches hold until the next data write
  //     replaces them (tb_pc9821_opna_wrq T2). A gap of exactly 25 leaves one enable of
  //     margin against that scan.
  //   * The chip's own write recovery is longer: the YM2608 is busy for 32 synthesizer
  //     cycles after a data write (ymfm ym2608::write_data
  //     `ymfm_set_busy_end(32 * m_fm.clock_prescale())`, 32 x 6 = 192 master clocks =
  //     24.04 us; the vendored jt12_mmr counts the same 32 enables, `busy lasts for 32
  //     synthesizer clock cycles`). 36 enables waits that out with 4 enables to spare, so
  //     a stretched write never reaches the chip inside the previous one's busy window
  //     (tb_pc9821_opna_flagsync T6). The guest does not wait for this gap: it is hidden
  //     behind the queue, so the 66 cen it adds over the bare scan cost only drain time.
  // Registers the chip latches on the bus write itself (SSG, ADPCM-A/B, timers, LFO,
  // the 0x1x selects) need only a couple of cycles.
  localparam integer DRAIN_GAP = 216;
  // Extended flag/control writes (0x100, 0x110) set one-shot pulses in jt12_mmr (acmd_up_b,
  // flag_ctl) that clear only on its /6 cen prescaler (clk_en): hold the drain and flg_fly
  // for 7 cen (6 + 1) so the pulse clears before a following write or status read.
  localparam integer FLAG_GAP  = 6;
  localparam integer SHORT_GAP = 2;

  // The queue storage is ONE 128x12 M10K, not three per-slot arrays (flip-flops
  // with one 12-bit write enable per slot). A word is
  // {flagc, stretch, addr[1:0], data[7:0]} (flagc: is_flag_register below); one write
  // port and a registered read port make
  // it a simple dual port. no_rw_check is safe because the queue never reads the
  // slot it is writing: while it holds an entry the read pointer differs from the
  // write pointer, and at full it refuses writes (`host_wr` is gated on `!io_wr_wait`,
  // which includes `wrq_cnt[WRQ_BITS]`, and `wrq_push` inherits that guard).
  (* ramstyle = "M10K, no_rw_check" *) reg [11:0] wrq_mem [0:WRQ_DEPTH-1];
  reg  [WRQ_BITS-1:0] wrq_wr, wrq_rd;
  reg  [WRQ_BITS:0]   wrq_cnt;
  wire                wrq_empty = (wrq_cnt == 0);

  // The register-select shadow the board model answers 0x18A from, and that
  // this buffer reads to tell an FM register (0x30-0xB6) from a directly
  // latched one. Declared here because the buffer uses it above its writer.
  reg [7:0] sel_lo;      // last value written to 0x188: the register select
  reg [7:0] sel_hi;      // last value written to 0x18C: the EXTENDED select (addrh)
  // With the Speak Board, the last byte written to extended 0x0F, which a 0x18E read of it
  // answers (NP2kai cbus/boardspb.c spb_i18e -> sound/opna.c opna_readExtendedRegister
  // `return opna->s.reg[nAddress + 0x100];`, stored by opna_writeExtendedRegister, cleared by
  // opna_reset's `memset(&opna->s, 0, sizeof(opna->s));`).
  reg [7:0] spb_r10f;
  wire      reg_ok;      // the register shadow's reset sweep is over (at the shadow below)

  reg  [1:0]          dr_state;   // 0 = idle, 1 = present, 2 = wait
  reg  [7:0]          dr_gap;
  reg  [11:0]         dr_word;    // the block RAM's registered read output
  reg                 dr_fire;    // armed chip write (lands on the first host-free cycle)
  wire [1:0]          dr_addr = dr_word[9:8];
  wire [7:0]          dr_data = dr_word[7:0];
  wire                dr_str  = dr_word[10];
  wire                dr_flagc = dr_word[11];

  wire                host_wr  = io_wr && op_sel && !io_wr_wait;
  wire                host_rd  = io_rd && op_sel;
  // S1: the chip write lands only on a host-free cycle. An armed dr_fire that
  // meets a host read's S_BYTE (or a host write) HOLDS instead - the host owns
  // the chip port that cycle (the addr/din muxes and wr_n are gated with dr_go
  // below) and the queued write retries the next cycle. Nothing is dropped and
  // jt12_dout can never latch the data-port case during a status read.
  // THE ADPCM-B MEMORY DATA WRITE (extended 0x08, `dr_ramw`) fires only on a cycle with the
  // chip's clock enable. The vendored ADPCM-B unit takes a CPU byte for its memory only in
  // its `cen` branch (jt08_adpcm_drvB.v `end else if (cen) begin` ... `if ((sel_ram) &&
  // (!acmd_on_b))` ... `if (acmd_rec_b & !wr_n) begin`), so a one-clk fire that missed the
  // enable was dropped: the unit's address never moved and EOS never set, where the Xe10
  // sets EOS once the stop address is written (docs/probes/XE10T-XE10-OPNA2.TXT
  // `ADB_W i=32 reads=1 pit=11 st=0C`; the core's own run read `st=08` for all 40 bytes,
  // docs/probes/core/XE10T-CORE-opnasafe-OPNA2.TXT; tb_pc9821_opna_adpcmb_mem). The wait
  // is at most one enable (125 ns) inside the drain, behind a write the chip itself is
  // still busy with for longer (the same rows' `st=88`, BUSY set after a byte).
  // chip_sel08 is the chip's own register select as the drain has written it: jt12_mmr
  // takes a select from either bank into one `selected_register` and decodes the data port
  // as `((addr == 2'b11) && (selected_register == 8'h08))` (its sel_ram_dat).
  reg                 chip_sel08;
  wire                dr_ramw = (dr_addr == 2'b11) && chip_sel08;
  // With the Speak Board the unit's memory cycles are real ones: a CPU memory cycle starts only
  // from its idle state (jt08_adpcm_drvB.v `STATE_IDLE: ... if ((sel_ram) && (!acmd_on_b))`),
  // and a write lasts six enables (STATE_WRITE, three of STATE_WRITE2, STATE_POST, back to
  // idle), so a 0x108 byte the drain fires sooner is lost. mem_quiet holds a memory-data
  // fire (and the 0x108 read below) until the unit is idle, and ram_wr_room until the RAM can
  // take the byte. With the -86 neither applies.
  wire                mem_quiet;
  wire                ramw_ok = !spb || (mem_quiet && ram_wr_room);
  // A control write (extended 0x00-0x03: mode and key-on, granularity, start address) fires only
  // once the RAM holds every word the chip can read after it, the new start address's included.
  wire                dr_ctl;
  wire                ctl_ok  = !spb || !dr_ctl || ram_ready_start;
  wire                dr_go = dr_fire && !host_rd && !io_wr && (!dr_ramw || (cen && ramw_ok)) &&
                              ctl_ok;
  // The chip's data lines between fires hold the last fired byte: the ADPCM-B unit latches
  // a memory byte one enable AFTER it took the write (`STATE_WRITE: ... ram_dout <=
  // bus_din;`), and every other reader of the chip's din samples it only on a write.
  reg  [7:0]          dr_din_q;

  // The one definition of which register the vendored FM register file can only
  // absorb at its own scan slot. Everything 0x30-0xB6 is the FM register file
  // (operator slots 0x30-0x9F through the sample-rate scan, channel slots
  // 0xA0-0xB6 through jt12_reg_ch, which also latches on the clock enable), on
  // either bank. 0x28 is not an operator slot, but it is the one register
  // jt12_mmr presents as a LEVEL - up_keyon, held until the next data write
  // (jt12_mmr.v:359-365 `up_keyon <= 1`) - and jt12_kon samples it only at the clock enable
  // (jt12_kon.v:70-78 `always @(posedge clk) if( clk_en )`), so it needs the same hold to
  // outlast the write behind it. Only the BASE bank's 0x28 is key-on: jt12_mmr's REG_KON
  // arm gates on !part && !addr[1] (jt12_mmr.v:359 `selected_register == REG_KON && !part && !addr[1]`).
  //   The base bank's rhythm key (0x10) and instrument levels (0x18-0x1D) need the same
  // hold. The rhythm unit keeps ONE pending key word, taken once per turn of its channel
  // counter (jt08_adpcm_drvA.v:72 `if( up_aon ) aon_cmd_cpy <= aon_cmd;`), and ONE pending
  // level word, which its gain ring copies into a drum's slot only when the ring reaches it
  // (jt08_adpcm_gain.v:83 `lracl2  <= up_ch_dec == cur_ch ? lracl : lracl1;`); a turn is
  // six 666 kHz enables, 9 us. A key or level write that lands sooner replaces the pending
  // one before its slot took it: that drum is never keyed, or keeps its old level and pan.
  // NP2kai (sound/rhythmc.c rhythm_setreg) and ymfm (ymfm_adpcm.cpp adpcm_a_engine::write)
  // apply every such write, and the YM2608 die takes 0x18-0x1D through the same pending FM
  // data word and slot match as the operator registers (YM2608-LLE fmopna_impl.c
  // `chip->rss_18 = chip->write_fm_data[0]`), so the drain gives them the FM write's gap.
  // MDRV2 3.4F writes 0x18-0x1D back to back at every song start; behind a queue that hides
  // BUSY, Touhou 1's title music lost its bass drum (tb_pc9821_opna_rhythm_level).
  function automatic is_fm_register(input [0:0] bank, input [7:0] sel);
    is_fm_register = ((sel >= 8'h30) && (sel <= 8'hB6)) ||
                     (!bank && (sel == 8'h28)) ||
                     (!bank && ((sel == 8'h10) || ((sel >= 8'h18) && (sel <= 8'h1D))));
  endfunction
  // Only a DATA write (A0=1, the chip's data port) is held: a register-select
  // write (A0=0) is latched by the chip on the bus write itself. The bank picks
  // which select latch the write used.
  wire                wrq_stretch = op_addr[0] &&
      is_fm_register(op_addr[1], op_addr[1] ? sel_hi : sel_lo);

  // THE FLAG CLASS: the queued data writes whose effect a status read (0x188, 0x18C) or
  // the IRQ line still reports when they drain. A status read behind one waits for it
  // (flg_pend below), and a 0x29 enable written behind one waits for it (irq_en below).
  //   Extended bank 0x00 (ADPCM-B control 1: start, reset), 0x08 (the ADPCM-B memory
  //   data port, which clears BRDY on a CPU write: ymfm ymfm_adpcm.cpp
  //   adpcm_b_channel::write `m_status &= ~STATUS_BRDY;`) and 0x10 (flag control: the
  //   status masks, ymfm ymfm_opn.cpp read_status_hi `status &= ~(m_flag_control & 0x1f);`,
  //   and bit 7's ADPCM flag reset).
  //   Not 0x24-0x27 and 0x29: the flag resets, the timer registers and the IRQ enables act
  //   at the guest's write (host_clr_tmr, host_tmr, irq_en below), and the queued 0x27
  //   CH3-mode bits and 0x29 bit 7 touch no flag.
  function automatic is_flag_register(input [0:0] bank, input [7:0] sel);
    is_flag_register = bank && ((sel == 8'h00) || (sel == 8'h08) || (sel == 8'h10));
  endfunction
  wire                wrq_flagc = op_addr[0] &&
      is_flag_register(op_addr[1], op_addr[1] ? sel_hi : sel_lo);
  // While 0xA460 bit 0 holds the extension closed the Xe10 does not apply base-bank writes to the rhythm
  // registers (0x10-0x1F), the LFO (0x22), 0x29 and the FM pan/LFO registers 0xB4-0xB7: the chip keeps the
  // value written open (docs/probes/RHYEN-XE10.TXT, both passes: b_pan and b_tl play the pan and level
  // written open, c_key's cymbal keyed closed never sounds, e_cw and e_store play the 0xB4 written open,
  // f_store keys channel 1 as 0x29 = 00 does after 0x29 <- 80 written closed; docs/probes/ADPCMB-XE10.TXT,
  // both passes: l_store plays steady after 0x22 <- 0D written closed), and the same selects read FF closed
  // (reads_ff_closed). The captures park the select on 0x0B before the close and never read it back, so
  // whether the board drops the data or the select is not observed; the core drops the data byte. Closing
  // keys nothing off and mutes nothing: a sounding cymbal closed 60 ms in measures as the reference in every
  // window (d_close), a close/open cycle keeps the rhythm registers (c_cycle), FM channel 4 sounding at the
  // close plays on at +0.0 dB and keyed (0x28 <- F4) closed it sounds (ADPCMB g_close, g_keyc, channel 1
  // holding the same voice), and an LFO set open keeps modulating closed (l_closed; ADPCMB-steps-XE10.txt).
  function automatic drops_closed(input [7:0] sel);
    drops_closed = (sel[7:4] == 4'h1) || (sel == 8'h22) || (sel == 8'h29) ||
                   (sel[7:2] == 6'b1011_01);
  endfunction
  wire        wr_closed     = !extend && (op_addr == 2'b01) && drops_closed(sel_lo);
  wire        wrq_push      = host_wr && !wr_closed;
  wire        wrq_pop       = dr_go;   // the pop moves only when the fire completes

  // THE TIMER FLAG RESET acts at the guest's bus write, not at the drain. The chip resets
  // a flag at the write (ymfm ymfm_fm.ipp engine_mode_write `set_reset_status(0, reset_mask);`
  // for 0x27 bits 4/5, ymfm_opn.cpp ym2608::write_data `m_fm.set_reset_status(0, 0xff);`
  // for 0x110 bit 7; NP2kai sound/opntimer.c opna_settimer
  // `opna->s.status &= ~((cData & 0x30) >> 4);`). Queued, the reset would land as late as
  // the drain ahead of it (up to 0.86 ms for a polling guest), and two things break:
  //   * PMD 4.8o's IRQ12 handler (PMD86.COM; PMD.COM and PMDB2.COM share it) reads 0x188
  //     through rdychk (`in al,dx` / `in al,dx` / `test al,al` / `js`, no timeout) in its
  //     INT_check loop (0x3A31), runs FM_Timer_main (0x3AA7) on a set flag, whose first
  //     write is 0x27 = 0x3F (reset BOTH flags, keep both timers loaded and enabled) and
  //     whose music tick follows, then reads 0x188 again and leaves only on a read of 0.
  //     A late reset makes that re-read find the flag still set: the tick runs twice.
  //   * the late reset also wipes an overflow the OTHER timer raised in between, which
  //     the guest then never services: a lost tick. 0x3F resets both flags whichever one
  //     the handler read, so the window is the whole drain, against a few instructions on
  //     the machine.
  // So the guest's reset reaches the chip's timers directly (host_clr_pls, a one-clk
  // pulse on the accepted write, through the vendored chip's flag-reset seam), and the
  // queued copy of 0x27 has bits 4/5 cleared; the queued 0x110 bit-7 write resets only
  // the ADPCM flags (the seam's jt12_mmr side), in order behind the ADPCM-B writes ahead
  // of it, which is why that part is not applied early: PMDB2's key-on writes the
  // ADPCM-B reset and start (0x100 = 0x21, 0xA0) and then 0x110 = 0x80 (PMDB2.COM 0x0722-
  // 0x0774), and an early ADPCM flag reset would leave the old sample's EOS to set again
  // before the restart lands. A reset pulse and a timer overflow in one clk resolve as
  // the vendored chip's own register-port reset does (jt12_timers: `if( clr_flag )`
  // before the set: the reset wins, the chip's rule for a write on the overflow cycle).
  wire                tmr_rst_27   = wrq_push && (op_addr == 2'b01) && (sel_lo == 8'h27);
  wire                all_rst_110  = wrq_push && (op_addr == 2'b11) && (sel_hi == 8'h10) &&
                                     io_din[7];
  wire [1:0]          host_clr_pls = ({2{tmr_rst_27}} & io_din[5:4]) | {2{all_rst_110}};

  // THE 0x110 TIMER-B MASK HOLDS THE FLAG CLEAR. On a real Xe10 with Timer B running and its
  // flag set, 0x110 <- 1F clears the flag at once and keeps it clear while the mask stands,
  // although the timer keeps overflowing; 0x110 <- 00 then brings it back only at the next
  // overflow (docs/probes/KIT1-XE10-OPNA.TXT STATUS3: `S3 A0 0110<-00 flag set 0188=0A
  // 018C=0A`, `S3 B0 0110<-1F 0188=08 018C=00`, `S3 B1 +100ms 0188=00 018C=00`, `S3 C0
  // 0110<-00 0188=00 018C=08`, `S3 C1 +100ms 0188=0A 018C=0A`; Timer B's period with
  // 0x26 = 00 is 256 x 288 us = 74 ms, inside the 100 ms between the B0 and B1 reads). The
  // references differ: ymfm only masks the 0x18C read (ymfm_opn.cpp ym2608::read_status_hi
  // `status &= ~(m_flag_control & 0x1f);`), qemu the same (fmopn.c ym2608_read
  // `& (F2608->flagmask|0x80)`), NP2kai has no mask, and the vendored jt12_mmr resets the
  // flag once at the write (`clr_flag_B  <= din[1];`), after which an overflow sets it again
  // (the core's run of the same probe: `S3 B1 +100ms 0188=02 018C=02`, docs/probes/core/
  // KIT1-CORE-rc-e6db0f05-s3-OPNA.TXT). So the glue latches bit 1 of a 0x110 write with bit 7
  // clear (bit 7 set is the flag reset, which leaves the mask: ymfm write_data_hi and
  // jt12_mmr alike) at the guest's write, as host_tmr is, and holds the chip's Timer B flag
  // reset through the flag-reset seam for as long as it stands. A held reset is a level, not
  // an event: jt12_timer's `if( clr_flag ) flag <= 1'b0;` keeps the flag at 0 and the line
  // that ORs it into the IRQ low. BIT 0 HOLDS TIMER A'S FLAG THE SAME WAY: kit 2 ran the rows
  // with Timer A running (NA = 0, 0x27 <- 15; docs/probes/KIT2-XE10-OPNA4.TXT:168-173 `S3A_A0
  // seen=1 st188=29 st18C=09`, `S3A_B0 ... st188=88 st18C=80` after 0x110 <- 1F, `S3A_B1 ...
  // st188=00 st18C=00` 100 ms later, `S3A_C0 ... st188=80 st18C=88` after 0x110 <- 00, `S3A_C1
  // ... st188=09 st18C=09`; Timer A's period with NA = 0 is 1024 x 72 / 7.9872 MHz = 9.2 ms),
  // where the one-shot reset let the flag back (the core's run, docs/probes/core/
  // KIT2-CORE-OPNA4.TXT `S3A_B1 seen=1 st188=01 st18C=01`).
  wire                flagctl_wr   = wrq_push && (op_addr == 2'b11) && (sel_hi == 8'h10) &&
                                     !io_din[7];
  reg                 tmr_mask_b;  // 0x110 bit 1 as last written with bit 7 clear
  reg                 tmr_mask_a;  // 0x110 bit 0 as last written with bit 7 clear
  always @(posedge clk) begin
    if (reset)           tmr_mask_b <= 1'b0;   // ymfm/jt12 reset: no flag masked
    else if (flagctl_wr) tmr_mask_b <= io_din[1];
  end
  always @(posedge clk) begin
    if (reset)           tmr_mask_a <= 1'b0;   // ymfm/jt12 reset: no flag masked
    else if (flagctl_wr) tmr_mask_a <= io_din[0];
  end
  wire [1:0]          host_clr_tmr = host_clr_pls | {tmr_mask_b, tmr_mask_a};

  // THE TIMER REGISTERS act at the guest's bus write too (todo/audio/opna-busy-write-loss.md b).
  // 0x24 (NA bits 9-2), 0x25 (NA bits 1-0), 0x26 (NB) and 0x27 bits 3-0 (enable B, enable A, load
  // B, load A) are latched here on the accepted write and drive the chip's timers through the same
  // seam (host_tmr). The chip takes them at the write:
  // ymfm engine_mode_write `update_timer(0, m_regs.load_timer_a(), 0);` starts a timer at the
  // 0x27 write and NP2kai sound/opntimer.c:196 `if (!nevent_iswork(...))` the same; queued,
  // a start or a 0x26 tempo change behind a polling driver's FM stream would land up to
  // 64 words (0.86 ms) late.
  //   The timer itself is outside the operator scan (jt12_timers counts on timer_cen &&
  // zero and loads on the load bit's rising edge), so nothing audible reorders: the only
  // FM-side effects of 0x27 are bits 7-6, the CH3 mode (jt12_mmr `effect  <= |din[7:6];`,
  // `csm <= din[7:6] == 2'b10;`, which pick channel 3's per-operator F-numbers), and those
  // stay in the queued copy, behind the FM writes ahead of them. The queued 0x24-0x26
  // copies and 0x27's bits 3-0 still reach jt12_mmr's own timer latches, which the YM2608
  // configuration no longer reads (jt12_top takes host_tmr instead).
  //   A load written while the timer runs keeps the chip's rule: jt12_timer reloads its
  // count on the load bit's rising edge and otherwise only at an overflow, so a new NA/NB
  // takes effect at the next overflow and a 0x27 write that keeps load set does not restart
  // the count, as ymfm (`if (enable && !m_timer_running[tnum])`, reloaded from the
  // registers by engine_timer_expired `update_timer(tnum, 1, 0);`) and NP2kai
  // (set_fmtimeraevent re-reads 0x24/0x25 at each fmport_a) do.
  //   The decode follows tmr_rst_27: a data write to 0x18A applies to the base-bank select.
  wire                tmr_wr       = wrq_push && (op_addr == 2'b01);
  reg  [9:0]          tmr_na;
  reg  [7:0]          tmr_nb;
  reg  [3:0]          tmr_ctl;     // {enable B, enable A, load B, load A}
  always @(posedge clk) begin
    if (reset) begin
      tmr_na  <= 10'd0;
      tmr_nb  <= 8'd0;
      tmr_ctl <= 4'd0;
    end else if (tmr_wr) begin
      case (sel_lo)
        8'h24:   tmr_na[9:2] <= io_din;
        8'h25:   tmr_na[1:0] <= io_din[1:0];
        8'h26:   tmr_nb      <= io_din;
        8'h27:   tmr_ctl     <= io_din[3:0];
        default: ;
      endcase
    end
  end
  wire [21:0]         host_tmr     = {tmr_na, tmr_nb, tmr_ctl};
  wire [7:0]          wrq_din      = tmr_rst_27 ? (io_din & 8'hCF) : io_din;

  wire [11:0] push_word     = {wrq_flagc, wrq_stretch, op_addr, wrq_din};
  // The queue-full back-pressure. `host_wr` is gated by `!io_wr_wait` (which includes
  // the queue-full flag `wrq_cnt[WRQ_BITS]`), and `wrq_push` inherits that guard as the
  // last resort (a master that ignores `io_wr_wait` — e.g. a bare bench driving this
  // module — loses the write rather than corrupting the queue), while `pc9821_iobus` holds
  // the lane in S_BYTE (`lane_wr_wait`) and fires its strobe once `io_wr_wait` drops.
  // With the Speak Board a write also waits out the register shadow's reset sweep (`reg_ok`).
  assign                io_wr_wait = op_sel && (wrq_cnt[WRQ_BITS] || (spb && !reg_ok));

  // THE GUEST-VISIBLE BUSY (status bit 7 at 0x188 and 0x18C) is set while the queue is at
  // least half full (64 words), so with an idle queue it reads clear at once.
  //   The Xe10 is busy after every data write, and its BUSY rises a few us after the write.
  // XE10T /OPNA2 (docs/probes/XE10T-XE10-OPNA2.TXT, 128 write phases per class) reads every
  // DATA write class clear at the probe's first poll, about 1.65 us after the data `out`, in
  // 73-82% of trials and busy for 28-29 polls (28.5-30.1 us from the write) in the rest; an
  // address write is never busy (`T OPNA2 BUSY_ADDR trials=128 busy_pit=10/11/16 polls=1/1/1`).
  // XE10T /OPNA3's back-to-back rows show that a write whose first poll read clear was busy
  // after all: the next write waits out the full BUSY from the earlier stamp
  // (docs/probes/XE10T-XE10-OPNA3.TXT `B2B_RHYLVL i=1 dly=37 polls=1,19,... pit=11,50,...
  // dd=0,22,...`: 22 + 50 = 72 PIT counts, the 70-73 of a BUSY seen whole). That BUSY is the
  // YM2608's 32-cycle busy, 192 master clocks = 24.04 us (ymfm ymfm_opn.cpp
  // ym2608::write_data `ymfm_set_busy_end(32 * m_fm.clock_prescale())`; jt12_mmr's 32
  // synthesizer-cycle busy, 192 cen at 7.9872 MHz).
  //   The core shows neither that BUSY nor this queue's drain (DRAIN_GAP, 27 us after an FM
  // data write) to the guest: it never reads BUSY after a single write, which is faster than
  // the machine; whether to model the chip's BUSY is todo/audio/opna-busy-write-loss.md's owner
  // question. jt12's busy is a status bit only: nothing in the vendored chip gates a write on it,
  // so masking it loses nothing. NP2kai's 0x188 read returns the timer flags alone, with no busy
  // bit (cbus/board86.c opna_i188 `return g_opna[0].s.status;`), and the guests poll BUSY with
  // no timeout, so none of them can depend on waiting.
  //   What the guest does not see is the queue's drain: a polling driver (PMD's rdychk,
  // master.lib's WAITREADY, MDRV2's busy mode all spin on bit 7 with no timeout) stacks
  // words at the bus's own rate and waits only once 64 are queued. That half-full point
  // bounds how far a polling driver's write can trail its `out`: at most 64 words ahead
  // of it, 32 FM data writes' gaps, about 0.86 ms. A guest that ignores BUSY fills the
  // other half and is then stalled by io_wr_wait, so no write is ever lost. The board's
  // read shadows (0x18A, 0x18E) answer from the write itself, so a read-back never sees
  // the lag; the flags are the one thing the chip reports that the lag can make stale,
  // and flg_pend below covers them.
  wire                wrq_half = wrq_cnt[WRQ_BITS] || wrq_cnt[WRQ_BITS-1];   // >= 64 words
  wire                wrq_busy = wrq_half;

  // FLAG COHERENCE. A flag-class write (is_flag_register) acts on the chip at the bus
  // write; here it acts at its drain. A status read that the guest makes after it must
  // therefore not be answered until it has reached the chip, or the read reports a flag
  // the guest has already reset or masked. The guests read these (disassembled from the
  // shipped binaries; PMD's timer path is at host_clr_tmr above):
  //   * PMDB2 checks ADPCM-B EOS (0x18C bit 2) with a bare `in al,dx` / `test al,4`, no
  //     rdychk (PMDB2.COM 0x027E), after a key-on that wrote 0x110 = 0x80 (reset the
  //     flags) and 0x110 = 0x18 (0x076B); its ADPCM RAM transfers poll BRDY (bit 3) after
  //     each 0x108 byte, one loop with a 10000-read timeout (0x579C) and the others with
  //     none (0x57E5, 0x580A, 0x58A8).
  //   * MDRV2 3.4F (MDRV98.COM) reads 0x188 once at IRQ entry with no BUSY poll
  //     (0x18C7), writes 0x27 = 0x3F, runs its tick and leaves without a re-read; its
  //     ADPCM reads poll BRDY with no timeout (0x2026, 0x2092).
  // A BUSY bit would cover only the readers that poll it, so the guard is on the read: while a
  // flag-class write is queued, or has drained but its gap is still running, a status
  // read is HELD (io_rd_hold) and answered on the cycle the guard drops. The chip shows
  // the reset within 2 clk of the write (jt12_mmr latches clr_flag_* on the write,
  // jt12_timers clears flag on the next clk, jt12_dout registers it), well inside the
  // shortest gap that follows (SHORT_GAP, 2 cen). The hold is as long as the drain ahead
  // of the write: nothing with an idle queue (the machine's case), at most the 64 words
  // ahead of it for a polling guest, and at most a full queue's drain (64 FM data
  // writes, 1.7 ms) for a guest that ignores BUSY. Only a status read waits; a write
  // never waits for a flag-class write.
  //   flg_cnt counts the queued flag-class words: it rises at their push and falls at
  //   their pop. The two never meet in one cycle (a push is a host write and a pop needs
  //   a host-free cycle, dr_go), asserted below. flg_fly holds from a flag-class pop to
  //   the end of the gap that follows it.
  reg  [WRQ_BITS:0]   flg_cnt;
  reg                 flg_fly;
  wire                flg_push = wrq_push && wrq_flagc;
  wire                flg_pop  = wrq_pop && dr_flagc;
  wire                flg_pend = (flg_cnt != 0) || flg_fly;

  always @(posedge clk) begin
    if (reset) begin
      wrq_wr  <= {WRQ_BITS{1'b0}};
      wrq_rd  <= {WRQ_BITS{1'b0}};
      wrq_cnt <= {(WRQ_BITS + 1){1'b0}};
      dr_state <= 2'd0;
      dr_gap   <= 8'd0;
      dr_fire  <= 1'b0;
      flg_cnt  <= {(WRQ_BITS + 1){1'b0}};
      flg_fly  <= 1'b0;
    end else begin
      // flg_push and flg_pop are exclusive (see flg_cnt), so each moves the count alone.
      flg_cnt <= flg_cnt + {{WRQ_BITS{1'b0}}, flg_push} - {{WRQ_BITS{1'b0}}, flg_pop};
      // Set by a flag-class pop (state 1), cleared when the gap after it ends (state 2):
      // the two arms are different drain states, so they never meet.
      flg_fly <= flg_pop ? 1'b1 :
                 ((dr_state == 2'd2) && cen && (dr_gap == 8'd0)) ? 1'b0 : flg_fly;
      if (wrq_push) wrq_wr <= wrq_wr + 1'b1;
      case (dr_state)
        // The word is already in dr_word (the read port below registers it every
        // clk), so entering the present state needs no load of its own.
        2'd0: if (!op_rst && !wrq_empty && dr_gap == 8'd0)
                dr_state <= 2'd1;
        // The fire is armed one cycle ahead and RETRIES until its cycle is
        // host-free: a host read of 0x188 (the BUSY poll) or a host write
        // landing on the armed fire cycle owns the chip port (host priority),
        // so the fire holds - wrq_rd/wrq_pop do not move until the fire cycle
        // actually completes - and lands the next idle cycle instead of
        // corrupting the read (S1).
        2'd1: if (!dr_fire) begin
                if (!host_rd && !io_wr) dr_fire <= 1'b1;
              end else if (dr_go) begin
                dr_fire  <= 1'b0;
                wrq_rd   <= wrq_rd + 1'b1;
                dr_gap   <= dr_str ? DRAIN_GAP[7:0] :
                            (dr_flagc && !dr_ramw) ? FLAG_GAP[7:0] : SHORT_GAP[7:0];
                dr_state <= 2'd2;
              end
        2'd2: if (cen) begin
                if (dr_gap == 8'd0) dr_state <= 2'd0;
                else                dr_gap <= dr_gap - 8'd1;
              end
        default: dr_state <= 2'd0;
      endcase
      wrq_cnt <= wrq_cnt + {{WRQ_BITS{1'b0}}, wrq_push} - {{WRQ_BITS{1'b0}}, wrq_pop};
    end
  end

  // THE IRQ ENABLES (0x29 bits 4-0: timer A, timer B, EOS, BRDY, ZERO) act at the guest's
  // write too: the chip gates its IRQ line at the write (ymfm ymfm_opn.cpp
  // ym2608::write_data `m_irq_enable = data;` `m_fm.set_irq_mask(...)`, which checks the
  // interrupt at once, ymfm_fm.h `ymfm_sync_check_interrupts()`), and on the Xe10 0x29 <- 01 with timer A's flag up raises the line by the next samples
  // (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT SG `1.01.04.1C:01.01.10.00`, verdict `gatelate
  // LEVEL`). The glue latches them on the accepted write (a 0x29 write with the extension
  // closed is not accepted: wr_closed) and drives the line's enables through the flag-reset
  // seam (host_irq_mask); bit 7 (SCH) stays in the queued copy, ordered with the FM writes.
  //   An ADPCM enable (bits 4-2) that a write sets while a flag-class write the guest made
  // before it is still queued or settling (flg_cnt, flg_fly) is held off until that write
  // has reached the chip (irq_hold), so the line never rises on a flag the guest has already
  // reset or masked (a 0x110 = 80 queued behind an FM stream, then 0x29 <- 04: the chip resets
  // the flags at the 0x110 write, ymfm ym2608::write_data_hi `m_fm.set_reset_status(0, 0xff);`;
  // no capture orders that pair). A
  // cleared enable acts at once. The timer flags have no such lag: their resets and masks
  // act at the write (host_clr_tmr).
  //   Reset 1F, jt12_mmr's `irq_mask <= 5'b11111;`.
  wire                irq_wr       = wrq_push && (op_addr == 2'b01) && (sel_lo == 8'h29);
  reg  [4:0]          irq_reg;     // 0x29 bits 4-0 as last accepted
  reg  [4:2]          irq_hold;    // ADPCM enables waiting for the flag-class writes before them
  reg  [WRQ_BITS:0]   irq_ahead;   // flag-class words queued before the last 0x29 write, to pop
  wire                irq_flg_pend = (flg_cnt != 0) || flg_fly;
  always @(posedge clk) begin
    if (reset) begin
      irq_reg   <= 5'h1F;
      irq_hold  <= 3'b000;
      irq_ahead <= {(WRQ_BITS + 1){1'b0}};
    end else if (irq_wr) begin
      // A host write and a drain pop never share a cycle (flg_cnt below), so flg_cnt is the
      // count of flag-class words ahead of this one.
      irq_reg   <= io_din[4:0];
      irq_hold  <= irq_flg_pend ? ((irq_hold | (io_din[4:2] & ~irq_reg[4:2])) & io_din[4:2])
                                : 3'b000;
      irq_ahead <= flg_cnt;
    end else begin
      if (flg_pop && (irq_ahead != 0)) irq_ahead <= irq_ahead - 1'b1;
      if ((irq_ahead == 0) && !flg_fly) irq_hold <= 3'b000;
    end
  end
  wire [4:0]          irq_en       = {irq_reg[4:2] & ~irq_hold, irq_reg[1:0]};

  // The chip-side shadows of the drain's fires (chip_sel08, dr_din_q: see dr_go). A
  // select resets with the chip to 0x00 (jt12_mmr `selected_register   <= 0;`).
  always @(posedge clk) begin
    if (reset) begin
      chip_sel08 <= 1'b0;
      dr_din_q   <= 8'h00;
    end else if (dr_go) begin
      dr_din_q <= dr_data;
      if (!dr_addr[0]) chip_sel08 <= (dr_data == 8'h08);
    end
  end

  // The chip's ADPCM-B start address as the drain has written it: jt12_mmr decodes extended
  // 0x01-0x03 on `addr[1] && part && selected_register[7:5]==3'b0` (`5'h1: {alr_b, ...,
  // acmd_x8_b, acmd_rom_b}`, `5'h2: astart_b[7:0]`, `5'h3: astart_b[15:8]`), its select and part
  // from the last address write (`selected_register <= din; part <= addr[1];`), all reset to 0.
  // The byte address is jt08_adpcm_drvB's `astart` (`{astart_b, 5'h00}` with x8 or ROM, else
  // `{3'h0, astart_b, 2'h0}`) within the 18 bits jtopna exports; here as a 32-bit dword index.
  reg  [7:0]  chip_sel;
  reg         chip_part;
  reg  [1:0]  sh_gran;        // {x8, rom}
  reg  [15:0] sh_start;
  wire        dr_bdat = (dr_addr == 2'b11) && chip_part && (chip_sel[7:5] == 3'b000);
  assign      dr_ctl  = dr_bdat && (chip_sel[4:2] == 3'b000);
  always @(posedge clk) begin
    if (reset) begin
      chip_sel  <= 8'h00;
      chip_part <= 1'b0;
      sh_gran   <= 2'b00;
      sh_start  <= 16'h0000;
    end else if (dr_go) begin
      if (!dr_addr[0]) begin
        chip_sel  <= dr_data;
        chip_part <= dr_addr[1];
      end else if (dr_bdat) begin
        case (chip_sel[4:0])
          5'h01: sh_gran         <= dr_data[1:0];
          5'h02: sh_start[7:0]   <= dr_data;
          5'h03: sh_start[15:8]  <= dr_data;
          default: ;
        endcase
      end
    end
  end
  function automatic [15:0] start_word(input [1:0] gran, input [15:0] st);
    start_word = (|gran) ? {st[12:0], 3'b000} : st;
  endfunction
  wire [1:0]  nx_gran  = (dr_bdat && (chip_sel[4:0] == 5'h01)) ? dr_data[1:0] : sh_gran;
  wire [15:0] nx_start = (dr_bdat && (chip_sel[4:0] == 5'h02)) ? {sh_start[15:8], dr_data} :
                         (dr_bdat && (chip_sel[4:0] == 5'h03)) ? {dr_data, sh_start[7:0]} :
                                                                 sh_start;
  assign ram_s_cur = start_word(sh_gran, sh_start);
  assign ram_s_nxt = (dr_state == 2'd1) ? start_word(nx_gran, nx_start) : ram_s_cur;

  // The write port, in its own block so the array infers as one M10K rather than a
  // flip-flop file. wrq_wr is the write address register.
  always @(posedge clk)
    if (wrq_push) wrq_mem[wrq_wr] <= push_word;

  // The read port: the block's own registered output, so the drain's read stays one
  // clk deep exactly as the register array's dr_* load was. It reads every clk;
  // wrq_rd is stable unless the drain advances it, so the word it presents on the
  // idle-to-present edge is the one the register array would have latched there.
  always @(posedge clk)
    dr_word <= wrq_mem[wrq_rd];

  // ------------------------------------------------------------------
  // The chip's host port. reg_sel = {A1, A0} (A1 = extended bank select, A0 =
  // address/data select), which is exactly `jtopna`'s addr[1:0].
  // A host write is one clk cycle (pc9821_iobus's S_BYTE strobe); a read is
  // answered one cycle later, which is why io_rd_wait is asserted and
  // pc9821_iobus takes its S_DEVWAIT cycle.
  // ------------------------------------------------------------------
  assign io_rd_wait = io_rd && op_sel;

  // THE 0x108 READ. The chip starts a memory read cycle on a data-port read with register 0x08 selected, at
  // its clock enable and from idle (jt08_adpcm_drvB.v `else if (!rd_n) begin // (start READ sequence
  // here)`), answering with the byte of the previous cycle (`STATE_POST: ... bus_dout <= ram_din;`); each
  // such read moves the address on (NP2kai sound/adpcmg.c adpcm_readsample `pos += 8;`, ymfm
  // adpcm_b_channel::read -> read_ram). The one-clk strobe is kept (rr_pend) and presented on one enable
  // once the queue ahead has drained and the unit is idle (rr_fire). The Speak Board holds the read until
  // then (io_rd_hold); the -86 answers at the strobe and counts the reads still to present (rr_cnt).
  // rr_settle holds for 1 cen after rr_fire so jt08_adpcm_drvB enters STATE_WAIT1 (ram_busy=1) and
  // jt12_dout re-latches the status port before a held 0x188/0x18C read releases.
  wire       ramrd_host = host_rd && (op_addr == 2'b11) && (sel_hi == 8'h08);
  reg  [7:0] rr_cnt;
  reg        rr_settle;
  wire       rr_pend    = (rr_cnt != 8'd0);
  wire       rr_fire    = rr_pend && !op_rst && cen && wrq_empty && (dr_state == 2'd0) && !dr_fire &&
                          mem_quiet && !io_wr && !host_rd && (!spb || ram_ready_next);
  always @(posedge clk) begin
    if (reset) begin
      rr_cnt    <= 8'd0;
      rr_settle <= 1'b0;
    end else begin
      // ramrd_host needs a host read and rr_fire a host-free cycle, so the two never meet.
      rr_cnt    <= rr_cnt + {7'd0, ramrd_host && (rr_cnt != 8'hFF)} - {7'd0, rr_fire};
      // R3: rr_fire (set) wins over cen (clear); rr_fire requires mem_quiet so it never meets rr_settle.
      rr_settle <= rr_fire || (rr_settle && !cen);
    end
  end

  // The status-read hold (flg_pend, above, plus queued/settling 0x108 reads). st_rd is the read strobe
  // of a status port (0x188, or 0x18C with the extension open: A0 = 0). rd_hold_q carries the read across
  // S_DEVWAIT (io_rd is a one-clk strobe) and falls the cycle after the hold does, before any later read
  // can strobe. The byte the iobus captures when the hold drops comes from the chip's registered dout,
  // which follows the chip's address of the cycle before; a drain fire or rr_fire puts its own address
  // there, but st_hold_pend only falls after the drain gap (flg_fly) or the 1-cen post-rr_fire settle
  // (rr_settle), a cycle with neither fire before it, so the captured byte is always the read's own
  // (asserted below). On -86, 0x18E itself has st_rd == 0 and stays unheld.
  wire       st_rd        = host_rd && !op_addr[0];
  wire       st_hold_pend = flg_pend || rr_pend || rr_settle;
  reg        rd_hold_q;
  reg        dr_go_q;   // simulation check only: the cycle before the hold drops
  reg        rr_fire_q; // simulation check only: the cycle before the hold drops
  reg [15:0] ram_s_nxt_q;   // simulation check only: ram_s_nxt one cycle back
  always @(posedge clk) begin
    if (reset) begin
      rd_hold_q   <= 1'b0;
      dr_go_q     <= 1'b0;
      rr_fire_q   <= 1'b0;
      ram_s_nxt_q <= 16'h0000;
    end else begin
      rd_hold_q   <= st_rd || (rd_hold_q && st_hold_pend);
      dr_go_q     <= dr_go;
      rr_fire_q   <= rr_fire;
      ram_s_nxt_q <= ram_s_nxt;
    end
  end
  assign io_rd_hold = (rd_hold_q && st_hold_pend) || (spb && rr_pend);

  // synthesis translate_off
  // SIM-ONLY (R8): host bus contract, spb reset-epoch stability, and queue/flag invariants.
  /* verilator lint_off PROCASSINIT */
  reg chk_spb_seen = 1'b0;
  reg chk_spb_q    = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (reset) begin
      chk_spb_seen <= 1'b0;
      chk_spb_q    <= spb;
    end else begin
      if (io_rd && io_wr)
        $fatal(1, "pc9821_opna: io_rd and io_wr asserted in the same cycle");
      if (spb && !extend)
        $fatal(1, "pc9821_opna: spb=1 requires extend=1 while !reset");
      if (!chk_spb_seen) begin
        chk_spb_seen <= 1'b1;
        chk_spb_q    <= spb;
      end else if (spb !== chk_spb_q) begin
        $fatal(1, "pc9821_opna: spb toggled (%0b -> %0b) while !reset", chk_spb_q, spb);
      end
      if (flg_push && flg_pop)
        $fatal(1, "pc9821_opna: a flag-class push and pop in one cycle");
      if (flg_pop && (flg_cnt == 0))
        $fatal(1, "pc9821_opna: a flag-class pop with none queued");
      if (flg_cnt > wrq_cnt)
        $fatal(1, "pc9821_opna: more flag-class words than queued words");
      if (rd_hold_q && !st_hold_pend && (dr_go_q || rr_fire_q))
        $fatal(1, "pc9821_opna: a held status read released right after a drain or 0x108-read fire");
      if (rr_fire && rr_settle)
        $fatal(1, "pc9821_opna: a 0x108 read fired while the previous settle was still active");
      if (spb && ramrd_host && rr_pend)
        $fatal(1, "pc9821_opna: a 0x108 read strobe while one is still held");
      if (rr_fire && dr_go)
        $fatal(1, "pc9821_opna: a 0x108 read and a drain fire in one cycle");
      // ready_start is registered: a control write may fire only once ram_s_nxt has held for a
      // cycle, so the RAM's answer is about the start word the write will make.
      if (spb && dr_go && dr_ctl && (ram_s_nxt != ram_s_nxt_q))
        $fatal(1, "pc9821_opna: a control write fired in the cycle its start word changed");
      if (spb && dr_go && dr_ramw && !ram_wr_room)
        $fatal(1, "pc9821_opna: 0x108 write fired while ram_wr_room is low");
      if (ram_oe && ram_wr)
        $fatal(1, "pc9821_opna: ram_oe and ram_wr simultaneously high");
    end
  end
  // synthesis translate_on

  wire [7:0] op_dout;
  wire       op_irq_n;
  // The base-bank selects that read FF through 0x18A while 0xA460 bit 0 holds the extension
  // closed (the read map below, docs/probes/KIT1-XE10-YM29.TXT READMAP).
  // Kit 2 read every select (docs/probes/KIT2-XE10-OPNA4.TXT:126-142, RMAP_C): 0x30-0xFE echo
  // the select except 0xB4-0xB7, which read FF (`RMAP_C rB0=B0B1B2B3FFFFFFFFB8B9BABBBCBDBEBF`).
  function automatic reads_ff_closed(input [7:0] sel);
    reads_ff_closed = (sel[7:4] == 4'h1) || (sel == 8'h22) || (sel == 8'h29) ||
                      (sel[7:2] == 6'b1011_01);
  endfunction
  // THE 0x188 READ'S BITS 6:2. On a real Xe10's -86 board a 0x188 read returns in bits 6:2 those of the last
  // byte read through 0x18A, 0x18C or 0x18E; the die drives only bits 7, 1 and 0 there (YM2608-LLE
  // fmopna_impl.c:5660-5667). docs/probes/KIT2-XE10-OPNA4.TXT: `RD29_O v29=1F pre=29 post=29` (0x18A),
  // then `S3A_A0 seen=1 st188=29 st18C=09`, `S3A_A1 seen=1 st188=09`, `S3A_C1 seen=1 st188=09` after C0's
  // 0x18C 88; docs/probes/XE10T-XE10-OPNA2.TXT `B2B_SSG i=1 v1=12 v2=23 st=A3` after i=0's `r0c=22`, and
  // `IDC b=0188 ext=0 ... wa5=A5 st=27`, an 0x18A read with the extension closed. A closed 0x18C read
  // answers FF and leaves them (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT and -OPNIRQ2.TXT, every sample
  // `<0x188>.<0x18C>` against the previous open 0x18C: 242 of 248 pairs, the six others the RE rows,
  // whose ADE step reads 0x18C between samples). With the Speak Board 0x188 is the chip's extended status.
  // A closed 0x18A read the board answers FF (reads_ff_closed) leaves them too: docs/probes/
  // LNX-XE10-SND-BUSYBITS-decode.txt `FFR sel=10 known=A5 st=24,24 b62=24 | 18A=FF st=24,24 b62=24 latched=no`,
  // the same for sel 11, 18, 22, 29 and B4, where SSG 0E and 0F's FF does latch
  // (`FFR sel=0E known=A5 st=24,24 b62=24 | 18A=FF st=7C,7C`).
  reg        xs_pend;
  reg  [6:2] xs_bus;
  wire       xs_ff_closed = (op_addr == 2'b01) && !spb && !extend && reads_ff_closed(sel_lo);
  always @(posedge clk) begin
    if (reset) begin
      xs_pend <= 1'b0;
      xs_bus  <= 5'b00000;
    end else begin
      xs_pend <= (host_rd && (op_addr != 2'b00) && !xs_ff_closed) || (xs_pend && io_rd_hold);
      if (xs_pend && !io_rd_hold) xs_bus <= io_dout[6:2];
    end
  end

  // The chip-side read: a 0x108 read reaches the chip only as rr_fire. With the Speak
  // Board a 0x188 read is the chip's A1 = 1 status (NP2kai cbus/boardspb.c spb_i188
  // `return opna_readExtendedStatus(...)`, sound/opna.c:379-399: the timer flags OR the ADPCM
  // flags), the byte 0x18C reads.
  // A 0x18E read of an extended select other than 0x08 answers the board's shadow/dout without
  // asserting cs_n/rd_n into jtopna, whose own selected_register can be 0x08 from a 0x188 write
  // or while a later select still waits in the queue (jt12_mmr `sel_ram_dat`), where a chip read
  // would start a spurious ADPCM-B memory cycle. jt12_dout latches dout from addr alone (ignoring
  // cs_n/rd_n), so -86 0x10F still reads op_dout, and rr_fire is the sole intentional rd_n strobe.
  wire       shadow_rd18e = (op_addr == 2'b11) && (sel_hi != 8'h08);
  wire       chip_rd      = host_rd && !ramrd_host && !shadow_rd18e;
  wire [1:0] chip_rd_addr = (spb && (op_addr == 2'b00)) ? 2'b10 : op_addr;
  wire signed [19:0] fm_l, fm_r;
  wire [11:0] psg_snd;
  wire        op_adpcm_wr;     // the ADPCM-B unit's memory write strobe (active high)
  wire [7:0]  op_adpcm_dout;   // and the byte it drives on the memory data lines
  wire [17:0] op_adpcm_addr;
  wire        op_adpcm_roe;

  assign ram_addr  = op_adpcm_addr;
  assign ram_oe    = spb && op_adpcm_roe;
  assign ram_wr    = spb && op_adpcm_wr;
  assign ram_wdata = op_adpcm_dout;

  // mem_quiet: no memory cycle has been fired or run for two clock enables (a cycle's strobe
  // falls at STATE_POST and the unit reaches STATE_IDLE at the next enable).
  reg  [1:0]  mem_hold;
  always @(posedge clk) begin
    if (reset)
      mem_hold <= 2'd0;
    else if (op_adpcm_roe || op_adpcm_wr || (dr_go && dr_ramw) || rr_fire)
      mem_hold <= 2'd2;
    else if (cen && (mem_hold != 2'd0))
      mem_hold <= mem_hold - 2'd1;
  end
  assign mem_quiet = (mem_hold == 2'd0) && !op_adpcm_roe && !op_adpcm_wr;

  jtopna u_opna (
    .rst            (op_rst),
    .clk            (clk),
    .cen            (cen),
    .cen_nx         (cen_nx),
    .rst_nx         (op_rst_nx),
    // The chip only ever sees a chip write from the drain, and only ever sees
    // a read from a host read cycle (the same routing that keeps host writes
    // out of the chip while they sit in the buffer). Both muxes and wr_n are
    // gated with dr_go (S1): on a fire cycle the host claims, the chip sees the
    // host's own access alone and the write retries next cycle.
    .din            (dr_go ? dr_data : dr_din_q),
    .addr           (dr_go ? dr_addr : (rr_fire ? 2'b11 : chip_rd_addr)),
    .cs_n           (~(chip_rd | dr_go | rr_fire)),
    .wr_n           (~dr_go),
    .rd_n           (~rr_fire),
    .dout           (op_dout),
    .irq_n          (op_irq_n),
    .IOA_in         (8'hFF),
    .IOB_in         (8'hFF),
    /* verilator lint_off PINCONNECTEMPTY */   // unwired on a PC-9801-86, see the notes here
    .IOA_out        (),
    .IOB_out        (),
    .IOA_oe         (),
    .IOB_oe         (),
    // The PC-9801-86 has no ADPCM-B sample RAM: the chip's memory data lines carry only what the
    // chip itself drives in its own write cycle, and read zero otherwise, so playback
    // and RAM reads see zeros (open: todo/audio/adpcmb-data-bus.md). The unit latches the lines into
    // its +6 read byte at the end of every memory cycle, a write included (jt08_adpcm_drvB.v
    // `STATE_POST:` ... `bus_dout    <= ram_din;`, while its write strobe is still low),
    // so a 0x108 read after a memory write answers the byte just written, as the Xe10
    // does (docs/probes/XE10T-XE10-OPNA2.TXT `ADB_END st=0C s6=80` after 40 bytes of
    // 0x80; the core read `s6=00`, docs/probes/core/XE10T-CORE-opnasafe-OPNA2.TXT;
    // tb_pc9821_opna_adpcmb_mem). What a read returns after a write of a pattern is not
    // captured (todo/audio/adpcmb-data-bus.md's read-back half).
    // With the Speak Board the lines carry the RAM's byte outside a write cycle, and the
    // chip waits for it (adpcm_rdy).
    .adpcm_addr     (op_adpcm_addr),
    .adpcm_roe      (op_adpcm_roe),
    .adpcm_din      (op_adpcm_wr ? op_adpcm_dout : (spb ? ram_rdata : 8'h00)),
    .adpcm_rdy      (!spb || ram_rdy),
    .adpcm_wr       (op_adpcm_wr),
    .adpcm_dout     (op_adpcm_dout),
    /* verilator lint_on PINCONNECTEMPTY */
    .fm_snd_right   (fm_r),
    .fm_snd_left    (fm_l),
    .psg_snd        (psg_snd),
    .rhythm_we      (rhythm_we),
    .rhythm_waddr   (rhythm_waddr),
    .rhythm_wdata   (rhythm_wdata),
    .host_clr_tmr   (host_clr_tmr),
    .host_tmr       (host_tmr),
    .host_irq_mask  (irq_en)
  );

  // ------------------------------------------------------------------
  // Port read model (NP2kai cbus/board86.c:54-109).
  // ------------------------------------------------------------------
  reg [7:0] last_data;   // last byte written through any data port: NP2kai's s.data

  // ------------------------------------------------------------------
  // The SSG read shadow (the Speak Board register file below). It is ONE block RAM, not 2048 flip-flops plus a
  // 256:1 read mux: one write port and one registered read is a simple dual port,
  // and a block memory holds it for no logic ALMs at all -- where the flop array
  // costs 2.00 registers per ALM (a fit measured 256 flops = exactly 128 ALMs; the report is not kept in the tree)
  // on top of the mux -- while block RAM is the resource this design does NOT
  // bind on. Registers -> block RAM is the profitable direction, and M10K is the
  // right end of it: an MLAB IS a LAB, so parking the array there would spend the
  // BINDING resource to buy back the free one (an MLAB is a LAB configured as memory).
  //
  // THE READ IS REGISTERED, one clk behind sel_lo, and that is free at this
  // port: sel_lo moves on its OWN 0x188/0x18C bus access, never on the 0x18A
  // read that answers from it, and that read is already a waited one
  // (io_rd_wait) whose byte is captured a cycle after the strobe.
  //
  // THE TWO THINGS THAT WOULD SILENTLY BLOCK THE INFERENCE ARE ABSENT BY
  // CONSTRUCTION (the kbd_lut trap, pc9821_kbd.sv's "THE TRANSLATION ROM'S READ IS REGISTERED"
  // comment): the array
  // carries NO reset -- a reset blocks inference exactly as a power-up value on
  // its read register does -- and ssg_rd_q carries no power-up value. A memory's
  // power-up contents are therefore the board's reset values, and a LATER reset
  // is put back through the array's own port by ssg_seed below.
  //
  // no_rw_check: the guest's 0x18A write can land on the address the read port
  // presents that cycle, and what the read returns then is don't-care -- ssg_rd_q
  // samples it and refreshes on the next clk, long before any access answers
  // from it (wrq_mem declares the same thing for the same reason).
  // ------------------------------------------------------------------
  // WITH THE SPEAK BOARD the array is the whole base-bank register file. NP2kai's Speak Board
  // answers 0x18A from it (cbus/boardspb.c spb_i18a `return opna_readRegister(...,
  // nAddress);`, sound/opna.c opna_readRegister `return opna->s.reg[nAddress];`, 0xFF reading
  // 1), and a 0x18E read of any extended select but 0x08 and 0x0F (spb_r10f) from the entry the
  // BASE select names (spb_i18e `return g_opna[opna_idx].s.reg[g_opna[opna_idx].s.addrl];`); its 0x188 and
  // 0x18C writes leave s.data alone, so nothing it reads is an echo of the select. ymfm answers
  // 0 for every register but 0x00-0x0F and 0xFF (ymfm_opn.cpp ym2608::read_data), a lower-ranked
  // reference; the Xe10's select echo (kit 2's RMAP rows below) is the -86's. The entries
  // 0x10-0xFF take guest writes only with the Speak Board and are read only with it; the array
  // stays one M10K (256 x 8 of its 1024 x 8).
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] ssg_reg [0:255];

  integer i;

  // The array's POWER-UP contents are the board's reset values, because a memory
  // cannot be reset (see above). NP2kai opna_reset seeds three of the SSG shadow
  // bytes (sound/opna.c:135-140):
  // reg[7] = 0xbf, reg[14] = 0xff, reg[15] = 0xff. THE MACHINE REFUTES THE
  // reg[7] SEED. Probe OPNAPRO selects SSG register 7 and reads 0x00
  // (docs/probes/OPNA.TXT section CHIPID, `0x18A with 0x188=07 (SSG register 7;
  // the references' reset seed is BF): 00`) on a card the same block proves
  // present (0x188 = FF answers the -86 chip ID 0x01), so the byte is the
  // chip's and not open bus; both software models answer 0xbf and are wrong.
  // The die-shot LLE is with the machine: an SSG read returns the register
  // itself (fmopna_impl.c:2232-2235) and reset loads it from an internal bus
  // that is 0 (:2114-2130). ymfm's SSG resets all-zero as well
  // (ymfm_ssg.cpp:44-47 with ssg_engine::reset :86-93).
  // An earlier analysis argued the other way: master.lib's js_start
  // (rec98 libs/master.lib/js_start.asm:67-72, read reg 7 / and 3Fh / or 80h /
  // write back) turns a 0x00 read into 0x80 - every SSG tone and noise source
  // ROUTED - and that was read as corruption. The capture shows 0x80 is the
  // hardware's own outcome, and it is what makes js_start mean "start the
  // SSG": from a 0xbf read the write-back is 0xbf, i.e. all six sources
  // DISCONNECTED and an SSG that stays silent however the guest programs its
  // periods and amplitudes.
  // SCOPE: this is the BOARD's read shadow, the read the guest sees. The
  // CHIP's own copy of the register (the vendored jt49 regarray[7]) powers up
  // 00 as well: from a fresh boot the Xe10 sounds tone AND noise on an SSG
  // channel given only a tone period and a level, register 7 never written
  // (docs/probes/XAUD-XE10-decode.txt `FRESH R7 ... class=tone+noise`,
  // tb_pc9821_opna_ssg_powon).
  // Register 0x0E is SHADOW-ONLY here - 0x18A answers it from the joystick
  // (opna_i18a, above), so this byte can never be read back - but NP2kai holds
  // 0xFF there and an exact shadow is the point of this block.
  // The entries above 0x0F power up to NP2kai opna_reset's image (sound/opna.c `memset(opna->s.reg
  // + (i * 0x100) + 0x30, 0xff, 0x60);`, `memset(opna->s.reg + (i * 0x100) + 0xb4, 0xc0, 0x04);`,
  // `opna->s.reg[0xff] = 0x01;`, 0 elsewhere).
  initial begin
    for (i = 0; i < 256; i = i + 1) ssg_reg[i] = 8'h00;   // incl. reg 7: the machine's 0x00
    for (i = 48; i < 144; i = i + 1) ssg_reg[i] = 8'hFF;
    for (i = 180; i < 184; i = i + 1) ssg_reg[i] = 8'hC0;
    ssg_reg[14] = 8'hFF;
    ssg_reg[15] = 8'hFF;
    ssg_reg[255] = 8'h01;
  end

  reg [7:0] ssg_rd_q;
  // BYTE-IDENTICAL TO THE FORM THAT INFERS. The array's one read port stays exactly
  // `ssg_rd_q <= ssg_reg[sel_lo]`, with no reset and no power-up value on the register
  // (a reset here, or an initial value there, is what silently puts a table back in LUTs -
  // the RAM-inference trap). Everything the reset fix needs lives on the READ MUX in
  // io_dout and on the write port below, not on this line.
  always @(posedge clk) ssg_rd_q <= ssg_reg[sel_lo];

  // The reset a memory cannot take, written back through its OWN port: one entry per clk for
  // the 256 clk AFTER the reset lifts (during the reset the counter holds 0 and re-writes entry
  // 0 with the same 0x00).
  //
  // THE SWEEP IS THE RESET, AND IT IS ATOMIC FROM THE GUEST'S SIDE BY CONSTRUCTION
  // A bare sweep has NEITHER of the two facts below; both are
  // module state, and neither is a margin against the CPU reset gate's hold:
  //   * ssg_ok[a] means entry a's array word is THIS epoch's byte - the sweep has reached it,
  //     or the guest wrote it since this reset. A read of an entry that is neither answers the
  //     reset image (ssg_reset_byte) instead of the array, so the FIRST 0x18A read after a
  //     reset can never see a pre-reset byte. F1: a read of register 0x0F right after a reset
  //     answered the pre-reset 0x80 while the flop form installed 0xFF.
  //   * the sweep does not touch an entry the guest has written (ssg_ok set by the write path),
  //     so a byte the guest writes is never clobbered by it. F2: a write of reg 0x0A four clk
  //     into the sweep read back the reset 0x00 - same-cycle write priority saved only the
  //     write's own cycle, and the sweep still visited entry 10 later.
  // So a guest write arriving inside the window STICKS (it is not deferred and not lost), and
  // the read side answers the INTENDED post-reset value for the entries the sweep has not
  // reached. Nothing here depends on the ~1-clk margin between the sweep's first 16 clk and the CPU
  // reset gate's 15-cycle hold, which the audit found nothing pinning.
  //
  // Holding the guest off until the sweep finishes would not do: it only DEFERS a write, and a
  // write presented inside the window would still be clobbered (F2). The cost of this form is
  // ssg_ok's 16 flops; the 256-entry array and its inference are untouched.
  //
  // The Speak Board's entries 0x10-0xFF are swept on after entry 0x0F, 256 clk in all, and
  // without ssg_ok: while the sweep runs, a Speak Board write through the board's ports waits
  // (io_wr_wait), the 0x188 select included, so no read can name one of them before it ends.
  function automatic [7:0] ssg_reset_byte(input [7:0] ad);
    ssg_reset_byte = ((ad == 8'h0E) || (ad == 8'h0F) ||
                      ((ad >= 8'h30) && (ad <= 8'h8F))) ? 8'hFF :
                     ((ad >= 8'hB4) && (ad <= 8'hB7))   ? 8'hC0 :
                     (ad == 8'hFF)                      ? 8'h01 : 8'h00;
  endfunction

  reg  [8:0] ssg_seed;                       // 0..255 = the entry being restored; 256, 257 = done
  reg [15:0] ssg_ok;                         // entry's array word is this epoch's byte
  wire       ssg_seed_we = !ssg_seed[8];
  wire [7:0] ssg_seed_ad = ssg_seed[7:0];
  wire [7:0] ssg_seed_da = ssg_reset_byte(ssg_seed_ad);
  wire       ssg_seed_lo = (ssg_seed_ad < 8'h10);
  // reg_ok: the sweep is over and ssg_rd_q has read the array since its last sweep write.
  assign     reg_ok      = (ssg_seed == 9'h101);
  // The guest's shadow write: 0x18A is the data port; below 0x10 it names one of the sixteen
  // SSG entries, and with the Speak Board every select names its entry.
  wire       ssg_guest_we = !reset && host_wr && (op_addr == 2'b01) &&
                            ((sel_lo < 8'h10) || spb);

  always @(posedge clk) begin
    if (reset) begin
      ssg_seed <= 9'd0;
      ssg_ok   <= 16'd0;
    end else begin
      // The sweep visits every entry and skips the ones the guest already wrote; a
      // same-cycle collision leaves that entry's stale word in the array with ssg_ok
      // still low, so the read mux answers the reset image for it and the stale word is
      // never observable (and a later guest write to it sets ssg_ok and is read back).
      if (!reg_ok) ssg_seed <= ssg_seed + 9'd1;
      if (ssg_guest_we && (sel_lo < 8'h10))
        ssg_ok[sel_lo[3:0]] <= 1'b1;
      else if (ssg_seed_we && ssg_seed_lo && !ssg_ok[ssg_seed_ad[3:0]])
        ssg_ok[ssg_seed_ad[3:0]] <= 1'b1;
    end
  end

  // The shadow's write port, in its own block so the array reads as a plain
  // simple dual port (wrq_mem's write port is split out the same way). The guest keeps
  // priority on the cycle it collides, and the sweep skips an entry it must not clobber.
  always @(posedge clk) begin
    if (ssg_guest_we)
      ssg_reg[sel_lo] <= io_din;
    else if (ssg_seed_we && !(ssg_seed_lo && ssg_ok[ssg_seed_ad[3:0]]))
      ssg_reg[ssg_seed_ad] <= ssg_seed_da;
  end

  // REGISTER 0x0F BIT 6, INSL (the input select, undoc98 io_sound.txt `0Fh |R/W|I/O PortB`
  // ... `bit 6: INSL`): with it set the 0x0E read is not the connector's pad, and the six
  // switch lines read released. NP2kai reads the stick only with it clear
  // (sound/fmboard.c fmboard_getjoy `if (!(opna->s.reg[15] & 0x40))`, else `ret = 0xff`
  // for a physical pad), and MAME only with bits 7:6 = 10 (bus/pc98_cbus/pc9801_86.cpp
  // `if((m_joy_sel & 0xc0) == 0x80)`); the two agree on bit 6, which is all this models
  // (bit 7 is where they differ). The power-up 0x0F is 0xFF, the shadow's reset image
  // below, which is the Xe10's read-back after the BIOS (docs/probes/XE10T-XE10-OPNA2.TXT
  // `X OPNA2 IDC b=0188 ext=0 ... r0e=FF r0f=FF`). No capture holds a pad with INSL clear
  // and set (tb_pc9821_opna_insl).
  reg ssg_insl;
  always @(posedge clk) begin
    if (reset)
      ssg_insl <= 1'b1;
    else if (ssg_guest_we && (sel_lo == 8'h0F))
      ssg_insl <= io_din[6];
  end

  always @(posedge clk) begin
    if (reset) begin
      sel_lo    <= 8'h00;
      sel_hi    <= 8'h00;
      last_data <= 8'h00;
      spb_r10f  <= 8'h00;
    end else begin
      // 0x188 sets the low-bank register latch AND the data shadow.
      // NP2kai's opna_o188 (cbus/board86.c:15-20) assigns BOTH s.addrl and
      // s.data, and opna_i18a returns s.data for every low address that is not
      // 0x0E, 0xFF or below 0x10. So a 0x188 write alone must make a following
      // 0x18A read answer the byte just written; with the shadow untouched it
      // would answer whatever the last 0x18A write put there instead.
      if (host_wr && (op_addr == 2'b00)) begin
        sel_lo    <= io_din;
        last_data <= io_din;
      end
      // 0x18C is the extended bank's register latch. It is reached only when
      // the extension is on -- pc9821_iobus and `op_sel` above already gate
      // that, matching NP2kai's opna_o18c, which guards on s.extend. Like
      // opna_o188 it also moves the data shadow a 0x18E read answers from
      // (opna_o18c: s.addrh = dat; s.data = dat;) -- without that, a 0x18C
      // write followed by a 0x18E read answers the previous 0x18A/0x18E byte
      // instead of the select byte just written.
      if (host_wr && (op_addr == 2'b10)) begin
        sel_hi    <= io_din;
        last_data <= io_din;
      end
      // 0x18A writes the byte into the chip and into the shadow the read
      // answers from (the shadow's own write port is beside its declaration).
      if (host_wr && (op_addr == 2'b01))
        last_data <= io_din;
      // 0x18E is the extended bank's data byte, and NP2kai's opna_i18e
      // (cbus/board86.c:93-109) only reads the CHIP for addrh 0x08 and 0x0F;
      // every other extended address returns s.data. Answering the chip for all
      // of them is a wider read than the board gives.
      if (host_wr && (op_addr == 2'b11)) begin
        last_data <= io_din;
        if (sel_hi == 8'h0F) spb_r10f <= io_din;
      end
    end
  end

  // THE -86's 0x108 READ OUTSIDE MEMORY MODE. The die answers a 0x108 read from one latch that a 0x108 write
  // and a memory read cycle load, and reset leaves (YM2608-LLE fmopna_impl.c:4011-4022, `if (write8 || w25)`
  // ... `chip->ad_mem_data_l3 = t3;`, `if (read8)` ... `chip->data_bus1 |= chip->ad_mem_data_l3 & 255;`).
  // With 0x100 bit 5 clear the unit runs no memory cycle, so the read answers the byte last written, every
  // time (docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt `L3 w=5A 18E=5A,5A,5A`), where jt08_adpcm_drvB.v's CPU
  // mode answers 00 (`bus_dout <= 8'd0;`). In memory mode the unit's own byte is kept (op_dout).
  reg       adb_mem;     // 0x100 bit 5, at the guest's write
  reg [7:0] adb_l3;      // the last byte written to 0x108; reset leaves it
  initial adb_l3 = 8'h00;
  always @(posedge clk) begin
    if (reset) adb_mem <= 1'b0;
    else if (host_wr && (op_addr == 2'b11)) begin
      if (sel_hi == 8'h00) adb_mem <= io_din[5];
      if (sel_hi == 8'h08) adb_l3  <= io_din;
    end
  end

  // The read of the shadow entry sel_lo names, through the sweep above: an entry below 0x10 this
  // epoch's sweep has not restored (and the guest has not written) still holds its PRE-reset
  // byte in the array, so the read answers the reset image instead; ssg_rd_q is the array's own
  // plain registered read. An entry above 0x0F (the Speak Board's) needs no ssg_ok: sel_lo leaves its reset 0x00 only through a 0x188 write, which
  // waits out the sweep.
  wire [7:0] reg_rd = (sel_lo < 8'h10) ? (ssg_ok[sel_lo[3:0]] ? ssg_rd_q
                                                               : ssg_reset_byte(sel_lo))
                                       : ssg_rd_q;

  always @* begin
    case (op_addr)
      // Chip status: the chip's flags with BUSY replaced by the queue's back-pressure
      // (wrq_busy, see its declaration), bits 6:2 the last read byte's (xs_bus).
      2'b00: io_dout = spb ? {wrq_busy, op_dout[6:0]} : {wrq_busy, xs_bus, op_dout[1:0]};
      // The board's joystick register, register 0x0E: the connector's six switch lines while
      // 0x0F bit 6 (INSL, ssg_insl above) is clear, released while it is set, active low (NP2kai fmboard_getjoy, which returns its result masked to 0x3F). The
      // two upper bits stay 1: NP2kai ORs the chip's own interrupt flags into them
      // (sound/fmboard.c:92-93), and the machine's idle byte with no pad is 0xFF (probes/JOY.TXT),
      // so only the six switch lines are this register's live part.
      // Register 0x10 (the rhythm dump/key) reads 0xFF while 0xA460 bit 0 holds the
      // extension closed: the Xe10 reads FF there with the extension closed and the select
      // echo 10 once it is open, while 0x20 echoes 20 both ways (docs/probes/
      // XE10T-XE10-OPNA2.TXT `X IDC b=0188 ext=0 ... r10=FF r20=20`, `ext=1 ... r10=10`).
      // NP2kai answers s.data (the echo) either way. With the extension closed, the kit-1
      // read map widens it: every rhythm register 0x10-0x1F, 0x22 (LFO) and 0x29 (the IRQ
      // enable) read FF, 0x20-0x2F otherwise echo the select (docs/probes/KIT1-XE10-YM29.TXT
      // `READMAP b=0188 r00= ... r10= FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF r20= 20
      // 21 FF 23 24 25 26 27 28 FF 2A`, with `BASE b=0188 ... a460=40`: bit 0 closed), and
      // 0x29 reads FF before and after each write of 1F, 03, 02, 01 and 00 (`RD29 v29=1F
      // pre=FF post=FF` ... `RD29 v29=00 pre=FF post=FF`). ymfm and qemu answer 00 for every
      // register but 0x00-0x0F and 0xFF (ymfm_opn.cpp ym2608::read_data, qemu fmopn.c
      // ym2608_read `case 1:`), NP2kai s.data (cbus/board86.c opna_i18a): the machine rules.
      // Kit 2's full sweep (docs/probes/KIT2-XE10-OPNA4.TXT:126-159) adds 0xB4-0xB7 (FF while
      // closed, `RMAP_C rB0=B0B1B2B3FFFFFFFFB8B9`) and shows the rest of 0x30-0xFE echo the
      // select both ways, and every select 0x10-0xFE echo it with the extension open
      // (`RMAP_O r10=101112131415161718191A1B1C1D1E1F`, `RMAP_O rB0=B0B1B2B3B4B5B6B7B8B9`).
      2'b01: io_dout = (sel_lo == 8'h0E) ? {2'b11, ssg_insl ? 6'h3F : joystick} :
                       (sel_lo == 8'hFF) ? 8'h01 :    // the -86 chip ID
                       spb ? reg_rd :
                       (!extend && reads_ff_closed(sel_lo)) ? 8'hFF :
                       (sel_lo < 8'h10)  ? reg_rd : last_data;
      // Extended status. Bit 7 is the chip's BUSY (jt12_dout 2'b10: {busy, 0,
      // adpcmb_flag2, flag_B, flag_A}), replaced as at 0x188 (an ADPCM-B write, extension open, is busy as an
      // FM write is: docs/probes/XE10T-XE10-OPNA2.TXT `T OPNA2 BUSY_ADB100 trials=128 busy_pit=10/11/73 polls=1/1/29`).
      // On the -86 bit 6, which the die leaves undriven (YM2608-LLE fmopna_impl.c:5670-5688, `if (chip->read2)`
      // sets bits 7 and 5-0), is the last read byte's, as at 0x188: docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt
      // `MSK m=1C 18C=40,40`, `MSK m=00 18C=48,48`. It does not always hold: the same file's
      // `EXR xsel=08 ... 18E=FF st188=7C,48 b62=7C st18C=48,08`, where an earlier take read 48,48.
      2'b10: io_dout = !extend ? 8'hFF :
                       spb     ? {wrq_busy, op_dout[6:0]} : {wrq_busy, xs_bus[6], op_dout[5:0]};
      // Extended data: the chip answers only for addrh 0x08 and 0x0F; every
      // other extended register reads back the data shadow (NP2kai opna_i18e), with the
      // Speak Board the base-bank entry sel_lo names, and 0x0F the byte last written there
      // (spb_i18e).
      default: io_dout = !extend          ? 8'hFF :
                         (sel_hi == 8'h08) ? ((spb || adb_mem) ? op_dout : adb_l3) :
                         (sel_hi == 8'h0F) ? (spb ? spb_r10f : op_dout) :
                         spb               ? reg_rd : last_data;
    endcase
  end

  // ------------------------------------------------------------------
  // Output: the clamped FM+ADPCM junction + the AC-coupled (zero-mean) SSG,
  // carried in 20 bits. The FM+ADPCM sum was already clamped to 16 bits at the
  // jt08_acc junction (ymfm's clamp16, ymfm_opn.cpp:1407-1413); the SSG joins
  // here, after that clamp, and the chain's LAST saturation is the final DAC
  // (pc9821_audio_out's output word).
  //
  // THE JOIN IS psg * 33/16 = the upstream PC-88 board-mix BASELINE (psg << 2)
  // times the -86 board's SSG:FM summing ratio, MEASURED from paired SNDTEST
  // captures.
  //   * baseline = psg << 2: upstream PC-88's heard board mix joins the SSG at
  //     `psg_snd => sndPSG(13 downto 2)` (PC88MiSTer.vhd:2505, joined at
  //     :2509-2513) and qemu's closed ratio SSG_ch:FM_op = 8,160:8,192 = 1.0
  //     (pc98-opna.c:372 `PSG_calc(s->ssg) << 1` over emu2149's
  //     voltbl[vol] << 4) puts one max SSG channel at 1,023 << 2 = 4,092 in our
  //     junction units (jt49_exp's LUT peaks at 1,023), where our chip-side
  //     junction runs at HALF qemu's absolute scale - the FM operator is
  //     +/-4,096 (jt08_acc `opext >>> 1`; qemu's `lt >>= 1 ... // shift right
  //     verified on real YM2608`, hw/audio/fmopn.c:3023-3025) and a full drum
  //     is +/-15,352 (((2047<<4)*15)>>5 & ~3; jt08_adpcm_gain = ymfm
  //     adpcm_a_channel::output, ymfm_adpcm.cpp:223-243), where qemu's
  //     junction carries 8,192 and 30,720 (fmopn.c init_tables "13 bits
  //     here"; :2689 + out_adpcm<<1).
  //   * the -86 board trim, MEASURED (the die stops at its pins: the SSG is
  //     `o_analog`, a separate mono ANALOG pin, fmopna_impl.c:2438-2441, while
  //     FM+ADPCM leave as the YM3016 DAC word - so the ratio between the two
  //     paths is the BOARD's analog summing network and is in NO chip model).
  //     SNDTEST (the same register stimulus) ran on the real Xe10 twice and on this core once, with
  //     un-normalised line-out recordings; the WITHIN-SIDE ratio
  //     SSG(max)/FM(max) is immune to the two recorders' unrelated gains. It is
  //     measured on each segment's own STEADY-STATE plateau by class (SEG 07's
  //     440 Hz square against SEG 01's 440 Hz sine; the plateau reader and the
  //     pairing are tools/debug/sndtest_balance.py, output in
  //     docs/probes/SNDTEST-balance-2026-09-25.txt):
  //       XE10 + PMD -8.79 dB   XE10 no PMD -8.79 dB   this core -3.03 dB
  //     and the INDEPENDENT second pairing (the SSWP 100 Hz row against the
  //     FSWP 100 Hz row, both nominal 0 dB) agrees to 0.05 dB on every file
  //     (-8.75, -8.74, -2.99). The machine reproduced itself to 0.01 dB across
  //     the two sessions, so 5.76 dB of SSG leg is hot and the FM leg is taken
  //     as right - which is also the physically sensible direction (the board's
  //     summing network attenuates the SSG against the FM).
  //     psg_snd * 33/16 = 2.0625 is -5.756 dB off the psg << 2 baseline, i.e.
  //     it lands this core at -8.77 dB against the machine's -8.79 (0.02 dB),
  //     where the nearest single-shift constant (psg << 1, -6.02 dB) lands at
  //     -9.03 and misses by 0.26 dB - real, not noise, at a repeatability of
  //     0.01-0.05 dB.
  //     tb_pc9821_opna_sndtest_balance measures -2.99 dB with a psg << 2 join,
  //     i.e. the capture and the RTL agree to 0.04 dB on this side.
  //     The analog capture chain cannot have distorted this ratio materially:
  //     the machine's own SSG sweep is flat within 0.35 dB from 100 Hz to 4 kHz
  //     and its FM sweep within 0.1 dB to 2 kHz (the chains' own response was
  //     measured too), the SSG square's
  //     harmonics are intact on the machine (its 3rd is -9.5 dB, the ideal
  //     -9.54), and the FM at 440 Hz is a sine whose power is below 1 kHz.
  //     tb_pc9821_opna_sndtest_balance is the fail-first for this number, with
  //     the expected ratio taken from the capture rows above.
  //   * the drum/FM side is unchanged and die-exact (drum-hit/bed matches the
  //     machine to 0.0 +/- 0.3 dB paired; the die's gain laws are 0-mismatch
  //     against YM2608-LLE).
  //   * for the FM/SSG BALANCE the upstream PC-88 Verilog is the baseline OVER
  //     NP2kai's absolute SSG gain (a software mix knob), and the real machine
  //     outranks both for the board trim (AGENTS.md, evidence order).
  //     ymfm's s_amplitudes[31] = 16,382/ch (its MixTo1 2/3
  //     mix puts a max channel at 0.333 of its clamp rail, 6.4-7.5 dB above
  //     the machine's ~0.14-0.16, 20*log10(0.333/0.14..0.16)) and NP2kai's vol_ssg absolutes are
  //     deliberately unused. The baseline and the correction are stated
  //     separately above because they answer different errors: the units
  //     (qemu-full vs our half-scale junction) and the board trim
  //     (recordings).
  // The -86 board AC-COUPLES the SSG before it is summed into the YM3016 FM/DAC
  // output: the SSG leaves pin 27 with a ~2 V DC offset (a YM2149-style unipolar
  // output, which jt49 models), passes the series coupling capacitor C7C1, and
  // only then is summed equally into L/R.
  // A series cap is a 1-pole high-pass:
  //   y[n] = x[n] - x[n-1] + a*y[n-1],  a = 1 - 2^-N
  // clocked on the SSG's own sample rate. The SSG sample word (jt49's `sound`,
  // jt49.v:174-193 `assign elin = {2'd0,lin}`) updates once every 4 clk_en_ssg pulses;
  // jt12_div divides cen by 4 for the SSG at the YM2608 reset setting
  // (jt12_div.v:67-70 `ssg_pres = 3'd3`), so that is
  // once every 16 cen = 7.9872 MHz / 16 = 499.2 kHz. N=14 puts the cutoff at
  // fc = fs*2^-N/2pi ~= 4.85 Hz - coupling-cap-like and well below 20 Hz (the
  // exact -86 cap value is not published, so this corner is chosen, not sourced).
  //
  // The filter runs on the JOIN-SCALE integer, not the raw 12-bit psg_snd: one
  // max channel (jt49_exp's LUT peak 1,023) is then a 0..2,109 square wave the
  // mix carries (three channels: 0..6,329), which is what the AC coupling has
  // to centre. The join's floor is <=15/16 LSB on values that are not multiples
  // of 16 - at most -62 dB relative to a max channel - and the coupling removes
  // whatever DC is left either way. The
  // accumulator keeps SSG_DC_F=16 fractional bits so
  // the a=1-2^-N leak term is never truncated to zero (the DC-blocker precision
  // trap): the DC component scaled by 2^F is far above 2^N, so (state >>> N) is
  // non-zero and the DC is actually removed, not merely shrunk. The state is a
  // continuous DSP register clocked by a clock-enable (ssg_cen), which the
  // Single-Cycle Event Discipline permits; ssg_cen is a 1-clk pulse with exactly
  // one consumer (this filter).
  localparam integer SSG_DC_N = 14;   // a = 1 - 2^-14; fc ~= 4.85 Hz at 499.2 kHz
  localparam integer SSG_DC_F = 16;   // accumulator fractional bits (2^-16 per LSB)

  reg  [3:0]         ssg_div;         // cen / 16 = the SSG sample rate (499.2 kHz)
  reg  signed [17:0] ssg_x_prev;      // previous join-scale SSG sample (psg * 33/16)
  reg  signed [31:0] ssg_hp_state;    // 1-pole high-pass state, 16 fractional bits
  wire               ssg_cen = cen & (ssg_div == 4'd15);
  // THE JOIN UNIT (the big comment above): psg_snd * 33/16 - the psg << 2
  // baseline times the MEASURED board trim 33/64. The multiply is 12x6 bits;
  // the three-channel maximum 3,069 joins at 6,329, inside the 18-bit signed
  // path (131,071) with ssg_d likewise bounded.
  localparam [5:0]   SSG_JOIN_NUM   = 6'd33; // join = psg_snd * SSG_JOIN_NUM / 16
  localparam integer SSG_JOIN_SHIFT = 4;
  wire [17:0]        ssg_prod = psg_snd * SSG_JOIN_NUM;       // 0..135,135
  wire signed [17:0] ssg_x    = ssg_prod >> SSG_JOIN_SHIFT;   // >>4 -> 0..8,445
  wire signed [17:0] ssg_d    = ssg_x - ssg_x_prev;           // ±8,445, fits 18-bit signed
  wire signed [31:0] ssg_dw   = $signed({{14{ssg_d[17]}}, ssg_d});  // sign-extend to the accumulator width
  // The AC-coupled (zero-mean) SSG term at the mix join, sign-extended to 20 bits.
  wire signed [19:0] ssg_ac  = { {4{ssg_hp_state[31]}}, ssg_hp_state[31:16] };

  always @(posedge clk) begin
    if (reset) begin
      ssg_div      <= 4'd0;
      ssg_x_prev   <= 18'sd0;
      ssg_hp_state <= 32'sd0;
    end else begin
      if (cen) ssg_div <= ssg_div + 4'd1;
      if (ssg_cen) begin
        ssg_x_prev   <= ssg_x;
        ssg_hp_state <= (ssg_dw <<< SSG_DC_F) + ssg_hp_state - (ssg_hp_state >>> SSG_DC_N);
      end
    end
  end

  wire signed [19:0] mix_l = fm_l + ssg_ac;
  wire signed [19:0] mix_r = fm_r + ssg_ac;

  assign snd_l = mix_l;
  assign snd_r = mix_r;

  assign irq = ~op_irq_n;

endmodule

`default_nettype wire
