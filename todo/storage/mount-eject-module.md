# The eject half of the mount module has no requester.

- Status: **WORK**
- Theme: storage

The OSD has no Eject entry: Main_MiSTer unmounts with Backspace in a Mount entry's file list, which sends a
size-0 mount. `z486_mister.sv` ties `eject_req` of `pc9821_mount_eject` to 0, so only the module's registered
pass-through is used.

**Done when:** the module is that stage alone, under a name that says so, and `tb_pc9821_mount_eject` (the
eject cases become size-0 mounts), `tb_pc9821_atapi`, `tools/check/check_static_stage.py` and the `img_size`
note in `tools/profile/z486_mister.sdc.in` follow.
