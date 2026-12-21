#!/usr/bin/env bash
# Runs the Godot build's smoke steps (frontend.gd, `--smoke`) on a hidden display and stops as soon
# as the result is known: a script error stops it at once, and after the result line (`end_marks`
# below) it waits a few seconds for a clean exit and then ends the process (Godot sometimes hangs
# on exit under a virtual X server). Exit status 0 = passed. See README.md beside this file.
#
#   tests/smoke/godot_smoke.sh SAVE SHOTS_DIR [smoke flags...]
#       e.g. tests/smoke/godot_smoke.sh 5 /tmp/shots                  (the full smoke)
#            tests/smoke/godot_smoke.sh 5 /tmp/shots --colonies --planets
#   THEMES="antares-ui-chrome antares-ui-glass" tests/smoke/godot_smoke.sh 5 /tmp/shots --planets
#       (one run per theme, in parallel, each on its own display; shots in SHOTS_DIR/<theme>)
#
# Needs:
#   ANTARES_GAME_DIR  a scratch folder holding a copy of the original game files (1.31). The run
#                     copies this repository's data/ into it and writes data/profiles/smoke*.cfg.
#   GODOT             the Godot 4.7 editor binary (default: `godot` on PATH).
#   the GDExtension built: cmake --build --preset linux-godot
#   a display server: kwin_wayland and Xwayland, or Xvfb.
# Optional:
#   SMOKE_HD=1        enable the antares-hd pack (it must be in ANTARES_GAME_DIR/data/mods).
#   SMOKE_PROFILE     another profile in ANTARES_GAME_DIR/data/profiles instead of smoke(-hd).
#   SMOKE_TIMEOUT, SMOKE_GRACE, SMOKE_DISPLAY, ANTARES_SRC: see below.
#
# The saves in saves/ are copied into SAVE5 and SAVE10 for every run, and the folder's own SAVE5
# and SAVE10 are put back afterwards: the full smoke ends a turn (autosave to SAVE10) and its Save
# step writes slot 5, and a run starting from the last run's saves drifts until a check fails.
#
# --disable-vsync: under the virtual display a frame waited on a vsync that hardly came (about
# 1.5 s a frame); a colonies run went from 128 s to 15 s.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
if (( $# < 2 )); then
    sed -n '7,11p' "$0" >&2
    exit 2
fi
save=$1; shots=$2; shift 2
# SAVE "none": no save loaded, the game starts on its title screen (--title-cold).
if [[ $save == none ]]; then load_args=""; else load_args="-load-save $save"; fi
# ANTARES_SRC: another checkout (a worktree) to test instead of this one.
src="${ANTARES_SRC:-$(cd "$here/../.." && pwd)}"
project="$src/frontend/godot/project"
godot="${GODOT:-$(command -v godot || true)}"
game="${ANTARES_GAME_DIR:-}"

fail() { echo "godot_smoke: $*" >&2; exit 2; }
[[ -n "$godot" && -x "$godot" ]] || fail "set GODOT to the Godot 4.7 binary (no godot on PATH)"
[[ -n "$game" ]] || fail "set ANTARES_GAME_DIR to a scratch folder with the original game files"
compgen -G "$game/[Dd][Ii][Pp][Ll][Oo][Mm][Aa][Tt].[Ll][Bb][Xx]" >/dev/null ||
    fail "$game has no DIPLOMAT.LBX: copy the original game files (1.31) into it"
[[ -f "$project/bin/libantares.so" ]] || fail "no $project/bin/libantares.so: cmake --build --preset linux-godot"

# The full run takes about 125 s; a run with step flags well under a minute.
if [[ -n "${SMOKE_TIMEOUT:-}" ]]; then timeout_s=$SMOKE_TIMEOUT
elif (( $# > 0 )); then timeout_s=90
else timeout_s=180; fi
grace_s=${SMOKE_GRACE:-5}
# The end of a run: the panel steps' last line, the full smoke's quit, or the game thread ending.
end_marks="smoke: FAILED|smoke: panels OK|smoke: title-cold OK|smoke: hotseat OK|smoke: hotseat-battle OK|smoke: hotseat-diplomacy OK|smoke: net-join OK|smoke: net-host OK|smoke: battle-save OK|smoke: net-battle OK|smoke: pastime OK|smoke: shmup OK|smoke: asked the game to quit|game thread exit requested"

# The game's data (base config, overrides, the rule mods) from this checkout, and the profiles.
mkdir -p "$game/data/profiles"
cp -r "$src/data/." "$game/data/"
smoke_cfg='include ../antares.cfg;
interface fullscreen = false;
interface legacy_ui = false;
enable antares-ui-glass;
enable antares-ui-chrome;
enable battle-to-orion;'
printf '%s\n' "$smoke_cfg" > "$game/data/profiles/smoke.cfg"
printf '%s\nenable antares-hd;\n' "$smoke_cfg" > "$game/data/profiles/smoke-hd.cfg"
if [[ -n "${SMOKE_PROFILE:-}" ]]; then profile=$SMOKE_PROFILE
elif [[ "${SMOKE_HD:-0}" == 1 ]]; then profile=smoke-hd
else profile=smoke; fi

# An exported antares-ui zip in the game folder would hide the project's files (the interface is
# built in; the project's own files are the ones tested).
rm -rf "$game/data/mods/antares-ui/godot"

# The project's other packages (themes, pastimes) run from its own files too, but the game
# enables only packages it finds in data/mods: keep each one's manifest, config and README there.
for pkg in "$project"/packages/*/; do
    id=$(basename "$pkg")
    [[ "$id" == antares-ui || ! -f "$pkg/mod.json5" ]] && continue
    mkdir -p "$game/data/mods/$id/config"
    cp "$pkg/mod.json5" "$game/data/mods/$id/"
    [[ -f "$pkg/README.md" ]] && cp "$pkg/README.md" "$game/data/mods/$id/"
    [[ -f "$pkg/config/main.cfg" ]] && cp "$pkg/config/main.cfg" "$game/data/mods/$id/config/"
done

# The test saves in, the folder's own back afterwards.
keep_dir=$(mktemp -d)
for slot in SAVE10 SAVE5; do
    [[ -f "$game/$slot.GAM" ]] && cp -p "$game/$slot.GAM" "$keep_dir/"
    cp "$here/saves/$slot.GAM" "$game/$slot.GAM"
done
restore() {
    for slot in SAVE10 SAVE5; do
        if [[ -f "$keep_dir/$slot.GAM" ]]; then cp -p "$keep_dir/$slot.GAM" "$game/"; else rm -f "$game/$slot.GAM"; fi
    done
    rm -rf "$keep_dir"
}
trap restore EXIT

# One X display per parallel run (:77, :78, ...): Xwayland on a private kwin_wayland, or Xvfb.
ensure_display() { # $1: display number
    [[ -S "/tmp/.X11-unix/X$1" ]] && return
    if command -v kwin_wayland >/dev/null && command -v Xwayland >/dev/null; then
        local socket=wayland-antares-smoke
        if [[ ! -S "$XDG_RUNTIME_DIR/$socket" ]]; then
            setsid kwin_wayland --virtual --socket "$socket" --width 1920 --height 1080 >/dev/null 2>&1 < /dev/null &
            for _ in $(seq 50); do [[ -S "$XDG_RUNTIME_DIR/$socket" ]] && break; sleep 0.1; done
        fi
        WAYLAND_DISPLAY=$socket setsid Xwayland ":$1" -geometry 1920x1080 -noreset >/dev/null 2>&1 < /dev/null &
    elif command -v Xvfb >/dev/null; then
        setsid Xvfb ":$1" -screen 0 1920x1080x24 -nolisten tcp >/dev/null 2>&1 < /dev/null &
    else
        fail "no display server: install kwin_wayland and Xwayland, or Xvfb"
    fi
    for _ in $(seq 50); do [[ -S "/tmp/.X11-unix/X$1" ]] && break; sleep 0.1; done
}

# One run: $1 display, $2 shots dir, $3 log, $4.. extra user args. Returns 0 on a pass.
run_one() {
    local display=$1 dir=$2 log=$3; shift 3
    mkdir -p "$dir"
    DISPLAY=":$display" ANTARES_GAME_DIR="$game" SDL_AUDIO_DRIVER=dummy \
        timeout -k 5 $(( timeout_s + 20 )) stdbuf -oL -eL "$godot" --display-driver x11 --disable-vsync ${GODOT_ARGS:-} --path "$project" -skip-intro -config "profiles/$profile.cfg" $load_args \
        -- --smoke --native --shots="$dir" "$@" > "$log" 2>&1 &
    local pid=$! start=$SECONDS done_at=-1 result=1 timed_out=0
    while kill -0 "$pid" 2>/dev/null; do
        # Remembered here, not only in the log: Godot writes the log at its own offset, so its
        # shutdown lines overwrote a "timeout" line appended to it.
        if (( SECONDS - start > timeout_s )); then timed_out=1; break; fi
        if grep -qE "SCRIPT ERROR|SHADER ERROR" "$log"; then result=1; break; fi
        if (( done_at < 0 )) && grep -qE "$end_marks" "$log"; then
            done_at=$SECONDS
        fi
        if (( done_at >= 0 && SECONDS - done_at >= grace_s )); then break; fi
        sleep 0.25
    done
    # The game itself too; `timeout` above is the backstop.
    kill "$pid" 2>/dev/null; sleep 0.3; kill -9 "$pid" 2>/dev/null
    pkill -9 -P "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    if (( timed_out )); then
        echo "timeout after ${timeout_s} s" >> "$log"
    elif ! grep -qE "SCRIPT ERROR|SHADER ERROR|smoke: FAILED|^timeout$" "$log" && grep -qE "$end_marks" "$log"; then
        result=0
    fi
    echo "$(basename "$dir"): $([[ $result == 0 ]] && echo passed || echo FAILED) in $(( SECONDS - start )) s (log $log)"
    return $result
}

mkdir -p "$shots"
if [[ -n "${THEMES:-}" ]]; then
    display=${SMOKE_DISPLAY:-77}; pids=()
    for theme in $THEMES; do
        ensure_display $display
        run_one $display "$shots/$theme" "$shots/$theme.log" --theme="$theme" "$@" &
        pids+=($!); display=$((display + 1))
    done
    status=0
    for pid in "${pids[@]}"; do wait "$pid" || status=1; done
    exit $status
fi
# SMOKE_DISPLAY: another X display for a second run at the same time (the default is 77).
ensure_display "${SMOKE_DISPLAY:-77}"
run_one "${SMOKE_DISPLAY:-77}" "$shots" "$shots/smoke.log" "$@"
