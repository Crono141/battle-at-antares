#include "pch.h"

#include "antares/commands.h"
#include "antares/commands_internal.h"
#include "antares/todo.h"

#include "antares/identity.h"
#include "antares/rng_trace.h"
#include "antares/rules_trace.h"
#include "config/text_encoding.h"
#include "yyjson.h"

#include <algorithm>

namespace antares::commands {

    // ---- Arguments and results ----

    bool s_args::Has(const char* key) const {
        return yyjson_obj_get(object_, key) != nullptr;
    }

    yyjson_val* s_args::Get(const char* key) const {
        return yyjson_obj_get(object_, key);
    }

    bool s_args::Int(const char* key, int64_t* value) const {
        yyjson_val* val = yyjson_obj_get(object_, key);
        if (!yyjson_is_int(val)) {
            return false;
        }
        *value = yyjson_get_sint(val);
        return true;
    }

    bool s_args::Str(const char* key, std::string* value) const {
        const char* text = yyjson_get_str(yyjson_obj_get(object_, key));
        if (text == nullptr) {
            return false;
        }
        *value = text;
        return true;
    }

    bool s_args::Int_List(const char* key, std::vector<int64_t>* values) const {
        yyjson_val* list = yyjson_obj_get(object_, key);
        if (!yyjson_is_arr(list)) {
            return false;
        }
        values->clear();
        size_t index = 0;
        size_t count = 0;
        yyjson_val* item = nullptr;
        yyjson_arr_foreach(list, index, count, item) {
            if (!yyjson_is_int(item)) {
                return false;
            }
            values->push_back(yyjson_get_sint(item));
        }
        return true;
    }

    void s_out::Int(const char* key, int64_t value) {
        yyjson_mut_obj_put(object_, yyjson_mut_strcpy(doc_, key), yyjson_mut_sint(doc_, value));
    }

    void s_out::Bool(const char* key, bool value) {
        yyjson_mut_obj_put(object_, yyjson_mut_strcpy(doc_, key), yyjson_mut_bool(doc_, value));
    }

    void s_out::Str(const char* key, const std::string& value) {
        yyjson_mut_obj_put(object_, yyjson_mut_strcpy(doc_, key), yyjson_mut_strncpy(doc_, value.data(), value.size()));
    }

    s_out s_out::Add_Object(const char* key) {
        yyjson_mut_val* child = yyjson_mut_obj(doc_);
        yyjson_mut_obj_put(object_, yyjson_mut_strcpy(doc_, key), child);
        return s_out(doc_, child);
    }

    s_out s_out::Add_List(const char* key) {
        yyjson_mut_val* child = yyjson_mut_arr(doc_);
        yyjson_mut_obj_put(object_, yyjson_mut_strcpy(doc_, key), child);
        return s_out(doc_, child);
    }

    s_out s_out::Append_Object() {
        yyjson_mut_val* child = yyjson_mut_obj(doc_);
        yyjson_mut_arr_append(object_, child);
        return s_out(doc_, child);
    }

    s_out s_out::Append_List() {
        yyjson_mut_val* child = yyjson_mut_arr(doc_);
        yyjson_mut_arr_append(object_, child);
        return s_out(doc_, child);
    }

    void s_out::Append_Int(int64_t value) {
        yyjson_mut_arr_append(object_, yyjson_mut_sint(doc_, value));
    }

    void s_out::Fail(const char* code, const std::string& message) {
        failed_ = true;
        Str("error", code);
        Str("message", message);
    }

    namespace internal {

        std::string Utf8(const char* text, size_t max_length) {
            std::string decoded;
            if (text == nullptr) {
                return decoded;
            }
            config::Decode_Cp850_To_Utf8(text, strnlen(text, max_length), &decoded);
            std::string clean;
            clean.reserve(decoded.size());
            for (const char c : decoded) {
                if ((unsigned char)c >= 0x20 || c == '\n') {
                    clean.push_back(c);
                }
            }
            return clean;
        }

        bool Have_Game(s_out& out) {
            if (MOX::player == nullptr || MOX::PLAYER_NUM < 0 || MOX::PLAYER_NUM >= MOX::NUM_PLAYERS) {
                out.Fail("no_game", "no game is loaded");
                return false;
            }
            return true;
        }
    } // namespace internal

    namespace {
        using internal::Have_Game;
        using internal::Utf8;

        bool Ship_Alive(int16_t ship) {
            return MOX::ship[ship].status < 5;
        }

        // ---- Commands ----

        // What the legacy galaxy does when the turn button is pressed (Main_Screen, next_button).
        void End_Turn(int16_t, const s_args&, s_out& out) {
            // WP3.4d: the turn waits until the to-do list is worked through (owner, 2026-11-13).
            if (const int32_t open = todo::Open_Count(); open > 0) {
                out.Int("open", open);
                out.Fail("refused", std::to_string(open) + (open == 1 ? " to-do item is" : " to-do items are") + " still open");
                return;
            }
            RUSS::Assert_Settings();
            MOX::auto_turn_exit = 0;
            MAINSCR::next_turn_hit = 1;
            MOX::global_exit_field = -1000;
            int16_t exit_flag = 0;
            MAINSCR::Do_Next_Turn(&exit_flag, 0);
        }

        // The screens the native galaxy may open through the legacy fallback, with the setup the
        // legacy galaxy does before it leaves for them (mainscr_main.cpp, Main_Screen).
        void Open(int16_t from, const s_args& args, s_out& out) {
            int64_t screen = SCREEN_UNKNOWN;
            if (!args.Int("screen", &screen)) {
                out.Fail("bad_args", "screen: a SCREEN_* number");
                return;
            }
            switch (screen) {
                case SCREEN_COLONY_SUMMARY:
                case SCREEN_INFO:
                case SCREEN_RACE:
                case SCREEN_PLANET_SUMMARY:
                case SCREEN_SHOW_COMMAND_POINTS:
                case SCREEN_DISTANCE_BETWEEN_STARS: // F9
                    break;
                case SCREEN_FLEET:
                    MAINSCR::officer_screen_return_screen = SCREEN_FLEET;
                    break;
                case SCREEN_SCRAP_FREIGHTERS:
                    // The bar's freighters (owner, 2026-11-13): the game's own step, which says
                    // when none can be scrapped (a native warning) or asks how many (its slider,
                    // legacy for now).
                    break;
                case SCREEN_TURN_SUMMARY:
                    // The turn's summary again, from the galaxy (WP3.4c; the to-do list's): back
                    // to the galaxy after, not to the reports.
                    MOX::return_screen = SCREEN_MAIN;
                    break;
                case SCREEN_GAME: {
                    // The game menu's pages (WP3.3f): 0 the menu itself, 1 settings, 2 load, 3 save.
                    // A page other than the menu closes back to the galaxy, not to the menu.
                    int64_t page = 0;
                    if (args.Has("page") && (!args.Int("page", &page) || page < 0 || page > 3)) {
                        out.Fail("bad_args", "page: 0 menu, 1 settings, 2 load, 3 save");
                        return;
                    }
                    if (page == 3 && MOX::disallow_saves_code != 0) {
                        // As the menu's Save button: "can't save now" (loadsave.cpp, Do_Main_Game_Popup).
                        out.Fail("refused", Utf8(HAROLD::H_Message(0xB9), 200));
                        return;
                    }
                    MOX::screen_data = (int16_t)page;
                    LOADSAVE::antares_direct_page = page != 0 ? 1 : 0;
                    break;
                }
                case SCREEN_TECH_CHANGE:
                    // Tech_Change draws over the page it finds: put the galaxy there, as the legacy
                    // galaxy's research field does (Main_Screen, research_window_field).
                    MOX::dont_draw_main_screen_to_back = 1;
                    fields::Clear_Fields();
                    MAINSCR::Clear_Main_Screen_Fields();
                    video::Set_Page_Off();
                    MAINSCR::Draw_Mini_Main_Screen();
                    video::Copy_Off_To_Back();
                    RUSS::Mox_Sync_Update();
                    video::Set_Refresh_Stencil();
                    MAINSCR::clear_fleet_fields = 0;
                    break;
                case SCREEN_DESIGN: {
                    // The designer on one slot, as the build list's Design button enters it
                    // (colbldg.cpp:644-647, 1718-1719): first entry, no refit; it returns here.
                    int64_t slot = -1;
                    if (!args.Int("slot", &slot) || slot < 0 || slot > SHIP_SIZE_DOOM_STAR) {
                        out.Fail("bad_args", "slot: a design slot 0-5 (the designs query)");
                        return;
                    }
                    MOX::refit_ship = 0;
                    MOX::first_design_screen_call = 1;
                    MOX::temp_star_handle = (int16_t)slot;
                    break;
                }
                case SCREEN_OFFICERS: {
                    // With `star` (WP3.3f, the system pane's governor): the colony leaders, on that
                    // system, as the officer screen's colony tab shows it.
                    int64_t star = -1;
                    if (args.Has("star")) {
                        if (!args.Int("star", &star) || star < 0 || star >= MOX::NUM_STARS ||
                            !HAROLD::Player_Has_Colony(MOX::PLAYER_NUM, (int16_t)star)) {
                            out.Fail("bad_args", "star: one of the player's colony systems");
                            return;
                        }
                        MOX::officer_scrn_type = LEADER_TYPE_COLONY;
                        MOX::temp_star_handle = (int16_t)star;
                    } else {
                        MOX::temp_star_handle = MOX::officer_scrn_type == LEADER_TYPE_SHIP
                            ? MAINSCR::Get_Ship_Stack_For_Officers_Screen()
                            : MAINSCR::Get_Star_Id_For_Officers_Screen();
                    }
                    MAINSCR::officer_screen_return_screen = (int8_t)from;
                    break;
                }
                default:
                    // A colony or ship design needs setup the bridge doesn't do yet: refuse rather
                    // than open it half set up.
                    out.Fail("refused", "this screen can't be opened from here");
                    return;
            }
            MOX::return_screen = from;
            MOX::current_screen = (int16_t)screen;
        }

        // The game menu's New Game and Quit (WP3.3f), as its buttons do after their question
        // (loadsave.cpp, Do_Main_Game_Popup and the end of _Game_Popup): "main_menu" leaves for
        // a new game, "desktop" saves to the last slot and quits. The question goes to the
        // frontend when it answers confirmations; No leaves the galaxy as it was.
        void Leave_Game(int16_t, const s_args& args, s_out& out) {
            std::string to;
            if (!args.Str("to", &to) || (to != "main_menu" && to != "desktop" && to != "title")) {
                out.Fail("bad_args", "to: \"main_menu\", \"title\" or \"desktop\"");
                return;
            }
            // Play-test 2026-11-29: the legacy GAME menu has no NEW GAME in a network game
            // (loadsave.cpp: LOAD and NEW only in game types 0 and 1); Quit and Title leave the
            // session properly below.
            if (to == "main_menu" && (MOX::game_type == 2 || MOX::game_type == 3)) {
                out.Fail("refused", Utf8(HAROLD::H_Message(0x20), 200));
                return;
            }
            char text[200];
            if (to == "title") {
                // RETURN TO TITLE (WP3.13, owner 2026-11-27): ours, so its question is too.
                strlcpy(text, "Return to the title screen? The game is saved first, so Continue picks it up again.", sizeof(text));
            } else {
                strlcpy(text, HAROLD::H_Message(to == "main_menu" ? 0xBA : 0xBB), sizeof(text));
            }
            if (GENDRAW::Do_Confirmation_Box(text) == 0) {
                out.Bool("left", false);
                return;
            }
            if (to == "main_menu") {
                MOX::game_type = 0;
                LOADSAVE::Save_Session_Related_Settings();
                ERIC::Fast_Fade_Out();
                MOX::current_screen = SCREEN_NEW_GAME;
            } else if (to == "title") {
                // As Quit (the auto save slot, for Continue), then the title instead of the desktop.
                FILEDEF::Save_Game(9);
                MOX::settings.active_save_slot = 9;
                LOADSAVE::Save_Session_Related_Settings();
                if (MOX::game_type == 2 || MOX::game_type == 3) {
                    NETMOX::Human_Abdicates(static_cast<int32_t>(MOX::PLAYER_NUM));
                    netcode::Net_Uninit();
                }
                MOX::game_type = 0;
                ERIC::Fast_Fade_Out();
                MOX::current_screen = SCREEN_MAIN_MENU;
            } else {
                FILEDEF::Save_Game(9);
                MOX::settings.active_save_slot = 9;
                LOADSAVE::Save_Session_Related_Settings();
                if (MOX::game_type == 2 || MOX::game_type == 3) {
                    NETMOX::Human_Abdicates(static_cast<int32_t>(MOX::PLAYER_NUM));
                    netcode::Net_Uninit();
                }
                MOX::current_screen = SCREEN_EXIT;
            }
            out.Bool("left", true);
        }

        // A game sound (ERICNET::Mox_Play_Sound): the frontend's buttons click as the game's do
        // (fields' button sound 0x28; owner, 2026-11-13).
        void Play_Sound(int16_t, const s_args& args, s_out& out) {
            int64_t sound = 0x28;
            if (args.Has("sound") && (!args.Int("sound", &sound) || sound < 0 || sound > 255)) {
                out.Fail("bad_args", "sound: a game sound number (0x28 the button click)");
                return;
            }
            out.Int("handle", ERICNET::Mox_Play_Sound((int16_t)sound));
        }

        // Stops a sound play_sound started (its handle): the title panel's motor stops when the
        // panel locks, as in mainmenu.cpp's animation (WP3.13).
        void Stop_Sound(int16_t, const s_args& args, s_out& out) {
            int64_t handle = 0;
            if (!args.Int("handle", &handle) || handle < 0) {
                out.Fail("bad_args", "handle: what play_sound returned");
                return;
            }
            sound::Stop_Sound((int32_t)handle);
        }

        void Close(int16_t, const s_args&, s_out&) {
            MOX::current_screen = MOX::return_screen;
        }

        // D25's first argument form (WP3.2b): the Fleets screen's SCRAP button, by ship id.
        // FLT1::Scrap_Ships asks its questions (no payment here, officers aboard, the value) as
        // requests and returns 0 when the player says No to one of them.
        void Scrap_Ships(int16_t, const s_args& args, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            std::vector<int64_t> ids;
            if (!args.Int_List("ships", &ids) || ids.empty() || ids.size() > MAX_SHIPS) {
                out.Fail("bad_args", "ships: a list of ship ids");
                return;
            }
            std::vector<int16_t> ships;
            for (const int64_t id : ids) {
                if (id < 0 || id >= MOX::NUM_SHIPS) {
                    out.Fail("bad_args", "no ship " + std::to_string(id));
                    return;
                }
                const int16_t ship = (int16_t)id;
                if (std::find(ships.begin(), ships.end(), ship) != ships.end()) {
                    out.Fail("bad_args", "ship " + std::to_string(id) + " is listed twice");
                    return;
                }
                if (!Ship_Alive(ship) || MOX::ship[ship].owner != MOX::PLAYER_NUM) {
                    out.Fail("refused", "ship " + std::to_string(id) + " is not one of the player's ships");
                    return;
                }
                // The Fleets screen scraps one stack; Scrap_Ships takes the place from the first ship.
                if (MOX::ship[ship].x != MOX::ship[ships.empty() ? ship : ships[0]].x ||
                    MOX::ship[ship].y != MOX::ship[ships.empty() ? ship : ships[0]].y) {
                    out.Fail("refused", "the ships are not in one place");
                    return;
                }
                ships.push_back(ship);
            }
            const bool done = FLT1::Scrap_Ships(MOX::PLAYER_NUM, ships.data(), (int16_t)ships.size(), 1) != 0;
            if (done) {
                // The galaxy's fleet icons: the Fleets screen rebuilds them after a scrap, and
                // other screens (Fleets itself) reuse what the galaxy built.
                SHIPS::Build_Ship_Icons();
                SHIPS::Set_Ship_Icon_XYs();
            }
            out.Bool("done", done);
        }

        // ---- Queries ----

        // The tax popup's six rates, 0 to 50 % (MAINPUPS::Add_Tax_Rate_Fields).
        constexpr int k_tax_rate_count = 6;

        // The side bar's research box: a breakthrough this turn, nothing being researched, the
        // research points with the turns to the next discovery and the chance of it next turn, or
        // no progress at all.
        void Research_Box(s_player& player, s_out out) {
            char unit[16];
            MAINSCR::Get_Research_Unit_String(unit);
            out.Int("produced", player.research_produced);
            out.Str("unit", unit);
            if (player.research_breakthrough != 0) {
                out.Str("state", "breakthrough");
                out.Str("text", Utf8(HAROLD::H_Message(0x183), 200));
                return;
            }
            if (player.current_research_field == 0) {
                out.Str("state", "none");
                out.Str("text", Utf8(HAROLD::H_Message(0x188), 200));
                return;
            }
            const int16_t turns = COLCALC::Player_N_Turns_Until_Research_Complete(&player);
            out.Int("turns", turns);
            out.Int("chance", turns < 0 ? 0 : COLCALC::Chance_For_Research_Breakthrough(&player));
            if (turns > 0) {
                char text[80];
                snprintf(text, sizeof(text), HAROLD::H_Message(turns == 1 ? 0xe1 : 0xe2), (int)turns);
                out.Str("state", "turns");
                out.Str("text", Utf8(text, sizeof(text)));
            } else {
                out.Str("state", turns < 0 ? "stalled" : "complete");
                out.Str("text", "");
            }
        }

        void Query_Empire(int16_t, const s_args&, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            s_player& player = MOX::player[MOX::PLAYER_NUM];
            out.Int("stardate", MOX::stardate);
            out.Int("player", MOX::PLAYER_NUM);
            out.Str("race", Utf8(player.race_name, sizeof(player.race_name)));
            out.Int("race_id", player.race); // v3: RACEICON.LBX pictures are race_id * 13 + job * 2
            out.Int("color", player.color);
            out.Int("bc", player.bc);
            out.Int("bc_produced", player.bc_produced);
            out.Int("research_produced", player.research_produced);
            out.Int("surplus_food", player.surplus_food);
            out.Int("freighters", player.n_freighters);
            out.Int("command_points", player.command_points);
            out.Int("command_points_used", player.command_points_used);
            out.Int("tax_rate", player.tax_rate);
            // WP6.5: the legacy galaxy's top-bar lights. Players who ended their turn (hotseat:
            // Hotseat_Player_Status 1; network: players_hit_next_turn) and, in network games, those
            // asking for an audience (Humans_Requesting_Diplomacy).
            out.Int("game_type", MOX::game_type);
            const auto person = [](s_out list, int16_t p) {
                s_out item = list.Append_Object();
                item.Int("player", p);
                item.Str("name", Utf8(MOX::player[p].name, sizeof(MOX::player[p].name)));
                item.Str("race", Utf8(MOX::player[p].race_name, sizeof(MOX::player[p].race_name)));
                item.Int("color", MOX::player[p].color);
            };
            s_out done = out.Add_List("players_done");
            s_out asking = out.Add_List("audience_requests");
            // Play-test 2026-11-29 (owner): the bar's turn pips: every other human, done or not.
            s_out turn = out.Add_List("players_turn");
            const bool network = MOX::game_type == 2 || MOX::game_type == 3;
            const uint8_t asking_mask = network ? NETMOX::Humans_Requesting_Diplomacy() : 0;
            for (int16_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
                if (p == MOX::PLAYER_NUM) {
                    continue;
                }
                const bool is_done = MOX::game_type == 1 ? MULTPLAY::Hotseat_Player_Status(p) == 1
                    : network ? NETMOX::net.players_hit_next_turn[p] != 0 : false;
                if (is_done) {
                    person(done, p);
                }
                if ((MOX::game_type == 1 || network) && MOX::player[p].objectives == PLAYER_OBJECTIVE_HUMAN && MOX::player[p].eliminated == 0) {
                    s_out item = turn.Append_Object();
                    item.Int("player", p);
                    item.Str("name", Utf8(MOX::player[p].name, sizeof(MOX::player[p].name)));
                    item.Str("race", Utf8(MOX::player[p].race_name, sizeof(MOX::player[p].race_name)));
                    item.Int("color", MOX::player[p].color);
                    item.Bool("done", is_done);
                }
                if ((asking_mask >> p) & 1) {
                    person(asking, p);
                }
            }
            // WP3.3d: what the legacy galaxy's side bar shows (MAINSCR::Draw_Main_Screen_Summaries,
            // mainscr_main.cpp): income after costs, freighters spare, the research box, and the
            // rates the tax popup offers (MAINPUPS::Add_Tax_Rate_Fields).
            out.Int("surplus_bc", player.surplus_bc);
            out.Int("surplus_freighters", player.surplus_freighters);
            s_out rates = out.Add_List("tax_rates");
            for (int i = 0; i < k_tax_rate_count; ++i) {
                rates.Append_Int(i * 10);
            }
            Research_Box(player, out.Add_Object("research"));
        }

        // set_tax_rate {rate}: the tax popup (MAINSCR::Tax_Rate_Popup, MAINPUPS::Evaluate_Tax_Rate_Input):
        // the rate, then the player's colonies recomputed, as the popup and the galaxy after it do.
        void Set_Tax_Rate(int16_t, const s_args& args, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            int64_t rate = -1;
            if (!args.Int("rate", &rate) || rate < 0 || rate > (k_tax_rate_count - 1) * 10 || rate % 10 != 0) {
                out.Fail("bad_args", "rate: 0, 10, 20, 30, 40 or 50");
                return;
            }
            MOX::player[MOX::PLAYER_NUM].tax_rate = (uint8_t)rate;
            COLCALC::Do_Player_Colony_Calculations(MOX::PLAYER_NUM);
            out.Int("tax_rate", rate);
        }

        void Query_Command_Points(int16_t, const s_args&, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            s_player& player = MOX::player[MOX::PLAYER_NUM];
            // The legacy screen's own call (COLCALC::Show_Command_Points). It also recomputes the
            // player's command point and maintenance totals, which is harmless while they are
            // current (the read-only guard checks); a pure form is a follow-up (native-bridge.md).
            char text[3000];
            STRBUILD::s_builder builder = STRBUILD::Init(text, sizeof(text));
            COLCALC::Compute_Player_Maintenance(&player, &builder);
            out.Str("title", Utf8(COLCALC::command_summary_msg, 200));
            out.Str("text", Utf8(text, sizeof(text)));
            out.Int("command_points", player.command_points);
            out.Int("command_points_used", player.command_points_used);
        }

        // The player's ships, optionally only those at one star (by its x,y, as the Fleets screen
        // groups them). Ids are what scrap_ships takes.
        void Query_Ships(int16_t, const s_args& args, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            int64_t star = -1;
            if (args.Has("star") && (!args.Int("star", &star) || star < 0 || star >= MOX::NUM_STARS)) {
                out.Fail("bad_args", "star: a star id");
                return;
            }
            s_out list = out.Add_List("ships");
            for (int16_t i = 0; i < MOX::NUM_SHIPS; ++i) {
                s_ship_data& ship = MOX::ship[i];
                if (!Ship_Alive(i) || ship.owner != MOX::PLAYER_NUM) {
                    continue;
                }
                const int16_t at = HAROLD::XY_To_Star_Id(ship.x, ship.y);
                if (star >= 0 && at != star) {
                    continue;
                }
                s_out item = list.Append_Object();
                item.Int("id", i);
                item.Str("name", Utf8(ship.d.name, sizeof(ship.d.name)));
                item.Int("status", ship.status);
                item.Int("star", at);
                item.Int("x", ship.x);
                item.Int("y", ship.y);
                item.Int("officer", ship.officer_index);
                item.Bool("captured", ship.d.previous_owner != ship.owner);
                item.Int("scrap_value", maintain::Ship_Scrap_Value(&ship));
            }
        }

        std::vector<s_entry>& Mutable_Table() {
            static std::vector<s_entry> table = {
                {"end_turn", e_kind::command, Screen_Bit(SCREEN_MAIN), 0, "", End_Turn},
                {"open", e_kind::command, ANY_SCREEN, 0, "screen: SCREEN_* number", Open},
                {"close", e_kind::command, ANY_SCREEN, 0, "", Close},
                {"play_sound", e_kind::command, ANY_SCREEN, 0, "sound: game sound number (default 0x28, the click)", Play_Sound},
                {"stop_sound", e_kind::command, ANY_SCREEN, 0, "handle: from play_sound", Stop_Sound},
                {"leave_game", e_kind::command, Screen_Bit(SCREEN_MAIN), 0, "to: main_menu (new game) | title | desktop (asks first)", Leave_Game},
                {"scrap_ships", e_kind::command, ANY_SCREEN, 0, "ships: [ship id] (one place)", Scrap_Ships},
                {"set_tax_rate", e_kind::command, Screen_Bit(SCREEN_MAIN), 0, "rate: 0..50 in tens", Set_Tax_Rate},
                {"empire", e_kind::query, ANY_SCREEN, 3, "", Query_Empire},
                {"command_points", e_kind::query, ANY_SCREEN, 1, "", Query_Command_Points},
                {"ships", e_kind::query, ANY_SCREEN, 1, "star: star id (optional)", Query_Ships},
            };
            static const bool galaxy_added = (internal::Add_Galaxy_Entries(&table), internal::Add_Fleet_Entries(&table), internal::Add_Colony_Entries(&table), internal::Add_Planet_Entries(&table), internal::Add_Fleet_Panel_Entries(&table), internal::Add_Empire_Panel_Entries(&table), internal::Add_Info_Entries(&table), internal::Add_Design_Entries(&table), internal::Add_Save_Entries(&table), internal::Add_Preview_Entries(&table), internal::Add_Todo_Entries(&table), internal::Add_Lobby_Entries(&table), internal::Add_Multiplayer_Entries(&table), internal::Add_Hotseat_Entries(&table), true);
            (void)galaxy_added;
            return table;
        }

        const s_entry* Find(const std::string& name, e_kind kind) {
            for (const s_entry& entry : Mutable_Table()) {
                if (entry.kind == kind && name == entry.name) {
                    return &entry;
                }
            }
            return nullptr;
        }

        // ---- Read-only guard ----

        int s_guard = -1; // -1 not decided
        uint64_t s_violations = 0;
        uint64_t (*s_probe_for_test)() = nullptr;

        struct s_probe {
            uint64_t hash = 0;
            uint32_t seed = 0;
            uint64_t draws = 0;
            bool operator==(const s_probe& other) const {
                return hash == other.hash && seed == other.seed && draws == other.draws;
            }
        };

        s_probe Probe() {
            s_probe probe;
            if (s_probe_for_test != nullptr) {
                probe.hash = s_probe_for_test();
                return probe;
            }
            if (MOX::player == nullptr) {
                return probe; // nothing loaded: nothing to write
            }
            std::string error;
            probe.hash = rules_trace::State_Hash(&error);
            probe.seed = game_random::Get_Random_Seed();
            probe.draws = rng_trace::g_calls;
            return probe;
        }

        // Runs one entry and returns the result text.
        std::string Execute(const s_entry& entry, int16_t screen, uint64_t id, yyjson_val* root, bool with_id) {
            yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
            yyjson_mut_val* result = yyjson_mut_obj(doc);
            yyjson_mut_doc_set_root(doc, result);
            if (with_id) {
                yyjson_mut_obj_add_uint(doc, result, "id", id);
            }
            s_out out(doc, result);
            const s_args args(root);
            if ((entry.screens & Screen_Bit(screen)) == 0 && entry.screens != ANY_SCREEN) {
                out.Fail("wrong_screen", std::string(entry.name) + " can't run on screen " + std::to_string(screen));
            } else if (entry.kind == e_kind::query && Guard_Enabled()) {
                const s_probe before = Probe();
                entry.run(screen, args, out);
                if (!(Probe() == before)) {
                    ++s_violations;
                    SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "commands: query '%s' changed the game state", entry.name);
                    out.Fail("query_wrote_state", std::string("query ") + entry.name + " changed the game state");
                }
            } else {
                entry.run(screen, args, out);
            }
            if (entry.kind == e_kind::query && !out.Failed()) {
                out.Int("version", entry.version);
            }
            yyjson_mut_obj_add_bool(doc, result, "ok", !out.Failed());
            size_t length = 0;
            char* text = yyjson_mut_write(doc, 0, &length);
            std::string json = text != nullptr ? std::string(text, length) : std::string("{}");
            free(text);
            yyjson_mut_doc_free(doc);
            return json;
        }

        std::string Error(uint64_t id, const char* code, const std::string& message) {
            yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
            yyjson_mut_val* result = yyjson_mut_obj(doc);
            yyjson_mut_doc_set_root(doc, result);
            yyjson_mut_obj_add_uint(doc, result, "id", id);
            yyjson_mut_obj_add_bool(doc, result, "ok", false);
            yyjson_mut_obj_add_str(doc, result, "error", code);
            yyjson_mut_obj_add_strncpy(doc, result, "message", message.data(), message.size());
            size_t length = 0;
            char* text = yyjson_mut_write(doc, 0, &length);
            std::string json = text != nullptr ? std::string(text, length) : std::string("{}");
            free(text);
            yyjson_mut_doc_free(doc);
            return json;
        }
    } // namespace

    std::string Run(int16_t screen, uint64_t id, const std::string& json) {
        yyjson_doc* doc = yyjson_read(json.data(), json.size(), 0);
        yyjson_val* root = doc != nullptr ? yyjson_doc_get_root(doc) : nullptr;
        if (!yyjson_is_obj(root)) {
            yyjson_doc_free(doc);
            return Error(id, "bad_json", "not a JSON object");
        }
        const char* verb_text = yyjson_get_str(yyjson_obj_get(root, "verb"));
        const std::string verb = verb_text != nullptr ? verb_text : "";
        std::string result;
        if (verb == "query") {
            const char* what = yyjson_get_str(yyjson_obj_get(root, "what"));
            const s_entry* entry = Find(what != nullptr ? what : "", e_kind::query);
            result = entry != nullptr ? Execute(*entry, screen, id, root, true)
                                      : Error(id, "unknown_query", std::string("no query '") + (what ? what : "") + "'");
        } else {
            const s_entry* entry = Find(verb, e_kind::command);
            result = entry != nullptr ? Execute(*entry, screen, id, root, true)
                                      : Error(id, "unknown_verb", "no command '" + verb + "'");
        }
        yyjson_doc_free(doc);
        return result;
    }

    std::string Run_Query(int16_t screen, const std::string& what) {
        const s_entry* entry = Find(what, e_kind::query);
        if (entry == nullptr) {
            return {};
        }
        yyjson_doc* doc = yyjson_read("{}", 2, 0);
        std::string result = Execute(*entry, screen, 0, yyjson_doc_get_root(doc), false);
        yyjson_doc_free(doc);
        return result;
    }

    std::string Run_Query(int16_t screen, const std::string& what, const std::string& args_json) {
        const s_entry* entry = Find(what, e_kind::query);
        if (entry == nullptr) {
            return {};
        }
        yyjson_doc* doc = yyjson_read(args_json.data(), args_json.size(), 0);
        if (doc == nullptr || !yyjson_is_obj(yyjson_doc_get_root(doc))) {
            yyjson_doc_free(doc);
            return Run_Query(screen, what);
        }
        std::string result = Execute(*entry, screen, 0, yyjson_doc_get_root(doc), false);
        yyjson_doc_free(doc);
        return result;
    }

    const std::vector<s_entry>& Table() {
        return Mutable_Table();
    }

    bool Guard_Enabled() {
        if (s_guard < 0) {
#if defined(NDEBUG)
            const char* value = antares::Get_Env("QUERY_GUARD");
            s_guard = value != nullptr && value[0] != '\0' && strcmp(value, "0") != 0 ? 1 : 0;
#else
            s_guard = 1;
#endif
        }
        return s_guard == 1;
    }

    uint64_t Guard_Violations() {
        return s_violations;
    }

    void Set_Guard_For_Test(bool on) {
        s_guard = on ? 1 : 0;
    }

    void Set_State_Probe_For_Test(uint64_t (*probe)()) {
        s_probe_for_test = probe;
    }

    void Register_For_Test(const s_entry& entry) {
        std::vector<s_entry>& table = Mutable_Table();
        for (s_entry& existing : table) {
            if (existing.kind == entry.kind && strcmp(existing.name, entry.name) == 0) {
                existing = entry;
                return;
            }
        }
        table.push_back(entry);
    }

} // namespace antares::commands
