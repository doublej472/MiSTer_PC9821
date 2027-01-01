`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9801-86's 86-PCM block against NP2kai, FIFO level rather than waveform: the Xe10's reset values 0xA468 = 0x08 and 0xA46A read B0 (docs/probes/XUNI-XE10-BOOTC.TXT; the read is (v | 80) & F7, docs/probes/XAUTO2-XE10-PCMK.TXT DACRB), 0xA466's empty bit at NP2kai's threshold (virbuf <= stepmask, so the empty boundary moves with the 0xA46A format field) except in 16-bit stereo, where the Xe10 counts a sample word (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF) and its full bit at exactly 0x8000 as on the Xe10, the logical count counting on past 0x8000 with 0xA466 bit 5 set in place of full (docs/probes/XAUTO2-XE10-PCMOVF.TXT DEEP holds 32768 + d, LAT n=32769/32770 reads 20), the 0xA468 read substituting the interrupt flag for bit 4, the buffer-low interrupt rising when the draining count passes threshold-1, a bit-4-clear write clearing it with the buffer still below the threshold (IRQX L c0=A0), and writes with playback stopped never raising it (THR raw=20; docs/probes/XAUTO2-XE10-PCMK.TXT ACK 20 10). The four spare ports NP2kai leaves as a dummy read (0xA462, 0xA464, 0xA46C, 0xA46E) are ASSERTED to answer the Xe10's bytes FF, FF, EE, FF (docs/probes/XE10T-XE10-AUDIT.TXT), not pcm86_inpdummy's 0x00. And the 0xA46C write FIFO back-pressures its writer when full -- twelve pushes at the strobe cadence with the SDRAM port withheld are all held and land byte-exact, never dropped -- which is what io_wr_wait and the bus's S_BYTE hold now guarantee. The remaining measured divergences are named and printed rather than asserted: a 0xA468 bit-7 rising edge does not restart the sample clock where pcm86_oa468 resets lastclock.

// Reference: NP2kai cbus/pcm86io.c (pcm86_oa468, pcm86_oa46a, pcm86_oa46c, pcm86_ia466, pcm86_ia468, pcm86_inpdummy) and sound/pcm86c.c (pcm86_reset, pcm86_setpcmrate, pcm86rate8, pcm86_cb).

// ==== DUT ====
module tb_pc9821_pcm86_fifo;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg         reset = 1;
  reg  [15:0] io_addr = 16'hFFFF;
  reg         io_wr = 0, io_rd = 0;
  reg  [7:0]  io_din = 8'h00;
  wire [7:0]  io_dout;
  wire        io_wr_wait, irq;
  wire signed [15:0] snd_l, snd_r;
  wire [15:0] dbg_count;

  localparam [15:0] P_SPARE0 = 16'h0A462;
  localparam [15:0] P_SPARE1 = 16'h0A464;
  localparam [15:0] P_VOLUME = 16'h0A466;
  localparam [15:0] P_FIFO   = 16'h0A468;
  localparam [15:0] P_DAC    = 16'h0A46A;
  localparam [15:0] P_DATA   = 16'h0A46C;
  localparam [15:0] P_SPARE2 = 16'h0A46E;

  wire        mem_valid, mem_ready, mem_write, mem_resp_valid;
  wire [14:0] mem_addr;
  wire  [7:0] mem_wdata, mem_rdata;
  reg         sdram_stall = 1'b0;
  pcm86_byte_mem u_sdram (
    .clk(clk), .reset(reset), .stall(sdram_stall),
    .valid(mem_valid), .ready(mem_ready), .write(mem_write),
    .addr(mem_addr), .wdata(mem_wdata), .rdata(mem_rdata),
    .resp_valid(mem_resp_valid)
  );

  pc9821_pcm86 #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset), .soft_reset(1'b0),
    .reg_sel(io_addr[3:1]), .io_wr(io_wr), .io_din(io_din),
    .io_dout(io_dout), .io_wr_wait(io_wr_wait),
    .snd_l(snd_l), .snd_r(snd_r), .irq(irq), .dbg_count(dbg_count),
    .mem_valid(mem_valid), .mem_ready(mem_ready), .mem_write(mem_write),
    .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata),
    .mem_resp_valid(mem_resp_valid)
  );

  integer errors = 0;
  integer divergences = 0;
  integer cyc = 0;
  always @(posedge clk) cyc = cyc + 1;

  localparam integer PERIOD0 = 1134;

  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic diverge(input [8*80-1:0] what, input [15:0] got, input [15:0] np2);
    begin
      $display("DIVERGENCE %0s: RTL=%04x NP2kai=%04x", what, got, np2);
      divergences = divergences + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic write_port(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk); io_addr = addr; io_din = data;
      #1 while ((addr == P_DATA) && io_wr_wait) @(negedge clk);
      io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
      @(negedge clk);
    end
  endtask

  task automatic read_port(input [15:0] addr, output [7:0] data);
    begin
      // a settled read: 0xA466 bits 7:5 lag a 0xA46C write on the Xe10 (docs/probes/XAUTO2-XE10-PCMOVF.TXT LAT `st=00 80`)
      if (addr == 16'h0A466) repeat (100) @(negedge clk);   // 2 us
      @(negedge clk); io_addr = addr; io_rd = 1'b1;
      #1 data = io_dout;
      @(negedge clk); io_rd = 1'b0;
      @(negedge clk);
    end
  endtask

  task automatic read_466(output [7:0] data);
    begin
      read_port(P_VOLUME, data);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] v, rb;
  integer   k, n, t0, delay;

  initial begin
    repeat (8) @(posedge clk);
    reset = 0;
    repeat (8) @(posedge clk);

    // ---- 1. the reset register values: the Xe10's 08 and B0 cold, before the BIOS
    // (docs/probes/XUNI-XE10-BOOTC.TXT a468=08 a46a=B0), where NP2kai's pcm86_reset stores 00 and 0x32.
    read_port(P_FIFO, rb);
    if (rb !== 8'h08) fail("0xA468 is not 0x08 out of reset (XUNI BOOTC)");
    read_port(P_DAC, rb);
    if (rb !== 8'hB0) fail("0xA46A is not B0 out of reset (XUNI BOOTC)");
    read_466(v);
    if (v[7] !== 1'b0) fail("0xA466 reports full out of reset");
    if (v[6] !== 1'b1) fail("0xA466 does not report empty out of reset");

    // NP2kai pcm86_ia466: `else if (virbuf <= stepmask) ret |= 0x40`, stepbit = pcm86bits[(val >> 4) & 7] = {1,1,1,2,0,0,0,1}.
    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h60);
    write_port(P_DATA, 8'h11);
    read_466(v);
    if (v[6] !== 1'b0) fail("one byte buffered reads empty in 1-byte-frame mode (NP2kai virbuf <= 0)");
    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h20);
    write_port(P_DATA, 8'h11);
    read_466(v);
    if (v[6] !== 1'b1) fail("one byte buffered does not read empty in 2-byte-frame mode (NP2kai virbuf <= 1)");
    write_port(P_DATA, 8'h22);
    read_466(v);
    if (v[6] !== 1'b0) fail("two bytes buffered reads empty in 2-byte-frame mode");
    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h30);
    // 16-bit stereo: the Xe10 clears empty at the 2nd byte, a sample word, where NP2kai waits for the frame
    // (virbuf <= 3) (docs/probes/LNX-XE10-SND-PCMST-decode.txt FILLF a46a=30 first_not_empty_n=2,2,2).
    write_port(P_DATA, 8'h44);
    read_466(v);
    if (v[6] !== 1'b1) fail("one byte buffered does not read empty in 16-bit stereo (FILLF a46a=30)");
    for (k = 0; k < 2; k = k + 1) write_port(P_DATA, 8'h44);
    read_466(v);
    if (v[6] !== 1'b0) fail("three bytes buffered read empty in 16-bit stereo (FILLF a46a=30: not empty from 2)");
    write_port(P_DATA, 8'h55);
    read_466(v);
    if (v[6] !== 1'b0) fail("four bytes buffered reads empty in 4-byte-frame mode");
    if (v[7] !== 1'b0) fail("the full bit set with four bytes buffered");

    write_port(P_FIFO, 8'h08);
    if (dbg_count !== 16'd0) fail("the 0xA468 bit-3 buffer reset did not zero the count");
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h60);
    for (k = 0; k < 5; k = k + 1) write_port(P_DATA, 8'hA0 + k[7:0]);
    if (dbg_count !== 16'd5) begin
      $display("FAIL: five 0xA46C writes left the count at %0d", dbg_count);
      errors = errors + 1;
    end

    // NP2kai pcm86_oa46a: threshold fifosize = (val + 1) << 7 (0xFF is 0x7ffc); pcm86_ia468 masks ~0x10. The flag
    // sets as the drain passes threshold-1 (docs/probes/XAUTO2-XE10-PCMOVF.TXT IRQX S n=8192 irq=4, n=8193 irq=11).
    write_port(P_FIFO, 8'h28);
    write_port(P_DAC, 8'h01);
    write_port(P_FIFO, 8'h08);
    write_port(P_DAC, 8'h60);
    for (k = 0; k < 16'h0140; k = k + 1) write_port(P_DATA, k[7:0]);
    write_port(P_FIFO, 8'h20);
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("the interrupt rose above the programmed threshold");
    write_port(P_FIFO, 8'hA0);
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("the interrupt rose above the programmed threshold after the arm");
    n = 0;
    while ((dbg_count > 16'h0100) && (n < 400000)) begin @(posedge clk); n = n + 1; end
    if (dbg_count > 16'h0100) fail("the buffer never drained to the programmed threshold");
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("the interrupt rose at the 0x100 threshold count itself, not at threshold-1");
    while ((dbg_count > 16'h00FF) && (n < 400000)) begin @(posedge clk); n = n + 1; end
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b1) fail("the interrupt did not rise when the count crossed the 0x100 threshold");
    if (irq !== 1'b1) fail("the interrupt line is low with the interrupt pending");
    write_port(P_FIFO, 8'hB0);
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b1) fail("a 0xA468 write with bit 4 SET cleared the interrupt");
    // XAUTO2-XE10-PCMOVF.TXT IRQX L: c0=A0 c100=A0 c1ms=A0, the clear holds below the threshold.
    write_port(P_FIFO, 8'h20);
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b0) fail("0xA468 bit 4 re-asserted on a clear while the buffer is below threshold");
    if (irq !== 1'b0) fail("the interrupt line stayed high on a clear while the buffer is below threshold");

    // XAUTO2-XE10-PCMOVF.TXT THR raw=20 at every n; XAUTO2-XE10-PCMK.TXT ACK v=201020102010: stopped writes never set it.
    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h20);
    for (k = 0; k < 2; k = k + 1) write_port(P_DATA, 8'h77);
    read_port(P_FIFO, rb);
    if (rb[4] !== 1'b0)
      fail("the interrupt rose from writes with playback stopped and the count below the threshold");

    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h60);
    // XAUTO2-XE10-PCMOVF.TXT THR n=32767 a466=00, n=32768 a466=81, n=32769 a466=20.
    for (k = 0; k < 16'h7FFF; k = k + 1) write_port(P_DATA, 8'h5A);
    read_466(v);
    if ((v & 8'hE0) !== 8'h00) fail("0xA466 reports full (or empty) one byte short of 0x8000");
    write_port(P_DATA, 8'h5A);
    if (dbg_count !== 16'h8000) begin
      $display("FAIL: after 0x8000 writes the count is %04x", dbg_count);
      errors = errors + 1;
    end
    read_466(v);
    if ((v & 8'hE0) !== 8'h80) fail("0xA466 does not report full with the buffer at 0x8000");
    for (k = 0; k < 8; k = k + 1) write_port(P_DATA, 8'hA5);
    if (dbg_count !== 16'h8008) fail("eight writes past full did not count on to 0x8008");
    read_466(v);
    if ((v & 8'hE0) !== 8'h20) fail("0xA466 past full is not bit 5 alone");

    // NP2kai pcm86_oa468 restarts the sample clock on the bit-7 0->1 edge (`lastclock = cur << 6`): the first sample lands one full period later.
    write_port(P_FIFO, 8'h08);
    write_port(P_FIFO, 8'h00);
    write_port(P_DAC, 8'h60);
    for (k = 0; k < 4; k = k + 1) write_port(P_DATA, 8'h30 + k[7:0]);
    @(negedge clk); io_addr = P_VOLUME; io_rd = 1'b1;
    while (io_dout[0] !== 1'b0) @(posedge clk);
    while (io_dout[0] !== 1'b1) @(posedge clk);
    io_rd = 1'b0;
    @(negedge clk); io_addr = P_FIFO; io_din = 8'h80; io_wr = 1'b1;
    t0 = cyc;
    @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
    n = 0;
    while ((dbg_count === 16'd4) && (n < PERIOD0 * 3)) begin @(posedge clk); n = n + 1; end
    delay = cyc - t0;
    if (dbg_count !== 16'd3) fail("playback never consumed the first sample after the enable");
    else begin
      $display("NOTE 0xA468 enable-to-first-sample delay: %0d clk of a %0d-clk period", delay, PERIOD0);
      if (delay <= PERIOD0 / 8) fail("the first sample was consumed within an eighth of a period of the enable");
      if (delay < (PERIOD0 * 3) / 4)
        diverge("0xA468 bit-7 rising edge does not restart the sample clock (delay in clk)", delay, PERIOD0);
    end

    // docs/probes/XE10T-XE10-AUDIT.TXT: BA462, BA464, BA46E read FF, BA46C reads EE; NP2kai pcm86_inpdummy answers 0x00 (cbus/pcm86io.c:342-346), the machine outranks it.
    read_port(P_SPARE0, rb);
    if (rb !== 8'hFF) fail("0xA462 is not the Xe10's 0xFF");
    read_port(P_SPARE1, rb);
    if (rb !== 8'hFF) fail("0xA464 is not the Xe10's 0xFF");
    read_port(P_DATA, rb);
    if (rb !== 8'hEE) fail("0xA46C is not the Xe10's 0xEE");
    read_port(P_SPARE2, rb);
    if (rb !== 8'hFF) fail("0xA46E is not the Xe10's 0xFF");

    begin : s6
      integer j, n_pre;
      write_port(P_FIFO, 8'h00);
      repeat (64) @(negedge clk);
      sdram_stall = 1'b1;
      write_port(P_FIFO, 8'h08);
      write_port(P_FIFO, 8'h00);
      write_port(P_DAC, 8'h60);
      n_pre = 0;
      @(negedge clk); io_addr = P_DATA;
      #1;
      while (!io_wr_wait && n_pre < 9) begin
        write_port(P_DATA, 8'hC0 + n_pre[7:0]);
        n_pre = n_pre + 1;
        @(negedge clk); io_addr = P_DATA;
        #1;
      end
      if (!io_wr_wait)
        fail("S6: 9 bytes into a withheld write FIFO and io_wr_wait never rose (a byte would be dropped)");
      $display("  S6: io_wr_wait rose after %0d bytes", n_pre);
      // Control registers (0xA468, 0xA46A) must remain writable without stalling while data-port io_wr_wait is high.
      write_port(P_DAC, 8'h62);
      read_port(P_DAC, rb);
      if (rb !== 8'hE2) fail("S6: 0xA46A write was suppressed while data-port io_wr_wait was high");
      write_port(P_DAC, 8'h60);
      write_port(P_FIFO, 8'h02);
      read_port(P_FIFO, rb);
      if (rb !== 8'h02) fail("S6: 0xA468 write was suppressed while data-port io_wr_wait was high");
      write_port(P_FIFO, 8'h00);
      if (!io_wr_wait) fail("S6: data-port io_wr_wait cleared unexpectedly while SDRAM remained stalled");
      @(negedge clk); io_addr = 16'hFFFF;
      fork
        begin
          for (j = n_pre; j < 12; j = j + 1) write_port(P_DATA, 8'hC0 + j[7:0]);
        end
        begin
          repeat (60) @(negedge clk);
          sdram_stall = 1'b0;
        end
      join
      repeat (400) @(negedge clk);
      if (dbg_count !== 16'd12) begin
        $display("FAIL: S6: 12 held 0xA46C writes left the count at %0d", dbg_count);
        errors = errors + 1;
      end
      for (j = 0; j < 12; j = j + 1)
        if (u_sdram.mem[j] !== (8'hC0 + j[7:0]))
          fail($sformatf("S6: SDRAM byte %0d reads %02h, want %02h (a held write was lost or reordered)",
                        j, u_sdram.mem[j], 8'hC0 + j[7:0]));
    end

    // ==== VERDICT ====
    $display("NOTE TB_PC9821_PCM86_FIFO: %0d NP2kai divergence(s) named above", divergences);
    if (errors == 0) begin
      $display("TB_PC9821_PCM86_FIFO: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PCM86_FIFO: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PCM86_FIFO: TIMEOUT");
  end
endmodule

module pcm86_byte_mem (
  input  wire        clk, reset,
  input  wire        stall,
  input  wire        valid,
  output reg         ready,
  input  wire        write,
  input  wire [14:0] addr,
  input  wire  [7:0] wdata,
  output reg   [7:0] rdata,
  output reg         resp_valid
);
  reg [7:0]  mem [0:32767];
  reg [1:0]  st;
  reg [14:0] lat_addr;
  reg  [7:0] lat_wdata;
  reg        lat_wr;
  integer    i;
  always @(posedge clk) begin
    ready      <= 1'b0;
    resp_valid <= 1'b0;
    if (reset) begin
      st <= 2'd0;
      for (i = 0; i < 32768; i = i + 1) mem[i] <= 8'h00;
    end else case (st)
      2'd0: if (valid && !stall) begin
              ready     <= 1'b1;
              lat_addr  <= addr;
              lat_wdata <= wdata;
              lat_wr    <= write;
              st        <= 2'd1;
            end
      2'd1: begin
              if (lat_wr) begin
                mem[lat_addr] <= lat_wdata;
                st            <= 2'd0;
              end else begin
                rdata <= mem[lat_addr];
                st    <= 2'd2;
              end
            end
      default: begin
              if (!stall) begin
                resp_valid <= 1'b1;
                st         <= 2'd0;
              end
            end
    endcase
  end
endmodule
