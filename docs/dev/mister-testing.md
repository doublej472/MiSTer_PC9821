# Testing on a real MiSTer

How to load a test build on a card, drive it, capture what it does, and run the scripted regression.
Everything works over ssh. "The card" is a MiSTer running Main_MiSTer, with its SD card at `/media/fat`.

Read [the rules](#rules-for-testing-on-a-mister) first: a card is often shared, and nothing here may damage the
owner's files.

## Hardware regression

A change to anything the guest can see passes this on a real MiSTer:

```sh
export MISTER_HOST=root@<card>
python3 tools/mister/mister_regress.py --rbf <rbf> --hdd-image <disk>.img          # prints the plan, touches nothing
python3 tools/mister/mister_regress.py --rbf <rbf> --hdd-image <disk>.img --go     # runs it
```

It deploys the RBF under test names, boots a copy of the disk image, drives the guest, checks the screenshots and
removes what it made. Then look at the screenshots yourself. The options are in
[the runner](#the-scripted-regression-runner).

## Connecting

- `MISTER_HOST` is the ssh destination, default `root@MiSTer`. A bare host name gets `root@`.
- `MISTER_PASS` is the password, default `1` (the stock root password, passed through `sshpass`). Set it empty to use
  ssh keys.
- `mister_regress.py` also takes `--host` and `--password`.
- Copy files by hand with `scp -O`: the card's sshd has no sftp, which a modern `scp` uses by default.

## Deploying and loading a core

**A test core**, the normal case:

```sh
MISTER_CORE=PC9821Z486-zreg MISTER_IMG=<path>/<name>-zreg.img tools/mister/mister_load.sh
```

A core name containing `zreg` puts the script in test mode: every file it writes or deletes is zreg-named, and it uses the
pack already on the card. Give it a zreg-named copy of the disk image, or `--no-image`. It takes no card lock: take
`/tmp/zreg.lock` yourself, and delete the zreg files when done.

A shared card holds the owner's main core, its backups and the owner's MGLs. **Never pass `--clean-stale` there**: it
deletes the `PC9821*` cores and MGLs this script did not write.

**Your own card**: `tools/mister/mister_load.sh` without those variables copies `output_files/z486_mister.rbf` to
`/media/fat/_Computer/PC9821Z486.rbf`, checks the local pack against your dumps (`PC98_DUMPS`) and uploads it, writes
`/media/fat/PC9821Z486.mgl`, and loads it.

| option | does |
|---|---|
| `--no-copy` | reload the installed core |
| `--packs-only` | pack and MGL only, without the RBF |
| `--no-image` | no disk entry in the MGL |
| `--fdd0 F`, `--fdd1 F`, `--hdd2 F` | add floppies or a second hard disk |
| `--pack` | replace the pack already on the card (refused in test mode) |
| `--dumps DIR` | where the BIOS dumps are |
| `--skip-pack-check`, `--allow-stale-pack` | skip or override the pack check |
| `--allow-marginal-hdmi` | deploy an RBF the [deploy gate](fitting.md#deploy-gates) refuses |
| `--clean-stale` | delete the old cores and MGLs it lists; in test mode, only zreg-named ones |

**Load the MGL, not the RBF**: the MGL carries the disk and the pack. `tools/mister/run_on_mister.sh load` does it, or:

```
ssh "$MISTER_HOST" 'echo "load_core /media/fat/PC9821Z486.mgl" > /dev/MiSTer_cmd'
```

**Confirm what you deployed.** `tools/mister/run_on_mister.sh state` prints the sha256 of the local RBF and the card's, and
the source hash recorded in the fit. `output_files/` is a copy destination, not a source of truth.

Paths on the card: the MGL's setname is `PC9821`, so its relative paths resolve under `/media/fat/games/PC9821/`, and the
core's settings are in `/media/fat/config/PC9821.CFG`.

Other tools:

- `make deploy` (`tools/mister/deploy_mister.sh`) stages the same files in `mister_deploy/` for a manual copy.
- `tools/mister/mister_packs.sh list|use|stash|prune` manages the pack files on the card. `prune` removes only packs that no
  MGL names, and asks first (`--yes` skips the question).

## Screenshots

```
ssh "$MISTER_HOST" 'echo screenshot > /dev/MiSTer_cmd'
```

writes the core's frame, without the OSD, as a PNG under `/media/fat/screenshots/PC9821/`.

`tools/mister/mister_capture.sh shots TAG COUNT SECS` takes COUNT screenshots SECS apart into `.build/dbglog/TAG-shots/`.
`tools/mister/contact_sheet.py` tiles them into one image.

**No screenshot means the card is wedged, not that the core is black.** Some bitstreams leave the card's HDMI scaler stuck when
they load. Main_MiSTer then takes no screenshot for any core, and the Menu core shows vertical stripes. The fault survives later
core loads. To recover:

1. Clear it: `python3 tools/mister/mister_unwedge.py --go` ([how it works](../../tools/unwedge/README.md)). Otherwise reboot
   over ssh; a MiSTer Pi has needed a power cycle.
2. Confirm that a screenshot of the Menu core works.
3. Only then test again.

To check for a wedge without a screenshot, run this twice:

```
ssh "$MISTER_HOST" 'devmem 0x20000000 32; devmem 0x20000004 32'
```

A healthy scaler reads `0x00010101` first, and the second word changes between runs (a frame counter in byte 5, bits 7-5). A wedged
one reads pixel data, often zeros. The fault follows the RBF: [the load screen](fitting.md#the-load-screen) tests for it.

## HDMI capture

The OSD, the scaler's output and the audio need an HDMI capture card on the test computer.

- **Set `vsync_adjust=2` in the card's MiSTer.ini.** The HDMI output then runs at the core's own rate (56.42 Hz in 400-line
  mode, 59.92 Hz in 480-line mode), so each captured frame is one core frame.
- **Record lossless 4:4:4 RGB.** YUYV, NV12 and MJPEG blur single-pixel detail.
- **Skip the first frames**: they can be black.
- **Check that you are capturing the right card**: put a distinct screen on it first.

## Typing keys and clicking the mouse

Two helpers run on the card and act as a virtual keyboard and mouse. Copy them first
(`scp -O tools/mister/ztype.py tools/mister/zclick.py "$MISTER_HOST":/tmp/`). Each call waits about 1.5 s before its first event,
because earlier ones are lost.

**Keys**: `python3 /tmp/ztype.py 'dir\n'` types a string as the PC-98 keyboard types it.

| in the string | sends |
|---|---|
| `\n`, `~E`, `~C` | Enter, Esc, Ctrl+C |
| `~U` `~D` `~L` `~R` | the arrow keys |
| `~k<code>;` | one Linux key code (`~k28;` = Enter) |
| `~s<code>;` | the same with Shift held |
| `~w<ms>;` | a wait |

- `--layout us|jis` must match the core's OSD Keyboard setting (default `us`). It decides how `@`, `[`, `]` and the YEN key are sent.
- `--hold MS` is how long a key stays down (default 40; past 500 the key repeats). `--gap MS` is the pause after it.
- `--dry` prints the events, and `--list` the character table.
- A game that drops input while it changes screens drops these keys too: wait for the screen first.

**Mouse**: `python3 /tmp/zclick.py --to 320 200` moves to a pixel and clicks.

| option | does |
|---|---|
| `dx dy` | a relative move, in ten steps of `dx//10, dy//10` |
| `--home` | move to the top-left corner first |
| `--to X Y` | `--home`, then move to the pixel |
| `--scale SX SY` | mouse counts per pixel for `--to` (default `1 1`) |
| `--move-only`, `--right`, `--double` | no click, right button, double click |
| `--hold MS`, `--steps N` | button hold (default 120), steps for the move |
| `--dry` | print the events |

The scale depends on the guest's driver and the game. Measure it per title with `--move-only` and a screenshot.

For a new helper: the card is 32-bit ARM, so `struct input_event` is `@llHHi`, 16 bytes. Main_MiSTer silently ignores events of any
other layout.

## The debug UART

The core's debug UART is `/dev/ttyS1` on the card, at 115200 8N1. It carries the `trace` profile's telemetry, or the records of a
[`--dbg-*` build](debug-instruments.md), while the OSD's UART mode is None (the default). Use this tool, which handles the
traps (a second reader splits the stream, a cooked tty mangles bytes):

```
tools/mister/mister_capture.sh run TAG SECONDS        # start, wait, stop, fetch, decode
tools/mister/mister_capture.sh start TAG              # or step by step: kill stale readers, start capturing
tools/mister/mister_capture.sh stop TAG
tools/mister/mister_capture.sh fetch TAG              # copy it to .build/dbglog/TAG.bin
tools/mister/mister_capture.sh decode TAG --summary
tools/mister/mister_capture.sh status                 # who holds the tty; captures on the card
```

`tools/debug/decode_dbglog.py CAPTURE` prints the records. `--summary`, `--bins`, `--hist`, `--trace`, `--snoop-check`,
`--gdcw OUT` and `--fdc` select views.

Never `pkill -f <pattern>`, on the card or here: the pattern matches the shell running it. Kill by PID.

### The `trace` profile's telemetry

`tools/mister/run_on_mister.sh boot [s]` loads the core, waits, captures and decodes; `capture [s]` and `decode FILE` do the parts.
The decoder is `tools/debug/decode_telemetry.py`. Read the fields through it: several are not what their letters suggest.

The byte before each watchdog record's LF says why it was sent. It is the only reliable signal:

| byte | meaning |
|---|---|
| `W` | a memory request is outstanding and nothing has completed for 200 ms: the machine has stopped |
| `S` | no request at all for 200 ms: halted or polling; check `T=`, `A=` and `EIP` before calling it stuck |
| `P` | the 2 s heartbeat; says nothing about progress |

`PRF`'s `MW` and `GFX`'s `DW` count platform cycles, so they mean something only at CPU Speed Full.

## The scripted regression runner

`tools/mister/mister_regress.py` needs `--go` to touch the card. It then takes a lock there (`/tmp/zreg.lock`; an existing one
aborts the run and names its holder), uses only names containing `zreg`, and at the end loads the Menu core and removes every file
it made. The one exception is the card's `PC9821.CFG`, which `speeds` changes, backs up and restores.

Every item first checks that the BIOS booted the hard disk, and fails at once if it did not.

| item | what it does |
|---|---|
| `speeds` | boots at 33, 25 and 16 MHz and measures each speed |
| `keymap` | types keys at the DOS prompt, from the scenarios file |
| `probe` | checks hard disk, floppy and CD files in the guest (`INTEG.COM`) |
| `probe-cda` | the same while CD audio plays; needs `--cd` and MSCDEX |
| `doom`, `th05`, `rusty`, `policenauts`, `flamezap` | start a game from the scenarios file |
| `cpusuite` | runs z486's test programs from DOS, about 1.5 min |
| `boot-loop` | repeated resets through the OSD; not in the default set |
| `crt31k` | the 31 kHz dot-clock switch; not in the default set |

| option | sets |
|---|---|
| `--items a,b` | the items (default: all but `boot-loop` and `crt31k`) |
| `--rbf`, `--hdd-image` | the build and the disk image |
| `--partition`, `--hdd-drive`, `--hdd-under` | the DOS volume, its letter in the guest, and the directory checked |
| `--fdd0`, `--fdd1`, `--cd` | other media (`--cd-layout iso|pcd|raw`, `--cd-drive`) |
| `--pack` | which pack on the card to use |
| `--boot-wait S`, `--boot-check-timeout S`, `--probe-timeout S` | waits |
| `--out DIR` | results (default `.build/mister-regress/<time>`) |
| `--uart` | capture the debug UART too |
| `--lock-wait S` | wait for another run's lock |
| `--keep` | skip the cleanup, for debugging |

**Exit status** is 0 only when every requested item passed. A FAIL, a requested item that ended `SKIP` or `SKIP-FRAME`, or a plan in
which nothing ran exits 1. A plan-only run exits 1 when its plan skips an item.

**A release** runs the default set plus `boot-loop` with `--boot-count 6` or more, on every test card. An `--items` list must name
`speeds` too.

### The boot check

A screenshot cannot tell DOS from a BIOS prompt. So the runner adds a line to the copy's `AUTOEXEC.BAT` that appends a row to
`ZREGBOOT.TXT`, and reads that file back. It must hold exactly one row per boot since the core load; more rows mean the machine
restarted by itself.

On a disk with the SELSYS boot menu, which rewrites `AUTOEXEC.BAT` at every boot, the line also goes into each `REM .BAT` section of
`CONFIG.SYS`. An image where no boot can run the line stops the run before its plan. `--no-boot-check` turns the check off, for a
disk whose shell does not run `AUTOEXEC.BAT`.

### `boot-loop`

Some reset faults fail only some boots. This item loads the core once and resets it through the OSD until `--boot-count N` boots
(default 6, the first load included) have run, with the boot check after each.

It must know where "Reset and close OSD" is in the menu, and check the highlighted row before pressing Enter:

- `--osd-reset-downs N`: the Down presses from the top row. Count them once on an HDMI capture; the number depends on the build.
- `--osd-verify CMD`: a command on this computer that exits 0 only when the row is highlighted, for example a pixel test on a
  captured frame. It gets `ZREG_OSD_ROW`, `ZREG_OSD_DOWNS`, `ZREG_BOOT`, `ZREG_HOST` and `ZREG_OUT`. If it fails, Enter is not pressed
  and the item fails.
- `--osd-verify counted`: for a card with no capture. It records that the count was checked on a capture earlier, for this same RBF.

Without both options the item is a SKIP.

### `speeds`

A speed below Full gates the CPU's clock, which a Full-speed run never exercises. A fit whose clock-gate route is too long boots at
Full and stays black at every lower speed ([`clock-domains.md`](clock-domains.md), "The enable into the clock-control block"). No other
item sees that.

For each setting in `--speeds` (list positions, default `1,2,3` = 33, 25 and 16 MHz; at least two), the item writes it into the card's
`PC9821.CFG`, loads the core, checks the boot and runs `SPEED.COM` in the guest. It passes when every capture is complete, the speeds are
in the right order, and each is within 10% of its nominal ratio to the fastest.

### `cpusuite`

It passes only if every program passes on every pass. `--cpusuite-passes N` loops the programs, as a CPU stress test;
`--cpusuite-timeout S` bounds the run.

The programs come from the tree you start the runner in. Test a core with a new z486 from that lane's own worktree: another tree's
programs carry the previous CPU's expectations, and fail.

### Game items

`--scenarios FILE` gives each game its commands; copy the shape from `tools/mister/regress_scenarios.example.json`. A step argument
beginning with `?` is a command not yet supplied: the item is skipped, never passed.

An item passes when the screen is not frozen or black and a known frame is reached. The known frames are reference PNGs in
`--refs DIR`:

- Record them with `--record-refs` from a build known to work. They are game output: never commit them.
- Any shot inside the frame's `not_before_s`..`until_s` window may match. A `dense` window takes a shot every `every_s` seconds, to
  catch a short frame.

## Game test sets

- **The extended set** is every title in [`user/compatibility.md`](../user/compatibility.md). Each was run on hardware and judged by eye.
  Run it again in an occasional sweep, or when a change touches what it exercises. A new title joins on its first run.
- **The release sample** is about 30 of them, listed with their setup in [`game-sample.md`](game-sample.md). It covers hard disk, CD and
  floppy, the mouse-driven and CD-audio titles, a 256-colour title, the titles a recent change could affect, every open lead, and
  Windows 95.

Every run keeps all its screenshots, a contact sheet and a thumbnail per title for review.

**The gallery picture diff** finds the gallery titles whose picture changed between two captured runs of the same recipes,
so only those are re-recorded. `tools/mister/gallery_diff.py scenario` rebuilds each take's recipe from a run's `run.txt`;
`extract` (recordings) and `ingest` (captured stills) reduce each run to the core's own pixels at two frames a second;
`compare` matches every frame against the other run's best frame within a few seconds, after a per-device level table and
an alignment, and writes a ranked list, side-by-side pictures and an HTML report. Each differing title is then judged by
eye as a fix or a regression. The usage is in the script's header.

## Several MiSTers

Runs against two cards can overlap: each tool takes its card from `MISTER_HOST` or `--host` and keeps separate local results. A fresh
card works; missing directories are handled. Only a lock's holder ever cleans up.

## Rules for testing on a MiSTer

**Protect the card**

- **Test on copies.** Never boot or edit an original disk image, or any image you did not create, the ones on the card included. Deploy a
  test RBF under a zreg name, boot a zreg-named copy, and let the guest write to the copy.
- **Clean up afterwards**: delete every test RBF, MGL, image copy and screenshot you created.
- **Restore any configuration you change**: `PC9821.CFG`, the MGLs, the pack in use. Never change the card's `MiSTer.ini`.
- **A MiSTer is a shared device.** Take the runner's lock, or check for one, before driving it. Never leave a UART reader running.
- **Verify the highlighted OSD row before every Enter**, on an HDMI capture: a screenshot does not show the OSD. A key sequence counted on a
  capture can be reused on the same RBF, recorded as such (`--osd-verify counted`).

**Trust the result**

- **Look at the screenshots.** The runner cannot see ghosting, wrong colours, a missing layer or a timing difference. Report a result only after
  viewing the contact sheet and full-size key frames against the same shots of a known-good build.
- **A wedged scaler is not a test result.** `only 0 screenshots came back` means "clear and re-test", never "the core is black"
  ([Screenshots](#screenshots)).
- **A single boot can miss a reset-state fault.** Check a change to anything the BIOS reads (ports, DIP/SETUP values, reset state) over several
  boots, with `boot-loop`.
- **Blame timing margin only with proof**: a timing-met build of the same source at a lower clock must fail to reproduce the failure over several
  runs.
- **Test on more than one board type.** Margin differs between boards and SDRAM modules. A deploy candidate passes the load screen and the
  regression on every test card.
- **A change that flips a preset default** runs the full gate, `check_lint` included: the default build then compiles code the gates never saw.
