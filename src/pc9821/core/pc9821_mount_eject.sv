// Turns per-slot eject actions into an img_mounted event with img_size 0. The size is valid only while img_mounted is
// set: sys/hps_io.sv:158-159 `valid only for active bit in img_mounted`.
//
// Port contract:
// - Clock / reset: single `clk` domain; no reset port. All internal state is power-up-only
//   (initialized to 0) so mount/eject tracking persists across guest and system resets.
// - Handshake:
//   * `hps_mounted[N-1:0]`: active-high host mount strobe (1-cycle pulse or multi-cycle held
//     level matching `sys/hps_io.sv`). `hps_size[63:0]` and `hps_readonly` must be valid on
//     every cycle `|hps_mounted` is asserted and apply jointly to all bits asserted in that cycle.
//     A multi-cycle held level with constant `{hps_readonly, hps_size}` produces one continuous
//     event; two distinct same-slot events with identical `{hps_readonly, hps_size}` require a
//     >=1-cycle low gap on `hps_mounted[i]`. Adjacent same-slot pulses with changed
//     `{hps_readonly, hps_size}` are automatically split by a 1-cycle low bubble on `img_mounted`
//     using a 1-deep defer register so each event produces its own rising edge with stable
//     metadata (a third distinct host mount arriving while the defer slot is blocked by a bubble
//     is forbidden and sim-asserted `$fatal`).
//   * `eject_req[N-1:0]`: rising-edge-detected per-slot eject requests latched into pending mask
//     `pend` (R3/R4: a new rising edge wins over simultaneous issue; may be tied 0 when unused).
//   * `img_mounted[N-1:0]`, `img_size[63:0]`, `img_readonly`: registered outputs.
// - Latency / mode asymmetry: 2-cycle latency for normal host mounts (3 cycles for a deferred
//   same-slot split) through stage 1 + 1-stage static stage; 1-cycle latency for queued ejects
//   (`issue` -> `mounted_q` with `img_size = 0` and `img_readonly = 0`). At most one slot ejects
//   per cycle (lowest set bit of `pend`), gated by `quiet` (`~|hps_mounted && ~|hps_d &&
//   ~|def_mask && ~|(pick & mounted_q)`) so mounts and ejects never collide or merge.
// - Packing / valid ranges: `N` >= 1 (elaboration-guarded, default 4); bit `i` of
//   `hps_mounted`, `eject_req`, and `img_mounted` selects slot `i` (`0..N-1`);
//   `hps_size`/`img_size` are 64-bit byte counts (`0` on eject); `hps_readonly`/`img_readonly`
//   is a 1-bit read-only flag (`0` on eject), shared across all slots asserted in the same cycle.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_mount_eject #(
    parameter integer N = 4
) (
    input  wire         clk,
    input  wire [N-1:0] hps_mounted,
    input  wire [63:0]  hps_size,
    input  wire         hps_readonly,
    input  wire [N-1:0] eject_req,
    output wire [N-1:0] img_mounted,
    output wire [63:0]  img_size,
    output wire         img_readonly
);

  generate
    if (N < 1) begin : g_bad_n
      pc9821_mount_eject_requires_n_ge_1 bad_n ();
    end
  endgenerate

  reg [N-1:0] eject_q;
  reg [N-1:0] pend;
  reg [N-1:0] hps_d;
  reg [N-1:0] mounted_q;
  reg [63:0]  hps_size_d;
  reg         hps_ro_d;
  reg [N-1:0] def_mask;
  reg [63:0]  def_size;
  reg         def_ro;
  wire [63:0] size_q;
  wire        readonly_q;
  initial begin
    eject_q    = {N{1'b0}};
    pend       = {N{1'b0}};
    hps_d      = {N{1'b0}};
    mounted_q  = {N{1'b0}};
    hps_size_d = 64'd0;
    hps_ro_d   = 1'b0;
    def_mask   = {N{1'b0}};
    def_size   = 64'd0;
    def_ro     = 1'b0;
  end

  wire         def_active      = |def_mask;
  wire         meta_chg        = ({hps_readonly, hps_size} != {hps_ro_d, hps_size_d});
  wire         same_slot_split = (|(hps_mounted & hps_d)) && meta_chg;
  wire         def_overlap     = |(def_mask & hps_d);
  wire         hps_matches_def = (hps_mounted == def_mask) &&
                                 ({hps_readonly, hps_size} == {def_ro, def_size});

  wire [N-1:0] eject_ev = eject_req & ~eject_q;
  wire [N-1:0] pick     = pend & (~pend + {{(N-1){1'b0}}, 1'b1});
  wire         quiet    = ~|hps_mounted && ~|hps_d && ~def_active && ~|(pick & mounted_q);
  wire [N-1:0] issue    = quiet ? pick : {N{1'b0}};
  // R3/R4: set (new eject edge) wins over clear (current issue) so coincident presses are not lost.
  wire [N-1:0] pend_n   = (pend & ~issue) | eject_ev;

  always @(posedge clk) begin
    eject_q <= eject_req;
    pend    <= pend_n;
  end

  // Stage 1 captures hps_size/hps_readonly on the active hps_mounted cycle (sys/hps_io.sv:158-159).
  // When an adjacent pulse hits an active slot with different metadata, insert a 1-cycle bubble on
  // hps_d and defer the new mount in def_* so each event emits a distinct rising edge with stable size/ro.
  always @(posedge clk) begin
    mounted_q <= hps_d | issue;
    if (def_active) begin
      if (def_overlap) begin
        hps_d <= {N{1'b0}};
      end else begin
        hps_d      <= def_mask;
        hps_size_d <= def_size;
        hps_ro_d   <= def_ro;
        if ((|hps_mounted) && !hps_matches_def) begin
          def_mask <= hps_mounted;
          def_size <= hps_size;
          def_ro   <= hps_readonly;
        end else begin
          def_mask <= {N{1'b0}};
        end
      end
    end else if (same_slot_split) begin
      hps_d    <= {N{1'b0}};
      def_mask <= hps_mounted;
      def_size <= hps_size;
      def_ro   <= hps_readonly;
    end else begin
      hps_d <= hps_mounted;
      if (|hps_mounted) begin
        hps_size_d <= hps_size;
        hps_ro_d   <= hps_readonly;
      end else if (|issue) begin
        hps_size_d <= 64'd0;
        hps_ro_d   <= 1'b0;
      end
    end
  end
  pc9821_static_stage #(.W(65), .DEPTH(1)) u_size_stage (
      .clk(clk), .d((|issue) ? 65'd0 : {hps_ro_d, hps_size_d}), .q({readonly_q, size_q}),
      .chk_en((|mounted_q) && ~(|issue) && ~(|hps_d)));
  assign img_mounted  = mounted_q;
  assign img_size     = size_q;
  assign img_readonly = readonly_q;

  // synthesis translate_off
  reg [N-1:0] issue_q;
  initial issue_q = {N{1'b0}};
  always @(posedge clk) issue_q <= issue;
  always @(posedge clk) begin
    if (def_active && def_overlap && (|hps_mounted))
      $fatal(1, "pc9821_mount_eject: host mount burst overflowed 1-deep same-slot split buffer");
    if ((|issue) && (|hps_d))
      $fatal(1, "pc9821_mount_eject: an eject issued while hps_io is mounting (size mux collision)");
    if ((issue & (issue - {{(N-1){1'b0}}, 1'b1})) != {N{1'b0}})
      $fatal(1, "pc9821_mount_eject: more than one slot ejected in one cycle");
    if ((|(issue & mounted_q)) || (|(issue_q & (hps_d | issue))))
      $fatal(1, "pc9821_mount_eject: an eject joined another event's level on its slot");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
