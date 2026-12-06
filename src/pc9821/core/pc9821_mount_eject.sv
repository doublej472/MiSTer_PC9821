// Turns the OSD eject actions into the img_mounted event with img_size 0 that hps_io slot consumers read.
// img_size/img_readonly are valid only while img_mounted is active: sys/hps_io.sv:158-159 `valid only for active bit in img_mounted`; written at sys/hps_io.sv:518-523 `img_mounted  <= io_din[VD:0] ? io_din[VD:0] : 1'b1;`, img_mounted falls at sys/hps_io.sv:349 `img_mounted <= 0;`.
`default_nettype none

module pc9821_mount_eject #(
    parameter integer N = 4
) (
    input  wire         clk,
    input  wire [N-1:0] hps_mounted,
    input  wire [63:0]  hps_size,
    input  wire         hps_readonly,
    input  wire [N-1:0] eject_req,
    output wire [N-1:0] img_mounted,
    output wire [63:0]  img_size,
    output wire         img_readonly
);

  reg [N-1:0] eject_q;
  reg [N-1:0] pend;
  reg [N-1:0] hps_d;
  reg [N-1:0] mounted_q;
  wire [63:0] size_q;
  wire        readonly_q;
  initial begin
    eject_q = {N{1'b0}};
    pend    = {N{1'b0}};
    hps_d   = {N{1'b0}};
    mounted_q  = {N{1'b0}};
  end

  wire [N-1:0] eject_ev = eject_req & ~eject_q;
  wire [N-1:0] pick     = pend & (~pend + {{(N-1){1'b0}}, 1'b1});
  wire         quiet    = ~|hps_mounted && ~|hps_d && ~|(pick & mounted_q);
  wire [N-1:0] issue    = quiet ? pick : {N{1'b0}};

  always @(posedge clk) begin
    eject_q <= eject_req;
    pend    <= (pend | eject_ev) & ~issue;
  end

  always @(posedge clk) begin
    hps_d      <= hps_mounted;
    mounted_q  <= hps_d | issue;
  end
  pc9821_static_stage #(.W(65), .DEPTH(1)) u_size_stage (
      .clk(clk), .d((|issue) ? 65'd0 : {hps_readonly, hps_size}), .q({readonly_q, size_q}),
      .chk_en(|hps_d));
  assign img_mounted  = mounted_q;
  assign img_size     = size_q;
  assign img_readonly = readonly_q;

  // synthesis translate_off
  reg [N-1:0] issue_q;
  initial issue_q = {N{1'b0}};
  always @(posedge clk) issue_q <= issue;
  always @(posedge clk) begin
    if ((|issue) && (|hps_d))
      $error("pc9821_mount_eject: an eject issued while hps_io is mounting (size mux collision)");
    if ((issue & (issue - {{(N-1){1'b0}}, 1'b1})) != {N{1'b0}})
      $error("pc9821_mount_eject: more than one slot ejected in one cycle");
    if ((|(issue & mounted_q)) || (|(issue_q & (hps_d | issue))))
      $error("pc9821_mount_eject: an eject joined another event's level on its slot");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
