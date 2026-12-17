# License Scope

On the `main` branch, the Apache License, Version 2.0, in [LICENSE](LICENSE)
applies to all original files in this repository except the ones listed under
"GPL-3.0-or-later files" below, including:

- SystemVerilog source: `*.sv` and `*.svh`
- Clean-room microcode sources and generated ROM images: `microcode/`, `*.hex`,
  and `*.mif`
- Python tooling and test scripts: `*.py`
- Documentation: `*.md`

## GPL-3.0-or-later files

These test programs are derived from
[Zet98_486_MiSTer](https://github.com/Elrinth/Zet98_486_MiSTer) (commit
d4a3789) and keep its licence, the
[GNU General Public License, version 3 or later](https://www.gnu.org/licenses/gpl-3.0.html).
Each file names its origin in its header. They are simulation inputs only: no
RTL or generated ROM image contains them.

| file | derived from |
|---|---|
| `tests/programs/divtest_ref.asm` | `tests/hardware/divtest98.asm` |
| `tests/programs/flags_restore.asm` | `tests/hardware/flags_probe.asm` |
| `tests/programs/cs_indirect_call.asm` | `tests/hardware/cs_indirect_call.asm` |
| `tests/programs/div_edges.asm` | `tests/hardware/div_edges.asm` and `tests/make_div_edges.py` |

## The `1.x` branch

The legacy `1.x` branch contains an extracted Intel 80386 microcode ROM image
(`ucode_base.hex` / `ucode.hex`) which is excluded from the Apache License 2.0
grant on that branch.
