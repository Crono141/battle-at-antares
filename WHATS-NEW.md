# Battle at Antares 1.0.0

Multiplayer in the new interface. Network and hotseat games now play on the same galaxy map,
panels and battles as single player, and online games find Orion2 Redone players too. With this,
every part of Master of Orion II runs in the new interface.

You need your own Master of Orion II 1.31 (GOG or Steam). None of the original game's files are in
these downloads.

If you enjoy Battle at Antares, you can support it on [Ko-fi](https://ko-fi.com/crono141).

## Multiplayer

- **Online, LAN and hotseat games in the new interface:** hosting, joining, the race pick (custom
  races too), loading a saved network game and picking your empire, all as native screens.
- **The next-turn wait** shows every player with their status (turn ended, in combat, in a
  meeting...) and a chat on the side. While you wait there are pastimes: **Iso Snake**, and
  **Battle to Orion**, a shoot-'em-up, also on the title screen under **PASTIMES**.
- **Chat** between turns and during the turn, in conversations with one player or several.
- **Battles between players** in the new battle view, and **meetings with another player** in the
  native diplomacy room, with its music and a chat.
- **Hotseat:** each player keeps their own view of the galaxy.
- **Online play is on by default.** New installs use the community router that Orion2 Redone uses,
  so Battle at Antares and Redone players see each other's games with no setup.
- **Cross-play:** Battle at Antares can host or join a game with players on the classic interface
  (Battle at Antares' `antares`, or a current Orion2 Redone build), as long as everyone has the
  same rules. Battle at Antares now starts new players on **Basic** rules, as Redone does, so new
  players of both can meet.

## Also new

- **New defaults for new players:** full screen, Basic rules, and any HD art packs you have
  installed switched on (once: a pack you switch off stays off). Your own settings are kept.
- **Galaxy fleet icons** show the fleet's lead ship with its ship count and leader star.
- **Battles:** aim lines show which weapons can fire at the target and say why the others can't;
  each weapon's modifications are listed; hovering a missile or fighter stack shows its card.
- **Panels:** the Colonies and Planets panels open on the system you were looking at and follow
  the previous/next colony buttons; VIEW COLONY is remembered; spies can't be lost by moving too
  many.
- **New icons** on every platform.

## Fixed

- A second colony base at the same star can be ordered in the same turn.
- Rules fixes from Orion2 Redone: score modifiers kept after a government change, reserved ship
  slots, Auto boarding, surrender and at-war farewells in network games.

## Known issues

- **A battle against a space amoeba can stall after you retreat.** The amoeba's turn comes but it
  never acts. Seen twice in network games and not reproduced since. *Workaround:* save and reload.
- **Chat with classic-interface and Redone players is limited.** They see chat lines only on their
  next-turn wait and can't send during the turn; inside a meeting with them only the original
  meeting chat shows.
- **The waiting room's statuses** (in combat, awaiting combat...) are exchanged only between Battle
  at Antares players; a Redone player's row shows only playing or turn ended.
- **Classic-interface players get combat and bombing questions over their waiting room**, and the
  turn waits until they answer them, as in the original.
- **Loading a network game on the classic interface:** the joiner's empire can look claimed before
  it is, and the host's START does nothing. *Workaround:* the joiner clicks their empire's line.

## Updating

**From 0.8 or 0.9:** the launcher offers the update itself (**Update** in its title). The Windows
installer, the Windows and Linux archives and the AppImage install it and start again. The Flatpak
and the Mac version open this page instead. Saves, settings and HD packs stay as they are; 0.9
saves load in 1.0.

**Online play after updating:** the first time the 1.0 launcher starts, it adds the community
router to your settings, unless you already set a router of your own. Nothing else in your
settings is changed. To use another router, change it in the launcher, under **Settings > Common
> Multiplayer**.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Thanks

To dafugg for the fleet icons, the battle aiming and weapon tables, and many panel fixes; and to
the Orion2 Redone project (Serge Koval, Rocco and others) for the rules fixes, the multiplayer
fixes that make cross-play work, and the community router.
