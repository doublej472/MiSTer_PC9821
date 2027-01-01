// Shared pc9821 I/O fabric decode constants (hit[] indices).
//
// Package contract:
// 1. Clock/reset: none (compile-time constants only).
// 2. Handshake: none (symbolic constants shared by I/O decode and bus logic).
// 3. Ownership / compatibility:
//    - `HX_*` indices are append-only: never renumber existing indices or leave gaps. Append new entries at
//      `HX_COUNT` and update `HX_COUNT` to match.
// 4. Packing / valid ranges: `HX_*` spans dense 0-based indices `0 .. HX_COUNT-1` (`HX_COUNT = 116`) for
//    bit-vector sizing (`hit[HX_COUNT-1:0]`).

`timescale 1ns / 1ps
`default_nettype none

package pc9821_ports_pkg;
  localparam int HX_0001 = 0, HX_0003 = 1, HX_0005 = 2;
  localparam int HX_0007 = 3, HX_0009 = 4, HX_000B = 5, HX_000D = 6, HX_000F = 7, HX_0011 = 8, HX_0019 = 9, HX_001B = 10;
  localparam int HX_0021 = 11, HX_0023 = 12, HX_0025 = 13, HX_0027 = 14, HX_0029 = 15, HX_0031 = 16, HX_0032 = 17, HX_0033 = 18;
  localparam int HX_0035 = 19, HX_0037 = 20, HX_0040 = 21, HX_0042 = 22, HX_0044 = 23, HX_005C = 24, HX_005D = 25, HX_005E = 26;
  localparam int HX_005F = 27, HX_006C = 28, HX_0090 = 29, HX_0092 = 30, HX_0094 = 31, HX_00A7 = 32, HX_00BE = 33, HX_00BF = 34;
  localparam int HX_00C8 = 35, HX_00CA = 36, HX_00CC = 37, HX_00F0 = 38, HX_00F1 = 39, HX_00F2 = 40, HX_00F4 = 41, HX_00F6 = 42;
  localparam int HX_0134 = 43, HX_0149 = 44, HX_0434 = 45, HX_0436 = 46, HX_0439 = 47, HX_043B = 48, HX_043D = 49, HX_043F = 50;
  localparam int HX_0461 = 51, HX_0463 = 52, HX_04A0 = 53, HX_04A1 = 54, HX_04A2 = 55, HX_04A3 = 56, HX_04A4 = 57, HX_04A5 = 58;
  localparam int HX_04A6 = 59, HX_04A7 = 60, HX_04A8 = 61, HX_04A9 = 62, HX_04AA = 63, HX_04AB = 64, HX_04AC = 65, HX_04AD = 66;
  localparam int HX_04AE = 67, HX_04AF = 68, HX_04BE = 69, HX_0530 = 70, HX_0531 = 71, HX_0534 = 72, HX_053D = 73, HX_053E = 74;
  localparam int HX_0567 = 75, HX_0610 = 76, HX_0611 = 77, HX_063C = 78, HX_063D = 79, HX_063E = 80, HX_063F = 81, HX_09A0 = 82;
  localparam int HX_09A8 = 83, HX_09AE = 84, HX_0E00 = 85, HX_0E02 = 86, HX_0E05 = 87, HX_0E07 = 88, HX_0E09 = 89, HX_0E0B = 90;
  localparam int HX_0E0F = 91, HX_0EE0 = 92, HX_0FAA = 93, HX_0FAB = 94, HX_0FAC = 95, HX_18F0 = 96, HX_18F1 = 97, HX_18F2 = 98;
  localparam int HX_18F3 = 99, HX_1E8E = 100, HX_7FD9 = 101, HX_7FDB = 102, HX_7FDD = 103, HX_7FDF = 104, HX_9892 = 105, HX_9894 = 106;
  localparam int HX_98D7 = 107, HX_A460 = 108, HX_BFDB = 109;
  localparam int HX_0411 = 110, HX_0413 = 111, HX_045F = 112, HX_0B00 = 113, HX_0B01 = 114, HX_0B02 = 115;
  localparam int HX_COUNT = HX_0B02 + 1;
endpackage

`default_nettype wire
