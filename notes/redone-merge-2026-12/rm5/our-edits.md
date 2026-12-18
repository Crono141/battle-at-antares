# Inventory: Antares edits to upstream files vs Redone PR #43 (state refactor)

Refs: BASE `705247eb` (last Redone merge; also the merge base of OURS and SR), OURS `origin/main` `0e02f760`, SR `068ead04` (PR #43 head; SRBASE `66bcf83d` is 14 Redone commits past BASE, so "SR" below means BASE..068ead04, which is what the merge applies).
Method: `git diff -U0` BASE..OURS and BASE..SR per file; each hunk mapped to its enclosing function at BASE (brace parser `notes/antares/rm5/data/edits/inv.py`, raw data `inv.json`, readable dump `inv-summary.txt`). "Adjacent" = an SR hunk within 3 lines of ours (where textual conflicts come from). Line numbers: OURS = new side of our diff; SR = function start in 068ead04. Nothing in the repo was touched.

**Totals.** Our edits to upstream files: 123 files in `src/game` (+4561/-722), 3 build files, 27 test files; 51 brand-new files (list at the end). SR leaves 45 of these 153 files alone. Merge: 51 conflict files, 105 regions (diff3): **32 trivial, 17 moderate, 2 hard** (`colbldg.cpp`, `report.cpp`). `mainpups.cpp` is moderate as a conflict but hard once compile fallout is counted.

Headline risks beyond the textual conflicts:
1. **Silent compile breaks.** SR removes 58 header globals (`MOX::player/planet/colony/ship/star/leaders`, `PLAYER_NUM`, `NUM_*`, `stardate`, `planet_count`, `combat_attacker/defender_player`, ...), keeps 18 as `inline auto&` aliases into `game::current_session`/`current_state`, and re-types others to ids (`colony_handle`, `planet_handle`, `star_handle`, `council_members`, `current_ambassador`, `cmbt_colony_id`, ...). 174 of our added lines in 31 `src/game` files use removed or re-typed globals. Only 38 of them are inside conflict regions; 136 merge cleanly (41 in 8 files with no conflict at all). `src/antares` (all ours) has 922 such references in 25 files, plus at most 221 calls in 15 files to functions SR re-typed (part 3).
2. **Typed ids are aggregates.** `game::id_player{uint32_t}` (`object_ids.h:31`) has no implicit conversion from `int16_t`, so every call we make with an index into a re-typed function breaks. At most 954 header functions changed signature and 107 disappeared; these are upper bounds, since a parameter rename counts as a change.
3. **Star keys are no longer rows.** `legacy_ids.h` says "Star keys do not imply a position; resolve them with the owning state's roster". Our native queries index stars by row throughout.
4. **Three D16 sites sit inside conflict regions:** `combfind.cpp` GNN_Reports_Combat, `dip_scrn_main.cpp` bad music, `report.cpp` Antarans. Taking SR's side there quietly reverts D16; rerun `rng_audit.py` and the replay afterwards.
5. **SR converged on D25 in three places**, with its own key-span forms:
   - `FLT1::Scrap_Ships(id_player, span<id_ship>, bool)`, now at `fleet_summary.cpp:206`;
   - `SHIPS::Deploy_Ships_To_Attack_Antares(span<id_ship>)`;
   - `COLONIZE::Found_From_Ship(...)`, which replaces the outpost and colonise bodies in `mainscr2.cpp`.

   Take SR's forms and retire ours, but keep our officer pooling (`antares::fleet::Consume_Ship`, `src/antares/fleet_orders.cpp:16`): SR's `entity_allocation::Retire_Ship` only sets status 5 (`entity_allocation.h:24`).
6. **`combat_data[].owner` changed type.** SR uses `factions::Legacy_Code(...)` inside the tactical switch that we moved into `Apply_Tactical_Action`, and the change reaches `src/antares/combat_native.cpp` (42 global references).

## 1. Our edits to upstream files (`src/game`), and what SR did to the same regions

Category key: *render hook* = twin-plane/HD hooks (D21/D22 where noted); *native hook (D25)* = a branch that hands a screen or popup to the native frontend; *D25 argument form* = a function refactored to take plain arguments; *D25 combat events* = WP3.9d rules/drawing split; *D16* = `antares::cosmetic_random`. "unchanged: N regions" = SR does not touch those functions. Function names come from a heuristic parser; "file scope" = includes or declarations. **A large `+N/-0` entry is usually new helper functions inserted after the named function** (spot-checked: `Native_Colony_Combat_Popup` before `Colony_Combat_Popup` in mainpups.cpp; `Native_Scene_Open`...`Send_Meeting_Chat` after `Diplomacy_Display_Response`; `Native_Room_Wanted`/`Native_Tech_Select*` before `Science_Room`); the SR column then describes the named function, and the inserted helpers merge as new text.

Build files: `CMakeLists.txt` (+328/-5: the antares library and `src/antares` globs, launcher/Godot/GDExtension targets, options, packaging, install; 17 hunks, OURS:101-1735) is **not touched by SR**; SR's added or deleted `src/game/*.cpp` files are picked up by the existing `GLOB_RECURSE` (OURS:806). `cmake/tests/shared_objects.cmake` (+3: stb_vorbis include, GOG-installer objects) is unchanged in SR. `cmake/tests/unit.cmake` is covered in part 4.

| File | Cat. | +/- | Our edited regions (function@OURS line) | SR on the same regions (function@SR line) | Conflict? |
|---|---|---|---|---|---|
| `src/game/allocate.cpp` | render hook | +4/-0 | Allocate_First_Block@188, Pop_Block@251, Allocate_First_Block_No_Header@270, Release_Block@308 | Allocate_First_Block@183: body edited (+5/-2 of 5 lines), 2 SR hunk(s) adjacent to ours; unchanged: Allocate_First_Block_No_Header, Pop_Block, Release_Block | **yes** |
| `src/game/animate.cpp` | render hook | +28/-1 | Draw_Screen_Background_Off@44, Draw@64 (+4/-0), Draw_No_Glassed_Animated_Sprite@219, Draw_Glassed_Animated_Sprite@260, Draw_Glassed_Bitmap_Sprite@298, Draw_Animated_Sprite_Back_Diff@411, +5 more | unchanged: 11 regions | no |
| `src/game/animate.h` | render hook | +1/-0 | file scope@64 | unchanged: file scope | no |
| `src/game/antaroom.cpp` | native hook (D25) + D16 | +36/-1 | file scope@2, Main_Antaran_Room_Screen@30 (+32/-0), Get_Antaran_Room_Message@145 | unchanged: Get_Antaran_Room_Message, Main_Antaran_Room_Screen, file scope | no |
| `src/game/beams.cpp` | D25 native combat (WP3.9 beams) + bug fix (Antaran shield crash) | +59/-5 | file scope@2, Draw_Ship_Explosion@145, Draw_Shield_Hit@500, Fire_Weapon@771, Beam_SFX@1251 (+49/-5), Draw_Ship_Burst@1687, Draw_Generic_Beam@2354, Draw_Beam2@2592 | Beam_SFX@1244: body edited (+3/-3 of 391 lines); unchanged: 7 regions | no |
| `src/game/bill.cpp` | bug fix (spy count wrap; dafugg #51, not sent to Redone) | +3/-1 | Set_Their_Spy_Number@61 (+3/-1) | Set_Their_Spy_Number@70: signature changed, body rewritten (+4/-3 of 4 lines), 2 SR hunk(s) adjacent to ours | **yes** |
| `src/game/bitmap.cpp` | render hook | +44/-3 | Create_Bitmap_Header@88, Screen_Bitmap_Capture@100, Flip_Bitmap@128, Copy_Bitmap_To_Bitmap@158, Outline_Bitmap@175, Tint_Bitmap@202, +10 more | unchanged: 16 regions | no |
| `src/game/bolt.cpp` | D25 native combat (beams) | +2/-0 | file scope@2, Bolt_Segment@604 | unchanged: Bolt_Segment, file scope | no |
| `src/game/buffer.cpp` | render hook | +3/-0 | Farload_Buffer_Library@271 | unchanged: Farload_Buffer_Library | no |
| `src/game/clipped.cpp` | render hook | +14/-4 | Clipped_Draw_Animated_Sprite@106, Clipped_Draw_Glassed_Bitmap_Sprite@369 (+6/-2), Clipped_Draw_Glassed_Animated_Sprite@464 (+6/-2) | unchanged: Clipped_Draw_Animated_Sprite, Clipped_Draw_Glassed_Animated_Sprite, Clipped_Draw_Glassed_Bitmap_Sprite | no |
| `src/game/cmbtai.cpp` | D25 native combat | +4/-3 | file scope@2, Do_Auto_Ship_Turn@169 (+3/-3) | Do_Auto_Ship_Turn@130: body edited (+3/-3 of 182 lines); unchanged: file scope | no |
| `src/game/cmbtdrw1.cpp` | render hook (D22 shields) + D25 native combat | +97/-66 | file scope@2, Draw_Main_Combat_Screen@611, Draw_Ship_Status@1858 (+93/-66), Plasma_Darken@2496 | Draw_Main_Combat_Screen@624: body edited (+4/-4 of 301 lines); Draw_Ship_Status@1776: body edited (+13/-13 of 301 lines); unchanged: Plasma_Darken, file scope | no |
| `src/game/cmbtfir2_boarding.cpp` | D25 native combat (boarding box) | +16/-0 | file scope@2, Resolve_Capture@546 (+15/-0) | Resolve_Capture@431: body edited (+9/-9 of 126 lines); unchanged: file scope | no |
| `src/game/cmbtfire.cpp` | D25 combat events (WP3.9d) | +5/-2 | file scope@2, Destroy_Ship_By@414, Energy_Absorber_Attack@1474 | Destroy_Ship_By@379: body edited (+7/-7 of 77 lines); Energy_Absorber_Attack@1430: body edited (+1/-1 of 75 lines); unchanged: file scope | no |
| `src/game/cmbtmis.cpp` | D25 combat events (WP3.9d) | +11/-3 | file scope@2, Resolve_Missile@240 (+5/-3), Fighter_Combat_SFX@721 (+4/-0), Fire_Missile@1074 | Resolve_Missile@207: body edited (+6/-6 of 309 lines); Fighter_Combat_SFX@717: body edited (+1/-1 of 96 lines); Fire_Missile@997: body edited (+1/-1 of 78 lines); unchanged: file scope | no |
| `src/game/cmbtmov1.cpp` | D25 combat events (WP3.9d) | +16/-3 | file scope@2, Rotate_Ship@36 (+5/-1), Move_Ship@200 (+9/-1), Draw_Teleporting_Ship@500 | unchanged: Draw_Teleporting_Ship, Move_Ship, Rotate_Ship, file scope | no |
| `src/game/cmbtspec.cpp` | D25 combat events + D16 | +76/-28 | file scope@2, Draw_Cloak@88 (+4/-0), Lightning_Field@247 (+4/-0), Draw_Stasis_Beam@493, Gyro_Destablizer@578 (+9/-5), Tractor_Beam@707, Anti_Missile_Rockets@800 (+4/-2), Missile_Launch_FX@940 (+3/-2), Stellar_Converter@1029 (+4/-2), Plasma_Web@1138, Destroy_Ship_FX@1249 (+16/-0), Do_Spherical_SFX@1692 (+23/-14) | Gyro_Destablizer@559: body edited (+1/-1 of 125 lines); Stellar_Converter@999: body edited (+1/-1 of 109 lines); Plasma_Web@1109: body edited (+1/-1 of 116 lines); Destroy_Ship_FX@1226: body edited (+3/-3 of 229 lines); Do_Spherical_SFX@1646: body edited (+7/-7 of 397 lines); unchanged: 7 regions | no |
| `src/game/cmbtspec.h` | D25 combat events | +2/-0 | file scope@75 | unchanged: file scope | no |
| `src/game/colbldg.cpp` | D25 argument form / native build pane (WP3.4b refit restore) | +76/-8 | file scope@8, file scope@14, Build_Queue_Popup@559 (+34/-0), Handle_Queue_Blockers@1569 (+12/-0), Evaluate_Input@1742 (+3/-1), Add_Refited_Ship_To_Queue@2156, Do_Draw_Build_Queue@2174, Do_Exit_Screen_Cleanup@2226, Delete_From_Queue@2400 (+11/-7), Remove_Ships@2499 | file scope@8: SR edits nearby; Build_Queue_Popup@570: body edited (+10/-12 of 107 lines), 3 SR hunk(s) adjacent to ours; Handle_Queue_Blockers@1542: body edited (+2/-2 of 35 lines); Evaluate_Input@1578: body edited (+35/-32 of 370 lines), 2 SR hunk(s) adjacent to ours; Add_Refited_Ship_To_Queue@2103: body edited (+12/-10 of 29 lines), 1 SR hunk(s) adjacent to ours; Do_Exit_Screen_Cleanup@2172: body edited (+2/-2 of 14 lines), 1 SR hunk(s) adjacent to ours; Delete_From_Queue@2347: body rewritten (+27/-28 of 52 lines), 5 SR hunk(s) adjacent to ours; Remove_Ships@2442: body rewritten (+11/-27 of 32 lines), 1 SR hunk(s) adjacent to ours; unchanged: Do_Draw_Build_Queue, file scope | **yes** |
| `src/game/colbldg.h` | D25 argument form (build pane) | +12/-0 | file scope@145 (+9/-0), file scope@298 | file scope@298: SR edits nearby; unchanged: file scope | no |
| `src/game/colcalc.cpp` | bug fix (spy with home full; dafugg #50, adds a save-visible msg subtype) | +13/-3 | Colony_Can_Build_Product@3174 (+5/-2), Apply_Production@3654 (+8/-1) | Colony_Can_Build_Product@3071: signature changed, body edited (+67/-57 of 223 lines), 2 SR hunk(s) adjacent to ours; Apply_Production@3707: signature changed, body edited (+76/-67 of 318 lines), 3 SR hunk(s) adjacent to ours | **yes** |
| `src/game/colgcbt.cpp` | native hook (D25) | +5/-0 | file scope@2, Colony_Combat_Screen@169 (+4/-0) | Colony_Combat_Screen@166: signature changed, body edited (+3/-2 of 108 lines); unchanged: file scope | no |
| `src/game/colland.cpp` | native hook (D25, landing scene) | +155/-1 | file scope@3, Colony_Landing_Screen@155 (+152/-1) | Colony_Landing_Screen@152: body edited (+7/-8 of 82 lines), 2 SR hunk(s) adjacent to ours; unchanged: file scope | no |
| `src/game/colony.cpp` | D25 argument form (sell buildings/satellites) + render hook (preloads) | +51/-25 | file scope@4 (+42/-0), Reset_Mouse_Picture@361, Remap_Draw_Ship_Centered@478, Remap_Draw_Ship_Seg_N_Centered@1220, Check_Bldg_Fields@1889 (+2/-25) | Remap_Draw_Ship_Centered@416: signature changed, body edited (+4/-5 of 29 lines), 1 SR hunk(s) adjacent to ours; Remap_Draw_Ship_Seg_N_Centered@1159: body edited (+2/-2 of 21 lines), 2 SR hunk(s) adjacent to ours; Check_Bldg_Fields@1795: body edited (+5/-5 of 97 lines), 4 SR hunk(s) adjacent to ours; unchanged: Reset_Mouse_Picture, file scope | **yes** |
| `src/game/colony.h` | D25 argument form | +9/-0 | file scope@15 (+8/-0), file scope@451 | file scope@451: SR edits nearby; unchanged: file scope | **yes** |
| `src/game/colony_main.cpp` | native hook + D25 argument form (Buy_Or_Unbuy_Product) | +114/-7 | Show_Colony_Screen@220 (+80/-0), Colony_Screen@388 (+17/-0), Tested_Colony_Buys_Outright@851 (+17/-7) | Colony_Screen@270: body edited (+13/-28 of 138 lines), 1 SR hunk(s) adjacent to ours; Tested_Colony_Buys_Outright@737: signature changed, body edited (+4/-5 of 59 lines), 3 SR hunk(s) adjacent to ours; unchanged: Show_Colony_Screen | **yes** |
| `src/game/combat.cpp` | native hook (colony lost note) | +2/-0 | file scope@2, Strategic_Combat@346 | file scope@2: SR edits nearby; Strategic_Combat@48: signature changed, body edited (+92/-73 of 309 lines), 2 SR hunk(s) adjacent to ours | **yes** |
| `src/game/combat1.cpp` | D25 argument form (Apply_Tactical_Action) | +176/-159 | file scope@5, Do_Combat_Turn@262 (+169/-153), Retreat_Ship@1191 (+6/-6) | file scope@5: SR edits nearby; Do_Combat_Turn@263: signature changed, body edited (+40/-39 of 849 lines), 6 SR hunk(s) adjacent to ours; Retreat_Ship@1169: body edited (+1/-1 of 33 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/combat1.h` | D25 argument form | +9/-0 | file scope@3, file scope@106, file scope@140, file scope@181 (+4/-0) | unchanged: file scope | no |
| `src/game/combat1_boarding.cpp` | D25 argument form (Boarding_Check / Apply_Boarding split for native battles) | +83/-68 | Initiate_Boarding_Action@4 (+83/-68) | Initiate_Boarding_Action@4: body edited (+6/-6 of 153 lines), 3 SR hunk(s) adjacent to ours | **yes** |
| `src/game/combat1_missiles.cpp` | D25 combat events | +7/-3 | file scope@2, Seeking_Missiles@93 (+6/-3) | file scope@2: SR edits nearby; Seeking_Missiles@4: signature changed, body edited (+12/-11 of 163 lines) | no |
| `src/game/combat1_turn_order.cpp` | D25 native combat | +5/-0 | Combat_Side_Wait_Is_Available@191 (+5/-0) | Combat_Side_Wait_Is_Available@199: body edited (+2/-2 of 10 lines) | no |
| `src/game/combat_firing.cpp` | D25 combat events | +18/-6 | file scope@2, Fire_Ship@188 (+15/-5), BHG@540 | unchanged: BHG, Fire_Ship, file scope | no |
| `src/game/combat_lifecycle.cpp` | native hook (colony lost note) | +2/-0 | file scope@2, End_Of_Combat@673 | file scope@2: SR edits nearby; End_Of_Combat@442: body edited (+72/-64 of 231 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/combfind.cpp` | multiplayer (net_status) + native hook + D16 + test tooling | +37/-7 | file scope@2, file scope@6 (+4/-0), Get_Local_Human_Target@914, Do_1_Combat@1431 (+13/-4), Russ_Combat@1675 (+8/-2), Do_Attacker_Beat_Colony_Stuff@2194 (+7/-0), Strategic_Results_Popup@2330, GNN_Reports_Combat@2742 | file scope@2: SR edits nearby; file scope@6: SR edits nearby; Get_Local_Human_Target@935: signature changed, body rewritten (+42/-28 of 53 lines), 2 SR hunk(s) adjacent to ours; Do_1_Combat@1442: signature changed, body edited (+48/-44 of 146 lines), 3 SR hunk(s) adjacent to ours; Russ_Combat@1593: signature changed, body edited (+36/-15 of 115 lines), 2 SR hunk(s) adjacent to ours; Do_Attacker_Beat_Colony_Stuff@2018: signature changed, body edited (+136/-91 of 337 lines), 1 SR hunk(s) adjacent to ours; Strategic_Results_Popup@2401: body edited (+0/-1 of 16 lines); GNN_Reports_Combat@2803: signature changed, body rewritten (+4/-13 of 20 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/combfind_results.cpp` | multiplayer (net_status) | +2/-0 | file scope@2, Bomb_Results_Popups@6 | Bomb_Results_Popups@4: body edited (+2/-2 of 40 lines), 1 SR hunk(s) adjacent to ours; unchanged: file scope | no |
| `src/game/combinit.cpp` | native hook + render preload + bug fix (KENTEXT reads, orion2re#45) | +24/-1 | file scope@2, file scope@4, file scope@7, Tactical_Combat@377 (+18/-0), Plasma_Web_Damage@2124 | file scope@2: SR edits nearby; file scope@4: SR edits nearby; file scope@7: SR edits nearby; Tactical_Combat@357: signature changed, body edited (+94/-68 of 687 lines), 5 SR hunk(s) adjacent to ours; Plasma_Web_Damage@2067: signature changed, body edited (+2/-2 of 84 lines) | **yes** |
| `src/game/compat.cpp` | bug fix (UTF-8 paths on Windows) | +6/-5 | file scope@6, fopen_case@338 (+5/-5) | unchanged: file scope, fopen_case | no |
| `src/game/consts.h` | multiplayer (network build string, D31) | +3/-0 | file scope@4, file scope@66 | unchanged: file scope | no |
| `src/game/council.cpp` | native hook (council scene) + D16 | +113/-6 | file scope@2, Check_For_Council_Meeting@37 (+80/-0), Control_Main_Council_Screen@157 (+4/-0), Main_Council_Screen@190 (+19/-5), Council_Accept_Ruling@734, Get_Player_Voted_Winner_Message@874, Drive_Council_Player_Voted_Winner@888 (+5/-0) | Check_For_Council_Meeting@35: body edited (+10/-9 of 38 lines), 2 SR hunk(s) adjacent to ours; Control_Main_Council_Screen@75: unchanged, 1 SR hunk(s) adjacent to ours; Main_Council_Screen@104: body edited (+2/-2 of 44 lines), 2 SR hunk(s) adjacent to ours; Council_Accept_Ruling@599: body edited (+18/-16 of 78 lines), 3 SR hunk(s) adjacent to ours; Drive_Council_Player_Voted_Winner@792: signature changed, body edited (+2/-2 of 25 lines), 2 SR hunk(s) adjacent to ours; unchanged: Get_Player_Voted_Winner_Message, file scope | no |
| `src/game/deps.h` | render hook | +1/-0 | file scope@58 | unchanged: file scope | no |
| `src/game/dip_scrn.cpp` | multiplayer (native audiences WP6.7/6.13; surrender recording, orion2re#57) | +101/-0 | file scope@2, file scope@5 (+4/-0), Diplomacy_Chat@367, Diplomacy_Main_Net_Chat@388 (+16/-0), Diplomacy_Listen_Mode@584 (+30/-0), Diplomacy_System_Display@795 (+40/-0), Diplomacy_Synch_Mode@2261 (+4/-0), Diplomacy_Receive_Message@2602 (+4/-0) | file scope@2: SR edits nearby; file scope@5: SR edits nearby; Diplomacy_Chat@325: signature changed, body edited (+2/-2 of 57 lines), 1 SR hunk(s) adjacent to ours; Diplomacy_Main_Net_Chat@388: signature changed, body edited (+2/-2 of 23 lines), 3 SR hunk(s) adjacent to ours; Diplomacy_Listen_Mode@568: signature changed, body edited (+6/-6 of 56 lines), 2 SR hunk(s) adjacent to ours; Diplomacy_System_Display@709: signature changed, body edited (+18/-15 of 105 lines); Diplomacy_Synch_Mode@2192: signature changed, body edited (+1/-1 of 14 lines), 1 SR hunk(s) adjacent to ours; Diplomacy_Receive_Message@2485: signature changed, body edited (+4/-4 of 52 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/dip_scrn.h` | multiplayer + native hook | +15/-0 | file scope@104 (+15/-0) | file scope@104: SR edits nearby | **yes** |
| `src/game/dip_scrn_main.cpp` | native hook (diplomacy scene) + multiplayer + D16 + render preload | +295/-11 | file scope@2, file scope@4, Diplomacy_Mouse_Init@421 (+8/-1), Get_Diplomacy_Statement@566, Diplomacy_Display_Response@1016 (+213/-0), Diplomacy_Screen@1395 (+22/-5), Npc_Diplomacy_Screen@1511 (+12/-4), Draw_Diplomacy_Synch_Mode@1701 (+4/-0), Diplomacy_Generic_Exchange_Tech_List@1892 (+19/-0), Diplomacy_Fade_In@2149 (+13/-0) | file scope@2: SR edits nearby; file scope@4: SR edits nearby; Diplomacy_Mouse_Init@427: signature changed, body edited (+3/-3 of 89 lines), 3 SR hunk(s) adjacent to ours; Get_Diplomacy_Statement@531: signature changed, body edited (+34/-30 of 176 lines); Diplomacy_Display_Response@1012: unchanged, 1 SR hunk(s) adjacent to ours; Diplomacy_Screen@1176: signature changed, body edited (+17/-14 of 85 lines), 3 SR hunk(s) adjacent to ours; Npc_Diplomacy_Screen@1265: signature changed, body edited (+48/-47 of 195 lines), 1 SR hunk(s) adjacent to ours; Draw_Diplomacy_Synch_Mode@1462: body edited (+7/-7 of 88 lines); Diplomacy_Generic_Exchange_Tech_List@1633: signature changed, body edited (+2/-2 of 101 lines); Diplomacy_Fade_In@1888: body edited (+1/-1 of 32 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/dos.cpp` | bug fix (UTF-8 paths) | +2/-1 | file scope@4, Delete_File@113 | unchanged: Delete_File, file scope | no |
| `src/game/draw.cpp` | render hook | +3/-0 | Draw_Bitmap_Sprite@36, Color_Stream_Copy@50, Draw_Animated_Sprite@89 | unchanged: Color_Stream_Copy, Draw_Animated_Sprite, Draw_Bitmap_Sprite | no |
| `src/game/ericnet.cpp` | D25 native combat (sound capture) | +4/-0 | file scope@2, Mox_Play_Sound@241 | Mox_Play_Sound@235: unchanged, 1 SR hunk(s) adjacent to ours; unchanged: file scope | no |
| `src/game/events.cpp` | native hook (GNN scene) | +72/-1 | file scope@4, Load_Event_Picture@2053 (+44/-0), Check_For_Event@2121 (+5/-1), Setup_Next_Event@2402, Drive_Event_Screen@2670 (+4/-0), Start_Main_Event@2712 (+15/-0) | file scope@4: SR edits nearby; Check_For_Event@2066: body edited (+1/-1 of 31 lines); Setup_Next_Event@2109: body edited (+67/-69 of 279 lines), 2 SR hunk(s) adjacent to ours; unchanged: Drive_Event_Screen, Load_Event_Picture, Start_Main_Event | **yes** |
| `src/game/events.h` | native hook | +2/-0 | file scope@161 | unchanged: file scope | no |
| `src/game/exitm.cpp` | launcher/setup (WP5.10 exit reason) | +3/-0 | file scope@3, Present_Exit_Message@29 | unchanged: Present_Exit_Message, file scope | no |
| `src/game/farload.cpp` | render hook | +1/-0 | Farload_Library@60 | unchanged: Farload_Library | no |
| `src/game/fields.cpp` | D25 bridge + test tooling (render suite) | +10/-1 | file scope@3 (+4/-0), Get_Input@214, Timed_Wait_For_Input@814, Get_List_Field@1561, F11_Key@1698 | unchanged: 5 regions | no |
| `src/game/file_ani.cpp` | render hook | +22/-0 | file scope@11 (+5/-0), Open_File_Animation@47, Draw_File_Animation@76, Draw_File_Animation_Stencil@166, Open_Multi_File_Animation@274, Draw_Multi_File_Animation_Stencil@301, +2 more | unchanged: 8 regions | no |
| `src/game/filedef.cpp` | other (rules replay trace WP0.5) | +2/-1 | file scope@3, file scope@4, Load_Game@249 | file scope@3: SR edits nearby; file scope@4: SR edits nearby; Load_Game@137: body edited (+25/-19 of 142 lines) | **yes** |
| `src/game/fleetpop.cpp` | D25 argument form (fleet box) | +20/-20 | Check_For_Colonization_Button@1375, Check_For_Transport_Troops_Button@1385, Check_For_Build_Outpost_Button@1395, Check_For_Engage_Enemy_Forces_Button@1405, Check_For_Attack_Antares_Button@1414, Set_Build_Outpost_Button_Flag@1456 (+3/-3), Set_Transport_Troops_Flag@1515 (+3/-3), Set_Attack_Antares_Button_Flag@1578 (+3/-3), Set_Colonize_Button_Flag@1623 (+3/-3), Set_Engage_Enemy_Forces_Flag@1719 (+3/-3) | Set_Build_Outpost_Button_Flag@1427: body edited (+7/-8 of 58 lines), 1 SR hunk(s) adjacent to ours; Set_Transport_Troops_Flag@1485: body edited (+13/-19 of 62 lines), 1 SR hunk(s) adjacent to ours; Set_Attack_Antares_Button_Flag@1542: body edited (+13/-12 of 44 lines), 1 SR hunk(s) adjacent to ours; Set_Colonize_Button_Flag@1588: body edited (+10/-12 of 63 lines), 1 SR hunk(s) adjacent to ours; Set_Engage_Enemy_Forces_Flag@1682: body edited (+11/-12 of 51 lines), 1 SR hunk(s) adjacent to ours; unchanged: 5 regions | no |
| `src/game/fleetpop.h` | D25 argument form | +5/-5 | file scope@9, file scope@11, file scope@13, file scope@15, file scope@19 | file scope@15: SR edits nearby; file scope@19: SR edits nearby; unchanged: file scope | no |
| `src/game/flt1.cpp` | D25 argument form (scrap value) | +6/-9 | Get_Scrap_Ship_Value@908 (+5/-8), Scrap_Ships@1374 | Get_Scrap_Ship_Value: deleted from flt1.cpp (no replacement; value via `maintain::Ship_Scrap_Value`); Scrap_Ships: deleted from flt1.cpp (SR's `Scrap_Ships(id_player, span<id_ship>, bool)` is at fleet_summary.cpp:206) | **yes** |
| `src/game/flt1.h` | D25 argument form | +3/-1 | file scope@110 (+3/-1) | file scope@110: SR edits nearby | **yes** |
| `src/game/fontdraw.cpp` | render hook | +1/-0 | Print_Character_No_Alias_ASM@18 | unchanged: Print_Character_No_Alias_ASM | no |
| `src/game/fonts.cpp` | render hook | +19/-1 | Print_Character_ASM@62 (+3/-1), Load_Palette@83, Print_Character@380, Print_Character_No_Alias@444, Print_Display_To_Bitmap@555, Print_Character_To_Bitmap@608, +4 more | unchanged: 10 regions | no |
| `src/game/gendraw.cpp` | D25 bridge (native message boxes) | +4/-0 | file scope@3, Message_Box_Exploding@93, Confirmation_Box@157 | unchanged: Confirmation_Box, Message_Box_Exploding, file scope | no |
| `src/game/graphics.cpp` | render hook | +16/-0 | Fill@11, Dot@166, Tint_Fill@189 (+6/-0), Interlaced_Fill@276, Tri_Interlaced_Fill@380, Gray_Scale_Fill@463, +1 more | unchanged: 7 regions | no |
| `src/game/hotpop.cpp` | multiplayer (native hotseat setup) | +25/-3 | file scope@2, Hotseat_Screen@105 (+24/-3) | file scope@2: SR edits nearby; Hotseat_Screen@75: body edited (+5/-4 of 120 lines) | **yes** |
| `src/game/info.cpp` | render hook | +2/-0 | Colorize_Bitmap@460 | unchanged: Colorize_Bitmap | no |
| `src/game/jim.cpp` | native hook (GNN music) | +6/-1 | Play_Background_Music@178 (+6/-1) | unchanged: Play_Background_Music | no |
| `src/game/line.cpp` | render hook (D21) | +21/-0 | Multi_Colored_Line@6 (+5/-0), Line@303 (+5/-0), Draw_Vertical_Run@503, Draw_Horizontal_Run@518, Draw_Horizontal_Run_Multi@559, Draw_Vertical_Run_Multi@573, +3 more | unchanged: 9 regions | no |
| `src/game/loadsave.cpp` | saves (native save/load) | +5/-0 | file scope@20, _Game_Popup@1490 (+4/-0) | unchanged: _Game_Popup, file scope | no |
| `src/game/loadsave.h` | saves | +3/-0 | file scope@32 | unchanged: file scope | no |
| `src/game/mainmenu.cpp` | native hook (D30 title) + identity | +6/-1 | file scope@5, Draw_Main_Menu_Screen@395, Main_Menu_Screen@776 | Main_Menu_Screen@624: body edited (+22/-5 of 166 lines); unchanged: Draw_Main_Menu_Screen, file scope | no |
| `src/game/mainpups.cpp` | native hook (popups) + multiplayer (net_status) | +690/-1 | file scope@2 (+4/-0), file scope@52 (+11/-0), Load_System_Discovery_Popup@114 (+96/-0), Dragon_New_Star_Popup@603 (+41/-0), Player_Attacked_Popup@694 (+21/-0), Defense_Colony_Selection_Popup@798 (+69/-0), Slider_Popup@988 (+12/-0), New_Colony_Selection_Popup@1045 (+83/-0), Random_New_Officer_Popup@1215 (+36/-0), New_System_Discovery_Popup@1387 (+15/-0), Officer_Gains_Level_Popup@1490 (+14/-0), Colony_Combat_Popup@1640 (+251/-0), Apply_Next_Bomb_Hit@2122 (+6/-1), New_Colony_Confirmation_Box@3198 (+31/-0) | file scope@2: SR edits nearby; Dragon_New_Star_Popup@496: signature changed, body edited (+9/-5 of 50 lines), 2 SR hunk(s) adjacent to ours; Player_Attacked_Popup@551: signature changed, body edited (+11/-11 of 60 lines), 2 SR hunk(s) adjacent to ours; Defense_Colony_Selection_Popup@612: signature changed, body edited (+5/-5 of 54 lines), 1 SR hunk(s) adjacent to ours; New_Colony_Selection_Popup@776: signature changed, body edited (+4/-4 of 58 lines); Random_New_Officer_Popup@849: signature changed, body edited (+20/-20 of 156 lines), 1 SR hunk(s) adjacent to ours; New_System_Discovery_Popup@1006: body edited (+6/-7 of 87 lines), 1 SR hunk(s) adjacent to ours; Officer_Gains_Level_Popup@1093: body edited (+1/-1 of 40 lines), 1 SR hunk(s) adjacent to ours; Colony_Combat_Popup@1246: body edited (+4/-4 of 153 lines); Apply_Next_Bomb_Hit@1470: body edited (+1/-1 of 83 lines), 1 SR hunk(s) adjacent to ours; New_Colony_Confirmation_Box@2543: signature changed, body edited (+5/-5 of 56 lines), 2 SR hunk(s) adjacent to ours; unchanged: Load_System_Discovery_Popup, Slider_Popup, file scope | **yes** |
| `src/game/mainpups.h` | native hook + config (bombardment pace) | +11/-0 | file scope@33 (+4/-0), file scope@101, file scope@221 (+4/-0) | file scope@101: SR edits nearby; file scope@221: SR edits nearby; unchanged: file scope | **yes** |
| `src/game/mainscr.cpp` | native hook + multiplayer (audience request) | +24/-2 | file scope@3, Do_Reply_To_Diplomacy_Request@2254 (+14/-0), Do_Next_Turn@2653 (+4/-0), Toggle_Game_Option@3206 (+4/-2) | file scope@3: SR edits nearby; Do_Reply_To_Diplomacy_Request@2270: signature changed, body edited (+2/-2 of 67 lines), 1 SR hunk(s) adjacent to ours; Do_Next_Turn@2644: body edited (+3/-4 of 61 lines), 2 SR hunk(s) adjacent to ours; unchanged: Toggle_Game_Option | **yes** |
| `src/game/mainscr.h` | native hook | +2/-1 | file scope@298 | unchanged: file scope | no |
| `src/game/mainscr2.cpp` | native hook + D25 (Consume_Ship) | +17/-3 | file scope@3 (+4/-0), Reports_Screen@145 (+7/-0), Building_Outposts_In_Main_Screen@362, Planet_Colonization_In_Main_Screen@445, Do_Begin_Of_Turn@564 (+4/-1) | Reports_Screen@106: body edited (+2/-2 of 73 lines); Building_Outposts_In_Main_Screen@342: body edited (+39/-33 of 77 lines), 1 SR hunk(s) adjacent to ours; Planet_Colonization_In_Main_Screen@397: body edited (+13/-38 of 85 lines), 1 SR hunk(s) adjacent to ours; Do_Begin_Of_Turn@515: body edited (+5/-6 of 68 lines), 3 SR hunk(s) adjacent to ours; unchanged: file scope | **yes** |
| `src/game/mainscr_main.cpp` | native hook (G5 bridge) | +5/-1 | file scope@3, Main_Screen@133 (+3/-1) | file scope@3: SR edits nearby; Main_Screen@10: body edited (+45/-59 of 646 lines) | no |
| `src/game/mainscr_network.cpp` | multiplayer (chat, cross-play) | +18/-0 | file scope@2, Main_Receive_Message@500 (+15/-0) | file scope@2: SR edits nearby; Main_Receive_Message@75: signature changed, body edited (+182/-125 of 597 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/misc.cpp` | render hook | +6/-0 | Replace_Bitmap_Colors@166, Swap_Bitmap_Colors@445, Tint_Bitmap_Colors@476 | unchanged: Replace_Bitmap_Colors, Swap_Bitmap_Colors, Tint_Bitmap_Colors | no |
| `src/game/mox2.cpp` | multiplayer + native + launcher (paths) | +42/-14 | file scope@2 (+6/-0), Set_Game_Random_Seed@34 (+6/-0), Run_Screens@63 (+18/-0), Screen_Control@278 (+7/-0), main2@403, Append_Missing_Data_File_Hint_@585 (+0/-10), Set_Mox_Alt_Path@607 (+4/-3) | main2@324: body edited (+1/-1 of 182 lines); unchanged: 6 regions | no |
| `src/game/msg.cpp` | bug fix (spy no-room msg, dafugg #50) | +4/-0 | sprintf_msg@311 (+4/-0) | sprintf_msg@164: body edited (+82/-68 of 346 lines) | no |
| `src/game/multplay.cpp` | multiplayer (native net setup WP6.8) | +145/-5 | file scope@2, Chat_Box_Input_Loop@96, Draw_Generic_Net_Info_Screen@882 (+20/-0), Choose_Multi_Network_Game_Screen@957 (+43/-2), Draw_SendGet_Net_Info_Screen@1058 (+6/-0), Choose_Network_Plyrs_Screen@1308 (+48/-3), Draw_Wait_For_New_Joiners_Screen@1809 (+10/-0), Draw_Wait_For_Race_Info_Screen@1879 (+14/-0) | Choose_Network_Plyrs_Screen@1196: body edited (+1/-1 of 91 lines); Draw_Wait_For_Race_Info_Screen@1749: body edited (+1/-1 of 46 lines); unchanged: 6 regions | no |
| `src/game/namestar.cpp` | native hook | +12/-0 | file scope@3, Do_Change_Star_Name@268 (+6/-0), Input_Box_Popup@308 (+4/-0) | Do_Change_Star_Name@232: body edited (+7/-7 of 39 lines), 2 SR hunk(s) adjacent to ours; unchanged: Input_Box_Popup, file scope | no |
| `src/game/netcode.cpp` | other (identity rename WP0.3) | +2/-2 | Init_Router_Config@364 (+2/-2) | Init_Router_Config@357: body edited (+2/-1 of 25 lines) | no |
| `src/game/netmox.cpp` | multiplayer + bug fix (surrender, play-test item 40) | +6/-1 | file scope@2, Mox_Net_Update@1100, Host_Send_Player_Disconnected_Info@1418 (+3/-1) | file scope@2: SR edits nearby; Mox_Net_Update@1154: body edited (+55/-44 of 180 lines), 1 SR hunk(s) adjacent to ours; Host_Send_Player_Disconnected_Info@1490: signature changed, body edited (+12/-9 of 24 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/netstart.cpp` | multiplayer (native net setup) | +41/-1 | file scope@2, Join_Net_Screen@198, Start_Net_Screen@293 (+24/-0), Load_Net_Screen@606 (+12/-1) | file scope@2: SR edits nearby; Start_Net_Screen@291: body edited (+29/-28 of 253 lines); Load_Net_Screen@580: body edited (+29/-28 of 218 lines), 1 SR hunk(s) adjacent to ours; unchanged: Join_Net_Screen | **yes** |
| `src/game/netturn.cpp` | multiplayer + bug fix (surrender, play-test item 40) | +21/-0 | file scope@2, Net_Next_Turn@79 (+19/-0), Host_Next_Turn@283 | Net_Next_Turn@79: body edited (+16/-16 of 86 lines), 1 SR hunk(s) adjacent to ours; Host_Next_Turn@174: body edited (+50/-44 of 143 lines); unchanged: file scope | **yes** |
| `src/game/nextturn.cpp` | other (rules trace) | +1/-0 | file scope@3 | file scope@3: SR edits nearby | **yes** |
| `src/game/nextturn_runtime.cpp` | other (rules trace) | +6/-1 | file scope@3, Next_Turn@47 (+4/-1) | file scope@3: SR edits nearby; Next_Turn@40: body edited (+12/-14 of 55 lines) | **yes** |
| `src/game/ocpolpup.cpp` | native hook | +12/-1 | file scope@3, Occupation_Policy_Popup@31 (+10/-1) | Occupation_Policy_Popup@8: signature changed, body edited (+14/-16 of 38 lines), 1 SR hunk(s) adjacent to ours; unchanged: file scope | **yes** |
| `src/game/officer.cpp` | bug fix (leaders panel crashes; typed format) + native to-do | +45/-15 | file scope@2, file scope@5, Print_Scanned_Ship_Name@599 (+3/-1), Draw_Officer_Screen@702 (+3/-1), Dismiss_Officer@1403 (+11/-3), Assign_Captain@1536 (+10/-10), Officer_Screen_User_Box@1621, Officer_Made_Level_Report@2300 (+12/-0) | file scope@2: SR edits nearby; file scope@5: SR edits nearby; Print_Scanned_Ship_Name@588: body edited (+7/-7 of 33 lines); Draw_Officer_Screen@622: body edited (+8/-8 of 127 lines), 2 SR hunk(s) adjacent to ours; Dismiss_Officer@1393: body edited (+13/-9 of 24 lines), 2 SR hunk(s) adjacent to ours; Assign_Captain@1518: signature changed, body edited (+46/-20 of 85 lines); Officer_Made_Level_Report@2308: signature changed, body edited (+8/-14 of 43 lines), 3 SR hunk(s) adjacent to ours; unchanged: Officer_Screen_User_Box | **yes** |
| `src/game/orion2_consts.h` | bug fix (spy no-room msg subtype) | +2/-1 | file scope@409 | unchanged: file scope | no |
| `src/game/platform.cpp` | render hook + native/Godot host + live control | +660/-7 | file scope@2 (+11/-0), file scope@131 (+3/-1), file scope@135, Present_Texture_To_Output@526 (+5/-1), Present_Indexed_Buffer@994 (+138/-2), Blit_Cursor_On_Present_Surface@1181 (+109/-0), +7 more | unchanged: 10 regions | no |
| `src/game/platform.h` | native hook (D27) | +7/-0 | file scope@65, file scope@107 (+6/-0) | unchanged: file scope | no |
| `src/game/racescrn.cpp` | multiplayer (net_status) | +2/-0 | file scope@2, Race_Screen@928 | Race_Screen@684: body edited (+17/-17 of 425 lines), 2 SR hunk(s) adjacent to ours; unchanged: file scope | **yes** |
| `src/game/racesel.cpp` | native hook (race pick) + D16 | +97/-1 | file scope@2 (+4/-0), Race_Selection_Screen@171 (+92/-0), Naming_Popup@844 | unchanged: Naming_Popup, Race_Selection_Screen, file scope | no |
| `src/game/random.cpp` | other (RNG trace WP0.5) | +3/-0 | file scope@3, Random@47 | file scope@3: SR edits nearby; Random@18: body edited (+1/-1 of 3 lines), 1 SR hunk(s) adjacent to ours | **yes** |
| `src/game/replace.cpp` | render hook | +23/-0 | file scope@4 (+11/-0), Replace_Color_All@19, Replace_Color@106, Replace_Color_Range@217, Shift_Palette_Range@305, Interlaced_Gray_Scale_Off_Page@318 | unchanged: 6 regions | no |
| `src/game/report.cpp` | native to-do (WP3.4d) + D16 + bug fix (spy loss reading) | +107/-4 | file scope@2 (+5/-0), Is_Serious_Msg@80 (+4/-0), Has_Msg@159 (+10/-0), Colonization@208 (+37/-2), Has_Officer_For_Hire@572 (+7/-0), Explored_New_Star@699 (+19/-0), Has_Diplomacy_Messages@757, Antarans@815, Need_To_Set_Occupation_Policy@845 (+13/-0), Has_Report@954 (+7/-1), Empty_Colony_Queue@973 | file scope@2: SR edits nearby; Is_Serious_Msg@68: body edited (+1/-1 of 17 lines), 1 SR hunk(s) adjacent to ours; Has_Msg@106: signature changed, body edited (+9/-9 of 84 lines), 1 SR hunk(s) adjacent to ours; Colonization@191: signature changed, body edited (+79/-66 of 153 lines), 9 SR hunk(s) adjacent to ours; Has_Officer_For_Hire@535: signature changed, body edited (+12/-11 of 29 lines), 3 SR hunk(s) adjacent to ours; Explored_New_Star@651: signature changed, body edited (+11/-10 of 31 lines), 2 SR hunk(s) adjacent to ours; Has_Diplomacy_Messages@684: signature changed, body edited (+13/-10 of 41 lines), 1 SR hunk(s) adjacent to ours; Antarans@736: signature changed, body edited (+13/-10 of 48 lines), 2 SR hunk(s) adjacent to ours; Need_To_Set_Occupation_Policy@788: signature changed, body edited (+10/-11 of 28 lines), 2 SR hunk(s) adjacent to ours; Has_Report@855: signature changed, body edited (+12/-12 of 41 lines), 2 SR hunk(s) adjacent to ours; Empty_Colony_Queue@897: signature changed, body edited (+7/-7 of 30 lines), 3 SR hunk(s) adjacent to ours | **yes** |
| `src/game/report.h` | native to-do | +2/-0 | file scope@72 | file scope@72: SR edits nearby | **yes** |
| `src/game/runtime_snoops_debug.cpp` | bug fix (spy msg subtype) | +1/-0 | file scope@46 | unchanged: file scope | no |
| `src/game/savegame.cpp` | saves (classic-save notice; D18 lives in src/antares?) | +10/-0 | file scope@31, Consume_Loaded_Config_Message@1720 (+4/-0), Read_Game@1854 | Read_Game@1168: body edited (+96/-10 of 224 lines); unchanged: Consume_Loaded_Config_Message, file scope | no |
| `src/game/science.cpp` | native hook (research room) | +164/-0 | file scope@3 (+4/-0), Science_Room@116 (+155/-0), Show_Off_Researched_Tech@576 (+5/-0) | Show_Off_Researched_Tech@399: signature changed, body edited (+6/-6 of 40 lines), 1 SR hunk(s) adjacent to ours; unchanged: Science_Room, file scope | no |
| `src/game/science.h` | native hook | +6/-0 | file scope@52 (+6/-0) | unchanged: file scope | no |
| `src/game/score.cpp` | native hook (D30 HoF) + D16 | +12/-6 | file scope@3, Create_Default_HOF_File@199 (+6/-6), Hall_Of_Fame_Screen@284 | unchanged: Create_Default_HOF_File, Hall_Of_Fame_Screen, file scope | no |
| `src/game/shear.cpp` | D16 | +2/-0 | file scope@3 | unchanged: file scope | no |
| `src/game/ships.cpp` | D25 argument form (attack Antares) | +9/-3 | Deploy_Ships_To_Attack_Antares@744 (+1/-3), file scope@762 (+8/-0) | Deploy_Ships_To_Attack_Antares@733: signature changed, body rewritten (+9/-18 of 20 lines), 2 SR hunk(s) adjacent to ours; file scope@762: SR edits nearby | **yes** |
| `src/game/ships.h` | D25 argument form | +1/-0 | file scope@154 | file scope@154: SR edits nearby | **yes** |
| `src/game/smack.cpp` | native hook (films) | +12/-1 | file scope@3, Play_Cinematic@103 (+10/-1) | unchanged: Play_Cinematic, file scope | no |
| `src/game/smckplay.cpp` | render hook (video twin) | +5/-0 | Blit_Smacker_Frame@129, Open_Smacker_Animation@201, Do_Draw_Smacker_Animation@226, Close_Smacker_Animation@296 | unchanged: Blit_Smacker_Frame, Close_Smacker_Animation, Do_Draw_Smacker_Animation, Open_Smacker_Animation | no |
| `src/game/sound.cpp` | config-packages (OGG/chunked WAV; proposed upstream, notes 02) + native sound timing | +109/-84 | file scope@3 (+5/-0), file scope@32, file scope@62, Destroy_SDL_Stream@118 (+17/-0), Queue_Channel_Data@175 (+15/-0), Rewind_Stream_Source@242, Open_Playback_Stream@416, Close_Playback_Stream@420 (+15/-0), Destroy_Sound@626 (+2/-4), Sound_Timer_Callback@697 (+4/-0), Load_Stream_Wave_Header@895 (+42/-70), Play_Stream@1013, Read_Stream_Data@1020, Play_Sound_File@1214, Stop_Stream_Loop@1515 (+2/-4) | Rewind_Stream_Source@181: unchanged, 1 SR hunk(s) adjacent to ours; Play_Sound_File@1130: signature changed, body edited (+38/-18 of 39 lines), 1 SR hunk(s) adjacent to ours; unchanged: 11 regions | **yes** |
| `src/game/sound.h` | native hook | +6/-0 | file scope@7 (+6/-0) | unchanged: file scope | no |
| `src/game/sys.cpp` | render hook | +6/-0 | Remap_Draw_With_Mask@386 (+4/-0), Remap_Draw_Animated_Sprite_Mask@1930, Remap_Clipped_Draw_Animated_Sprite_Mask@2062 | unchanged: Remap_Clipped_Draw_Animated_Sprite_Mask, Remap_Draw_Animated_Sprite_Mask, Remap_Draw_With_Mask | no |
| `src/game/tech.cpp` | native hook (research) | +8/-0 | Tech_Select@127 (+8/-0) | Tech_Select@124: body edited (+3/-3 of 13 lines), 1 SR hunk(s) adjacent to ours | no |
| `src/game/textbox.cpp` | D25 bridge | +3/-0 | file scope@3, Do_Text_Box@177 | unchanged: Do_Text_Box, file scope | no |
| `src/game/timer.cpp` | other (logging) | +4/-0 | Handle_Animation_Speed_Key@35 (+4/-0) | unchanged: Handle_Animation_Speed_Key | no |
| `src/game/turn_oracle.cpp` | bug fix (UTF-8 paths) | +7/-6 | file scope@2, Prepare@123 (+4/-4), Run@173 (+2/-2) | unchanged: Prepare, Run, file scope | no |
| `src/game/turn_oracle_history.cpp` | bug fix (UTF-8 paths) | +5/-4 | file scope@6, Read_File@13 (+2/-2), Write_File@30, Compare_Files@51 | file scope@6: SR edits nearby; Read_File@926: body edited (+904/-0 of 15 lines); Compare_Files@953: body edited (+211/-0 of 18 lines); unchanged: Write_File | **yes** |
| `src/game/turnsum.cpp` | native hook (turn summary) + bug fix (spy loss) | +36/-0 | file scope@2, Turn_Summary_Popup@125 (+34/-0) | Turn_Summary_Popup@108: body edited (+1/-1 of 126 lines); unchanged: file scope | no |
| `src/game/user_paths.cpp` | launcher (user folder, D28) | +15/-82 | file scope@5, file scope@14 (+0/-4), Is_Absolute_@46 (+0/-4), Absolute_Environment_Value_@53 (+0/-26), Xdg_Mode_Selected_@71 (+0/-17), Init@118 (+13/-31) | unchanged: 5 regions | no |
| `src/game/vfs.cpp` | config-packages (load-order art, quiet probes orion2re#54) | +55/-0 | file scope@7, With_Source_@14, Init@66 (+41/-0), Shutdown@132, Begin_Mount_Transaction_Commit@441, Rollback_Mount_Transaction_Commit@450, +4 more | unchanged: 10 regions | no |
| `src/game/vfs.h` | config-packages | +22/-0 | file scope@50, file scope@72 (+19/-0) | unchanged: file scope | no |
| `src/game/vfs_detail.h` | config-packages | +3/-0 | file scope@109 | unchanged: file scope | no |
| `src/game/vfs_lbx.cpp` | config-packages (orion2re#54) | +13/-0 | file scope@3, file scope@9, fopen_lbx@300 (+8/-0) | unchanged: file scope, fopen_lbx | no |
| `src/game/video.cpp` | render hook + Godot host | +16/-0 | file scope@5, Allocate_Page_Buffers@70, Free_Page_Buffers@95, Publish_Off_Page@158 (+4/-0), Stencil_Out_Background@484, Copy_Back_To_Off@559, +1 more | unchanged: 7 regions | no |

By category (a file can count twice): native hook about 30, render hook 22, D25 argument form 12, D25 combat events/native combat 12, multiplayer 13, bug fix 10, D16 9 (antaroom, cmbtspec, combfind, council, dip_scrn_main, racesel, report, score, shear), config-packages 5, saves 3, launcher 2, other/test tooling 6.

Bug fixes and where they stand upstream (from commit messages and `notes/upstream-issues/`):
- **Spies.** The spy wrap (`bill.cpp`) and the spy built with home full (`colcalc.cpp`, `msg.cpp`, `orion2_consts.h`, `runtime_snoops_debug.cpp`) came from dafugg's antares PRs #51 and #50. Neither has been reported to Redone. SR's `Set_Their_Spy_Number` still wraps (`count & SPY_COUNT_MASK`).
- **Surrender.** The `dip_scrn*` surrender recording (c2a0e309) was posted as orion2re#57. The surrender packet flush and notice in `netturn.cpp`/`netmox.cpp` (play-test item 40) are related, but I found no issue for them. SR has neither.
- **Reported fixes elsewhere.**
  - KENTEXT reads, `combinit.cpp` "texts read once per combat": orion2re#45 (from the commit subject).
  - VFS quiet probes, `vfs*.cpp`: orion2re#54.
  - OGG/WAV, `sound.cpp` and `stream_source.*`: a proposal in `notes/upstream-issues/02-ogg-music.md`.
- **Antares only:** UTF-8 paths (`compat.cpp`, `dos.cpp`, `turn_oracle*.cpp`), the leaders-panel crashes and typed format (`officer.cpp`), and the Antaran shield crash (`beams.cpp`).
- **Unverified attribution:** the chained-explosions fix, orion2re#47 (e62be38d), is not in the BASE..OURS diff of `cmbtspec.cpp`. Our `Destroy_Ship_FX` edit is 0e969412 (officer's cry, blasts sound once).

Outside the requested scope, worth knowing: `src/config` (8 files, +239/-35 ours) and `src/lua` merge without conflicts, though SR touches 17 files there. D18 lives in `src/antares/package_catalog.cpp:193` and `packages.cpp`.

## 2. The 51 conflict files

Regions counted from `git -c merge.conflictStyle=diff3 merge-tree --write-tree origin/main 068ead04` (tree a13e2b8e; 105 regions). Merged text with markers: regenerate with the command above (not kept); all regions with base/ours/SR side by side: `notes/antares/rm5/data/edits/regions.txt`.

| File | Regions | Nature of the conflict | Difficulty | Why |
|---|---|---|---|---|
| `README.md` | 1 | Our feature prose vs SR's new "Verify a download" section, same anchor | trivial | keep both |
| `cmake/tests/unit.cmake` | 1 | Our `UPDATES_TEST_DATA_DIR` line for test_config_loader at the file end (OURS:1825) vs an SR edit there | trivial | keep ours after SR's block |
| `src/game/allocate.cpp` | 1 | Our `render::Forget_Images` hook in `Allocate_First_Block` (OURS:188) vs SR making it delegate to `Allocate_First_Block_Aligned` (SR:183-190) | trivial | move the hook into `Allocate_First_Block_Aligned` after `current = 0` |
| `src/game/bill.cpp` | 1 | Our 0..63 clamp in `Set_Their_Spy_Number` (OURS:61) vs SR's id-typed wrapper plus `s_game_state&` overload that masks (`count & SPY_COUNT_MASK`, SR:70-78), i.e. still wraps | trivial | take SR, put our clamp in the state overload |
| `src/game/colbldg.cpp` | 6 | Our refit-original restore (WP3.4b: `Has_Refit_Original`/`Restore_Refit_Original`, `refit_originals_` of `MOX::ship` copies) in `Evaluate_Input` (OURS:1742), `Add_Refited_Ship_To_Queue` (2156), `Delete_From_Queue` (2400), `Remove_Ships` (2499) vs SR's rewrite of the same code: `game::Find_Queued_Ship`, `Can_Complete_Queued_Hull`, a `cancel_ship` lambda with re-validation, `Delete_Ship(state, ship)` (SR:1578, 2103, 2347, 2442) | **hard** | our feature has to be re-designed over SR's queued-ship model (ships keyed by id, not slot index; refit snapshot must store `s_ship_data` by `id_ship`) |
| `src/game/colcalc.cpp` | 4 | Spy-with-home-full fix (dafugg #50): `Colony_Can_Build_Product` returns 2 when home is at 63 (OURS:3174), `no_room_for_spy` + `MSG_COLONY_SUBTYPE_NO_ROOM_FOR_SPY` in `Apply_Production` (OURS:3654) vs SR's `world.`/`colony_id` conversion and a new "queued ship can't complete" early-out at the same spot (SR:3071, 3707) | moderate | logic is small; re-express on `world.players[owner]`, `colony->owner`, `Delete_Prod_From_Colony_Queue(state, colony_id, ...)` |
| `src/game/colony.cpp` | 3 | (a,b) our `render::Begin_Preload/End_Preload` around `KEN::Get_Ship_Picture_Seg` (OURS:478, 1220) vs SR's new `Get_Ship_Picture_Seg(ship)` / `factions::From_Player(...)` args; (c) we replaced the inline scrap-building block with `Scrap_Building(colony_handle, bldg_id, true)` (OURS:1889, D25 colony-pane sell) vs SR converting that inline block to `game::current_state` (SR:1795) | moderate | (a,b) trivial; (c) take ours and port SR's state accesses into our `Scrap_Building` (file-scope block OURS:4-45, which still uses `MOX::colony`/`MOX::player`/`stardate`) |
| `src/game/colony.h` | 1 | Our `Buy_Or_Unbuy_Product(int16_t, bool)` decl next to `Tested_Colony_Buys_Outright`, whose param SR retyped to `game::id_colony` | trivial | keep both, retype ours to `game::id_colony` |
| `src/game/colony_main.cpp` | 2 | (a) our `landscape_only = false` in the `!valid_colony` early return (OURS:388) vs SR deleting that early return and `PLAYER_NUM` handling (SR:298-300); (b) our split of `Tested_Colony_Buys_Outright` into `Buy_Or_Unbuy_Product(colony, show_screen)` (OURS:851) vs SR's `id_colony` signature | moderate | (a) find where SR now leaves the screen for an invalid colony and reset `landscape_only` there; (b) re-split on SR's body |
| `src/game/combat.cpp` | 2 | includes; our `Note_Colony_Lost_In_Combat(cmbt_colony_id)` before `BOMB::Destroy_Colony` (OURS:346) vs SR's `Destroy_Colony(current_state, cmbt_colony_id, 1)` | trivial | keep hook; `cmbt_colony_id` is now `game::id_colony`, so the hook's param must be retyped |
| `src/game/combat1.cpp` | 3 | D25: we moved the 150-line tactical-action `switch` out of `Do_Combat_Turn` into `Apply_Tactical_Action(code,a1,a2,a3,player,next_ship_flag)` (OURS:262-430, call at 1024) vs SR changing `Do_Combat_Turn(game::owner_slot, ...)` and 3 lines inside the switch (`factions::Legacy_Code(combat_data.owner)`, `MOX::attacking_faction.code`); (c) Retreat_Ship comment/`combat_attacker_player` -> `attacking_faction` (SR:1169) | moderate | take ours; hand-port SR's 3 switch lines into `Apply_Tactical_Action`; adopt SR's signature (`active_player_id = active_owner.code`) |
| `src/game/combat1_boarding.cpp` | 2 | D25: we split `Initiate_Boarding_Action` into `Boarding_Check(attacker, defender, &warning1, &warning2)` and `Apply_Boarding(attacker, defender, result, marines)` for native battles (+83/-68, OURS:4) vs SR's faction conversion of the network-message block that now lives in our `Apply_Boarding` (`factions::Player(MOX::attacking_faction)`, `MOX::local_player`, SR:4) | moderate | take our split, port SR's lines into `Apply_Boarding`; the 4 moved lines that merge cleanly (OURS:104-108) still use `combat_attacker_player`/`PLAYER_NUM` |
| `src/game/combat_lifecycle.cpp` | 2 | includes; same `Note_Colony_Lost_In_Combat` hook vs SR's `Destroy_Colony(state, id)` (OURS:673, SR:442) | trivial | as combat.cpp |
| `src/game/combfind.cpp` | 5 | includes; `net_status::Scope` in `Get_Local_Human_Target` (OURS:914) vs SR signature `(s_star_destination, id_player, owner_slot*, id_colony*)` (SR:935); `in_combat` status in `Do_1_Combat` (OURS:1431) vs SR's new signature/body (SR:1442); `Planet_Destroyed_Notice` after `Destroy_Colony` (OURS:2194) vs SR `Destroy_Colony(current_state, colony_id, 2)`; **D16** `cosmetic_random::Random(2)` in `GNN_Reports_Combat` (OURS:2742) vs SR rewrite `if (game_random::Random(2) != 1) std::swap(first, second)` (SR:2803) | moderate | 5 small hooks re-placed into rewritten functions; the D16 swap must be re-applied or the RNG audit and replay diverge |
| `src/game/combinit.cpp` | 3 | includes; our `std::optional<Legacy_Combat_Scope>` at the head of `Tactical_Combat` (OURS:377) vs SR's new `Tactical_Combat(std::span<id_ship>, std::span<id_ship>, s_star_destination, id_colony, int16_t)` (SR:357) | trivial | keep both; our hook is position-independent |
| `src/game/dip_scrn.cpp` | 2 | Native early-return branches (WP6.7/6.13) at the head of `Diplomacy_Main_Net_Chat` (OURS:388, +16) and `Diplomacy_Listen_Mode` (OURS:584, +30) vs SR's signatures `(game::id_player peer)` / `(id_player, id_player)` (SR:388, 568) | moderate | re-attach the branches, then rewrite their bodies: they use `MOX::PLAYER_NUM`, `player_idx`, `MOX::player` (11 merged-clean lines in this file use removed or re-typed globals) |
| `src/game/dip_scrn.h` | 1 | Our 8 native/meeting-chat decls after `Diplomacy_Screen(int)` vs SR `Diplomacy_Screen(game::id_player)` | trivial | keep both; retype `int16_t partner` params as needed |
| `src/game/dip_scrn_main.cpp` | 5 | includes (SR drops `legacy_world.h`); render preload in `Diplomacy_Mouse_Init` (OURS:421) vs SR `(game::id_player ambassador)` (SR:427); `Preload_Asset` uses `MOX::player[...].race`; **D16** `diplomacy_bad_music = cosmetic_random::Random(3)+13` vs SR's `current_state.players.at(...)` on the line above (SR:514) | moderate | small, but D16 must be kept and 20 merged-clean lines (mostly the new helpers after `Diplomacy_Display_Response`, +213) use removed or re-typed globals, 12 of them `current_ambassador` (now `game::id_player`) |
| `src/game/events.cpp` | 2 | Our `native_picture = -1;` before two `Get_Event_Message` calls (OURS:2402) vs SR's new designated-initialiser call form (SR:2109) | trivial | keep line, take SR call |
| `src/game/filedef.cpp` | 1 | includes (`antares/rules_trace.h` vs SR's id headers, SR drops `legacy_world.h`) | trivial | union, drop `legacy_world.h` |
| `src/game/flt1.cpp` | 2 | We changed `Get_Scrap_Ship_Value` to the D25 argument form (OURS:908) and `Scrap_Ships` caller; SR deleted `Build_Scrap_List` and `Get_Scrap_Ship_Value` from flt1.cpp and moved `Scrap_Ships` to `fleet_summary.cpp:206` as `bool Scrap_Ships(id_player, std::span<const id_ship>, bool)` (value via `maintain::Ship_Scrap_Value`, fleet_summary.cpp:267) | moderate | take SR (delete ours); re-point `src/antares` fleet orders, `fake_native_runtime.cpp` and `tests/unit/scrap_value_test.cpp` to SR's key-span form; SR has converged on D25 here |
| `src/game/flt1.h` | 1 | Our `Get_Scrap_Ship_Value(const int16_t*, int16_t)` decl vs SR's single `Scrap_Ships(span)` decl | trivial | take SR (follows flt1.cpp) |
| `src/game/hotpop.cpp` | 1 | includes only | trivial | union (2 merged-clean lines use `MOX::player`) |
| `src/game/mainpups.cpp` | 4 | includes; `net_status::Scope` at the head of `Dragon_New_Star_Popup` (OURS:603) vs SR's `game::id_star Dragon_New_Star_Popup(id_player, id_star)` (SR:496); our new `Native_Attacked_Notice` before `Player_Attacked_Popup` (OURS:694) vs SR's `(owner_slot, owner_slot, int16_t, id_colony)` (SR:551); our `Native_Colony_Confirm` before `New_Colony_Confirmation_Box` (OURS:3198) vs SR `(game::id_planet)` (SR:2543) | moderate (file: **hard**) | the 4 regions are mechanical, but 49 merged-clean added lines (+690 total: `Load_System_Discovery_Popup`, `Colony_Combat_Popup` +251, `New_Colony_Selection_Popup` +83, ...) use `MOX::player/colony/star/planet`, `NUM_STARS`, `planet_count`, `g_player_n` and will not compile |
| `src/game/mainpups.h` | 2 | Our `Native_Colony_Confirm` / `Native_Attacked_Notice` decls beside SR-retyped `New_Colony_Confirmation_Box(id_planet)` / `Player_Attacked_Popup(owner_slot,...)` | trivial | keep both; decide id types for ours |
| `src/game/mainscr.cpp` | 1 | Native ACCEPT/IGNORE/WAIT branch at the head of `Do_Reply_To_Diplomacy_Request` (OURS:2254) vs SR `(game::id_player requester)` (SR:2270) | moderate | body uses `requester_id`, `MOX::NUM_PLAYERS`, `MOX::player[requester_id]` |
| `src/game/mainscr2.cpp` | 2 | Our `antares::fleet::Consume_Ship(ship)` (replaces `status = 5`, also pools the ship's officer) in `Building_Outposts_In_Main_Screen` / `Planet_Colonization_In_Main_Screen` (OURS:362, 445) vs SR replacing both bodies with `COLONIZE::Found_From_Ship(choice.ship, ...)` (SR:342, 397), which retires via `entity_allocation::Retire_Ship` (status 5 only, no officer pooling; entity_allocation.h:24) | moderate | take SR; move our officer pooling into/after `Found_From_Ship` (or into a hook there), keyed by `id_ship` |
| `src/game/mainscr_network.cpp` | 1 | includes only (3 ours vs 5 SR serialization headers) | trivial | union |
| `src/game/netmox.cpp` | 2 | includes; our `surrender_to == -1` guard (play-test item 40) in `Host_Send_Player_Disconnected_Info` (OURS:1418) vs SR `const auto& record = current_state.players[player_idx]` (SR:1490) | trivial | add `record.surrender_to` check (now an `id_player`: compare with `game::NO_PLAYER`) |
| `src/game/netstart.cpp` | 1 | includes only | trivial | union |
| `src/game/netturn.cpp` | 1 | Our surrender flush/notice in `Net_Next_Turn` (OURS:79, +19, play-test item 40) vs SR's `legacy_world::Encode_Player_Slot(...surrender_to)` / `Human_Surrenders(MOX::local_player)` (SR:79) | trivial | keep our block below SR's two lines; replace `MOX::PLAYER_NUM` |
| `src/game/nextturn.cpp` | 1 | includes (`antares/rules_trace.h` vs SR id headers, `legacy_world.h` dropped) | trivial | union |
| `src/game/nextturn_runtime.cpp` | 1 | includes, same | trivial | union (the `Next_Turn` trace hook merges cleanly, OURS:47) |
| `src/game/ocpolpup.cpp` | 1 | Native occupation question inside `Occupation_Policy_Popup` (OURS:31) vs SR's rewrite of the government check (`state.players[owner.id]`, SR:8) | moderate | re-insert our branch; uses `MOX::planet[planet_index].star_index`, `HACCESS::Get_Planet_Name(int)` (signature changed) |
| `src/game/officer.cpp` | 3 | includes; `TYPED_FORMAT::Format` (any-language placeholders, OURS:599-ish region at merged 724) vs SR's `game::current_state.stars.at(star_id).name` in the same `snprintf`; WP3.4d to-do branch in `Officer_Made_Level_Report` (OURS:2300) vs SR's `leader->employer == player_key` condition (SR:2308) | moderate | our to-do branch uses `MOX::ship[loc].location`, `HAROLD::Absolute_Location` (no longer in SR: `git grep -w` finds nothing), `MOX::NUM_STARS` |
| `src/game/racescrn.cpp` | 1 | `net_status::Scope` inside `Race_Screen` vs SR's `game::current_state.players[...]` on the same `if` | trivial | keep our line |
| `src/game/random.cpp` | 2 | `#include "antares/rng_trace.h"` above the anonymous `Next_Random` that SR deleted; `rng_trace::Note_Call` probe in `Random` vs SR's `Random_From_Seed(game::current_state.random_seed, ...)` (SR:18) | trivial | take SR, re-add include and probe line |
| `src/game/report.cpp` | 12 | includes; spy-assassination reading in `Is_Serious_Msg` (OURS:80) vs SR field rename (`victim_is_recipient`); our `Colonization_At_Star` extraction + to-do deferral in `Colonization` (OURS:208, +37) vs SR's rewrite (`player_key`, `select_ship_key`, `Find_Eligible_Founding_Ship`, SR:191); 2x native colony confirm lambdas vs SR `planet_id`/`HACCESS::Get_Planet_Name(state, ...)`; to-do hire in `Has_Officer_For_Hire` (OURS:572) vs SR's `offer.id`; `net_status` in `Has_Diplomacy_Messages`; **D16** `cosmetic_random::Random(10)` in `Antarans` (OURS:815) vs SR's star-key rewrite still using `game_random::Random(10)` (SR:767); native occupation in `Need_To_Set_Occupation_Policy` (OURS:845); to-do report in `Has_Report` (OURS:954); `Empty_Colony_Queue` to-do guard (OURS:973) | **hard** | 11 regions across 10 functions SR rewrote (all signature-changed); the `Colonization` extraction must be redone on SR's new body; one D16 site |
| `src/game/report.h` | 1 | Our `Colonization_At_Star(int16_t,int16_t,int8_t,bool)` decl vs SR `Colonization(game::id_player, int8_t)` | trivial | keep both; retype ours |
| `src/game/ships.cpp` | 3 | D25: we split `Deploy_Ships_To_Attack_Antares()` into a fleet-box collector plus `Deploy_Ships_To_Attack_Antares(int16_t* ship_list)` (OURS:744, 762) vs SR's `int16_t Deploy_Ships_To_Attack_Antares(std::span<const game::id_ship> keys)` with `Evaluate_Fleet_Move` / `Order_Fleet_Move` (SR:733) | moderate | take SR (it is the argument form); drop ours, re-point `src/antares/fleet_orders.cpp` and fakes; `SHIPMOVE::Ships_Try_To_Move_To/Make_Ships_Move_To` no longer exist in SR (`git grep -w` empty) |
| `src/game/ships.h` | 1 | same, declarations | trivial | take SR |
| `src/game/sound.cpp` | 1 | Our `Start_SDL_Stream` (sound timing) vs SR's `channel.buffer` rename in `Play_Sound_File` (SR:1130) | trivial | combine |
| `src/game/turn_oracle_history.cpp` | 1 | includes (`antares/utf8_files.h` vs SR's history/nebula serialization) | trivial | union; but SR adds ~1100 lines to this file, re-check our 3 `utf8_files` call swaps (OURS:13, 30, 51) still apply to `Read_File`/`Write_File`/`Compare_Files` (SR:926, 942, 953) |
| `tests/fakes/fake_colony_pop_growth_runtime.cpp` | 1 | Our fake `Delete_Prod_From_Colony_Queue` really deletes from `MOX::colony[c].producing` (for #50's test, OURS:402) vs SR's `(s_game_state&, id_colony, colony_product)` stub that only records | moderate | rewrite our queue logic on `state.colonies.at(id).producing` and `production::Code_Or` |
| `tests/fakes/fake_config_netturn_runtime.cpp` | 1 | Our `platform::Reset_Exit` stub appended after `namespace exitm` vs SR edit there | trivial | append |
| `tests/fakes/fake_events_runtime.cpp` | 1 | Our `antares::native` stubs appended at file end vs SR edit at the end | trivial | append |
| `tests/fakes/fake_netturn_runtime.cpp` | 1 | Our `antares::net_chat` stubs appended after `namespace netcode` | trivial | append |
| `tests/fakes/fake_report_runtime.cpp` | 4 | Our extra stubs (`Marooned_Hero_At_Star_Can_Join`, `N_Colonies_And_Outposts_At_Star`, `Col_Calc_Wrapper`, `Native_Colony_Confirm`) inserted before functions SR retyped | trivial | keep both; retype our stubs to SR's signatures (`Marooned_Hero_At_Star_Can_Join` and `Col_Calc_Wrapper` changed in SR) |
| `tests/unit/bill_test.cpp` | 1 | Our new "spy count stops at 63" case (swaps `MOX::player`) vs SR's new history-serialization case at the same place | moderate | keep both; rewrite ours on `game::current_state.players` / the state overload |
| `tests/unit/report_test.cpp` | 1 | Our D16 cosmetic-seed search before `REPORT::Antarans(0,1)` vs SR `Antarans(game::id_player{0}, 1)` | trivial | keep seed loop, take SR call; our 40-line spy test (OURS:96) also uses `PLAYER_NUM` |
| `tests/unit/savegame_compatibility_test.cpp` | 1 | Our classic-save-notice check vs SR's new id-keyed assertions on the same lines | trivial | keep both; check the notice still fires after SR's loader rewrite |

## 3. Clean merges that will not compile (removed and re-typed symbols)

**Symbols.** The removed globals were computed as BASE `extern`s minus SR's `extern`s and `inline auto&` aliases: 58 names, listed in `notes/antares/rm5/data/edits/ext-removed.txt`. The re-typed ones come from the given `globals-removed.txt`; they are still declared, but with id types:

| Symbol | Now |
|---|---|
| `COLONY::colony_handle` | `id_colony` |
| `planet_handle` | `id_planet` |
| `star_handle` | `id_star` |
| `council_members[]`, `council_nominee_[]`, `council_voter` | `id_player` |
| `current_ambassador`, `listen_ambassador`, `talker_ambassador` | `id_player` |
| `diplomacy_system_planet_list[]` | `id_planet` |
| `cmbt_colony_id` | `id_colony` |
| `PLAYER_NUM` | replaced by `local_player` |
| `combat_attacker_player` | replaced by `attacking_faction` |

Aliases with the old shape (`game_type`, `msgs`, `n_msgs`, `displayed_msgs`, `done_colonize_check`, `moveable_box`, ...) should still compile. The full per-line list (174 lines) is in `notes/antares/rm5/data/edits/compile-breaks2.txt`.

**3a. Files with no textual conflict whose added lines break** (8 files, 41 lines):

| File | OURS lines | Symbols | Our region |
|---|---|---|---|
| `src/game/colland.cpp` | 170-180, 237-269, 303-311, 380-381 (18) | `COLONY::colony_handle` x10 (indexes `MOX::colony[]`), `MOX::colony` x7, `MOX::planet` x3, `planet_handle` x3, `star_handle` x2, `MOX::player`, `PLAYER_NUM` | native landing scene in `Colony_Landing_Screen` (+152) |
| `src/game/council.cpp` | 54, 57, 79-89, 889 (8) | `council_nominee_` x4, `council_members` x3 (used as `MOX::player[...]` indexes), `MOX::player` x3, `council_voter` x2 | native council scene |
| `src/game/science.cpp` | 188, 229-230, 239-240 (5) | `PLAYER_NUM` x3, `MOX::player` x3, `cur_plyr_ptr` | native research room before `Science_Room` (+155) |
| `src/game/multplay.cpp` | 1320-1321, 1338, 1883 (4) | `NUM_PLAYERS` x3, `MOX::player` x2 | native network player lists |
| `src/game/namestar.cpp` | 271-272 (2) | `MOX::star` x2 | native home-star naming |
| `src/game/platform.cpp` | 1745, 1888 (2) | `stardate`, `PLAYER_NUM` | live-control state reply |
| `src/game/tech.cpp` | 130 | `PLAYER_NUM` | `Tech_Select` native hook |
| `src/game/turnsum.cpp` | 129 | `PLAYER_NUM`; also calls `MSG_::First_Msg_For_Player` (re-typed) | native turn summary |

(`antaroom.cpp` matched only on the string `"antarans"`, so it has no real break.)

**3b. Conflict files whose cleanly merged hunks also break.** The conflict regions are only part of the work in these files:

| File | Clean lines that break | Main symbols / where |
|---|---|---|
| `mainpups.cpp` | 49 | |
| `dip_scrn_main.cpp` | 20 | 12 of them `current_ambassador` |
| `dip_scrn.cpp` | 11 | |
| `colony.cpp` | 4 | our `Scrap_Building`, OURS:22-42 |
| `combat1_boarding.cpp` | 4 | OURS:104-108 |
| `report.cpp` | 2 | |
| `hotpop.cpp` | 2 | OURS:111-112 |
| `colbldg.cpp` | 1 | OURS:583 |
| `colony_main.cpp` | 1 | OURS:410 |
| `events.cpp` | 1 | OURS:2081 |

That is 95 lines in total.

**3c. Calls to functions SR re-typed or removed.** Header declarations were compared at BASE and SR (`notes/antares/rm5/data/edits/sigchg.txt`, `sigcalls.txt`). The counts are upper bounds.

| Where | Files | Call sites | Most frequent |
|---|---|---|---|
| our added lines in `src/game` | 15 | 43 | `HACCESS::Get_Planet_Name` (mainpups x4, colland x2, ocpolpup), `COLONY::Col_Calc_Wrapper`, `COLONY::Colony_Needs_Occupation_Policy`, `OCPOLPUP::Occupation_Policy_Popup`, `OFFICER::Marooned_Hero_At_Star_Can_Join`, `JIM::Decode_Text_Race`, `TECH::Technology_Applications_Name`, `MSG_::First_Msg_For_Player`, `BILL::Get_Their_Spy_Number` |
| `src/antares` (all ours) | 15 | 221 (134 functions) | galaxy_queries 46, colony_queries 37, empire_panel_queries 28, fleet_orders 19, fleet_panel_queries 18, planet_queries 17, design_queries 15, todo 12, popup_preview 9, combat_native 6, commands 6 |
| gone in SR (`git grep -w` at 068ead04 finds nothing), still called by us | | | `SHIPMOVE::Ships_Try_To_Move_To`, `SHIPMOVE::Make_Ships_Move_To`, `HAROLD::Absolute_Location`, `HAROLD::First_Ship_Orbiting_Star`, `HACCESS::Is_Combat_Ship`, `HACCESS::Star_Has_Relocation`, `JIM::Decode_Text_Race2`. `SETTLER::Settler_ETA` survives only as a file-`static` in settler.cpp:221 |

For comparison, the `src/antares` references to removed or re-typed globals (922 in 25 files) are led by galaxy_queries 162, colony_queries 121, todo 81, fleet_orders 79, empire_panel_queries 58, commands 46, combat_native 42 and fleet_panel_queries 42.

SR also deletes four headers: `legacy_world.h`, `world_view.h`, `legacy_location.h` and `ai_compat.h` (with their .cpp files, plus `fleet_movement.cpp`). `src/antares` includes none of them. Our conflict regions in `dip_scrn_main.cpp`, `filedef.cpp` and `nextturn*.cpp` keep `legacy_world.h`; that include must be dropped.

## 4. Tests and CMake

**Our test targets.** All live in `cmake/tests/unit.cmake`:

| Target | Notes |
|---|---|
| `test_typed_format` | |
| `test_art_format` | |
| `test_net_status` | |
| `test_chat_conversations` | |
| `test_native_bridge` | OURS:562 |
| `test_antares_random` | OURS:612; links `random.cpp`, which now reads `game::current_state.random_seed`. `current_state` is an inline variable (`game_state.h:106`), so it should still link; verify |
| `test_scrap_value` | OURS:1101 |
| `test_stream_source` | |

None of our targets lists a source SR deletes. Some upstream targets do list `legacy_world.cpp`, `world_view.cpp`, `ai_compat.cpp` or `fleet_movement.cpp` (OURS:68, 300-308, 1080, 1534, 1563). Those are SR's to fix, and they merge cleanly. We only added fake sources to them (`fake_net_status`, `fake_todo_inactive`, ...). SR adds `serialization.cpp`, `ship_reservations.cpp`, `fake_exitm` and `fake_fields_helpers_runtime` to many targets, so check that our fakes still link next to those. SR does not touch `CMakeLists.txt`.

**Modified upstream tests and fakes:**

| File | +/- (ours) | What we added (OURS line) | SR's change to the file (+/-) | Conflict |
|---|---|---|---|---|
| `tests/fakes/fake_boarding_runtime.cpp` | +6/-0 | file scope@543 | +35/-29 | no |
| `tests/fakes/fake_colony_pop_growth_runtime.cpp` | +19/-1 | Delete_Prod_From_Colony_Queue@402 | +163/-129 | **yes** |
| `tests/fakes/fake_combat_repair_runtime.cpp` | +4/-0 | file scope@639 | +89/-77 | no |
| `tests/fakes/fake_config_netturn_runtime.cpp` | +6/-1 | Confirmation_Box@91, file scope@175 | +5/-10 | **yes** |
| `tests/fakes/fake_config_runtime.cpp` | +1/-0 | file scope@141 | +4/-5 | no |
| `tests/fakes/fake_events_runtime.cpp` | +16/-1 | file scope@397 | +77/-64 | **yes** |
| `tests/fakes/fake_fleet_summary_runtime.cpp` | +8/-1 | file scope@31 | +50/-8 | no |
| `tests/fakes/fake_netturn_runtime.cpp` | +29/-1 | file scope@339 | +29/-51 | **yes** |
| `tests/fakes/fake_report_runtime.cpp` | +18/-0 | Officer_Made_Level_Report@159, Do_Player_Colony_Calculations@180, Colony_Needs_Occupation_Policy@209, New_Colony_Selection_Popup@263, file scope@420 | +123/-96 | **yes** |
| `tests/fakes/fake_smckplay_runtime.cpp` | +14/-0 | file scope@65 | unchanged | no |
| `tests/fakes/fake_stasis_runtime.cpp` | +12/-0 | file scope@3, Do_Spherical_SFX@494 | +17/-17 | no |
| `tests/unit/allocate_test.cpp` | +30/-1 | file scope@15, DOCTEST_TEST_CASE@166 | +20/-2 | no |
| `tests/unit/bill_test.cpp` | +17/-1 | DOCTEST_TEST_CASE@40 | +70/-34 | **yes** |
| `tests/unit/cmbtspec_test.cpp` | +1/-0 | DOCTEST_TEST_CASE@400 | +5/-5 | no |
| `tests/unit/colcalc_test.cpp` | +33/-0 | file scope@4, DOCTEST_TEST_CASE@1197 | +353/-284 | no |
| `tests/unit/config_loader_test.cpp` | +183/-0 | file scope@18, DOCTEST_TEST_SUITE@1549 | +21/-21 | no |
| `tests/unit/fleetpop_test.cpp` | +3/-3 | DOCTEST_TEST_CASE_FIXTURE@45 | +222/-66 | no |
| `tests/unit/flt1_test.cpp` | +1/-1 | DOCTEST_TEST_CASE@156 | +49/-9 | no |
| `tests/unit/original_game_assets_test.cpp` | +41/-4 | file scope@3, file scope@6, type Original_Assets_Fixture@39, DOCTEST_TEST_CASE@59 | unchanged | no |
| `tests/unit/report_test.cpp` | +41/-0 | file scope@3, DOCTEST_TEST_CASE@96 | +204/-138 | **yes** |
| `tests/unit/savegame_compatibility_test.cpp` | +3/-1 | DOCTEST_TEST_CASE@108 | +188/-23 | **yes** |
| `tests/unit/savegame_test.cpp` | +13/-5 | Fill_Messages_@121, DOCTEST_TEST_CASE@1133 | +1987/-489 | no |
| `tests/unit/smack_test.cpp` | +13/-1 | Enable_Draw_All_Fields@106, Mouse_Button@126, DOCTEST_TEST_CASE@180 | unchanged | no |
| `tests/unit/startup_options_test.cpp` | +1/-1 | DOCTEST_TEST_CASE@22 | unchanged | no |
| `tests/unit/timer_test.cpp` | +4/-0 | file scope@23 | unchanged | no |
| `tests/unit/user_paths_test.cpp` | +168/-26 | file scope@4, file scope@27, DOCTEST_TEST_SUITE@151 | unchanged | no |
| `tests/unit/vfs_test.cpp` | +28/-0 | DOCTEST_TEST_SUITE@429 | unchanged | no |

These merge cleanly but still need work:
- `colcalc_test.cpp`: our #50 case calls `Colony_Can_Build_Product` and `Apply_Production`, both re-typed, and SR rewrote the file (+353/-284).
- `flt1_test.cpp`, `fleetpop_test.cpp`: our D25-form edits sit inside fixtures that SR rewrote.
- `savegame_test.cpp`: `Fill_Messages_` (OURS:121) sits next to 4 SR hunks.
- `fake_boarding_runtime.cpp`, `fake_combat_repair_runtime.cpp`, `fake_fleet_summary_runtime.cpp`: our stubs are appended to files SR re-typed. `fake_fleet_summary` stubs the old `Scrap_Ships`.

**Our new tests and fakes that need rewriting.** They read or write removed globals and stub re-typed functions. The counts are removed-global references and re-typed functions they define.

| File | Globals | Re-typed stubs | Notes |
|---|---|---|---|
| `tests/fakes/fake_colony_runtime.cpp` | 28 | 23 | `MOX::colony` x19 |
| `tests/fakes/fake_galaxy_runtime.cpp` | 6 | 21 | defines `NUM_NEBULAS`, `planet_count`, `MAP_MAX_X/Y` |
| `tests/fakes/fake_empire_panel_runtime.cpp` | 20 | 8 | BILL spy stubs |
| `tests/fakes/fake_fleet_runtime.cpp` | 7 | 17 | stubs the removed `Ships_Try_To_Move_To` and `Is_Combat_Ship` |
| `tests/fakes/fake_planets_runtime.cpp` | 12 | 13 | stubs the removed `First_Ship_Orbiting_Star` |
| `tests/fakes/fake_info_runtime.cpp` | 13 | 1 | |
| `tests/fakes/fake_native_runtime.cpp` | 11 | 2 | defines `random_seed`, `disallow_saves_code`, `stardate`; stubs the old `FLT1::Scrap_Ships` |
| `tests/fakes/fake_design_runtime.cpp` | 2 | 10 | |
| `tests/fakes/fake_fleet_panel_runtime.cpp` | 2 | 8 | |
| `tests/fakes/fake_save_runtime.cpp` | 4 | 1 | |
| `tests/unit/{colony,galaxy,fleet_orders,fleet_panel,empire_panel,planet,design,info,save}_queries_test.cpp`, `native_test.cpp`, `todo_message_text_test.cpp` | 3-22 each, about 130 in total | | all in `test_native_bridge`; they build worlds through `MOX::` arrays and `NUM_*`. SR's fixtures (`tests/fixtures/{star,planet,colony}_roster.h`, `ship_rows.h`, `game_state.h`) are the replacement |
| `tests/unit/net_status_test.cpp` | 11 | | `stardate`, `PLAYER_NUM` (target `test_net_status`) |
| `tests/unit/scrap_value_test.cpp` | 6 | | tests our `Get_Scrap_Ship_Value`, which SR deletes: rewrite it against SR's `Scrap_Ships`, or drop it (target `test_scrap_value`) |
| `tests/unit/launcher_packages_test.cpp` | 1 | | `stardate` (in test_config_loader) |

**What this means per target:**
- `test_native_bridge` (11 test files, 12 fakes) is effectively a rewrite.
- `test_net_status`, `test_scrap_value` and `test_config_loader` need edits.
- `test_antares_random` is probably fine.
- `test_typed_format`, `test_art_format`, `test_chat_conversations` and `test_stream_source` are unaffected.

## 5. Suggested order

1. **Mechanical conflicts, in one commit:**
   - README and `unit.cmake`.
   - The include-only conflicts: `combat.cpp`, `combat_lifecycle.cpp`, `combinit.cpp`, `filedef.cpp`, `hotpop.cpp`, `mainscr_network.cpp`, `netstart.cpp`, `nextturn.cpp`, `nextturn_runtime.cpp`, `turn_oracle_history.cpp`.
   - `allocate.cpp`, `random.cpp` (re-add the probe), `sound.cpp`, `events.cpp`, `racescrn.cpp`.
   - The appended fake stubs: `fake_config_netturn`, `fake_events`, `fake_netturn`.
2. **Decide the id policy for our own declarations, then do the headers together:** `colony.h`, `dip_scrn.h`, `mainpups.h`, `report.h`, `flt1.h`, `ships.h`, `combat1.h`, `fleetpop.h`, `colbldg.h`. Rule of thumb: our new functions take SR's types (`game::id_*`, `owner_slot`), so `src/antares` converts once, at the bridge.
3. **Where SR converged on D25, take SR's form and delete ours:**
   - `flt1.cpp/.h`, with `scrap_value_test`, `fake_native_runtime` and `fake_fleet_summary`.
   - `ships.cpp/.h`.
   - `mainscr2.cpp`: re-home the officer pooling from `Consume_Ship`.

   Re-point `src/antares/fleet_orders.cpp` in the same step.
4. **Rules fixes:**
   - `bill.cpp`.
   - `colcalc.cpp` (with the clean `msg.cpp` and `orion2_consts.h`) and `fake_colony_pop_growth`.
   - `netturn.cpp` and `netmox.cpp` (surrender).

   Check each with its per-module target (`test_bill`, `test_colcalc`, `test_netturn_host_selection`, ...), not the full binary.
5. **Combat group:**
   - `combat1.cpp`: port SR's 3 lines into `Apply_Tactical_Action`.
   - `combat1_boarding.cpp`: port SR's lines into `Apply_Boarding`.
   - `combfind.cpp`: keep D16.
   - `combinit.cpp`, plus the `combat.cpp` and `combat_lifecycle.cpp` hooks.

   Check with the combat module tests.
6. **Native popups and scenes:** `mainpups.cpp` (4 regions plus 49 clean lines), `mainscr.cpp`, `ocpolpup.cpp`, `officer.cpp`, `colony.cpp`, `colony_main.cpp`, `events.cpp`, with `fake_report_runtime`.
7. **The hard pair:**
   - `report.cpp` (12 regions; with `report.h`, `report_test`, and the D16 site).
   - `colbldg.cpp` (the refit restore, rebuilt over SR's queued-ship model).
8. **Diplomacy and multiplayer:** `dip_scrn.cpp`, `dip_scrn.h` and `dip_scrn_main.cpp` (D16), then the clean `multplay.cpp` and `council.cpp`.
9. **Compile pass over the clean files:** the 3a list, then `src/antares`, starting with the files that break most (galaxy, colony, todo, fleet_orders, empire panel, commands, combat_native). This is the bulk of the work, and most of it is star keys versus rows, not text.
10. **Tests and full checks last:**
    - Rewrite `test_native_bridge` on SR's fixtures; fix `test_net_status` and `test_scrap_value`.
    - Only once the whole binary builds: full ctest, `rng_audit.py`, the rules replay, the `--combat` smoke, and the HD and no-HD smoke runs.

## New files (ours, not upstream at BASE; skipped above)

- **src/game:** `mainpups_config.cpp` (+5), `stream_source.cpp` (+281), `stream_source.h` (+52), `typed_format.cpp` (+85), `typed_format.h` (+18). None of them use removed globals.
- **tests/fakes (21):** `fake_colony_runtime`, `fake_combat_native`, `fake_combat_native_draws`, `fake_design_runtime`, `fake_directory_indexes`, `fake_empire_panel_runtime`, `fake_fleet_panel_runtime`, `fake_fleet_runtime`, `fake_galaxy_runtime`, `fake_host_inactive`, `fake_info_runtime`, `fake_lobby_runtime`, `fake_native_requests`, `fake_native_runtime`, `fake_net_status`, `fake_planets_runtime`, `fake_render_images`, `fake_render_register`, `fake_render_twin`, `fake_save_runtime`, `fake_todo_inactive` (.cpp).
- **tests/unit (25):** `antares_identity`, `antares_random`, `art_format`, `chat_conversations`, `colony_queries`, `design_queries`, `empire_panel_queries`, `fleet_orders`, `fleet_panel_queries`, `galaxy_queries`, `game_install`, `gog`, `hd_packs`, `info_queries`, `launcher_packages`, `native`, `net_status`, `planet_queries`, `save_queries`, `scrap_value`, `stream_source`, `todo_message_text`, `typed_format`, `updates`, `utf8_files` (`_test.cpp`).
- **src/antares:** 102 files, +30160, all ours.
