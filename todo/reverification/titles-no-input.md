# Three titles take no input at their first menu.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Three partial
rows in `docs/user/compatibility.md` report no game start from the first menu, each with its own
detail: Mega lo Mania (the Player Select pointer moves and changes over the names but no pick
registers: left, long and right clicks, Space, Enter, a click on a portrait), Olivia's Mystery
(needs a mouse driver, `VEM486 /U` and `QMOUSE`; its attract loops with no input starting a
game, and the attract itself matches the real machine, 2026-11-08), and Might and Magic V
Darkside of Xeen 256-color (starts no game with S, and its pointer jumps across the screen under
`QMOUSE`). A button or key edge that never reaches the game could be one mouse-button or
keyboard read-back defect, but the rows do not establish it and none was run in NP2kai with the
same image and input (the Super Battle Skin Panic row is the one such comparison on file: NP2kai
stops at the same screen, so it is not a core bug). **Done when:** each runs in NP2kai with the
same image and input and the result is in its row; a title that passes there gets a port trace
of the mouse (bus-mouse ports) or keyboard (0x41/0x43) read-back at the stuck point and a
fail-first bench whose expected values come from NP2kai, otherwise its row says it is not a core
bug.
