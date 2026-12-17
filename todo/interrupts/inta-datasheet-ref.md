# The 8259A data sheet behind the INTA bridge's first-INTA rule has no local copy.

- Status: **WORK**
- Theme: interrupts

`src/pc9821/interrupts/pc9821_inta_bridge.sv` cites its first-INTA rule (ISR set and IRR reset
on the first INTA, the vector driven on the second) to the Intel 8259A data sheet's 8086-mode
interrupt sequence, with no copy in the tree's references and no section or page named; the
MAME lines it also cites are the only checkable source. **Done when:** the data sheet is added to
the references the tree keeps (with its licence noted where `NOTICE` needs it), or the comment
names the exact section and page of a public edition, so the citation can be checked.
