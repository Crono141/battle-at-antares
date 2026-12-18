# Redone state refactor (PR #43): how game data is presented

Refs: SRBASE = 66bcf83d (v2.0.3 minus changelog), SR = 068ead04 (tip of `redone/state-refactor`, 94 commits, last commit 2026-12-14). `file:line` without a ref means **SR**; `base:` means SRBASE. All code citations come from `git show 068ead04:` unless marked. `cleanup.md` and `reviews.md` (new at the repo root at SR) are Redone's own migration checklist. Their text often says "v8" where the code now writes v9 (see section 5); where a claim comes only from `cleanup.md`, it is marked **[cleanup.md]**.

## 0. The shape in one paragraph

All simulation data lives in one value type, `game::s_game_state` (`src/game/game_state.h:39-104`), with one live instance `inline s_game_state current_state;` (`game_state.h:106`). Local view and authority state live in `game::s_session_state current_session` (`session_state.h:45-56`). Entities are `std::map<id_X, record>` keyed by 32-bit typed ids (`object_ids.h:11-46`); ids cannot be cast (`object_ids.h:9-10`). Players and leaders are fixed `std::array`s whose index *is* the id. Legacy traversal order is kept separately: `planet_order`, `star_order`, `ship_slots` (vectors of ids; ships have `NO_SHIP` gaps). **There are no aliases left for `MOX::player/planet/colony/ship/star/leaders` or `NUM_*`**: `git grep` at SR finds none in code, only in comments (`combinit.h:294`, `homegen.cpp:87`). Many functions gained a `s_game_state&` ("world") parameter so they can run on a detached copy (AI planning, galaxy drafts, load rollback), but the live overloads that read `game::current_state` still exist side by side. The entity records are no longer `#pragma pack(1)`: base `orion2.h` wrapped them all in `pack(push,1)` (base `orion2.h:4` to `:3020`); the new `*_data.h` headers have no pragma, so `sizeof`/`offsetof`/`memcpy` of records no longer match the disk layout, and every codec is now field by field.

```cpp
// game_state.h:39-104 (abridged)
struct s_game_state {
    int32_t stardate; uint32_t random_seed; s_game_rules rules;                 // :41-43
    std::array<s_player, MAX_PLAYERS> players; int16_t player_count;            // :46-47
    s_history_metadata history_metadata;                                        // :48
    std::map<id_planet, s_planet_data> planets; std::vector<id_planet> planet_order; uint32_t next_planet_id; // :51-53
    std::map<id_colony, s_colony> colonies; uint32_t next_colony_id;            // :56-57
    std::array<std::vector<id_colony>, MAX_PLAYERS> colony_reservations;       // :58
    std::map<id_ship, s_ship_data> ships; std::vector<id_ship> ship_slots;      // :61-62
    std::array<owner_slot, MAX_SHIPS> spare_ship_owners; uint32_t next_ship_id; // :63-64
    std::array<uint64_t, MAX_SHIPS> ship_generations;                           // :65 (Lua handle generations)
    std::array<s_leader_data, MAX_LEADERS> leaders;                             // :68
    std::map<id_star, s_star_data> stars; std::vector<id_star> star_order;      // :71-72
    bool star_order_sorted; uint32_t next_star_id;                              // :73-74
    s_galaxy_geometry geometry; s_event_progression events;                     // :77, :80
    s_antaran_progression antarans; s_council_progression council;              // :83, :86
    std::array<s_report, MAX_REPORTS> reports; int16_t report_count; s_report_progress report_progress; // :89-91
    s_message messages[MAX_MESSAGES]; uint8_t first_message[8], message_count[8], message_capacity[8]; // :94-97
    s_star_data antares_destination; s_multiplayer_creation_budget creation_budget; // :100-101
    bool operator==(const s_game_state&) const = default;                       // :103
};
```

Capacities are unchanged: `MAX_PLAYERS 8`, `MAX_STARS 1024`, `MAX_SHIPS 10000`, `MAX_PLANETS MAX_STARS*5`, `MAX_COLONIES MAX_PLANETS`, `MAX_LEADERS 67` (`consts.h:7-16`). New: `game::ANTARES_POSITION = MAX_STARS` (`consts.h:11`) replaces the old "`NUM_STARS` means Antares" convention in position-based tables. Antares itself is not in the star roster; it is `state.antares_destination` (`game_state.h:100`).

## 1. Per entity: old vs new access

### 1.1 Id helpers (cross-cutting)

| Need | SR helper | Where |
|---|---|---|
| Typed ids, sentinels | `id_ship/colony/planet/star/player/leader{uint32}`; `NO_X{UINT32_MAX}`; `owner_slot{int32}` (players 0-7 plus non-player owners such as monsters) with `NO_OWNER{-1}` | `object_ids.h:11-46` |
| Player slot ⇄ id | `legacy_world::Decode_Player_Slot(int)`, `Encode_Player_Slot(id_player)` (-1 for NO_PLAYER), `Player_Id(u32)`, `Slot(id_player)` | `legacy_ids.h:14-20,29` |
| Owner ⇄ player | `factions::Player(owner_slot)` (NO_PLAYER if not 0-7), `factions::From_Player(id_player)`, `From_Legacy(int)`, `Legacy_Code(owner_slot)` | `faction_ids.h:10-21` |
| Leader slot ⇄ id | `leader_slots::Decode(int)`, `Encode(id_leader)`; id == catalog slot permanently | `leader_slots.h:10-16` |
| Star position ⇄ id | `game::Star_Key_At_Slot(state, pos)`, `game::Star_Slot(state, id)` (binary search if `star_order_sorted`, else linear); compat names `Star_Key_At_Row` / `Star_Row` | `star_queries.h:11-24` |
| Ship row ⇄ id | `game::Ship_Key_At_Slot(state,row)`, `game::Ship_Slot(state,id)` (**linear search** over `ship_slots`, `ship_slots.h:61-65`); `Ship_Row`/`Ship_Key_At_Row` are `[[deprecated]]` | `ship_ids.h:33-40,66-72` |
| Ship record by row | `ship_slots::At(state,row)`, `Occupied`, `Available`, `Owner`, `Row_Of(state, ship&)` | `ship_slots.h:15-103` |
| Colony / planet by index | **No runtime index helper.** Only codec-boundary `SERIAL::Decode/Encode_Legacy_Colony_Reference` and `..._Planet_Reference` (int16 ⇄ id) | `colony_reference.h:6-12`, `planet_reference.h:6-12` |
| Player membership | `player_roster::Contains(state,id)`, `Find(state,id)` | `player_roster.h:12-23` |
| Bitmaps | `game::player_bitmap` (one byte, `test/set/test_slot/To_Byte/From_Byte`); `owner_bitmap` for sets that include monsters | `player_bitmap.h:18-51` |
| Local player | `MOX::local_player` (alias of `current_session.local_player`, an `id_player`), `MOX::Legacy_Local_Player_Slot()` for int APIs | `mox.h:225,228` |

Usage counts at SR (all of `src`/`tests`): `current_state.players` 2631, `.stars` 705, `.colonies` 521, `.planets` 390, `.leaders` 210, `.ships` 141; `ship_slots` 865; `Star_Key_At_Row` 319, `Star_Row` 191 (positional star access is still common); `Encode_Player_Slot` 403; `Legacy_Local_Player_Slot` 186.

### 1.2 Per-entity table

| Entity | OLD (base) | NEW (SR) | Look up by id | Legacy-order iteration | Index ⇄ id | Ids stable? | Count |
|---|---|---|---|---|---|---|---|
| Players | `MOX::player` `s_player*` (base `mox.h:255`), `NUM_PLAYERS` (`:504`), `PLAYER_NUM` (`:225`) | `state.players` `std::array<s_player,8>` (`game_state.h:46`), built by `player_roster::Make_Roster` (`player_data.h:197-208`); `s_player::id` (`player_data.h:188`) | `state.players[id.id]` or `player_roster::Find` | `for (i=0;i<state.player_count;++i)` | identity (slot == id) | yes; slots never removed on elimination **[cleanup.md]**; saves rebuild ids from slot order | `state.player_count` (`game_state.h:47`); setup choice is separate `rules.number_of_players` (`game_rules.h:14`) |
| Planets | `MOX::planet` (base `mox.h:384`), `planet_count` (`:379`) | `state.planets` map (`game_state.h:51`), `planet_order` (`:52`), `next_planet_id` (`:53`); `s_planet_data::id` (`planet_data.h:24`) | `state.planets.at(id)` / `.find` | `for (auto id : state.planet_order)` (e.g. `mapgen.cpp:428`) | none at runtime (codec only) | yes; monotonic, never reused; v9 saves write next id and an id before each record; old saves derive id = slot | `planets.size()` (== `planet_order.size()`) |
| Colonies | `MOX::colony` (base `mox.h:611`), `NUM_COLONIES` (`:377`) | `state.colonies` map (`game_state.h:56`), `next_colony_id` (`:57`), `colony_reservations[8]` (`:58`); `s_colony::id` (`colony_data.h:68`) | `state.colonies.at(id)`; from a planet: `planets.at(p).colony_id` | `for (auto& [id, c] : state.colonies)` (key order; no separate order vector) | none at runtime | yes; destroyed colonies are erased; online peers allocate in disjoint lanes (`game_state_ops.h:56-73`) | `colonies.size()` |
| Ships | `MOX::ship` (base `mox.h:577`), `NUM_SHIPS` (`:401`) | `state.ships` map (`game_state.h:61`) + `ship_slots` vector with `NO_SHIP` gaps (`:62`) + `spare_ship_owners` (`:63`) + `next_ship_id` (`:64`); `s_ship_data::id` (`ship_data.h:62`) | `state.ships.find(id)` | `for (row=0; row<ship_slots.size(); ++row){ if (ship_slots[row]==NO_SHIP) continue; auto& s=ship_slots::At(state,row); }` (`colcalc.cpp:2162-2164`) | `Ship_Key_At_Slot` / `Ship_Slot` | yes; allocated by `Allocate_Ship_Id` (`ship_ids.h:22-31`), peer lanes online; reusing a row gives a *new* id. `legacy_ids.h:10-12` still says ship ids "preserve" slots, but there are no callers of `legacy_world::Ship_Id/Try_Ship_Id` at SR | `ship_slots.size()` is the old `NUM_SHIPS` extent; `ships.size()` is live records; `entity_allocation::Ship_Count` (`entity_allocation.h:6`) |
| Stars | `MOX::star` (base `mox.h:624`), `NUM_STARS` (`:169`) | `state.stars` map (`game_state.h:71`), `star_order` (`:72`), `star_order_sorted` (`:73`), `next_star_id` (`:74`); `s_star_data::id` (`star_data.h:56`) | `state.stars.at(id)` | `for (i=0;i<ssize(state.star_order);++i){ auto id=state.star_order[i]; ...}` (`mainscr_network.cpp:61-63`) | `Star_Key_At_Slot` / `Star_Slot` | yes; sparse ids allowed; galaxy edits keep surviving ids. Star *position* is not an identity (`star_queries.h:10`) | `ssize(star_order)` / `stars.size()` |
| Leaders | `MOX::leaders` `s_leader_data*` (base `mox.h:603`) | `state.leaders` `std::array<s_leader_data,67>` (`game_state.h:68`); `s_leader_data::id` (`leader_data.h:22`) | `state.leaders[id.id]` | array order | `leader_slots::Decode/Encode` | yes (fixed catalog) | `MAX_LEADERS` |
| Reports | `reports[]`, `n_reports` (base `report.h:7-8`) | `state.reports` (`game_state.h:89`), `report_count` (`:90`); `s_report` is a tagged `std::variant` (`report_data.h:63-71`) | n/a | index 0..report_count | n/a | n/a | `report_count` |
| Messages | `msgs[]`, `n_msgs`, `first_msg`, `max_msgs` (base `msg.h:4-7`) | `state.messages`, `first_message`, `message_count`, `message_capacity` (`game_state.h:94-97`); old names kept as `inline auto&` aliases (`msg.h:4-7`). Element type is now `s_message` (stores only the active payload variant, `message_data.h:99-118`); `s_MSG` is a draft/view (`s_message::View()`) | n/a | per-player partition unchanged | n/a | n/a | n/a |
| Events | `event_data[EVENT_COUNT]`, `event_delay_count`, `last_event_year` (base `events.h:36-39`) | `state.events.records` (`event_progression.h:26`), `.delay_count` (`:28`), `.last_event_stardate` (`:27`) | `records[EVENT_X]` | array | n/a | n/a | `EVENT_COUNT` still 36 |
| Antarans | `MOX::antarans` `s_antaran` (base `mox.h:203`) | `state.antarans` (`game_state.h:83`, `antaran_progression.h:9-23`) | n/a | n/a | n/a | n/a | n/a |
| Council | `COUNCIL_FLAG`, `next_council_meeting_turn`, `council_winner` (base `diplodef.h:9-11`) | `state.council.phase` (enum `e_council_phase`), `.next_meeting_turn` (`council_progression.h:6-16`); winner derived by `council::Accepted_Winner(state)` (`council_queries.h:7-20`) | n/a | n/a | n/a | n/a | n/a |
| Galaxy geometry | `MOX::nebula`, `NUM_NEBULAS`, `MAP_MAX_X/Y` (base `mox.h:373,375,661,662`) | `state.geometry.{max_x,max_y,nebulas,nebula_count}` (`galaxy_geometry.h:17-24`); `s_nebula` unpacked (`:8-14`) | n/a | `nebulas[0..nebula_count)` | n/a | n/a | `nebula_count` |
| Turn clock / RNG / rules | `MOX::stardate` (base `mox.h:264`), `game_random::random_seed/saved_random_seed` (base `random.h:5-6`), rules inside `MOX::settings` | `state.stardate`, `state.random_seed`, `state.rules` (`game_state.h:41-43`; `game_rules.h:6-18`). `MOX::Read_Rules/Write_Rules` convert to/from `s_settings` (`mox.h:759-775`) | | | | | |
| History | `bill_savegame[6]` (base `mox.h:654`) | `state.history_metadata` named fields (`history_metadata.h:8-17`) | | | | | |
| Session / map presentation | `MOX::moveable_box`, `moveable_box_order`, `cur_map_*`, `max_map_scale`, `max_zoom_count`, `star_bg_index`, `fleet_icon_button_count`, `game_type`, `disallow_saves_code`, `PLAYER_NUM` (base `mox.h`) | `game::current_session` (`session_state.h:45-56`): `.local_player`, `.game_type`, `.save_load_ui_lock_code`, `.map` (`s_map_presentation`, `:31-43`). Old `MOX::` names kept as `inline auto&` aliases (`mox.h:172-174,203,225,398-403,641,665,730`). Not part of `s_game_state`, not in MP snapshots, but saved in the save file | | | | | |
| Combat (tactical) | `MOX::combat_data`, `qcombat_data`, `combat_attacker_player`, `combat_defender_player` (base `mox.h:585,589`) | still globals: `MOX::combat_data` (`mox.h:551`), `qcombat_data` (`mox.h:570`), records unpacked; sides are `MOX::attacking_faction` / `defending_faction` as `owner_slot` (`mox.h:574,578`). Participant ordering by key: `game::s_combat_ship_order`, `received_combat_order`, `Ships_In_Battle_Orbit` (`combat_fleets.h:14-48`). Extracting a combat context is an open item **[cleanup.md]** | | | | | |

### 1.3 Before/after examples (all real code)

Loop over all colonies with an owner check: base `colcalc.cpp:1055-1060` vs SR `colcalc.cpp:1108-1113`.
```cpp
// base
for (int16_t i = 0; i < MOX::NUM_COLONIES; ++i) {
    s_colony* colony = &MOX::colony[i];
    if (colony->owner != -1 && colony->outpost_flag == 0) Pre_Import_Computing(colony);
}
for (int16_t i = 0; i < MOX::NUM_PLAYERS; ++i) Pass_Out_Imports(i, nullptr);
// SR
for (auto& [roster_id, roster_colony] : game::current_state.colonies) {
    s_colony* colony = &roster_colony;
    if (legacy_world::Encode_Player_Slot(colony->owner) != -1 && colony->outpost_flag == 0)
        Pre_Import_Computing(roster_id, colony);
}
for (int16_t i = 0; i < game::current_state.player_count; ++i)
    Pass_Out_Imports(current_state.players[i].id, game::NO_COLONY);
```
Planet to star, by player home planet: base `colcalc.cpp:193-196` vs SR `colcalc.cpp:191-193`.
```cpp
// base
s_player* player = &MOX::player[i];
int16_t star_idx = MOX::planet[player->home_planet_id].star_index;
MOX::star[star_idx].colonize_player = (int8_t)i;
// SR
s_player* player = &game::current_state.players[i];
game::current_state.stars.at(current_state.planets.at(player->home_planet_id).star_id).colonize_player
    = factions::From_Legacy((int8_t)i);
```
A star by legacy index: `game::current_state.stars.at(game::Star_Key_At_Row(game::current_state, star))` (`ai_snoops_debug.cpp:94`).
A ship by legacy row, with owner check (`colcalc.cpp:3006-3011`):
```cpp
for (int16_t i = 0; i < static_cast<int16_t>(game::current_state.ship_slots.size()); ++i) {
    if (game::current_state.ship_slots[i] == ::game::NO_SHIP) continue;
    auto& ship = ship_slots::At(game::current_state, i);
    if (factions::Legacy_Code(ship.owner) == player_idx) SHIPS::Kill_Ship(ship);
}
```
Owner comparisons with typed ids: `colony.owner == player` (`build_queue.cpp:552`); a ship owner against a player goes through `factions::Player(ship.owner)` or `factions::From_Player(id)` (`ship_ids.h:51,163`).

### 1.4 Traversal-order caveat (matters for replay oracles)

Colonies iterate in key order and stars in `star_order`. "Stable-key traversal intentionally does not reproduce reuse of a vacant historical slot. This can change traversal-dependent choices after deletion and refounding" **[cleanup.md, Colonies]**. Redone's oracle compares positional v8 histories with keyed v9 through a "representation-only projection" **[cleanup.md, top]**. A fork's replay or RNG audit should expect divergence after a colony is destroyed and refounded, unless it adopts the same order.

## 2. Removed and retyped globals

Status key: **STATE** = moved into `current_state`/`current_session` (alias kept if noted); **RETYPED** = still a global with the same name, new type; **MOVED** = replaced by a differently named global or static; **GONE** = deleted, no replacement (UI scratch or dead). Old locations are `base:`; new locations are SR. Note that `globals-removed.txt` is a textual extern diff, so about 40 of its rows are retypes, not removals.

| Old symbol | Old (base) | Status | New home | SR file:line |
|---|---|---|---|---|
| MOX::player | mox.h:255 | STATE | `current_state.players[slot]` | game_state.h:46 |
| MOX::planet | mox.h:384 | STATE | `current_state.planets` (map) + `planet_order` | game_state.h:51-52 |
| MOX::colony | mox.h:611 | STATE | `current_state.colonies` (map) | game_state.h:56 |
| MOX::ship | mox.h:577 | STATE | `current_state.ships` (map) + `ship_slots` | game_state.h:61-62 |
| MOX::star | mox.h:624 | STATE | `current_state.stars` (map) + `star_order` | game_state.h:71-72 |
| MOX::leaders | mox.h:603 | STATE | `current_state.leaders` (array) | game_state.h:68 |
| NUM_PLAYERS | mox.h:504 | STATE | `current_state.player_count` | game_state.h:47 |
| NUM_STARS | mox.h:169 | STATE | `ssize(star_order)`; Antares table slot is `game::ANTARES_POSITION` | game_state.h:72; consts.h:11 |
| NUM_COLONIES | mox.h:377 | STATE | `colonies.size()` | game_state.h:56 |
| NUM_SHIPS | mox.h:401 | STATE | `ship_slots.size()` (extent incl. gaps) | game_state.h:62 |
| planet_count | mox.h:379 | STATE | `planets.size()` / `planet_order.size()` | game_state.h:51-52 |
| stardate | mox.h:264 | STATE | `current_state.stardate` | game_state.h:41 |
| random_seed | random.h:5 | STATE | `current_state.random_seed`, via `game_random::Get/Set_Random_Seed` | game_state.h:42; random.cpp:4-11 |
| saved_random_seed | random.h:6 | GONE | `Save/Restore_Random_Seed` removed; callers keep a local copy (`colbldg.cpp:571,673`; `score.cpp:1028,1061`) or a local seed (plasma line, 8d3f52ac) | random.h:8-57 |
| PLAYER_NUM (extra) | mox.h:225 | STATE | `MOX::local_player` alias → `current_session.local_player` (`id_player`) | mox.h:225; session_state.h:46 |
| COUNCIL_FLAG (extra) | diplodef.h:10 | STATE | `current_state.council.phase` | council_progression.h:14 |
| MAP_MAX_X/Y (extra) | mox.h:661-662 | STATE | `current_state.geometry.max_x/max_y` | galaxy_geometry.h:18-19 |
| nebula / NUM_NEBULAS (extra) | mox.h:373,375 | STATE | `geometry.nebulas` / `nebula_count` | galaxy_geometry.h:20-21 |
| cur_plyr_ptr (extra) | mox.h:256 | GONE | selected empire passed explicitly (tech review) | — |
| active_player[9] | mox.h:226 | RETYPED | `game::id_player active_player[9]` | mox.h:229 |
| animated_star | mox.h:323 | GONE | — (745cfb34) | — |
| antaran_resource_level | mox.h:655 | GONE | unused save word; skipped on read of v<9 | savegame.h:13 |
| antarans | mox.h:203 | STATE | `current_state.antarans` | game_state.h:83 |
| bill_savegame[6] | mox.h:654 | STATE | `current_state.history_metadata` | game_state.h:48; history_metadata.h:8-17 |
| chance_for_antaran_invasion | mox.h:657 | GONE | unused save word; skipped | savegame.h:13 |
| cluster_colony_n | colmove.h:5 | RETYPED | `game::id_colony` | colmove.h:5 |
| cmbt_colony_id | mox.h:588 | RETYPED | `game::id_colony` | mox.h:577 |
| colony_empire_base_functions[3] | colcalc.h:226 | GONE | direct calls to `Colony_Empire_Base_*_Produced(world, …)` (597fb629) | — |
| colony_handle | colony.h:117 | RETYPED | `game::id_colony` | colony.h:119 |
| combat_attacker_player | mox.h:585 | MOVED | `MOX::attacking_faction` (`owner_slot`) | mox.h:574 |
| combat_defender_player | mox.h:589 | MOVED | `MOX::defending_faction` (`owner_slot`) | mox.h:578 |
| council_members[] | council.h:23 | RETYPED | `game::id_player[]` | council.h:23 |
| council_nominee_[2] | council.h:20 | RETYPED | `game::id_player[2]` | council.h:20 |
| council_voter | council.h:27 | RETYPED | `game::id_player` | council.h:27 |
| council_winner | diplodef.h:11 | STATE (derived) | `council::Accepted_Winner(state)` from `won_council_vote` | council_queries.h:7-20 |
| cur_map_scale | mox.h:171 | STATE+alias | `current_session.map.cur_map_scale` | mox.h:172; session_state.h:34 |
| cur_map_x | mox.h:172 | STATE+alias | `current_session.map.cur_map_x` | mox.h:173; session_state.h:35 |
| cur_map_y | mox.h:173 | STATE+alias | `current_session.map.cur_map_y` | mox.h:174; session_state.h:36 |
| current (`game::s_view`) | world_view.h:52 | GONE | functions take `s_game_state&`/`*` (7ef49bb0); world_view.h deleted | — |
| current_ambassador | dip_scrn.h:38 | RETYPED | `game::id_player` | dip_scrn.h:41 |
| current_item[7] | colbldg.h:153 | RETYPED | `game::colony_product[7]` | colbldg.h:157 |
| diplomacy_proposal_system_bribe (global) | diplomac.h:8 | MOVED | file-static `game::id_star` in diplomac.cpp (the `s_player` field of the same name is now `id_star[8]`, player_data.h:134) | diplomac.cpp:14 |
| diplomacy_system_giver | dip_scrn.h:230 | RETYPED | `game::id_player` | dip_scrn.h:233 |
| diplomacy_system_homeworld_flag | dip_scrn.h:239 | MOVED | `diplomacy_system_capitol` (`id_planet`) | dip_scrn.h:242 |
| diplomacy_system_planet_list[5] | dip_scrn.h:225 | RETYPED | `game::id_planet[5]` | dip_scrn.h:228 |
| diplomacy_system_receiver | dip_scrn.h:227 | RETYPED | `game::id_player` | dip_scrn.h:230 |
| disallow_saves_code | mox.h:658 | STATE | `current_session.save_load_ui_lock_code` (`Save_Load_UI_Locked()`) | session_state.h:48,52 |
| displayed_gnn | report.h:13 | STATE+alias | `report_progress.displayed_gnn` (now `player_bitmap`) | report.h:11; report_data.h:81 |
| displayed_msgs | report.h:12 | STATE+alias | `report_progress.displayed_msgs` (`player_bitmap`) | report.h:10; report_data.h:80 |
| done_colonize_check[] | report.h:11 | STATE+alias | `report_progress.done_colonize_check` | report.h:9; report_data.h:82 |
| done_player_reports | report.h:9 | STATE+alias | `report_progress.done_player_reports` (`player_bitmap`) | report.h:7; report_data.h:79 |
| eta_star_id | mox.h:320 | RETYPED | `game::id_star` | mox.h:318 |
| event_data[] | events.h:36 | STATE | `current_state.events.records` (`std::array<game::s_event_data,36>`) | event_progression.h:26 |
| event_delay_count | events.h:39 | STATE | `events.delay_count` | event_progression.h:28 |
| explored_bitmap[] | plntsum.h:46 | MOVED | `PLNTSUM::explored_planets` (`unordered_set<id_planet>`) | plntsum.h:50 |
| first_msg[] | msg.h:4 | STATE+alias | `current_state.first_message` | msg.h:4; game_state.h:95 |
| fleet_box_ship_ids[] | mox.h:636 | RETYPED | `std::set<game::id_ship>` | mox.h:621 |
| fleet_icon_button_count | mox.h:412 | STATE+alias | `current_session.map.fleet_icon_button_count` | mox.h:403; session_state.h:40 |
| fleet_icon_selection_status[] | mox.h:473 | MOVED | `MOX::fleet_selected_ships` (`std::set<id_ship>`; used fleetpop.cpp:300,339) | mox.h:464 |
| fleet_icon_ship_id_to_move | officer.h:69 | RETYPED | `game::id_ship` | officer.h:72 |
| fltscrn_stack_owner | mox.h:52 | RETYPED | `game::owner_slot` | mox.h:55 |
| galaxy_map_scanned_star | mox.h:304 | RETYPED | `game::id_star` | mox.h:303 |
| game_type | mox.h:202 | STATE+alias | `current_session.game_type` (live mode; saved type is separate) | mox.h:203; session_state.h:47 |
| g_colony_n | colony.h:419 | RETYPED | `game::id_colony` | colony.h:420 |
| g_old_scanned_star | mainpups.h:62 | MOVED | file-static `game::id_star` | mainpups.cpp:38 |
| g_player_n | mainpups.h:59 | MOVED | file-static `popup_player` (`id_player`) in mainpups.cpp (02bac4fc) | — |
| g_scanned_planet | colony.h:73 | RETYPED | `game::id_planet` | colony.h:75 |
| g_ship_n | colrefit.h:39 | GONE | — (c79528a6) | — |
| last_event_year | events.h:38 | STATE | `events.last_event_stardate` | event_progression.h:27 |
| last_ship_moved | plntsum.h:118 | RETYPED | `game::id_ship` | plntsum.h:121 |
| list_col[10] | colsum.h:28 | RETYPED | `game::id_colony[10]` | colsum.h:30 |
| list_col[6] | colxport.h:18 | RETYPED | `game::id_colony[6]` | colxport.h:18 |
| listen_ambassador | dip_scrn.h:25 | RETYPED | `game::id_player` | dip_scrn.h:28 |
| max_map_scale | mox.h:660 | STATE+alias | `current_session.map.max_map_scale` | mox.h:641; session_state.h:37 |
| max_msgs[] | msg.h:7 | STATE+alias | `current_state.message_capacity` | msg.h:7; game_state.h:97 |
| max_zoom_count | mox.h:407 | STATE+alias | `current_session.map.max_zoom_count` | mox.h:398; session_state.h:38 |
| moveable_box[5] | mox.h:686 | STATE+alias | `current_session.map.moveable_box`; `s_movable_box` gained `star_id` (`unaligned::field<id_star>`), still `pack(1)` | mox.h:665; session_state.h:8-28,32 |
| moveable_box_order[5] | mox.h:749 | STATE+alias | `current_session.map.moveable_box_order` | mox.h:730; session_state.h:33 |
| msgs[] | msg.h:6 | STATE+alias | `current_state.messages` (**element type now `s_message`, not `s_MSG`**) | msg.h:6; game_state.h:94 |
| net_destination | mox.h:76 | RETYPED | `game::id_player` | mox.h:79 |
| next_council_meeting_turn | diplodef.h:9 | STATE | `council.next_meeting_turn` | council_progression.h:15 |
| n_msgs[] | msg.h:5 | STATE+alias | `current_state.message_count` | msg.h:5; game_state.h:96 |
| n_reports | report.h:7 | STATE | `current_state.report_count` (no alias) | game_state.h:90 |
| officer_star_chosen | officer.h:73 | RETYPED | `game::id_star` | officer.h:76 |
| officer_star_displayed | officer.h:71 | RETYPED | `game::id_star` | officer.h:74 |
| offpop_big_icon_selected | mox.h:41 | GONE | — (c79528a6) | — |
| old_fltscrn_stack_owner | mox.h:63 | RETYPED | `game::owner_slot` | mox.h:66 |
| old_system_index | mox.h:261 | GONE | — (745cfb34) | — |
| orbit_temp | colony.h:78 | GONE | selection carried by `COLONY::screen_colony_id` (60111924) | colony.h:80 |
| planet_display_handle | colony.h:74 | RETYPED | `game::id_planet` | colony.h:76 |
| planet_handle | colony.h:126 | RETYPED | `game::id_planet` | colony.h:128 |
| refitting_ship_n | colbldg.h:160 | MOVED | `COLBLDG::refitting_ship` (`id_ship`) | colbldg.h:164 |
| reports[] | report.h:8 | STATE | `current_state.reports` (no alias; `s_report` is now a variant) | game_state.h:89 |
| scanned_prod | colbldg.h:159 | RETYPED | `game::colony_product` | colbldg.h:163 |
| ship_icon_player_id | mox.h:307 | GONE | — (751722b9) | — |
| something_interesting_happened[] | report.h:10 | STATE+alias | `report_progress.something_interesting_happened` | report.h:8; report_data.h:83 |
| star_bg_index | mox.h:408 | STATE+alias | `current_session.map.star_bg_index` | mox.h:399; session_state.h:39 |
| star_handle | colony.h:127 | RETYPED | `game::id_star` | colony.h:129 |
| sys_disp_scanned_star_handle | colony.h:131 | GONE | — (745cfb34) | — |
| sys_disp_star_handle | colony.h:130 | RETYPED | `game::id_star` | colony.h:132 |
| system_star_id | mox.h:313 | RETYPED | `game::id_star` | mox.h:311 |
| system_star_id_for_auto_select | mox.h:314 | RETYPED | `game::id_star` | mox.h:312 |
| talker_ambassador | dip_scrn.h:21 | RETYPED | `game::id_player` | dip_scrn.h:24 |
| temp_colony_idx | colony.h:79 | MOVED | `COLONY::screen_colony_id` (`id_colony`) | colony.h:80 |
| warn_about_cheaters | mainscr.h:48 | RETYPED | `game::player_bitmap` | mainscr.h:50 |
| winning_player | council.h:37 | RETYPED | `game::id_player` | council.h:37 |

Other new screen globals: `MOX::screen_star_id`, `screen_handoff_star` (`mox.h:718,721`), `game::received_combat_order` (`combat_fleets.h:22`), `COMBFIND::player_needs_to_attack` now `owner_bitmap (*)[MAX_STARS+1]` (`combfind.h:18`).

## 3. Struct changes (field level)

All six records moved out of packed `orion2.h` into their own headers and gained an `id` field and `operator==`. They are naturally aligned, so on-disk widths and native widths differ. Codecs: `*_serialization.h`, `player_network_serialization.h` (O2P5 player record, `PLAYER_TAG = 0x3550324f`, `player_network_serialization.h:11`).

**s_player** (base `orion2.h:1596-1761` → `player_data.h:16-191`)

| Field | Old | New |
|---|---|---|
| home_planet_id | int16 | `id_planet` (`:25`); roster init `{0}` to mimic zeroed slots (`:204`) |
| settlers[] | `s_settler_info{ SETTLER::value_type val }` packed 42-bit word (bits 0-15 source colony, 16-31 dest planet, 32-35 race, 36-39 eta, 40-41 job), mid-struct | moved to the end (`:187`); `s_settler_info{ id_colony source_colony; id_planet destination; uint8 race, eta, profession; }` (`settler_data.h:12-20`). Codec writes 11 bytes per settler (`SETTLER_BYTES`, `settler_data.h:9`) |
| last_attacker | int8 | `owner_slot` (`:55`) |
| just_established_contact | int8 | `player_bitmap` (`:72`) |
| offensive_stagepoint | int16 star index | `id_star` (`:76`) |
| officer_for_hire | int8 | `id_leader` (`:79`) |
| diplomacy_system[8] | int16 | `id_star[8]`, default NO_STAR (`:104`) |
| diplomacy_proposal_war_player[8] | int8 | `id_player[8]` (`:131`) |
| diplomacy_proposal_system_bribe[8] | int16 | `id_star[8]` (`:134`) |
| sneak_attack_planet | int16 | `id_planet` (`:138`) |
| sneak_attack_player, council_threat | int8 | `id_player` (`:140-141`) |
| reward_attack_player[8], trust_breaker_player[8] | int8 | `id_player[8]` (`:144,147`) |
| opportunity_planet_num[8] | int16 | **renamed** `opportunity_planet_id`, `id_planet[8]` (`:154`) |
| *_history[350] | literal 350 | `game::HISTORY_SAMPLE_CAPACITY` (= 350) (`:165-168`) |
| ignoring, warned_about_cheating_player | uint8/int8 | `player_bitmap` (`:171,182`) |
| council_voted_for, surrender_to | int8 | `id_player` (`:178-179`) |
| id | — | `id_player` (`:188`) |
| ship_designs[6] | packed `s_ship_design` | unpacked (`ship_data.h:18-36`); `previous_owner` uint8 → `owner_slot`; `picture_num` sbyte → int8. 99-byte fieldwise design codec **[cleanup.md]** |

`tech_fields[TECH_FIELD_COUNT]`, `tech_applications[TECH_APP_COUNT]` and the other fixed arrays are unchanged.

**s_colony** (base `orion2.h:325-377` → `colony_data.h:15-71`)

| Field | Old | New |
|---|---|---|
| owner, allocated_to | int8 | `id_player` (`:16-17`); unowned = NO_PLAYER (compare via `Encode_Player_Slot(...) != -1`) |
| planet | int16 | **renamed** `planet_id`, `id_planet` (`:18`) |
| officer | int16 | **renamed** `legacy_officer_slot` (`:19`), kept for the codec only; star administrators live on the star (`officer_id[]`) |
| pop[42] | `uint32_t` packed words | `s_colony_pop{ uint8 group; POP::e_prof profession; bool assigned, conquered; id_player original_owner; }` (`colony_pop.h:15-24`); `group` is a player slot or android/native group, not a race |
| producing[7], just_produced | int16 product codes (queued ship = `QUEUED_SHIP_BASE - row`) | `game::colony_product` tagged {code, ship-id} (`colony_product.h:9-18`); helpers `Queued_Ship_Key`, `Queued_Ship_Product`, `production::Code_Or`, `Legacy_Queued_Ship_Row` (`colony_product.h:21-39`) |
| id | — | `id_colony` (`:68`) |

`COLONY_POP_RACE_COUNT = 10` moved into `colony_data.h:13`.

**s_planet_data** (base `orion2.h:1992-2009` → `planet_data.h:7-27`): `colony_index` int16 → **`colony_id`** `id_colony` (default NO_COLONY); `star_index` int16 → **`star_id`** `id_star`; new `id`. `PLANET_INDEX_NONE` was removed from `orion2_consts.h`.

**s_ship_data** (base `orion2.h:2693-2716` → `ship_data.h:38-65`)

| Field | Old | New |
|---|---|---|
| owner | int8 | `owner_slot` (`:40`) |
| location | int16 (numeric ranges encoded orbit/flight/wormhole and star index) | **renamed** `position`, `game::s_ship_location{ e_ship_location kind; id_star star_id; e_ship_target target; }` (`ship_location.h:19-30`); `NO_SHIP_LOCATION` (`:30`). Old numeric decoder kept in `legacy_ship_location_codec.h` and `SAVEGAME::Convert_Legacy_Ship_Location` (`savegame.h:30`) |
| officer_index | int16 | **renamed** `officer_id`, `id_leader` (`:53`) |
| prior_jump_gate_destination | int16 | `id_star` (`:59`) |
| colonization_target | (was smuggled in a weapon slot) | new `id_planet` (`:61`) |
| id | — | `id_ship` (`:62`) |
| status | sbyte | int8; status 5 still means a retired or vacant hull (`ship_slots.h:28`) |

**s_star_data** (base `orion2.h:2824-2862` → `star_data.h:10-59`)

| Field | Old | New |
|---|---|---|
| owner, colonize_player | int8 | `owner_slot` (`:15,28`) |
| wormhole_star_id, next_wfi_in_list | int16 | `id_star` (`:21,31`) |
| blockaded, blockaded_by[8], visited, just_visited, ignore_colony_ships, ignore_combat_ships, has_colony, has_warp_field_interdictor, has_tachyon/subspace/stargate/jumpgate/artemis_net/dimensional_portal, is_stagepoint | uint8 bitmasks | `player_bitmap` (`:22-38`) |
| officer_index[8] | int8 | **renamed** `officer_id`, `id_leader[8]` (`:39`) |
| planet_index[5] | int16 | **renamed** `orbit_planet_ids`, `id_planet[5]` (`:43`) |
| relocate_ship_to[8] | int16 | `id_star[8]` (`:46`) |
| surrender_to[8] | int8 | `game::star_surrender_order` {recipient, kind ordered/none/proposed/unrecognized} (`star_surrender.h:7-27`) |
| id | — | `id_star` (`:56`) |

Helpers: `Has_Player_Colony`, `Has_Other_Colonies`, `Ignores_Combat_Ships` (`star_queries.h:82-92`).

**s_leader_data** (base `orion2.h:929-945` → `leader_data.h:6-38`): `player_index` int8 → **`employer`** `id_player` (`:21`); new `id` (`:22`); new `star_location` `id_star` and `ship_location` `id_ship` (`:23-24`). The old `int16 location` is kept for pool or historical values; `Clear_Location()` and `Set_Star_Location()` keep all three consistent (`:26-35`). Ship captain lookup goes through `game::Find_Leader_Ship`, `Assigned_Captain` and `Arrived_Captain` (`ship_ids.h:86-112`); positional projection uses `game::Leader_Assignment_Row` (`star_queries.h:41-46`).

**Other records:** `s_event_data` gained typed targets (`planet_target`, `colony_target`, `star_target`, `ship_target`) beside `target_id` (`event_progression.h:10-23`), and `player_idx` int8 became `player` `id_player`. `s_antaran`: `field6_0x3c` became `invasion_check_suppressed` and `attack_notified_mask` became a `player_bitmap` (`antaran_progression.h:9-23`). `s_report` is a variant with typed ids (`report_data.h:16-71`). Messages: `s_message` variant; `s_MSG` remains the draft/wire view and uses `unaligned::field<>` for ids (`message_data.h:10-118`). Remaining packed types: `s_movable_box` (`session_state.h:8-28`) and `s_MSG`; `cleanup.md` says to drop `unaligned::field<T>` as records unpack.

## 4. Function signature changes

Pattern (commits 7ef49bb0 "Pass game state directly to strategic AI", 9ed1bb1b "Require explicit state for ship range and ETA refresh", cea42456, 6fbc1a7a, 9376aa78 "Complete detached ... inputs", 5ef06a82 "Remove unused live-state overloads"):
- Indices become typed ids: `int16_t player_idx` → `game::id_player`, `s_colony*` alone → `(id_colony, s_colony*)`, `int16 leader_idx` → `id_leader`, product `int16` → `colony_product`.
- Rules that must run on a detached world get a leading `game::s_game_state& world` (or `const&`, or `*` in AIDATA). Values that used to come from `MOX::settings` or globals become explicit parameters: `int16_t difficulty`, `strategic_combat`, `int32_t stardate`, or small context structs `game::s_planning_context` (nebulas, flux, anomaly star, plague colony; `planning_context.h:10-15`) and `game::s_tech_grant_context` (`tech_grant_context.h:6-12`).
- The old no-state `__cdecl` overload is usually **kept** as a live-world wrapper (for example `colcalc.h:417` `Pre_Import_Computing(id_colony, s_colony*)` beside `colcalc.h:14`; `officer.h:199-201` has three `Kill_Officer` overloads). `reviews.md` warns about "overloads that silently supply the singleton".
- RNG on a detached world: `game_random::Random(world, max)` advances `world.random_seed` (`random.h:40-42`).
- `game::s_view` and `legacy_world::World()` are gone. AI takes `game::s_game_state*` directly: `AIDATA::Compute_AI_Data(s_state*, s_game_state*, difficulty, strategic_combat, stardate[, planning])` (`aidata.h:106-107`), where base had `Compute_AI_Data(s_state*, const game::s_view*)` (base `aidata.h:108`).

Headers with the most `s_game_state&/*` parameters: colcalc.h 53, ship_ids.h 22, initship.h 18, aimove.h 18, aidudes.h 18, officer.h 16, events.h 16, aipower.h 16, ship_slots.h 15, aidata.h 15, aibuild.h 13, star_queries.h 12, shipmove.h 11, aidesign.h 11.

Sampled before/after (reference counts at SR in brackets, from `git grep -cw`):

| Function [refs] | base | SR |
|---|---|---|
| Owned_Officer_Level [65] | (int slot) | `(const s_game_state&, id_leader)` + int-slot inline (`officer.h:89-91`) |
| Update_Player_Stats [23] | `(s_player*)` (base colcalc.h:470) | `(s_game_state&, s_player*, int16 difficulty)` (`colcalc.h:17`) + live `(s_player*)` (`:492`) and `(world, s_player*)` (`:638`) |
| Planet_Max_Population_For_Player [20] | (indices) | `(const s_game_state&, const s_planet_data*, id_player)` (`colcalc.h:10`) |
| Pre_Import_Computing [18] | `(s_colony*)` (base colcalc.h:395) | `(world, id_colony, s_colony*, difficulty)` (`colcalc.h:14`), live `(id_colony, s_colony*)` (`:417`) |
| Kill_Officer [18] | `(int16 leader_idx)` (base officer.h:169) | `(id_leader)`, `(s_game_state&, id_leader)`, `(int16 slot)` (`officer.h:199-201`) |
| Colony_Product_Cost [15] | `(s_colony*, int16 product)` (base colcalc.h:288) | `(const world&, s_colony*, colony_product)` (`colcalc.h:23`), live (`:308`) |
| Officer_Cost [12] | `(int16 player, int16 leader)` (base officer.h:112) | `(const s_game_state&, id_player, id_leader)` (`officer.h:142`) |
| Pass_Out_Imports [12] | `(int16 player, s_colony*)` (base colcalc.h:402) | `(world, id_player, id_colony, difficulty)` (`colcalc.h:16`) |
| Recalculate_Colony_And_Player [11] | — | `(world, id_colony, difficulty)` (`colcalc.h:13`) |
| Update_Ship_ETAs [8] | `(int16 player)` (base shipmove.h:69) | `(world, id_player)` and `(world, id_player, span<const s_nebula>)` (`shipmove.h:69-70`) |
| Choose_Tech_Application [7] | `(int16 player)` (base newtech.h:60) | `(id_player)` live (`newtech.h:48`), `(world, id_player, const s_research_context&)` (`:55`) |
| Player_N_Turns_From_Star_To_Star [6] | `(int16 player, int16 star, int16 star)` (base shipmove.h:56) | `(const state&, id_player, id_star, id_star)` (`shipmove.h:56`) |
| Assign_Leader_To_Ship [6] | `(s_player*, s_leader_data*, s_ship_data*, eta)` (base officer.h:203) | `(s_game_state&, id_leader, s_ship_data*, eta)` (`officer.h:239`) |
| Update_All_Ship_Ranges [5] | `()` (base shipmove.h:25) | `(s_game_state&)` only (`shipmove.h:31`) |
| Event_Check_Comet [4] | `(int16 target)` (base events.h:66) | `(const state&, id_colony)` (`events.h:69`) |
| Init_Events | `()` (base events.h:63) | `(s_game_state&, uint32 stardate)` (`events.h:66`) |
| Ship_Range | `(s_ship_data*)` | `(const state&, s_ship_data*)` (`shipmove.h:60`) |

## 5. Save format

- **Versions** (`savegame.h:9-13`, `serialization.h:5`, `savegame.cpp:36-42`): header `0xE0` = classic (version 0), `0xE1` = versioned. Released Redone v1-v8 are read through the historical codecs. `GAME_ORIGIN_VERSION = 8` (released main, positional records plus the required origin section). **SR writes `CURRENT_VERSION = KEYED_STATE_VERSION = 9`** (4ea560fa "Move keyed saves to version 9 after main rebase"). A file newer than 9 is refused with a message (`savegame.cpp:1180-1187`). Interim branch saves (pre-rebase "keyed v8", early v9) are explicitly **not** supported **[cleanup.md]**.
- **Legacy import**: v0 (classic layout: 72 stars, 500 ships, 25 freight records, 4-byte settlers via `Decode_Classic_Settler`; static_asserts at `savegame.cpp:48-58`) and v1-v8 all still load. Fixtures `tests/data/savegame_v0.sav` … `savegame_v8.sav` are checked by `test_savegame_compatibility`; the v0 fixture is synthetic patterned bytes (`tests/data/savegame_fixtures.md`). The code names no original game patch level (1.31/1.5); "classic" is the only label. On import, ids are derived from slots and legacy references are bound once (`Import_Colony_Queue`, `Import_Leader_Ship_Assignments`, `Repair_Legacy_Colony_Links`, `savegame.cpp:832,885`).
- **v9 keyed codecs**: each roster is written as a count, the next id, then an id before each record (planets, colonies `Read_Keyed_Colony_Block`, ships with `next_ship_id`, `savegame.cpp:829-860`). Ship locations are written as tags plus `id_star`; freight writes an explicit 32-bit source; event targets are written with typed fields (`event_serialization.h:88`); the two unused Antaran words are dropped (`savegame.cpp:943`). Codecs live in `src/game/*_serialization.h`, `star_surrender_codec.h` and `legacy_ship_location_codec.h`; the entry points are `Write_Game_State`/`Read_Game_State` (`savegame.cpp:744,821`). Session presentation (`current_session.map`, the UI lock) is still saved.
- **Extension sections** (`save_sections.h:14-25`, unchanged except one addition): `CONF`, `LUA `, `ORIG` and the new **`ALLO`** (`SECTION_TYPE_ALLOCATION = 0x4f4c4c41`, `:23`), required for online (game_type 2/3) v9 saves; it carries creation allowances (`savegame.cpp:1158-1159,1361-1371`). Reader behaviour (`savegame.cpp:1305-1385`): a section with an unknown type or version is **skipped if not flagged required**, and the save is refused if it is required. Skipped sections are not re-emitted on resave.
- **Fork sections**: no numeric range is reserved in code. Main added `docs/content/development/save-extensions.md` (a45fad30, 2026-12-04, present at SRBASE and unchanged at SR). It reserves the single type **`XTRA` (0x41525458)** with a namespaced envelope (u16 blob version, u16 id length, ASCII id such as `com.example.antares.ui`, blob), never required, and skipped and dropped by Redone. There is no `XTRA` constant in code at SR; it rides the generic "unknown optional section" path.

## 6. Multiplayer wire

- **Wire version**: `NETPROTO::GAME_WIRE_VERSION = "orion2re-keyed/1"` (`game_wire_version.h:8`), with the comment "Keep this handshake stable during the unreleased keyed protocol refactor". It is an exact `memcmp` of the whole string (`:18-21`), with no capability bits. It replaces `GAME_BUILD_DATE` in all three places that compared build dates at base: the router `build_string` (`netcode.cpp:380-381`; base `netcode.cpp:379`), setup packets `START_GAME`/`PLAYER_SETUP` (`netstart.cpp:395,771`, checked at `mainscr_network.cpp:110,555`, with failure "Incompatible multiplayer protocol version"), and the Lua network identity (`lua_network.cpp:157`). `GAME_BUILD_DATE` is still defined (`consts.h:69`) but is no longer a network key. Commits: 19a70cac (2026-11-20, "Gate multiplayer setup on an explicit wire version"), 9ecffcfa (snapshots versioned by the handshake, with no separate snapshot tag), e570f267 (kept at /1).
- **Router**: `src/network` is untouched by SR. Admission still compares `build_string`, which now carries the wire string.
- **Keyed packets and snapshots**: snapshots carry real keyed ship records plus row-ordering hints rather than `MAX_SHIPS` vacant rows. Incremental orders, combat participants and casualties, targeted colonies and star orders carry full-width keys; players use the `O2P5` record (`player_network_serialization.h:11`). Encode entry: `NETMOX::Encode_Broadcast_Game_Data_Snapshot` (`netmox.h:108`). Online creation uses peer id lanes plus host-issued allowances (`s_multiplayer_creation_budget`, `game_state.h:27-37`; `entity_allocation.h`). Mostly **[cleanup.md, Ships/Multiplayer]**; I did not audit packet structs one by one.
- **Unknown packet ids**: still dropped. `NETMOX::Receive_Message` routes by range (≥2000 diplomacy, ≥1000 tactical, else main; `netmox.cpp:418-424`, same structure as base `netmox.cpp:392-398`). `Main_Receive_Message` switches with no `default` (falls through and ignores), `Tactical_Combat_Receive_Message` switches on known ids, and `Diplomacy_Receive_Message` returns for out-of-range codes and ignores unknown codes (`dip_scrn.cpp:2489-2490`). Nothing exits on an unknown id. A new membership pre-check returns early for some known ids from non-roster senders (`mainscr_network.cpp:79-101`). This is a code reading, not a documented guarantee.
- **Config identity**: `src/config` is unchanged by SR. 705247eb (main, 2026-12-04, "Fixes #58") writes v3 sparse identities without global schema ids, so local-only schema additions no longer change `synchronized_config_hash`. It also verifies v1/v2 hashes on restore and keeps the save container at v8. This is in SRBASE and carried into SR.

## 7. RNG and turn clock

- The authoritative seed is `current_state.random_seed` (`game_state.h:42`). `game_random::Get/Set_Random_Seed/Random` read and write it (`random.cpp:4-20`). `Random(world, max)` uses `world.random_seed` for a detached world and the live path otherwise (`random.h:40-42`). `Random_From_Seed(uint32_t& seed, max)` is public (`random.h:9-17`), so any code can run a private LCG stream.
- Cosmetic stream: `game_random::Cosmetic_Random(max)` uses a function-static seed initialised from `time()` (`random.cpp:22-25`). It is separate from rules RNG and existed at base too. Plasma lines use a local seed (8d3f52ac). Drawing code can keep its own generator.
- `saved_random_seed`, `Save_Random_Seed` and `Restore_Random_Seed` are removed. Callers use `auto s = Get_Random_Seed(); … Set_Random_Seed(s);` (`colbldg.cpp:571/673`, `score.cpp:1028/1061`).
- `start_of_game_seed` moved into `rules` (`game_rules.h:15`); the rules are copied from settings with `MOX::Read_Rules` (`mox.h:759`). `MOX::settings` still exists as new-game defaults and preferences; `current_state.rules` (139 refs) is the active copy.
- Clock: `current_state.stardate` (183 refs); the save header still carries the stardate (`s_metadata`, `savegame.h:19-25`).

## 8. PR #43 thread (checked 2026-12-14)

The PR is OPEN, WIP, head 068ead04, with an empty body. The only issue comment is Crono141's on 2026-12-04T15:45Z; there are no replies, no reviews and no review comments. Per question:

| Q | Answered in words? | Answered in code? |
|---|---|---|
| 1. Config identity covers only synchronized settings, in v9 | No | **Yes, on main the same day**: 705247eb (17:02Z) "Scope synchronized config identity to snapshot paths", Fixes #58; #58 closed without a comment. It is already in our base and carried by SR. |
| 2. Protocol version separate from build date, capability bits, unknown ids still dropped | No | **Partly, predating the question**: 19a70cac (2026-11-20) swaps `GAME_BUILD_DATE` for `GAME_WIRE_VERSION` everywhere. It is an exact string with **no capability bits**, marked unreleased. Unknown ids are still ignored (section 6), but this is not promised anywhere. |
| 3. Reserved extension section ids for forks | No | **Yes, as docs on main**: a45fad30 (17:13Z, 1.5 h after the comment) reserves `XTRA` with namespaced ids (section 5). There is no numeric range and no code constant. |
| 4. Carry tech/event counts in saves | No | **No**: the static_asserts are unchanged (`orion2_consts.h:1444-1461`: EVENT_COUNT 36, TECH_APP_COUNT 212, TECH_FIELD_COUNT 83, …) and the records keep the fixed arrays. |

## 9. Unfinished or in flux on SR

- The PR is titled WIP, and the branch is force-pushed (no merge commits: main is integrated by rebasing, e.g. 4ea560fa on 2026-11-29 and 2cc60135 on 2026-12-13). The wire string is explicitly "unreleased". Pin by SHA.
- `cleanup.md` open items (9f9db194 and later): pass `s_game_state` through the remaining singleton callers (officer rules/UI, combat, ship/colony/turn services, event messages, Lua, debug UI, resource reload, save/network entry points); `Assign_Empire_Building`; the colony recalculation and NPC ship creation inside AI ("A direct AI entry point does not yet make the whole AI turn safe on a detached state").
- Ships: remove deprecated `Ship_Row` and `Ship_Key_At_Row` (still 23 and 37 refs); port positional combat and UI consumers to keyed destinations; retire the `ship_ids.h` row-based compatibility paths; **Linux GCC build and tests not rerun**; **no live two-peer `/4` session yet**.
- Stars: convert the remaining positional combat/movement entry points and the player stagepoint/diplomacy references (`Star_Key_At_Row` 319 refs and `Star_Row` 191 refs remain); verify Lua stable ids across galaxy edits.
- Move state ops into top-level domain namespaces (`ships`, `stars`, `production`) rather than `game::`. So `game::Star_Key_At_Slot`, `game::Create_Colony` and similar names are likely to move.
- Ruleset/Lua ownership: tie the CONFIG and LUA snapshots to the same world; split mutable rule tables (`*_config.cpp`, `TECHDATA`) from records.
- Combat context extraction (tactical globals `combat_data`, `qcombat_data`, combat turn/grid) and localising calculation scratch (`newtech::best_category`, `spy::spy_bonuses`, `maintain::ship_worths`, …).
- Settings model: split `s_settings` into preferences, new-game defaults and network prefs, possibly with a new preferences file format replacing `ORION2RE.SET`. This is a proposal only.
- Verification items: two-world tests per ownership category; 100- and 150-turn baselines.
- No `TODO`/`FIXME` markers were added in code; all tracking is in `cleanup.md` and `reviews.md`.
