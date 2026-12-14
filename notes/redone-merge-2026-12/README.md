# Redone merge, December 2026: v2.0.3 and the game-state refactor (RM5, inventory 2026-12-14)

Owner, 2026-12-14: "Moo2redone v2.0.3 was just released, and I think it includes a lot of backend
changes that will require a huge refactor on our side ... right now its basically a paradigm shift.
Lets open a new dev branch for integrating BaA into the new Redone codebase, and then take a full
inventory of what we hook into and how that data is presented in the latest release."

This folder is a copy of the Moo2Mods workspace notes `notes/antares/redone-merge-2026-12.md` and `notes/antares/rm5/` (the discovery phase of RM5, 2026-12-14). The scan scripts find the checkout they are in (`git rev-parse`) and write beside themselves.

Branch: `wp/rm5-redone-state` in `antares/`, from origin/main `0e02f760` (local, not pushed,
nothing merged into it yet).

## 1. What is actually new upstream

| Ref | What | Size against us |
|---|---|---|
| `v2.0.3` (24941db5, released 2026-12-13, "X-mas update") | The release. **Small:** our last merge (RM4 plus later merges) is at `705247eb`, so only 16 commits remain: changelog, Improved/VDC mod data, startup save loading (43f85211), banner-colour keys, sound-error context, industry list order, spy/agent bonus formats, CI attestation, the save-extensions doc. | 22 files, +409/-133 |
| `redone/main` (ecffe293) | v2.0.3 plus 4 commits (MP disconnect prompt, window position, no-resize option, unexplored names in relocation). | small |
| **`redone/state-refactor` = Redone PR #43 "WIP: Game state refactor"** | **The paradigm shift.** Open, marked WIP, 94 commits on 66bcf83d (v2.0.3 minus its changelog), force-pushed 2026-12-14 00:21. **Not in v2.0.3 and not on redone/main.** Inventory pinned to **068ead04**. | 569 files, +46.3k/-32.3k |

`git merge-base --is-ancestor 4ca560ef v2.0.3` (the refactor's first commit): false.
Nobody upstream replied to our 2026-12-04 comment on #43. Two of its four questions were met in code
on main anyway (Q1 config identity 705247eb, already merged; Q3 the `XTRA` extension doc). Q2 is
partly met: a wire string replaces the build date, but there are no capability bits. Q4 (the fixed
tech and event counts) is not addressed.

## 2. How the data is presented now (068ead04)

Details, a 110-row symbol table and code examples are in `rm5/redone-api.md`.

- **One state object:** `game::current_state` (`src/game/game_state.h:39-106`), with session/UI state
  in `current_session` (`session_state.h`).
  - **Players and leaders** stay fixed arrays (index == id).
  - **Planets, colonies, ships and stars** are `std::map<id_*, record>` keyed by 32-bit typed
    ids (`object_ids.h`). Ids are **stable and never reused**; ship ids are no longer row numbers.
  - **Legacy order** is kept apart: `planet_order`, `star_order`, `ship_slots` (with `NO_SHIP`
    gaps). Index-to-id helpers exist for stars (`Star_Key_At_Slot`/`Star_Slot`) and ships
    (`Ship_Slot`, a linear search); none exist for colonies and planets at runtime.
  - Colonies are iterated in key order, so after a colony dies and is refounded, the traversal
    order differs from the old slot order (expect replay differences).
- **No old names survive:** `MOX::player/planet/colony/ship/star/leaders` and every `NUM_*` count
  are gone, with no aliases. About 90 other globals were removed or moved
  (`rm5/globals-removed.txt`). UI and session globals mostly kept their names as `inline auto&`
  aliases.
- **Records are unpacked:** no more `pack(1)`. The codecs read and write field by field. Fields
  were renamed or retyped, for example:
  - `colony.planet` -> `planet_id`;
  - `ship.location` -> `position`;
  - `pop[]` and the settler encoding are now structured;
  - freight is now records;
  - `moveable_box` gained `star_id` (`session_state.h:24`).
- **Rules functions take state explicitly** (`s_game_state&` plus typed ids; difficulty and
  stardate passed in). The old live-state versions are usually kept beside them.
- **RNG and turn clock** live in the game state (`Random(world, ...)`, `Random_From_Seed`;
  `Save_/Restore_Random_Seed` removed).
- **Saves:**
  - New saves are **v9**, and v0 through v8 still load. On load, legacy slots become ids
    (id == old slot), so the fixtures still name the same objects.
  - Online saves need a new required section, `ALLO`.
  - Unknown optional sections are skipped and **dropped on resave**.
- **Multiplayer:**
  - Compatibility is the exact string `GAME_WIRE_VERSION = "orion2re-keyed/1"`
    (`game_wire_version.h:8`) in the router, the setup and the Lua identity. Redone calls it
    unreleased.
  - Unknown packet ids are still ignored, by code only, with no promise.
- **Still in flux (per the PR):** no Linux GCC build or test rerun, no live two-player test, AI not
  fully safe on a detached state, combat state still global, helpers due to move into
  `ships::`/`stars::` namespaces.

## 3. What we hook into (exposure)

Details: `rm5/our-consumers.md` (our code), `rm5/our-edits.md` (our edits to Redone files),
`rm5/tooling-and-prs.md` (tools, 2.0.3 items, PRs).

| Surface | Today | Exposure at 068ead04 |
|---|---|---|
| **Bridge (`src/antares/`)** | 24 of 122 files read `MOX::` state, about 1495 references | **About 850-920 hit removed symbols** (857 by the consumer scan, 922 in 25 files by the edits scan; regex counts, approximate) and 17 retyped. Worst: `galaxy_queries.cpp` 162, `colony_queries.cpp` 91, `todo.cpp` 79, `fleet_orders.cpp` 78. `render/`, `src/launcher`, `save_summary.cpp`: zero. |
| **Rules calls** | 500 upstream functions at 966 call sites | 146 changed signature and 10 were removed (267 sites). |
| **Struct fields** | ~375 direct reads | 34 fields dropped (8) or retyped (26). Hand-decoded fields are gone: `ship.location`, `HAROLD::Absolute_Location`, colony `pop[]` bits with `POP::Set_Assigned`, `planet.colony_index`/`star_index`. |
| **Bridge contract** | 93 of 141 verbs take or return an entity index | `native-bridge.md:43-44` ("ids are `MOX::*` indices") goes stale. GDScript indexes `galaxy.stars[star_id]` (frontend.gd, galaxy.gd, fleets.gd, measure.gd, leaders_panel.gd) and ~123 checks treat `< 0` as none. Plan: the bridge emits the id's integer and -1 for `NO_*`; GDScript stops indexing arrays by id. The antares-mcp client keys by id, so it is safe. |
| **Our edits in `src/game`** | 123 upstream files, +4561/-722; 3 build files; 27 test files | SR leaves 45 of the 153 edited files alone. **51 files, 105 conflict regions:** 32 trivial, 17 moderate, 2 hard (`colbldg.cpp` refit restore over SR's queued-ship model; `report.cpp` 12 regions). |
| **Silent compile breaks** | — | 174 of our added lines in 31 `src/game` files use removed or retyped globals. 136 of them merge cleanly. Eight files with no conflict still break: colland, council, science, multplay, namestar, platform, tech, turnsum. |
| **D16 cosmetic RNG** | `antares::cosmetic_random` | 3 sites inside conflict regions (`combfind` GNN_Reports_Combat, `dip_scrn_main` bad music, `report` Antarans): **taking SR's side silently reverts D16.** `rng_audit.py` must learn `Random(world, ...)`/`Random_From_Seed`. |
| **D25 argument forms** | ours: scrap, Antares deploy, colonize/outpost | SR now has key-based forms of its own (`Scrap_Ships`, `Deploy_Ships_To_Attack_Antares`, `Found_From_Ship`): take SR's and drop ours, but **keep our officer pooling** (SR's `Retire_Ship` doesn't pool). |
| **Combat** | `combat_native.cpp`, `Apply_Tactical_Action` | `combat_data.owner` changed type; combat state otherwise still global in SR. |
| **Rules replay / trace** | `State_Hash` over the save bytes; `rules_trace.cpp` reads `MOX::stardate`; `commands.cpp:614` tests `MOX::player == nullptr` | v9 bytes: **every replay baseline must be re-recorded once** after the merge, checked against the old one by result, not hash. `build_commit` seeds the RNG with the colony's slot (`colony_queries.cpp:1369`); upstream uses the key, and replay parity depends on following it. |
| **Saves (ours)** | D18 art-only exclusion (`src/antares/package_catalog.cpp:193`, `packages.cpp`), "Original save" prompt (`savegame.cpp`, +10 lines) | `savegame.cpp` is heavily rewritten in SR but our hunks merge without conflict (check by hand: `Read_Game` body changed); D18 is in our own files. Our code writes no entity id to any file of its own; todo and relocation state last at most a session. The launcher's newer-version check sees v9. |
| **Multiplayer (D31)** | Antares network build string (`consts.h`, +3, merges cleanly), chat hello | `netmox.cpp` is the most rewritten file in SR (our surrender fix conflicts there). The build-date key becomes the wire string: our "Antares-only" separation must move to it (e.g. our own `antares-keyed/1`). Player bit masks (`1 << p` on `ignoring`, `blockaded`, chat members) meet the `player_bitmap` type. |
| **Tests** | `test_native_bridge` (11 files, 12 fakes), `tests/fixtures/game_state.h` | Effectively a rewrite onto SR's fixtures (`legacy_world.h` and `game::current` are gone). `test_net_status`, `test_scrap_value` and `test_config_loader` need edits. 212 test references to removed symbols. |

### v2.0.3-only items (cheap, independent of the refactor)

- **Package-id aliases and `-seed`:** already merged; they predate 705247eb. Our package READMEs
  (ice, ice-x, melee, v120, vdc-gm3) still say "v150"/"v150i" in prose.
- **Startup save loading (43f85211):** upstream's own version of our orion2re#61. It
  **supersedes our PR #86** and conflicts with it on the same lines if #86 merges first. Our
  review's WP3.13 claim-wait concern applies to upstream's version too.
- **Native views to follow:**
  - `races_panel.gd:161` still shows spy and agent bonuses as `%` (now flat `+N`);
  - the native banner page has no 1-8 keys.
  - The industry order and leader-skill formats follow by themselves.
- **`sound.cpp`:** one conflicting hunk in `Play_Sound_File`.
- **CI attestation:** no effect (our `ci.yml` is disabled).

### Local branches not merged into main

`fix/hestrngs-record-size`, `test/godot-smoke-in-repo`, `fix/smoke-build-list` (open PRs #90-#92), `wp/mod-compat`, `release/v0.7.1`, and the November combat branches `spike/3.9-capture`, `wp/3.9a/b/c-*` (predate RM4; check whether anything in them is still wanted before the refactor merge makes them unportable).

### Open PRs against the integration

- **Rework after the integration:** #87, #76; #32 (on hold; SR's detached state makes its
  what-if simpler).
- **Small ports, could land first:** #73, #74, #78.
- **Independent:** #80, #83, #91, #92, #94, #96.
- **Superseded by upstream:** #86.

## 4. Route

**Owner, 2026-12-14:** RM5a (the v2.0.3 merge) is PR #97. Everything for the refactor is **on hold until Redone PR #43 is closed**; its progress is checked every couple of days and the plan adjusted. When it closes, a final inventory is taken against the landed code (re-run the scans in `rm5/data/`), then our code is **ported natively** to the new state model. No adapter layer: a translator from old-style array access to the keyed state would keep our code shaped around slots Redone removed.

The options as first written:

1. **RM5a, now:** merge `v2.0.3` (or `redone/main`) into `wp/rm5-redone-state`. It's a normal-sized
   merge like RM4. Drop #86 in favour of 43f85211.
2. **RM5b, refactor-agnostic preparation on main, now:** one id layer in `src/antares` (the bridge
   converts entity references in one place; queries stop indexing `MOX::` arrays directly), the
   GDScript stops indexing `galaxy.stars[id]`, and `native-bridge.md` says ids are opaque ints.
   This shrinks the 857-reference port to a few adapter files, whichever shape the refactor
   finally takes.
3. **RM5c, the refactor merge, when PR #43 lands on `redone/main`:**
   - Merging the WIP branch now goes against D3. It is being rebased: a merge of today's 068ead04
     puts commits into our history that upstream later replaces, and the eventual
     `git merge redone/main` then conflicts with its own earlier copy.
   - Order: `rm5/our-edits.md` section 5 (mechanical conflicts, then the header id policy, SR's
     D25 forms, rules fixes, combat, popups, colbldg/report, diplomacy, the `src/antares` compile
     pass, tests), then a replay re-baseline, the RNG audit and the smoke runs.
   - A throwaway trial merge in a worktree against 068ead04 would give the real compile-error
     list. Do it after RM5b, so it measures what is left.

Scan scripts and raw data are in `rm5/data/` (`consumers/scan.py`, `hooks.py`, `fields.py`, `structs.py`, `verbs.py` for our code; `edits/inv.py` for our `src/game` edits and compile breaks, it expects the diff3 trial merge from `git -c merge.conflictStyle=diff3 merge-tree --write-tree origin/main <sha>`). Re-run the inventory against a newer refactor tip: `git merge-tree --write-tree --name-only
--no-messages origin/main <sha>` for conflicts; the symbol diff in `rm5/globals-removed.txt` came
from grepping `extern|inline` declarations in `src/game/*.h` at 66bcf83d and the tip.

## 5. RM5a outcome (the v2.0.3 merge, PR #97)

- Conflicts: `README.md` (ours), `src/game/sound.cpp` (Redone's `channel` reference with our `Start_SDL_Stream`, which holds sounds while a native scene is pending).
- **Startup save load (43f85211):** Redone now loads a `-load-save` save before the menu draws, so the reports and the galaxy came before the Godot frontend had claimed the galaxy and the game stayed in the legacy galaxy. Fixed in `native.cpp` `Run_Screen`: the title's one-time claim wait (WP3.13) also covers a startup load, waiting for the galaxy's claim (ae15a99c). The wait costs up to ~3 s once per run when nothing ever claims the galaxy (native views off at start, or a UI package without the galaxy), as the title path already did.
- Native views follow 2.0.3: Races panel spy/agent bonuses as signed flat values (fdc68696); banner keys 1-8, top row and keypad, on the leader page (70120f16).
- #86 closed as superseded by 43f85211.
- Checks: ctest 136/136; full Godot smoke passes with #91's step fix (fails without it, as on main); title-cold, races, colonies pass; rules replay `turns` identical to main.
- Left: the leader-skill and industry-order changes follow by themselves (the engine's own formats). Pre-existing, noted by the review: `sound.cpp`'s loop restart uses `Resume_SDL_Stream`, so a looping sound restarted while sounds are held isn't held.
- Test-folder note: the rules replay deletes every `SAVE*.GAM` in `work/antares-test/game`, which the Godot smoke also uses; title-cold needs a single-player SAVE10.
