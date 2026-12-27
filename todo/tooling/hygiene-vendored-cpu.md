# Release hygiene: is the vendored CPU tree scanned?

- Status: **WORK**
- Theme: tooling

**Settled by the comment and wording rules of `AGENTS.md` and the fork-first rule: option (A).** The four lines
carry owner wording and a date, which tracked text may not. They are cleaned in the fork with its next change
and re-vendored, and the check then covers `src/z486/`.

`todo/tooling/published-tree-hygiene.md` plans a check for dated attributions and owner wording in tracked
text. `src/z486/` is a copy of the fork and can be cleaned only by a fork commit and a re-vendor. What is left
there is four comment lines in `src/z486/tests/programs/`: `cr3_walk_race_fault.asm`, `nw_lock.asm` ("owner
decision"), `pc98_a20_bit20.asm` ("the owner's Xe10") and the date in `sgdt_sidt_store.asm`.

**Options:** (A) scan it, with those four lines cleaned in the fork first; (B) allowlist the tree.

**Done when:** the choice is in that check's allowlist file with its reason, or the fork is clean and the
check covers the tree.
