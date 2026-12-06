// NEC's uPD71071: 8237-compatible, four channels, PC-98 addressing; register behaviour is
// NP2kai's io/dmac.c (chip: nec-core-survey section 6; windows: IO-11).

// Write-only registers answer rather than float: 0xFF at 0x13/0x15/0x17/0x19/0x1D/0x1F, 0x00 at 0x11/0x1B.
// 0x1B does not clear the byte flip-flop (NP2kai io/dmac.c:202-215).
// Count is N+1: NP2kai mem/dmax86.c:19-24 tests before decrementing; ITF self-test BANK4@0xF83EF cannot tell.
// Not modelled: 16-bit transfers, memory-to-memory, mode pacing, the 0xE05-0xE0B window.

`default_nettype none

module pc9821_dmac (
    input wire clk,
    input wire reset,

    input  wire        sel,
    input  wire        write,
    input  wire [4:0]  idx,
    input  wire [7:0]  din,
    output reg  [7:0]  dout,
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

  // Register index in the 0x01..0x29 window as NP2kai's dmaco00[16]/dmaco21[8]; not the port number.
  localparam [4:0] R_CLEAR_FF  = 5'd12;
  localparam [4:0] R_MASTER    = 5'd13;
  localparam [4:0] R_CLEARMSK  = 5'd14;
  localparam [4:0] R_ALLMSK    = 5'd15;
  localparam [4:0] R_BOUND     = 5'd20;

  // Autoinitialize reload is 8237 datasheet behaviour; NP2kai never reads adrsorg/lengorg (mem/dmax86.c).
  reg [30:0] ch_addr [0:3];
  reg [15:0] ch_count[0:3];

  (* ramstyle = "M10K, no_rw_check" *) reg [3:0][7:0] org_lo [0:3];   // {count 7:0, address 23:0}
  (* ramstyle = "M10K, no_rw_check" *) reg      [7:0] org_c1 [0:3];   // count 15:8
  initial begin
    for (int k = 0; k < 4; k++) begin
      org_lo[k] = 32'h0; org_c1[k] = 8'h00;
    end
  end
  reg [31:0] org_qlo;
  reg [7:0]  org_qc1;
  wire [39:0] org_q = {org_qc1, org_qlo};
  reg [7:0]  ch_mode [0:3];
  reg [1:0]  ch_bound[0:3];
  wire [7:0] bound_rd = {ch_bound[3], ch_bound[2], ch_bound[1], ch_bound[0]};

  reg lh;

  // stat[7:4] (request state) is never written, as in NP2kai (io/dmac.c:162-165 vs :327/:334); a 0x11 read clears stat[3:0] only (io/dmac.c:290-294).
  reg [3:0] mask;
  reg [7:0] stat;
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

  wire [3:0] req      = dev_drq | sw_req;
  wire [3:0] want     = req & ~mask;
  wire       any_want = |want;

  wire cpu_wr         = sel && write;
  wire cpu_rd         = sel && !write;
  wire [1:0] cpu_chan = idx[2:1];
  wire [1:0] cpu_bank_ch = idx[1:0] + 2'd1;
  wire cpu_addr_half  = cpu_wr && (idx <= 5'd7) && !idx[0];
  wire cpu_cnt_half   = cpu_wr && (idx <= 5'd7) &&  idx[0];
  wire cpu_bank       = cpu_wr && (idx >= 5'd16) && (idx <= 5'd19);
  wire cpu_master     = cpu_wr && (idx == R_MASTER);
  wire cpu_status_rd  = cpu_rd && (idx == 5'd8);
  wire fin_tc         = (state == S_FIN) && (ch_count[cur] == 16'd0);
  wire autoinit       = ch_mode[cur][4];

  wire [7:0] stat_set = fin_tc ? (8'h01 << cur) : 8'h00;
  // A 0x11 read clears only the TC nibble: NP2kai dmac_i11 (io/dmac.c:290-294).
  wire [7:0] stat_clr = (cpu_cnt_half  ? (8'h01 << cpu_chan) : 8'h00) |
                        (cpu_status_rd ? 8'h0F : 8'h00);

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
  wire [3:0] sw_tc_clr  = fin_tc ? (4'b0001 << cur) : 4'h0;
  wire [3:0] sw_cpu_wr  = sw_req_wr ? (4'b0001 << din[1:0]) : 4'h0;
  wire [3:0] sw_cpu_val = (sw_req_wr && din[2]) ? sw_cpu_wr : 4'h0;

  // Count is N+1: NP2kai mem/dmax86.c tests before decrementing. Direction is mode bit 5.
  wire [30:0] addr_base = (fin_tc && autoinit) ? {7'd0, org_q[23:0]}
                        : (ch_mode[cur][5] ? (cur_addr_q - 31'd1)
                                           : (cur_addr_q + 31'd1));
  wire [15:0] cnt_base  = fin_tc ? (autoinit ? org_q[39:24] : 16'hFFFF)
                                 : (ch_count[cur] - 16'd1);
  wire addr_hit = (cpu_addr_half && (cpu_chan == cur)) ||
                  (cpu_bank && (cpu_bank_ch == cur)) || cpu_master;
  wire cnt_hit  = (cpu_cnt_half && (cpu_chan == cur)) || cpu_master;
  wire [30:0] addr_cpu_val = cpu_master ? 31'd0
                           // A bank write zeroes bits 30:24: NP2kai dmac_o21 (io/dmac.c:242).
                           : cpu_bank  ? {7'd0000000, din, addr_base[15:0]}
                           : (lh ? {addr_base[30:16], din, addr_base[7:0]}
                                 : {addr_base[30:8],  din});
  wire [15:0] cnt_cpu_val = cpu_master ? 16'h0
                          : (lh ? {din, cnt_base[7:0]}
                                : {cnt_base[15:8], din});

  integer i;

  reg  [1:0] org_wa;
  reg  [4:0] org_wl;
  always @* begin
    org_wa = idx[2:1];
    org_wl = 5'b00000;
    if (sel && write && !reset) begin
      if (idx <= 5'd7) begin
        if (idx[0]) org_wl = lh ? 5'b10000 : 5'b01000;
        else        org_wl = lh ? 5'b00010 : 5'b00001;
      end else if (idx >= 5'd16 && idx <= 5'd19) begin
        org_wa = idx[1:0] + 2'd1;                           // NP2kai's ((port >> 1) + 1) & 3
        org_wl = 5'b00100;
      end
    end
  end
  always @(posedge clk) begin
    if (org_wl[0]) org_lo[org_wa][0] <= din;
    if (org_wl[1]) org_lo[org_wa][1] <= din;
    if (org_wl[2]) org_lo[org_wa][2] <= din;
    if (org_wl[3]) org_lo[org_wa][3] <= din;
    org_qlo <= org_lo[cur];
  end
  always @(posedge clk) begin
    if (org_wl[4]) org_c1[org_wa] <= din;
    org_qc1 <= org_c1[cur];
  end

  always @(posedge clk) begin
    if (reset) begin
      lh        <= 1'b0;
      mask      <= 4'hF;
      stat      <= 8'h00;
      sw_req    <= 4'h0;
      state     <= S_IDLE;
      cur       <= 2'd0;
      cur_read  <= 1'b0;
      cur_verify<= 1'b0;
      cur_byte  <= 8'h00;
      mem_req   <= 1'b0;
      mem_addr  <= 32'd0;
      mem_din   <= 32'd0;
      dout      <= 8'hFF;
      for (i = 0; i < 4; i = i + 1) begin
        ch_addr[i]      <= 31'd0;
        ch_count[i]     <= 16'd0;
        ch_mode[i]      <= 8'h00;
        ch_bound[i]     <= 2'd0;
      end
    end else begin
      stat   <= (stat & ~stat_clr) | stat_set;
      mask   <= ((mask | mask_tc_set) & ~mask_cpu_wr) | (mask_cpu_val & mask_cpu_wr);
      sw_req <= ((sw_req & ~sw_tc_clr) & ~sw_cpu_wr) | (sw_cpu_val & sw_cpu_wr);

      if (sel && write) begin
        case (idx)
          5'd0, 5'd2, 5'd4, 5'd6: begin
            if (!lh) begin
              if (!(state == S_FIN && idx[2:1] == cur))
                ch_addr    [idx[2:1]][7:0]   <= din;
            end else begin
              if (!(state == S_FIN && idx[2:1] == cur))
                ch_addr    [idx[2:1]][15:8]  <= din;
            end
            lh <= ~lh;
          end
          // A count write clears the channel's TC bit: NP2kai dmac_o03.
          5'd1, 5'd3, 5'd5, 5'd7: begin
            if (!lh) begin
              if (!(state == S_FIN && idx[2:1] == cur))
                ch_count    [idx[2:1]][7:0]  <= din;
            end else begin
              if (!(state == S_FIN && idx[2:1] == cur))
                ch_count    [idx[2:1]][15:8] <= din;
            end
            lh <= ~lh;
          end
          5'd8: ;
          5'd9, 5'd10, R_CLEARMSK, R_ALLMSK: ;
          5'd11: ch_mode[din[1:0]] <= din;
          R_CLEAR_FF: lh <= 1'b0;
          // 0x1B does not clear the byte flip-flop: NP2kai dmac_o1b (io/dmac.c:202-215).
          R_MASTER: begin
            for (i = 0; i < 4; i = i + 1) begin
              if (!(state == S_FIN && i[1:0] == cur)) begin
                ch_addr[i]  <= 31'd0;
                ch_count[i] <= 16'd0;
              end
            end
          end
          // A bank write zeroes bits 30:24: NP2kai dmac_o21 (io/dmac.c:242).
          // Channel is `((port >> 1) + 1) & 3` as NP2kai (QEMU's formula differs); the 2-bit literal wraps 0x27 to channel 0.
          5'd16, 5'd17, 5'd18, 5'd19: begin
            if (!(state == S_FIN && idx[1:0] + 2'd1 == cur)) begin
              ch_addr    [idx[1:0] + 2'd1][23:16] <= din;
              ch_addr    [idx[1:0] + 2'd1][30:24] <= 7'd0000000;
            end
          end
          R_BOUND: ch_bound[din[1:0]] <= din[3:2];
          default: ;
        endcase
      end

      if (sel && !write) begin
        case (idx)
          // Reads of the address/count halves toggle the byte flip-flop too (NP2kai dmac_i01/dmac_i03); not firmware-proven.
          5'd0, 5'd2, 5'd4, 5'd6: begin
            dout <= lh ? ch_addr[idx[2:1]][15:8] : ch_addr[idx[2:1]][7:0];
            lh   <= ~lh;
          end
          5'd1, 5'd3, 5'd5, 5'd7: begin
            dout <= lh ? ch_count[idx[2:1]][15:8] : ch_count[idx[2:1]][7:0];
            lh   <= ~lh;
          end
          // A status read clears stat[3:0] only: NP2kai dmac_i11 `dmac.stat &= 0xf0` (io/dmac.c:290-294).
          5'd8: begin
            dout      <= stat;
          end
          // 0x1B reads 0x00 on the machine (the capture wins over NP2kai's float).
          R_MASTER: dout <= 8'h00;
          // The bank port reads its low nibble only: docs/probes/RDBACK.TXT:153-156 (0xA5 written, 0x05 read).
          // NP2kai has no read handler (io/dmac.c:354); qemu returns the whole byte (hw/dma/pc98-dma.c:296-298).
          5'd16, 5'd17, 5'd18, 5'd19:
            dout <= {4'b0000, ch_addr[idx[1:0] + 2'd1][19:16]};
          // 0x29 packs all four channels' bounds, channel n in bits 2n+1:2n: docs/probes/XE10Z-XE10.TXT:205, docs/probes/RDBACK.TXT:157.
          // NP2kai and qemu-pc98 have no read handler (io/dmac.c:336-338; hw/dma/pc98-dma.c:273-276).
          R_BOUND: dout <= bound_rd;
          5'd9, 5'd10, 5'd11, R_CLEAR_FF, R_ALLMSK: dout <= 8'hFF;
          default: dout <= 8'hFF;
        endcase
      end

      case (state)
        S_IDLE: if (any_want) begin
          for (i = 3; i >= 0; i = i - 1)
            if (want[i]) cur <= i[1:0];
          state <= S_SEL;
        end

        S_SEL: state <= S_FIRST;

        S_FIRST: begin
          cur_read   <= (ch_mode[cur][3:2] == 2'b10) || (ch_mode[cur][3:2] == 2'b11);
          cur_verify <= (ch_mode[cur][3:2] == 2'b00);
          if (ch_mode[cur][3:2] == 2'b10 || ch_mode[cur][3:2] == 2'b11) begin
            mem_req  <= 1'b1;
            mem_addr <= mem_addr_nx;
            state    <= S_MEM;
          end else begin
            // A verify channel moves no memory byte (NP2kai calls only inproc()).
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
          ch_addr[cur]  <= addr_hit ? addr_cpu_val : addr_base;
          ch_count[cur] <= cnt_hit  ? cnt_cpu_val  : cnt_base;
          state <= S_IDLE;
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  always @* begin
    dout_comb = 8'hFF;
    if (sel && !write) begin
      case (idx)
        5'd0, 5'd2, 5'd4, 5'd6: dout_comb = lh ? ch_addr[idx[2:1]][15:8] : ch_addr[idx[2:1]][7:0];
        5'd1, 5'd3, 5'd5, 5'd7: dout_comb = lh ? ch_count[idx[2:1]][15:8] : ch_count[idx[2:1]][7:0];
        5'd8: dout_comb = stat;
        R_MASTER: dout_comb = 8'h00;
        5'd16, 5'd17, 5'd18, 5'd19:
          dout_comb = {4'b0000, ch_addr[idx[1:0] + 2'd1][19:16]};
        R_BOUND: dout_comb = bound_rd;
        default: dout_comb = 8'hFF;
      endcase
    end
  end

  assign dev_dack = (state == S_DEV) ? (4'b0001 << cur) : 4'b0000;
  assign dev_we   = (state == S_DEV) && cur_read;
  assign dev_stb  = (state == S_DEV);
  // TC with the last byte's strobe/dack: NP2kai mem/dmax86.c:19-24 (DMAEXT_END in the final byte's step).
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
    cur_addr_nx = ch_addr[cur_nx];
    if (state == S_FIN)
      cur_addr_nx = addr_hit ? addr_cpu_val : addr_base;
    else if (cpu_master)
      cur_addr_nx = 31'd0;
    else if (cpu_addr_half && (cpu_chan == cur_nx)) begin
      if (lh) cur_addr_nx[15:8] = din;
      else    cur_addr_nx[7:0]  = din;
    end else if (cpu_bank && (cpu_bank_ch == cur_nx)) begin
      cur_addr_nx[23:16] = din;
      cur_addr_nx[30:24] = 7'd0;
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
  assign mem_load    = ((state == S_FIRST) && ch_mode[cur][3]) || mem_load_we;

  assign mem_be = (mem_addr[1:0] == 2'd0) ? 4'b0001 :
                  (mem_addr[1:0] == 2'd1) ? 4'b0010 :
                  (mem_addr[1:0] == 2'd2) ? 4'b0100 : 4'b1000;

endmodule

`default_nettype wire
