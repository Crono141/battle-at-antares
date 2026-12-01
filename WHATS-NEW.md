# Battle at Antares 0.9.2

A fix for battles that could freeze, and a choice of where Battle at Antares keeps your files.

You need your own Master of Orion II 1.31 (GOG or Steam). None of the original game's files are in
these downloads.

If you enjoy Battle at Antares, you can support it on [Ko-fi](https://ko-fi.com/crono141).

## Fixed

- **A battle could freeze at its start.** The battle showed, but Wait, Done and End turn stayed
  greyed out, the ships took no orders and AUTO did nothing; only loading a save got out of it.
  It could happen when one battle followed straight after another (a fight with a fleet, then
  one at the planet), or when the game was busy loading art as the battle opened.

## New

- **Choose where your files are kept.** Your saved games, settings, HD art and the copy of the
  Master of Orion II files no longer have to live in the usual folder (on Windows,
  `AppData\Roaming\Battle at Antares`). In the launcher, **Folder** moves them anywhere you like,
  such as another drive, and **Back to the usual place** moves them back. The first-run setup offers
  the same choice before it copies anything ("Keep them somewhere else...").
  - The files are copied first, and the old ones are deleted only once the copy is complete. The
    launcher then closes; start it again.
  - If the folder is on a drive that isn't connected, the launcher says so and offers to try again
    or to use the usual folder, instead of starting over as if it were a new install.
  - Uninstalling never deletes a folder you chose; it tells you where it is.
  - Not in the Flatpak version, which can't write outside its own folders.

## Updating

**From 0.8 or 0.9:** the launcher offers the update itself (**Update** in its title). The Windows
installer, the Windows and Linux archives and the AppImage install it and start again. The Flatpak
and the Mac version open this page instead. Saves, settings and HD packs stay as they are.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Not yet

- **Multiplayer** isn't enabled in the new interface yet. It is the last work before 1.0.
