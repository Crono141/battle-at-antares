# Battle at Antares 0.9.1

Fixes for 0.9: tech tree browsing is back, mods' own pictures follow the launcher's load order,
mods that hide race reports or switch off combat scanning work again in the new interface, and
the build list keeps up with sales, purchases and new designs.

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

- **The build list keeps up** while it is open beside the colony: a building you sell is offered
  again at once, AUTO DESIGN's new designs appear at once, and a ship already in the list shows its
  details on hover, as in the choices. (#25, #29, #26)
- **Buying with the build list open.** A bought item stays first in the list, and taking the
  purchase back frees it again. While the open list has moved another item first, BUY waits until
  you press OK, so it always pays for the item the list shows first. (#28)
- **Trading techs:** right-clicking a tech in a diplomacy exchange shows its help, as in the
  original. Before, it cancelled. (#23)
- The system pane and the Leaders panel stay current when a change is made elsewhere while they
  are open. (#30)
- **Windows crash reports:** a crash now leaves a crash dump in `crashes\` beside the `logs\`
  folder, in the installed game too, and also when the game stops on an internal error. If the
  game crashes, attach the newest file from there to your report. (#27)

## Updating

**From 0.8 or 0.9.0:** the launcher offers the update itself (**Update** in its title). The
Windows installer, the Windows and Linux archives and the AppImage install it and start again. The
Flatpak and the Mac version open this page instead. Saves, settings and HD packs stay as they are.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Thanks

To dafugg for this release's build list, diplomacy and crash dump fixes.

## Not yet

- **Multiplayer** isn't enabled in the new interface yet. It is the last work before 1.0.
