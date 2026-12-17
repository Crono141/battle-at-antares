# Godot smoke test

`godot_smoke.sh` runs the native interface's smoke steps: `--smoke` in
`frontend/godot/project/packages/antares-ui/frontend.gd`. It starts the Godot
build on a hidden display, loads a save, and walks the panels, the build list,
a design, saving and loading, and the end of a turn. It stops as soon as the
result is known. The full run takes about two minutes. A run with step flags
(for example `--colonies --planets`) takes well under one.

It needs the original game files, so it can't run in CI. Run it by hand before
a pull request that changes the interface.

## Setup

1. Build the GDExtension: `cmake --build --preset linux-godot`.
2. Get Godot 4.7.2, the version the releases are built with. Put it on PATH as
   `godot`, or set `GODOT` to its path.
3. Make a scratch folder and copy the original game's files into it (1.31, for
   example a GOG install; only the `.LBX` files are needed). Don't use your
   installed game: each run copies this repository's `data/` into the folder
   and writes `data/profiles/smoke.cfg` and `smoke-hd.cfg` there.
4. Install a display server: `kwin_wayland` with `Xwayland`, or `Xvfb`.

## Running

```sh
export GODOT=~/bin/Godot_v4.7.2-stable_linux.x86_64
export ANTARES_GAME_DIR=~/antares-smoke-game
tests/smoke/godot_smoke.sh 5 /tmp/shots                        # the full smoke
tests/smoke/godot_smoke.sh 5 /tmp/shots --colonies --planets   # some steps
THEMES="antares-ui-chrome antares-ui-glass" tests/smoke/godot_smoke.sh 5 /tmp/shots --planets
```

The first argument is the save slot to load (`none` starts on the title
screen). The second is a folder for screenshots and the log (`smoke.log`, or
`<theme>.log` with `THEMES`). Exit status 0 means the run passed. A failure
prints `smoke: FAILED` and the reason in the log.

The steps are the `--` flags `frontend.gd` reads from
`OS.get_cmdline_user_args()`. With no flags, the full smoke runs. An unknown
flag also runs the full smoke, but under the 90 s limit for step runs, so it
fails by timeout.

Other settings:

- `SMOKE_HD=1` enables the `antares-hd` pack, which must be in the scratch
  folder's `data/mods`. Art changes should be checked with and without it.
- `SMOKE_PROFILE=<name>` uses `data/profiles/<name>.cfg` from the scratch
  folder instead.
- `SMOKE_TIMEOUT` (seconds) overrides the time limit. It is 180 for the full
  smoke and 90 with step flags. `--combat` needs about 300.
- `SMOKE_DISPLAY` picks another X display number (default 77), for a second
  run at the same time.
- `ANTARES_SRC` tests another checkout, for example a worktree.

## The saves

`saves/SAVE5.GAM` is a single-player game the steps are written against. For
example, its colony Justa I has a building already queued, and the build-list
step checks both directions. `saves/SAVE10.GAM` is a network game's autosave.
The full smoke ends a turn, which autosaves into slot 10, and its Save step
writes slot 5. So each run copies both saves into the scratch folder first.
Afterwards it puts back whatever was in those slots before, or removes the
saves if there was nothing.

Both are saves made in Battle at Antares, not files from the original game.
Like any save, they contain the names of stars, races and leaders that the game
gave them.

If a change to the game or the save format makes the steps fail on these saves,
replace them with new saves made the same way, and say so in the pull request.
