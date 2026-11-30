# Battle at Antares 0.9.1

Fixes for mods in 0.9: tech tree browsing is back, mods' own pictures follow the launcher's load
order, and mods that hide spy reports or switch off combat scanning work again in the new
interface.

You need your own Master of Orion II 1.31 (GOG or Steam). None of the original game's files are in
these downloads.

If you enjoy Battle at Antares, you can support it on [Ko-fi](https://ko-fi.com/crono141).

## Fixed

- **Browsing the tech tree.** As in the original, you can look ahead in a research area: in the
  research drop-down, click an area's name to list the fields still to come, with their costs and
  what each one gives. 0.9 had lost this. Mods with a hidden tech tree, such as Hidden Tech Tree,
  turn it off again.
- **Load order in the launcher.** Packages load from the top of the list down, and a package lower
  in the list wins over one above it where both change the same thing. The launcher used to say
  the opposite; the game always worked this way. New packages are added at the bottom; use the
  arrows or drag a name to change the order.
- **Mods' own pictures and the HD art.** Where a mod replaces a picture that an HD pack also
  improves, the one lower in the list now shows, in the new interface and in the original screens,
  and a loaded game keeps that order. Before, the HD art always showed. **If you added an HD pack
  after a mod, the HD pack is lower and wins:** move the mod below it to see the mod's pictures.
- **Race reports.** Mods that turn off reports on other races, such as Improved Multiplayer and
  VDC, hide the Races panel's REPORT tab again.
- **Combat scanning.** Rules that switch off scanning in battle grey out SCAN, as the original did.

## Updating

**From 0.8 or 0.9.0:** the launcher offers the update itself (**Update** in its title). The
Windows installer, the Windows and Linux archives and the AppImage install it and start again. The
Flatpak and the Mac version open this page instead. Saves, settings and HD packs stay as they are.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Not yet

- **Multiplayer** isn't enabled in the new interface yet. It is the last work before 1.0.
