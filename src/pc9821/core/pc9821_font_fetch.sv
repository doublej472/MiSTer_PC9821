// 8-dword font burst adapter bridging the CG glyph requester to SDRAM port 1 (fmem_*).
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Resets remaining-beat counter
//    `font_left` to 0 (aborting tracking of any in-flight burst).
// 2. Handshake:
//    - Request side: `font_req` is a HELD LEVEL (not a 1-cycle pulse); `fmem_valid` asserts
//      combinationally when `font_req && (font_left == 0)`. Callers MUST keep `font_req`,
//      `pack_base`, and `font_req_addr` stable while `fmem_valid && !fmem_ready` until the
//      1-cycle `fmem_ready` accept pulse latches `FONT_BURST_WORDS` beats owed into `font_left`
//      (matching SDRAM port payload-stability rules). A request asserted while `font_left != 0`
//      is deferred while held and issues on the first cycle after the final beat returns
//      `font_left` to 0.
//    - Response side: `fmem_resp_valid` (1-cycle pulse per returning dword) passes straight
//      through to `font_word_valid` with `fmem_dout -> font_word_data` (0-cycle combinational
//      latency) and decrements `font_left`.
//    - Because `font_issue` requires `font_left == 0` while `fmem_resp_valid` requires
//      `font_left != 0`, accept and beat-decrement are inherently non-coincident.
// 3. Latency & mode asymmetry: read-only burst port; `fmem_burst` is constantly
//    `FONT_BURST_WORDS` (8 dwords = 32 bytes, one 16x16 JIS glyph); 0-cycle combinational
//    request and response forwarding.
// 4. Packing & valid ranges:
//    - `FONT_BURST_WORDS` must be non-zero (`1..15`, elaboration-guarded).
//    - `pack_base[26:0]` must be 1 MiB aligned (`pack_base[19:0] == 0`) with
//      `pack_base + sdram_pkg::SDRAM_PACK_BYTES` inside installed 27-bit SDRAM capacity.
//    - `font_req_addr[18:0]` is a dword-aligned (`[1:0] == 0`) byte offset within the 512 KiB
//      `FONT.ROM` region (`0 .. 19'h7_FFFF - 4 * FONT_BURST_WORDS + 1`, i.e. `0..19'h7_FFE0`
//      for 8-dword bursts) so `fmem_addr = pack_base + SDRAM_FONT_OFF + {8'd0, font_req_addr}`
//      does not wrap 27 bits or cross past the font region.
//    - `fmem_resp_valid` MUST NOT assert when `font_left == 0` (enforced via sim-only `$fatal`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_font_fetch #(
    parameter [3:0] FONT_BURST_WORDS = 4'd8
) (
    input  wire        clk,
    input  wire        reset,

    input  wire [26:0] pack_base,
    input  wire [18:0] font_req_addr,
    input  wire        font_req,
    output wire        font_word_valid,
    output wire [31:0] font_word_data,

    output wire [26:0] fmem_addr,
    output wire        fmem_valid,
    output wire [3:0]  fmem_burst,
    input  wire        fmem_ready,
    input  wire [31:0] fmem_dout,
    input  wire        fmem_resp_valid
);

  generate
    if (FONT_BURST_WORDS == 4'd0) begin : g_bad_burst_words
      pc9821_font_fetch_requires_nonzero_burst_words u_err ();
    end
  endgenerate

  reg  [3:0] font_left;
  wire       font_issue = font_req && (font_left == 4'd0);

  assign fmem_addr       = pack_base + sdram_pkg::SDRAM_FONT_OFF + {8'd0, font_req_addr};
  assign fmem_valid      = font_issue;
  assign fmem_burst      = FONT_BURST_WORDS;
  assign font_word_valid = fmem_resp_valid;
  assign font_word_data  = fmem_dout;

  always @(posedge clk) begin
    if (reset) begin
      font_left <= 4'd0;
    end else if (font_left != 4'd0) begin
      if (fmem_resp_valid) font_left <= font_left - 4'd1;
    end else if (font_issue && fmem_ready) begin
      font_left <= FONT_BURST_WORDS;
    end
  end

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && fmem_resp_valid && (font_left == 4'd0))
      $fatal(1, "pc9821_font_fetch: fmem_resp_valid asserted with font_left == 0");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
