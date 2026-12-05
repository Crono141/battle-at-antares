#include "pch.h"

#include "antares/commands_internal.h"
#include "antares/identity.h"
#include "antares/lobby.h"
#include "antares/native.h"
#include "antares/net_chat.h"

#include <string>

// WP6.1b (D31): the Multiplayer setup screen (multplay.cpp, Multi_Player_Screen) as a native view
// in the lobby, and its multiplayer Load list (Load_Multi_Player_Game_Screen). Each command does
// what the legacy screen does once the player has chosen. The host and join flows that follow
// (SCREEN_START_NET, SCREEN_JOIN_NET, SCREEN_LOAD_NET, SCREEN_HOTSEAT) stay legacy for now.

namespace antares::lobby {
    // Set_Multi_Player_Game_Type (multplay_fields.cpp) without the legacy screen's buttons: the
    // saved connection (settings.multi_player_game_type) decides the game type. 2 and 3 are the
    // router ("Online", game type 3), 4 hotseat (1), anything else the LAN (2, LAN discovery).
    void Apply_Multiplayer_Connection() {
        const uint8_t type = MOX::settings.multi_player_game_type;
        if (type == 2 || type == 3) {
            MOX::settings.multi_player_game_type = 2;
            MOX::game_type = 3;
            NETMOX::net.mode = 1;
        } else if (type == 4) {
            MOX::game_type = 1;
        } else {
            MOX::game_type = 2;
            NETMOX::net.mode = 0;
        }
    }
} // namespace antares::lobby

namespace antares::commands::internal {
    namespace {
        const char* Connection_Name() {
            const uint8_t type = MOX::settings.multi_player_game_type;
            return type == 4 ? "hotseat" : (type == 2 || type == 3) ? "online" : "lan";
        }

        bool Set_Connection(const std::string& connection, s_out& out) {
            if (connection == "lan") {
                MOX::settings.multi_player_game_type = 1;
            } else if (connection == "online") {
                MOX::settings.multi_player_game_type = 2;
            } else if (connection == "hotseat") {
                MOX::settings.multi_player_game_type = 4;
            } else {
                out.Fail("bad_args", "connection: lan | online | hotseat");
                return false;
            }
            lobby::Apply_Multiplayer_Connection();
            return true;
        }

        bool Router_Configured() {
            return MULTPLAY::router_endpoint[0] != '\0';
        }

        // The legacy input fields take printable ASCII up to the buffer's size (8 characters).
        bool Net_Name_Arg(const s_args& args, std::string* name, s_out& out) {
            std::string text;
            args.Str("name", &text);
            name->clear();
            for (const char c : text) {
                if (c >= 0x20 && c < 0x7F && name->size() + 1 < sizeof(MOX::settings.net_game_name)) {
                    name->push_back(c);
                }
            }
            while (!name->empty() && name->back() == ' ') {
                name->pop_back();
            }
            if (name->empty()) {
                out.Fail("bad_args", "name: the network game's name (1-8 characters)");
                return false;
            }
            return true;
        }

        void Set_Net_Game_Name(const std::string& name) {
            strlcpy(MOX::settings.net_game_name, name.c_str(), sizeof(MOX::settings.net_game_name));
            strlcpy(NETMOX::net.cur_game_name, name.c_str(), sizeof(NETMOX::net.cur_game_name));
        }

        // As Multi_Player_Screen's Start: an empty network name becomes "Moo II " and a letter.
        void Ensure_Net_Game_Name() {
            if (MOX::settings.net_game_name[0] == '\0') {
                memcpy(MOX::settings.net_game_name, "Moo II ", sizeof("Moo II "));
                MOX::settings.net_game_name[6] = (char)('a' + ((int32_t)clock() % 26));
            }
        }

        void Query_Mp_Setup(int16_t, const s_args&, s_out& out) {
            out.Str("connection", Connection_Name());
            out.Int("game_type", MOX::game_type);
            out.Bool("router_configured", Router_Configured());
            out.Str("router", MULTPLAY::router_endpoint);
            out.Str("net_game_name", Utf8(MOX::settings.net_game_name, sizeof(MOX::settings.net_game_name)));
            int8_t types[10] = {};
            out.Bool("has_saves", MULTPLAY::Do_Get_Valid_MP_Save_Games(types) != 0);
        }

        // Multi_Player_Screen's buttons. "connection" (lan | online | hotseat) may come with any
        // action, or alone with "select"; the legacy screen saves the settings on every way out.
        void Mp_Choose(int16_t, const s_args& args, s_out& out) {
            std::string connection;
            if (args.Str("connection", &connection) && !Set_Connection(connection, out)) {
                return;
            }
            std::string action;
            args.Str("action", &action);
            if (action.empty() || action == "select") {
                FILEDEF::Save_Game_Settings();
                out.Str("connection", Connection_Name());
                return;
            }
            const bool online = MOX::game_type == 3;
            if ((action == "start" || action == "join") && online && !Router_Configured()) {
                // The legacy flow fails later, in Do_Net_Init, with this text (netcode.cpp).
                out.Fail("refused", "Online play requires a router. Add interface router = \"host[:port]\"; to data/antares.cfg.");
                return;
            }
            if (action == "start") {
                if (MOX::game_type != 1) {
                    Ensure_Net_Game_Name();
                }
                MOX::current_screen = SCREEN_NEW_GAME;
                MOX::return_screen = SCREEN_MULTI_PLAYER;
            } else if (action == "join") {
                if (MOX::game_type == 1) {
                    out.Fail("refused", "Hotseat games are played on this computer: start or load one.");
                    return;
                }
                MOX::current_screen = SCREEN_JOIN_NET;
            } else if (action == "cancel") {
                MOX::current_screen = SCREEN_MAIN_MENU;
            } else {
                out.Fail("bad_args", "action: select | start | join | cancel (load: mp_load)");
                return;
            }
            FILEDEF::Save_Game_Settings();
            out.Bool("done", true);
        }

        // Load_Multi_Player_Game_Screen's click on a slot. A network load first asks for the
        // session's name (Change_MP_Game_Name); here it comes as "name".
        void Mp_Load(int16_t, const s_args& args, s_out& out) {
            int64_t slot = -1;
            if (!args.Int("slot", &slot) || slot < 0 || slot > 9) {
                out.Fail("bad_args", "slot: 0-9");
                return;
            }
            const uint8_t type = FILEDEF::Get_Game_Type_From_Saved_Game((int16_t)slot);
            if (type < 1 || type > 3) {
                char text[120];
                snprintf(text, sizeof(text), HAROLD::H_Message(0xFD), (int)slot + 1); // "not a valid multiplayer save"
                out.Fail("refused", Utf8(text, sizeof(text)));
                return;
            }
            const bool network = MOX::game_type == 2 || MOX::game_type == 3;
            if (MOX::game_type == 3 && !Router_Configured()) {
                out.Fail("refused", "Online play requires a router. Add interface router = \"host[:port]\"; to data/antares.cfg.");
                return;
            }
            if (network) {
                std::string name;
                if (!Net_Name_Arg(args, &name, out)) {
                    return;
                }
                Set_Net_Game_Name(name);
            }
            FILEDEF::Save_Game_Settings();
            const uint8_t chosen_type = MOX::game_type;
            if (FILEDEF::Load_Game((int16_t)slot) == 0) {
                MOX::game_type = chosen_type;
                MOX::current_screen = SCREEN_MULTI_PLAYER;
                char text[120];
                snprintf(text, sizeof(text), HAROLD::H_Message(184), (int)slot + 1); // "could not load"
                out.Fail("failed", Utf8(text, sizeof(text)));
                return;
            }
            // The connection chosen here wins over the save's, and nobody is connected yet.
            MOX::game_type = chosen_type;
            for (int i = 0; i < MOX::NUM_PLAYERS; ++i) {
                MOX::player[i].network_player_id = -1;
            }
            MOX::current_screen = MOX::game_type == 1 ? SCREEN_HOTSEAT_SELECT_PLAYER : SCREEN_LOAD_NET;
            out.Bool("loaded", true);
        }
    } // namespace

    // The new game's multiplayer Accept (newgame.cpp): hotseat goes on to the players' race picks,
    // a network game to hosting (SCREEN_START_NET), where players join and pick races.
    void Finish_Multiplayer_New_Game(const std::string& net_game_name) {
        if (MOX::game_type == 2 || MOX::game_type == 3) {
            if (!net_game_name.empty()) {
                Set_Net_Game_Name(net_game_name);
            } else {
                Ensure_Net_Game_Name();
                strlcpy(NETMOX::net.cur_game_name, MOX::settings.net_game_name, sizeof(NETMOX::net.cur_game_name));
            }
            MOX::current_screen = SCREEN_START_NET;
        } else {
            MOX::current_screen = SCREEN_HOTSEAT;
        }
    }

    bool Multiplayer_Net_Name(const s_args& args, std::string* name, s_out& out) {
        std::string text;
        if (!args.Str("name", &text) || text.empty()) {
            name->clear();
            return true; // optional: the saved name, or the legacy default
        }
        return Net_Name_Arg(args, name, out);
    }

    namespace {
        // WP6.5: a chat line from the native next-turn wait, sent as the legacy chat box does
        // (Chat_Box_Input_Loop: CHAT::Send_Chat_Msg to every human).
        void Net_Chat(int16_t, const s_args& args, s_out& out) {
            std::string text;
            args.Str("text", &text);
            std::string clean;
            for (const char c : text) {
                if (c >= 0x20 && c < 0x7F && clean.size() < 80) {
                    clean.push_back(c);
                }
            }
            if (clean.empty()) {
                out.Fail("bad_args", "text: the chat line (printable, up to 80 characters)");
                return;
            }
            int64_t conv = 0;
            args.Int("conv", &conv); // WP6.13: a conversation's (0, or none: the global channel)
            if (conv != 0) {
                if (!net_chat::Say((uint32_t)conv, clean)) {
                    out.Fail("refused", "conv: not a conversation of this player's");
                    return;
                }
                out.Bool("sent", true);
                return;
            }
            if (!net_chat::Say(0, clean)) {
                out.Fail("refused", "not in a network game");
                return;
            }
            out.Bool("sent", true);
        }

        // WP6.13: conversations. A new one with `players` (a bit per player), an invitation, the
        // meeting conversation of this player and another.
        void Conv_Start(int16_t, const s_args& args, s_out& out) {
            int64_t players = 0;
            args.Int("players", &players);
            const uint32_t id = net_chat::Start((uint8_t)(players & 0xFF));
            if (id == 0) {
                out.Fail("refused", "players: a bit per player; none of them is a playing human (or not a network game)");
                return;
            }
            out.Int("conv", (int64_t)id);
        }

        void Conv_Invite(int16_t, const s_args& args, s_out& out) {
            int64_t conv = 0;
            int64_t player = -1;
            args.Int("conv", &conv);
            args.Int("player", &player);
            if (!net_chat::Invite((uint32_t)conv, (int32_t)player)) {
                out.Fail("refused", "conv: a started conversation of this player's; player: a playing human");
                return;
            }
            out.Bool("invited", true);
        }

        void Conv_Pair(int16_t, const s_args& args, s_out& out) {
            int64_t player = -1;
            args.Int("player", &player);
            const uint32_t id = net_chat::Pair((int32_t)player);
            if (id == 0) {
                out.Fail("refused", "player: another playing human (network games)");
                return;
            }
            out.Int("conv", (int64_t)id);
        }

        // Tests (ANTARES_DEV=1): an audience request from another human arrives, as the network's
        // NET_PACKET_REQUEST_HUMAN_DIPLOMACY sets it (mainscr_network.cpp). The native galaxy then
        // hands over to the legacy galaxy, whose reply box answers it (Check_For_Diplomacy_Request).
        void Dev_Audience_Request(int16_t, const s_args& args, s_out& out) {
            if (antares::Get_Env("DEV") == nullptr) {
                out.Fail("refused", "dev_audience_request needs ANTARES_DEV=1");
                return;
            }
            int64_t p = -1;
            if (!args.Int("player", &p) || p < 0 || p >= MOX::NUM_PLAYERS || p == MOX::PLAYER_NUM ||
                (MOX::game_type != 2 && MOX::game_type != 3)) {
                out.Fail("bad_args", "player: another player (network games)");
                return;
            }
            const uint8_t mask = (uint8_t)(1u << p);
            NETMOX::net.players_active_mask |= mask;
            NETMOX::net.human_diplomacy_request_mask |= mask;
            out.Int("player", p);
        }

        // WP6.7: Chat and Good-bye while the other human talks (network diplomacy's listen mode;
        // DIP_SCRN::Diplomacy_Listen_Mode sends them on its next pass).
        void Dip_Listen(int16_t, const s_args& args, s_out& out) {
            std::string action;
            args.Str("action", &action);
            std::string text;
            args.Str("text", &text);
            std::string clean;
            for (const char c : text) {
                if (c >= 0x20 && c < 0x7F && clean.size() < 80) {
                    clean.push_back(c);
                }
            }
            if (action != "goodbye" && !(action == "chat" && !clean.empty())) {
                out.Fail("bad_args", "action: goodbye | chat (with text)");
                return;
            }
            if (!DIP_SCRN::Native_Listen_Request(action == "goodbye", action == "chat" ? clean : std::string())) {
                out.Fail("refused", "no network audience is listening");
                return;
            }
            out.Bool("queued", true);
        }
    } // namespace

    void Add_Multiplayer_Entries(std::vector<s_entry>* table) {
        table->push_back({"net_chat", e_kind::command, ANY_SCREEN, 0,
            "text: a chat line to the other players (anywhere in a network game); conv: a conversation's (WP6.13)", Net_Chat});
        table->push_back({"conv_start", e_kind::command, ANY_SCREEN, 0, "players: a bit per player: a new chat conversation (WP6.13)", Conv_Start});
        table->push_back({"conv_invite", e_kind::command, ANY_SCREEN, 0, "conv, player: invite a human to a conversation (WP6.13)", Conv_Invite});
        table->push_back({"conv_pair", e_kind::command, ANY_SCREEN, 0, "player: the conversation of this leader and that one (a meeting's; WP6.13)", Conv_Pair});
        table->push_back({"chat_log", e_kind::query, ANY_SCREEN, 1, "", [](int16_t, const s_args&, s_out& out) {
                              // The session's chat (net_chat.cpp), as the "chat" snapshot carries it.
                              out.Str("json", net_chat::Json());
                          }});
        table->push_back({"dev_audience_request", e_kind::command, Screen_Bit(SCREEN_MAIN), 0,
            "player: an audience request from that human arrives (ANTARES_DEV=1; tests)", Dev_Audience_Request});
        // Play-test item 57 (owner, 2026-12-04: "There should be a game menu in the waiting room
        // that you can at least quit the game from"): leave the session from the next-turn wait.
        // The frontend asks first. It leaves as a lost connection does (Screen_Control's handler:
        // the session closed, the title), with no packet of its own, so the others, Redone
        // players included, see an ordinary disconnect and are asked whether to go on with the AI.
        // No save: the turn is in flight.
        table->push_back({"net_leave", e_kind::command, Screen_Bit(SCREEN_NET_NEXT_TURN), 0,
            "leave the network game from the next-turn wait (the frontend asks first; item 57)", [](int16_t, const s_args&, s_out&) {
                SDL_Log("net_leave: leaving the network game from the next-turn wait");
                netcode::Net_Uninit();
                throw netcode::session_lost{netcode::e_session_end_reason::local_save};
            }});
        table->push_back({"net_setup_start", e_kind::command, ANY_SCREEN, 0,
            "the host's START NET GAME while players join (WP6.8)", [](int16_t, const s_args&, s_out& out) {
                antares::native::Net_Setup_Request_Start();
                out.Bool("queued", true);
            }});
        table->push_back({"net_setup_choose", e_kind::command, ANY_SCREEN, 0,
            "action: join (index: the game's) | player (index: the empire) | begin | cancel: the join list, a loaded game's empires (WP6.8)", [](int16_t, const s_args& args, s_out& out) {
                std::string action;
                args.Str("action", &action);
                int64_t index = -1;
                args.Int("index", &index);
                if (action != "join" && action != "cancel" && action != "player" && action != "begin" && action != "add") {
                    out.Fail("bad_args", "action: join | player (index) | begin | cancel");
                    return;
                }
                antares::native::Net_Setup_Request_Action(action, (int32_t)index);
                out.Bool("queued", true);
            }});
        table->push_back({"dip_listen", e_kind::command, ANY_SCREEN, 0,
            "action: goodbye | chat; text (chat): while the other human talks in a network audience", Dip_Listen});
        // Play-test items 33-34 (2026-11-30): the audience's chat both ways, for the native scene
        // to show in every part of the session ("json": {"seq", "active", "lines"}).
        table->push_back({"dip_chat", e_kind::query, ANY_SCREEN, 1, "", [](int16_t, const s_args&, s_out& out) {
                              out.Str("json", DIP_SCRN::Session_Chat_Json());
                          }});
        table->push_back({"mp_setup", e_kind::query, ANY_SCREEN, 1, "", Query_Mp_Setup});
        table->push_back({"mp_choose", e_kind::command, Screen_Bit(SCREEN_MULTI_PLAYER), 0,
            "connection: lan | online | hotseat (optional); action: select | start | join | cancel", Mp_Choose});
        table->push_back({"mp_load", e_kind::command, Screen_Bit(SCREEN_MULTI_PLAYER), 0,
            "slot: 0-9 (a multiplayer save); name: the network game's name (LAN and Online)", Mp_Load});
    }
} // namespace antares::commands::internal
