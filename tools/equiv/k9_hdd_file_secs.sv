// SPAN: src/pc9821/storage/pc9821_hdd_image.sv | wire [31:0] hdr_secs | wire [31:0] file_secs_s
// PLANT: wire [31:0] file_secs_s  = file_dif[32] ? 32'd0 : file_dif[31:0]; => wire [31:0] file_secs_s  = file_dif[31] ? 32'd0 : file_dif[31:0];
// Equivalence: pc9821_hdd_image file-sector clamp from the subtract borrow.
module m(input [31:0] raw_cap_s, input [20:0] h_hsize, output mismatch);
  // SPAN-HERE
  wire [31:0] o_file_secs_s  = (raw_cap_s > hdr_secs) ? raw_cap_s - hdr_secs : 32'd0;
  assign mismatch = file_secs_s != o_file_secs_s;
endmodule
