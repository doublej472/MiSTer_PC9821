// SPAN: src/pc9821/storage/pc9821_block_share.sv | assign a_sd_lba     = | assign c_sd_wr      =
// PLANT: assign b_sd_rd      = (eng_owner && !eng_slot) ? bio_sd_rd      : 1'b0; => assign b_sd_rd      = bio_sd_rd;
// PLANT: assign a_sd_lba     = bio_sd_lba; => assign a_sd_lba     = 32'd0;
// PLANT: assign d_sd_lba     = bio_sd_lba; => assign d_sd_lba     = 32'd0;
// PLANT: assign c_sd_blk_cnt = bio_sd_blk_cnt; => assign c_sd_blk_cnt = 6'd0;
// Equivalence: pc9821_block_share slot outputs against the fully gated form, under a live request.
module m(input eng_owner, eng_slot, input [31:0] bio_sd_lba, input [5:0] bio_sd_blk_cnt,
         input bio_sd_rd, bio_sd_wr, input a_sd_ack, b_sd_ack, c_sd_ack, d_sd_ack,
         output mismatch);
  wire [31:0] a_sd_lba, b_sd_lba, c_sd_lba, d_sd_lba;
  wire  [5:0] a_sd_blk_cnt, b_sd_blk_cnt, c_sd_blk_cnt, d_sd_blk_cnt;
  wire        a_sd_rd, a_sd_wr, b_sd_rd, b_sd_wr, c_sd_rd, c_sd_wr, d_sd_rd, d_sd_wr;
  // SPAN-HERE
  wire sa = !eng_owner && !eng_slot, sd = !eng_owner && eng_slot;
  wire sb = eng_owner && !eng_slot,  sc = eng_owner && eng_slot;
  wire [31:0] o_a_lba = sa ? bio_sd_lba : 32'd0, o_d_lba = sd ? bio_sd_lba : 32'd0;
  wire [31:0] o_b_lba = sb ? bio_sd_lba : 32'd0, o_c_lba = sc ? bio_sd_lba : 32'd0;
  wire  [5:0] o_a_blk = sa ? bio_sd_blk_cnt : 6'd0, o_d_blk = sd ? bio_sd_blk_cnt : 6'd0;
  wire  [5:0] o_b_blk = sb ? bio_sd_blk_cnt : 6'd0, o_c_blk = sc ? bio_sd_blk_cnt : 6'd0;
  wire o_a_rd = sa && bio_sd_rd, o_a_wr = sa && bio_sd_wr, o_d_rd = sd && bio_sd_rd, o_d_wr = sd && bio_sd_wr;
  wire o_b_rd = sb && bio_sd_rd, o_b_wr = sb && bio_sd_wr, o_c_rd = sc && bio_sd_rd, o_c_wr = sc && bio_sd_wr;
  wire la = o_a_rd || o_a_wr, lb = o_b_rd || o_b_wr, lc = o_c_rd || o_c_wr, ld = o_d_rd || o_d_wr;
  assign mismatch =
      {a_sd_rd, a_sd_wr, b_sd_rd, b_sd_wr, c_sd_rd, c_sd_wr, d_sd_rd, d_sd_wr}
        != {o_a_rd, o_a_wr, o_b_rd, o_b_wr, o_c_rd, o_c_wr, o_d_rd, o_d_wr}
   || (la && (a_sd_lba != o_a_lba || a_sd_blk_cnt != o_a_blk))
   || (lb && (b_sd_lba != o_b_lba || b_sd_blk_cnt != o_b_blk))
   || (lc && (c_sd_lba != o_c_lba || c_sd_blk_cnt != o_c_blk))
   || (ld && (d_sd_lba != o_d_lba || d_sd_blk_cnt != o_d_blk));
endmodule
