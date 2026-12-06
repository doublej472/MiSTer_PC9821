// MiSTer ioctl -> hidden PC-9821 firmware-pack writer.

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

    output reg         rom_ready,
    output reg         load_error,
    output wire        saw_download,
    output reg         cpu_run
);

  reg download_d;
  wire selected = ioctl_download && (ioctl_index == IOCTL_INDEX);
  wire incoming = selected && ioctl_wr;
  wire address_ok = (ioctl_addr < PACK_BYTES) && !ioctl_addr[0];

  initial begin
    rom_ready    = 1'b0;
    load_error   = 1'b0;
    cpu_run      = 1'b0;
  end
  /* verilator lint_off PROCASSINIT */
  reg saw_download_r = 1'b0;
  reg got_last = 1'b0;
  /* verilator lint_on PROCASSINIT */
  assign saw_download = saw_download_r;

  localparam [31:0] TOP_BANK_OFF   = 32'h0002_0000;
  localparam [31:0] TOP_BANK_BYTES = 32'h0000_8000;
  wire [31:0] stage_off    = {5'd0, ioctl_addr[26:2], 2'b00};
  wire        stage_in_top = (stage_off >= TOP_BANK_OFF) &&
                             (stage_off < (TOP_BANK_OFF + TOP_BANK_BYTES));

  generate if (PACK_BYTES > 27'h010_0000) begin : g_pack_bytes
    pc9821_rom_loader_splice_needs_pack_bytes_at_most_1_MiB pack_bytes ();
  end endgenerate
`ifdef VERILATOR
  always @(posedge clk)
    if (!reset && ((pack_base[19:0] != 20'd0) || (shadow_base[14:0] != 15'd0)))
      $fatal(1, "pc9821_rom_loader: pack_base %08x is not MiB-aligned or shadow_base %08x not 32 KiB-aligned",
             pack_base, shadow_base);
`endif

  localparam [1:0] S_IDLE   = 2'd0;
  localparam [1:0] S_PACK   = 2'd1;
  localparam [1:0] S_GAP    = 2'd2;
  localparam [1:0] S_SHADOW = 2'd3;

  reg  [1:0]  state;
  reg         tee_needed;
  reg  [31:0] tee_addr;
  wire        busy = (state != S_IDLE);

  wire sel_edge = selected && !download_d;
  wire dl_end   = download_d && !selected;
  wire bad_word = (state == S_IDLE) && incoming && !address_ok;
  wire last_word = (state == S_IDLE) && incoming && (ioctl_addr == PACK_BYTES - 27'd2);
  wire short_end = dl_end && !got_last;
  wire load_error_nx = (bad_word || short_end) ? 1'b1 : (sel_edge ? 1'b0 : load_error);
  wire rom_ready_nx  = sel_edge ? 1'b0 :
                       dl_end ? 1'b0 :
                       (saw_download && !selected && !busy && !load_error) ? 1'b1 :
                       rom_ready;

  assign ioctl_wait = selected && busy;
  assign mem_burstcount = 8'd1;
  assign mem_write = 1'b1;

  always @(posedge clk) begin
    if (reset) begin
      download_d <= 1'b0;
      mem_valid <= 1'b0;
      mem_addr <= 32'd0;
      mem_din <= 32'd0;
      mem_be <= 4'd0;
      state <= S_IDLE;
      tee_needed <= 1'b0;
      tee_addr <= 32'd0;
    end else begin
      download_d <= selected;

      rom_ready  <= rom_ready_nx;
      load_error <= load_error_nx;
      cpu_run    <= rom_ready_nx && !load_error_nx;
      if (sel_edge) saw_download_r <= 1'b1;
      got_last <= (got_last && !sel_edge) || last_word;

      case (state)
      S_IDLE: begin
        if (incoming) begin
          if (address_ok) begin
            mem_addr <= {pack_base[31:20], stage_off[19:0]};
            if (ioctl_addr[1]) begin
              mem_din <= {ioctl_dout, 16'd0};
              mem_be <= 4'b1100;
            end else begin
              mem_din <= {16'd0, ioctl_dout};
              mem_be <= 4'b0011;
            end
            tee_addr   <= {shadow_base[31:15], stage_off[14:0]};
            tee_needed <= stage_in_top;
            mem_valid  <= 1'b1;
            state      <= S_PACK;
          end
        end
      end
      S_PACK: begin
        if (mem_ready) begin
          mem_valid <= 1'b0;
          state     <= tee_needed ? S_GAP : S_IDLE;
        end
      end
      S_GAP: begin
        mem_addr  <= tee_addr;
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
