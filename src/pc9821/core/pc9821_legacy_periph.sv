// Structural legacy peripheral fabric bundling the PC-98 DMAC (uPD71071), FDC (uPD765A), and
// bus mouse (8255 PPI) with the internal FDC <-> DMAC channel 2/3 and IRQ11/IRQ10 routing.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain with active-high synchronous `reset` (pure structural wiring;
//      all reset state lives inside `pc9821_dmac`, `pc9821_fdc`, and `pc9821_mouse`).
//    - `SYS_CLOCK_HZ` defaults to 0 and MUST be `>= 200_000` (elaboration-guarded here to match
//      child preconditions: `pc9821_fdc` requires `>= 200_000`, `pc9821_mouse` requires `>= 240`).
// 2. Handshakes:
//    - DMA sub-bus (`dma_sel`/`dma_wr`/`dma_idx`/`dma_wdata`/`dma_1m_mask` -> `dma_rdata`):
//      `dma_sel` is a 1-cycle side-effecting strobe forwarded directly to `pc9821_dmac`.
//    - DMA memory master (`dma_mem_*`): exposes `pc9821_dmac`'s 1-cycle lookahead protocol
//      (`dma_mem_load`/`dma_mem_addr_nx`/`dma_mem_load_we` 1 cycle ahead of held `dma_mem_req`
//      until `dma_mem_ready`; read beats return on 1-cycle `dma_mem_resp_valid` >= 1 cycle later).
//    - FDC sub-bus, media seam & interrupts (`fdc_*`, `fdd_*`, `fdc_irq`/`fdc_irq10`): `fdc_wr` /
//      `fdc_rd` are 1-cycle strobes qualified by `fdc_cs`; `fdd_*` exposes `pc9821_fdc`'s media
//      request/ready handshake directly; `fdc_irq` (IRQ11) and `fdc_irq10` (IRQ10) are active-high
//      levels gated combinationally by `fdc_strap_2hd`.
//    - Bus mouse sub-bus & PS/2 (`mouse_*`, `ps2_mouse`, `mouse_irq`): `mouse_wr`/`mouse_rd` are
//      1-cycle strobes qualified by `mouse_cs`; `ps2_mouse[24]` is toggle-coded per packet;
//      `mouse_irq` drives IRQ13 from `pc9821_mouse`.
// 3. Latency & Mode Asymmetry:
//    - `dma_rdata` is 0-cycle combinational while `dma_sel && !dma_wr` (idles `8'hFF`);
//      `fdc_rdata` and `mouse_rdata` are 0-cycle combinational; `fdc_strap_2hd` is registered
//      (`pc9821_fdc` `chgreg[0]`).
//    - `fdc_strap_2hd` routes FDC DMA to channel 2 (`1` = 2HD) or channel 3 (`0` = 2DD) and FDC
//      interrupts to `fdc_irq` (IRQ11) or `fdc_irq10` (IRQ10) (NP2kai `io/fdc.c:22-27, :43-56`).
// 4. Packing, Valid Ranges & Alignment:
//    - `dma_idx[4:0]`: mapped indices `0..20` and `24..27` (`21..23`, `28..31` unmapped, read `8'hFF`);
//      `dma_mem_addr[31]` / `dma_mem_addr_nx[31]` are always `0` (31-bit address limit);
//      `dma_mem_be[3:0]` is one-hot from `dma_mem_addr[1:0]`; `dma_mem_din[31:0]` replicates the
//      write byte `{4{byte}}`.
//    - `fdc_addr[2:0]`: register offset `0..4` within the selected 2HD (`fdc_win_2dd=0`) or 2DD
//      (`fdc_win_2dd=1`) FDC I/O window (`0`=`0x90`/`0xC8`, `1`=`0x92`/`0xCA`, `2`=`0x94`/`0xCC`,
//      `3`=`0x04BE`, `4`=`0x00BE`/`0x00BF`; `5..7` unmapped, read `8'hFF`, writes ignored).
//    - `fdd_present[3:0]`, `fdd_wp[3:0]`, `fdd_chg[3:0]`: 1 active-high bit per drive unit `0..3`
//      (units 2..3 unused unless mapped by guest).
//    - `mouse_addr[2:0]`: `0/1/2/3` = 8255 PPI ports A/B/C/control (`0x7FD9/B/D/F`), `4` = IRQ13
//      rate register (`0xBFDB`; `5..7` unmapped, read `8'hFF`, writes ignored);
//      `mouse_dip_strap[2:0]` = SDIP bus-mouse strap bits.
//    - `ps2_mouse[24:0]`: `[24]` packet toggle, `[23:16]` signed delta-Y, `[15:8]` signed delta-X,
//      `[7:0]` PS/2 status/button byte (`[0]` left, `[1]` right, `[2]` middle, `[4]` X-sign,
//      `[5]` Y-sign, `[6]` X-overflow, `[7]` Y-overflow).
`timescale 1ns / 1ps
`default_nettype none

module pc9821_legacy_periph #(
    parameter [31:0] SYS_CLOCK_HZ = 32'd0
) (
    input  wire        clk,
    input  wire        reset,

    // DMA register sub-bus
    input  wire        dma_sel,
    input  wire        dma_wr,
    input  wire [4:0]  dma_idx,
    input  wire [7:0]  dma_wdata,
    input  wire        dma_1m_mask,
    output wire [7:0]  dma_rdata,

    // DMA bus-master memory interface
    output wire [31:0] dma_mem_addr,
    output wire [31:0] dma_mem_addr_nx,
    output wire        dma_mem_load,
    output wire        dma_mem_load_we,
    output wire [31:0] dma_mem_din,
    output wire [3:0]  dma_mem_be,
    output wire        dma_mem_req,
    output wire        dma_mem_we,
    input  wire        dma_mem_ready,
    input  wire [31:0] dma_mem_dout,
    input  wire        dma_mem_resp_valid,

    // FDC register sub-bus
    input  wire        fdc_cs,
    input  wire        fdc_wr,
    input  wire        fdc_rd,
    input  wire [2:0]  fdc_addr,
    input  wire        fdc_win_2dd,
    input  wire [7:0]  fdc_wdata,
    input  wire        fdc_fd_640k,
    input  wire        fdc_fd_auto,
    output wire [7:0]  fdc_rdata,
    output wire        fdc_strap_2hd,

    // FDC interrupts, media seam, and debug outputs
    output wire        fdc_irq,
    output wire        fdc_irq10,
    input  wire [3:0]  fdd_present,
    input  wire [3:0]  fdd_wp,
    input  wire [3:0]  fdd_chg,
    input  wire        fdd_frame_tick,
    output wire        fdd_req,
    output wire        fdd_req_hdr,
    output wire [1:0]  fdd_unit,
    output wire [7:0]  fdd_c,
    output wire [7:0]  fdd_h,
    output wire [7:0]  fdd_tc,
    output wire        fdd_hd,
    output wire        fdd_mf,
    output wire        fdd_2hd,
    output wire        fdd_rpm,
    output wire [7:0]  fdd_r,
    output wire [7:0]  fdd_n,
    output wire [7:0]  fdd_idx,
    output wire        fdd_req_wr,
    output wire [7:0]  fdd_din,
    output wire        fdd_abort,
    input  wire        fdd_ready,
    input  wire        fdd_rdy,
    input  wire        fdd_hdrv,
    input  wire        fdd_err,
    input  wire [7:0]  fdd_dout,
    input  wire [7:0]  fdd_hr,
    input  wire [7:0]  fdd_hn,
    input  wire [7:0]  fdd_hs,
    input  wire        fdd_sdel,
    input  wire        fdd_scrc,
    input  wire [1:0]  fdd_sierr,
    output wire        fdd_ord,
    output wire        fdd_del,
    input  wire [7:0]  fdd_hc,
    input  wire [7:0]  fdd_hh,
    input  wire [1:0]  fdd_swc,
    output wire        fdd_adv,
    output wire [7:0]  dbg_fdc_state,
    output wire [7:0]  dbg_fdc_cmd,
    output wire [31:0] dbg_fdc_result,
    output wire [31:0] dbg_fdc_chrn,

    // Bus mouse sub-bus, PS/2 packet input, and IRQ13
    input  wire        mouse_cs,
    input  wire        mouse_wr,
    input  wire        mouse_rd,
    input  wire [2:0]  mouse_addr,
    input  wire [7:0]  mouse_wdata,
    input  wire [2:0]  mouse_dip_strap,
    output wire [7:0]  mouse_rdata,
    input  wire [24:0] ps2_mouse,
    output wire        mouse_irq
);

  generate
    if (SYS_CLOCK_HZ < 32'd200_000) begin : g_bad_sysclk
      pc9821_legacy_periph_requires_sys_clock_hz_ge_200khz u_err ();
    end
  endgenerate

  /* verilator lint_off UNUSEDSIGNAL */ // FDC uses channels 2/3 only; remaining DMAC handshakes are unused
  wire [3:0] dma_dev_dack;
  wire       dma_dev_we;
  wire       dma_dev_stb;
  wire       dma_dev_tc;
  wire [1:0] dma_dev_ch;
  wire [7:0] dma_dev_dout;
  wire       dma_mem_tc;
  /* verilator lint_on UNUSEDSIGNAL */

  wire       fdc_drq;
  wire [7:0] fdc_dma_out;
  wire       fdc_irq_raw;
  wire       fdc_strap_2hd_i;

  // Channel 2 is the 2HD interface, channel 3 the 2DD one (NP2kai io/fdc.c:22-27, :85-92).
  wire       fdc_drq_ch2 = fdc_drq & fdc_strap_2hd_i;
  wire       fdc_drq_ch3 = fdc_drq & ~fdc_strap_2hd_i;
  wire [1:0] fdc_dma_ch  = fdc_strap_2hd_i ? 2'd2 : 2'd3;

  assign fdc_strap_2hd = fdc_strap_2hd_i;
  // IRQ11 for 2HD, IRQ10 for 2DD (NP2kai fdc_intwait, io/fdc.c:43-56).
  assign fdc_irq       = fdc_irq_raw & fdc_strap_2hd_i;
  assign fdc_irq10     = fdc_irq_raw & ~fdc_strap_2hd_i;

  pc9821_dmac u_dma (
      .clk(clk),
      .reset(reset),
      .sel(dma_sel),
      .write(dma_wr),
      .idx(dma_idx),
      .din(dma_wdata),
      .dma_1m_mask(dma_1m_mask),
      .dout_comb(dma_rdata),
      .dev_drq({fdc_drq_ch3, fdc_drq_ch2, 2'b00}),
      .dev_dack(dma_dev_dack),
      .dev_we(dma_dev_we),
      .dev_stb(dma_dev_stb),
      .dev_tc(dma_dev_tc),
      .dev_ch(dma_dev_ch),
      .dev_dout(dma_dev_dout),
      .dev_din(fdc_dma_out),
      .mem_addr(dma_mem_addr),
      .mem_addr_nx(dma_mem_addr_nx),
      .mem_load(dma_mem_load),
      .mem_load_we(dma_mem_load_we),
      .mem_we(dma_mem_we),
      .mem_be(dma_mem_be),
      .mem_din(dma_mem_din),
      .mem_dout(dma_mem_dout),
      .mem_req(dma_mem_req),
      .mem_ready(dma_mem_ready),
      .mem_resp_valid(dma_mem_resp_valid),
      .mem_tc(dma_mem_tc)
  );

  pc9821_fdc #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ)
  ) fdc (
      .clk(clk),
      .reset(reset),
      .cs(fdc_cs),
      .fd_640k(fdc_fd_640k),
      .fd_auto(fdc_fd_auto),
      .addr(fdc_addr),
      .win_2dd(fdc_win_2dd),
      .strap_2hd(fdc_strap_2hd_i),
      .wr(fdc_wr),
      .rd(fdc_rd),
      .din(fdc_wdata),
      .dout(fdc_rdata),
      .irq(fdc_irq_raw),
      .media_present(fdd_present),
      .writeprotect(fdd_wp),
      .media_chg(fdd_chg),
      .frame_tick(fdd_frame_tick),
      .media_req(fdd_req),
      .media_req_hdr(fdd_req_hdr),
      .media_unit(fdd_unit),
      .media_c(fdd_c),
      .media_h(fdd_h),
      .media_tc(fdd_tc),
      .media_hd(fdd_hd),
      .media_mf(fdd_mf),
      .media_2hd(fdd_2hd),
      .media_rpm(fdd_rpm),
      .media_r(fdd_r),
      .media_n(fdd_n),
      .media_idx(fdd_idx),
      .media_ready(fdd_ready),
      .media_rdy(fdd_rdy),
      .media_hdrv(fdd_hdrv),
      .media_err(fdd_err),
      .media_dout(fdd_dout),
      .media_hr(fdd_hr),
      .media_hn(fdd_hn),
      .media_hs(fdd_hs),
      .media_sdel(fdd_sdel),
      .media_scrc(fdd_scrc),
      .media_sierr(fdd_sierr),
      .media_ord(fdd_ord),
      .media_del(fdd_del),
      .media_hc(fdd_hc),
      .media_hh(fdd_hh),
      .media_swc(fdd_swc),
      .media_adv(fdd_adv),
      .media_wr(fdd_req_wr),
      .media_din(fdd_din),
      .media_abort(fdd_abort),
      .dma_drq(fdc_drq),
      .dma_dack(fdc_strap_2hd_i ? dma_dev_dack[2] : dma_dev_dack[3]),
      .dma_stb(dma_dev_stb && (dma_dev_ch == fdc_dma_ch)),
      .dma_tc(dma_dev_tc && (dma_dev_ch == fdc_dma_ch)),
      .dma_dout(fdc_dma_out),
      .dma_we(dma_dev_we),
      .dma_din(dma_dev_dout),
      .dbg_state(dbg_fdc_state),
      .dbg_cmd(dbg_fdc_cmd),
      .dbg_result(dbg_fdc_result),
      .dbg_chrn(dbg_fdc_chrn)
  );

  pc9821_mouse #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ)
  ) mouse (
      .clk(clk),
      .reset(reset),
      .cs(mouse_cs),
      .addr(mouse_addr),
      .wr(mouse_wr),
      .rd(mouse_rd),
      .din(mouse_wdata),
      .dout(mouse_rdata),
      .dip_strap(mouse_dip_strap),
      .ps2_mouse(ps2_mouse),
      .irq(mouse_irq)
  );

endmodule

`default_nettype wire
