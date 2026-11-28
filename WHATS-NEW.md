# Battle at Antares 0.8.1

Fixes since 0.8.0: a crash when dismissing a leader, space monsters you couldn't fight, trackpad zoom
on Macs and laptops, and build times. The launcher now shows what's new in a release before
updating. It also includes the latest fixes from Orion2 Redone.

You need your own Master of Orion II 1.31 (GOG or Steam). None of the original game's files are in
these downloads.

If you enjoy Battle at Antares, you can support it on [Ko-fi](https://ko-fi.com/crono141).

## New in the launcher

- **What's new:** from this release on, **Update** first shows the new release's notes, with
  **Update now** and **Later**. The first time a new release starts, the launcher shows its notes
  once, as it is showing these.

## Fixed

- **Dismissing a leader crashed the game.** The Leaders panel's DISMISS ran the old Leaders
  screen's code, which wrote into a list that screen creates. From the panel, that list didn't
  exist yet. (#22)
- **Space monsters couldn't be fought.** When your fleet met a monster, such as a space eel, the
  window asking which fleet to attack didn't list the monster, so Cancel was the only choice. Now
  monsters are listed like any empire's fleet. (#19)
- **Trackpads zoom the map and battles.** A two-finger scroll zooms the galaxy map one wheel notch
  at a time, and in battle a two-finger scroll or a pinch zooms the battlefield. Before, neither did
  anything on a MacBook. (#18, #21)
- **Build times in the build list** now count production already put into the colony's current
  build, use the colony's net industry, and no longer add a turn to exact multiples. Each item shows
  how long it takes if built next, so the current item matches the colony pane. (#14)

From Orion2 Redone:

- The **keypad's Enter** works as Enter.
- **Loading a save** keeps the AI's reserved colony targets. Before, they were lost on loading, so a
  loaded game could play out differently from one played without saving.
- **Multiplayer:** a lost connection returns to the main menu, the host is asked what to do when a
  player drops out, and the recovery autosave keeps human empires. Online play is off by default in
  Battle at Antares.
- Help text updates, and updates to the bundled v1.50, v1.50i, VDC and Melee rule sets.

## Updating

**From 0.8.0:** the launcher offers the update itself (**Update** in its title). The Windows
installer, the Windows and Linux archives and the AppImage install it and start again. The Flatpak
and the Mac version open this page instead. Saves, settings and HD packs stay as they are.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Downloads

| File | For |
|---|---|
| `battle-at-antares-0.8.1-windows-x86_64-setup.exe` | **Windows 10 or 11**: installs for your user (no administrator needed). |
| `battle-at-antares-0.8.1-x86_64.AppImage` | **Linux**: one file, `chmod +x` and run. |
| `battle-at-antares-0.8.1-x86_64.flatpak` | **Linux, Flatpak**: `flatpak install --user battle-at-antares-0.8.1-x86_64.flatpak` |
| `battle-at-antares-0.8.1-macos-arm64.dmg` | **macOS 11 or later, Apple Silicon**: experimental and unsigned. The first time, allow it in System Settings > Privacy & Security > Open Anyway. |
| `battle-at-antares-0.8.1-windows-x86_64.zip`, `...-linux-x86_64.tar.gz`, `...-macos-arm64.zip` | The same game as a folder you extract anywhere. Saves and settings stay inside that folder. |
| `battle-at-antares-0.8.1-source.tar.gz` | The source of this build (GPLv3). |

HD art: the packs from the
[battle-at-antares-hd release](https://github.com/Crono141/battle-at-antares-hd/releases) work with
0.8.1 unchanged.

## Thanks

To jtchilders and dafugg for this release's fixes, to the players who reported them, and to the
Orion2 Redone project, whose restoration of the game this is built on.
