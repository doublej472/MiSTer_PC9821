# The Japanese-keyboard Known issue and the Main_MiSTer release.

- Status: **NEEDS RE-VERIFICATION**
- Theme: reverification

`docs/user/troubleshooting.md` ("Known issues") says the Japanese keyboard's ろ key arrives as カナ
in MiSTer release 20261010 and that release 20261203 carries the fix. The core takes ろ as PS/2
set-2 0x51 (`tools/gen/gen_keymap_table.py`, row "JIS `ろ`"; `docs/dev/policies.md`, "The keyboard
translation follows only the key codes of the latest Main_MiSTer release") and カタカナ/ひらがな as
0x13; a release that sends ろ as 0x13 toggles kana. Main_MiSTer commit 3967553 ("input: map KEY_RO to
PS/2 set 2 code 51h", #1364) is the fix and `Release 20261203.` (5aed6c8) contains it by the commit
history; no check of the key itself on that release is recorded, nor whether an earlier release
already carried it. **Test (no Xe10 capture needed):** on MiSTer release 20261203 or newer, boot DOS
and press ろ on a Japanese keyboard (or send Linux KEY_RO=89 with `tools/mister/ztype.py`,
`docs/dev/mister-testing.md`): the guest must show `_` and not toggle kana input. **Done when:** that
check passes and the Known issues line names the first fixed release or is deleted, with `README.md`,
`docs/user/setup.md` and the `tools/mister/ztype.py` KEY_RO comment kept consistent.
