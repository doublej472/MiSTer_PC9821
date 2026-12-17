# Remove the Xe machine from the core.

- Status: **WORK**
- Theme: tooling

The core supports the PC-9821Xe10 only, but the OSD's DIP Switch page still offers `Machine,Xe10,Xe
(not working)` (`z486_mister.sv`, `O[31:28]`). The second entry selects an unmeasured port `0x00F0`
strap (`0x89`) and its own software-DIP record rows in `src/pc9821/video/pc9821_cg.sv`.

Removing it changes the bitstream, so it goes with the next core change: the OSD entry, the strap
and the record's second set, `tb_pc9821_bios_select`, the Xe cases of `tb_pc9821_bios_model` and
`tb_pc9821_cg_read_path`, `MACHINE_LABELS` in `tools/check/check_osd_contract.py`, and the option's
line in `docs/user/options.md`. Keep bits 31:28 unused, so saved settings keep their meaning.

**Done when:** the option and the Xe paths are gone, and a saved configuration that had the second
entry selected starts as an Xe10.
