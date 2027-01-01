// PC-9821 I/O wait-state timer, Xe10 class/word-termination calculator, and posted 0x5F countdown.
//
// Port-group contract:
// 1. Clock/reset: single clock `clk`, active-high synchronous `reset`. `SYS_CLOCK_HZ` defaults to 0 and MUST be
//    overridden within `SYS_CLOCK_MIN_HZ..SYS_CLOCK_MAX_HZ` (`47_058_824..133_000_000` Hz, elaboration-guarded).
// 2. Handshake:
//    - Combinational outputs `term_tail[3:0]` and `term_fill[31:0]` reflect `req_addr`, `req_be`, and `req_write`
//      in the same cycle so the caller can mask terminated high lanes on acceptance.
//    - Asserting `req_start` for 1 cycle latches the access parameters and loads the initial hold count (and
//      arms the 2-stage `hold_xe10` pipeline when `io_timing_xe10` is 1, except for a lone 0x5F posted write).
//    - While `in_wait` is asserted, the timer advances the 2-stage Xe10 pipeline and decrements `io_hold`;
//      `hold_done` asserts combinationally when `hold_xe10 == 0`, `io_hold == 0`, and `post_5f == 0`.
//    - Asserting `post_5f_load` for 1 cycle loads the 1744 ns posted-write cooldown (`post_5f`), which counts
//      down unconditionally every cycle and gates `hold_done` on subsequent accesses.
// 3. Latency, mode asymmetry & preconditions:
//    - Xe10 I/O timing classes (`io_timing_xe10 == 1`, net ns from `docs/probes/XE10T-XE10.TXT`): slow read
//      792 ns, slow write 823 ns, EGC/mode read (`0x6A`/`0xA6`) 350 ns, fast write (`0x04A0..0x04AF`, `0x64`,
//      `0x6A`, `0x7C`, `0x7E`, `0xA1`, `0xA3..0xA6`) 318 ns, master GDC (`0x60`/`0x62`) 414 ns, slave GDC
//      (`0xA0`/`0xA2`) 639 ns, even EGC read (`0x04A0..0x04AE`) 5990 ns, `0x09A0`/`0x09A8` 353 ns, `0x0FAA`
//      255 ns, and 16-bit IDE data read (`0x0640` word) 496 ns (`docs/probes/XAUTO2-XE10-IOK.TXT`). Each class
//      subtracts the core's 12-clock CPU I/O round-trip (`IO_XE10_CPU_CYC = 8` plus `IO_MIN_HOLD = 4`,
//      `docs/probes/core/KIT2-CORE-SPEED.TXT`). A 16-bit access pays its low lane's class alone
//      (`docs/probes/KIT13-XE10-MISAL2.TXT`).
//    - `0x5F` asymmetry: reads use the default slow-read class (788.4 ns measured / 792 ns table), whereas
//      writes execute in `IO_MIN_HOLD` and post a 1744 ns `post_5f` cooldown (`docs/probes/XE10T-XE10.TXT`).
//    - 16-bit word-read termination (`docs/probes/XE10T-XE10-AUDIT.TXT`): when `p[11:10] == 2'b00`, 16-bit reads
//      at `0x30/32/34/36`, `0x40/42/44/46`, `0x7C` terminate the high lane with `0xFF` (`TERM_PLUS`), and
//      `0x26`, `0x60/62/64/68/6A/6C`, `0x70/72/74/76/7A`, `0xA0/A2/A4/A6/A8/AC` terminate with `0x00`
//      (`TERM_MINUS`); `0x20` and `0x22` do not terminate and split across both byte lanes
//      (`docs/probes/KIT14-XE10-WIO.TXT`).
//    - Preconditions: `req_start` and `in_wait` are mutually exclusive; `post_5f_load` does not fire while
//      `in_wait` is asserted (checked by simulation `$fatal`).
// 4. Packing / valid ranges: `req_addr[15:0]` is the 16-bit I/O port address (dword-aligned via `[15:2]`),
//    `req_be[3:0]` is the byte-enable mask (`4'd0` treated as `4'b0001`), `term_tail[3:0]` marks terminated
//    high lanes (`[1]` and `[3]` only), and `term_fill[31:0]` carries the termination fill bytes (`0xFF`/`0x00`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_iobus_wait #(
    parameter [31:0] SYS_CLOCK_HZ = 32'd0
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_timing_xe10,
    input  wire        req_start,
    /* verilator lint_off UNUSEDSIGNAL */ // dword-aligned port address; low 2 bits are masked off
    input  wire [15:0] req_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [3:0]  req_be,
    input  wire        req_write,
    input  wire        post_5f_load,
    input  wire        in_wait,
    output wire [3:0]  term_tail,
    output wire [31:0] term_fill,
    output wire        hold_done
);
  // Declared SYS_CLOCK_HZ range. Floor: ceil(255 ns x clk) must cover the hold's 1 + 2 + IO_XE10_CPU_CYC + 2
  // cycles (the 0x0FAA class, docs/probes/XE10T-XE10.TXT). Ceiling: the SDRAM timing table is characterised to 133 MHz.
  localparam [31:0] SYS_CLOCK_MIN_HZ = 32'd47_058_824;
  localparam [31:0] SYS_CLOCK_MAX_HZ = 32'd133_000_000;
  generate
    if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ || SYS_CLOCK_HZ > SYS_CLOCK_MAX_HZ) begin : g_bad_sysclk
      pc9821_iobus_wait_requires_valid_sys_clock_hz u_err ();
    end
  endgenerate
  localparam [31:0] EFF_SYS_CLOCK_HZ =
      (SYS_CLOCK_HZ >= SYS_CLOCK_MIN_HZ && SYS_CLOCK_HZ <= SYS_CLOCK_MAX_HZ)
      ? SYS_CLOCK_HZ : SYS_CLOCK_MIN_HZ;

  localparam [15:0] IO_MIN_HOLD = 16'd4;
  localparam [15:0] IO_PIT_HOLD = 16'((EFF_SYS_CLOCK_HZ + 32'd2_457_599) / 32'd2_457_600);

  // The `net_ns` column of docs/probes/XE10T-XE10.TXT /IO, decoded by tools/hwprobe/xe10t/xe10t_decode.py.
  localparam [15:0] IO_NS_SLOW_R  = 16'((EFF_SYS_CLOCK_HZ * 64'd792  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_SLOW_W  = 16'((EFF_SYS_CLOCK_HZ * 64'd823  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGC_R   = 16'((EFF_SYS_CLOCK_HZ * 64'd350  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAST_W  = 16'((EFF_SYS_CLOCK_HZ * 64'd318  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC1    = 16'((EFF_SYS_CLOCK_HZ * 64'd414  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_GDC2    = 16'((EFF_SYS_CLOCK_HZ * 64'd639  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_EGCF_HI = 16'((EFF_SYS_CLOCK_HZ * 64'd5990 + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_9A0     = 16'((EFF_SYS_CLOCK_HZ * 64'd353  + 64'd999_999_999) / 64'd1_000_000_000);
  localparam [15:0] IO_NS_FAA     = 16'((EFF_SYS_CLOCK_HZ * 64'd255  + 64'd999_999_999) / 64'd1_000_000_000);
  // The IDE data port read 16 bits wide: `T IDE R8NEXT` 358 PIT counts a sector, 569 ns a word, less REP INS's own
  // 73 ns (docs/probes/XAUTO2-XE10-IOK.TXT INSW_000A). A byte read is IO_NS_SLOW_R.
  localparam [15:0] IO_NS_IDE_W16 = 16'((EFF_SYS_CLOCK_HZ * 64'd496  + 64'd999_999_999) / 64'd1_000_000_000);

  // The core's own share of `in al,dx`: 12 clocks (docs/probes/core/KIT2-CORE-SPEED.TXT at 90 MHz, `IN02 188.90
  // ns/op`) less IO_MIN_HOLD.
  localparam [15:0] IO_XE10_CPU_CYC = 16'd8;
  localparam [15:0] IO_XE10_ODD_OVL = 16'((EFF_SYS_CLOCK_HZ * 64'd127) / 64'd1_000_000_000);

  // The machine posts `out 0x5f`: back-to-back writes take 1744 ns however much work sits between them, up to 340 ns
  // (docs/probes/XE10T-XE10.TXT /IO W8_005F, `SWEEP W8_005F period 1751.6 ns ... KNEE-NOT-FOUND`). The BIOS times the
  // timer interrupt with it: its poll must outlast one 2.4576 MHz terminal count (BANK4@0x487).
  localparam [11:0] IO_POST_5F = 12'((EFF_SYS_CLOCK_HZ * 64'd1744 + 64'd999_999_999) / 64'd1_000_000_000);
  localparam integer POST_W = $clog2(IO_POST_5F);

  function automatic [15:0] io_access_cycles(input [15:0] portnum, input wr, input xe10);
    begin
      if (!xe10) begin
        // 0x5F has no arm: its read is the default class (788.4 ns, XE10T-XE10.TXT R8_005F) and its write is posted
        // (IO_POST_5F below).
        if ((portnum & 16'hFFF0) == 16'h04A0)
          io_access_cycles = IO_MIN_HOLD;
        else case (portnum)
          16'h0071, 16'h0073, 16'h0075, 16'h0077,
          16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF: io_access_cycles = wr ? IO_PIT_HOLD
                                                                     : IO_MIN_HOLD;
          16'h0640, 16'h0641:  io_access_cycles = IO_MIN_HOLD;
          16'h0642, 16'h0644, 16'h0646, 16'h0648, 16'h064A,
          16'h064C, 16'h064E, 16'h074C, 16'h074E,
          16'h0430, 16'h0432, 16'h1E8E: io_access_cycles = IO_MIN_HOLD;
          16'h0060, 16'h0062:  io_access_cycles = IO_MIN_HOLD;
          16'h00A0, 16'h00A2:  io_access_cycles = IO_MIN_HOLD;
          16'h006A, 16'h007C, 16'h007E, 16'h00A6: io_access_cycles = IO_MIN_HOLD;
          default:             io_access_cycles = IO_MIN_HOLD;
        endcase
      end else begin
        if ((portnum & 16'hFFF0) == 16'h04A0)
          io_access_cycles = wr ? IO_NS_FAST_W
                                : !portnum[0] ? IO_NS_EGCF_HI
                                              : IO_NS_SLOW_R;
        else case (portnum)
          16'h005F:            io_access_cycles = wr ? IO_MIN_HOLD : IO_NS_SLOW_R;
          16'h0071, 16'h0073, 16'h0075, 16'h0077,
          16'h3FD9, 16'h3FDB, 16'h3FDD, 16'h3FDF: io_access_cycles = wr ? IO_NS_SLOW_W : IO_NS_SLOW_R;
          16'h0060, 16'h0062:  io_access_cycles = IO_NS_GDC1;
          16'h00A0, 16'h00A2:  io_access_cycles = IO_NS_GDC2;
          16'h006A, 16'h00A6:  io_access_cycles = wr ? IO_NS_FAST_W : IO_NS_EGC_R;
          16'h007C, 16'h007E, 16'h0064,
          16'h00A1, 16'h00A3, 16'h00A4,
          16'h00A5:            io_access_cycles = wr ? IO_NS_FAST_W : IO_NS_SLOW_R;
          16'h09A0, 16'h09A8:  io_access_cycles = IO_NS_9A0;
          16'h0FAA:            io_access_cycles = IO_NS_FAA;
          default:             io_access_cycles = wr ? IO_NS_SLOW_W : IO_NS_SLOW_R;
        endcase
      end
    end
  endfunction

  function automatic [15:0] io_access_hold(input [15:0] lane0_port,
                                           input [3:0] be_walk, input [3:0] be_fetch,
                                           input wr);
    reg [15:0] total;
    reg [15:0] port;
    integer    l;
    begin
      total = 16'd0;
      port  = lane0_port;
      for (l = 0; l < 4; l = l + 1) begin
        if (be_walk[l] && be_fetch[l])
          total = total + io_access_cycles(port, wr, 1'b0) - 16'd1;
        port = port + 16'd1;
      end
      total = total - 16'd2;
      io_access_hold = total;
    end
  endfunction

  // What a 16-bit IN at an 8-bit port answers on the Xe10 (docs/probes/XE10T-XE10-AUDIT.TXT, the `X AUDIT W<port>`
  // rows).
  localparam [1:0] TERM_NONE  = 2'd0,
                   TERM_PLUS  = 2'd1,
                   TERM_MINUS = 2'd2;

  /* verilator lint_off UNUSEDSIGNAL */  // NP2kai decodes only bits 11:10 and 7:0
  function automatic [1:0] xe10_term_class(input [15:0] p);
    /* verilator lint_on UNUSEDSIGNAL */
    begin
      xe10_term_class = TERM_NONE;
      if (p[11:10] == 2'b00) begin
        case (p[7:0])
          8'h30, 8'h32, 8'h34, 8'h36,
          8'h40, 8'h42, 8'h44, 8'h46,
          8'h7C:                                 xe10_term_class = TERM_PLUS;
          // 0x20 and 0x22 split: docs/probes/KIT14-XE10-WIO.TXT:27 `X WIO WS0020 af21=00 af23=00 b20_23=FF05EF05
          // w20=05FF w22=05EF d20=05EF05FF`
          8'h26,
          8'h60, 8'h62, 8'h64, 8'h68, 8'h6A, 8'h6C,
          8'h70, 8'h72, 8'h74, 8'h76, 8'h7A,
          8'hA0, 8'hA2, 8'hA4, 8'hA6, 8'hA8, 8'hAC: xe10_term_class = TERM_MINUS;
          default:                               xe10_term_class = TERM_NONE;
        endcase
      end
    end
  endfunction

  function automatic [7:0] term_hi(input [1:0] c);
    term_hi = (c == TERM_PLUS) ? 8'hFF : 8'h00;
  endfunction

  wire [3:0]  access_be_walk  = (req_be == 4'd0) ? 4'b0001 : req_be;
  wire        term_head0      = !req_write && req_be[0] && req_be[1];
  wire        term_head2      = !req_write && req_be[2] && req_be[3];
  wire [1:0]  term_cls0       = term_head0 ? xe10_term_class({req_addr[15:2], 2'd0}) : TERM_NONE;
  wire [1:0]  term_cls2       = term_head2 ? xe10_term_class({req_addr[15:2], 2'd2}) : TERM_NONE;
  assign      term_tail       = {term_cls2 != TERM_NONE, 1'b0, term_cls0 != TERM_NONE, 1'b0};
  assign      term_fill       = {term_tail[3] ? term_hi(term_cls2) : 8'hFF, 8'hFF,
                                 term_tail[1] ? term_hi(term_cls0) : 8'hFF, 8'hFF};
  wire [3:0]  access_be_fetch = access_be_walk & ~term_tail;
  wire [1:0]  term_skip_n     = {1'b0, term_tail[1]} + {1'b0, term_tail[3]};

  reg [15:2] base_addr_hi;
  wire [15:0] base_addr = {base_addr_hi, 2'b00};
  reg [3:0]  fetch_be;
  reg        request_write;
  reg [11:0] io_hold;
  reg [1:0]  hold_xe10;
  reg [3:0]  hold_walk;
  reg [1:0]  hold_free;
  reg [11:0] hold_c01, hold_c23;
  reg [POST_W-1:0] post_5f;

  wire [12:0] xe10_hold_sum = {1'b0, hold_c01} + {1'b0, hold_c23}
                              - 13'd2 - 13'(IO_XE10_CPU_CYC) - 13'd2 - {11'd0, hold_free};

  wire       xe10_odd_word = (hold_walk == 4'b0110);
  wire [3:0] xe10_pair_hi = {hold_walk[2] & fetch_be[2], xe10_odd_word & request_write,
                             hold_walk[0] & fetch_be[0], 1'b0};
  // A 16-bit access costs its low lane's class alone: `out dx,ax` at 0xA4 317.9 ns and `in ax,dx` at 0x30 791.5 ns
  // net (docs/probes/KIT13-XE10-MISAL2.TXT `IOOW_4`, `IOIW_0`), the byte classes. The high lane's walk cycle is
  // taken out of the hold.
  wire [3:0] xe10_walk_free = xe10_pair_hi & hold_walk & fetch_be;
  wire       xe10_ide_word = (base_addr[15:0] == 16'h0640) && (&(hold_walk[1:0] & fetch_be[1:0])) && !request_write;
  wire [3:0] xe10_cls_on = hold_walk & fetch_be & ~xe10_pair_hi;
  wire [11:0] xe10_lane_cls [0:3];
  genvar xl;
  generate
    for (xl = 0; xl < 4; xl = xl + 1) begin : g_lane_cls
      /* verilator lint_off WIDTHTRUNC */ // max IO_NS_EGCF_HI at 133 MHz is 797 cycles, fits 12 bits
      assign xe10_lane_cls[xl] = ((xl == 0 && xe10_ide_word) ? IO_NS_IDE_W16
                                  : io_access_cycles(base_addr[15:0] + 16'(xl), request_write, 1'b1)) - 16'd1
                                 - ((xl == 2 && xe10_odd_word && !request_write) ? IO_XE10_ODD_OVL : 16'd0);
      /* verilator lint_on WIDTHTRUNC */
    end
  endgenerate

  always @(posedge clk) begin
    if (reset) begin
      base_addr_hi  <= 14'd0;
      fetch_be      <= 4'd0;
      request_write <= 1'b0;
      io_hold       <= 12'd0;
      hold_xe10     <= 2'd0;
      hold_walk     <= 4'd0;
      hold_free     <= 2'd0;
      hold_c01      <= 12'd0;
      hold_c23      <= 12'd0;
    end else if (req_start) begin
      base_addr_hi  <= req_addr[15:2];
      fetch_be      <= access_be_fetch;
      request_write <= req_write;
      /* verilator lint_off WIDTHTRUNC */ // io_access_hold max fits 12-bit hold counter across SYS_CLOCK_MIN..MAX
      io_hold       <= io_access_hold({req_addr[15:2], 2'b00},
                                      access_be_walk, access_be_fetch, req_write) +
                       {14'd0, term_skip_n};
      /* verilator lint_on WIDTHTRUNC */
      hold_xe10     <= (io_timing_xe10 &&
                        !(req_write && (req_addr[15:2] == 14'h0017) && (access_be_walk == 4'b1000)))
                       ? 2'd1 : 2'd0;
      hold_walk     <= access_be_walk;
    end else if (in_wait) begin
      if (hold_xe10 == 2'd1) begin
        hold_xe10 <= 2'd2;
        hold_free <= {1'b0, xe10_walk_free[0]} + {1'b0, xe10_walk_free[1]} +
                     {1'b0, xe10_walk_free[2]} + {1'b0, xe10_walk_free[3]};
        hold_c01  <= ({12{xe10_cls_on[0]}} & xe10_lane_cls[0]) |
                     ({12{xe10_cls_on[1]}} & xe10_lane_cls[1]);
        hold_c23  <= ({12{xe10_cls_on[2]}} & xe10_lane_cls[2]) |
                     ({12{xe10_cls_on[3]}} & xe10_lane_cls[3]);
      end else if (hold_xe10 == 2'd2) begin
        hold_xe10 <= 2'd0;
        io_hold <= xe10_hold_sum[12] ? 12'd0 : xe10_hold_sum[11:0];
      end else if (io_hold != 12'd0) begin
        io_hold <= io_hold - 12'd1;
      end
    end
  end

  always @(posedge clk) begin
    if (reset)              post_5f <= {POST_W{1'b0}};
    else if (post_5f_load)  post_5f <= POST_W'(IO_POST_5F - 12'd2);
    else if (post_5f != 0)  post_5f <= post_5f - 1'b1;
  end

  assign hold_done = (hold_xe10 == 2'd0) && (io_hold == 12'd0) && (post_5f == {POST_W{1'b0}});

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset) begin
      if (req_start && in_wait)
        $fatal(1, "pc9821_iobus_wait: req_start asserted while in_wait is active");
      if (post_5f_load && in_wait)
        $fatal(1, "pc9821_iobus_wait: post_5f_load asserted while in_wait is active");
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
