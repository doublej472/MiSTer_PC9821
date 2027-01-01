`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PRAM:
// The PC-9821's battery-backed BIOS settings store -- the two-bank software-DIP switch at 0x841E-0x8F1E with its 0x8F1F address/control latch -- against NP2kai's io/dipsw.c and qemu-pc98, with the machine's own captures deciding where they disagree (docs/probes/PORTS.TXT's read-only sweep and docs/probes/RDBACK.TXT:162, the one write-then-read round): the power-up image is the measured bank A, the latch selects bank A (the twelve data ports 0x841E-0x8F1E) or bank B (12..23, off by +12 and not +16), a write stores the guest byte verbatim, 0x841E's bits 1 and 0 included in both banks (the Xe10 stores them: docs/probes/XE10Z-XE10.TXT:208-211, bank A 7C -> 7E and 7D, bank B 8F -> 8D and 8E, where NP2kai withholds them; FAIL-FIRST against withholding bit 1) and each register's PARITY bit is stored as written too, because the firmware writes those bits (BANK3@0xFA219's parity idiom; the ITF's `or al,0x80 / out 0x8E1E`) and the ITF's repair installs its factory tables BANK4@0x480C/0x4818 through these ports, so a frozen parity bit composed its 0x7F over the machine image 0xBF into an EVEN 0xFF - the SET THE SOFTWARE DIP-SWITCH loop (the Xa7C9W capture holds the factory 0x7F at that cell; NP2kai's write mask is OVERRULED by the machine, same adjudication as the read side; the falsifier is probe2 /RDBACK at 0x8B1E/0x881E on the machine), a READ RETURNS THE STORED BYTE VERBATIM (the machine reads back the EVEN-parity 0x0C it wrote at 0x871E, `port=871E before=3E wrote=0C after=0C back=3E`, and qemu-pc98's pc98_sdip_read/pc98_sdip_write store and return it verbatim too, so the capture and qemu agree against NP2kai's odd-parity recompute on read), the authentic ITF's own read-back verifier passes, the MACHINE-RESET strobe RE-SEEDS the store to the power-up image (without a reset path a platform reset leaves whatever the previous run had written, which brings the software-DIP message back; a guest SETUP change therefore does not survive a platform reset, where the machine's own battery-backed store would keep it - the deliberate divergence todo/capture-pending/software-dip-store.md records), and the ports outside 0x841E-0x8F1E answer open bus. NP2kai's FOUR divergent behaviours on this store -- it treats 0x871E/0x8E1E as PC-9801 control ports, it recomputes an odd-parity bit on every read, it refuses a write whose byte is not already odd-parity, and it masks each register's parity bit on write -- are printed as WAIVED lines rather than asserted, because the machine's own capture reads 0x871E=0x3E and 0x8E1E=0x49 as stored bytes and returns an even-parity write verbatim, which resolves all four for this RTL. And the ITF's own REPAIR is replayed byte for byte (BANK4@0xFC7B2-0xFC8DE: the factory tables out the ports, 0x8B's bit 6 saved and ORed back) and must leave an image the ITF's own predicate accepts and that a second repair cannot move - FAIL-FIRST against a frozen parity bit, which makes the install compose EVEN 0x5C/0xFF at 0x881E/0x8B1E over the machine image and forms the message loop.

module tb_pc9821_pram;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  reg [7:0] device_io_dout = 8'hC3;
  reg       device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  wire [1:0] ems_state;

  // ==== DUT ====
  reg device_rd_hold = 1'b0;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  // Floppy mode list position 1, 1M: 0x861E = 0x76, the measured bank-A image
  // (docs/probes/PORTS.TXT) this bench reads back. The OSD default, position 0 = Auto (1M),
  // seeds 0xF7 (tb_pc9821_floppy_mode).
  reg  [1:0] floppy_mode = 2'd1;
  wire [23:0] setup_cfg;
  reg device_wr_wait = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;   // 0x063C bits 1-0 (the 0xD8000 bank select); unused here

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  integer errors = 0;
  integer waived = 0;
  integer wchecks = 0;
  reg [7:0] got;

  // ==== STIMULUS ====
  task automatic fail(input [8*100-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic waive(input [8*160-1:0] message);
    begin
      $display("WAIVED: %0s", message);
      waived = waived + 1;
    end
  endtask

  task automatic write_byte(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      @(negedge clk);
    end
  endtask

  task automatic read_raw(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      @(negedge clk);
    end
  endtask

  task automatic read_byte(input [15:0] portnum, input [7:0] expected);
    begin
      read_raw(portnum, got);
      if (got !== expected) begin
        $display("FAIL read %04x got=%02x want=%02x @ %0t", portnum, got, expected, $time);
        errors = errors + 1;
      end
    end
  endtask

  // The odd-parity rule the authentic ITF's verifier demands of every byte it
  // accepts (`test al,0ffh; jpo`, BANK4 0x46C4/0x46E6/0x4702/0x471C).
  function automatic is_odd_parity(input [7:0] v);
    is_odd_parity = ^v;
  endfunction

  function automatic [7:0] data_mask(input [3:0] idx);
    case (idx)
      // Bank A 0x851E stores its bit 4 alone; the write's other bits go to port 0x31 (the
      // Xe10: docs/probes/XE10CFG-XE10-CFGWR.TXT `RT 851E was=02 wrote=12 got=12 p31=12`, and
      // 0x851E reads 02 after the ITF's E3 merge, XE10CFG-XE10-CFG0.TXT).
      4'h1: data_mask = 8'h10;
      default: data_mask = 8'hFF;
    endcase
  endfunction

  // The machine's measured bank A (docs/probes/PORTS.TXT, read-only, no writes):
  // "SDIP 841E + n*100 (n=0..15)" -> 7C 02 76 3E 7C 7F FF BF 7F 7F 49 98, then
  // the four ports past 0x8F read 0xFF. This is the one copy of the image here.
  reg [7:0] machine_banka [0:11];
  initial begin
    machine_banka[0]=8'h7C;  machine_banka[1]=8'h02;  machine_banka[2]=8'h76;
    machine_banka[3]=8'h3E;  machine_banka[4]=8'h7C;  machine_banka[5]=8'h7F;
    machine_banka[6]=8'hFF;  machine_banka[7]=8'hBF;  machine_banka[8]=8'h7F;
    machine_banka[9]=8'h7F;  machine_banka[10]=8'h49; machine_banka[11]=8'h98;
  end

  reg [7:0] np_dipsw [0:2];
  reg [1:0] np_beep_vol;
  task automatic np_reset;
    begin
      np_dipsw[0] = machine_banka[0];
      np_dipsw[1] = machine_banka[1];
      np_dipsw[2] = machine_banka[2];
      np_beep_vol = 2'b00;
    end
  endtask

  // NP2kai writes 0x84/0x85/0x86 into dipsw[0..2]; 0x87 is a control for DSW2
  // bit 4 plus the beep volume; 0x8E is a control for DSW3 bit 7. Every write is
  // gated on the byte it is handed already having odd parity.
  task automatic np_write(input [11:0] port, input [7:0] value);
    reg [7:0] set;
    begin
      if (!is_odd_parity(value)) return;
      case (port[11:8])
        4'h4: np_dipsw[0] = (np_dipsw[0] & 8'h03) | (value & 8'hFC);
        4'h5: np_dipsw[1] = (np_dipsw[1] & 8'h10) | (value & 8'hEF);
        4'h6: np_dipsw[2] = (np_dipsw[2] & 8'h80) | (value & 8'h7F);
        4'h7: begin
                set = (value & 8'h20) >> 1;
                if ((np_dipsw[1] ^ set) & 8'h10) np_dipsw[1] = np_dipsw[1] ^ 8'h10;
                np_beep_vol = (value >> 2) & 2'b11;
              end
        4'hE: begin
                set = (value & 8'h10) << 3;
                if ((np_dipsw[2] ^ set) & 8'h80) np_dipsw[2] = np_dipsw[2] ^ 8'h80;
              end
        default: ;
      endcase
    end
  endtask

  function automatic [7:0] np_read(input [11:0] port);
    reg [7:0] ret;
    begin
      ret = 8'hFF;
      case (port[11:8])
        4'h4: begin ret = np_dipsw[0] & 8'hFC; if (!is_odd_parity(ret)) ret = ret | 8'h01; end
        4'h5: begin ret = np_dipsw[1] & 8'hEF; if (!is_odd_parity(ret)) ret = ret | 8'h10; end
        4'h6: begin ret = np_dipsw[2] & 8'h7F; if (!is_odd_parity(ret)) ret = ret | 8'h80; end
        4'h7: begin ret = ((np_dipsw[1] & 8'h10) << 1) | (np_beep_vol << 2);
                    if (!is_odd_parity(ret)) ret = ret | 8'h80; end
        4'hE: begin ret = (np_dipsw[2] & 8'h80) >> 3;
                    if (!is_odd_parity(ret)) ret = ret | 8'h80; end
        default: ;
      endcase
      np_read = ret;
    end
  endfunction

  // ==== CHECKS ====
  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    np_reset;

    // 0x8F1F is write-only: docs/probes/PORTS.TXT `8F1F FF`.
    read_byte(16'h8F1F, 8'hFF);
    write_byte(16'h8F1F, 8'h80);
    for (integer n = 0; n < 12; n = n + 1) begin
      read_byte(16'h841E + (n << 8), machine_banka[n]);
      if (n != 6 && !is_odd_parity(got))
        fail("a bank A power-up byte is not odd parity");
    end
    read_byte(16'h901E, 8'hFF);
    read_byte(16'h911E, 8'hFF);
    read_byte(16'h841F, 8'hFF);
    // Bank B's power-up image is the ITF's own factory table (BANK4 0x4818: 0x8F
    // then eleven 0x80 bytes, every one odd parity), the same twelve bytes the
    // ITF's write loop loads under 0xC0.
    write_byte(16'h8F1F, 8'hC0);
    read_byte(16'h841E, 8'h8F);
    for (integer n = 1; n < 12; n = n + 1)
      read_byte(16'h841E + (n << 8), 8'h80);
    write_byte(16'h8F1F, 8'h80);

    // ---- 2. the 0x8F1F address/control latch -------------------------------
    // Bit 7 is the write enable and bit 6 the bank select (QEMU pc98-sys.c:505;
    // the ITF opens with 0x80 and latches bank B with 0xC0, BANK4 0x4433/0x4467).
    write_byte(16'h8F1F, 8'h00);
    write_byte(16'h841E, 8'h00);
    read_byte(16'h841E, 8'h7C);
    write_byte(16'h8F1F, 8'h80);
    write_byte(16'h841E, 8'h04);
    read_byte(16'h841E, 8'h04);
    write_byte(16'h8F1F, 8'hC0);
    read_byte(16'h841E, 8'h8F);
    write_byte(16'h841E, 8'h0C);
    read_byte(16'h841E, 8'h0C);
    // The Xe10's own rows, each from the bank's power-up byte (docs/probes/XE10Z-XE10.TXT:208-211):
    // bank B `was=8F wrote=8D got=8D`, `was=8F wrote=8E got=8E`.
    write_byte(16'h841E, 8'h8D);
    read_byte(16'h841E, 8'h8D);
    write_byte(16'h841E, 8'h8E);
    read_byte(16'h841E, 8'h8E);
    write_byte(16'h841E, 8'h0C);
    write_byte(16'h8F1F, 8'h80);
    read_byte(16'h841E, 8'h04);
    write_byte(16'h841E, 8'h7E);
    read_byte(16'h841E, 8'h7E);
    write_byte(16'h841E, 8'h7D);
    read_byte(16'h841E, 8'h7D);
    write_byte(16'h841E, 8'h04);
    write_byte(16'h8F1F, 8'hC0);
    read_byte(16'h8C1E, 8'h80);
    read_byte(16'h8D1E, 8'h80);
    read_byte(16'h8E1E, 8'h80);
    read_byte(16'h8F1E, 8'h80);
    write_byte(16'h8F1F, 8'h80);

    begin
      reg [7:0] want, base;
      for (integer n = 0; n < 12; n = n + 1) begin
        base = machine_banka[n];
        want = (base & ~data_mask(n[3:0])) | (8'h55 & data_mask(n[3:0]));
        write_byte(16'h841E + (n << 8), 8'h55);
        read_byte(16'h841E + (n << 8), want);
      end
    end
    write_byte(16'h8A1E, 8'h00);
    read_byte(16'h8A1E, 8'h00);
    write_byte(16'h841E, 8'h00);
    read_byte(16'h841E, 8'h00);
    write_byte(16'h851E, 8'h00);
    read_byte(16'h851E, 8'h02);
    write_byte(16'h861E, 8'h00);
    read_byte(16'h861E, 8'h00);

    reset = 1;
    repeat (2) @(posedge clk);
    reset = 0;
    @(posedge clk);
    while (cpu_reset_req) @(posedge clk);
    @(negedge clk);
    write_byte(16'h8F1F, 8'h80);
    for (integer n = 0; n < 12; n = n + 1) begin
      if (n == 5 || n == 6) continue;
      read_raw(16'h841E + (n << 8), got);
      wchecks = wchecks + 1;
      if (!is_odd_parity(got)) begin
        $display("FAIL ITF verifier: bank A %02x1E read %02x is not odd parity", 8'h84 + n, got);
        errors = errors + 1;
      end
    end
    begin
      reg [7:0] b5, b6;
      read_raw(16'h891E, b5);
      read_raw(16'h8A1E, b6);
      if (!is_odd_parity(b5 ^ b6)) begin
        $display("FAIL ITF verifier: bank A 0x89/0x8A XOR %02x is not odd parity", b5 ^ b6);
        errors = errors + 1;
      end
    end
    write_byte(16'h8F1F, 8'hC0);
    for (integer n = 0; n < 10; n = n + 1) begin
      read_raw(16'h841E + (n << 8), got);
      if (!is_odd_parity(got)) begin
        $display("FAIL ITF verifier: bank B %02x1E read %02x is not odd parity", 8'h84 + n, got);
        errors = errors + 1;
      end
    end
    $display("PRAM ITF verifier replayed: bank A 10 bytes + the 0x89/0x8A XOR pair + bank B 10 bytes, all accepted");
    write_byte(16'h8F1F, 8'h80);

    begin
      reg [7:0] rtl_read, np;
      // 0x54, 0x7F and 0x01 all have ODD parity. 0x7F is the highest writable
      // data value and 0x01 the lowest; 0x55 is even parity and NP2kai would
      // drop it, which is one of the four divergences below.
      np_reset;
      reset = 1;
      repeat (2) @(posedge clk);
      reset = 0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      @(negedge clk);
      write_byte(16'h8F1F, 8'h80);
      for (integer n = 0; n < 3; n = n + 1) begin
        for (integer v = 0; v < 3; v = v + 1) begin
          write_byte(16'h841E + (n << 8), v == 0 ? 8'h54 : (v == 1 ? 8'h7F : 8'h01));
          np_write(16'h841E + (n << 8), v == 0 ? 8'h54 : (v == 1 ? 8'h7F : 8'h01));
          read_raw(16'h841E + (n << 8), rtl_read);
          if (n == 1) read_raw(16'h0031, rtl_read);
          np = np_dipsw[n];
          if ((rtl_read & (n == 0 ? 8'hFC : (n == 1 ? 8'hEF : 8'h7F))) !==
              (np     & (n == 0 ? 8'hFC : (n == 1 ? 8'hEF : 8'h7F)))) begin
            $display("FAIL NP2kai differential 0x%02x1E write=%02x rtl=%02x np2kai_stored=%02x (data bits)",
                     8'h84 + n, v == 0 ? 8'h54 : (v == 1 ? 8'h7F : 8'h01), rtl_read, np);
            errors = errors + 1;
          end
        end
      end
      $display("PRAM NP2kai differential: 0x84/0x85/0x86 DATA bits agree with io/dipsw.c's STORE on writes 54/7F/01 (the parity-bit write is the recorded divergence)");
      waive("NP2kai io/dipsw.c masks each register's PARITY bit on write; the firmware writes those bits and the machine stores them (the ITF's repair requires it)");

      waive("NP2kai io/dipsw.c recomputes an odd-parity bit on every read; the machine returns the stored byte verbatim (docs/probes/RDBACK.TXT:162)");
      for (integer n = 0; n < 3; n = n + 1)
        $display("PRAM NP2kai read 0x%02x1E stored=%02x np2kai=%02x", 8'h84 + n, np_dipsw[n],
                 np_read(16'h841E + (n << 8)));

      read_raw(16'h871E, rtl_read);
      np = np_read(16'h871E);
      waive("NP2kai io/dipsw.c reads 0x871E as a DSW2/beep control; the machine reads a stored byte");
      $display("PRAM 0x871E rtl=%02x np2kai=%02x machine=3E", rtl_read, np);
      read_raw(16'h8E1E, rtl_read);
      np = np_read(16'h8E1E);
      waive("NP2kai io/dipsw.c reads 0x8E1E as a DSW3 bit-7 control; the machine reads a stored byte");
      $display("PRAM 0x8E1E rtl=%02x np2kai=%02x machine=49", rtl_read, np);

      np_reset;
      reset = 1;
      repeat (2) @(posedge clk);
      reset = 0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      @(negedge clk);
      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h841E, 8'h00);          // even parity: NP2kai rejects
      np_write(16'h841E, 8'h00);
      read_raw(16'h841E, rtl_read);
      np = np_read(16'h841E);
      waive("NP2kai io/dipsw.c rejects an even-parity write; the RTL stores its data bits, as the machine does at 0x871E (RDBACK.TXT:162)");
      $display("PRAM even-parity write 0x84,rtl=%02x np2kai=%02x (machine: RDBACK 0x871E stored an even 0x0C)", rtl_read, np);
    end

    // The store's own rewrite, from the dump: the ITF's 20-byte write-back pass is a SAME-VALUE
    // read-modify-write for 19 of the 24 bytes, and the ONE exception is bank A index 1, which the
    // ITF DERIVES (`BANK4@0xFC6CC-0xFC6DA`):
    begin
      integer n;
      reg [7:0] p31, presented, merged, next_read;
      integer visited_bad;

      reset = 1;
      repeat (2) @(posedge clk);
      reset = 0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      @(negedge clk);
      write_byte(16'h8F1F, 8'h80);
      write_byte(16'h861E, 8'h15);
      read_byte(16'h861E, 8'h15);
      read_raw(16'h0031, p31);
      read_raw(16'h851E, presented);
      merged = (p31 & 8'hEF) | (presented & 8'h10);
      write_byte(16'h851E, merged);
      @(negedge clk);
      read_raw(16'h851E, next_read);
      if (!is_odd_parity(next_read))
        fail("bank A index 1 does not present an odd-parity byte to the next boot's verifier");
      visited_bad = 0;
      write_byte(16'h8F1F, 8'h80);
      for (n = 0; n < 12; n = n + 1) begin
        if ((n < 5) || (n > 6)) begin
          read_raw(16'h841E + (n << 8), got);
          if (!is_odd_parity(got)) visited_bad = visited_bad + 1;
        end
      end
      write_byte(16'h8F1F, 8'hC0);
      for (n = 0; n < 10; n = n + 1) begin
        read_raw(16'h841E + (n << 8), got);
        if (!is_odd_parity(got)) visited_bad = visited_bad + 1;
      end
      write_byte(16'h8F1F, 8'h80);
      read_raw(16'h851E, got);
      $display("  two boot: p31=%02x presented=%02x store[1]=%02x next_read=%02x; 20-byte pass: %0d byte(s) fail odd parity",
               p31, presented, got, next_read, visited_bad);
      if (visited_bad != 0)
        fail("a byte the ITF's own pass visits is not odd parity out of this boot");
      read_raw(16'h861E, got);
      if (got === machine_banka[2])
        fail("the machine-reset seed check is vacuous: the guest write never moved the store");

      reset = 1;
      repeat (2) @(posedge clk);
      @(negedge clk);
      reset = 0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      @(negedge clk);
      write_byte(16'h8F1F, 8'h80);
      for (n = 0; n < 12; n = n + 1) begin
        read_raw(16'h841E + (n << 8), got);
        if (got !== machine_banka[n])
          fail("the machine-reset strobe left a bank A byte off the power-up image");
      end
      read_byte(16'h861E, machine_banka[2]);
      read_byte(16'h851E, machine_banka[1]);
      read_byte(16'h881E, machine_banka[4]);
      read_raw(16'h851E, next_read);
      $display("  two boot after the reset: store[1]=%02x next_read=%02x (the image byte)",
               next_read, next_read);
      if (next_read !== machine_banka[1])
        fail("the reset did not restore the byte the previous boot's ITF had derived");
    end

    begin
      integer n, bad;
      reg [7:0] fact_a [0:11];
      reg [7:0] fact_b [0:11];
      reg [7:0] bit6, rd, p31, presented, merged;
      // BANK4@0x480C (bank A) and BANK4@0x4818 (bank B), verbatim from the dump.
      fact_a[0]=8'h7C;  fact_a[1]=8'h73;  fact_a[2]=8'h76;  fact_a[3]=8'h3E;
      fact_a[4]=8'hDC;  fact_a[5]=8'h7F;  fact_a[6]=8'hFF;  fact_a[7]=8'h7F;
      fact_a[8]=8'h7F;  fact_a[9]=8'h7F;  fact_a[10]=8'h49; fact_a[11]=8'h98;
      fact_b[0]=8'h8F;
      for (n = 1; n < 12; n = n + 1) fact_b[n] = 8'h80;

      // The machine image first (the reset seed), so the repair starts from the state the
      // measured Xe10 reports: bank A idx 7 = 0xBF (docs/probes/PORTS.TXT:258), whose bit 7
      // differs from the factory byte's - the case the write composition must survive.
      reset = 1;
      repeat (2) @(posedge clk);
      @(negedge clk);
      reset = 0;
      @(posedge clk);
      while (cpu_reset_req) @(posedge clk);
      @(negedge clk);
      write_byte(16'h8F1F, 8'h80);
      read_raw(16'h8B1E, rd);
      if (rd !== 8'hBF)
        fail("the repair-replay premise is vacuous: idx 7 is not the machine image 0xBF");

      read_raw(16'h8B1E, rd);
      bit6 = rd & 8'h40;
      for (n = 0; n < 12; n = n + 1)
        write_byte(16'h841E + (n << 8), fact_a[n]);
      write_byte(16'h8F1F, 8'hC0);
      for (n = 0; n < 12; n = n + 1)
        write_byte(16'h841E + (n << 8), fact_b[n]);
      write_byte(16'h8F1F, 8'h80);
      read_raw(16'h8B1E, rd);
      write_byte(16'h8B1E, rd | bit6);

      bad = 0;
      for (n = 0; n < 12; n = n + 1) begin
        if ((n != 1) && (n != 5) && (n != 6)) begin
          read_raw(16'h841E + (n << 8), rd);
          if (!is_odd_parity(rd)) begin
            $display("FAIL repair replay: bank A 0x%02x1E = %02x is not odd parity after the factory install",
                     8'h84 + n, rd);
            bad = bad + 1;
          end
        end
      end
      read_raw(16'h891E, rd);
      presented = rd;
      read_raw(16'h8A1E, rd);
      if (!is_odd_parity(presented ^ rd)) begin
        $display("FAIL repair replay: the 0x89/0x8A XOR %02x is not odd parity", presented ^ rd);
        bad = bad + 1;
      end
      write_byte(16'h8F1F, 8'hC0);
      for (n = 0; n < 10; n = n + 1) begin
        read_raw(16'h841E + (n << 8), rd);
        if (!is_odd_parity(rd)) begin
          $display("FAIL repair replay: bank B 0x%02x1E = %02x is not odd parity after the factory install",
                   8'h84 + n, rd);
          bad = bad + 1;
        end
      end
      write_byte(16'h8F1F, 8'h80);
      read_raw(16'h0031, p31);
      read_raw(16'h851E, presented);
      merged = (p31 & 8'hEF) | (presented & 8'h10);
      if (!is_odd_parity(merged)) begin
        $display("FAIL repair replay: the 0x851E merge %02x is not odd parity", merged);
        bad = bad + 1;
      end
      // The factory byte itself, read where the repair installed it: BANK4@0x480C[7] = 0x7F.
      read_raw(16'h8B1E, rd);
      if (rd !== fact_a[7]) begin
        $display("FAIL repair replay: bank A 0x8B1E = %02x after the factory install, want %02x (BANK4@0x480C[7])",
                 rd, fact_a[7]);
        bad = bad + 1;
      end
      $display("  repair replay: %0d byte(s) fail the ITF's own predicate after the factory install (0x8B1E=%02x)",
               bad, rd);
      if (bad != 0)
        fail("the ITF's repair cannot restore an acceptable DIP image - the message loop would form");

      read_raw(16'h8B1E, rd);
      bit6 = rd & 8'h40;
      for (n = 0; n < 12; n = n + 1)
        write_byte(16'h841E + (n << 8), fact_a[n]);
      write_byte(16'h8F1F, 8'hC0);
      for (n = 0; n < 12; n = n + 1)
        write_byte(16'h841E + (n << 8), fact_b[n]);
      write_byte(16'h8F1F, 8'h80);
      read_raw(16'h8B1E, rd);
      write_byte(16'h8B1E, rd | bit6);
      read_raw(16'h8B1E, rd);
      if (rd !== fact_a[7]) begin
        $display("FAIL repair replay: a second repair moved 0x8B1E to %02x (the install is not a fixed point)", rd);
        bad = bad + 1;
      end
      if (bad != 0) fail("the ITF's repair is not a fixed point of the store");
      $display("  repair replay: second install is a fixed point (0x8B1E=%02x)", rd);
    end

    // ==== VERDICT ====
    if (errors != 0) begin
      $display("TB_PC9821_PRAM: FAIL (%0d errors, %0d waived)", errors, waived);
      $fatal(1, "pram bench failed");
    end else begin
      $display("TB_PC9821_PRAM: PASS");
      $display("  %0d ITF-verifier bytes, %0d waivers", wchecks, waived);
      $finish;
    end
  end

  initial begin
    repeat (200_000) @(posedge clk);
    $fatal(1, "TB_PC9821_PRAM: watchdog timeout");
  end
endmodule
