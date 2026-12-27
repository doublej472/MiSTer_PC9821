# RTL formatting: one style for src/pc9821 and the top level.

- Status: **WORK**
- Theme: tooling

`src/pc9821/` and `z486_mister.sv` mix indentation widths, alignment styles and `begin`/`end` placement. No
formatter or check enforces a style, so each change follows whatever the file around it does.

**Plan:** pick a formatter that keeps line structure (verible-verilog-format with a pinned config), run it once
per module family as its own commit (no behavioural change: the benches and `tools/equiv/` agree before and
after), fix the line citations it moves (`tools/check/check_line_citations.py`), then add a format check to the
static checks. `sys/`, `src/z486/` and `src/opna/jt*` stay out of scope.

**Done when:** the formatter's check is in the static checks and passes on the whole scope.
