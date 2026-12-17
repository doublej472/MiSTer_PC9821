# Partial titles whose cause is not established.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

Three hard-disk titles stop early and `docs/user/compatibility.md` does not list them: A Ressha de
Ikou III HD, The Atlas HD and Big Honour (Artdink; images
`A Ressha de Ikou III HD - Hard Disk Only.hdi`, `The Atlas HD - Hard Disk Only.hdi`,
`Big Honour.hdi` beside their `.hdm` disks). Each shows a garbled first line, then 'not enough
memory' or a return to the prompt; the retry with HIMEM and DOS=HIGH has no recorded result.
The Atlas
II and A Ressha de Ikou IV (same publisher, HDD images) work, so the first suspects are the
HD-only editions' memory need (EMS or HIMEM, as Sangokushi V's row, which needs VEM486 +
VEMEMM.SYS) and a CONFIG.SYS the image does not ship. No cause is known; no NP2kai run is
recorded. **Done when:** each of the three is run, from a copy of the image, (a) as shipped, (b)
with `DEVICE=A:\DOS\HIMEM.SYS` and `DOS=HIGH` (the CONFIG.SYS shape in
`docs/user/dos-windows.md`), (c) with VEM486 + VEMEMM.SYS (EMS), on a card and in NP2kai with
the same image and firmware, and screenshots are kept. Each gets a compatibility row (works /
works with notes naming the setup / partial with the NP2kai result). A title that passes in
NP2kai and fails on the core gets a `--dbg-cpu` capture at the stop (what the text line and the
memory check read; compare the memory size the BIOS reports, `docs/probes/`) and its own item; a
title that fails in NP2kai too is recorded as not a core bug.
