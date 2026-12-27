# Comments: trim the RTL to cited external facts.

- Status: **WORK**
- Theme: tooling

The rule (`docs/dev/policies.md`): comments carry only external facts, cited and short. Many modules still hold
long design narration, history and restated code. Reviews keep finding it file by file.

**Plan:** go module family by module family; keep a comment only if it cites a reference or states a fact the
code cannot show; move design explanation that matters to the family's `docs/dev/` page. Comment-only commits,
checked with `tools/check/check_line_citations.py` and an unchanged Quartus map.

**Done when:** every file under `src/pc9821/` and the top level has been through one pass.
