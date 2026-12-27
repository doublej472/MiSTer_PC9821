# A hard-disk card with its own option ROM (design B), and the game-library disk on it.

- Status: **WORK**
- Theme: storage

A feature: a hard disk the BIOS boots through a card's own ROM, so that a second disk image (a game library)
can sit beside the IDE disk. The design, the plan, the INT 1Bh capture it needs from a real SCSI card and the
closing conditions are in `docs/dev/scsi-bios-card.md`, section 7, "Roadmap".

**Done when:** that section's closing conditions are met.
