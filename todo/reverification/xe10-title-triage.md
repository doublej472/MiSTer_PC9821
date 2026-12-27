# Listed title failures whose cause was never seen on a real PC-9821Xe10.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Several rows of `docs/user/compatibility.md` that do not say "works", or say it with a note, rest on the core,
NP2kai or a disassembly. Two such rows turned out to fail on the Xe10 too (Brah - Choushinden's #GP under a V86
memory manager, `docs/dev/title-notes.md`; First Queen's tiles, `todo/cpu/first-queen-prefetch.md`). One run of
each on the Xe10, under the configuration the core's failure was seen under, classes it: the Xe10 fails the same
way (a limit of the game or the machine) or goes on (a core fault).

The hard-disk titles that run unattended carry their Xe10 result in their rows.

**Titles still to run** (kits from `tools/hwprobe/keyscr/mkgamekit.py --tree` for the hard-disk titles, disks written
with `pc98fd` for the floppies; `docs/dev/xe10-linux.md`, "Game runs"):

- **Floppy runs (G2, the owner ejects and resets)**: Daiva Story 7, Gambler Jikochuushinha, Ginga Eiyuu Densetsu,
  Jotunn, Solitaire Royale, Star Cruiser, Wings, Yaksa, Suzaku; Savior on 2DD media.
- **The owner plays (G3)**: Mega lo Mania, Might and Magic V, Olivia's Mystery, Super Battle Skin Panic; then Star
  Cruiser 2, PGA Tour Golf III and Sangokushi V (each needs its disc), Burai Part 2 (Disk 3 inserted late), Zavas
  II (the key tap), Advanced Lord Monarch, Lemmings, Advanced Power Dolls 2. Metajo SP's own FreeDOS(98) boot
  cannot run through dosrun (`todo/reverification/metajo-sp-hdd.md`).

**Rule.** The same symptom at the same point: the row says "..., as on a real PC-9821Xe10." and a "fails" or
"partial" row becomes "not a core bug". The Xe10 goes past the point: the title gets its own item (what the Xe10
shows, the core's symptom from the same kit, the configuration, then a `--dbg-cpu` or `--dbg-fdc` capture at the
stop), and its row says it fails on the core only.

**Done when:** every title above has its Xe10 result in its row, or its own item.
