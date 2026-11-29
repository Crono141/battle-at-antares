#include "pch.h"

#include "antares/commands_internal.h"
#include "antares/hotseat.h"
#include "antares/identity.h"

#include <algorithm>
#include <cctype>

#include <string>

// WP6.4 (D32): the hotseat player switch (SCREEN_HOTSEAT_SELECT_PLAYER, multplay.cpp
// Hotseat_Select_Player) as a native view. Entry does what the legacy screen does before it asks
// (Hotseat_Set_Next_Player_Status: one live human left turns the game into single player and
// picks them; everyone done goes to the turn); `hotseat_select` does what a pick does.

namespace antares::hotseat {
    namespace {
        bool Live_Human(int16_t player) {
            return MOX::player[player].objectives == PLAYER_OBJECTIVE_HUMAN && MOX::player[player].eliminated == 0;
        }

        // The end of Hotseat_Select_Player once a player is picked (or none: the turn).
        void Finish(int16_t picked) {
            if (picked >= 0) {
                MULTPLAY::Restore_Hotseat_Map_Info();
                MOX::PLAYER_NUM = picked;
                MOX::current_screen = SCREEN_REPORTS;
                MOX::return_screen = SCREEN_HOTSEAT_SELECT_PLAYER;
                MULTPLAY::Restore_Hotseat_Map_Info();
                const int16_t home_planet = MOX::player[MOX::PLAYER_NUM].home_planet_id;
                const s_star_data& star = MOX::star[MOX::planet[home_planet].star_index];
                MAINSCR::Center_Map(star.x, star.y);
            } else {
                MOX::current_screen = SCREEN_MAIN_NEXT_TURN;
                MOX::return_screen = SCREEN_HOTSEAT_SELECT_PLAYER;
            }
            if (REPORT::Must_Display_Reports(MOX::PLAYER_NUM)) {
                MAINSCR::Update_Ship_Icons_In_Between_Turns();
                MOX::stardate_at_beg_of_turn = MOX::stardate;
                MAINSCR::Fade_Into_Main_Screen();
            }
        }
    } // namespace

    int8_t Player_Status(int16_t player) {
        // Hotseat_Player_Status: 2 waiting for their turn, 1 done, 0 not a live human.
        if (player < 0 || player >= MOX::NUM_PLAYERS || !Live_Human(player)) {
            return 0;
        }
        return MOX::player[player].player_done_flags == 0 ? 2 : 1;
    }

    void Enter() {
        int16_t humans = 0;
        int16_t done = 0;
        int16_t last_human = -1;
        for (int16_t i = 0; i < MOX::NUM_PLAYERS && i < MAX_PLAYERS; ++i) {
            if (Live_Human(i)) {
                ++humans;
                last_human = i;
                if (MOX::player[i].player_done_flags != 0) {
                    ++done;
                }
            }
        }
        if (humans == 1) {
            MOX::game_type = 0; // one human left: the game goes on as single player
            Finish(last_human);
        } else if (humans == done) {
            Finish(-1);
        }
    }

    void Finish_Pick(int16_t player) {
        Finish(player);
    }

    bool Battle_Native() {
        const auto human = [](int16_t p) {
            return p >= 0 && p < MAX_PLAYERS && MOX::player[p].objectives == PLAYER_OBJECTIVE_HUMAN;
        };
        // Any battle with a human side: the view follows the human whose ship acts
        // (combat_native.cpp View_Player), as the legacy battle takes either human's input.
        return human(MOX::combat_attacker_player) || human(MOX::combat_defender_player);
    }
} // namespace antares::hotseat

namespace antares::commands::internal {
    namespace {
        void Query_Hotseat_Players(int16_t, const s_args&, s_out& out) {
            if (!Have_Game(out)) {
                return;
            }
            out.Int("stardate", (int64_t)MOX::stardate);
            s_out list = out.Add_List("players");
            for (int16_t i = 0; i < MOX::NUM_PLAYERS && i < MAX_PLAYERS; ++i) {
                const int8_t status = hotseat::Player_Status(i);
                if (status == 0) {
                    continue;
                }
                const s_player& player = MOX::player[i];
                s_out row = list.Append_Object();
                row.Int("player", i);
                row.Str("name", Utf8(player.name, sizeof(player.name)));
                row.Str("race", Utf8(player.race_name, sizeof(player.race_name)));
                row.Int("race_id", player.race);
                row.Int("color", player.color);
                row.Int("score", SCORE::Player_Score(i));
                row.Bool("done", status == 1);
            }
        }

        void Hotseat_Select(int16_t, const s_args& args, s_out& out) {
            int64_t player = -1;
            if (!args.Int("player", &player) || hotseat::Player_Status((int16_t)player) != 2) {
                out.Fail("bad_args", "player: a human whose turn hasn't been played yet");
                return;
            }
            MAINSCR2::force_main_screen_fade = 1; // as a pick in the legacy screen
            hotseat::Finish_Pick((int16_t)player);
            out.Bool("done", true);
        }
    } // namespace

    namespace {
        // A developer verb for tests (ANTARES_DEV=1 only): the loaded game becomes a hotseat game,
        // and the owners of the colonies at `star` become human players beside the current one,
        // so a save's battle can be fought between two humans at one machine.
        void Dev_Hotseat(int16_t, const s_args& args, s_out& out) {
            if (antares::Get_Env("DEV") == nullptr) {
                out.Fail("refused", "dev_hotseat needs ANTARES_DEV=1");
                return;
            }
            if (!Have_Game(out)) {
                return;
            }
            std::string name;
            args.Str("star", &name);
            const auto lower = [](std::string text) {
                std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return (char)std::tolower(c); });
                return text;
            };
            int16_t star = -1;
            for (int16_t s = 0; s < MOX::NUM_STARS; ++s) {
                if (lower(Utf8(MOX::star[s].name, sizeof(MOX::star[s].name))) == lower(name)) {
                    star = s;
                }
            }
            if (star < 0) {
                out.Fail("bad_args", "star: a star's name");
                return;
            }
            s_out made = out.Add_List("made_human");
            for (int16_t c = 0; c < MOX::NUM_COLONIES; ++c) {
                const s_colony& colony = MOX::colony[c];
                const int16_t owner = colony.owner;
                if (owner < 0 || owner >= MAX_PLAYERS || owner == MOX::PLAYER_NUM || colony.planet < 0 ||
                    MOX::planet[colony.planet].star_index != star || MOX::player[owner].objectives == PLAYER_OBJECTIVE_HUMAN) {
                    continue;
                }
                MOX::player[owner].objectives = PLAYER_OBJECTIVE_HUMAN;
                made.Append_Int(owner);
            }
            MOX::game_type = 1;
            for (int16_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
                MOX::player[p].player_done_flags = 0;
            }
        }
    } // namespace

    void Add_Hotseat_Entries(std::vector<s_entry>* table) {
        table->push_back({"dev_hotseat", e_kind::command, Screen_Bit(SCREEN_MAIN), 0,
            "star: the colonies' owners there become human, the game hotseat (ANTARES_DEV=1; tests)", Dev_Hotseat});
        table->push_back({"hotseat_players", e_kind::query, ANY_SCREEN, 1, "", Query_Hotseat_Players});
        table->push_back({"hotseat_select", e_kind::command, Screen_Bit(SCREEN_HOTSEAT_SELECT_PLAYER), 0,
            "player: the human whose turn it is to play", Hotseat_Select});
    }
} // namespace antares::commands::internal
