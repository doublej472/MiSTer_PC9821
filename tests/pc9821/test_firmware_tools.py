#!/usr/bin/env python3
"""Synthetic, firmware-byte-free tests for external pack/ITF tooling."""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def run(*args: object, success: bool = True) -> subprocess.CompletedProcess[str]:
    result = subprocess.run([str(arg) for arg in args], cwd=ROOT, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if (result.returncode == 0) != success:
        raise SystemExit(f"unexpected command result {result.returncode}:\n{result.stdout}")
    return result


def run_split(*args: object, success: bool = True) -> tuple[str, str]:
    """Like run(), but stdout and stderr kept apart."""
    result = subprocess.run([str(arg) for arg in args], cwd=ROOT, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if (result.returncode == 0) != success:
        raise SystemExit(f"unexpected command result {result.returncode}:\n"
                         f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}")
    return result.stdout, result.stderr


def checksum_zero(data: bytes) -> bytes:
    """Force a zero 8-bit sum in each byte position by adjusting the last word (ITF checksum, BANK4@0x194)."""
    data = bytearray(data)
    data[-2] = (data[-2] - sum(data[0::2])) & 0xFF
    data[-1] = (data[-1] - sum(data[1::2])) & 0xFF
    return bytes(data)


def main() -> None:
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        source = work / "itfrom.res"
        source.write_text("static const unsigned char itf[] = {\n" +
                          ",".join("0x00" for _ in range(6000)) +
                          "\n};\n", encoding="ascii")
        itf = work / "itf.bin"
        run(ROOT / "tools/build_np2_itf.py", "--source", source,
            "--out", itf)
        itf_data = checksum_zero(itf.read_bytes())
        itf.write_bytes(itf_data)
        assert len(itf_data) == 0x8000
        assert itf_data[5886:5888] == b"\x00\x04"
        assert itf_data[5924] == 0x90
        assert itf_data[0x7FF0:0x7FF5] == bytes.fromhex("ea000000f8")

        bios = bytearray([0xFF]) * 0x18000
        bios[0x17FF0:0x17FF5] = bytes.fromhex("ea000080fd")
        (work / "bios.bin").write_bytes(bios)
        (work / "ide.bin").write_bytes(bytes([0xA5]) * 0x2000)
        font = bytes((index & 0xFF) for index in range(0x46800))
        (work / "font.bin").write_bytes(font)
        pack = work / "pack.bin"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "bios.bin", "--ide", work / "ide.bin",
            "--font", work / "font.bin", "--out", pack)
        packed = pack.read_bytes()
        assert len(packed) == 0x100000
        assert packed[0:0x8000] == itf_data
        assert packed[0x10000:0x20000] == bios[0:0x10000]
        assert packed[0x20000:0x28000] == bios[0x10000:0x18000]
        assert packed[0x30000:0x31000] == font[0x800:0x1800]
        assert packed[0x80000:0x80000 + 0x46800] == font
        assert packed[0x70000:0x72000] == bytes([0xA5]) * 0x2000

        bad_itf = bytearray(itf_data)
        bad_itf[0x7FF0:0x7FF5] = b"\xEA\x00\x80\x00\xF8"
        (work / "bad-itf.bin").write_bytes(bad_itf)
        run(ROOT / "tools/build_pack.py",
            "--itf", work / "bad-itf.bin", "--bios", work / "bios.bin",
            "--ide", work / "ide.bin", "--font", work / "font.bin",
            "--out", work / "bad-pack.bin", success=False)

        banks_dir = work / "banks"
        banks_dir.mkdir()
        bank_data = [bytes(((bank * 0x11 + index) % 251) for index in range(0x8000))
                     for bank in range(8)]
        bank_data[4] = itf_data
        bank_data[7] = (bank_data[7][:0x7FF0]
                        + bytes.fromhex("ea000080fd") + bank_data[7][0x7FF5:])
        bank_data = [checksum_zero(bank) for bank in bank_data]
        for bank in range(8):
            (banks_dir / f"BANK{bank}.BIN").write_bytes(bank_data[bank])
        top = bytearray(bank_data[7])
        top[0xE90] = (top[0xE90] + 1) & 0xFF
        real_bios = bank_data[5] + bank_data[6] + bytes(top)
        (work / "real-bios.bin").write_bytes(real_bios)
        (work / "real-ide.bin").write_bytes(bank_data[3])
        real_pack = work / "real-pack.bin"
        real_mem = work / "real-pack.mem"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--out", real_pack, "--mem", real_mem)
        assert real_pack.read_bytes()[0x20000:0x28000] == bank_data[7]
        check = ("--pack", real_pack, "--mem", real_mem, "--itf", itf,
                 "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
                 "--font", work / "font.bin", "--banks", banks_dir)
        run(ROOT / "tools/check_pack.py", *check)

        hand = bytearray(real_pack.read_bytes())
        hand[0x20E90] ^= 0xFF
        (work / "hand-pack.bin").write_bytes(hand)
        result = run(ROOT / "tools/check_pack.py", *
                     (("--pack", work / "hand-pack.bin") + tuple(check[2:])), success=False)
        assert "0xF8000 window" in result.stdout, result.stdout
        win_even = format(sum(hand[0x20000:0x28000:2]) & 0xFF, "02X")
        win_odd = format(sum(hand[0x20001:0x28000:2]) & 0xFF, "02X")
        assert f"even-byte 8-bit sum 0x{win_even}" in result.stdout, result.stdout
        assert f"odd-byte 8-bit sum 0x{win_odd}" in result.stdout, result.stdout

        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack,
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir)
        assert "PACK CHECK PASSED" in result.stdout, result.stdout
        assert "mirror was NOT checked" in result.stdout, result.stdout
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "hand-pack.bin",
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir, success=False)
        assert "0xF8000 window" in result.stdout, result.stdout
        assert "pack bank 7" in result.stdout, result.stdout

        bad_banks = work / "banks-badsum"
        bad_banks.mkdir()
        for bank in range(8):
            data = bytearray(bank_data[bank])
            if bank == 0:
                data[0x10] ^= 0x01
            (bad_banks / f"BANK{bank}.BIN").write_bytes(bytes(data))
        bad_pack = work / "badsum-pack.bin"
        bad_mem = work / "badsum-pack.mem"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", bad_banks,
            "--out", bad_pack, "--mem", bad_mem)
        result = run(ROOT / "tools/check_pack.py", "--pack", bad_pack,
                     "--mem", bad_mem,
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", bad_banks, success=False)
        assert "pack bank 0" in result.stdout, result.stdout
        # ITF checks `add dl,al` / `add dh,ah`: BANK4@0x194.
        assert "even-byte 8-bit sum 0x01" in result.stdout, result.stdout
        assert "odd-byte 8-bit sum 0x00" in result.stdout, result.stdout
        assert "byte(s) differ" not in result.stdout, result.stdout

        no_banks = work / "no-banks-pack.bin"
        no_banks_mem = work / "no-banks-pack.mem"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--out", no_banks,
            "--mem", no_banks_mem)
        result = run(ROOT / "tools/check_pack.py", "--pack", no_banks,
                     "--mem", no_banks_mem,
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir, success=False)
        assert "0xFF filler" in result.stdout, result.stdout

        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack,
                     "--mem", no_banks_mem,
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir, success=False)
        assert "word(s) absent" in result.stdout, result.stdout

        stale_mem = work / "stale-pack.mem"
        lines = real_mem.read_text().splitlines()
        for index, line in enumerate(lines):
            if line and not line.startswith("@"):
                lines[index] = format(int(line, 16) ^ 0xFFFF, "04X")
                break
        stale_mem.write_text("\n".join(lines) + "\n")
        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack,
                     "--mem", stale_mem,
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir, success=False)
        assert "differ from the pack" in result.stdout, result.stdout

        rhythm = bytes(((index * 7 + 0x11) & 0xFF) for index in range(0x2000))
        (work / "rhythm.bin").write_bytes(rhythm)
        mif_lines = ["WIDTH=8;", "DEPTH=8192;", "", "ADDRESS_RADIX=HEX;",
                     "DATA_RADIX=HEX;", "", "CONTENT BEGIN"]
        mif_lines += [f"  {index:04X} : {value:02X};" for index, value in enumerate(rhythm)]
        mif_lines.append("END;")
        (work / "rhythm.mif").write_text("\n".join(mif_lines) + "\n")

        assert real_pack.read_bytes()[0x49000:0x4B000] == bytes(0x2000)

        rhythm_pack = work / "rhythm-pack.bin"
        rhythm_mem = work / "rhythm-pack.mem"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--rhythm", work / "rhythm.bin",
            "--out", rhythm_pack, "--mem", rhythm_mem)
        assert rhythm_pack.read_bytes()[0x49000:0x4B000] == rhythm
        run(ROOT / "tools/check_pack.py", "--pack", rhythm_pack, "--mem", rhythm_mem,
            "--itf", itf, "--bios", work / "real-bios.bin",
            "--ide", work / "real-ide.bin", "--font", work / "font.bin",
            "--banks", banks_dir, "--rhythm", work / "rhythm.bin")

        mif_pack = work / "rhythm-mif-pack.bin"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--rhythm", work / "rhythm.mif", "--out", mif_pack)
        assert mif_pack.read_bytes()[0x49000:0x4B000] == rhythm

        wrong_rhythm = bytearray(rhythm_pack.read_bytes())
        wrong_rhythm[0x49010] ^= 0x01
        (work / "wrong-rhythm-pack.bin").write_bytes(wrong_rhythm)
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "wrong-rhythm-pack.bin",
                     "--itf", itf, "--bios", work / "real-bios.bin",
                     "--ide", work / "real-ide.bin", "--font", work / "font.bin",
                     "--banks", banks_dir, "--rhythm", work / "rhythm.bin",
                     success=False)
        assert "rhythm ROM" in result.stdout, result.stdout

        (work / "one-instrument.mif").write_text(
            "WIDTH=4;\nDEPTH=894;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\n"
            "CONTENT BEGIN\n  000 : 0;\nEND;\n")
        result = run(ROOT / "tools/build_pack.py", "--itf", itf,
                     "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
                     "--font", work / "font.bin", "--banks", banks_dir,
                     "--rhythm", work / "one-instrument.mif",
                     "--out", work / "nibble-pack.bin", success=False)
        assert "WIDTH=4" in result.stdout, result.stdout

        # The Speak Board option ROM: two 8 KiB EPROMs interleaved by byte, ic22 even and ic21
        # odd (MAME bus/pc98_cbus/speakboard.cpp ROM_LOAD16_BYTE at 0x0000 and 0x0001), or one
        # 16 KiB image; the 0xCC000 region of the pack (tools/pack_layout.py SPEAK_OFFSET).
        assert real_pack.read_bytes()[0xCC000:0xD0000] == b"\xff" * 0x4000
        even = bytes(((index * 5 + 0x21) & 0xFF) for index in range(0x2000))
        odd = bytes(((index * 3 + 0x90) & 0xFF) for index in range(0x2000))
        speak = bytes(b for pair in zip(even, odd) for b in pair)
        (work / "spb_even.bin").write_bytes(even)
        (work / "spb_odd.bin").write_bytes(odd)
        (work / "spb.rom").write_bytes(speak)
        speak_pack = work / "speak-pack.bin"
        speak_mem = work / "speak-pack.mem"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--speak-rom", work / "spb_even.bin", work / "spb_odd.bin",
            "--out", speak_pack, "--mem", speak_mem)
        speak_bytes = speak_pack.read_bytes()
        assert speak_bytes[0xCC000:0xD0000] == speak
        assert speak_bytes[0xCC000:0xCC004] == bytes((even[0], odd[0], even[1], odd[1]))
        assert speak_bytes[:0xCC000] == real_pack.read_bytes()[:0xCC000]
        assert speak_bytes[0xD0000:] == real_pack.read_bytes()[0xD0000:]
        image_pack = work / "speak-image-pack.bin"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--speak-rom", work / "spb.rom", "--out", image_pack)
        assert image_pack.read_bytes() == speak_bytes
        run(ROOT / "tools/check_pack.py", "--pack", speak_pack, "--mem", speak_mem,
            "--itf", itf, "--bios", work / "real-bios.bin",
            "--ide", work / "real-ide.bin", "--font", work / "font.bin",
            "--banks", banks_dir, "--speak-rom", work / "spb.rom")
        wrong_speak = bytearray(speak_bytes)
        wrong_speak[0xCC001] ^= 0x01
        (work / "wrong-speak-pack.bin").write_bytes(wrong_speak)
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "wrong-speak-pack.bin",
                     "--speak-rom", work / "spb_even.bin", work / "spb_odd.bin",
                     success=False)
        assert "Speak Board ROM" in result.stdout, result.stdout
        result = run(ROOT / "tools/build_pack.py", "--itf", itf,
                     "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
                     "--font", work / "font.bin", "--banks", banks_dir,
                     "--speak-rom", work / "spb_even.bin",
                     "--out", work / "half-speak-pack.bin", success=False)
        assert "16384" in result.stdout, result.stdout
        # No Speak Board ROM but a SOUND.ROM: the board's window serves SOUND.ROM (NP2kai
        # sound/soundrom.c soundrom_load), and an explicit Speak Board ROM still wins.
        sound = bytes(((index * 7 + 0x13) & 0xFF) for index in range(0x4000))
        (work / "SOUND.ROM").write_bytes(sound)
        fallback_pack = work / "spb-fallback-pack.bin"
        result = run(ROOT / "tools/build_pack.py", "--itf", itf,
                     "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
                     "--font", work / "font.bin", "--banks", banks_dir,
                     "--sound", work / "SOUND.ROM", "--out", fallback_pack)
        fallback_bytes = fallback_pack.read_bytes()
        assert fallback_bytes[0xC6800:0xCA800] == sound
        assert fallback_bytes[0xCC000:0xD0000] == sound
        assert "serves SOUND.ROM" in result.stdout, result.stdout
        result = run(ROOT / "tools/check_pack.py", "--pack", fallback_pack,
                     "--sound", work / "SOUND.ROM")
        assert "holds the pack's SOUND.ROM" in result.stdout, result.stdout
        both_pack = work / "spb-both-pack.bin"
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--sound", work / "SOUND.ROM", "--speak-rom", work / "spb.rom",
            "--out", both_pack)
        assert both_pack.read_bytes()[0xCC000:0xD0000] == speak

        speak_out = work / "extracted-speak"
        run(ROOT / "tools/build_pack.py", "--pack", speak_pack, "--extract", speak_out)
        assert (speak_out / "SPEAKBOARD.ROM").read_bytes() == speak

        (work / "short.bin").write_bytes(bytes(100))
        run(ROOT / "tools/build_pack.py", "--itf", itf,
            "--bios", work / "real-bios.bin", "--ide", work / "real-ide.bin",
            "--font", work / "font.bin", "--banks", banks_dir,
            "--rhythm", work / "short.bin", "--out", work / "short-pack.bin",
            success=False)

        dumps_dir = work / "dumps"
        dumps_dir.mkdir()
        for bank in range(8):
            (dumps_dir / f"BANK{bank}.BIN").write_bytes(bank_data[bank])
        (dumps_dir / "BIOS.ROM").write_bytes(real_bios)
        (dumps_dir / "FONT.ROM").write_bytes(font)

        one_command = work / "one-command-pack.bin"
        one_command_mem = work / "one-command-pack.mem"
        result = run(ROOT / "tools/build_pack.py", "--dumps", dumps_dir,
                     "--out", one_command, "--mem", one_command_mem)
        assert one_command.read_bytes() == real_pack.read_bytes(), \
            "the one-directory form built a different pack"
        assert one_command_mem.read_bytes() == real_mem.read_bytes(), "mem differs"
        assert "ITF=BANK4.BIN IDE=BANK3.BIN" in result.stdout, result.stdout

        lower_dir = work / "dumps-lower"
        lower_dir.mkdir()
        for entry in dumps_dir.iterdir():
            (lower_dir / entry.name.lower()).write_bytes(entry.read_bytes())
        lower_pack = work / "lower-pack.bin"
        run(ROOT / "tools/build_pack.py", "--dumps", lower_dir, "--out", lower_pack)
        assert lower_pack.read_bytes() == real_pack.read_bytes(), \
            "the lower-case dump directory built a different pack"
        result = run(ROOT / "tools/check_pack.py", "--pack", lower_pack, "--dumps", lower_dir)
        assert "identity checked against the dumps" in result.stdout, result.stdout

        partial = work / "partial-dumps"
        partial.mkdir()
        (partial / "BIOS.ROM").write_bytes(real_bios)
        result = run(ROOT / "tools/build_pack.py", "--dumps", partial,
                     "--out", work / "partial.bin", success=False)
        assert "no BANK0.BIN" in result.stdout, result.stdout

        result = run(ROOT / "tools/build_pack.py", "--list")
        for what in ("ITF slot", "IDE option-ROM slot", "character generator",
                     "0xF8000 window"):
            assert what in result.stdout, result.stdout
        assert "serves BOTH windows" in result.stdout, result.stdout
        assert "0xD8000 option-ROM window" in result.stdout, result.stdout
        assert "F800:2000" in result.stdout, result.stdout

        out, err = run_split(ROOT / "tools/build_pack.py", "--dumps", dumps_dir,
                             "--out", work / "streams-pack.bin")
        assert "note:" in err, err
        assert "note:" not in out, out
        assert "sha256" in out, out

        out = work / "extracted"
        result = run(ROOT / "tools/build_pack.py", "--pack", real_pack, "--extract", out)
        for bank in range(8):
            assert (out / f"BANK{bank}.BIN").read_bytes() == bank_data[bank], bank
        assert (out / "FONT.ROM").read_bytes() == font
        extracted_bios = (out / "BIOS.ROM").read_bytes()
        assert len(extracted_bios) == 0x18000
        differing = [i for i in range(0x18000) if extracted_bios[i] != real_bios[i]]
        assert differing == [0x10000 + 0x0E90], [hex(i) for i in differing]
        assert "0x10E90" in result.stdout, result.stdout
        assert extracted_bios[0x10E90] == bank_data[7][0x0E90]

        assert not (out / "OPNA_ADPCM.ROM").exists()
        assert not (out / "SPEAKBOARD.ROM").exists()
        rhythm_out = work / "extracted-rhythm"
        run(ROOT / "tools/build_pack.py", "--pack", rhythm_pack, "--extract", rhythm_out)
        assert (rhythm_out / "OPNA_ADPCM.ROM").read_bytes() == rhythm

        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack)
        assert "checked WITHOUT the dumps" in result.stdout, result.stdout
        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack, "--mem", real_mem)
        assert "PACK CHECK PASSED" in result.stdout, result.stdout
        assert "checked WITHOUT the dumps" in result.stdout, result.stdout
        result = run(ROOT / "tools/check_pack.py", "--pack", real_pack, "--dumps", dumps_dir)
        assert "checked WITHOUT the dumps" not in result.stdout, result.stdout
        assert "identity checked against the dumps" in result.stdout, result.stdout

        window_pack = bytearray(real_pack.read_bytes())
        window_pack[0x30010] ^= 0xFF
        (work / "window-pack.bin").write_bytes(window_pack)
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "window-pack.bin",
                     success=False)
        assert "ANK window (0x30000) vs its own font" in result.stdout, result.stdout

        entry_pack = bytearray(real_pack.read_bytes())
        entry_pack[0x27FF0], entry_pack[0x27FF2] = (entry_pack[0x27FF2],
                                                    entry_pack[0x27FF0])
        (work / "entry-pack.bin").write_bytes(entry_pack)
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "entry-pack.bin",
                     success=False)
        assert "main-BIOS entry vector" in result.stdout, result.stdout
        assert "ROM-sum test requires" not in result.stdout, \
            "the entry-vector case must not be decided by the sum check: " + result.stdout

        sum_pack = bytearray(real_pack.read_bytes())
        sum_pack[0x31010] ^= 0x01
        (work / "sum-pack.bin").write_bytes(sum_pack)
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "sum-pack.bin",
                     success=False)
        assert "pack bank 0" in result.stdout, result.stdout
        # ITF checks `add dl,al` / `add dh,ah`: BANK4@0x194.
        assert "even-byte 8-bit sum 0x01" in result.stdout, result.stdout

        (work / "short-pack.bin").write_bytes(real_pack.read_bytes()[:-1])
        result = run(ROOT / "tools/check_pack.py", "--pack", work / "short-pack.bin",
                     success=False)
        assert "expected 1048576" in result.stdout, result.stdout

    print("TEST_FIRMWARE_TOOLS: PASS")


if __name__ == "__main__":
    main()
