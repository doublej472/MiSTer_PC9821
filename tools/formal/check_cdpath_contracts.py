#!/usr/bin/env python3
"""check_cdpath_contracts.py -- prove the interface-range contracts of the CD and disk path.

Every proof reads the real source text (spans pasted into yosys harnesses, or constants and widths
parsed out of it), so a change on the producer side or the consumer side is caught:

 1. cdda ring (src/soc/cdda.v): INDUCTION over the ring's control registers, with the 44.1 kHz toggle
    and every input free: filled_cnt + wr_req <= RING_CAP, played_cnt <= 587, a pending read implies a
    non-empty ring, and (write_addr - read_addr) mod RING_WORDS == filled_cnt - rd_req (mod RING_WORDS).
 2. cdda fetch budget: the last write of a fetch the drive started at CDDA_REQ / CDDA_REQ4 still fits
    (REQ_MAX + sectors * 588 + slack <= RING_CAP), the sector counts and word counts pc9821_atapi fetches
    match the ring's sector size.
 3. pc9821_atapi: the widths of the sector arithmetic (e_pos * 2352 + offset < 2^32, sd_lba < 2^23,
    sd_blk_cnt <= 19 for four audio sectors, the MSF converter's cv_m/cv_s/cv_x) hold for iso_cap and
    the 20-bit positions; the MSF sequencer's accumulator < 2^20 for every BCD CDB, and its binary form
    wraps from minute 229 (234 with S:F = 0:0), the declared exception tb_pc9821_atapi_msf covers.
 4. pc9821_block_io: for every BURST_SECTORS 1..8 and every request below the capacity, the burst is
    1..BURST_SECTORS blocks, so fetch_total (5 bits) and sd_blk_cnt (6 bits) hold it.
 5. pc9821_hdd_image: the HDI geometry product fits 32 bits for the 8-bit sectors, 8-bit heads and 16-bit
    cylinders it reads, the header offset fits hdr_off (12 bits), and a request below the clamped capacity plus
    the header offset never carries out of 32 bits.
 6. pc9821_ata: a CHS address (16-bit cylinder, 4-bit head, 8-bit sector, stride <= 16 * 255) fits the 28 bits
    it is cut to, and a request that passes range_ok never carries out of 28 bits.
 7. pc9821_block_share: CAP_SAT (the floppy capacity ceiling) fits the 16-bit lba of its channel b.
 8. pc9821_hps_slot_demux: with the one-hot acks hps_io gives, the two groups never see the same write.

--selftest plants a violation in the RTL text for each proof; each must make the proof it targets FAIL.

  python3 tools/formal/check_cdpath_contracts.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
F = {
    "cdda": "src/soc/cdda.v",
    "atapi": "src/pc9821/storage/pc9821_atapi.sv",
    "ata": "src/pc9821/storage/pc9821_ata.sv",
    "bio": "src/pc9821/storage/pc9821_block_io.sv",
    "hdd": "src/pc9821/storage/pc9821_hdd_image.sv",
    "demux": "src/pc9821/storage/pc9821_hps_slot_demux.sv",
    "share": "src/pc9821/storage/pc9821_block_share.sv",
}


def load():
    return {k: open(os.path.join(REPO, v)).read() for k, v in F.items()}


def span(text, start, end, nth=0):
    lines = text.splitlines()
    hits = [i for i, ln in enumerate(lines) if start in ln]
    if len(hits) <= nth:
        sys.exit("check_cdpath_contracts: %r not found in its source (moved?)" % start)
    a = hits[nth]
    b = next((i for i in range(a, len(lines)) if end in lines[i]), None)
    if b is None:
        sys.exit("check_cdpath_contracts: %r not found after %r" % (end, start))
    return "\n".join(lines[a:b + 1])


def line_with(text, needle):
    for ln in text.splitlines():
        if needle in ln:
            return ln.strip()
    sys.exit("check_cdpath_contracts: %r not found in its source (moved?)" % needle)


def yosys(text, prove, top="h"):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "h.sv"), "w").write(text)
        try:
            r = subprocess.run(
                ["yosys", "-p", "read_verilog -sv h.sv; hierarchy -top %s; proc; flatten; opt; %s" % (top, prove)],
                cwd=tmp, capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired:
            return False, "yosys timed out after 120s"
    if "SUCCESS!" in r.stdout and r.returncode == 0:
        return True, ""
    return False, (r.stdout[-1200:] + r.stderr[-600:])


# --------------------------------------------------------------------------------------------------
# 1. the cdda ring
def ring_harness(src):
    c = src["cdda"]
    lines = c.splitlines()
    i = next(k for k, l in enumerate(lines) if l.strip() == "always @(posedge CLK) begin" and "reg old_clk" in lines[k + 1])
    ind = lines[i][:len(lines[i]) - len(lines[i].lstrip())]
    j = next(k for k in range(i, len(lines)) if lines[k] == ind + "end")
    main = "\n".join(l for l in lines[i:j + 1]
                     if l.strip() not in ("reg old_clk = 0;", "reg clk_d1 = 0, clk_d2 = 0;", "reg old_wr = 0, rd_req = 0;"))
    if main.count("\n") > j - i - 3:
        sys.exit("check_cdpath_contracts: cdda's block-local registers moved; re-point the ring harness")
    pre = span(c, "localparam SECTOR_SIZE", "localparam BUFFER_WIDTH")
    regs = span(c, "reg        wr_req = 0;", "initial filled_cnt = 0;")
    consts = span(c, "localparam [BUFFER_WIDTH-1:0] LAST_ADDR", "wire [BUFFER_WIDTH-1:0] read_addr_inc")
    return f"""
module h(input CLK, input CDDA_FLUSH, input CDDA_WR, input [31:0] CDDA_DATA, input clk_44100,
         input [31:0] head_q, output ok);
parameter RING_WORDS = 6144;
{pre}
reg CDDA_REQ = 0, CDDA_REQ4 = 0, CDDA_PLAYED = 0;
reg [15:0] audio_l = 0, audio_r = 0;
reg head_byp = 0;
reg [31:0] head_byp_data = 0;
reg old_clk = 0, clk_d1 = 0, clk_d2 = 0, old_wr = 0, rd_req = 0;
{regs}
{consts}
{main}
localparam W = BUFFER_WIDTH + 2;
wire [W-1:0] fc = {{1'b0, filled_cnt}};
wire [W-1:0] e  = fc - {{{{(W-1){{1'b0}}}}, rd_req}};
wire [W-1:0] d0 = {{2'b00, write_addr}} - {{2'b00, read_addr}};
wire [W-1:0] dm = d0[W-1] ? d0 + BUFFER_SIZE : d0;
wire [W-1:0] em = (e == BUFFER_SIZE) ? {{W{{1'b0}}}} : e;
// rd_req is set only on a tick, which also sets old_clk <= clk_d2 = 0 (clk_d2 == clk_d1 there), so no tick follows it
assign ok = (fc + wr_req <= BUFFER_SIZE) && (played_cnt <= 587) && (!rd_req || filled_cnt != 0) && (dm == em)
         && (write_addr <= LAST_ADDR) && (read_addr <= LAST_ADDR) && (!rd_req || !old_clk);
endmodule
"""


def ring_proof(src):
    return yosys(ring_harness(src), "sat -tempinduct -prove ok 1 -set-init-zero -seq 1 -maxsteps 6 -verify")


# --------------------------------------------------------------------------------------------------
# 2. the fetch budget and 3. widths: parsed numbers
def num(text, name):
    m = re.search(r"\b" + name + r"\s*=\s*(?:\d+'d)?(\d+)", text)
    if not m:
        sys.exit("check_cdpath_contracts: %s not found" % name)
    return int(m.group(1))


def budget(src):
    c, a = src["cdda"], src["atapi"]
    ring = 6144
    m = re.search(r"RING_WORDS\s*=\s*(\d+)", c)
    ring = int(m.group(1)) if m else ring
    sector = 2352 * 8 // 32
    if "localparam SECTOR_SIZE  = 2352*8/32;" not in c:
        sys.exit("check_cdpath_contracts: cdda SECTOR_SIZE moved")
    req1 = line_with(c, "localparam [BUFFER_WIDTH:0]   REQ1_MAX")
    req4 = line_with(c, "localparam [BUFFER_WIDTH:0]   REQ4_MAX")
    m1 = re.search(r"BUFFER_SIZE - SECTOR_SIZE - (\d+);", req1)
    m4 = re.search(r"BUFFER_SIZE - (\d+) \* SECTOR_SIZE - (\d+);", req4)
    if not (m1 and m4):
        sys.exit("check_cdpath_contracts: cdda REQ1_MAX/REQ4_MAX moved")
    slack1, n4, slack4 = int(m1.group(1)), int(m4.group(1)), int(m4.group(2))
    # the words a fetch writes: pc9821_atapi's e_n8 (groups of 8 16-bit words) * 8 / 2 per stereo sample
    en = line_with(a, "wire [9:0]  e_n8")
    mw = re.search(r"10'd(\d+) : \(e_nsec == 3'd4\) \? 10'd(\d+) : 10'd(\d+);", en)
    if not mw:
        sys.exit("check_cdpath_contracts: pc9821_atapi e_n8 moved")
    n4w, n1w = int(mw.group(2)) * 8, int(mw.group(3)) * 8
    fetch4 = line_with(a, "e_nsec <= fetch4 ?")
    if "3'd4 : 3'd1" not in fetch4:
        sys.exit("check_cdpath_contracts: pc9821_atapi e_nsec choice moved")
    return ring, sector, slack1, n4, slack4, n1w // 2, n4w // 2


def budget_ok(src):
    ring, sector, slack1, n4, slack4, one, four = budget(src)
    bad = []
    if one != sector:
        bad.append("one sector fetch writes %d samples, the ring's sector is %d" % (one, sector))
    if four != n4 * sector or n4 != 4:
        bad.append("a four-sector fetch writes %d samples, the ring's REQ4 allows for %d sectors of %d" % (four, n4, sector))
    if (ring - sector - slack1) + one > ring:
        bad.append("REQ1: a one-sector fetch can overfill the ring")
    if (ring - n4 * sector - slack4) + four > ring:
        bad.append("REQ4: a four-sector fetch can overfill the ring")
    if slack1 < 2 or slack4 < 2:
        bad.append("the request-to-count slack is under the CDDA_WR -> wr_req -> filled_cnt pipeline (2 writes)")
    return bad


# --------------------------------------------------------------------------------------------------
# 3. atapi widths
def reg_width(text, name):
    m = re.search(r"\breg\s+\[(\d+):0\]\s+(?:[A-Za-z_0-9, ]*?)\b" + name + r"\b", text)
    if not m:
        sys.exit("check_cdpath_contracts: reg %s not found" % name)
    return int(m.group(1)) + 1


def atapi_bounds(src):
    a = src["atapi"]
    bad = []
    pos_w = reg_width(a, "daplaypos")           # every disc position is this wide
    if reg_width(a, "iso_cap") != pos_w or reg_width(a, "e_pos") != pos_w or reg_width(a, "leadout") != pos_w:
        bad.append("iso_cap, leadout, e_pos and daplaypos are not one width")
    pmax = (1 << pos_w) - 1
    sector = int(re.search(r"e_prod_q <= e_pos \* \d+'d(\d+)", a).group(1)) * 16
    offs = [int(v) for v in re.findall(r"32'd(\d+)", a.split("e_off_add =")[1].split(";")[0])]
    if len(offs) != 4:
        sys.exit("check_cdpath_contracts: pc9821_atapi e_off_add moved")
    top = pmax * sector + max(offs)
    if top >= 1 << 32:
        bad.append("e_pos * %d + offset reaches %d, past 32 bits" % (sector, top))
    if (pmax << 11) >= 1 << 32:
        bad.append("e_pos << 11 past 32 bits")
    lba_bits = int(re.search(r"sd_lba <= \{(\d+)'d0, e_off_s\[31:(\d+)\]\}", a).group(1))
    lba_sh = int(re.search(r"sd_lba <= \{(\d+)'d0, e_off_s\[31:(\d+)\]\}", a).group(2))
    if lba_bits + (32 - lba_sh) != 32:
        bad.append("sd_lba's zero extension %d + slice %d bits is not 32" % (lba_bits, 32 - lba_sh))
    if (top >> lba_sh) >= 1 << (32 - lba_sh):
        bad.append("the sd_lba slice cannot hold the top offset")
    # sd_blk_cnt = e_blk + the carry of off[8:0] + C, that is (off[8:0] + 512 * e_blk + C) >> 9 while C < 512
    mb = re.search(r"wire \[5:0\]\s+e_blk\s+= \(e_kind != EK_AUDIO\) \? 6'd(\d+) : e_len4 \? 6'd(\d+) : 6'd(\d+);", a)
    mc = re.search(r"wire \[9:0\]\s+e_blk_c = \{1'b0, e_off_s\[8:0\]\} \+ \(\(e_kind != EK_AUDIO\) \? 10'd(\d+) : e_len4 \? 10'd(\d+) : 10'd(\d+)\);", a)
    ks = []
    if not mb or not mc or "sd_blk_cnt <= e_blk + {5'd0, e_blk_c[9]};" not in a:
        bad.append("sd_blk_cnt arms moved")
    elif any(int(c) > 511 for c in mc.groups()):
        bad.append("an e_blk_c constant is not below 512, so its carry is not the block count's rounding")
    else:
        ks = [512 * int(b) + int(c) for b, c in zip(mb.groups(), mc.groups())]
    if ks:
        cnt_max = max((511 + k) >> 9 for k in ks)
        if cnt_max > 19:
            bad.append("sd_blk_cnt reaches %d (declared 19, four audio sectors at an odd offset)" % cnt_max)
        w = int(re.search(r"output reg\s+\[\s*(\d+):0\]\s+sd_blk_cnt", a).group(1)) + 1
        if cnt_max >= 1 << w:
            bad.append("sd_blk_cnt (%d bits) cannot hold %d" % (w, cnt_max))
    # the MSF-to-time converter: cv_x = position + 150, cv_m minutes of 4500 frames, cv_s seconds of 75
    cvx_w = reg_width(a, "cv_x")
    cvm_w = reg_width(a, "cv_m")
    cvs_w = reg_width(a, "cv_s")
    if pmax + 150 >= 1 << cvx_w:
        bad.append("cv_x (%d bits) cannot hold iso_cap + 150" % cvx_w)
    if (pmax + 150) // 4500 >= 1 << cvm_w:
        bad.append("cv_m (%d bits) cannot hold %d minutes" % (cvm_w, (pmax + 150) // 4500))
    if 59 >= 1 << cvs_w:
        bad.append("cv_s cannot hold 59")
    return bad


def msf_bounds(src):
    """The sequencer's accumulator ceiling per form, from its step table."""
    a = src["atapi"]
    body = span(a, "module pc9821_atapi_msf_seq", "endmodule")
    acc_w = reg_width(body, "acc")
    tab = {}
    for key, val in re.findall(r"4'b(\d\d_\d_\d):\s*step = 17'd(\d+);", body):
        tab[key] = int(val)
    for k1, k2, val in re.findall(r"4'b(\d\d_\d_\d), 4'b(\d\d_\d_\d):\s*step = 17'd(\d+);", body):
        tab[k1] = tab[k2] = int(val)
    dm = re.search(r"default:\s*step = 17'd(\d+);", body)
    dflt = int(dm.group(1))
    out = {}
    for bcd in (0, 1):
        tot = 0
        for fld in range(3):
            hi = tab.get("%02d_1_%d" % (int(bin(fld)[2:]), bcd), dflt)
            lo = tab.get("%02d_0_%d" % (int(bin(fld)[2:]), bcd), dflt)
            tot += 15 * hi + 15 * lo
        out[bcd] = tot
    # binary: the smallest minute byte that wraps with S = F = 0, and the smallest that wraps with S = F = 255
    m4500 = tab.get("00_0_0", dflt)
    rest = out[0] - 15 * tab.get("00_1_0", dflt) - 15 * m4500
    return acc_w, out, (-(-((1 << acc_w) - rest) // m4500), -(-(1 << acc_w) // m4500))


def msf_ok(src):
    acc_w, out, first_wrap = msf_bounds(src)
    bad = []
    if out[1] >= 1 << acc_w:
        bad.append("a BCD CDB reaches %d, past the %d-bit accumulator" % (out[1], acc_w))
    if first_wrap != (229, 234):
        bad.append("the binary form's first wrapping minute is %s (any S:F, S:F = 0:0), not the (229, 234) the contract records" % (first_wrap,))
    return bad


# --------------------------------------------------------------------------------------------------
# 4. block_io burst
def bio_harness(src, burst):
    b = src["bio"]
    run = span(b, "wire [7:0]  run_len_next", "wire [4:0]  burst_blocks")
    run = re.sub(r"BURST_SECTORS\[4:0\]", "5'd%d" % burst, run)
    return f"""
module h(input req_window, input [31:0] req_lba, input [31:0] run_next, input [7:0] run_len, input [31:0] capacity_w,
         output bad);
localparam BURST_SECTORS = {burst};
{span(b, "wire [32:0] room33", "wire [31:0] room ")}
{run}
assign bad = !req_past_end && ((burst_blocks == 5'd0) || (burst_blocks > 5'd{burst}));
endmodule
"""


def bio_proof(src):
    why = ""
    for burst in range(1, 9):
        ok, log = yosys(bio_harness(src, burst), "sat -prove bad 0 -verify")
        if not ok:
            return False, "BURST_SECTORS=%d\n%s" % (burst, log)
    return True, why


# --------------------------------------------------------------------------------------------------
# 5. hdd_image
def hdd_harness(src):
    h = src["hdd"]
    # widths of the header fields come from their declarations
    cyls = reg_width(h, "f_a")
    spt = reg_width(h, "f_b")
    heads = reg_width(h, "h_heads")
    cw = reg_width(h, "f_c")
    dw = reg_width(h, "f_d")
    offw = reg_width(h, "hdr_off")
    return f"""
module h(input [{cyls-1}:0] f_a, input [{spt-1}:0] f_b, input [{heads-1}:0] h_heads, input [{cw-1}:0] f_c,
         input [{dw-1}:0] f_d, input [31:0] raw_cap, input [31:0] req_lba, output bad);
wire cur_kind = 1'b0;
{span(h, "wire [11:0] hdr_secs", "wire [32:0] room_n")}
wire [32:0] room_q = room_n;
wire [31:0] geom_sectors_q = geom_sectors;
{line_with(h, "wire [31:0] hdr_cap ")}
wire [{offw-1}:0] hdr_off = hdr_secs;
wire [32:0] sum = {{1'b0, req_lba}} + {{{{(33-{offw}){{1'b0}}}}, hdr_off}};
// geometry fits; the header offset fits hdr_off; capacity + offset stays inside the file's sectors
wire geom_over = (({{1'b0, geom_sh}} * {{17'd0, f_a}}) >> 32) != 0;
wire off_cut = hdr_size_ok && ({{20'd0, hdr_off}} != {{20'd0, hdr_secs}});
wire carry = hdr_size_ok && !room_q[32] && (req_lba < hdr_cap) && sum[32];
assign bad = geom_over || off_cut || carry;
endmodule
"""


def hdd_proof(src):
    return yosys(hdd_harness(src), "sat -prove bad 0 -verify")


# --------------------------------------------------------------------------------------------------
# 6. ata
def ata_stride_harness(src):
    t = src["ata"]
    stride = line_with(t, "idp_stride <= 12'(").replace("idp_stride <=", "assign idp_stride =", 1)
    return f"""
module h(input [3:0] idp_head_max, input [7:0] idp_sectors, output bad);
wire [11:0] idp_stride;
{stride}
// the geometry's stride at full width: the RTL's 12-bit stride holds it whole and <= 16 * 255
wire [15:0] stride_full = ({{12'd0, idp_head_max}} + 16'd1) * {{8'd0, idp_sectors}};
assign bad = (stride_full > 16'd4080) || ({{4'd0, idp_stride}} != stride_full);
endmodule
"""


def ata_harness(src):
    t = src["ata"]
    chs = span(t, "wire [27:0] chs_lba_n", "({24'd0, sector_number} - 32'd1));")
    return f"""
module h(input [3:0] idp_head_max, input [7:0] idp_sectors, input [11:0] idp_stride,
         input [15:0] cylinder_lo16, input [3:0] dh, input [7:0] sector_number,
         input [27:0] lba, input [8:0] data_count, input [31:0] act_capacity, input [27:0] requested_lba, output bad);
wire [7:0] cylinder_high = cylinder_lo16[15:8];
wire [7:0] cylinder_low = cylinder_lo16[7:0];
wire [3:0] drive_head = dh;
{chs}
wire stride_ok = (idp_stride <= 12'd4080);
wire sec_ok = (sector_number >= 8'd1) && (sector_number <= idp_sectors) && (drive_head <= idp_head_max);
// the CHS sum in 40 bits equals its 28-bit cut for every valid address (same idp_stride wire so opt_merge shares the multiplier)
wire [39:0] full = ({{24'd0, cylinder_high, cylinder_low}} * {{28'd0, idp_stride}}) + ({{36'd0, drive_head}} * {{32'd0, idp_sectors}}) + ({{32'd0, sector_number}} - 40'd1);
wire cut = stride_ok && sec_ok && (full != {{12'd0, chs_lba_n}});
{line_with(t, "wire [31:0] lba28_capacity")}
wire [32:0] room = {{1'b0, lba28_capacity}} - {{5'd0, requested_lba}};
wire range_ok = !room[32] && ({{23'd0, data_count}} <= room[31:0]);
// after range_ok the sector after the last one still fits 28 bits
wire carry28 = range_ok && (data_count != 9'd0) && ({{5'd0, requested_lba}} + {{23'd0, data_count}} > 33'h0_0FFF_FFFF);
assign bad = cut || carry28;
endmodule
"""


def ata_proof(src):
    t = src["ata"]
    if "wire [32:0] lba_room_q" not in t or "{1'b0, lba28_capacity} - {5'd0, requested_lba}" not in t:
        sys.exit("check_cdpath_contracts: pc9821_ata's range check moved; re-point the harness")
    if "wire range_ok = !lba_room_q[32] && ({23'd0, data_count} <= lba_room_q[31:0]);" not in t:
        sys.exit("check_cdpath_contracts: pc9821_ata's range_ok moved; re-point the harness")
    ok, log = yosys(ata_stride_harness(src), "sat -prove bad 0 -verify")
    if not ok:
        return False, log
    return yosys(ata_harness(src), "sat -prove bad 0 -verify")


# --------------------------------------------------------------------------------------------------
# 7. demux
def demux_harness(src):
    d = src["demux"]
    body = d[d.index("module pc9821_hps_slot_demux"):d.index("endmodule")]
    body = re.sub(r"// synthesis translate_off.*?// synthesis translate_on", "", body, flags=re.S)
    out = []
    for z in (0, 1):
        out.append(body.replace("pc9821_hps_slot_demux", "d%d" % z).replace("parameter ZERO_DATA = 0", "parameter ZERO_DATA = %d" % z) + "endmodule\n")
    return "\n".join(out) + """
module h(input w, input [12:0] a, input [15:0] d, input da, input ca, output bad);
wire w0, w1, dw0, dw1, cw0, cw1; wire [12:0] a0, a1, ca0, ca1; wire [15:0] d0, d1, cd0, cd1;
d0 u0(.sd_buff_wr(w), .sd_buff_addr(a), .sd_buff_dout(d), .disk_ack(da), .cd_ack(ca),
      .disk_buff_wr(dw0), .disk_buff_addr(a0), .disk_buff_dout(d0), .cd_buff_wr(cw0), .cd_buff_addr(ca0), .cd_buff_dout(cd0));
d1 u1(.sd_buff_wr(w), .sd_buff_addr(a), .sd_buff_dout(d), .disk_ack(da), .cd_ack(ca),
      .disk_buff_wr(dw1), .disk_buff_addr(a1), .disk_buff_dout(d1), .cd_buff_wr(cw1), .cd_buff_addr(ca1), .cd_buff_dout(cd1));
wire onehot = !(da && ca);
// one group's write never reaches the other; a group that is not acknowledged sees no write (and, with ZERO_DATA, zeros)
assign bad = onehot && ((dw0 && cw0) || (dw1 && cw1) || (dw0 != (w && da)) || (cw0 != (w && ca)) || (dw1 != (w && da)) || (cw1 != (w && ca))
                        || (!da && (|a1 || |d1)) || (!ca && (|ca1 || |cd1)));
endmodule
"""


def demux_proof(src):
    return yosys(demux_harness(src), "sat -prove bad 0 -verify")


# --------------------------------------------------------------------------------------------------
# 8. block_share: the floppy channel's 16-bit lba reaches every sector its saturated capacity admits
def share_ok(src):
    t = src["share"]
    sat = int(re.search(r"localparam \[16:0\] CAP_SAT = 17'h([0-9A-Fa-f]+);", t).group(1), 16)
    w = int(re.search(r"input\s+wire\s+\[(\d+):0\]\s+b_req_lba", t).group(1)) + 1
    pw = int(re.search(r"reg\s+\[(\d+):0\]\s+b_pend_lba", t).group(1)) + 1
    bad = []
    if sat > 1 << w:
        bad.append("CAP_SAT %d sectors, but b_req_lba (%d bits) reaches only %d" % (sat, w, 1 << w))
    if pw < w:
        bad.append("b_pend_lba (%d bits) narrower than b_req_lba (%d)" % (pw, w))
    if "b_capacity <= b_cap_d;" not in t or "wire [16:0] b_cap_d = cap_sat(b_img_size);" not in t:
        bad.append("the floppy capacity no longer comes from cap_sat")
    return bad


def run_all(src, only=None):
    checks = [
        ("cdda ring: counts, pointers and the pending read hold their invariant (induction)",
         lambda: ring_proof(src)),
        ("cdda fetch budget: REQ/REQ4 plus a fetch plus the pipeline slack fits the ring",
         lambda: (not (b := budget_ok(src)), "; ".join(b))),
        ("pc9821_atapi: offset, sd_lba, sd_blk_cnt, cv_x/cv_m/cv_s widths hold the 20-bit disc positions",
         lambda: (not (b := atapi_bounds(src)), "; ".join(b))),
        ("pc9821_atapi_msf_seq: a BCD CDB stays in 20 bits, the binary form wraps from minute 229",
         lambda: (not (b := msf_ok(src)), "; ".join(b))),
        ("pc9821_block_io: burst is 1..BURST_SECTORS blocks for BURST_SECTORS 1..8",
         lambda: bio_proof(src)),
        ("pc9821_hdd_image: geometry product, header offset and lba + offset fit their widths",
         lambda: hdd_proof(src)),
        ("pc9821_ata: CHS fits 28 bits, a range_ok request never carries out of 28 bits",
         lambda: ata_proof(src)),
        ("pc9821_block_share: the 16-bit floppy lba reaches every sector of the saturated capacity",
         lambda: (not (b := share_ok(src)), "; ".join(b))),
        ("pc9821_hps_slot_demux: one-hot acks never deliver a write to both groups",
         lambda: demux_proof(src)),
    ]
    res = []
    for idx, (label, fn) in enumerate(checks):
        if only is not None and idx != only:
            res.append((label, True, ""))
            continue
        ok, log = fn()
        res.append((label, ok, log))
    return res


def selftest(src):
    plants = [
        ("cdda: write taken at filled_cnt <= RING_CAP", "cdda",
         "({1'b0, filled_cnt} + {{(BUFFER_WIDTH+1){1'b0}}, wr_req}) < RING_CAP) wr_req <= 1;",
         "({1'b0, filled_cnt} + {{(BUFFER_WIDTH+1){1'b0}}, wr_req}) <= RING_CAP) wr_req <= 1;", 0),
        ("cdda: REQ4 slack 0", "cdda", "BUFFER_SIZE - 4 * SECTOR_SIZE - 8;", "BUFFER_SIZE - 4 * SECTOR_SIZE - 0;", 1),
        ("cdda: ring RING_WORDS pointer wrap off by one", "cdda",
         "(read_addr  == LAST_ADDR) ? {BUFFER_WIDTH{1'b0}}", "(read_addr  == LAST_ADDR - 1) ? {BUFFER_WIDTH{1'b0}}", 0),
        ("atapi: raw offset 147*16 -> 272*16 sector stride", "atapi", "e_prod_q <= e_pos * 8'd147;", "e_prod_q <= e_pos * 9'd272;", 2),
        ("atapi: cv_m 7 bits", "atapi", "reg [7:0]  cv_m = 8'd0;", "reg [6:0]  cv_m = 7'd0;", 2),
        ("atapi: audio four-sector count 4 + 4 more", "atapi", "e_len4 ? 6'd18 : 6'd4;", "e_len4 ? 6'd22 : 6'd4;", 2),
        ("atapi: msf accumulator 19 bits", "atapi", "reg [19:0] acc = 20'd0;", "reg [18:0] acc = 19'd0;", 3),
        ("block_io: burst_blocks compare", "bio", "(room < {27'd0, burst_want}) ? room[4:0] : burst_want;",
         "(room < {27'd0, burst_want}) ? 5'd0 : burst_want;", 4),
        ("hdd_image: geom_sh 8 x 8 bits wide cyls", "hdd", "reg [15:0] f_a;", "reg [23:0] f_a;", 5),
        ("hdd_image: hdr_off 11 bits", "hdd", "reg [11:0] hdr_off [0:1];", "reg [10:0] hdr_off [0:1];", 5),
        ("ata: lba28 capacity clamp at 2^29", "ata", "(|act_capacity[31:28]) ? 32'h0FFF_FFFF : act_capacity",
         "(|act_capacity[31:29]) ? 32'h1FFF_FFFF : act_capacity", 6),
        ("ata: CHS stride cut to 11 bits", "ata", "idp_stride <= 12'(({8'd0, idp_head_max} + 12'd1) * {4'd0, idp_sectors});",
         "idp_stride <= 12'(11'(({8'd0, idp_head_max} + 12'd1) * {4'd0, idp_sectors}));", 6),
        ("ata: CHS cut to 26 bits", "ata", "= 28'(({16'd0, cylinder_high, cylinder_low} * idp_stride)", "= 26'(({16'd0, cylinder_high, cylinder_low} * idp_stride)", 6),
        ("block_share: floppy lba 15 bits", "share", "input  wire [15:0] b_req_lba,", "input  wire [14:0] b_req_lba,", 7),
        ("demux: cd group takes disk_ack", "demux", "assign cd_buff_wr     = sd_buff_wr && cd_ack;", "assign cd_buff_wr     = sd_buff_wr && disk_ack;", 8),
    ]
    bad = False
    for name, key, a, b, want in plants:
        s2 = dict(src)
        if s2[key].count(a) != 1:
            print("  plant %s: SELFTEST BROKEN (pattern count %d)" % (name, s2[key].count(a)))
            bad = True
            continue
        s2[key] = s2[key].replace(a, b)
        try:
            res = run_all(s2, only=want)
            caught = not res[want][1]
        except SystemExit:
            print("  plant %s: the tool broke instead of a proof failing" % name)
            caught = False
        print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
        bad |= not caught
    print("check_cdpath_contracts: selftest %s" % ("FAIL" if bad else "PASS"))
    return bad


def main():
    src = load()
    res = run_all(src)
    bad = False
    for name, ok, log in res:
        print("%s: %s" % (name, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log)
            bad = True
    if "--selftest" in sys.argv:
        bad |= selftest(src)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
