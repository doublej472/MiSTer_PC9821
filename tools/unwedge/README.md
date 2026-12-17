# Clearing a wedged scaler port without a reboot

A wedged card (see [`docs/dev/mister-testing.md`](../../docs/dev/mister-testing.md#screenshots)) has its
scaler's HPS f2sdram port (port 0, 128-bit, the framework's `vbuf_*` wires) storing every write
burst D 16-byte beats out of step: the port holds write commands that are owed D more data beats
than it took. That state lives in the HPS SDRAM controller, not in the FPGA, so loading another
core (Menu included) does not clear it. `tools/mister/mister_unwedge.py` clears it with the card running.

## Build the unwedge core

```
python3 tools/unwedge/build_unwedge.py            # -> .build/unwedge-core/output_files/unwedge.rbf
python3 tools/unwedge/build_unwedge.py --check    # the sys_top.v edits still apply (no Quartus)
```

The core is the repository's `sys/` with the scaler compiled out (`MISTER_DEBUG_NOHDMI`) and
`uwprobe.v` driving the scaler's port instead. `sys/` stays untouched: the build copies it into
`.build/unwedge-core/` and edits the copy, and each edit checks the exact text it replaces.
`uwprobe.v` reads its commands from a mailbox in the scaler's reserved DDR (byte `0x20300000`)
through f2sdram port 1, which the copy takes from the (unused) core DDRAM port. The emu
(`unwedge_emu.sv`) only answers Main_MiSTer. The build takes about 5 minutes in the Quartus
container `tools/build.py` uses.

## Run it

```
python3 tools/mister/mister_unwedge.py --host root@<card> --go     # --final <core or MGL>, default Menu
```

The tool takes the card's zreg lock, copies the core to `_Computer/zreg-unwedge.rbf`, loads it,
moves D to 0, loads `--final` and checks that its scaler header is back at `0x20000000` with a
moving frame counter (the load loop's onset check). It removes the copy and releases the lock in a
`finally` block. Exit 0 means the port is in step and the final core's header is healthy. A run
takes about 30 s.

Each round measures D: the core writes a 16-beat burst of numbered beats, and the tool reads
through a read-only `/dev/mem` map where they landed (beat b lands at the burst address + b - D).
Then it moves D:

- **down:** the core streams single-beat writes while the HPS pulses the port's command-port reset
  (`fpgaportrst` bit 8). Each pulse drops queued commands, so D falls by a few beats and can go
  below 0;
- **up, one beat each:** with the port's write-data ports held in reset (`fpgaportrst` bits 4-5),
  each single-beat write leaves a command that has no data.

It stops when D reads 0 twice and a read on the port returns data. A wedged port does not accept
reads.

The only HPS register the tool writes is the SDRAM controller's `fpgaportrst` (`0xFFC25080`;
Main_MiSTer writes it on every core load, `fpga_io.cpp` `do_bridge`). It writes only `0x3EFF`,
`0x3FCF` and `0x3FFF`, and leaves it at `0x3FFF`. Releasing every port (`0` then `0x3FFF`) does
not clear a wedge, and neither does holding any subset of the ports. The tool changes no DDR
timing, configuration or protection register.
