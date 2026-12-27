# The first-INTA rule cites the 8259A data sheet without a page.

- Status: **WORK**
- Theme: interrupts

`pc9821_inta_bridge.sv` cites "Intel 8259A data sheet" for its rule (ISR set and IRR reset on the first INTA,
the vector driven on the second). It names no edition, section or page, so the citation cannot be checked. The
MAME lines cited beside it can.

**Done when:** the comment names the section and page of a public edition.
