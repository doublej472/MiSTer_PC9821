# The Japanese-keyboard Known issue and the Main_MiSTer release.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

`docs/user/troubleshooting.md` says the ろ key switches kana in MiSTer release 20261010 and that 20261203 has
the fix. The core takes ろ as PS/2 set-2 51 and カタカナ/ひらがな as 13 (`tools/gen/gen_keymap_table.py`); a release
that sends ろ as 13 toggles kana. Main_MiSTer commit 3967553 (#1364) is the fix and `Release 20261203.`
(5aed6c8) contains it by history. Nobody has recorded a press of the key on that release, or whether an
earlier one had the fix.

**Test** (a MiSTer, no Xe10): on release 20261203 or newer, at the DOS prompt, press ろ on a Japanese keyboard,
or send KEY_RO (89) with `tools/mister/ztype.py`. The guest must show `_` and not toggle kana.

**Done when:** the check passes and the Known issues line names the first fixed release or is deleted, with
`README.md`, `docs/user/setup.md` and the KEY_RO comment in `ztype.py` consistent.
