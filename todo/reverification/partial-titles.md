# Titles that stop or take no input, with no NP2kai comparison.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

No NP2kai run with the same image is on record for any of these, so it is unknown whether the core is at
fault. (The same comparison showed that Super Battle Skin Panic stops in NP2kai too.)

**Take no input at the first menu** (listed as partial):

- Mega lo Mania: the pointer moves over the names at Player Select, but clicks, Space and Enter choose
  nothing.
- Olivia's Mystery (needs `VEM486 /U` and `QMOUSE`): the demo loops, as on the real machine, and no input
  starts a game.
- Might and Magic V, 256-colour: S does nothing, and the pointer jumps about under `QMOUSE`. See also
  `todo/capture-pending/mouse-counter-read.md`.

**Test** (copies of the images, a card and NP2kai with the same firmware): the same input on both. Keep
screenshots.

**Done when:** each title has a compatibility row with the NP2kai result. One that passes only in NP2kai has
its own item, with a `--dbg-cpu` capture at the stop, or a trace of the mouse or keyboard (0x41/0x43) reads at
the menu.
