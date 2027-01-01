// MiSTer ioctl -> hidden PC-9821 firmware-pack writer.
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain; active-high synchronous `reset`.
//    - Warm-reset persistence: `rom_ready`, `load_error`, `saw_download`, `cpu_run`, and `got_last` survive
//      warm resets when no download is in flight (initialized to 0 at power-up on internal registers).
//    - Mid-download reset abort: asserting `reset` while `download_d || busy || incoming` aborts the transfer,
//      latches `load_error = 1`, `saw_download = 1`, clears `rom_ready`/`cpu_run`/`got_last`, and ignores
//      further words until `selected` drops (`dl_aborted`).
// 2. Handshakes:
//    - `ioctl_*` slave (`ioctl_download`, `ioctl_index[15:0]`, `ioctl_wr`, `ioctl_addr[26:0]`,
//      `ioctl_dout[15:0]`, `ioctl_wait`): active when `ioctl_download && (ioctl_index == IOCTL_INDEX)`.
//      `ioctl_wr` is a 1-cycle strobe that must not arrive while `busy` (`ioctl_wait` ignored -> sim `$fatal`).
//      `ioctl_wait = selected && busy` asserts 1 cycle after accepting a word and stays high while `selected`
//      and the write(s) are in flight; if `selected` drops mid-write, `ioctl_wait` drops immediately even
//      though any in-flight `mem_valid` (and pending `S_GAP -> S_SHADOW` tee) continues draining to completion.
//    - `mem_*` write-only master (`mem_valid`, `mem_ready`, `mem_addr[31:0]`, `mem_din[31:0]`, `mem_be[3:0]`,
//      `mem_burstcount[7:0]`, `mem_write`): `mem_write = 1'b1`, `mem_burstcount = 8'd1`; `mem_valid` asserts
//      1 cycle after accepting an `ioctl_wr` (`S_IDLE -> S_PACK`) and holds high until `mem_ready` is sampled
//      high. Shadow-spliced words insert a 1-cycle `S_GAP` bubble (`mem_valid = 0`, `ioctl_wait` still high
//      while `selected`) before asserting `mem_valid` again in `S_SHADOW`.
// 3. Status outputs & latency/mode asymmetry:
//    - `saw_download`: latches `1` on first download start or mid-download reset abort (persists across reset).
//    - `load_error`: latches `1` on odd/out-of-range `ioctl_addr`, short download (missing final word
//      `PACK_BYTES - 2`), or mid-download reset; cleared on a fresh download start (`sel_edge`).
//    - `rom_ready`: `1` after an error-free download finishes writing `PACK_BYTES - 2`, `selected` drops, and
//      writes drain; drops on new download start or error; persists across warm resets. A new download starting
//      (`sel_edge`) while an earlier download's final write is still draining invalidates the stale `last_pending`
//      so the draining write never sets `got_last` for the new download.
//    - `cpu_run`: registered `rom_ready && !load_error` every cycle (clears immediately on mid-download reset).
//    - Shadow splice (`tools/images/pack_layout.py`): words whose dword-aligned offset `off = {ioctl_addr[26:2], 2'b00}`
//      lies in `[TOP_BANK_OFF, TOP_BANK_OFF + TOP_BANK_BYTES)` (`0x0002_0000..0x0002_7FFF`, 32 KiB top BIOS bank)
//      issue a second write (`S_PACK -> S_GAP -> S_SHADOW`) to `shadow_base + off[14:0]`.
// 4. Packing / valid ranges & alignments:
//    - `PACK_BYTES`: even byte size in `2..27'h010_0000` (1 MiB max), enforced by elaboration guard.
//    - `pack_base[31:0]` must be 1 MiB-aligned (`[19:0] == 0`); `shadow_base[31:0]` must be 32 KiB-aligned
//      (`[14:0] == 0`), both sim-asserted `$fatal`.
//    - `ioctl_addr[26:0]`: valid words are even (`!ioctl_addr[0]`) and `< PACK_BYTES`; odd or out-of-range
//      addresses are legal inputs handled fail-closed (`load_error <= 1`, no `mem_*` write). `ioctl_addr[1]`
//      selects the upper (`4'b1100`) vs lower (`4'b0011`) 16-bit lane of `mem_din`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_rom_loader #(
    parameter [15:0] IOCTL_INDEX = 16'd0,
    parameter [26:0] PACK_BYTES = 27'h010_0000
) (
    input wire clk,
    input wire reset,

    input  wire [31:0] pack_base,
    input  wire [31:0] shadow_base,

    input  wire        ioctl_download,
    input  wire [15:0] ioctl_index,
    input  wire        ioctl_wr,
    input  wire [26:0] ioctl_addr,
    input  wire [15:0] ioctl_dout,
    output wire        ioctl_wait,

    output reg         mem_valid,
    input  wire        mem_ready,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_din,
    output reg  [3:0]  mem_be,
    output wire [7:0]  mem_burstcount,
    output wire        mem_write,

    output wire        rom_ready,
    output wire        load_error,
    output wire        saw_download,
    output wire        cpu_run
);

  reg download_d;
  wire selected = ioctl_download && (ioctl_index == IOCTL_INDEX);
  wire incoming = selected && ioctl_wr;
  wire address_ok = (ioctl_addr < PACK_BYTES) && !ioctl_addr[0];

  /* verilator lint_off PROCASSINIT */
  reg rom_ready_r    = 1'b0;
  reg load_error_r   = 1'b0;
  reg cpu_run_r      = 1'b0;
  reg saw_download_r = 1'b0;
  reg got_last       = 1'b0;
  reg dl_aborted     = 1'b0;
  /* verilator lint_on PROCASSINIT */
  assign rom_ready    = rom_ready_r;
  assign load_error   = load_error_r;
  assign saw_download = saw_download_r;
  assign cpu_run      = cpu_run_r;

  localparam [31:0] TOP_BANK_OFF   = 32'h0002_0000;
  localparam [31:0] TOP_BANK_BYTES = 32'h0000_8000;
  wire [31:0] stage_off    = {5'd0, ioctl_addr[26:2], 2'b00};
  wire        stage_in_top = (stage_off >= TOP_BANK_OFF) &&
                             (stage_off < (TOP_BANK_OFF + TOP_BANK_BYTES));

  generate if ((PACK_BYTES < 27'd2) || PACK_BYTES[0] || (PACK_BYTES > 27'h010_0000)) begin : g_pack_bytes
    pc9821_rom_loader_invalid_pack_bytes pack_bytes ();
  end endgenerate

  localparam [1:0] S_IDLE   = 2'd0;
  localparam [1:0] S_PACK   = 2'd1;
  localparam [1:0] S_GAP    = 2'd2;
  localparam [1:0] S_SHADOW = 2'd3;

  reg  [1:0]  state;
  reg         tee_needed;
  reg         last_pending;
  wire        busy = (state != S_IDLE);

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && ((pack_base[19:0] != 20'd0) || (shadow_base[14:0] != 15'd0)))
      $fatal(1, "pc9821_rom_loader: pack_base %08x is not MiB-aligned or shadow_base %08x not 32 KiB-aligned",
             pack_base, shadow_base);
    if (!reset && incoming && busy)
      $fatal(1, "pc9821_rom_loader: ioctl_wr arrived while busy (ioctl_wait ignored)");
  end
  // synthesis translate_on

  wire sel_edge     = selected && !download_d && !dl_aborted;
  wire dl_end       = download_d && !selected;
  wire accept_word  = (state == S_IDLE) && incoming && !dl_aborted && address_ok;
  wire write_done   = ((state == S_PACK) && mem_ready && !tee_needed) ||
                      ((state == S_SHADOW) && mem_ready);
  // Gate stale final-word completions when a new download begins (sel_edge) so an in-flight write
  // from an earlier download can never mark the new download complete.
  wire got_last_set = last_pending && write_done && !sel_edge;
  // R2 single next-state expression for last_pending across all states.
  wire last_pending_nx = accept_word ? (ioctl_addr == PACK_BYTES - 27'd2) :
                         (sel_edge || write_done) ? 1'b0 :
                         last_pending;

  wire bad_word = (state == S_IDLE) && incoming && !dl_aborted && !address_ok;
  wire short_end = dl_end && !(got_last || got_last_set || last_pending);
  wire short_after_rst = saw_download_r && !selected && !(got_last || got_last_set || last_pending);
  wire got_last_nx   = (got_last && !sel_edge) || got_last_set;
  wire load_error_nx = (bad_word || short_end || short_after_rst) ? 1'b1 : (sel_edge ? 1'b0 : load_error_r);
  wire rom_ready_nx  = sel_edge ? 1'b0 :
                       dl_end ? 1'b0 :
                       (saw_download_r && got_last_nx && !selected && !busy && !load_error_nx) ? 1'b1 :
                       rom_ready_r;

  assign ioctl_wait = selected && busy;
  assign mem_burstcount = 8'd1;
  assign mem_write = 1'b1;

  always @(posedge clk) begin
    if (reset) begin
      download_d   <= 1'b0;
      mem_valid    <= 1'b0;
      mem_addr     <= 32'd0;
      mem_din      <= 32'd0;
      mem_be       <= 4'd0;
      state        <= S_IDLE;
      tee_needed   <= 1'b0;
      last_pending <= 1'b0;
      if (download_d || busy || incoming) begin
        load_error_r   <= 1'b1;
        got_last       <= 1'b0;
        rom_ready_r    <= 1'b0;
        cpu_run_r      <= 1'b0;
        saw_download_r <= 1'b1;
        dl_aborted     <= selected;
      end else if (!selected) begin
        dl_aborted     <= 1'b0;
      end
    end else begin
      download_d <= selected;
      if (!selected) dl_aborted <= 1'b0;

      rom_ready_r  <= rom_ready_nx;
      load_error_r <= load_error_nx;
      cpu_run_r    <= rom_ready_nx && !load_error_nx;
      if (sel_edge) saw_download_r <= 1'b1;
      got_last     <= got_last_nx;
      last_pending <= last_pending_nx;

      case (state)
        S_IDLE: begin
          if (accept_word) begin
            mem_addr <= {pack_base[31:20], stage_off[19:0]};
            if (ioctl_addr[1]) begin
              mem_din <= {ioctl_dout, 16'd0};
              mem_be <= 4'b1100;
            end else begin
              mem_din <= {16'd0, ioctl_dout};
              mem_be <= 4'b0011;
            end
            tee_needed <= stage_in_top;
            mem_valid  <= 1'b1;
            state      <= S_PACK;
          end
        end
        S_PACK: begin
          if (mem_ready) begin
            mem_valid <= 1'b0;
            state     <= tee_needed ? S_GAP : S_IDLE;
          end
        end
        S_GAP: begin
          mem_addr  <= {shadow_base[31:15], mem_addr[14:0]};
          mem_valid <= 1'b1;
          state     <= S_SHADOW;
        end
        S_SHADOW: begin
          if (mem_ready) begin
            mem_valid <= 1'b0;
            state     <= S_IDLE;
          end
        end
      endcase

    end
  end

endmodule

`default_nettype wire
