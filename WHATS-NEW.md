# Battle at Antares 1.1.0

A new look for the galaxy, cloaked and teleporting ships in battle drawn as in the original, a
battle that could freeze on Auto fixed, and many panel improvements from dafugg.

You need your own Master of Orion II 1.31 (GOG or Steam). None of the original game's files are in
these downloads.

If you enjoy Battle at Antares, you can support it on [Ko-fi](https://ko-fi.com/crono141).

## Galaxy

- **Rendered galaxy:** stars, black holes, planets, nebulae and orbits are drawn by the graphics
  card, so they stay sharp at any zoom and move: stars with coronas, black holes that bend the map
  behind them, turning planets for each climate, drifting asteroid belts. Planets are drawn the
  same way in the planet lists, the system pane, battles, the Leaders panel and the bombard window.
  **Options > GALAXY LOOK** switches back to the original art.
- **Bombing** shows fireballs.
- **Hovering a planet's row** in the system pane marks it on the map.
- **Selecting a battle:** click the planet or a fleet on the map to pick it; hovering one lights
  its row.

## Battles

- **Cloaked ships:** the shimmer over a cloaked hull no longer repeats, and your own cloaked ships
  are a little brighter than the enemy's.
- **Phased-out ships** show as an outline during your turn, as in the original, and not at all
  during the enemy's. An enemy that phases out on its own turn leaves no trace: no camera move, map
  dot, initiative chip or hover.
- **Teleporting ships** fade out where they were and form where they arrive, in time with the
  sound.
- **Order buttons:** Retreat, Board, Scan and Self-Destruct as buttons in every battle layout, as
  well as on the ring. The battle's Options menu no longer hides under other panels, and with
  camera follow off the camera stays put.
- **Leader stars:** a ship with an officer shows a star with the officer's level on ships, fleets,
  battles and portraits; a leader on the way shows an IN TRANSIT portrait.

## Panels

- **Fleets:** with SUPPORT or COMBAT on, the arrows step only through fleets that have such ships; the ship strip fits five weapons and two specials; ships are drawn at their hull's size,
  also in the Leaders panel and when selecting a battle.
- **Leaders:** a leader on the way shows the turns left; a leader for hire can be dismissed; a ship
  officer's fleet is marked on the map; the system and fleet cycler stays in one place.
- **To-do list:** opens under TO DO on the first load and stays open across END TURN.
- **Colony view:** defences sit in balanced rows, so in a smaller window the Build column stays on
  screen. The smallest window allowed is a little wider (1118 pixels), and the automatic interface
  size is a step smaller on 1280x720, 1366x768 and 1440x900 screens.
- **The Metal frame's joints** are drawn as welded pipes in every direction.

## Fixed

- **A battle could freeze when a ship was put on Auto** (its turn never ended, and turning Auto off
  didn't help).
- **Star bases and the other satellites** can be sold from the colony view.
- **Help text** from the Basic, Improved and ICE rules showed stray "X13" markers in the middle of
  sentences.
- **Spy reports:** losses read as your own, and an assassinated spy is reported as serious.
- **Setup:** importing the game files again from another copy (another language, say) replaces
  every file that differs and removes the earlier copy's own; a stopped extraction starts over; and
  translated copies start in their own language (see Updating).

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

**From 0.8 or later:** the launcher offers the update itself (**Update** in its title). The
Windows installer, the Windows and Linux archives and the AppImage install it and start again. The
Flatpak and the Mac version open this page instead. Saves, settings and HD packs stay as they are;
1.0 saves load in 1.1.

**Non-English copies of Master of Orion II** (French, German, Italian, Spanish) now start in
their own language. If you set up Battle at Antares from one before this update, open **Game
files** in the launcher and choose your Master of Orion II folder or GOG installer again. This
copies the missing language file.

**Network games** need everyone on the same version: 1.1 players can't join 1.0 games, and the
other way round.

**From 0.7 or earlier:** see the [0.8.0 release](https://github.com/Crono141/battle-at-antares/releases/tag/v0.8.0).

## Thanks

To dafugg for the leader stars, the Fleets and Leaders panel work, the to-do list fixes, the spy
reports and the setup fixes; and to the Orion2 Redone project for the rules the game is built on.
