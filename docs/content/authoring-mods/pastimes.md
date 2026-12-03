# Pastimes (Godot build)

A **pastime** is a small game to play while you wait: on the network waiting screen (the other
players haven't ended their turn yet) and in the title screen's **Pastimes** room. The player
picks one from its title card; it runs in the 4:3 area on the left while the wait lasts and
pauses when the pointer leaves it.

Iso Snake is built into the game. Every other pastime is a package: **Battle to Orion**
(`battle-to-orion`) ships as one, and is the example to copy.

## What a pastime package is

A pastime package is a Godot package like a [UI package or theme](ui-packages.md): its files
are a plain zip of `packages/<id>/` in `godot/<id>.zip`. It changes nothing in the rules, so:

- **saves and network games don't record it.** Players in one game can have different pastimes
  installed; nobody needs yours to join.
- the launcher lists it as **Pastime**. Ticking it turns the legacy interface off, because
  pastimes run in the Godot build's own interface.

A pastime is GDScript, which runs with the game's own rights: Godot can't sandbox it. The same is
true of themes and UI packages, and the launcher says so on the package's page. Ship your
source in the zip as it is (scripts are text) so players can read what they run.

## The files

```
data/mods/my-pastime/
  mod.json5            id, name, description, version (see Packages and manifests)
  config/main.cfg      empty (a comment is fine): no rules
  README.md            what it is, its keys; shown in the launcher
  godot/my-pastime.zip a zip of packages/my-pastime/ (paths inside start with that folder)
```

and inside the zip:

```
packages/my-pastime/
  pastimes.gd          the list of the package's pastimes
  my_game.gd           the game: a script whose root is a Control
  card.png             optional: the title card (4:3; without one the card shows the name)
  ...                  any other scripts, images and sounds it uses
```

`pastimes.gd` holds a constant `LIST`, one entry per pastime (a package may carry several):

```gdscript
extends RefCounted

const LIST := [
	{
		"id": "my_game",           # unique among all pastimes; also names its high-score table
		"name": "My Game",         # the card's tooltip, and its text without a picture
		"card": "card.png",        # relative to the package folder ("" for none)
		"script": "my_game.gd",    # relative to the package folder
		"credit": "One line about it",
		"detail": ["level", "LEVEL"], # optional: a high-score column (entry key, heading)
	},
]
```

An id already offered (built in, or by a package of higher priority) is skipped.

## The game script

The host makes the script's root (`extends Control`) when the card is first picked, puts it in
the 4:3 area and gives it the keys. It keeps it after, so the game resumes at the next wait. All
of these are optional:

| Method or signal | When |
| --- | --- |
| `pastime_setup(art, snapshot)` | once, after it's made. `art` is the sprite service (the game's own pictures); `snapshot` is `{"color", "picture"}`: the player's colour and newest cruiser picture, all the game tells a pastime. |
| `pastime_active(on)` | `false` while the wait screen is closed: stop sounds and timers. `true` when it's back. |
| `pastime_pause()` | the pointer left the area or the window, or the window lost focus: a running game pauses. |
| `pastime_holds_pointer(point)` | whether the pointer at `point` (global) still counts as in. Battle to Orion only pauses when the pointer leaves sideways. |
| `signal pastime_quit` | the title's room closes the game (Battle to Orion: Esc while paused). |
| `signal scores_changed` | a high score was saved: the room refreshes its table. |

High scores go through the host's `res://pastimes/scores.gd` (`preload` it by that path): a table
per pastime id in the player's own folder, shown in the Pastimes room.

Load your own files as files, as themes do: `preload("other.gd")` (relative), and
`Image.load_from_file()`, `AudioStreamOggVorbis.load_from_file()` and the like for pictures and
sounds. The zip is a plain zip, not a Godot export, so imported resources (`load("card.png")`)
aren't there; the host reads your card picture itself.

## Making one

1. Open `frontend/godot/project/` in the Godot editor (with the game's library in `bin/`, as for
   a UI package).
2. Copy `packages/battle-to-orion/` to `packages/my-pastime/`, change `id` and `name` in its
   `mod.json5`, and write your game. The game offers only enabled packages' pastimes, also when
   run from the editor: enable it as in step 4 (with only `mod.json5` and `config/main.cfg` in
   `data/mods/my-pastime/`, the editor's own files are used).
3. Zip it from the project folder: `zip -r my-pastime.zip packages/my-pastime`.
4. Put `mod.json5`, `config/main.cfg`, `README.md` and `godot/my-pastime.zip` in
   `data/mods/my-pastime/`, tick it in the launcher, and start the Godot build. The title's
   **Pastimes** button shows its card.
