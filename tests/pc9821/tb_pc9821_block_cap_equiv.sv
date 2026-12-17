`timescale 1ns/1ps

// tb_pc9821_block_cap_equiv - the block engine reads the share's slot latches instead of its own copy.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_BLOCK_CAP_EQUIV: pc9821_block_share, whose block engine (pc9821_block_io, EXT_MEDIA 1) judges past-the-end, unmounted and read-only requests from the share's own per-slot capacity and read-only latches, is cycle-for-cycle the share that re-latched the selected slot's capacity, mounted and read-only flags into the engine on every ARB_META cycle and every in-place mount (pc9821_block_share_ref.sv, the module as of 7d85c661): both run in lockstep on the same random stimulus (mounts of the four slots, A and D hard disks and B and C floppies, at three mount rates, of empty, sub-sector, odd, small, 2 TB+ and random sizes, read-only at random; reads and writes on both requesters, window and unit bits, LBAs near the end of the image; resets; and an hps_io host model that acknowledges each slot's request and streams buffer words), every output of the share - both requesters' done, error, busy, buffer ports and capacity view, and all four slots' sd_lba, block count, rd/wr and write data - agrees on every clock for 4.5 million clocks, and on every accepted request the reference engine's latched capacity, mounted and read-only flags equal the share's latch for that slot; the run must cover past-the-end rejects, read-only-write rejects, ARB_META cycles, mounts while the engine holds a request and ejects while a request is owed.
//
// ==== DUT ====
// ==== STIMULUS ====
// ==== CHECKS ====
// ==== VERDICT ====

module tb_pc9821_block_cap_equiv;
  reg clk = 0; always #5 clk = ~clk;
  reg rst_n = 0;
  reg a_m=0,a_ro=0,d_m=0,d_ro=0,b_m=0,b_ro=0,c_m=0,c_ro=0;
  reg [63:0] a_sz=0,d_sz=0,b_sz=0,c_sz=0;
  reg a_rd=0,a_wr=0,a_win=0,a_unit=0; reg [31:0] a_lba=0;
  reg b_rd=0,b_wr=0,b_slot=0; reg [15:0] b_lba=0;
  reg [15:0] a_rdd=0,b_rdd=0;
  reg a_ack=0,b_ack=0,c_ack=0,d_ack=0;
  reg sbw=0; reg [12:0] sba=0; reg [15:0] sbd=0;

`define OUTS(p) \
  wire p``a_mounted,p``a_readonly; wire [31:0] p``a_capacity; \
  wire p``a_done,p``a_err,p``a_busy,p``a_we; wire [7:0] p``a_ba,p``a_rda; wire [15:0] p``a_bd; \
  wire [31:0] p``a_sdl,p``b_sdl,p``c_sdl,p``d_sdl; wire [5:0] p``a_cnt,p``b_cnt,p``c_cnt,p``d_cnt; \
  wire p``a_sdrd,p``a_sdwr,p``b_sdrd,p``b_sdwr,p``c_sdrd,p``c_sdwr,p``d_sdrd,p``d_sdwr; \
  wire [15:0] p``a_din,p``b_din,p``c_din,p``d_din; \
  wire p``b_done,p``b_err,p``b_busy,p``b_we; wire [7:0] p``b_ba,p``b_rda; wire [15:0] p``b_bd; wire [31:0] p``hps;

  `OUTS(o_)
  `OUTS(n_)

`define INST(MOD,p,name) \
  MOD name ( .clk(clk), .rst_n(rst_n), \
    .a_img_mounted(a_m), .a_img_readonly(a_ro), .a_img_size(a_sz), \
    .a_mounted(p``a_mounted), .a_readonly(p``a_readonly), .a_capacity(p``a_capacity), \
    .a_req_read(a_rd), .a_req_write(a_wr), .a_req_lba(a_lba), .a_req_window(a_win), .a_req_unit(a_unit), \
    .a_req_done(p``a_done), .a_req_error(p``a_err), .a_busy(p``a_busy), .a_buf_we(p``a_we), .a_buf_addr(p``a_ba), \
    .a_buf_data(p``a_bd), .a_buf_rd_addr(p``a_rda), .a_buf_rd_data(a_rdd), \
    .a_sd_lba(p``a_sdl), .a_sd_blk_cnt(p``a_cnt), .a_sd_rd(p``a_sdrd), .a_sd_wr(p``a_sdwr), .a_sd_ack(a_ack), .a_sd_buff_din(p``a_din), \
    .d_img_mounted(d_m), .d_img_readonly(d_ro), .d_img_size(d_sz), \
    .d_sd_lba(p``d_sdl), .d_sd_blk_cnt(p``d_cnt), .d_sd_rd(p``d_sdrd), .d_sd_wr(p``d_sdwr), .d_sd_ack(d_ack), .d_sd_buff_din(p``d_din), \
    .b_img_mounted(b_m), .b_img_readonly(b_ro), .b_img_size(b_sz), \
    .b_req_read(b_rd), .b_req_write(b_wr), .b_req_lba(b_lba), .b_req_slot(b_slot), \
    .b_req_done(p``b_done), .b_req_error(p``b_err), .b_busy(p``b_busy), .b_buf_we(p``b_we), .b_buf_addr(p``b_ba), \
    .b_buf_data(p``b_bd), .b_buf_rd_addr(p``b_rda), .b_buf_rd_data(b_rdd), \
    .b_sd_lba(p``b_sdl), .b_sd_blk_cnt(p``b_cnt), .b_sd_rd(p``b_sdrd), .b_sd_wr(p``b_sdwr), .b_sd_ack(b_ack), .b_sd_buff_din(p``b_din), \
    .c_img_mounted(c_m), .c_img_readonly(c_ro), .c_img_size(c_sz), \
    .c_sd_lba(p``c_sdl), .c_sd_blk_cnt(p``c_cnt), .c_sd_rd(p``c_sdrd), .c_sd_wr(p``c_sdwr), .c_sd_ack(c_ack), .c_sd_buff_din(p``c_din), \
    .sd_buff_wr(sbw), .sd_buff_addr(sba), .sd_buff_dout(sbd), .dbg_hps_cycles(p``hps) );

  // ==== DUT ====
  `INST(pc9821_block_share_ref, o_, orig)
  `INST(pc9821_block_share, n_, newd)

  wire [511:0] ov = {o_a_mounted,o_a_readonly,o_a_capacity,o_a_done,o_a_err,o_a_busy,o_a_we,o_a_ba,o_a_rda,o_a_bd,
    o_a_sdl,o_b_sdl,o_c_sdl,o_d_sdl,o_a_cnt,o_b_cnt,o_c_cnt,o_d_cnt,o_a_sdrd,o_a_sdwr,o_b_sdrd,o_b_sdwr,o_c_sdrd,o_c_sdwr,o_d_sdrd,o_d_sdwr,
    o_a_din,o_b_din,o_c_din,o_d_din,o_b_done,o_b_err,o_b_busy,o_b_we,o_b_ba,o_b_rda,o_b_bd,o_hps};
  wire [511:0] nv = {n_a_mounted,n_a_readonly,n_a_capacity,n_a_done,n_a_err,n_a_busy,n_a_we,n_a_ba,n_a_rda,n_a_bd,
    n_a_sdl,n_b_sdl,n_c_sdl,n_d_sdl,n_a_cnt,n_b_cnt,n_c_cnt,n_d_cnt,n_a_sdrd,n_a_sdwr,n_b_sdrd,n_b_sdwr,n_c_sdrd,n_c_sdwr,n_d_sdrd,n_d_sdwr,
    n_a_din,n_b_din,n_c_din,n_d_din,n_b_done,n_b_err,n_b_busy,n_b_we,n_b_ba,n_b_rda,n_b_bd,n_hps};

  function automatic [63:0] pick_size(input [31:0] r);
    case (r % 10)
      0: pick_size = 64'd0;
      1: pick_size = 64'd300;
      2: pick_size = 64'd512;
      3: pick_size = 64'd1024;
      4: pick_size = 64'd2560;
      5: pick_size = 64'd2567;
      6: pick_size = 64'd20480;
      7: pick_size = 64'h40000000000 + 64'd512;
      8: pick_size = 64'h2000000 + 64'd1024;
      default: pick_size = {32'd0, $urandom} & 64'h7FFFF;
    endcase
  endfunction

  integer nej = 0; integer mrate; integer cyc, nacc, nrej, npast, nmeta, nmnt_held, nro, errs;
  reg [31:0] r;
  // host model, driven by orig's outputs (equal to newd's as long as the compare holds)
  integer hcnt; reg hact; reg [1:0] hslot;
  wire any_req_a = o_a_sdrd|o_a_sdwr, any_req_b=o_b_sdrd|o_b_sdwr, any_req_c=o_c_sdrd|o_c_sdwr, any_req_d=o_d_sdrd|o_d_sdwr;
  always @(posedge clk) if (rst_n && orig.engine.eject && orig.engine.req_owed) nej <= nej + 1;
  // ==== STIMULUS ====
  initial begin
    nacc=0;nrej=0;npast=0;nmeta=0;nmnt_held=0;nro=0;errs=0; hact=0; hcnt=0; hslot=0; mrate=1500;
    for (cyc=0; cyc<4500000; cyc=cyc+1) begin
      @(negedge clk);
      mrate = (cyc < 1500000) ? 1500 : (cyc < 3000000) ? 200 : 40;
      // ==== CHECKS ====
      // compare outputs
      if (ov !== nv) begin errs=errs+1; if (errs<10) $display("FAIL CHK-1 cycle %0d o=%h n=%h", cyc, ov, nv); end
      // engine-level invariant at accept
      if (rst_n && (orig.bio_req_read || orig.bio_req_write)) begin
        if (orig.engine.capacity !== newd.md_capacity || orig.engine.mounted !== (|newd.md_capacity) ||
            orig.engine.readonly !== newd.md_latch_ro) begin
          errs=errs+1; if (errs<10) $display("FAIL CHK-2 cycle %0d eng=%h md=%h", cyc, orig.engine.capacity, newd.md_capacity); end
        nacc=nacc+1;
        if (orig.engine.req_reject) nrej=nrej+1;
        if (orig.engine.req_past_end && orig.engine.mounted) npast=npast+1;
        if (orig.engine.mounted && orig.bio_req_write && orig.engine.readonly) nro=nro+1;
      end
      if (orig.arb == 2'd1) nmeta=nmeta+1;
      if (orig.arb == 2'd3 && (a_m|b_m|c_m|d_m)) nmnt_held=nmnt_held+1;
      // drive next inputs
      r = $urandom;
      rst_n = !((r % 20011) == 0);
      a_m=0;b_m=0;c_m=0;d_m=0;
      if ((($urandom) % mrate) == 0) begin
        r=$urandom;
        case (r%4) 0: begin a_m=1; a_sz=pick_size($urandom); a_ro=$urandom; end
                   1: begin b_m=1; b_sz=pick_size($urandom); b_ro=$urandom; end
                   2: begin c_m=1; c_sz=pick_size($urandom); c_ro=$urandom; end
                   default: begin d_m=1; d_sz=pick_size($urandom); d_ro=$urandom; end endcase
      end
      a_rd=0;a_wr=0;b_rd=0;b_wr=0;
      if (!o_a_busy && (($urandom % 40) == 0)) begin
        r=$urandom; a_rd = r[0]; a_wr = !r[0]; a_win=r[1]; a_unit=r[2]; a_lba = r[3] ? ($urandom % 48) : (r[4] ? a_lba+1 : $urandom);
      end
      if (!o_b_busy && (($urandom % 40) == 0)) begin
        r=$urandom; b_rd=1; b_wr=r[0]; b_slot=r[1]; b_lba = r[2] ? ($urandom % 48) : $urandom;
      end
      a_rdd=$urandom; b_rdd=$urandom;
      // host
      sbw=0;
      if (!hact) begin
        a_ack=0;b_ack=0;c_ack=0;d_ack=0;
        if ((any_req_a|any_req_b|any_req_c|any_req_d) && ($urandom%8)==0) begin
          hact=1; hcnt=0; hslot = any_req_a?0:any_req_b?1:any_req_c?2:3;
          sba = 0;
        end
      end else begin
        a_ack = (hslot==0); b_ack=(hslot==1); c_ack=(hslot==2); d_ack=(hslot==3);
        if (($urandom%4)!=0) begin sbw=1; sbd=$urandom; sba = (hcnt < 2048) ? hcnt[12:0] : 0; hcnt=hcnt+1; end
        if (hcnt > (($urandom%3)==0 ? 300 : 2100) || ($urandom%5000)==0) hact=0;
      end
    end
    // ==== VERDICT ====
    $display("TB_PC9821_BLOCK_CAP_EQUIV: cycles=%0d accepts=%0d rejects=%0d past_end=%0d ro_write=%0d eject_while_owed=%0d meta_cycles=%0d mount_while_held=%0d mismatches=%0d",
             cyc, nacc, nrej, npast, nro, nej, nmeta, nmnt_held, errs);
    if (nacc < 10000 || npast < 1000 || nro < 1000 || nmeta < 1000 || nmnt_held < 100 || nej < 10) begin
      errs = errs + 1;
      $display("FAIL CHK-3 the run was vacuous");
    end
    if (errs != 0) $fatal(1, "TB_PC9821_BLOCK_CAP_EQUIV: FAIL (%0d errors)", errs);
    $display("TB_PC9821_BLOCK_CAP_EQUIV: PASS");
    $finish;
  end
endmodule
