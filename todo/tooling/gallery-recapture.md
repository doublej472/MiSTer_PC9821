# Re-capture the gallery on the release candidate and diff it against the last re-record.

- Status: **WORK**
- Theme: tooling

`tools/mister/gallery_diff.py` (`docs/dev/mister-testing.md`, "The gallery picture diff") finds the gallery
titles whose picture changed, so only those are re-recorded. The working set lives in `<build-dir>/gallery-diff/`:
`PROCEDURE.txt` (the procedure and its validation), `go.sh`, the scenarios `scenario-newest.txt` (355 takes, about
23 h) and `scenario-all.txt`. The old set is extracted (`go.sh old`, `sets/old-1214`).

Owed: a release-candidate fit that passes the deploy gates (`docs/dev/fitting.md`), then `go.sh dry` and
`go.sh capture <rc> <rbf>` (about 25 h on one card), then `go.sh diff <rc>`.

**Done when:** the diff report of the release candidate exists, each flagged title is judged by eye as a fix or
a regression (a regression gets its own item), and the titles in its `rerecord.txt` are re-recorded.
