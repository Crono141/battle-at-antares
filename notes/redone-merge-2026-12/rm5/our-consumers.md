# Our consumers of upstream game state (OURS = origin/main 0e02f760, THEIRS = 068ead04 redone/state-refactor)

Read-only inventory, 2026-12-14. Scope: `src/antares/*`, `src/antares/render/*`, `src/launcher/*`,
`frontend/godot/src/*` (C++), GDScript in `frontend/godot/project/packages/antares-ui/`, our unit
tests, and `tools/antares-mcp/`. Merge base of the two refs: 705247eb. Method: `git grep` / `git show`
on both refs plus small parsers (scratch scripts in `notes/antares/rm5/data/consumers/`:
`scan.py`, `fields.py`, `hooks.py`, `verbs.py`; raw data `perfile.json`, `fields.json`, `hooks.json`,
`verbs_idx.txt`).

Caveats: counts are textual. "W" counts only direct assignments through the global
(`MOX::x[..].f = ...`); writes through local `s_player&` references are listed separately
(section 2), and most mutation goes through the rules hooks in section 5. Our code reaches the globals only as `MOX::name`
(no `using namespace MOX`, no `namespace MOX {` blocks in our files).

## 0. Totals

| Measure | Number |
|---|---|
| Our source files touching `MOX::` state | 24 of 122 (src/antares incl. render, launcher, godot C++; .cpp and .h) |
| `MOX::` references in those files | 1495 |
| ... to symbols **gone** at 068ead04 (player, colony, star, ship, planet, leaders, PLAYER_NUM, NUM_*, planet_count, stardate, combat_attacker/defender_player, bill_savegame, disallow_saves_code, MAP_MAX_X/Y, NUM_NEBULAS, nebula, animated_star) | **857** in 23 files |
| ... to symbols whose **type changed** to a typed id (cmbt_colony_id, eta_star_id, net_destination, system_star_id_for_auto_select) | 17 in 4 files |
| ... to symbols now `inline auto&` aliases into `game::current_session` (game_type, moveable_box, cur_map_x/y/scale, max_map_scale): source-compatible | 87 in 12 files |
| ... to unchanged globals (settings, current_screen, combat_data, cur_ship, ...) | 498 |
| ... to NETMOX/diplomacy functions via `MOX::` (all still exist; most signatures now take `id_player`) | 36 |
| Other-namespace globals changed or gone (COLONY::colony_handle/planet_handle/star_handle/orbit_temp, COLBLDG::current_item, COLMOVE::cluster_colony_n, PLNTSUM::last_ship_moved, MAINSCR::warn_about_cheaters, game::current) | 35 refs in 8 files |
| Bridge verbs (commands + queries) | 141; **93** take or return an entity index |
| Upstream functions we call | 500 functions / 966 call sites; **146 changed + 10 removed upstream (267 call sites)**, 27 fork-added, 317 unchanged |
| Struct fields we read directly that changed or vanished | 34 fields (8 gone, 26 retyped, of which 4 only sbyte→int8_t), ≈375 reads |
| Our unit tests touching `MOX::` (37 test files include antares headers) | 342 refs, 212 to gone symbols (galaxy_queries_test 61, fleet_orders_test 41, report_test 72 ...); `tests/fixtures/game_state.h` builds dense `std::vector<s_*>` arrays and includes `game/legacy_world.h`, which is **gone** at 068ead04 |
| Files with **zero** exposure | all 23 `src/antares/render/*`, all 17 `src/launcher/*`, and in src/antares: chat_conversations, control, game_files, game_install, gog, hd_packs, identity, manifest, native_script, package_catalog, packages, profile_file, save_summary, script_capture, settings_docs, sprites (calls `COMBINIT::Load_Combat_Ship_Palette` only), updates, user_folder(+_vfs), utf8_files, cosmetic_random.h, *_trace.h; godot `register_types.cpp` |

## 1. Per our file: upstream state symbols used

Status: `GONE` = no longer declared at 068ead04; `type` = still declared, retyped to a typed id;
`alias` = `inline auto& x = game::current_session...` (still compiles as `MOX::x`); `yes` = unchanged
declaration; `fn` = function; `*` = the array survives but its element struct changed
(`s_combat_data`: `ship_idx`, `officer_idx` gone, `owner`/`previous_owner` → `owner_slot`;
`s_missile.owner` → `unaligned::field<owner_slot>`; `s_movable_box` gains `star_id` (id_star), see 2.6).
Where the gone globals went: `PLAYER_NUM` → `game::current_session.local_player` (id_player);
`disallow_saves_code` → `current_session.save_load_ui_lock_code`; `player/planet/colony/ship/star/leaders`,
`stardate`, `random_seed` → `game::current_state` (`players` std::array, `planets`/`colonies`/`ships`/`stars`
std::map keyed by id, `leaders` std::array, `player_count`, `planet_order`, `star_order`, `ship_slots`);
`MAP_MAX_X/Y`, `nebula`, `NUM_NEBULAS` → `current_state.geometry` (`max_x`, `max_y`, `nebulas`, `nebula_count`);
`combat_attacker_player/combat_defender_player` → per-battle `combat_attacker_id`/`combat_defender_id`
(owner_slot) in `orion2.h` battle structs; `bill_savegame` and `animated_star` have no successor global.

#### Queries (read side)

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/galaxy_queries.cpp | 240 | 162 / 4 / 7 / 67 | PLAYER_NUM(63,GONE) settings(38 W7,yes) player(24,GONE) star(20,GONE) leaders(12,GONE) NUM_STARS(8,GONE) planet(7,GONE) colony(6,GONE) planet_count(6,GONE) ship_node(5,yes) ship(5,GONE) system_star_id_for_auto_select(4 W3,type) FULL_DRAW_SCREEN_FLAG(4 W4,yes) NUM_PLAYERS(3,GONE) moveable_box(3 W1,alias*) MAP_MAX_X(2,GONE) MAP_MAX_Y(2,GONE) star_fields_dim(2,yes) ship_icon_count(2,yes) ship_icon(2,yes) planet_size_string(2,yes) planet_climate_string(2,yes) mineral_class_string(2,yes) planet_gravity_string(2,yes) planet_special_string(2,yes) NUM_COLONIES(2,GONE) first_field_in_group(2,yes) NUM_NEBULAS(1,GONE) nebula(1,GONE) rot_plan_dim(1,yes) cur_map_x(1,alias) cur_map_y(1,alias) cur_map_scale(1,alias) max_map_scale(1,alias) skill_data(1,yes) |
| src/antares/colony_queries.cpp | 102 | 91 / 0 / 0 / 11 | colony(45 W1,GONE) player(20,GONE) planet(11,GONE) ship(6,GONE) NUM_COLONIES(3,GONE) PLAYER_NUM(3,GONE) star(3,GONE) screen_data(3 W2,yes) planet_size_string(2,yes) planet_climate_string(2,yes) mineral_class_string(2,yes) planet_gravity_string(1,yes) planet_special_string(1,yes) **Other ns:** COLONY::colony_handle(6,type) COLONY::planet_handle(3,type) COLONY::star_handle(3,type) COLONY::orbit_temp(3,GONE) COLBLDG::current_item(4,type) COLMOVE::cluster_colony_n(3,type) |
| src/antares/planet_queries.cpp | 31 | 22 / 0 / 0 / 9 | planet(7,GONE) PLAYER_NUM(5,GONE) scroll_bar(3 W2,yes) player(3,GONE) star(2,GONE) ship(2,GONE) planet_special_string(2,yes) planet_count(2,GONE) colony(1,GONE) planet_climate_string(1,yes) planet_gravity_string(1,yes) mineral_class_string(1,yes) planet_size_string(1,yes) **Other ns:** PLNTSUM::last_ship_moved(4,type) |
| src/antares/fleet_panel_queries.cpp | 43 | 42 / 0 / 0 / 1 | PLAYER_NUM(10,GONE) player(7,GONE) NUM_STARS(7,GONE) ship(5,GONE) star(5,GONE) NUM_SHIPS(2,GONE) leaders(1,GONE) planet_count(1,GONE) planet(1,GONE) NUM_COLONIES(1,GONE) colony(1,GONE) NUM_PLAYERS(1,GONE) mouse_list_arrow(1,yes) **Other ns:** game::current(2,GONE) + legacy_world::Ship_Id/Player_Id |
| src/antares/empire_panel_queries.cpp | 94 | 58 / 0 / 2 / 11 | PLAYER_NUM(13,GONE) ship(13,GONE) player(12 W3,GONE) leaders(9,GONE) star(7,GONE) officer_scrn_type(3 W2,yes) ship_node(3,yes) No_AI_Diplomacy_Allowed(3,fn) Net_May_Begin_Human_Diplomacy(3,fn) Human_Hit_Next_Turn(3,fn) Net_End_Human_Diplomacy(3,fn) ship_stack_start(2,yes) NUM_PLAYERS(2,GONE) treaty_labels(2,yes) Net_May_Begin_AI_Diplomacy(2,fn) game_type(2,alias) NUM_STARS(1,GONE) ship_stack_count(1,yes) NUM_SHIPS(1,GONE) Net_Request_AI_Diplomacy(1,fn) Net_Cancel_AI_Diplomacy_Request(1,fn) Net_Cancel_AI_Diplomacy_Confirmed(1,fn) Net_End_AI_Diplomacy(1,fn) Net_Request_Human_Diplomacy(1,fn) Allowed_To_Cancel_Human_Diplomacy(1,fn) Human_Diplomat_Says_Wait(1,fn) Net_Human_Rejected_Diplomacy(1,fn) Net_Cancel_Human_Diplomacy_Request(1,fn) |
| src/antares/info_queries.cpp | 46 | 35 / 0 / 0 / 11 | player(14,GONE) PLAYER_NUM(8,GONE) NUM_PLAYERS(6,GONE) bill_savegame(4,GONE) help_category_labels(4,yes) stardate(3,GONE) settings(2,yes) special_ability_names(2,yes) personality_labels(1,yes) objective_labels(1,yes) government_labels(1,yes) |
| src/antares/design_queries.cpp | 65 | 25 / 0 / 0 / 40 | PLAYER_NUM(19,GONE) design_screen_replacement_slot(8 W6,yes) scroll_bar(7 W2,yes) player(6,GONE) weapon_mod_field_status(6 W2,yes) weapon_filter(5 W2,yes) design(3 W2,yes) refit_ship(3 W2,yes) current_screen(2 W1,yes) design_choice_items(2,yes) cur_combat_x(2 W2,yes) design_choice_item_selected(1,yes) settings(1,yes) **Other ns:** game::current(2,GONE) + legacy_world::Player_Id (legacy_ids.h, still there) |
| src/antares/save_queries.cpp | 19 | 5 / 0 / 3 / 11 | save_game_description(3,yes) settings(3 W2,yes) game_type(3,alias) current_screen(3 W2,yes) disallow_saves_code(2,GONE) PLAYER_NUM(2,GONE) return_screen(2 W1,yes) player(1,GONE) |
| src/antares/popup_preview.cpp | 47 | 40 / 0 / 1 / 6 | colony(14 W1,GONE) player(5,GONE) planet(5,GONE) star(5 W2,GONE) NUM_COLONIES(3,GONE) return_screen(3 W2,yes) PLAYER_NUM(2 W1,GONE) NUM_PLAYERS(2,GONE) current_screen(2 W1,yes) NUM_STARS(1,GONE) game_type(1,alias) screen_data(1 W1,yes) planet_count(1,GONE) NUM_SHIPS(1,GONE) ship(1,GONE) **Other ns:** COLONY::orbit_temp(1,GONE) |

#### Commands / bridge core

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/commands.cpp | 84 | 46 / 0 / 13 / 22 | player(17 W1,GONE) PLAYER_NUM(14,GONE) game_type(13 W2,alias) ship(7,GONE) current_screen(5 W5,yes) return_screen(3 W2,yes) temp_star_handle(3 W3,yes) NUM_PLAYERS(2,GONE) NUM_STARS(2,GONE) officer_scrn_type(2 W1,yes) settings(2 W2,yes) Human_Abdicates(2,fn) NUM_SHIPS(2,GONE) auto_turn_exit(1 W1,yes) global_exit_field(1 W1,yes) disallow_saves_code(1,GONE) screen_data(1 W1,yes) dont_draw_main_screen_to_back(1 W1,yes) refit_ship(1 W1,yes) first_design_screen_call(1 W1,yes) stardate(1,GONE) Humans_Requesting_Diplomacy(1,fn) net(1,yes) |
| src/antares/commands_internal.h | 1 | 1 / 0 / 0 / 0 | player(1,GONE) |
| src/antares/native.cpp | 75 | 29 / 1 / 12 / 32 | current_screen(15 W1,yes) game_type(12,alias) player(9,GONE) PLAYER_NUM(6,GONE) FULL_DRAW_SCREEN_FLAG(6 W6,yes) net(4,yes) given_chance_to_rename_home_star(2 W1,yes) stardate(2,GONE) planet(2,GONE) NUM_COLONIES(2,GONE) colony(2,GONE) at_least_one_tactical_combat(1 W1,yes) first_fleet_movement_icon(1 W1,yes) eta_star_id(1 W1,type) stencil_box_id(1 W1,yes) draw_main_screen_stencilled(1 W1,yes) animated_star(1 W1,GONE) draw_main_screen_to_back(1 W1,yes) NUM_PLAYERS(1,GONE) Mox_Net_Update(1,fn) leaders(1,GONE) star(1,GONE) NUM_STARS(1,GONE) planet_count(1,GONE) **Other ns:** MAINSCR::warn_about_cheaters(2,type) |

#### Fleet orders

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/fleet_orders.cpp | 125 | 78 / 2 / 11 / 34 | ship(19 W1,GONE) PLAYER_NUM(18,GONE) star(11 W1,GONE) moveable_box(11 W3,alias*) planet(10,GONE) ship_stack_start(6,yes) colony(6,GONE) ship_node(5,yes) ship_stack_count(4,yes) NUM_STARS(4,GONE) draw_main_screen_to_back(4,yes) player(3,GONE) fleet_box_ship_stack(3 W2,yes) planet_count(3,GONE) NUM_SHIPS(2,GONE) settings(2,yes) eta_star_id(2 W2,type) just_moved_stack(2 W2,yes) first_node_ptr_in_stack_(2 W2,yes) leaders(1,GONE) ship_icon_count(1,yes) ship_icon(1,yes) NUM_PLAYERS(1,GONE) fleet_ship_scanned(1 W1,yes) first_time(1 W1,yes) screen_data(1 W1,yes) current_screen(1 W1,yes) **Other ns:** COLONY::orbit_temp(1,GONE) |

#### Combat

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/combat_native.cpp | 193 | 35 / 10 / 2 / 144 | combat_data(27,yes*) cur_ship(20,yes) combat_total_ship_count(16,yes) cur_combat_x(10 W3,yes) cur_combat_y(10 W3,yes) combat_attacker_player(9,GONE) missile(9,yes*) player(7,GONE) cmbt_colony_id(7,type) combat_defender_player(6,GONE) combat_grid_width(5,yes) combat_grid_height(5,yes) PLAYER_NUM(4,GONE) net_flag(4,yes) star(4,GONE) auto_combat_flag(4 W1,yes) speedx2_flag(3 W1,yes) auto_combat(3 W1,yes) combat_grid(3,yes) super_fast_flag(3 W1,yes) net_destination(3,type) colony(2,GONE) game_type(2,alias) combat_init(2,yes) NUM_STARS(2,GONE) tactical_net_choice(2 W1,yes) Net_Debug_Log(2,fn) combat_near_x(2 W1,yes) combat_near_y(2 W1,yes) combat_mid_x(2 W1,yes) combat_mid_y(2 W1,yes) combat_far_x(2 W1,yes) combat_far_y(2 W1,yes) planet(1,GONE) settings(1 W1,yes) combat_turn(1,yes) in_nebula_flag(1,yes) missile_warning(1,yes) ship_turn_order(1,yes) missile_hit_radius(1,yes) |
| src/antares/beam_bench.cpp | 4 | 0 / 0 / 0 / 4 | speedx2_flag(2 W1,yes) combat_data(1,yes*) net_flag(1,yes) |

#### Multiplayer / hotseat / chat / lobby

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/multiplayer_lobby.cpp | 53 | 4 / 0 / 18 / 31 | game_type(18 W5,alias) settings(15 W5,yes) net(8 W4,yes) current_screen(7 W7,yes) NUM_PLAYERS(2,GONE) return_screen(1 W1,yes) player(1 W1,GONE) PLAYER_NUM(1,GONE) |
| src/antares/hotseat.cpp | 37 | 30 / 0 / 2 / 5 | player(10 W2,GONE) PLAYER_NUM(4 W1,GONE) NUM_PLAYERS(4,GONE) star(3,GONE) current_screen(2 W2,yes) return_screen(2 W2,yes) planet(2,GONE) stardate(2,GONE) game_type(2 W2,alias) stardate_at_beg_of_turn(1 W1,yes) combat_attacker_player(1,GONE) combat_defender_player(1,GONE) NUM_STARS(1,GONE) NUM_COLONIES(1,GONE) colony(1,GONE) |
| src/antares/net_chat.cpp | 40 | 36 / 0 / 0 / 1 | player(15,GONE) PLAYER_NUM(14,GONE) NUM_PLAYERS(6,GONE) Mox_Send_Message(3,fn) net(1,yes) stardate(1,GONE) |
| src/antares/net_status.cpp | 15 | 13 / 0 / 0 / 2 | player(5,GONE) stardate(4,GONE) NUM_PLAYERS(2,GONE) PLAYER_NUM(2,GONE) net(1,yes) in_receive_message(1,yes) |
| src/antares/lobby.cpp | 64 | 14 / 0 / 12 / 38 | game_type(12 W2,alias) current_screen(11 W11,yes) settings(9 W2,yes) screen_seg(8,yes) return_screen(4 W4,yes) player(3,GONE) star(2,GONE) planet(2,GONE) colony(2,GONE) ship(2,GONE) leaders(2,GONE) special_ability_names(2,yes) race_names(2,yes) disallow_saves_code(1,GONE) FULL_DRAW_SCREEN_FLAG(1 W1,yes) government_labels(1,yes) |

#### Todo

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/todo.cpp | 96 | 79 / 0 / 4 / 9 | PLAYER_NUM(26,GONE) player(15,GONE) colony(7,GONE) planet(7,GONE) stardate(5,GONE) star(4,GONE) game_type(4,alias) planet_count(4,GONE) FULL_DRAW_SCREEN_FLAG(4 W4,yes) NUM_STARS(3,GONE) NUM_COLONIES(3,GONE) settings(3,yes) leaders(3,GONE) Humans_Requesting_Diplomacy(2,fn) NUM_PLAYERS(2,GONE) planet_special_string(2,yes) Accept_Diplomacy_Request(1,fn) Refuse_Diplomacy_Request(1,fn) **Other ns:** MSG_::msgs(2,alias) |

#### Saves / traces

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/rules_trace.cpp | 2 | 2 / 0 / 0 / 0 | stardate(2,GONE) |

#### Host / Godot C++

| File | MOX refs | gone / type-changed / alias / unchanged | Symbols (count, W = direct writes, status) |
|---|---|---|---|
| src/antares/host.cpp | 9 | 9 / 0 / 0 / 0 | NUM_STARS(4,GONE) star(2,GONE) player(2,GONE) NUM_PLAYERS(1,GONE) |
| frontend/godot/src/antares_game.cpp | 10 | 1 / 0 / 0 / 9 | cur_ship(5,yes) combat_data(2,yes*) current_screen(1,yes) combat_total_ship_count(1,yes) PLAYER_NUM(1,GONE) |

`src/antares/render/*` (23 files), `src/launcher/*` (17 files), `save_summary.cpp`: **zero**. The launcher's
only contact is the save file: `save_summary.cpp:104-110` reads `SAVEGAME::s_metadata` header bytes
(description, stardate, game_type, version) — that header is unchanged at 068ead04, but
`SAVEGAME::CURRENT_VERSION` goes 8 → 9 (`SERIAL::KEYED_STATE_VERSION`), so `summary->version >
CURRENT_VERSION` (save_summary.cpp:111) and every rules-replay `State_Hash` baseline move with it.

## 2. Index semantics we depend on

### 2.1 Dense-array loops and bounds checks (`for i < NUM_*`, `x < NUM_*`)

| Count | Where (file:line) | Assumption |
|---|---|---|
| `NUM_COLONIES` loops | colony_queries.cpp:584, 829; todo.cpp:142, 198; hotseat.cpp:155 | colony slot 0..N-1 dense, holes have `owner < 0` / `planet < 0` |
| `NUM_SHIPS` loops | commands.cpp:543; fleet_panel_queries.cpp:184; popup_preview.cpp:201 | ship slot dense; dead ships are slots kept with status (`Ship_Alive(i)`) |
| `NUM_STARS` loops | galaxy_queries.cpp:179, 223, 1141; empire_panel_queries.cpp:93; fleet_panel_queries.cpp:382; host.cpp:256; hotseat.cpp:145 | star slot dense |
| `planet_count` loops | planet_queries.cpp:120 | planet slot dense |
| `NUM_PLAYERS` loops | 25 sites (info_queries 4, net_chat 5, galaxy_queries 3, hotseat 3, net_status 2, ...) | players stay a dense array at 068ead04 (`std::array<s_player,MAX_PLAYERS>` + `player_count`): low risk |
| Bounds checks on bridge args | commands.cpp:239, 362, 538; fleet_orders.cpp:113, 155, 194, 692, 795, 916; fleet_panel_queries.cpp:103, 155, 274, 278, 328, 372, 407-408, 427; galaxy_queries.cpp:62, 610, 629, 728, 1113, 1118, 1316, 1358, 1380, 1399, 1410; colony_queries.cpp:46; empire_panel_queries.cpp:193; native.cpp:1046, 1094, 1632, 1639; popup_preview.cpp:19, 120, 193, 235, 269; planet_queries.cpp:232; todo.cpp:94, 387, 438, 485, 566, 574, 581, 585; combat_native.cpp:456, 732 | an id from the frontend is valid iff `0 <= id < count` |

### 2.2 Sentinels and encodings

| What | Where | Note for the refactor |
|---|---|---|
| `destination == MOX::NUM_STARS` means Antares | galaxy_queries.cpp:335, 339; fleet_orders.cpp:220 | 068ead04 has `ANTARES_POSITION` row and `current_state.antares_destination`; `stars` std::vector in `tests/fixtures/game_state.h` is `MAX_STARS + 1` for the same reason |
| `star > MOX::NUM_STARS` (accepts NUM_STARS) | fleet_panel_queries.cpp:155 (`combat_fleet`) | off-by-one or deliberate Antares; check |
| `ship.location` packed: `< SHIP_LOCATION_MOVING_OFFSET` = at star, moving offset, wormhole offset, `HAROLD::Absolute_Location` | fleet_orders.cpp:92-95; galaxy_queries.cpp:329-344; colony_queries.cpp:1185; fleet_panel_queries, popup_preview | `s_ship_data.location` is **gone** (now `position`, `game::s_ship_location`), `Absolute_Location` gone |
| colony `pop[]` packed uint32 (bit 0x200 = present, `>>7 & 3` = job), `POP::Load/Set_Assigned` | colony_queries.cpp:237, 262, 273, 431, 453, 712, 718, 734-739, 775 | `pop` is now `s_colony_pop[]`; `POP::Set_Assigned`, `POP::Load` gone; `COLONY::Pop_To_Pop_State` now takes the pop value, not (colony, index) |
| settler freight packing (`SETTLER::Get_Dest_Planet`, `player.settlers[]`) | colony_queries.cpp:651-674 | `Get_Dest_Planet`, `Settler_ETA` gone; `settlers` element type changed |
| build item: negative `item` = ship (design or queued ship), positive = building (`colony_product`) | colony_queries.cpp:1248 (`build_turns`), build_options/build_commit, `COLBLDG::Colony_Production_*` (16 calls) | `producing[]`, `just_produced`, `COLBLDG::current_item` now `game::colony_product`; queued ships become ship keys (`Queued_Ship_Key`, `Legacy_Queued_Ship_Row`) |
| `-1` = none for star/planet/colony/ship/leader in results and args | everywhere; e.g. `next_fleet` ship -1, `fleets.destination` -1, `galaxy.stars[].wormhole` -1, `officer` -1, `colony_index > -1` (galaxy_queries.cpp:629), `cmbt_colony_id != -1` (combat_native.cpp:105, 160, 176, 277) | typed ids use `NO_*{UINT32_MAX}`; JSON would need a mapping back to -1 |
| `officer_for_hire != -1`, `= -1` | todo.cpp:76, 156-160; galaxy_queries.cpp:1494-1497 | now `id_leader` |
| `eta_star_id = -1`, `system_star_id_for_auto_select`, `first_node_ptr_in_stack_ = -1`, `animated_star = -1` | fleet_orders.cpp:561, 571, 602-603; native.cpp:457, 461; galaxy_queries.cpp:1089, 1185, 1189 | first two retyped to id_star; animated_star gone |

### 2.3 Bitmaps indexed by player or star number

| Bitmap | Where | 068ead04 |
|---|---|---|
| `player.ignoring ^= 1 << p`, `&= ~(1 << p)` | empire_panel_queries.cpp:386, 559 (and reads :292) | `ignoring` → `game::player_bitmap` |
| `star.ignore_combat_ships &= ~(1 << PLAYER_NUM)` | fleet_orders.cpp:835 | `player_bitmap` |
| `Test_Bit_Field(&star.blockaded, me)` | colony_queries.cpp:616 | `player_bitmap` |
| `star.just_visited` | popup_preview.cpp:174-178 (writes) | `player_bitmap` |
| `Test_Bit_Field(star[from].black_hole_blocks, to)` — **indexed by star number** | fleet_panel_queries.cpp:357 | field unchanged: still a star-slot bitmap, so it needs star slots, not keys |
| chat members `uint8_t`, `1u << player` (`chat::Bit`), conversation ids from player numbers (`New_Id`, `Pair_Id`), `s_reads_conversations` | chat_conversations.cpp:13; net_chat.cpp:23, 41-47, 77-95, 182-232, 259-269 | on the wire (net packets `k_conversation_packet`, hello); also GDScript `mask \|= 1 << p` (views/chat_box.gd:268-272) |
| `NETMOX::Humans_Requesting_Diplomacy()` as `uint8_t` | commands.cpp, todo.cpp (3) | returns `player_bitmap` |
| `MAINSCR::warn_about_cheaters` | native.cpp (2) | `player_bitmap` |

### 2.4 Linked lists and transient map indices

`MOX::ship_stack_start[stack]` → `ship_node[node].next_node` / `.ship_idx`: empire_panel_queries.cpp:104-118,
fleet_orders.cpp:48-74, galaxy_queries.cpp:259, 297-299. `s_ship_node` is unchanged and still holds a
ship **slot** (`ship_idx`), so stacks resolve to slots. `ship_icon[]`, `fleet_box_ship_stack`, `node`,
`icon`, `stack` in `fleets`/`fleet`/`system` results are per-frame map indices (transient).

### 2.5 Seeds and hashes that depend on index values

- `colony_queries.cpp:1368-1369` (`build_commit`): `Set_Random_Seed(c)` with the colony **slot**, to
  mirror `Build_Queue_Popup`. Upstream now seeds with `previous_colony.id` (colbldg.cpp:577 at 068ead04;
  origin/main colbldg.cpp:594 used `COLONY::colony_handle`). Replay parity needs our replica to follow.
  Same pattern saves/restores the seed at colony_queries.cpp:920/990.
- `todo.cpp:36` `Turn_Key() = stardate * MAX_PLAYERS + PLAYER_NUM` (stardate and PLAYER_NUM both gone).
- `rules_trace.cpp:65-100` `State_Hash` hashes the bytes `SAVEGAME::Write_Game` produces, seed zeroed:
  format v9 changes every baseline in `rules-replay.md`; the query guard (commands.cpp:618-619) uses it too.

### 2.6 State we write into the save's own records

- `moveable_box[0].id = star` (galaxy_queries.cpp:107, `Record_System_Box`), `moveable_box[2].id = 1`,
  `.x/.y` (fleet_orders.cpp:569-583). At 068ead04 `s_movable_box` keeps `int16_t id` and adds
  `unaligned::field<id_star> star_id`: upstream moved the system box's star to `star_id`, so our write
  to `.id` would no longer be the star (`native-bridge.md`, "The system box record").
- Direct writes into entity records: `ship[i].status = 5` (fleet_orders.cpp:27, `Consume_Ship`);
  `colony[c]` (colony_queries.cpp:1040; popup_preview.cpp:109); `star[s].just_visited`
  (popup_preview.cpp:177-178); `player[PLAYER_NUM].ignoring` (empire_panel_queries.cpp:386, 409, 559);
  `player.objectives` / `player_done_flags` (hotseat.cpp:162, 167); `player[..]` (commands.cpp:509,
  multiplayer_lobby.cpp:186); via `s_player&` locals: `current_research_field/application`,
  `research_breakthrough` (galaxy_queries.cpp:1340-1343; popup_preview.cpp:91-93), `officer_for_hire`
  (galaxy_queries.cpp:1495-1497; todo.cpp:160). `PLAYER_NUM` written: hotseat.cpp:27, popup_preview.cpp:296.

### 2.7 Indices kept across calls, turns, or in files

| Holder | Holds | Lifetime |
|---|---|---|
| `todo.cpp:21-31` `s_items` (`star`, `leader` int16) | star / leader slots | in memory until `Turn_Key` changes; never written to disk |
| `todo.cpp:304` `s_read_reports` | message keys | per turn |
| `native.cpp:1074-1078` `s_lost_in_combat` (`planet` slot from `colony.planet`) | planet slots | until `Show_Colony_Lost_Notices` |
| `fleet_panel_queries.cpp:22-23` `s_relocate_from/to` | star slots | across `relocate_star` commands |
| `combat_native.cpp:32` `s_star` | star slot | one battle |
| `design_queries.cpp:32` `s_slot` | design slot (not an entity) | design screen |
| `net_chat.cpp:23` `s_reads_conversations`, chat store | player bitmask | session |
| GDScript (section 3.3) | star, ship, colony, planet, leader, player numbers | UI session; re-queried each snapshot |
| Files | **none**: no entity index is persisted by us. `lobby.cpp:310/624` writes the last custom race; GDScript `ConfigFile` (themes.gd `SETTINGS`) holds only UI layout/options (`todo/auto`, `colony/landscape`, `build_pane/units_share`, `panels/*_pinned`, combat view options). The only persisted index is the save's own `moveable_box` record (2.6). |

### 2.8 GDScript and Python treat ids as array positions

- `galaxy.stars[star_id]` — the `galaxy` query's `stars` list indexed by star id:
  frontend.gd:4903, 4934, 5031, 5613, 5858; galaxy.gd:277-278, 294; galaxy/fleets.gd:166;
  galaxy/measure.gd:35, 59; views/leaders_panel.gd:290 (`stars[star] if star < stars.size()`);
  frontend.gd:7017, 7025 (`pick.stars[target]`). Breaks if star ids stop being 0..N-1 in list order.
- `tools/antares-mcp/antares_control/empire.py:33-41` keys stars by `int(s["id"])` in a dict: safe with any
  integer id; it does compare `>= 0` for "none" (empire.py:39) and combat.py:45, 100 uses `-1`.

## 3. The bridge surface

### 3.1 Index legend (what an id is today)

`star`, `destination`, `wormhole`, relocation `from`/`to`, `colony_leaders`/`system` `star`: star **slot**
(0..NUM_STARS-1; NUM_STARS = Antares). `planet`: planet slot (0..planet_count-1). `colony`, `send_colonists`
`from`/`to`: colony slot. `ship`, `fleet` (a stack is named by its first ship), `ships[]`, `ships[].id`:
ship slot (0..NUM_SHIPS-1). `leader`, `governor.leader`, `officer`: `leaders[]` slot. `player`, `owner`,
`label_owner`, `players[].id`, `move_spies` `from`/`to` (-1 home), `set_spies`/`declare_war`/`audience`
`player`: player slot (owner ≥ 8 = monsters / Antarans). `players` (`conv_start`): player bitmask. `conv`:
id derived from player slots. `node`, `icon`, `stack`: map-frame indices. `slot`: design / save / orbit slot
(not an entity). `item`: todo list position (`todo_*`) or `colony_product` code (`build_turns`, negative =
ship). Combat: `ship`/`target`/`attacker`/`killer` = `combat_data` slot (battle-local, dense, unaffected);
`owner` = player slot; `colony` = `cmbt_colony_id` (colony slot, now id_colony).

### 3.2 Verbs with entity indices (93 of 141)

Generated from the registration tables (`Mutable_Table`, commands.cpp:565-583, and each file's
`Add_*_Entries`) and each handler's `args.*`/`out.*` keys, following called helpers two levels deep;
rows for `fleet`, `system`, `todo`, `combat_fleet` were spot-checked by hand. Verbs with no index
(sound, options, research, design edits, saves, menu, credits, hall of fame, info tabs) are left out.

| Verb | Kind | Defined | Index args | Index fields in result |
|---|---|---|---|---|
| `assign_governor` | c | galaxy_queries.cpp:1534 | leader,star | leader,star |
| `assign_officer` | c | empire_panel_queries.cpp:580 | leader,ship | leader,ship |
| `attack_antares` | c | fleet_orders.cpp:944 | ships | fleet,ships |
| `audience` | c | empire_panel_queries.cpp:586 | player | player |
| `build_commit` | c | colony_queries.cpp:1681 | colony | colony,id |
| `build_options` | q | colony_queries.cpp:1679 | colony | colony,colony_base_room,icon,id,ship,ships |
| `build_turns` | q | colony_queries.cpp:1680 | colony,item | colony,item |
| `buy` | c | colony_queries.cpp:1677 | colony | colony |
| `chat_log` | q | multiplayer_lobby.cpp:338 |  | lines[].player, me (player slot) |
| `colonies` | q | colony_queries.cpp:1670 |  | colonies,colony,id,planet,star |
| `colonize` | c | fleet_orders.cpp:940 | fleet, planet | ship, colony, fleet |
| `colony` | q | colony_queries.cpp:1668 | colony | colony,icon,id,planet,star |
| `colony_breakdowns` | q | colony_queries.cpp:1669 | colony | colony |
| `colony_landscape` | q | colony_queries.cpp:1675 | colony | colony |
| `colony_leaders` | q | galaxy_queries.cpp:1533 | star | icon,leader,leaders,star,star_name |
| `combat_fleet` | q | fleet_panel_queries.cpp:447 | star | colonies,colony,icon,leader,officer,planet,player,ship,ships,star |
| `conv_invite` | c | multiplayer_lobby.cpp:336 | conv,player | conv,player |
| `conv_pair` | c | multiplayer_lobby.cpp:337 | player | conv,player |
| `conv_start` | c | multiplayer_lobby.cpp:335 | players | conv,players |
| `cycle_colony_star` | c | galaxy_queries.cpp:1542 | from | colony,from,star |
| `declare_war` | c | empire_panel_queries.cpp:585 | player | player |
| `design_open` | c | design_queries.cpp:916 | slot |  |
| `design_special` | c | design_queries.cpp:921 | slot |  |
| `design_weapon` | c | design_queries.cpp:919 | slot |  |
| `design_weapon_count` | c | design_queries.cpp:920 | slot |  |
| `dev_audience_request` | c | multiplayer_lobby.cpp:342 | player | player |
| `dev_hotseat` | c | hotseat.cpp:173 | star (by NAME) | made_human[] (player slots) |
| `dip_chat` | q | multiplayer_lobby.cpp:378 |  | player slots |
| `empire` | q | commands.cpp:575 |  | player |
| `engage` | c | fleet_orders.cpp:943 | fleet |  |
| `fleet` | q | fleet_orders.cpp:946 | ship | stack, ship, icon, owner, star, ships[].id, ships[].officer, targets.*[].planet |
| `fleets` | q | galaxy_queries.cpp:1545 |  | destination,icon,leader,node,owner,ship,ships,slot,star |
| `galaxy` | q | galaxy_queries.cpp:1544 |  | colonies,id,label_owner,owner,player,players,star,stars |
| `hire_leader` | c | galaxy_queries.cpp:1535 | leader,star | leader,star |
| `history` | q | info_queries.cpp:528 |  | player,players |
| `hotseat_players` | q | hotseat.cpp:175 |  | player,players |
| `hotseat_select` | c | hotseat.cpp:176 | player | player |
| `land_troops` | c | fleet_orders.cpp:942 | planet,ships | fleet,planet,ships |
| `leader_dismiss` | c | empire_panel_queries.cpp:579 | leader | leader |
| `leader_pool` | c | empire_panel_queries.cpp:578 | leader | leader |
| `leaders` | q | empire_panel_queries.cpp:577 |  | fleet,governor,icon,id,leader,leaders,officer,ship,ships,star |
| `leave_game` | c | commands.cpp:572 | slot,to | to |
| `load_game` | c | save_queries.cpp:200 | slot |  |
| `menu` | q | lobby.cpp:666 |  | id |
| `menu_choose` | c | lobby.cpp:667 | item,slot | item |
| `merge_relocations` | c | fleet_orders.cpp:945 | star | star |
| `move` | c | fleet_orders.cpp:939 | ships,star | fleet,ships,star |
| `move_colonist` | c | colony_queries.cpp:1672 | colony | colony |
| `move_preview` | q | fleet_orders.cpp:947 | ships,star | ships,star |
| `move_spies` | c | empire_panel_queries.cpp:583 | from,to | from,to |
| `mp_load` | c | multiplayer_lobby.cpp:384 | slot |  |
| `net_chat` | c | multiplayer_lobby.cpp:333 | conv | conv |
| `new_game` | q | lobby.cpp:673 |  | leaders,players |
| `next_fleet` | q | fleet_orders.cpp:948 | fleet | ship (-1 none) |
| `open` | c | commands.cpp:568 | slot,star | star |
| `open_colony` | c | galaxy_queries.cpp:1540 | planet | colony,planet |
| `open_fleet` | c | fleet_orders.cpp:937 | fleet | ship |
| `outpost` | c | fleet_orders.cpp:941 | fleet, planet | ship, colony, fleet |
| `planet_info` | c | galaxy_queries.cpp:1537 | planet | planet |
| `planets` | q | planet_queries.cpp:309 |  | climate_id,colony_eta,colony_ships,gravity_id,mineral_id,outpost_ships,owner,planet,planets,ship_icon,size_id,star |
| `planets_recall` | c | planet_queries.cpp:311 | planet | planet |
| `planets_send` | c | planet_queries.cpp:310 | planet | planet,ship |
| `potential_colony` | q | galaxy_queries.cpp:1548 | planet | planet |
| `preview_popup` | c | popup_preview.cpp:302 | attacker,colony,player,star | attacker,colony,player,star |
| `race_report` | q | info_queries.cpp:530 | player | player |
| `races` | q | empire_panel_queries.cpp:581 |  | player,treaty_id |
| `race_stats` | q | info_queries.cpp:531 |  | player,players |
| `release_governor` | c | galaxy_queries.cpp:1536 | star | star |
| `relocate_star` | c | fleet_panel_queries.cpp:448 | star | from,star |
| `relocation_clear` | c | fleet_panel_queries.cpp:452 | from | from |
| `relocation_set` | c | fleet_panel_queries.cpp:451 | from,to | from,to |
| `relocation_targets` | q | fleet_panel_queries.cpp:450 | from | from,star,stars,to |
| `save_game` | c | save_queries.cpp:199 | slot |  |
| `scrap_ships` | c | commands.cpp:573 | ships | ships |
| `select_star` | c | galaxy_queries.cpp:1539 | star | colony,star |
| `sell_building` | c | colony_queries.cpp:1676 | colony | colony |
| `send_colonists` | c | colony_queries.cpp:1673 | from,to | from,to |
| `set_occupation` | c | colony_queries.cpp:1678 | colony | colony |
| `set_spies` | c | empire_panel_queries.cpp:582 | player | player |
| `ship_detail` | q | fleet_panel_queries.cpp:446 | ship | leader,officer,ship |
| `ships` | q | commands.cpp:577 | star | id,officer,ships,star |
| `system` | q | galaxy_queries.cpp:1546 | star | artemis_owners,colony,colony_ships,governor,icon,id,leader,node,outpost_ships,owner,planet,planets,portal_owners,race,ship,ships,slot,star,to |
| `tech_review` | q | info_queries.cpp:529 | player | player,player_has |
| `todo` | q | todo.cpp:666 |  | colony,icon,item,leader,planet,player,star |
| `todo_audience` | c | todo.cpp:672 | player | player |
| `todo_colonize` | c | todo.cpp:674 | star | colony,star |
| `todo_level` | c | todo.cpp:669 | item (todo list position) |  |
| `todo_read` | c | todo.cpp:668 | item/report |  |
| `todo_system` | c | todo.cpp:670 | item (todo list position) | star |
| `toggle_ignore` | c | empire_panel_queries.cpp:584 | player | player |
| `transport_targets` | q | colony_queries.cpp:1674 | colony | colony,planet,star |
| `turn_summary` | q | todo.cpp:667 |  | colony,star |
| `view` | q | galaxy_queries.cpp:1554 |  | auto_select_colony,player |

**Outside the verb table** (same ids, other channels):

| Surface | Defined | Ids |
|---|---|---|
| Combat state / actions (`State_Json`, `Apply_Action`, `Native_Action`, MCP `combat_*`) | combat_native.cpp:434, 1095-1357; combat_native.h:141-148 | combat slots; `owner` (player); `colony` = `MOX::cmbt_colony_id` (combat_native.cpp:455); `attacker`/`defender` players; star by name |
| Request/popup payloads built for native popups | `System_Json(star)` galaxy_queries.cpp:1322 / native.cpp:1631; `Potential_Json(planet)` :1315 / :1638; `Leader_Json(leader, owner)` native.cpp:1624; `Leader_Card(_Json)(leader_idx, owner)` commands_internal.h:75-76; `Combat_Fleet_Field(star, sides)` native.cpp:1035; `Colony_Defences(colony)` native.cpp:1044 | star, planet, leader, player, colony slots |
| Inbound hooks: upstream `src/game` calls into our code with int16 slots | `todo::Note_New_System(star, special, leader, joined)`, `Note_Leader_Level(leader, star)`, `Note_Colonize(star)`, `Note_Hire(leader)` (report.cpp, officer.cpp); `fleet::Consume_Ship(ship_idx)` (mainscr2.cpp ×2); `native::Note_Colony_Lost_In_Combat(colony)` (combat.cpp, combat_lifecycle.cpp); `Planet_Destroyed_Notice(planet, outpost)` (combfind.cpp); `System_Json/Potential_Json/Leader_Json/Combat_Fleet_Field/Colony_Defences` (colland.cpp, mainpups.cpp); `combat_native::Loading/Begin(star_idx)`, `Turn_Step/Move_Step/Teleport/Destroyed(ship...)` (combat slots); `net_chat::Receive*(from_player)`, `Note_Meeting_Line(speaker, partner)`; `hotseat::Finish_Pick(player)` | every one of these call sites is in an upstream file that the refactor rewrites |
| `host.cpp:253-260` typed galaxy snapshot (`host::Galaxy()`; godot `antares_game.cpp:939-941` `owner`) | host.cpp, antares_game.cpp | star slots, star owner |

### 3.3 Where GDScript holds ids (antares-ui package)

| Field | Files referencing the key (count of `"key"`) | Held in member variables |
|---|---|---|
| star | frontend.gd 79, leaders_panel 9, system_pane 7, galaxy 3, fleets_panel 3, fleets 1, fleet_panel 1, combat_view 1, colonies_panel 1 | frontend.gd:39 `_panel_star`, :41 `_hovered_star`, :46 `_fleet_from_system`, :4911 `_last_star_click`; galaxy.gd:71 `selected`, :73 `last_click_star`, :82 `measure_from`, :89 `system_star`, :126 `_hovered_star`; system_pane.gd:47 `star`; colonies_panel.gd:63 / planets_panel.gd:52 `want_star` |
| ship / fleet / ships | combat_view 59, frontend 49+10+22, leaders_panel 14, fleets_panel, fleet_panel, planets_panel, build_pane, dialog | frontend.gd:40 `_fleet_ship`, :4713 `_fleet_for_panel`; galaxy.gd:74 `selected_fleet`; fleets_panel.gd:45 `_detail_ship`; leaders_panel.gd:32 `picked_ship`, :34 `want_fleet`; build_pane.gd:479 `_refit_popup_ship`; combat_view.gd:75/87/133/5114/5563 (combat slots) |
| colony | frontend 91, colony_pane 12, leaders_panel 11, planets_panel 9, system_pane 7, colonies_panel 7, build_pane 7, colony_landscape 4 | colony_pane.gd:64, build_pane.gd:48, colony_landscape.gd:24 `colony_id`; colonies_panel.gd:71 `selected` |
| planet | frontend 17, system_pane 11, combat_view 8, dialog 6, planets_panel 4, fleet_panel 4, planet_card 2 | galaxy.gd:108 `selected_planet`, :127 `hovered_planet`; system_pane.gd:49, 341; planets_panel.gd:57 `selected`; fleet_panel.gd:36 `_confirm_planet`; dialog.gd:34 `_card_planet` |
| leader / governor / officer | new_game 11 (a name, not an id), leaders_panel 5, frontend 4+4, system_pane 2+2, fleets_panel 2, combat_view 2 | — (read per query) |
| player / owner / label_owner | frontend 59+8+4, combat_view 10+14, chat_box 7, races_panel 4, race_report 4, hotseat_select 3, dialog 3 | frontend.gd:71 `_my_player`, :711 `_camera_player`; fleets_panel.gd:39 `player`; race_report.gd:20 `player`; galaxy.gd:33 `lit_owner`, :38 `_hovered_owner`; chat_box.gd:268-272 builds `1 << p` masks |

## 4. Struct fields we read directly

Bindings found: `MOX::x[..].field` and locals declared `s_xxx&/*` or `auto& = MOX::x[..]`. Compared with
the struct definitions in `orion2.h` (origin/main) and `colony_data.h`, `planet_data.h`, `star_data.h`,
`ship_data.h`, `player_data.h`, `leader_data.h`, `orion2.h` (068ead04). `sbyte → int8_t` is cosmetic.
Combat structs (combat_native.cpp): `s_combat_data.ship_idx`, `.officer_idx` **gone** (now `ship_id`,
`officer_id`) — read at combat_native.cpp:325-326, 952; `.owner`, `.previous_owner` → `owner_slot`
(arithmetic `ship.owner + 5`, `< MAX_PLAYERS`, `player[ship.owner]` at combat_native.cpp:54-66, 153-154,
272-278, 425-426, 565-566, 634-643, 939-956, 1161, 1256-1357; antares_game.cpp:985); `s_missile.owner` →
`unaligned::field<owner_slot>` (combat_native.cpp:643, 661).

| Struct | Field | Reads | Status at 068ead04 | First use | Files |
|---|---|---|---|---|---|
| s_colony | allocated_to | 1 | CHG int8_t → game::id_player | fleet_orders.cpp:736 | fleet_orders.cpp:1 |
| s_colony | owner | 52 | CHG int8_t → game::id_player | colony_queries.cpp:46 | colony_queries.cpp:25, fleet_orders.cpp:2, fleet_panel_queries.cpp:1, galaxy_queries.cpp:8, hotseat.cpp:1, native.cpp:1, planet_queries.cpp:1, popup_preview.cpp:9, todo.cpp:4 |
| s_colony | planet | 23 | GONE | colony_queries.cpp:420 | colony_queries.cpp:18, combat_native.cpp:1, hotseat.cpp:2, native.cpp:1, todo.cpp:1 |
| s_colony | pop | 11 | CHG uint32_t [MAX_COLONY_POPULATION] → s_colony_pop [MAX_COLONY_POPULATION] | colony_queries.cpp:237 | colony_queries.cpp:11 |
| s_colony | producing | 8 | CHG int16_t [7] → game::colony_product [7] | colony_queries.cpp:484 | colony_queries.cpp:7, todo.cpp:1 |
| s_planet_data | colony_index | 18 | GONE | fleet_orders.cpp:336 | fleet_orders.cpp:5, fleet_panel_queries.cpp:1, galaxy_queries.cpp:4, planet_queries.cpp:2, popup_preview.cpp:2, todo.cpp:4 |
| s_planet_data | star_index | 23 | GONE | colony_queries.cpp:421 | colony_queries.cpp:9, fleet_orders.cpp:3, hotseat.cpp:2, native.cpp:1, planet_queries.cpp:3, popup_preview.cpp:2, todo.cpp:3 |
| s_star_data | blockaded | 1 | CHG uint8_t → game::player_bitmap | colony_queries.cpp:616 | colony_queries.cpp:1 |
| s_star_data | ignore_combat_ships | 1 | CHG uint8_t → game::player_bitmap | fleet_orders.cpp:835 | fleet_orders.cpp:1 |
| s_star_data | just_visited | 2 | CHG uint8_t → game::player_bitmap | popup_preview.cpp:174 | popup_preview.cpp:2 |
| s_star_data | officer_index | 3 | GONE | empire_panel_queries.cpp:98 | empire_panel_queries.cpp:1, galaxy_queries.cpp:2 |
| s_star_data | owner | 9 | CHG int8_t → game::owner_slot | galaxy_queries.cpp:123 | galaxy_queries.cpp:4, host.cpp:5 |
| s_star_data | planet_index | 9 | GONE | fleet_orders.cpp:354 | fleet_orders.cpp:1, fleet_panel_queries.cpp:3, galaxy_queries.cpp:2, popup_preview.cpp:1, todo.cpp:2 |
| s_star_data | wormhole_star_id | 4 | CHG int16_t → game::id_star | galaxy_queries.cpp:198 | galaxy_queries.cpp:4 |
| s_ship_data | d | 66 | CHG struct s_ship_design → s_ship_design | colony_queries.cpp:166 | colony_queries.cpp:12, commands.cpp:3, empire_panel_queries.cpp:6, fleet_orders.cpp:14, fleet_panel_queries.cpp:19, galaxy_queries.cpp:10, planet_queries.cpp:2 |
| s_ship_data | location | 7 | GONE | colony_queries.cpp:1185 | colony_queries.cpp:1, fleet_orders.cpp:2, fleet_panel_queries.cpp:1, galaxy_queries.cpp:2, popup_preview.cpp:1 |
| s_ship_data | officer_index | 17 | GONE | commands.cpp:559 | commands.cpp:1, empire_panel_queries.cpp:2, fleet_orders.cpp:2, fleet_panel_queries.cpp:11, galaxy_queries.cpp:1 |
| s_ship_data | owner | 33 | CHG int8_t → game::owner_slot | colony_queries.cpp:1184 | colony_queries.cpp:1, commands.cpp:3, empire_panel_queries.cpp:2, fleet_orders.cpp:8, fleet_panel_queries.cpp:5, galaxy_queries.cpp:13, popup_preview.cpp:1 |
| s_ship_data | status | 19 | CHG sbyte → int8_t | colony_queries.cpp:165 | colony_queries.cpp:2, commands.cpp:2, empire_panel_queries.cpp:3, fleet_orders.cpp:6, fleet_panel_queries.cpp:2, galaxy_queries.cpp:3, popup_preview.cpp:1 |
| s_ship_design | picture_num | 8 | CHG sbyte → int8_t | colony_queries.cpp:209 | colony_queries.cpp:2, empire_panel_queries.cpp:1, fleet_orders.cpp:1, fleet_panel_queries.cpp:2, galaxy_queries.cpp:2 |
| s_ship_design | previous_owner | 4 | CHG uint8_t → game::owner_slot | commands.cpp:560 | commands.cpp:1, fleet_orders.cpp:1, fleet_panel_queries.cpp:1, galaxy_queries.cpp:1 |
| s_ship_design | ship_weapon | 3 | CHG struct s_ship_weapons [8] → s_ship_weapons [8] | colony_queries.cpp:1511 | colony_queries.cpp:1, fleet_panel_queries.cpp:2 |
| s_player | fleet_history | 1 | CHG int8_t [350] → int8_t [game::HISTORY_SAMPLE_CAPACITY] | info_queries.cpp:149 | info_queries.cpp:1 |
| s_player | home_planet_id | 3 | CHG int16_t → game::id_planet | hotseat.cpp:31 | hotseat.cpp:1, popup_preview.cpp:2 |
| s_player | ignoring | 4 | CHG uint8_t → game::player_bitmap | empire_panel_queries.cpp:292 | empire_panel_queries.cpp:4 |
| s_player | officer_for_hire | 8 | CHG int8_t → game::id_leader | galaxy_queries.cpp:1494 | galaxy_queries.cpp:3, todo.cpp:5 |
| s_player | population_history | 1 | CHG int8_t [350] → int8_t [game::HISTORY_SAMPLE_CAPACITY] | info_queries.cpp:143 | info_queries.cpp:1 |
| s_player | production_history | 1 | CHG int8_t [350] → int8_t [game::HISTORY_SAMPLE_CAPACITY] | info_queries.cpp:152 | info_queries.cpp:1 |
| s_player | settlers | 1 | CHG struct s_settler_info [MAX_FREIGHTED_SETTLERS] → s_settler_info [MAX_FREIGHTED_SETTLERS] | colony_queries.cpp:652 | colony_queries.cpp:1 |
| s_player | surrender_to | 1 | CHG int8_t → game::id_player | native.cpp:424 | native.cpp:1 |
| s_player | tech_history | 1 | CHG int8_t [350] → int8_t [game::HISTORY_SAMPLE_CAPACITY] | info_queries.cpp:146 | info_queries.cpp:1 |
| s_leader_data | eta | 5 | CHG sbyte → int8_t | empire_panel_queries.cpp:80 | empire_panel_queries.cpp:2, fleet_orders.cpp:1, galaxy_queries.cpp:2 |
| s_leader_data | player_index | 7 | GONE | empire_panel_queries.cpp:20 | empire_panel_queries.cpp:2, galaxy_queries.cpp:4, todo.cpp:1 |
| s_leader_data | status | 20 | CHG sbyte → int8_t | empire_panel_queries.cpp:21 | empire_panel_queries.cpp:10, fleet_orders.cpp:1, galaxy_queries.cpp:7, todo.cpp:2 |

- **s_colony** unchanged fields we read: auto_building(6), bought_outright(9), buildings(9), climate(5), food2_per_farmer(1), imports(7), industry_per_worker(1), maintenance(7), max_farms(2), military(7), morale(4), n_pops(14), occupation_policy(4), outpost_flag(19), pollution(2), pop_growth(2), pop_roundoff(2), production(9), production_spent(3), research_per_scientist(1)
- **s_planet_data** unchanged fields we read: climate(7), climate_bg_type(1), food_per_farmer(1), gravity_class(9), mineral_class(9), orbit(5), planet_special(17), planet_type(16), size(11)
- **s_star_data** unchanged fields we read: black_hole_blocks(1), in_nebula(1), name(34), size(5), spectral_class(14), system_special(4), x(3), y(3)
- **s_ship_data** unchanged fields we read: armor_damage(2), computer_damage(3), crew_experience(1), drive_damage_percent(4), shield_damage_percent(4), special_device_damage_flags(2), structural_damage(2), turns_left(1), x(10), y(10)
- **s_ship_design** unchanged fields we read: armor_type(3), combat_speed(1), computer_type(3), cost(4), ftl_type(3), name(30), shield_type(8), ship_type(11), size(24), special_device_flags(3)
- **s_player** unchanged fields we read: bc(8), bc_produced(3), color(32), command_points(2), command_points_used(2), contact(5), current_research_agreement_level(1), current_research_application(6), current_research_field(10), current_trade_agreement_level(1), delayed_diplomacy_orders(2), eliminated(13), history_btns(3), hyper_advanced_tech(1), maintenance(1), n_freighters(2), n_times_established_contact(1), name(21), network_player_id(6), objectives(16), personality(1), player_done_flags(3), race(16), race_name(53), relations(2), research_accumulated(2), research_breakthrough(4), research_produced(3), research_treaty(1), settlers_freighted(3), ship_designs(12), ship_range(2), ship_speed(2), surplus_bc(2), surplus_food(2), surplus_freighters(2), tax_rate(2), tech_applications(11), tech_fields(4), total_maintenance(1), total_pop(1), trade_treaty(1), traits(14), treaty(4), tribute_treaty(2)
- **s_leader_data** unchanged fields we read: level(2), location(10), name(5), pict_num(2), title(3), type(11)
- **s_ship_node** unchanged fields we read: next_node(4), ship_idx(9)

## 5. Upstream rules functions we call

Note: an unchanged signature can still change meaning when an `int16_t star_idx` / `planet_idx`
parameter now means a slot looked up through `star_order` rather than a raw array position
(e.g. `HAROLD::Player_Has_Visited(id_player, int16_t star_idx)`, `Player_Has_Colony`).
`legacy_world::Player_Id/Ship_Id` (design_queries.cpp:661, 687; fleet_panel_queries.cpp:198, 264) survive in
`legacy_ids.h`; the `game::current` (`s_view`) argument they pass with is gone (now `s_game_state*` plus explicit
difficulty / stardate / combat flags). 068ead04 slot helpers exist for stars (`Star_Slot`, `Star_Key_At_Slot`,
star_queries.h) and ships (`Ship_Slot`, `Ship_Key_At_Slot`, ship_ids.h); planets have `planet_order` but no helper;
colonies have only the map (`next_colony_id`); players and leaders stay dense arrays.

Calls from our code (src/antares, src/launcher, frontend/godot/src) into upstream namespaces, matched against header declarations: **500 functions, 966 call sites**. Status vs 068ead04: 317 same (661 calls), 156 changed or removed by upstream (267 calls), 27 fork-added functions that live in our edits of upstream files and so are absent at 068ead04 (38 calls; they move with the merge, not removed by the refactor). Signatures were compared as declared in headers at origin/main, merge-base 705247eb and 068ead04; `STATE` = a new leading `game::s_game_state&` parameter. Where upstream kept an overload without STATE, it is listed after `|`.

#### Changed or removed upstream (we call these)

| Function | Calls | Our files | Ours (origin/main) | 068ead04 |
|---|---|---|---|---|
| HACCESS::Get_Planet_Name_No_Prime | 7 | colony_queries.cpp:3, galaxy_queries.cpp:3, planet_queries.cpp:1 | char* Get_Planet_Name_No_Prime(int16_t planet_idx) | char* Get_Planet_Name_No_Prime(STATE, id_planet id) |
| COLCALC::Planet_Max_Population_For_Player | 7 | colony_queries.cpp:3, galaxy_queries.cpp:3, planet_queries.cpp:1 | int16_t Planet_Max_Population_For_Player(s_planet_data* planet, int16_t player_idx) | int16_t Planet_Max_Population_For_Player(STATE, const s_planet_data* planet, id_player player) \| int16_t Planet_Max_Population_For_Player(s_planet_data* planet, id_player player_idx) |
| HAROLD::Player_Has_Visited | 7 | fleet_orders.cpp:1, fleet_panel_queries.cpp:1, galaxy_queries.cpp:5 | uint8_t Player_Has_Visited(int16_t player_idx, int16_t star_idx) | bool Player_Has_Visited(id_player player, int16_t star_idx) |
| COLCALC::Do_Player_Colony_Calculations | 5 | commands.cpp:1, empire_panel_queries.cpp:2, galaxy_queries.cpp:2 | void Do_Player_Colony_Calculations(int16_t player_idx) | void Do_Player_Colony_Calculations(id_player player_idx) \| void Do_Player_Colony_Calculations(STATE, id_player player) |
| COLBLDG::Colony_Production_Is_Building | 4 | colony_queries.cpp:4 | static inline bool Colony_Production_Is_Building(int16_t production_id) | static inline bool Colony_Production_Is_Building(colony_product production_id) |
| COLBLDG::Colony_Production_Is_Queued_Ship | 4 | colony_queries.cpp:4 | return Colony_Production_Is_Queued_Ship(production_id) || Colony_Production_Is_Ship_Design(production_id) | return Colony_Production_Is_Queued_Ship(production_id) || Colony_Production_Is_Ship_Design(production_id) \| static inline bool Colony_Production_Is_Queued_Ship(colony_product production_id) |
| COLBLDG::Colony_Production_Is_Ship_Design | 4 | colony_queries.cpp:4 | static inline bool Colony_Production_Is_Ship_Design(int16_t production_id) | static inline bool Colony_Production_Is_Ship_Design(colony_product production_id) |
| COLBLDG::Colony_Production_Ship_Design_Index | 4 | colony_queries.cpp:4 | static inline int16_t Colony_Production_Ship_Design_Index(int16_t production_id) | static inline int16_t Colony_Production_Ship_Design_Index(colony_product production_id) |
| COLCALC::Colony_Calculation | 4 | colony_queries.cpp:4 | void Colony_Calculation(int16_t colony_idx) | void Colony_Calculation(id_colony colony_idx) |
| DESIGN::Weapon_Space | 4 | design_queries.cpp:4 | int32_t Weapon_Space(int16_t player_idx, int16_t weapon_idx, int16_t quantity, int16_t firing_arc, int16_t ammo, int16_t specials) | int32_t Weapon_Space(STATE, owner_slot owner, int16_t weapon_idx, int16_t quantity, int16_t firing_arc, int16_t ammo, int16_t specials) \| int32_t Weapon_Space(owner_slot owner, int16_t weapon_idx, int16_t quantity, int16_t firing_arc, int16_t ammo, int16_t specials) |
| BILL::Get_My_Spy_Number | 4 | empire_panel_queries.cpp:4 | int16_t Get_My_Spy_Number(int16_t spy_idx) | int16_t Get_My_Spy_Number(id_player target) |
| DIP_SCRN::Diplomacy_Screen | 4 | empire_panel_queries.cpp:3, popup_preview.cpp:1 | void Diplomacy_Screen(int player_idx) | void Diplomacy_Screen(id_player player) |
| HACCESS::Star_Has_Relocation | 4 | fleet_panel_queries.cpp:2, galaxy_queries.cpp:2 | bool Star_Has_Relocation(int16_t star_idx, int16_t player_idx) | **gone** |
| HACCESS::Relocation | 4 | fleet_panel_queries.cpp:2, galaxy_queries.cpp:2 | int16_t Relocation(int16_t star_idx, int16_t player_idx) | id_star Relocation(STATE, id_star source, id_player player) |
| COLCALC::Colony_Product_Cost | 3 | colony_queries.cpp:3 | int32_t Colony_Product_Cost(s_colony* colony, int16_t product_id) | int32_t Colony_Product_Cost(STATE, s_colony* colony, colony_product product) \| int32_t Colony_Product_Cost(s_colony* colony, colony_product product_id) |
| HACCESS::Race_Name | 3 | combat_native.cpp:1, fleet_orders.cpp:1, planet_queries.cpp:1 | void Race_Name(int16_t race_id, char* race_name_out, uint32_t race_name_out_size) | void Race_Name(owner_slot owner, char* race_name_out, uint32_t race_name_out_size) |
| HAROLD::Player_Has_Colony | 3 | commands.cpp:1, galaxy_queries.cpp:2 | bool Player_Has_Colony(int16_t player_num, int16_t star_idx) | bool Player_Has_Colony(id_player player, int16_t star_idx) |
| NETMOX::Humans_Requesting_Diplomacy | 3 | commands.cpp:1, todo.cpp:2 | uint8_t Humans_Requesting_Diplomacy() | player_bitmap Humans_Requesting_Diplomacy() |
| OFFICER::Officer_Cost | 3 | empire_panel_queries.cpp:1, galaxy_queries.cpp:2 | int32_t Officer_Cost(int16_t player_idx, int16_t leader_idx) | inline int32_t Officer_Cost(id_player player, int16_t catalog_slot) \| int32_t Officer_Cost(STATE, id_player player, id_leader leader) |
| NETMOX::Human_Hit_Next_Turn | 3 | empire_panel_queries.cpp:3 | int8_t Human_Hit_Next_Turn(int16_t player_idx) | int8_t Human_Hit_Next_Turn(id_player player) |
| HACCESS::Get_Planet_Name | 3 | fleet_orders.cpp:1, fleet_panel_queries.cpp:1, todo.cpp:1 | char* Get_Planet_Name(int16_t planet_idx) | char* Get_Planet_Name(STATE, id_planet id) |
| FLEETPOP::Set_Colonize_Button_Flag | 3 | fleet_orders.cpp:3 | int8_t Set_Colonize_Button_Flag(int16_t stack, int16_t ship_count) | int8_t Set_Colonize_Button_Flag(int16_t ship_count) (we had changed it too) |
| FLEETPOP::Set_Build_Outpost_Button_Flag | 3 | fleet_orders.cpp:3 | uint8_t Set_Build_Outpost_Button_Flag(int16_t stack, int16_t ship_count) | uint8_t Set_Build_Outpost_Button_Flag(int16_t ship_count) (we had changed it too) |
| TECH::Technology_Applications_Name | 3 | galaxy_queries.cpp:2, info_queries.cpp:1 | char* Technology_Applications_Name(int16_t tech_app_id, int16_t player_idx) | char* Technology_Applications_Name(int16_t tech_app_id, id_player player) |
| OFFICER::Get_Star_Leader_ETA | 3 | galaxy_queries.cpp:3 | int8_t Get_Star_Leader_ETA(int16_t player_num, int16_t leader_idx, int16_t star_idx) | int8_t Get_Star_Leader_ETA(STATE, id_player player, id_leader leader, int16_t star_slot) |
| COLONY::Pop_To_Pop_State | 2 | colony_queries.cpp:2 | int16_t Pop_To_Pop_State(int16_t colony_idx, int16_t pop_idx) | int16_t Pop_To_Pop_State(const s_colony_pop& pop_value) |
| COLMOVE::Pops_Identical | 2 | colony_queries.cpp:2 | bool Pops_Identical(int16_t source_colony_idx, int16_t source_pop_idx, int16_t dest_colony_idx, int16_t dest_pop_idx) | bool Pops_Identical(id_colony source_colony_idx, int16_t source_pop_idx, id_colony dest_colony_idx, int16_t dest_pop_idx) |
| COLCALC::Colony_Cost_To_Buy_Producing_Product | 2 | colony_queries.cpp:2 | int32_t Colony_Cost_To_Buy_Producing_Product(s_colony* colony) | int32_t Colony_Cost_To_Buy_Producing_Product(STATE, s_colony* colony) \| int32_t Colony_Cost_To_Buy_Producing_Product(s_colony* colony) |
| POP::Set_Assigned | 2 | colony_queries.cpp:2 | inline void Set_Assigned(value_type* pop, bool assigned) | **gone** |
| COLCALC::Colony_Can_Build_Product | 2 | colony_queries.cpp:2 | uint8_t Colony_Can_Build_Product(s_colony* colony, int16_t product) | uint8_t Colony_Can_Build_Product(STATE, s_colony* colony, colony_product product) \| uint8_t Colony_Can_Build_Product(s_colony* colony, colony_product product) |
| CMBTMIS::Missile_Owner | 2 | combat_native.cpp:2 | int16_t Missile_Owner(int16_t missile_idx) | owner_slot Missile_Owner(int16_t missile_idx) |
| COMBAT1::Send_Tactical_Combat_Message | 2 | combat_native.cpp:2 | int32_t Send_Tactical_Combat_Message(int16_t player_idx, int16_t message_code, int16_t arg1, int16_t arg2, int16_t arg3) | int32_t Send_Tactical_Combat_Message(id_player player, int16_t message_code, int16_t arg1, int16_t arg2, int16_t arg3) |
| NETMOX::Human_Abdicates | 2 | commands.cpp:2 | void Human_Abdicates(int player_idx) | void Human_Abdicates(id_player player) |
| DESBOX::Weapon_Choices | 2 | design_queries.cpp:2 | int16_t Weapon_Choices(int16_t player_idx) | int16_t Weapon_Choices(id_player player) |
| DESIGN::Build_Initial_Design_Template | 2 | design_queries.cpp:2 | void Build_Initial_Design_Template(int16_t player_idx, int16_t design_idx) | void Build_Initial_Design_Template(id_player player, int16_t design_idx) |
| aidesign::Auto_Design_Ship | 2 | design_queries.cpp:2 | void Auto_Design_Ship(const s_view* world, id_player player_idx, s_ship_design* design, int16_t hull_idx) | void Auto_Design_Ship(STATE, int16_t difficulty, int32_t stardate, int16_t combat_x, id_player player_idx, s_ship_design* design, int16_t hull_idx) |
| HACCESS::Player_Has_Colony_In_System | 2 | empire_panel_queries.cpp:1, galaxy_queries.cpp:1 | bool Player_Has_Colony_In_System(int16_t player_idx, int16_t system_idx) | bool Player_Has_Colony_In_System(STATE, id_player player, id_star system) |
| SHIPMOVE::Confirm_Officer_Change | 2 | empire_panel_queries.cpp:2 | bool Confirm_Officer_Change(int16_t leader_idx, int16_t target_ship_idx, int8_t target_eta) | bool Confirm_Officer_Change(id_leader leader, s_ship_data* target, int8_t target_eta) |
| BILL::Get_My_Spy_Mission | 2 | empire_panel_queries.cpp:2 | int8_t Get_My_Spy_Mission(int16_t target_player_idx) | int8_t Get_My_Spy_Mission(id_player target) |
| BILL::Get_Their_Spy_Number | 2 | empire_panel_queries.cpp:1, info_queries.cpp:1 | int16_t Get_Their_Spy_Number(int16_t player_idx, int16_t target_idx) | int16_t Get_Their_Spy_Number(STATE, id_player player, id_player target) \| int16_t Get_Their_Spy_Number(id_player player, id_player target) |
| BILL::Set_My_Spy_Number | 2 | empire_panel_queries.cpp:2 | void Set_My_Spy_Number(int16_t target_player_idx, uint8_t n_spies) | void Set_My_Spy_Number(id_player target, uint8_t n_spies) |
| JIM::Decode_Text_Race | 2 | empire_panel_queries.cpp:2 | void Decode_Text_Race(char* buffer, int16_t race_idx, int16_t max_len) | void Decode_Text_Race(char* buffer, id_player player, int16_t max_len) |
| OFFICER::Move_Officer_To_Pool | 2 | fleet_orders.cpp:1, galaxy_queries.cpp:1 | void Move_Officer_To_Pool(int16_t leader_idx) | inline void Move_Officer_To_Pool(int16_t catalog_slot) \| void Move_Officer_To_Pool(id_leader leader) |
| HACCESS::Player_Can_Order_Ship | 2 | fleet_orders.cpp:2 | bool Player_Can_Order_Ship(int16_t player_idx, s_ship_data* ship = nullptr) | bool Player_Can_Order_Ship(id_player player, const s_ship_data* ship) |
| FLEETPOP::Set_Transport_Troops_Flag | 2 | fleet_orders.cpp:2 | int8_t Set_Transport_Troops_Flag(int16_t stack, int16_t ship_count) | int8_t Set_Transport_Troops_Flag(int16_t ship_count) (we had changed it too) |
| FLEETPOP::Set_Engage_Enemy_Forces_Flag | 2 | fleet_orders.cpp:2 | int8_t Set_Engage_Enemy_Forces_Flag(int16_t stack, int16_t ship_count) | int8_t Set_Engage_Enemy_Forces_Flag(int16_t ship_count) (we had changed it too) |
| FLEETPOP::Set_Attack_Antares_Button_Flag | 2 | fleet_orders.cpp:2 | bool Set_Attack_Antares_Button_Flag(int16_t stack) | bool Set_Attack_Antares_Button_Flag(void) (we had changed it too) |
| SHIPMOVE::Ships_Try_To_Move_To | 2 | fleet_orders.cpp:2 | void Ships_Try_To_Move_To(int16_t* ship_list, int16_t target_star_idx, s_ship_move_info* move_info) | **gone** |
| HACCESS::N_Star_Relocations | 2 | fleet_orders.cpp:2 | int16_t N_Star_Relocations(int16_t player_idx) | int16_t N_Star_Relocations(id_player player) |
| FLT2::Crew_Description_String | 2 | fleet_panel_queries.cpp:2 | char* Crew_Description_String(int16_t ship_idx) | char* Crew_Description_String(const s_ship_data& ship) |
| INITSHIP::Get_Ship_Armor_Hits | 2 | fleet_panel_queries.cpp:2 | int16_t Get_Ship_Armor_Hits(int16_t ship_idx) | int16_t Get_Ship_Armor_Hits(const s_ship_data& ship) |
| INITSHIP::Get_Ship_Structure | 2 | fleet_panel_queries.cpp:2 | int16_t Get_Ship_Structure(int16_t ship_idx) | int16_t Get_Ship_Structure(const s_ship_data& ship, bool strategic_combat) |
| AIPOWER::Ship_Strength_Vs_Ships | 2 | fleet_panel_queries.cpp:2 | uint16_t Ship_Strength_Vs_Ships(const s_view* world, id_ship attacker_idx, id_player target_idx) | uint16_t Ship_Strength_Vs_Ships(STATE, int16_t strategic_combat, id_ship attacker_idx, owner_slot target) |
| HAROLD::Player_Is_Omniscient | 2 | galaxy_queries.cpp:1, info_queries.cpp:1 | bool Player_Is_Omniscient(int16_t player_idx) | bool Player_Is_Omniscient(id_player player) |
| HAROLD::Contact_With_Player | 2 | galaxy_queries.cpp:2 | bool Contact_With_Player(int16_t player_idx, int16_t target_idx) | bool Contact_With_Player(id_player player, id_player target) |
| HAROLD::Absolute_Location | 2 | galaxy_queries.cpp:2 | int16_t Absolute_Location(int16_t location) | **gone** |
| HACCESS::Last_Colony_Selected | 2 | galaxy_queries.cpp:2 | int16_t Last_Colony_Selected(int16_t star_idx, int16_t player_idx) | id_colony Last_Colony_Selected(int16_t star_idx, id_player player) |
| OFFICER::Assign_Leader_To_Star | 2 | galaxy_queries.cpp:2 | void Assign_Leader_To_Star(s_player* player, s_leader_data* leader, s_star_data* star, int8_t eta) | void Assign_Leader_To_Star(STATE, s_player* player, id_leader leader, s_star_data* star, int8_t eta) |
| EVENTS::Event_Check_Hyperspace_Flux | 2 | planet_queries.cpp:2 | int16_t Event_Check_Hyperspace_Flux() | int16_t Event_Check_Hyperspace_Flux(const s_game_state& state) |
| MAINPUPS::Colony_Bombing_Popup | 2 | popup_preview.cpp:2 | int16_t Colony_Bombing_Popup( s_combat_bomb_result* bomb, s_invasion_side_info* attacker, s_invasion_side_info* defender, int32_t random_seed, int16_t colony_idx, int16_t | int16_t Colony_Bombing_Popup( s_combat_bomb_result* bomb, s_invasion_side_info* attacker, s_invasion_side_info* defender, int32_t random_seed, id_colony colony_idx, int16 |
| MSG_::N_Msgs_For_Player | 2 | todo.cpp:2 | int16_t N_Msgs_For_Player(int16_t player_idx) | int16_t N_Msgs_For_Player(id_player player) |
| MSG_::First_Msg_For_Player | 2 | todo.cpp:2 | int16_t First_Msg_For_Player(int16_t player_idx) | int16_t First_Msg_For_Player(id_player player) |
| COLONY::Get_Effective_Pop_Player | 1 | colony_queries.cpp:1 | int16_t Get_Effective_Pop_Player(int16_t colony_idx, int16_t pop_idx) | id_player Get_Effective_Pop_Player(const s_colony& colony, int16_t pop_idx) |
| COLONY::Colony_Pop_Is_Annihilation_Target | 1 | colony_queries.cpp:1 | bool Colony_Pop_Is_Annihilation_Target(const s_colony* colony, uint32_t pop) | bool Colony_Pop_Is_Annihilation_Target(const s_colony* colony, const s_colony_pop& pop) |
| POP::Load | 1 | colony_queries.cpp:1 | inline value_type Load(const void* pop) | **gone** |
| COLCALC::Colony_N_Turns_To_Produce | 1 | colony_queries.cpp:1 | int16_t Colony_N_Turns_To_Produce(s_colony* colony) | int16_t Colony_N_Turns_To_Produce(STATE, s_colony* colony) \| int16_t Colony_N_Turns_To_Produce(s_colony* colony) |
| COLMOVE::Get_Num_Unemployed | 1 | colony_queries.cpp:1 | int16_t Get_Num_Unemployed(int16_t colony_idx) | int16_t Get_Num_Unemployed(id_colony colony_idx) |
| EVENTS::Colony_Has_Event | 1 | colony_queries.cpp:1 | int16_t Colony_Has_Event(int16_t colony_idx) | int16_t Colony_Has_Event(STATE, id_colony colony_id) |
| COLONY::Calculate_Current_Production_Turn_Count | 1 | colony_queries.cpp:1 | int16_t Calculate_Current_Production_Turn_Count(int16_t colony_idx) | int16_t Calculate_Current_Production_Turn_Count(id_colony colony_idx) |
| COLONY::Colony_Can_Buy_Product_0 | 1 | colony_queries.cpp:1 | bool Colony_Can_Buy_Product_0(int16_t colony_idx) | bool Colony_Can_Buy_Product_0(id_colony colony_idx) |
| SETTLER::Get_Dest_Planet | 1 | colony_queries.cpp:1 | inline int16_t Get_Dest_Planet(value_type settler_data) | **gone** |
| POP::Is_Native | 1 | colony_queries.cpp:1 | inline bool Is_Native(value_type pop) | inline bool Is_Native(const s_colony_pop& pop) |
| COLMOVE::Give_Colonist_New_Job | 1 | colony_queries.cpp:1 | uint8_t Give_Colonist_New_Job( int16_t colony_idx, int16_t pop_idx, int16_t new_job, bool inter_colony_transfer) | uint8_t Give_Colonist_New_Job( id_colony colony_idx, int16_t pop_idx, int16_t new_job, bool inter_colony_transfer) |
| COLMOVE::Get_Cluster | 1 | colony_queries.cpp:1 | void Get_Cluster(int16_t colony_idx, int16_t start_pop_idx) | void Get_Cluster(id_colony colony_idx, int16_t start_pop_idx) |
| COLMOVE::Send_Cluster | 1 | colony_queries.cpp:1 | void Send_Cluster(int16_t colony_idx, int16_t requested_job) | void Send_Cluster(id_colony colony_idx, int16_t requested_job) |
| SETTLER::Pop_Tries_To_Settle | 1 | colony_queries.cpp:1 | void Pop_Tries_To_Settle( s_colony* source_colony, int16_t selected_pop_idx, s_colony* dest_colony, s_settler_settle_result* result) | void Pop_Tries_To_Settle( STATE, id_colony source_id, int16_t selected_pop_idx, id_colony destination_id, s_settler_settle_result* result) \| void Pop_Tries_To_Settle(STATE, id_colony source, int16_t pop, id_colony destination, s_settler_settle_result* result, const s_planning_context& planning) |
| SETTLER::Settler_ETA | 1 | colony_queries.cpp:1 | int32_t Settler_ETA(s_player* player, int16_t source_star, int16_t dest_star) | **gone** |
| COLONY::Make_Bldg_Array_For_Colony | 1 | colony_queries.cpp:1 | void Make_Bldg_Array_For_Colony(int16_t colony_handle, uint8_t flag) | void Make_Bldg_Array_For_Colony(id_colony colony_handle, uint8_t flag) |
| COLONY::Col_Calc_Wrapper | 1 | colony_queries.cpp:1 | void Col_Calc_Wrapper(int16_t colony_idx) | void Col_Calc_Wrapper(id_colony colony_idx) |
| COLBLDG::Selection_Name | 1 | colony_queries.cpp:1 | char* Selection_Name(int16_t id) | char* Selection_Name(colony_product id) |
| DESIGN::Cost_Of_Design | 1 | colony_queries.cpp:1 | int16_t Cost_Of_Design(int16_t player_idx, struct s_ship_design* ship_design) | int16_t Cost_Of_Design(id_player player, struct s_ship_design* ship_design) |
| COLBLDG::Set_Pending_Refit_Design | 1 | colony_queries.cpp:1 | void Set_Pending_Refit_Design(int16_t ship_idx, const s_ship_design* design) | void Set_Pending_Refit_Design(id_ship ship, const s_ship_design* design) |
| COLBLDG::Add_To_Queue | 1 | colony_queries.cpp:1 | int8_t Add_To_Queue(int16_t prod_idx) | int8_t Add_To_Queue(colony_product prod_idx) |
| INITSHIP::Best_Armor | 1 | combat_native.cpp:1 | int16_t Best_Armor(int16_t player_idx) | int16_t Best_Armor(STATE, owner_slot faction) \| int16_t Best_Armor(owner_slot faction) |
| FIREPTS::Calc_FP_Offsets | 1 | combat_native.cpp:1 | void Calc_FP_Offsets(int16_t* fp_x, int16_t* fp_y, int16_t weapon_id, int16_t shot_count, int16_t attacker_owner, int16_t attacker_ship_id, int16_t attacker_picture_num,  | void Calc_FP_Offsets(int16_t* fp_x, int16_t* fp_y, int16_t weapon_id, int16_t shot_count, owner_slot attacker, int16_t attacker_picture_num, uint8_t attacker_facing_dir,  |
| COMBAT1::Enemy_Dissipator_Exists | 1 | combat_native.cpp:1 | int16_t Enemy_Dissipator_Exists(int16_t player_idx) | int16_t Enemy_Dissipator_Exists(owner_slot owner) |
| FLT1::Scrap_Ships | 1 | commands.cpp:1 | int8_t Scrap_Ships(int16_t player_idx, int16_t* ship_indices, int16_t num_ships, int8_t interactive) | bool Scrap_Ships(id_player player, std::span<const id_ship> keys, bool interactive) |
| MULTPLAY::Hotseat_Player_Status | 1 | commands.cpp:1 | int8_t Hotseat_Player_Status(int16_t player_idx) | int8_t Hotseat_Player_Status(id_player player) |
| COLCALC::Compute_Player_Maintenance | 1 | commands.cpp:1 | void Compute_Player_Maintenance(s_player* plr, STRBUILD::s_builder* debug_out) | void Compute_Player_Maintenance(STATE, s_player* player, STRBUILD::s_builder* out) \| void Compute_Player_Maintenance(STATE, s_player* player, STRBUILD::s_builder* out, int16_t difficulty) |
| DESIGN::Update_Calculated_Design_Data | 1 | design_queries.cpp:1 | void Update_Calculated_Design_Data(int16_t player_idx) | void Update_Calculated_Design_Data(id_player player) |
| DESIGN::Update_Player_Design | 1 | design_queries.cpp:1 | void Update_Player_Design(int16_t player_idx, int16_t design_idx) | void Update_Player_Design(id_player player, int16_t design_idx) |
| INITSHIP::Auto_Strategic_Design_Ship | 1 | design_queries.cpp:1 | void Auto_Strategic_Design_Ship(int16_t player_idx, int16_t design_idx, s_ship_design* design) | void Auto_Strategic_Design_Ship(id_player player, int16_t design_idx, s_ship_design* design) |
| DESIGN::Shield_Cost | 1 | design_queries.cpp:1 | int16_t Shield_Cost(int16_t shield_type) | int16_t Shield_Cost(int16_t shield_type, int16_t hull_size) |
| DESIGN::Computer_Cost | 1 | design_queries.cpp:1 | int16_t Computer_Cost(int16_t computer_type) | int16_t Computer_Cost(int16_t computer_type, int16_t hull_size) |
| OFFICER::Assign_Captain | 1 | empire_panel_queries.cpp:1 | void Assign_Captain(int16_t leader_idx, int16_t ship_idx) | void Assign_Captain(id_leader officer, id_ship key) |
| BILL::Set_My_Spy_Mission | 1 | empire_panel_queries.cpp:1 | void Set_My_Spy_Mission(int16_t target_player_idx, int8_t mission) | void Set_My_Spy_Mission(id_player target, int8_t mission) |
| JIM::Decode_Text_Race2 | 1 | empire_panel_queries.cpp:1 | void Decode_Text_Race2(char* buffer, int16_t race_idx, int16_t max_len) | **gone** |
| NETMOX::Net_Request_AI_Diplomacy | 1 | empire_panel_queries.cpp:1 | void Net_Request_AI_Diplomacy(uint8_t player_idx) | void Net_Request_AI_Diplomacy(id_player player) |
| NETMOX::Net_Request_Human_Diplomacy | 1 | empire_panel_queries.cpp:1 | void Net_Request_Human_Diplomacy(uint8_t player_idx) | void Net_Request_Human_Diplomacy(id_player player) |
| FLEETPOP::Get_Absolute_Location_Scan_Info | 1 | fleet_orders.cpp:1 | void Get_Absolute_Location_Scan_Info( int16_t ship_idx, int16_t* value, int16_t* star_idx, int16_t* info_type) | void Get_Absolute_Location_Scan_Info( const s_ship_data& ship, int16_t* value, int16_t* star_idx, int16_t* info_type) |
| HACCESS::Is_Combat_Ship | 1 | fleet_orders.cpp:1 | bool Is_Combat_Ship(int16_t ship_index) | **gone** |
| SHIPMOVE::Apply_Player_Movement_Order | 1 | fleet_orders.cpp:1 | bool Apply_Player_Movement_Order(int16_t* ship_list, int16_t destination_star_idx, s_ship_move_info* move_info) | bool Apply_Player_Movement_Order(std::span<const id_ship> ships, s_star_destination destination, s_ship_move_info* result) |
| MAINPUPS::New_Colony_Confirmation_Box | 1 | fleet_orders.cpp:1 | int8_t New_Colony_Confirmation_Box(int16_t planet_idx) | int8_t New_Colony_Confirmation_Box(id_planet planet_idx) |
| COLONIZE::Make_New_Outpost | 1 | fleet_orders.cpp:1 | void Make_New_Outpost(int16_t planet_idx, int16_t player_idx) | bool Make_New_Outpost(id_planet planet_id, id_player player_idx) |
| COLONIZE::Make_New_Colony | 1 | fleet_orders.cpp:1 | void Make_New_Colony(int16_t planet_idx, int16_t player_idx) | bool Make_New_Colony(id_planet planet_id, id_player player_idx) |
| COLCALC::Update_Player_Stats | 1 | fleet_orders.cpp:1 | void Update_Player_Stats(s_player* player) | void Update_Player_Stats(STATE, s_player* player) \| void Update_Player_Stats(STATE, s_player* player, int16_t difficulty) |
| invasion::Unload_Transports | 1 | fleet_orders.cpp:1 | int Unload_Transports(s_colony* colony, int16_t* transport_ship_ids, int num_transports) | int Unload_Transports(s_colony& colony, std::span<const id_ship> transports) |
| SHIPS::Deploy_Ships_To_Attack_Antares | 1 | fleet_orders.cpp:1 | int16_t Deploy_Ships_To_Attack_Antares() | int16_t Deploy_Ships_To_Attack_Antares(std::span<const id_ship> keys) (we had changed it too) |
| HACCESS::Set_All_Star_Relocations | 1 | fleet_orders.cpp:1 | void Set_All_Star_Relocations(int16_t target_star_idx, int16_t player_idx) | void Set_All_Star_Relocations(STATE, id_star target, id_player player) |
| INITSHIP::Get_Ship_Combat_Bonuses | 1 | fleet_panel_queries.cpp:1 | void Get_Ship_Combat_Bonuses(int16_t ship_idx, int16_t* ship_defense, int16_t* ship_missile_defense, int16_t* ship_attack) | void Get_Ship_Combat_Bonuses(STATE, int16_t strategic_combat, const s_ship_data& ship, int16_t* ship_defense, int16_t* ship_missile_defense, int16_t* ship_attack) |
| FLT1::Star_Relocation | 1 | fleet_panel_queries.cpp:1 | void Star_Relocation(int16_t* star_from_ptr, int16_t* star_to_ptr, int16_t star_idx) | void Star_Relocation(id_star& source, int16_t star_idx) |
| HACCESS::Set_Relocation | 1 | fleet_panel_queries.cpp:1 | void Set_Relocation(int16_t star_idx, int16_t player_idx, int16_t target_star_idx) | void Set_Relocation(STATE, id_star source, id_player player, id_star destination) |
| HACCESS::Clear_Star_Relocation | 1 | fleet_panel_queries.cpp:1 | void Clear_Star_Relocation(int16_t star_idx, int16_t player_idx) | void Clear_Star_Relocation(STATE, id_star source, id_player player) |
| SYS::Ok_To_View_System | 1 | galaxy_queries.cpp:1 | bool Ok_To_View_System(int16_t star_idx, int16_t player_idx) | bool Ok_To_View_System(int16_t star_idx, id_player player) |
| HAROLD::Player_Sighted_Monster | 1 | galaxy_queries.cpp:1 | bool Player_Sighted_Monster(int16_t player_id, int16_t star_id) | bool Player_Sighted_Monster(id_player player, int16_t star_id) |
| MAINSCR::Do_Colony_Screen | 1 | galaxy_queries.cpp:1 | void Do_Colony_Screen(int16_t colony_idx, int16_t* status_flag) | void Do_Colony_Screen(id_colony colony_idx, int16_t* status_flag) |
| MAINSCR::Toggle_Game_Option | 1 | galaxy_queries.cpp:1 | void Toggle_Game_Option(int16_t option_idx, bool announce = true) | void Toggle_Game_Option(int16_t option_idx) (we had changed it too) |
| OFFICER::Officer_Has_Special_Skill | 1 | galaxy_queries.cpp:1 | bool Officer_Has_Special_Skill(int16_t player_num, int16_t leader_idx, int16_t skill_idx) | bool Officer_Has_Special_Skill(id_player player, id_leader leader, int16_t skill_idx) \| inline bool Officer_Has_Special_Skill(id_player player, int16_t catalog_slot, int16_t skill_idx) |
| OFFICER::Officer_Has_General_Skill | 1 | galaxy_queries.cpp:1 | bool Officer_Has_General_Skill(int16_t player_num, int16_t leader_index, int16_t skill_id) | bool Officer_Has_General_Skill(id_player player, id_leader leader, int16_t skill_id) \| inline bool Officer_Has_General_Skill(id_player player, int16_t catalog_slot, int16_t skill_id) |
| OFFICER::Officer_Skill_Bonus | 1 | galaxy_queries.cpp:1 | int32_t Officer_Skill_Bonus(uint32_t unused, int16_t leader_idx, int16_t skill_idx) | inline int32_t Officer_Skill_Bonus(uint32_t, int16_t catalog_slot, int16_t skill_idx) \| int32_t Officer_Skill_Bonus(id_leader leader, int16_t skill_idx) |
| SYS::Potential_Colony_Info_Popup | 1 | galaxy_queries.cpp:1 | void Potential_Colony_Info_Popup(int16_t planet_idx) | void Potential_Colony_Info_Popup(id_planet planet_idx) |
| MAINPUPS::Random_New_Officer_Popup | 1 | galaxy_queries.cpp:1 | bool Random_New_Officer_Popup(int16_t player_idx) | bool Random_New_Officer_Popup(id_player player) |
| OFFICER::Hire_Officer | 1 | galaxy_queries.cpp:1 | void Hire_Officer(int16_t player_idx, int16_t leader_idx) | void Hire_Officer(id_player player_idx, int16_t leader_idx) |
| REPORT::Must_Display_Reports | 1 | hotseat.cpp:1 | uint8_t Must_Display_Reports(int16_t player_idx) | uint8_t Must_Display_Reports(id_player player_idx) |
| SCORE::Player_Score | 1 | hotseat.cpp:1 | int16_t Player_Score(int16_t player_idx) | int16_t Player_Score(id_player player) |
| BILL::Get_History_Params | 1 | info_queries.cpp:1 | int16_t Get_History_Params(int16_t* out_history_length) | int16_t Get_History_Params(STATE, int32_t stardate, int16_t* out_history_length) |
| NETMOX::Human_Requesting_Diplomacy | 1 | native.cpp:1 | int32_t Human_Requesting_Diplomacy() | id_player Human_Requesting_Diplomacy() |
| CHAT::Receive_Chat_Msg | 1 | net_chat.cpp:1 | void Receive_Chat_Msg(uint8_t player_id, const char* text) | void Receive_Chat_Msg(id_player sender, const char* text) |
| PLNTSUM::Planet_Has_Players_Colony | 1 | planet_queries.cpp:1 | bool Planet_Has_Players_Colony(int16_t planet_idx) | bool Planet_Has_Players_Colony(id_planet planet_idx) |
| PLNTSUM::Planet_Is_Outpost_Planet | 1 | planet_queries.cpp:1 | bool Planet_Is_Outpost_Planet(int16_t planet_idx) | bool Planet_Is_Outpost_Planet(id_planet planet_idx) |
| PLNTSUM::Planet_Has_Been_Visited | 1 | planet_queries.cpp:1 | bool Planet_Has_Been_Visited(int16_t planet_index) | bool Planet_Has_Been_Visited(id_planet planet_index) |
| HAROLD::First_Ship_Orbiting_Star | 1 | planet_queries.cpp:1 | int16_t First_Ship_Orbiting_Star(s_star_data* star) | **gone** |
| PLNTSUM::Productivity_Penalty | 1 | planet_queries.cpp:1 | int16_t Productivity_Penalty(int16_t player_idx, int16_t planet_gravity) | int16_t Productivity_Penalty(id_player player, int16_t planet_gravity) |
| PLNTSUM::Planet_In_Range_Of_A_Colony | 1 | planet_queries.cpp:1 | bool Planet_In_Range_Of_A_Colony(int16_t planet_idx) | bool Planet_In_Range_Of_A_Colony(id_planet planet_idx) |
| PLNTSUM::Planet_Has_Adverse_Gravity | 1 | planet_queries.cpp:1 | bool Planet_Has_Adverse_Gravity(int16_t planet_idx, int16_t player_idx) | bool Planet_Has_Adverse_Gravity(id_planet planet_idx, id_player player) |
| PLNTSUM::Planet_Is_Enemy_Controlled | 1 | planet_queries.cpp:1 | bool Planet_Is_Enemy_Controlled(int16_t planet_idx, int16_t player_idx) | bool Planet_Is_Enemy_Controlled(id_planet planet_idx, id_player player) |
| PLNTSUM::Planet_Has_Hostile_Environment | 1 | planet_queries.cpp:1 | bool Planet_Has_Hostile_Environment(int16_t planet_idx) | bool Planet_Has_Hostile_Environment(id_planet planet_idx) |
| PLNTSUM::Planet_Is_Mineral_Scarce | 1 | planet_queries.cpp:1 | bool Planet_Is_Mineral_Scarce(int16_t planet_idx) | bool Planet_Is_Mineral_Scarce(id_planet planet_idx) |
| PLNTSUM::Send_Nearest_Ship | 1 | planet_queries.cpp:1 | void Send_Nearest_Ship(int16_t explored_idx) | void Send_Nearest_Ship(id_planet explored_idx) |
| PLNTSUM::Undo_Send_Order | 1 | planet_queries.cpp:1 | void Undo_Send_Order(int16_t planet_idx, int16_t order_type) | void Undo_Send_Order(id_planet planet_idx, int16_t order_type) |
| OCPOLPUP::Occupation_Policy_Popup | 1 | popup_preview.cpp:1 | void Occupation_Policy_Popup() | void Occupation_Policy_Popup(id_colony colony) |
| COLGCBT::Colony_Combat_Screen | 1 | popup_preview.cpp:1 | void Colony_Combat_Screen(s_invasion_side_info* attacker, s_invasion_side_info* defender, uint32_t seed, int16_t colony_idx) | void Colony_Combat_Screen(s_invasion_side_info* attacker, s_invasion_side_info* defender, uint32_t seed, id_colony colony_idx) |
| MAINPUPS::New_Colony_Selection_Popup | 1 | popup_preview.cpp:1 | int16_t New_Colony_Selection_Popup(int16_t star_idx, uint8_t using_colony_ship) | id_planet New_Colony_Selection_Popup(int16_t star_idx, uint8_t using_colony_ship) |
| MAINPUPS::New_Outpost_Selection_Popup | 1 | popup_preview.cpp:1 | int16_t New_Outpost_Selection_Popup(int16_t star_id) | id_planet New_Outpost_Selection_Popup(int16_t star_id) |
| MAINPUPS::Defense_Colony_Selection_Popup | 1 | popup_preview.cpp:1 | int16_t Defense_Colony_Selection_Popup(int16_t star_idx, int16_t player_idx) | defense_selection Defense_Colony_Selection_Popup(int16_t star_idx, id_player player) |
| MAINPUPS::Dragon_New_Star_Popup | 1 | popup_preview.cpp:1 | int16_t Dragon_New_Star_Popup(int16_t player_idx, int16_t star_idx) | id_star Dragon_New_Star_Popup(id_player player, id_star origin) |
| MAINPUPS::Player_Attacked_Popup | 1 | popup_preview.cpp:1 | void Player_Attacked_Popup(int16_t attacker_idx, int16_t defender_idx, int16_t star_idx, int16_t colony_idx) | void Player_Attacked_Popup(owner_slot attacker, owner_slot defender, int16_t star_idx, id_colony colony_idx) |
| MAINPUPS::Colony_Selection_Popup | 1 | popup_preview.cpp:1 | int16_t Colony_Selection_Popup( s_invasion_side_info* attacker, s_invasion_side_info* defender, int32_t random_seed, int16_t colony_idx, int16_t bombardment_result, int8_ | int16_t Colony_Selection_Popup( s_invasion_side_info* attacker, s_invasion_side_info* defender, int32_t random_seed, id_colony colony_idx, int16_t bombardment_result, int |
| COLXPORT::N_Colonies | 1 | save_queries.cpp:1 | int16_t N_Colonies(int16_t player_idx) | int16_t N_Colonies(id_player player) |
| REPORT::Player_Ship_Type_At_Star | 1 | todo.cpp:1 | s_ship_data* Player_Ship_Type_At_Star(int16_t owner, int16_t ship_type, int16_t location, int8_t include_just_built) | s_ship_data* Player_Ship_Type_At_Star(id_player owner, int16_t ship_type, int16_t location, int8_t include_just_built) |
| REPORT::Player_Colony_Base_At_Star | 1 | todo.cpp:1 | s_colony* Player_Colony_Base_At_Star(int16_t player_idx, int16_t star_idx) | id_colony Player_Colony_Base_At_Star(id_player player_idx, int16_t star_idx) |
| OFFICER::Set_Officer_To_Player | 1 | todo.cpp:1 | void Set_Officer_To_Player(int16_t officer_idx, int16_t player_idx, uint8_t is_instant) | Set_Officer_To_Player(leader_slots::Decode(catalog_slot), player, is_instant) \| inline void Set_Officer_To_Player(int16_t catalog_slot, id_player player, uint8_t is_instant) |
| NETMOX::Accept_Diplomacy_Request | 1 | todo.cpp:1 | void Accept_Diplomacy_Request(int player_idx) | void Accept_Diplomacy_Request(id_player player) |
| NETMOX::Refuse_Diplomacy_Request | 1 | todo.cpp:1 | void Refuse_Diplomacy_Request(int player_idx) | void Refuse_Diplomacy_Request(id_player player) |
| REPORT::Has_Officer_For_Hire | 1 | todo.cpp:1 | int8_t Has_Officer_For_Hire(int16_t player_idx, int8_t hire_flag) | int8_t Has_Officer_For_Hire(id_player player_idx, int8_t hire_flag) |
| COLONIZE::Star_N_Colonizable_Planets_For_Player | 1 | todo.cpp:1 | int16_t Star_N_Colonizable_Planets_For_Player(s_star_data* star, int16_t player_idx) | int16_t Star_N_Colonizable_Planets_For_Player(s_star_data* star, id_player player_idx) |

#### Fork-added functions in upstream files (absent at 068ead04 because they are ours)

vfs::Package_Sources (3: native.cpp, package_catalog.cpp, facade.cpp), vfs::Load_Position (3: assets.cpp), COLONY::Building_Can_Be_Scrapped (2: colony_queries.cpp), COLBLDG::Forget_Refit_Originals (2: colony_queries.cpp), COMBAT1::Combat_Wait_Is_Available (2: combat_native.cpp), COMBAT1::Apply_Tactical_Action (2: combat_native.cpp, combat_native.h), sound::Release_Held_Sounds (2: native.cpp), vfs::Package_Load_Position (2: assets.cpp), vfs::Mount_Generation (2: assets.cpp), COLONY::Building_Scrap_Refund (1: colony_queries.cpp), COLONY::Scrap_Building (1: colony_queries.cpp), COLONY::Buy_Or_Unbuy_Product (1: colony_queries.cpp), COLBLDG::Commit_Build_Queue (1: colony_queries.cpp), COMBAT1::Boarding_Check (1: combat_native.cpp), COMBAT1::Apply_Boarding (1: combat_native.cpp), DIP_SCRN::Native_Listen_Request (1: multiplayer_lobby.cpp), DIP_SCRN::Session_Chat_Json (1: multiplayer_lobby.cpp), sound::Hold_New_Sounds (1: native.cpp), DIP_SCRN::Send_Meeting_Chat (1: net_chat.cpp), config::Parse_Mod_Manifest (1: package_catalog.cpp), config::Check_Config_File (1: package_catalog.cpp), config::Check_Config_Text (1: package_catalog.cpp), config::Check_Save_Config_File (1: package_catalog.cpp), SCIENCE::Native_Tech_Select_With (1: popup_preview.cpp), EVENTS::Preview_Native_Gnn (1: popup_preview.cpp), vfs::Lbx_Entry_Load_Position (1: assets.cpp), REPORT::Colonization_At_Star (1: todo.cpp)

#### Unchanged (signature identical at 068ead04), by call count

HAROLD::H_Message 54, JIM::Get_Text_Message 14, struct_::Test_Bit_Field 10, config::Find_Variable 10, ESTRINGS::E_Strings 9, KEN::Ken_Get_Text_Message 8, OFFICER::Leader_Name 8, GENDRAW::Message_Box 8, user_paths::Is_Enabled 8, struct_::Clear_Structure 7, user_paths::Get_Directory 7, COMBINIT::Ship_Center_Offsets 6, game_random::Get_Random_Seed 6, LOADSAVE::Save_Session_Related_Settings 6, RUSS::Mox_Update 6, MOX2::Get_Auto_Function 6, MOX2::Put_Auto_Function 6, vfs::File_Exists 6, config::Read_State_Value 6, vfs::Shutdown 6, config::Decode_Cp850_To_Utf8 5, SHIPS::Build_Ship_Icons 5, SHIPS::Set_Ship_Icon_XYs 5, HAROLD::XY_To_Star_Id 5, BILL::Get_My_Agent_Number 5, MOVEBOX::Moveable_Box_Selected 5, CMBTMOV1::Ship_Is_In_Stasis 4, DESIGN::Weapon_Type 4, legacy_world::Player_Id 4, HAROLD::User_Box 4, string_overrides::Apply_String 4, FILEDEF::Get_Game_Type_From_Saved_Game 4, vfs::Resolve_Read_Path_No_Zip 4, CMBTDRW1::Relative_Bearing 3, COLBLDG::Colony_Production_Ship_Index 3, COLONY::Satellite_Anim_Pic 3, game_random::Set_Random_Seed 3, TEXTBOX::Get_Help_Lbx_Name 3, COLBLDG::Build_Weapon_String 3, FILEDEF::Save_Game 3, netcode::Net_Uninit 3, ERICNET::Mox_Play_Sound 3, DESIGN::Weapon_Needs_Racks 3, DESIGN::Design_Weapon_Damage_String 3, DESIGN::Missile_Rack_Quantity 3, JIM::Decode_Text_Stat 3, NETMOX::No_AI_Diplomacy_Allowed 3, NETMOX::Net_May_Begin_Human_Diplomacy 3, NETMOX::Net_End_Human_Diplomacy 3, MAINSCR::Update_Star_Owners 3, MOVEBOX::Vanish_Fleet_Movement_Box 3, HAROLD::Star_Guarded_By_Monster 3, HAROLD::Contact_With_One_Colony 3, JIM::Play_Background_Music 3, NEWGAME::Globals_To_Temps 3, FILEDEF::Load_Game 3, allocate::Push_Block 3, allocate::Pop_Block 3, FILEDEF::Save_Game_Settings 3, NETMOX::Mox_Send_Message 3, config::Get_Variable_Type 3, config::Get_Variable_Name 3, vfs::Add_Raw_Search_Path 3, config::Shutdown_Config_Loader 3, config::Shutdown_Runtime 3, remap::Get_Palette_Animation_Color 2, CMBTFIRE::Facing_Shield 2, COLBLDG::Option_String 2, STRBUILD::Init 2, COLCALC::Colony_Producing_Product_Cost 2, COLMOVE::Clear_Cluster 2, COLBLDG::Build_Arrays 2, COMBINIT::Is_Combat_Satellite 2, CMBTFIR2::Total_Internal_Space 2, COMBAT1::Weapon_Is_On 2, COMBAT1::Combat_Side_Wait_Is_Available 2, CMBTDRW1::Get_Weapon_Arc 2, CMBTDRW1::Relative_Bearing_XY 2, CMBTMIS::Get_Multiple_Missile_Coords 2, NETMOX::Net_Debug_Log 2, CMBTMOV1::Wait_Until_Net_Opponent_Finished 2, video::Set_Page_Off 2, GENDRAW::Do_Confirmation_Box 2, ERIC::Fast_Fade_Out 2, DESBOX::Special_System_Choices 2, DESBOX::Special_System_Exclusion 2, DESBOX::Items_Selected 2, DESIGN::Weapon_Cost 2, GENDRAW::Confirmation_Box 2, BILL::Set_My_Agent_Number 2, NETMOX::Net_May_Begin_AI_Diplomacy 2, FLEETPOP::Clear_Ship_Node_Selection_Flags 2, MOVEBOX::Vanish_System_Display_Box 2, MAINSCR::Set_Popup_Draw_XY 2, MOVEBOX::Move_Box_To_Top 2, MAINSCR::Update_Ship_Icons_In_Between_Turns 2, legacy_world::Ship_Id 2, HAROLD::Player_Has_Dimensional_Portal 2, HAROLD::Player_Has_Artemis_Net 2, COLCALC::Format_Food2 2, TECH::Get_Hyper_Tech_App_ID 2, COLCALC::Player_Research_Cost 2, TECH::Technology_Fields_Name 2, sound::Set_Sound_Max_Volume 2, vfs::Init 2, MULTPLAY::Restore_Hotseat_Map_Info 2, raceopt::Format_Numeric_Trait 2, SCORE::Create_Default_HOF_File 2, farload::Far_Reload_Next_Data 2, NEWGAME::Temps_To_Globals 2, NEWGAME::Random_Player_Count_Selected 2, raceopt::Convert_Flags_To_Player 2, netcode::Net_Get_Users 2, vfs_detail::Build_Candidate_Path_ 2, vfs_detail::Resolve_Candidate_Path_ 2, config::Parse_Cfg 2, PLNTSUM::Build_Ship_Summary 2, PLNTSUM::Reset_Ship_To_Star_Distances 2, PLNTSUM::Update_Ship_Etas 2, MAINPUPS::New_System_Discovery_Popup 2, REPORT::Order_Turn_Summary_Messages 2, REPORT::Is_Serious_Msg 2, generated::Get_Default_Value 2, timer::Handle_Animation_Speed_Key 1, BEAMS::Beam_SFX 1, COLSUM::Load_Colsum_Strings 1, COLSUM::Event_Good 1, BUILD_QUEUE::Decode_Autobuild_Preset 1, BUILD_QUEUE::Is_Legacy_Autobuild 1, GENDRAW::Help 1, COLDRAW::Load_Road_List_Anims 1, COLDRAW::Road_Back_To_Front 1, COLONY::Bldg_Back_To_Front 1, COLONY::Bldg_Coords_To_Effective_Frame 1, COLBLDG::Colony_Production_From_Ship_Design_Index 1, AIBUILD::Refit_Cost 1, COLBLDG::Star_N_Uncolonized_Worlds 1, COLBLDG::Add_Refited_Ship_To_Queue 1, COLBLDG::Delete_From_Queue 1, COLBLDG::Insert_Before_Queue_Slot 1, COLBLDG::Defragment_Queue 1, COMBINIT::Combat_Satellite_Hull_Class 1, COMBINIT::Does_Combat_Ship_Have_Special 1, CMBTFIRE::Does_Combat_Planet_Have_Defenses 1, CMBTFIRE::Ground_Defense_Structure 1, CMBTFIR2::Max_Total_Internal_Space 1, CMBTMOV1::Ship_In_Black_Hole 1, CMBTDRW1::Crew_Quality_String 1, CMBTFIRE::Target_Is_Legal_For_Weapon 1, CMBTFIRE::Weapon_In_Range 1, CMBTMIS::Missile_Type 1, CMBTMIS::Picture_Count 1, CMBTMIS::Get_Multiple_Torpedo_Coords 1, CMBTMIS::Missile_Targets_Ship 1, special::Absolute_Interpolate_Line 1, CMBTMIS::Coord_Movement 1, BEAMS::Planet_Size_To_Shield_Size 1, COMBINIT::Combat_Planet_Size 1, BEAMS::Ship_Size_To_Shield_Size 1, animate::Get_Animation_Frame_Count 1, BEAMS::Shield_Anims 1, FIREPTS::N_Fire_Points 1, BEAMS::Is_Steve_Stuff_Weapon 1, CMBTFIR2::Set_Combat_Ship_Done 1, CMBTFIR2::Already_Boarded 1, COMBAT1::Assign_Combat_Grids 1, CMBTDRW1::Draw_Main_Combat_Screen 1, RUSS::Assert_Settings 1, MAINSCR::Do_Next_Turn 1, fields::Clear_Fields 1, MAINSCR::Clear_Main_Screen_Fields 1, MAINSCR::Draw_Mini_Main_Screen 1, video::Copy_Off_To_Back 1, RUSS::Mox_Sync_Update 1, video::Set_Refresh_Stencil 1, MAINSCR::Get_Ship_Stack_For_Officers_Screen 1, MAINSCR::Get_Star_Id_For_Officers_Screen 1, sound::Stop_Sound 1, MAINSCR::Get_Research_Unit_String 1, COLCALC::Player_N_Turns_Until_Research_Complete 1, COLCALC::Chance_For_Research_Breakthrough 1, maintain::Ship_Scrap_Value 1, DESIGN::Get_Tech_Description_Lbx_Name 1, DESBOX::Valid_Modifications 1, DESBOX::Mod_Allowed_On_Weapon_Type 1, DESIGN::Total_Design_Space 1, DESIGN::Current_Design_Combat_Speed 1, DESIGN::Current_Design_Structural_Points 1, DESIGN::Current_Design_Armor_Absorption 1, DESIGN::Shield_Strength 1, DESIGN::Current_Shield_Damage_Points_Blocked 1, DESIGN::Build_Design_Template 1, INITSHIP::Get_Design_Combat_Bonuses 1, DESIGN::Printed_Design_Cost 1, DESIGN::Get_Ship_Design_Name 1, DESIGN::Clear_Weapon_Slot 1, DESBOX::Update_Weapon_Replacement 1, DESIGN::Clear_Special_System_Slot 1, DESIGN::Clear_Design 1, DESBOX::System_Added_Cost_And_Space 1, DESIGN::Shield_Space 1, OFFICER::Move_Officer_To_Limbo 1, OFFICER::Move_From_Limbo_To_Pool 1, OFFICER::Dismiss_Officer 1, spy::Compute_Spy_Bonuses 1, NETMOX::Net_Cancel_AI_Diplomacy_Request 1, NETMOX::Net_Cancel_AI_Diplomacy_Confirmed 1, NETMOX::Net_End_AI_Diplomacy 1, NETMOX::Allowed_To_Cancel_Human_Diplomacy 1, NETMOX::Human_Diplomat_Says_Wait 1, NETMOX::Net_Human_Rejected_Diplomacy 1, NETMOX::Net_Cancel_Human_Diplomacy_Request 1, strings::String_To_Upper 1, FLEETPOP::Fleet_Box_Data 1, FLEETPOP::N_Fleet_Icons 1, HACCESS::Clear_Fleet_Box_Selected_Ship_Status 1, SHIPS::Get_Ship_Icon_Coords 1, MISC::Occluded 1, COLONIZE::Allocate_New_Colony_Slots 1, COLLAND::Colony_Landing_Screen 1, HACCESS::Ship_Stack_Star_Id 1, DESIGN::Weapon_Arc_String 1, GEO::Parsecs_Between_Stars 1, FLT1::Okay_To_Set_Relocate_Star 1, FLT1::Okay_To_Set_Relocate_To_Star 1, mouse::Set_Mouse_List 1, FLEETPOP::Set_Fleet_Movement_Icon_Selections 1, HAROLD::Star_Is_Outpost_Star 1, HAROLD::N_Colony_Owners 1, HAROLD::Colony_Owners 1, MAP_SCALE::Influence_Overlay_Map_Radius_ 1, SHIPS::Enemy_Ship_Heading_Toward_Our_Colony 1, OFFICER::Get_Skill_Description_LBX_Name 1, SYS::N_Ships_By_Type_In_Stack 1, GEO::Get_Orbit_Display_X_Y 1, HAROLD::Star_Has_Dimensional_Portal 1, HAROLD::Star_Has_Artemis_Net 1, COLCALC::Compute_Potential_Colony_Info 1, sound::Stop_Stream 1, JIM::Stop_Background_Music 1, sound::Stream_On 1, sound::Set_Stream_Max_Volume 1, sound::Set_Stream_Volume 1, sound::Sound_On 1, vfs_detail::Normalize_Asset_Path_ 1, vfs_detail::Resolve_Raw_Asset_Path_ 1, platform::Request_Exit 1, platform::Game_Thread_Exited 1, MAINSCR::Center_Map 1, MAINSCR::Fade_Into_Main_Screen 1, INFO::Smooth_History_Data 1, BILL::Set_Plyr_Info_Btns 1, INFO::Get_Plyr_Hist_Btns 1, INFO::Set_Plyr_Hist_Btns 1, SCORE::HOF_Version_Number 1, config::Get_Loaded_Mods 1, MAINMENU::Init_Credits 1, SCORE::Read_HOF_File 1, raceopt::Reload_Option_Strings 1, raceopt::Convert_Player_To_Flags 1, RACESEL::Convert_Custom_Race_Flags 1, raceopt::Calculate_Picks 1, struct_::Copy_Structure 1, INITGAME::Init_New_Game 1, NEWGAME::Player_Count_For_Initialization 1, config::Validate_Semantic_Version_Range 1, config::Semantic_Version_Matches 1, MULTPLAY::Do_Get_Valid_MP_Save_Games 1, JIM::Play_Streaming_Music 1, sound::Pitch_Bend_Sound 1, sound::Fadeout_Sound 1, key::Keyboard_Status 1, key::Read_Key 1, fields::Clear_Mouse_Buffer 1, MAINSCR::Warn_About_Cheating_Players 1, fonts::Load_Palette 1, MAINSCR::Set_Reload_Fleet_Box_Palette_Flag 1, SYS::Clear_System_Display_Loaded_Flag 1, SAVEGAME::Consume_Loaded_Config_Message 1, namestar::Change_Home_Star_Name_Popup 1, namestar::Star_Name_Popup_Map_Center_X 1, namestar::Star_Name_Popup_Map_Center_Y 1, FMTPARA::Get_Item_Value 1, ERIC::Play_Planetary_Destruction_Flic 1, NETTURN::Net_Next_Turn 1, TEXTBOX::Do_Text_Box 1, GENDRAW::Message_Box_Exploding 1, CHAT::Send_Chat_Msg 1, netcode::Net_Send_Message 1, vfs::Get_Package_Source_Stamp 1, HACCESS::Special_Is_Planet_Special 1, GENDRAW::Warning_Box 1, council::Main_Council_Screen 1, ANTAROOM::Main_Antaran_Room_Screen 1, ERIC::Play_Amoeba_Flic 1, fields::Get_List_Field 1, config::Get_Runtime_Schema 1, config::Get_Variable_Node 1, config::Decode_Assignment 1, video::Publish_Off_Page 1, SAVEGAME::Write_Game 1, LOADSAVE::Is_Valid_Game_Type 1, MISC::Get_Time_Stamp 1, config::Read_Config_Snapshot 1, platform::Reset_Exit 1, SAVEGAME::Read_Extension 1, animate::Set_Animation_Frame 1, bitmap::Draw_Picture_To_Bitmap 1, MAINPUPS::Officer_Gains_Level_Popup 1, MAINPUPS::Marooned_Officer_Joins_Popup 1, MAINPUPS::Marooned_Officer_Fails_Popup 1, vfs::Set_User_Config_Path 1, vfs::Set_User_Mods_Path 1, user_paths::Get_Game_Asset_Directories 1, config::Get_Config_Group 1, config::Get_Variable_Group 1, user_paths::Init 1
