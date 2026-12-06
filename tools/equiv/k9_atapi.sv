// SPAN: src/pc9821/storage/pc9821_atapi.sv | wire [20:0] cv_step = cv_ph | wire        cv_step_ge
// SPAN: src/pc9821/storage/pc9821_atapi.sv | wire [8:0] rd_t  = | wire       rd_ge
// PLANT: wire [21:0] cv_dif     = {1'b0, cv_x} - {1'b0, cv_step}; => wire [21:0] cv_dif     = {1'b0, cv_x} - {1'b0, cv_step} - 22'd1;
// PLANT: wire       rd_ge = !rd_dif[9]; => wire       rd_ge = !rd_dif[8];
// PLANT: wire [9:0] rd_dif = {1'b0, rd_t} - 10'd147; => wire [9:0] rd_dif = {1'b0, rd_t} - 10'd146;
// Equivalence: pc9821_atapi MSF step and raw-size divider, borrow of one subtract against compare beside subtract.
module m(input [20:0] cv_x, input cv_ph, input [7:0] rd_r, input [26:0] rd_q, output mismatch);
  // SPAN-HERE
  // SPAN-HERE
  wire        o_cv_step_ge = (cv_x >= cv_step);
  wire [20:0] o_cv_x_n     = cv_x - cv_step;
  wire        o_rd_ge      = rd_t >= 9'd147;
  wire [7:0]  o_rd_r_n     = o_rd_ge ? 8'(rd_t - 9'd147) : rd_t[7:0];
  wire [7:0]  rd_r_n       = rd_ge ? rd_dif[7:0] : rd_t[7:0];
  assign mismatch = {cv_step_ge, cv_dif[20:0], rd_ge, rd_r_n} !=
                    {o_cv_step_ge, o_cv_x_n, o_rd_ge, o_rd_r_n};
endmodule
