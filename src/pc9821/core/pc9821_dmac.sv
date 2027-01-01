// The DMA controller: an 8237-compatible uPD71071 with the PC-98's bank registers, after NP2kai io/dmac.c.
//
// Not modelled: 16-bit transfers, memory-to-memory, mode pacing.
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain; active-high synchronous `reset` masks all channels
//    (`mask = 4'hF`), sets active-low `dev_drq` sense (`cmd_low = 0`), clears `lh`, FSM, addresses, counts,
//    banks, high-address latches, and autoinit origin validity.
// 2. Host register interface (`sel`, `write`, `idx[4:0]`, `din[7:0]`, `dma_1m_mask`, `dout_comb[7:0]`):
//    - `sel` is a 1-cycle side-effecting strobe:
//      * Reads and writes of `idx` 0..7 both toggle the shared low/high byte flip-flop `lh`.
//      * Reads of `idx` 8 clear TC status bits `stat[3:0]`; writes to `idx` 1/3/5/7 clear that
//        channel's `stat` bit.
//      * Writes to `idx` 12 (`R_CLEAR_FF`) clear `lh = 0`.
//      * Writes to `idx` 13 (`R_MASTER`, master clear) clear `lh = 0`, `cmd_low = 0`, `stat = 4'h0`,
//        `sw_req = 4'h0`, and set `mask = 4'hF` while preserving channel addresses and counts
//        (`docs/probes/LNX-XE10-DMAMC.TXT`, `docs/probes/LNX-XE10-DMAMC2.TXT`,
//        `docs/probes/LNX-XE10-DMAMC3.TXT`).
//    - `dout_comb` is 0-cycle combinational, valid while `sel && !write` (`8'hFF` otherwise and for
//      unmapped indices `21..23`, `28..31`; `idx` 13 reads `8'h00`).
//    - `dma_1m_mask` (port `0x0439` bit 2) is write-only active-high: `1` zeroes `din[7:4]` on bank
//      writes (`idx` 16..19), while bank reads always return the full latched byte
//      (`docs/probes/LNX-XE10-DMABK_439.TXT`, `docs/probes/KIT14-XE10-DMABK.TXT`,
//      `docs/probes/RDBACK.TXT`).
// 3. Device DMA handshake (`dev_drq[3:0]`, `dev_dack[3:0]`, `dev_we`, `dev_stb`, `dev_tc`, `dev_ch[1:0]`,
//    `dev_dout[7:0]`, `dev_din[7:0]`):
//    - `dev_drq[3:0]` sense is active-low after reset/master-clear (`cmd_low = 0`: `~dev_drq` requests,
//      so idle lines read `0xF0` on `0x11` status and an unmasked channel runs) and active-high once
//      command bit 6 is written `1` (`cmd_low = 1`: `dev_drq` requests, `0x11` reads `0x00`;
//      `docs/probes/LNX-XE10-DMAMC2.TXT`).
//    - `dev_stb` and one-hot `dev_dack[3:0]` pulse for 1 cycle in `S_DEV` (including verify mode);
//      `dev_we` is high for memory-to-device (DMA read) and low for device-to-memory (DMA write) and
//      verify mode.
//    - `dev_tc` asserts in `S_DEV` on the terminal-count byte (`ch_count == 0`); `dev_ch` holds the
//      active channel (`0..3`, ch0 highest priority; valid during an active transfer); `dev_dout` is
//      valid when `dev_stb && dev_we`; `dev_din` is sampled combinationally on the `S_DEV` clock edge
//      when `dev_stb && !dev_we` (ignored in verify mode).
// 4. Memory lookahead interface & register packing:
//    - Custom lookahead protocol: `mem_load` pulses 1 cycle ahead of `mem_req` (`S_FIRST` for reads,
//      `S_DEV` for writes) with `mem_addr_nx` stable across a 2-cycle window (sim-asserted) and
//      `mem_load_we = 1` for memory writes (`0` for reads). Verify mode issues no memory request.
//    - `mem_req` holds high in `S_MEM` until `mem_ready`; `mem_we = 1` for memory writes (`0` for
//      reads). Read responses (`mem_resp_valid`) must arrive >= 1 cycle after `mem_ready` (in `S_RESP`,
//      sim-asserted); `mem_dout[31:0]` read byte is selected by `mem_be` (`mem_addr[1:0]`).
//    - `mem_tc` pulses for 1 cycle in `S_FIN` on terminal count for memory writes only (never reads/verify).
//    - 31-bit address limit (`mem_addr[31] == 0`, `mem_addr_nx[31] == 0`); `mem_be` is one-hot from
//      `mem_addr[1:0]`; `mem_din` replicates the byte across all four lanes (`{4{dev_din}}`).
//    - Register index map (`idx[4:0]`) & read/write bit packing:
//      * `0,2,4,6` (ch `idx[2:1]` addr[15:0]), `1,3,5,7` (ch `idx[2:1]` count[15:0]): `lh=0` low byte,
//        `lh=1` high byte; count programs N+1 bytes.
//      * `8`: read `{req[3:0], stat[3:0]}` (pending HW|SW requests in [7:4], TC flags in [3:0]);
//        write `din[6]` -> `cmd_low`.
//      * `9` (write-only): SW request `din[2]` (1=set, 0=clear) for channel `din[1:0]`.
//      * `10` (write-only): single mask `din[2]` (1=mask, 0=unmask) for channel `din[1:0]`.
//      * `11` (write-only): mode for channel `din[1:0]` (`[3:2]` 00=verify/01=write/10=read, `[4]`
//        autoinit, `[5]` address decrement).
//      * `12` (`R_CLEAR_FF`, write-only): clear `lh`. `13` (`R_MASTER`): write master clear, read `8'h00`.
//      * `14` (`R_CLEARMSK`, write-only): `mask = 4'h0`. `15` (`R_ALLMSK`, write-only): `mask = din[3:0]`.
//      * `16..19` (bank): maps to channel `(idx[1:0] + 2'd1)` (`16->ch1, 17->ch2, 18->ch3, 19->ch0`),
//        addr[23:16]; write also clears internal `ch_addr[30:24]` while leaving `hi_q` readback unchanged
//        (and masks `din[7:4]` when `dma_1m_mask=1`; `docs/probes/LNX-XE10-DMAHI.TXT`,
//        `docs/probes/LNX-XE10-DMABK_439.TXT`).
//      * `20` (`R_BOUND`, port 0x29): read `{ch_bound[3], ch_bound[2], ch_bound[1], ch_bound[0]}`;
//        write `din[3:2]` -> `ch_bound[din[1:0]]` (0/2=64 KiB wrap, 1=1 MiB wrap, 3=linear;
//        `docs/probes/XAUTO2-XE10-DMAK.TXT`, `docs/probes/XE10Z-XE10.TXT`, `docs/probes/RDBACK.TXT`).
//      * `24..27` (`R_HI`, ports 0x0E05..0x0E0B): channel `idx[1:0]`; write `din[6:0]` -> addr[30:24]
//        and latches `hi_q = din`; read returns `hi_q | 8'h70` (preserved across bank writes;
//        `docs/probes/LNX-XE10-DMAHI.TXT`).
//      * `21..23`, `28..31`: unmapped (reads `8'hFF`, writes ignored).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_dmac (
    input wire clk,
    input wire reset,

    input  wire        sel,
    input  wire        write,
    input  wire [4:0]  idx,
    input  wire [7:0]  din,
    input  wire        dma_1m_mask,
    output reg  [7:0]  dout_comb,

    input  wire [3:0]  dev_drq,
    output wire [3:0]  dev_dack,
    output wire        dev_we,
    output wire        dev_stb,
    output wire        dev_tc,
    output wire [1:0]  dev_ch,
    output wire [7:0]  dev_dout,
    input  wire [7:0]  dev_din,

    output reg  [31:0] mem_addr,
    output wire [31:0] mem_addr_nx,
    output wire        mem_load,
    output wire        mem_load_we,
    output wire        mem_we,
    output wire [3:0]  mem_be,
    output reg  [31:0] mem_din,
    input  wire [31:0] mem_dout,
    output reg         mem_req,
    input  wire        mem_ready,
    input  wire        mem_resp_valid,
    output wire        mem_tc
);

  // Register index (not raw I/O port): 0..20 cover the 0x01..0x29 window (0..7 addr/count, 8 cmd/stat,
  // 9 sw_req, 10..15 mask/mode/clear, 16..19 bank, 20 bound), 24..27 map to 0x0E05..0x0E0B (high address
  // bits 30:24), and 21..23 / 28..31 are unmapped (read 0xFF, writes ignored).
  localparam [4:0] R_CLEAR_FF  = 5'd12;
  localparam [4:0] R_MASTER    = 5'd13;
  localparam [4:0] R_CLEARMSK  = 5'd14;
  localparam [4:0] R_ALLMSK    = 5'd15;
  localparam [4:0] R_BOUND     = 5'd20;
  localparam [2:0] R_HI        = 3'b110;   // 24-27: ports 0x0E05-0x0E0B, address bits 30:24; bit 7 readback-only (NP2kai dmac_oe05)

  // Autoinitialize reloads as the 8237 datasheet says; NP2kai does not.
  reg [30:0] ch_addr [0:3];
  reg [15:0] ch_count[0:3];

  (* ramstyle = "M10K, no_rw_check" *) reg [3:0][7:0] org_lo [0:3];   // {count 7:0, address 23:0}
  (* ramstyle = "M10K, no_rw_check" *) reg [1:0][7:0] org_c1 [0:3];   // {address 31:24, count 15:8}
  initial begin
    for (int k = 0; k < 4; k++) begin
      org_lo[k] = 32'h0; org_c1[k] = 16'h0;
    end
  end
  reg [31:0] org_qlo;
  reg [14:0] org_qc1;
  reg [5:0]  org_valid [0:3];
  reg [5:0]  org_byp_wl;
  reg [7:0]  org_byp_din;
  reg        org_byp_bank;
  wire [7:0] org_eff_b0 = org_byp_wl[0] ? org_byp_din : (org_valid[cur][0] ? org_qlo[7:0]   : 8'h00);
  wire [7:0] org_eff_b1 = org_byp_wl[1] ? org_byp_din : (org_valid[cur][1] ? org_qlo[15:8]  : 8'h00);
  wire [7:0] org_eff_b2 = org_byp_wl[2] ? org_byp_din : (org_valid[cur][2] ? org_qlo[23:16] : 8'h00);
  wire [7:0] org_eff_b3 = org_byp_wl[3] ? org_byp_din : (org_valid[cur][3] ? org_qlo[31:24] : 8'h00);
  wire [7:0] org_eff_c0 = org_byp_wl[4] ? org_byp_din : (org_valid[cur][4] ? org_qc1[7:0]   : 8'h00);
  wire [6:0] org_eff_hi = org_byp_wl[5] ? (org_byp_bank ? 7'd0 : org_byp_din[6:0])
                                        : (org_valid[cur][5] ? org_qc1[14:8] : 7'd0);
  wire [39:0] org_q = {org_eff_c0, org_eff_b3, org_eff_b2, org_eff_b1, org_eff_b0};
  reg [7:0]  ch_mode [0:3];
  reg [1:0]  ch_bound[0:3];
  wire [7:0] bound_rd = {ch_bound[3], ch_bound[2], ch_bound[1], ch_bound[0]};

  reg lh;
  // 0x0E05-0x0E0B read the byte written with bits 6:4 set, and a bank write leaves it (docs/probes/LNX-XE10-DMAHI.TXT:
  // 01 reads 71 before and after 0x23 <- 00, 81 reads F1, FF reads FF).
  reg [7:0] hi_q [0:3];

  // The request lines idle high (MAME src/mame/nec/pc9801.cpp:2105 `drq_wr_callback().set(m_dmac,
  // FUNC(am9517a_device::dreq2_w)).invert()`). The command register's bit 6 selects active-low sense, and the master
  // clear and reset set the command to 00, so idle lines then read as requests: status bits 7:4 read F0 and an
  // unmasked channel runs (docs/probes/LNX-XE10-DMAMC2.TXT:342 `O 0xf0`, :424 `O n=1 v=0xf1`); 0x11 <- 40 reads 00
  // and no channel runs (:379 `O 0x00`, :513 `O TIMEOUT n=200 v=0x00`), the value the BIOS writes after its master
  // clear (BANK4@0x420 `mov al,40h; out 11h`). The other command bits are not modelled.
  reg       cmd_low;
  reg [3:0] mask;
  reg [3:0] stat;
  reg [3:0] sw_req;

  localparam [2:0] S_IDLE = 3'd0,
                   S_FIRST = 3'd1,
                   S_MEM   = 3'd2,
                   S_RESP  = 3'd5,
                   S_DEV   = 3'd3,
                   S_FIN   = 3'd4,
                   S_SEL   = 3'd6;
  reg [2:0]  state;
  reg [1:0]  cur;
  reg [30:0] cur_addr_q;
  reg        cur_read;
  reg        cur_verify;
  reg [7:0]  cur_byte;

  wire [7:0] mem_rd_byte = mem_be[0] ? mem_dout[7:0]   :
                           mem_be[1] ? mem_dout[15:8]  :
                           mem_be[2] ? mem_dout[23:16] :
                                       mem_dout[31:24];

  wire [3:0] line_req = cmd_low ? dev_drq : ~dev_drq;
  wire [3:0] req      = line_req | sw_req;
  wire [3:0] want     = req & ~mask;
  wire       any_want = |want;

  wire cpu_wr         = sel && write;
  wire cpu_rd         = sel && !write;
  wire [1:0] cpu_chan = idx[2:1];
  wire [1:0] cpu_bank_ch = idx[1:0] + 2'd1;
  wire cpu_addr_half  = cpu_wr && (idx <= 5'd7) && !idx[0];
  wire cpu_cnt_half   = cpu_wr && (idx <= 5'd7) &&  idx[0];
  wire cpu_bank       = cpu_wr && (idx >= 5'd16) && (idx <= 5'd19);
  wire cpu_hi         = cpu_wr && (idx[4:2] == R_HI);
  wire cpu_master     = cpu_wr && (idx == R_MASTER);
  wire cpu_status_rd  = cpu_rd && (idx == 5'd8);
  wire fin_tc         = (state == S_FIN) && (ch_count[cur] == 16'd0);
  wire autoinit       = ch_mode[cur][4];

  wire [3:0] stat_set = fin_tc ? (4'h1 << cur) : 4'h0;
  // A 0x11 read or 0x1B master clear clears the TC bits (8237A datasheet; dmac.c:293 `dmac.stat &= 0xf0`;
  // docs/probes/LNX-XE10-DMAMC3.TXT:219 `O 0xf0` after TC_THEN_MC).
  wire [3:0] stat_clr = (cpu_cnt_half  ? (4'h1 << cpu_chan) : 4'h0) |
                        ((cpu_status_rd || cpu_master) ? 4'hF : 4'h0);

  wire [3:0] mask_tc_set = (fin_tc && !autoinit) ? (4'b0001 << cur) : 4'h0;
  reg  [3:0] mask_cpu_wr, mask_cpu_val;
  always @* begin
    mask_cpu_wr  = 4'h0;
    mask_cpu_val = 4'h0;
    if (cpu_wr && (idx == 5'd10)) begin
      mask_cpu_wr  = 4'b0001 << din[1:0];
      mask_cpu_val = {4{din[2]}};
    end
    if (cpu_wr && (idx == R_CLEARMSK)) begin
      mask_cpu_wr  = 4'hF;
      mask_cpu_val = 4'h0;
    end
    if (cpu_wr && (idx == R_ALLMSK)) begin
      mask_cpu_wr  = 4'hF;
      mask_cpu_val = din[3:0];
    end
    if (cpu_master) begin
      mask_cpu_wr  = 4'hF;
      mask_cpu_val = 4'hF;
    end
  end

  wire       sw_req_wr  = cpu_wr && (idx == 5'd9);
  // Master clear also drops pending software requests (docs/probes/LNX-XE10-DMAMC3.TXT:267 `O 0x00` after SWREQ_THEN_MC).
  wire [3:0] sw_tc_clr  = (fin_tc ? (4'b0001 << cur) : 4'h0) |
                          (cpu_master ? 4'hF : 4'h0);
  wire [3:0] sw_cpu_wr  = sw_req_wr ? (4'b0001 << din[1:0]) : 4'h0;
  wire [3:0] sw_cpu_val = (sw_req_wr && din[2]) ? sw_cpu_wr : 4'h0;

  // The count is N+1 (NP2kai mem/dmax86.c:19 `if (!ch->leng.w)`, :24 `ch->leng.w--`).
  wire [30:0] addr_lin  = cur_addr_q + {31{ch_mode[cur][5]}} + {30'd0, !ch_mode[cur][5]};
  // 0x29 bounds: modes 0 and 2 stay inside the 64 KiB bank, 1 and 3 carry out of it
  // (docs/probes/XAUTO2-XE10-DMAK.TXT:36-46 WRAP rows); 1 only within the bank's low nibble (MAME
  // src/mame/nec/pc9801.cpp:1349 `((page + 1) & 0xf) | (page & 0xf0)`).
  wire [1:0]  bound_cur = ch_bound[cur];
  wire [30:0] addr_step = !bound_cur[0] ? {cur_addr_q[30:16], addr_lin[15:0]}
                        : !bound_cur[1] ? {cur_addr_q[30:20], addr_lin[19:0]}
                        : addr_lin;
  wire [30:0] addr_base = (fin_tc && autoinit) ? {org_eff_hi, org_q[23:0]} : addr_step;
  // At the terminal count the decrement itself gives 0xFFFF.
  wire [15:0] cnt_base  = (fin_tc && autoinit) ? org_q[39:24] : (ch_count[cur] - 16'd1);

  // The CPU's byte wins over a step in the same clock. Bytes 0-3 are the address, 4-5 the count.
  // A bank write clears bits 30:24 (dmac.c:242 `dmach->adrs.b[DMA32_HIGH + DMA16_HIGH] = 0`).
  wire [1:0] cpu_ch  = cpu_bank ? cpu_bank_ch : cpu_hi ? idx[1:0] : cpu_chan;
  wire [5:0] cpu_byt = {cpu_cnt_half && lh, cpu_cnt_half && !lh, cpu_hi || cpu_bank, cpu_bank,
                        cpu_addr_half && lh, cpu_addr_half && !lh};
  wire [6:0] din_hi   = cpu_bank ? 7'd0 : din[6:0];
  // Port 0x0439 bit 2 = 1 zeroes bank bits 7:4 on write; reads always return the latched byte
  // (docs/probes/LNX-XE10-DMABK_439.TXT: B0 stores/reads FF/5A, B4 preserves FF/5A on read, B4 writes A5->05).
  wire [7:0] din_bank = dma_1m_mask ? {4'b0000, din[3:0]} : din;
  wire       fin      = (state == S_FIN);

  integer i;

  reg  [1:0] org_wa;
  reg  [5:0] org_wl;
  always @* begin
    org_wa = idx[2:1];
    org_wl = 6'b000000;
    if (sel && write && !reset) begin
      if (idx <= 5'd7) begin
        if (idx[0]) org_wl = lh ? 6'b010000 : 6'b001000;
        else        org_wl = lh ? 6'b000010 : 6'b000001;
      end else if (idx >= 5'd16 && idx <= 5'd19) begin
        org_wa = idx[1:0] + 2'd1;                           // NP2kai's ((port >> 1) + 1) & 3
        org_wl = 6'b100100;
      end else if (cpu_hi) begin
        org_wa = idx[1:0];
        org_wl = 6'b100000;
      end
    end
  end
  always @(posedge clk) begin
    if (org_wl[0]) org_lo[org_wa][0] <= din;
    if (org_wl[1]) org_lo[org_wa][1] <= din;
    if (org_wl[2]) org_lo[org_wa][2] <= din_bank;
    if (org_wl[3]) org_lo[org_wa][3] <= din;
    org_qlo <= org_lo[cur];
  end
  always @(posedge clk) begin
    if (org_wl[4]) org_c1[org_wa][0] <= din;
    if (org_wl[5]) org_c1[org_wa][1] <= org_wl[2] ? 8'h00 : din;
    org_qc1 <= 15'(org_c1[cur]);
  end
  always @(posedge clk) begin
    if (reset) begin
      org_byp_wl   <= 6'd0;
      org_byp_din  <= 8'd0;
      org_byp_bank <= 1'b0;
      for (i = 0; i < 4; i = i + 1) org_valid[i] <= 6'd0;
    end else begin
      org_byp_wl   <= (org_wa == cur) ? org_wl : 6'd0;
      org_byp_din  <= org_wl[2] ? din_bank : din;
      org_byp_bank <= org_wl[2];
      if (|org_wl) org_valid[org_wa] <= org_valid[org_wa] | org_wl;
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      lh        <= 1'b0;
      cmd_low   <= 1'b0;
      mask      <= 4'hF;
      stat      <= 4'h0;
      sw_req    <= 4'h0;
      state     <= S_IDLE;
      cur       <= 2'd0;
      cur_read  <= 1'b0;
      cur_verify<= 1'b0;
      cur_byte  <= 8'h00;
      mem_req   <= 1'b0;
      mem_addr  <= 32'd0;
      mem_din   <= 32'd0;
      for (i = 0; i < 4; i = i + 1) begin
        ch_mode[i]      <= 8'h00;
        ch_bound[i]     <= 2'd0;
      end
    end else begin
      stat   <= (stat & ~stat_clr) | stat_set;
      mask   <= ((mask | mask_tc_set) & ~mask_cpu_wr) | (mask_cpu_val & mask_cpu_wr);
      sw_req <= ((sw_req & ~sw_tc_clr) & ~sw_cpu_wr) | (sw_cpu_val & sw_cpu_wr);

      if (sel && write) begin
        case (idx)
          5'd0, 5'd1, 5'd2, 5'd3, 5'd4, 5'd5, 5'd6, 5'd7: lh <= ~lh;
          5'd8: cmd_low <= din[6];
          5'd9, 5'd10, R_CLEARMSK, R_ALLMSK: ;
          5'd11: ch_mode[din[1:0]] <= din;
          R_CLEAR_FF: lh <= 1'b0;
          // The master clear resets the byte flip-flop (docs/probes/LNX-XE10-DMAMC.TXT: after one 0x01 read and 0x1B,
          // 0x01 reads its low byte first).
          R_MASTER: begin
            lh      <= 1'b0;
            cmd_low <= 1'b0;
          end
          R_BOUND: ch_bound[din[1:0]] <= din[3:2];
          default: ;
        endcase
      end

      // Reads toggle the byte flip-flop too (dmac.c:275, :286 `dmac.lh = lh ^ 1`).
      if (sel && !write && idx[4:3] == 2'b00) lh <= ~lh;

      case (state)
        S_IDLE: if (any_want) begin
          for (i = 3; i >= 0; i = i - 1)
            if (want[i]) cur <= i[1:0];
          state <= S_SEL;
        end

        S_SEL: begin
          // Latch transfer direction with ld_we so a mid-S_SEL ch_mode write cannot flip S_FIRST against ld_addr.
          cur_read   <= ch_mode[cur][3];
          cur_verify <= (ch_mode[cur][3:2] == 2'b00);
          state      <= S_FIRST;
        end

        S_FIRST: begin
          if (cur_read) begin
            mem_req  <= 1'b1;
            mem_addr <= mem_addr_nx;
            state    <= S_MEM;
          end else begin
            // A verify moves no byte.
            state <= S_DEV;
          end
        end

        S_MEM: if (mem_ready) begin
          mem_req <= 1'b0;
          if (cur_read) begin
            state <= S_RESP;
          end else begin
            state <= S_FIN;
          end
        end

        S_RESP: if (mem_resp_valid) begin
          cur_byte <= mem_rd_byte;
          state    <= S_DEV;
        end

        S_DEV: if (cur_read || cur_verify) begin
          state <= S_FIN;
        end else begin
          cur_byte  <= dev_din;
          mem_din   <= {4{dev_din}};
          mem_addr  <= mem_addr_nx;
          mem_req   <= 1'b1;
          state     <= S_MEM;
        end

        S_FIN: begin
          state <= S_IDLE;
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  genvar gc;
  generate for (gc = 0; gc < 4; gc = gc + 1) begin : g_ch
    wire       step_me = fin && (cur == 2'(gc));
    wire [5:0] cpu_me  = (cpu_ch == 2'(gc)) ? cpu_byt : 6'd0;
    always @(posedge clk) begin
      if (cpu_me[0] || step_me) ch_addr[gc][7:0]   <= cpu_me[0] ? din : addr_base[7:0];
      if (cpu_me[1] || step_me) ch_addr[gc][15:8]  <= cpu_me[1] ? din : addr_base[15:8];
      if (cpu_me[2] || step_me) ch_addr[gc][23:16] <= cpu_me[2] ? din_bank : addr_base[23:16];
      if (cpu_me[3] || step_me) ch_addr[gc][30:24] <= cpu_me[3] ? din_hi : addr_base[30:24];
      if (cpu_me[4] || step_me) ch_count[gc][7:0]  <= cpu_me[4] ? din : cnt_base[7:0];
      if (cpu_me[5] || step_me) ch_count[gc][15:8] <= cpu_me[5] ? din : cnt_base[15:8];
      // The master clear keeps the addresses and counts (docs/probes/LNX-XE10-DMAMC.TXT AFTER rows).
      if (reset) begin
        ch_addr[gc]  <= 31'd0;
        ch_count[gc] <= 16'd0;
      end
      if (reset) hi_q[gc] <= 8'h00;
      else if (cpu_me[3] && cpu_hi) hi_q[gc] <= din;
    end
  end endgenerate

  always @* begin
    dout_comb = 8'hFF;
    if (sel && !write) begin
      case (idx)
        5'd0, 5'd2, 5'd4, 5'd6: dout_comb = lh ? ch_addr[idx[2:1]][15:8] : ch_addr[idx[2:1]][7:0];
        5'd1, 5'd3, 5'd5, 5'd7: dout_comb = lh ? ch_count[idx[2:1]][15:8] : ch_count[idx[2:1]][7:0];
        // Status bits 7:4 report pending hardware or software requests (8237A/uPD71071 datasheet).
        5'd8: dout_comb = {req, stat};
        // 0x00 on the machine; NP2kai floats it.
        R_MASTER: dout_comb = 8'h00;
        // Full latched byte; 0x0439 bit 2 gates the upper nibble on write (docs/probes/LNX-XE10-DMABK_439.TXT,
        // KIT14-XE10-DMABK.TXT, RDBACK.TXT:153-156).
        5'd16, 5'd17, 5'd18, 5'd19:
          dout_comb = ch_addr[idx[1:0] + 2'd1][23:16];
        // Channel n's bound in bits 2n+1:2n (docs/probes/XE10Z-XE10.TXT:205, RDBACK.TXT:157).
        R_BOUND: dout_comb = bound_rd;
        5'd24, 5'd25, 5'd26, 5'd27: dout_comb = hi_q[idx[1:0]] | 8'h70;
        default: dout_comb = 8'hFF;
      endcase
    end
  end

  assign dev_dack = (state == S_DEV) ? (4'b0001 << cur) : 4'b0000;
  assign dev_we   = (state == S_DEV) && cur_read;
  assign dev_stb  = (state == S_DEV);
  // With the last byte (NP2kai mem/dmax86.c:22 `ch->proc.extproc(DMAEXT_END)`).
  assign dev_tc   = (state == S_DEV) && (ch_count[cur] == 16'd0);
  assign mem_tc   = fin_tc && !cur_read && !cur_verify;
  assign dev_ch   = cur;
  assign dev_dout = cur_byte;

  assign mem_we = mem_req && !cur_read && !cur_verify;

  assign mem_addr_nx = {1'b0, ld_addr};

  wire [1:0] cur_nx = (state == S_IDLE && any_want) ? (want[0] ? 2'd0 : want[1] ? 2'd1 :
                                                      want[2] ? 2'd2 : 2'd3) : cur;
  reg  [30:0] cur_addr_nx;
  always @* begin
    cur_addr_nx = fin ? addr_base : ch_addr[cur_nx];
    if (cpu_ch == cur_nx) begin
      if (cpu_byt[0]) cur_addr_nx[7:0]   = din;
      if (cpu_byt[1]) cur_addr_nx[15:8]  = din;
      if (cpu_byt[2]) cur_addr_nx[23:16] = din_bank;
      if (cpu_byt[3]) cur_addr_nx[30:24] = din_hi;
    end
  end
  always @(posedge clk) cur_addr_q <= reset ? 31'd0 : cur_addr_nx;

  reg [30:0] ld_addr;
  wire       ld_we = (state == S_IDLE && any_want) || (state == S_SEL && !ch_mode[cur][3]);
  always @(posedge clk)
    if (reset) ld_addr <= 31'd0;
    else if (ld_we)
      ld_addr <= cur_addr_nx;
  // synthesis translate_off
  reg [30:0] ld_addr_d1;
  reg        ld_we_d1, ld_live;
  always @(posedge clk) begin
    ld_addr_d1 <= ld_addr;
    ld_we_d1   <= ld_we && !reset;
    ld_live    <= !reset;
    if (ld_live && !reset && mem_load && (ld_we_d1 || (ld_addr != ld_addr_d1)))
      $fatal(1, "pc9821_dmac: the byte's address snapshot was written inside its two-cycle window (%08h -> %08h, state %0d)",
             ld_addr_d1, ld_addr, state);
  end
  // synthesis translate_on
  // synthesis translate_off
  /* verilator lint_off PROCASSINIT */
  reg cur_addr_live = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    cur_addr_live <= cur_addr_live || reset;
    if (cur_addr_live && !reset && (cur_addr_q != ch_addr[cur]))
      $fatal(1, "pc9821_dmac: cur_addr_q %08h differs from ch_addr[%0d] %08h (state %0d)",
             cur_addr_q, cur, ch_addr[cur], state);
  end
  // synthesis translate_on
  assign mem_load_we = (state == S_DEV) && !(cur_read || cur_verify);
  assign mem_load    = ((state == S_FIRST) && cur_read) || mem_load_we;

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && mem_resp_valid && (state != S_RESP))
      $fatal(1, "pc9821_dmac: mem_resp_valid in state %0d", state);
  // synthesis translate_on
  assign mem_be = (mem_addr[1:0] == 2'd0) ? 4'b0001 :
                  (mem_addr[1:0] == 2'd1) ? 4'b0010 :
                  (mem_addr[1:0] == 2'd2) ? 4'b0100 : 4'b1000;

endmodule

`default_nettype wire
