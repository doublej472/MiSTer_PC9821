# The eject half of the mount module has no requester.

- Status: **WORK**
- Theme: storage

The OSD has no Eject entries: Main_MiSTer's own unmount (Backspace in a Mount entry's file list)
sends the size-0 mount event, and it alone clears the name Main shows. `z486_mister.sv` ties
`pc9821_mount_eject`'s `eject_req` to 0, so only the module's registered pass-through of hps_io's
event is in use.
**Done when:** the module is the pass-through stage alone under a name that says so, with
`tb_pc9821_mount_eject` (the eject cases become size-0 host mounts), `tb_pc9821_atapi`,
`tools/check/check_static_stage.py` and the `img_size` note in `tools/profile/z486_mister.sdc.in` following,
and the boot and disk benches pass.
