#include "pch.h"
#include "antares/net_status.h"

#include "antares/native.h"
#include "antares/net_chat.h"

#include "antares/commands.h"
#include "antares/commands_internal.h"
#include "antares/host.h"
#include "antares/input_trace.h"
#include "antares/lobby.h"
#include "antares/hotseat.h"
#include "config/text_encoding.h"
#include "miniz.h"
#include "yyjson.h"
#include "game/user_paths.h"

#include <algorithm>
#include <atomic>
#include <deque>
#include <mutex>

namespace antares::native {
    namespace {
        // WP6.4/6.5 (D32): the game types the native galaxy runs: single player, hotseat and
        // network games.
        bool Galaxy_Game_Type() {
            return MOX::game_type >= 0 && MOX::game_type <= 3;
        }

        // WP6.5: in a network game another player asking for an audience is answered on the legacy
        // galaxy (Main_Screen's Check_For_Diplomacy_Request, then the legacy diplomacy screen)
        // until network diplomacy is native (WP6.7): the native galaxy steps aside meanwhile.
        bool Network_Request_Pending() {
            // The mask itself: NETMOX::Human_Requesting_Diplomacy() takes the request off the queue
            // and draws a rules random number, so calling it here every tick swallowed the request
            // before the legacy galaxy could answer it (found 2026-11-29, WP6.5 audience test).
            return (MOX::game_type == 2 || MOX::game_type == 3) && NETMOX::net.human_diplomacy_request_mask != 0;
        }

        std::atomic<uint64_t> s_claimed_screens{0}; // bit n: SCREEN_* n
        std::atomic<uint32_t> s_claimed_kinds{0};   // bits: e_request_kind
        std::atomic<bool> s_control_attached{false};
        std::atomic<int16_t> s_native_screen{-1};
        std::atomic<uint64_t> s_native_visit{0};
        std::atomic<uint64_t> s_leave_frame{0};
        std::atomic<uint64_t> s_leave_polls{0};

        struct s_command {
            uint64_t id = 0;
            std::string json;
        };

        std::mutex s_mutex; // guards everything below
        uint64_t s_next_id = 1;
        std::deque<s_command> s_commands;
        std::deque<std::string> s_results;
        std::deque<s_request> s_requests;
        uint64_t s_waiting_request = 0;
        bool s_answered = false;
        int32_t s_answer = 0;
        std::string s_answer_text; // a "text" request's answer
        std::vector<std::string> s_packs;
        std::vector<std::string> s_package_ids; // highest priority first
        uint64_t s_packs_generation = 0;
        std::deque<std::string> s_snapshots;
        struct s_sprite_request {
            uint64_t id = 0;
            std::string lbx;
            int32_t entry = 0;
        };
        std::deque<s_sprite_request> s_sprite_requests;
        std::deque<std::pair<uint64_t, sprites::s_sprite>> s_sprites;

        // Game thread only.
        std::string s_packages_key;
        struct s_watch {
            std::string what;
            std::string last; // the last posted answer
            std::string args; // the watch command itself: the query's arguments ("star")
        };
        std::vector<s_watch> s_watches;
        uint64_t s_snapshot_seq = 0;

        enum e_request_kind : uint32_t { KIND_MESSAGE = 1,
            KIND_CONFIRM = 2,
            KIND_WARNING = 4,
            KIND_CHOOSE = 8,
            KIND_TEXT = 16,
            KIND_POPUP = 32,
            KIND_TODO = 64,
            KIND_COMBAT = 128,
            KIND_ANIMATE = 256,
            KIND_NET_WAIT = 512,
            KIND_NET_SETUP = 1024 };

        uint32_t Kind_Bit(const std::string& kind) {
            return kind == "message" ? KIND_MESSAGE
                : kind == "confirm"  ? KIND_CONFIRM
                : kind == "warning"  ? KIND_WARNING
                : kind == "choose"   ? KIND_CHOOSE
                : kind == "text"     ? KIND_TEXT
                : kind == "popup"    ? KIND_POPUP
                : kind == "todo"     ? KIND_TODO
                : kind == "combat"   ? KIND_COMBAT
                : kind == "animate"  ? KIND_ANIMATE
                : kind == "net_wait" ? KIND_NET_WAIT
                : kind == "net_setup" ? KIND_NET_SETUP
                                     : 0;
        }

        // A frontend is attached: the Godot host, or the control channel in the SDL build.
        bool Frontend() {
            return host::Active() || s_control_attached;
        }

        bool Claimed(int16_t screen) {
            return screen >= 0 && screen < 64 && ((s_claimed_screens.load() >> screen) & 1u) != 0;
        }

        std::string Utf8(const char* text) {
            std::string decoded;
            if (text == nullptr) {
                return decoded;
            }
            config::Decode_Cp850_To_Utf8(text, strlen(text), &decoded);
            std::string clean;
            clean.reserve(decoded.size());
            for (const char c : decoded) {
                // The game's text uses control bytes for colour and layout; drop them.
                if ((unsigned char)c >= 0x20 || c == '\n') {
                    clean.push_back(c);
                }
            }
            return clean;
        }

        // Keeps the game alive while it waits on the frontend: exit requests (throws on quit),
        // sound streaming and network traffic, as Get_Input loops do through Mox_Update.
        std::atomic<int> s_clicks{0}; // the frontend's button clicks to sound (Click_Sound)
        // The frontend's game sounds (Play_Game_Sound, Fade_Game_Sound), played by the game thread.
        struct s_game_sound {
            int16_t sound; // -1: a fade
            int32_t tag;
            int32_t value; // pitch, or the fade's ticks
        };
        std::mutex s_game_sound_mutex;
        std::vector<s_game_sound> s_game_sounds;
        std::map<int32_t, int> s_game_sound_tags; // tag -> handle (game thread only)
        std::function<void()> s_scene_tick; // Set_Scene (game thread)

        std::atomic<int> s_music_hold{-1}; // Hold_Music's track, -1 none
        std::atomic<bool> s_music_release{false};

        void Tick() {
            if (s_scene_tick) {
                s_scene_tick();
            }
            if (const int music = s_music_hold.load(); music >= 0) {
                JIM::Play_Streaming_Music((int16_t)music, -1, 1);
            } else if (s_music_release.exchange(false)) {
                JIM::Play_Background_Music();
            }
            for (int pending = s_clicks.exchange(0); pending > 0; --pending) {
                ERICNET::Mox_Play_Sound(0x28); // the game's button click (fields.cpp)
            }
            std::vector<s_game_sound> sounds;
            {
                std::lock_guard<std::mutex> lock(s_game_sound_mutex);
                sounds.swap(s_game_sounds);
            }
            for (const s_game_sound& s : sounds) {
                if (s.sound >= 0) {
                    const int handle = ERICNET::Mox_Play_Sound(s.sound);
                    static bool logged = false;
                    if (!logged) {
                        logged = true;
                        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "native: first frontend game sound %d (handle %d, tag %d, pitch %d)", (int)s.sound, handle, (int)s.tag, (int)s.value);
                    }
                    if (handle != 0 && s.value != 0) {
                        sound::Pitch_Bend_Sound(handle, s.value);
                    }
                    if (s.tag >= 0) {
                        s_game_sound_tags[s.tag] = handle;
                    }
                } else if (const auto it = s_game_sound_tags.find(s.tag); it != s_game_sound_tags.end()) {
                    if (it->second != 0) {
                        sound::Fadeout_Sound((int16_t)it->second, (int8_t)s.value);
                    }
                    s_game_sound_tags.erase(it);
                }
            }
            RUSS::Mox_Update();
            SDL_Delay(5);
        }

        // Input the platform thread queued for the legacy screen while a native view was up.
        void Drop_Legacy_Input() {
            while (key::Keyboard_Status() != 0) {
                (void)key::Read_Key();
            }
            fields::Clear_Mouse_Buffer();
        }

        // ---- Commands ----

        std::string Json_Quote(const std::string& text) {
            yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
            yyjson_mut_doc_set_root(doc, yyjson_mut_strncpy(doc, text.data(), text.size()));
            size_t length = 0;
            char* out = yyjson_mut_write(doc, 0, &length);
            std::string quoted = out != nullptr ? std::string(out, length) : std::string("\"\"");
            free(out);
            yyjson_mut_doc_free(doc);
            return quoted;
        }

        std::string Bridge_Result(uint64_t id, bool ok, const char* error = nullptr) {
            std::string out = "{\"id\":" + std::to_string(id) + ",\"ok\":" + (ok ? "true" : "false");
            if (error != nullptr) {
                out += ",\"error\":" + Json_Quote(error);
            }
            return out + "}";
        }

        // The bridge verbs (watch, unwatch) and then the shared table (antares/commands.h).
        std::string Run_Command(int16_t screen, uint64_t id, const std::string& json) {
            yyjson_doc* doc = yyjson_read(json.data(), json.size(), 0);
            yyjson_val* root = doc != nullptr ? yyjson_doc_get_root(doc) : nullptr;
            const char* verb = yyjson_get_str(yyjson_obj_get(root, "verb"));
            const char* what = yyjson_get_str(yyjson_obj_get(root, "what"));
            std::string result;
            if (verb != nullptr && (strcmp(verb, "watch") == 0 || strcmp(verb, "unwatch") == 0)) {
                const bool watch = strcmp(verb, "watch") == 0;
                const std::string name = what != nullptr ? what : "";
                const auto it = std::find_if(s_watches.begin(), s_watches.end(), [&](const s_watch& w) { return w.what == name; });
                if (watch && commands::Run_Query(screen, name, json).empty()) {
                    result = Bridge_Result(id, false, "unknown_query");
                } else {
                    if (watch && it == s_watches.end()) {
                        s_watches.push_back({name, {}, json});
                    } else if (watch) {
                        it->args = json; // the same query with these arguments (another star)
                        it->last.clear(); // post the current answer again
                    } else if (it != s_watches.end()) {
                        s_watches.erase(it);
                    }
                    result = Bridge_Result(id, true);
                }
            } else {
                result = commands::Run(screen, id, json);
            }
            yyjson_doc_free(doc);
            return result;
        }

        // Re-runs the watched queries and posts the ones whose answer changed.
        void Refresh_Snapshots(int16_t screen) {
            for (s_watch& watch : s_watches) {
                std::string answer = watch.args.empty() ? commands::Run_Query(screen, watch.what) : commands::Run_Query(screen, watch.what, watch.args);
                if (answer.empty() || answer == watch.last) {
                    continue;
                }
                watch.last = answer;
                std::string snapshot = "{\"snapshot\":" + Json_Quote(watch.what) + ",\"seq\":" +
                    std::to_string(++s_snapshot_seq) + ",\"result\":" + answer + "}";
                std::lock_guard<std::mutex> lock(s_mutex);
                s_snapshots.push_back(std::move(snapshot));
            }
        }

        // Exports queued sprites, for at most `budget_ms` (the first one always runs).
        void Serve_Sprites(uint64_t budget_ms) {
            const uint64_t start = SDL_GetTicks();
            while (true) {
                s_sprite_request request;
                {
                    std::lock_guard<std::mutex> lock(s_mutex);
                    if (s_sprite_requests.empty()) {
                        return;
                    }
                    request = std::move(s_sprite_requests.front());
                    s_sprite_requests.pop_front();
                }
                sprites::s_sprite sprite;
                if (!sprites::Export(request.lbx, request.entry, &sprite)) {
                    SDL_LogWarn(SDL_LOG_CATEGORY_APPLICATION, "native: sprite %s %d: %s", request.lbx.c_str(), (int)request.entry, sprite.error.c_str());
                }
                {
                    std::lock_guard<std::mutex> lock(s_mutex);
                    s_sprites.emplace_back(request.id, std::move(sprite));
                }
                if (SDL_GetTicks() - start >= budget_ms) {
                    return;
                }
            }
        }

        // ---- Requests ----

        // Posts a request (the fields after "id" and "kind", as JSON text without braces) and
        // waits on the game thread for its answer, keeping sound, network and exit checks alive.
        std::function<std::string()> s_scene; // Set_Scene (game thread)

        // While a request waits: the queued read-only queries run (queries never change the game,
        // D25), and the chat's commands (WP6.13); other commands stay queued for their screen. The battle's scan asks for help this way.
        void Serve_Queries() {
            std::deque<s_command> queries;
            {
                std::lock_guard<std::mutex> lock(s_mutex);
                for (auto it = s_commands.begin(); it != s_commands.end();) {
                    bool query = false;
                    if (yyjson_doc* doc = yyjson_read(it->json.data(), it->json.size(), 0)) {
                        const char* verb = yyjson_get_str(yyjson_obj_get(yyjson_doc_get_root(doc), "verb"));
                        // WP6.13 (owner: chat open through a whole meeting): chat lines and
                        // conversations too. They send packets and keep lines, nothing in the game.
                        query = verb != nullptr && (strcmp(verb, "query") == 0 || strcmp(verb, "net_chat") == 0 ||
                                                       strcmp(verb, "conv_start") == 0 || strcmp(verb, "conv_invite") == 0 ||
                                                       strcmp(verb, "conv_pair") == 0);
                        yyjson_doc_free(doc);
                    }
                    if (query) {
                        queries.push_back(std::move(*it));
                        it = s_commands.erase(it);
                    } else {
                        ++it;
                    }
                }
            }
            for (s_command& query : queries) {
                std::string result = Run_Command(MOX::current_screen, query.id, query.json);
                std::lock_guard<std::mutex> lock(s_mutex);
                s_results.push_back(std::move(result));
            }
        }

        std::atomic<uint64_t> s_last_request_ms{0};

        int32_t Ask(const char* kind, const char* text, const std::string& fields) {
            s_last_request_ms = SDL_GetTicks();
            // The map as it is now behind the question (owner, 2026-11-20: a blockade's "select
            // combat" came with the fleets still where they were last turn, as during the turn
            // they are only refreshed with its notice).
            if (!s_watches.empty()) {
                Refresh_Snapshots(SCREEN_MAIN);
            }
            uint64_t id = 0;
            const std::string scene = s_scene ? s_scene() : std::string();
            {
                std::lock_guard<std::mutex> lock(s_mutex);
                id = s_next_id++;
                s_waiting_request = id;
                s_answered = false;
                std::string utf8 = Utf8(text);
                // The game's line break is "\r" (owner, 2026-11-20: a bombing summary's lines ran
                // together): a "\n" for the frontend, "\r\n" one break.
                for (size_t at = utf8.find('\r'); at != std::string::npos; at = utf8.find('\r', at)) {
                    if (at + 1 < utf8.size() && utf8[at + 1] == '\n') {
                        utf8.erase(at, 1);
                    } else {
                        utf8[at] = '\n';
                    }
                }
                // "screen": the game screen asking (WP3.3f): over the turn's legacy galaxy frames a
                // frontend shows its own galaxy behind the question instead.
                std::string json = "{\"id\":" + std::to_string(id) + ",\"kind\":\"" + kind + "\",\"text\":" +
                    Json_Quote(utf8) + ",\"screen\":" + std::to_string((int)MOX::current_screen) +
                    (fields.empty() ? "" : ",") + fields + (scene.empty() ? "" : ",\"scene_state\":" + scene) + "}";
                s_requests.push_back({id, kind, utf8, std::move(json)});
            }
            // Item 65: the popup's name too ("popup":"attack_target"), to tell the questions apart in a log.
            const std::string named = fields.rfind("\"popup\":", 0) == 0 ? " " + fields.substr(0, fields.find(',')) : "";
            SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "native: request %llu (%s%s) on screen %d", (unsigned long long)id, kind, named.c_str(), (int)MOX::current_screen);
            int32_t answer = 0;
            while (true) {
                {
                    std::lock_guard<std::mutex> lock(s_mutex);
                    if (s_answered) {
                        s_waiting_request = 0;
                        answer = s_answer;
                        break;
                    }
                }
                Serve_Sprites(10); // a popup's art (a leader's portrait) while the turn waits
                Serve_Queries(); // read-only queries (a native battle's right-click help)
                Tick();
            }
            Drop_Legacy_Input();
            s_last_request_ms = SDL_GetTicks();
            return answer;
        }

        std::atomic<int> s_legacy_combat{0};

        bool Claimed_Kind(uint32_t bit) {
            return Frontend() && s_legacy_combat.load() == 0 && (s_claimed_kinds.load() & bit) != 0;
        }

        // Main_Screen's first-turn question: the player names the home star (mainscr_main.cpp).
        bool Home_Star_Rename_Due() {
            return MOX::given_chance_to_rename_home_star[MOX::PLAYER_NUM] == 0 && MOX::stardate == 35000;
        }

        // The native galaxy is offered only where the legacy one does nothing more than wait for
        // input: single player, and not on the first turn's home star renaming.
        bool Native_Allowed(int16_t screen) {
            if (screen == SCREEN_NEW_GAME) {
                // WP3.13 (D30): single player; WP6.1b: hotseat and network too (options only, then
                // the legacy hosting and race picks).
                return MOX::game_type >= 0 && MOX::game_type <= 3;
            }
            if (screen == SCREEN_SHOW_COMMAND_POINTS) {
                // WP6.1: a flyout of the native galaxy; with the legacy galaxy (network, until
                // WP6.5) it stays legacy too.
                return Galaxy_Game_Type();
            }
            if (screen != SCREEN_MAIN) {
                return true;
            }
            if (!Galaxy_Game_Type() || MOX::player == nullptr || Network_Request_Pending()) { // WP6.4/6.5 (D32)
                return false;
            }
            // The first turn's home star renaming: native when the frontend answers "text" requests
            // (it is asked once the native galaxy is up), else the legacy galaxy's input box.
            if (Home_Star_Rename_Due() && !Claimed_Kind(KIND_TEXT)) {
                return false;
            }
            return MOX::player[MOX::PLAYER_NUM].surrender_to == -1;
        }

        // What Main_Screen does on entry that isn't drawing (mainscr_main.cpp, Main_Screen): star
        // owners and fleet icons for the map and the fade flags the next screens read. The message
        // about a loaded save's packages comes once the galaxy is native (Run_Screen).
        void Enter_Galaxy() {
            MAINSCR::Update_Star_Owners();
            // The fleet icons, as Main_Screen builds them on entry: Fleets reuses them.
            SHIPS::Build_Ship_Icons();
            SHIPS::Set_Ship_Icon_XYs();
            MAINSCR2::main_screen_fade_in_flag = 1;
            MOX::at_least_one_tactical_combat = 0;
            // WP6.5: as Main_Screen on entry in hotseat and network games, the warning about
            // players caught cheating, once per turn and player.
            if (MOX::game_type != 0) {
                const uint8_t mask = (uint8_t)(1u << MOX::PLAYER_NUM);
                if ((MAINSCR::warn_about_cheaters & mask) != 0) {
                    MAINSCR::warn_about_cheaters &= (uint8_t)~mask;
                    MAINSCR::Warn_About_Cheating_Players();
                }
            }
            // The galaxy palette, as Main_Screen loads it on entry: the popups that open over the
            // galaxy (research, the game menu) draw with whatever palette is loaded, and without
            // this they kept the last legacy screen's (owner, 2026-11-06: research came up dark).
            fonts::Load_Palette(0, 0, 0xad);
        }

        // What Main_Screen resets when it leaves, so legacy screens find the galaxy state they
        // expect (mainscr_main.cpp, Main_Screen cleanup).
        void Leave_Galaxy() {
            MAINSCR::Set_Reload_Fleet_Box_Palette_Flag();
            MOX::first_fleet_movement_icon = 0;
            MOX::eta_star_id = -1;
            MOX::stencil_box_id = -1;
            MOX::draw_main_screen_stencilled = 0;
            SYS::Clear_System_Display_Loaded_Flag();
            MOX::animated_star = -1;
            MOX::draw_main_screen_to_back = 1;
        }

        // ---- Packages ----

        // Godot resolves pack paths itself, so hand it absolute ones (the game runs in its folder).
        std::string Absolute(const std::string& path) {
            if (!path.empty() && (path[0] == '/' || path[0] == '\\' || (path.size() > 1 && path[1] == ':'))) {
                return path;
            }
            char* cwd = SDL_GetCurrentDirectory(); // ends with a separator
            std::string out = (cwd != nullptr ? std::string(cwd) : std::string()) + path;
            SDL_free(cwd);
            return out;
        }

        bool Is_Pack(const std::string& name) {
            const auto ends = [&](const char* suffix) {
                const size_t n = strlen(suffix);
                return name.size() > n && SDL_strcasecmp(name.c_str() + name.size() - n, suffix) == 0;
            };
            return ends(".pck") || ends(".zip");
        }

        SDL_EnumerationResult SDLCALL Collect_Pack(void* user, const char* dir, const char* name) {
            auto* out = static_cast<std::vector<std::string>*>(user);
            if (name != nullptr && Is_Pack(name)) {
                out->push_back(std::string(dir) + name);
            }
            return SDL_ENUM_CONTINUE;
        }

        // Where zipped packages' packs go: the user's cache folder when the game uses the user
        // folder (an AppImage, Flatpak or installed copy has a read-only folder: the themes never
        // loaded, owner 2026-11-25), else cache/ beside the game as before.
        std::string Pack_Cache_() {
            if (user_paths::Is_Enabled()) {
                const char* cache = user_paths::Get_Directory(user_paths::USER_DIRECTORY_CACHE);
                if (cache != nullptr && cache[0] != '\0') return std::string(cache) + "godot/";
            }
            return "cache/godot/";
        }

        // A zipped package's godot/ packs are extracted to <cache>/godot/<package>/, since Godot
        // loads packs from files.
        void Extract_Archive_Packs(const vfs::s_package_source& source, std::vector<std::string>* out) {
            mz_zip_archive zip{};
            if (!mz_zip_reader_init_file(&zip, source.source_path.c_str(), 0)) {
                return;
            }
            const mz_uint count = mz_zip_reader_get_num_files(&zip);
            for (mz_uint i = 0; i < count; ++i) {
                char name[512];
                mz_zip_reader_get_filename(&zip, i, name, sizeof(name));
                const std::string entry = name;
                if (entry.rfind("godot/", 0) != 0 || entry.find('/', 6) != std::string::npos || !Is_Pack(entry)) {
                    continue;
                }
                const std::string dir = Pack_Cache_() + source.package_id + "/";
                (void)SDL_CreateDirectory(dir.c_str());
                const std::string path = dir + entry.substr(6);
                mz_zip_archive_file_stat stat{};
                SDL_PathInfo info{};
                const bool fresh = mz_zip_reader_file_stat(&zip, i, &stat) && SDL_GetPathInfo(path.c_str(), &info) &&
                    (mz_uint64)info.size == stat.m_uncomp_size;
                if (fresh || mz_zip_reader_extract_to_file(&zip, i, path.c_str(), 0)) {
                    out->push_back(path);
                }
            }
            mz_zip_reader_end(&zip);
        }
    } // namespace

    void Claim_Screen(int16_t screen, bool claimed) {
        if (screen < 0 || screen >= 64) {
            return;
        }
        const uint64_t bit = uint64_t{1} << screen;
        if (claimed) {
            s_claimed_screens.fetch_or(bit);
        } else {
            s_claimed_screens.fetch_and(~bit);
        }
    }

    void Claim_Requests(const std::vector<std::string>& kinds) {
        uint32_t bits = 0;
        for (const std::string& kind : kinds) {
            bits |= Kind_Bit(kind);
        }
        s_claimed_kinds = bits;
    }

    void Attach_Control(bool attached) {
        s_control_attached = attached;
    }

    bool Control_Attached() {
        return s_control_attached;
    }

    namespace {
        std::string s_turn_notice;     // under s_mutex
        std::string s_turn_notice_taken; // what the frontend last got (frontend thread)
    } // namespace

    namespace {
        std::atomic<bool> s_stop_auto_turns{false};
        // The input polls when the notice was posted: a quiet turn polls once (the auto mode's
        // check); more means something waits for the player (a leader for hire) on the legacy
        // galaxy, with the same screen id.
        std::atomic<uint64_t> s_turn_notice_polls{0};
        constexpr uint64_t k_turn_polls = 6;
    } // namespace

    void Stop_Auto_Turns() {
        s_stop_auto_turns = true;
    }

    bool Take_Auto_Turn_Stop() {
        return s_stop_auto_turns.exchange(false);
    }

    namespace {
        int32_t s_film[4] = {0, 0, 0, 0}; // under s_mutex
        bool s_film_changed = false;
    } // namespace

    void Set_Film(int32_t x, int32_t y, int32_t width, int32_t height) {
        if (!Frontend()) {
            return;
        }
        std::lock_guard<std::mutex> lock(s_mutex);
        s_film[0] = x;
        s_film[1] = y;
        s_film[2] = width;
        s_film[3] = height;
        s_film_changed = true;
    }

    bool Take_Film(int32_t rect[4]) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (!s_film_changed) {
            return false;
        }
        s_film_changed = false;
        for (int32_t i = 0; i < 4; ++i) {
            rect[i] = s_film[i];
        }
        return true;
    }

    void Set_Turn_Notice(const char* text) {
        if (!Frontend()) {
            return;
        }
        const std::string utf8 = text != nullptr ? Utf8(text) : std::string();
        if (!utf8.empty()) {
            Refresh_Snapshots(SCREEN_MAIN); // the bar's stardate, fleets on the move
            host::On_Publish();
            // About three turns a second at most (owner, 2026-11-13: they flew by with no chance to
            // stop them); the game keeps ticking meanwhile, and a click is taken at the turn's
            // input check right after.
            static uint64_t last_notice = 0;
            constexpr uint64_t k_turn_ms = 333;
            while (last_notice != 0 && SDL_GetTicks() - last_notice < k_turn_ms && !s_stop_auto_turns) {
                Serve_Sprites(5);
                Tick();
            }
            last_notice = SDL_GetTicks();
        }
        if (utf8.empty()) {
            s_stop_auto_turns = false; // stopped already
        }
        s_turn_notice_polls = input_trace::Polls();
        std::lock_guard<std::mutex> lock(s_mutex);
        s_turn_notice = utf8;
    }

    bool Take_Turn_Notice(std::string* text) {
        std::string now;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            now = s_turn_notice;
        }
        // Another screen than the turn's (read from this thread: a 16-bit value the game thread
        // writes; at worst a frame late).
        const int16_t screen = *static_cast<volatile int16_t*>(&MOX::current_screen);
        if (screen != SCREEN_MAIN && screen != SCREEN_MAIN_NEXT_TURN && screen != SCREEN_REPORTS) {
            now.clear();
        }
        if (input_trace::Polls() > s_turn_notice_polls + k_turn_polls) {
            now.clear(); // a legacy popup waits for input
        }
        if (now == s_turn_notice_taken) {
            return false;
        }
        s_turn_notice_taken = now;
        *text = now;
        return true;
    }

    bool Take_Snapshot(std::string* json) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (s_snapshots.empty()) {
            return false;
        }
        *json = std::move(s_snapshots.front());
        s_snapshots.pop_front();
        return true;
    }

    uint64_t Send_Command(const std::string& json) {
        std::lock_guard<std::mutex> lock(s_mutex);
        const uint64_t id = s_next_id++;
        s_commands.push_back({id, json});
        return id;
    }

    bool Take_Result(std::string* json) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (s_results.empty()) {
            return false;
        }
        *json = std::move(s_results.front());
        s_results.pop_front();
        return true;
    }

    int16_t Native_Screen() {
        return s_native_screen;
    }

    uint64_t Native_Visit() {
        return s_native_visit;
    }

    bool Request_Pending() {
        std::lock_guard<std::mutex> lock(s_mutex);
        return s_waiting_request != 0;
    }

    uint64_t Leave_Frame_Generation() {
        return s_leave_frame;
    }

    uint64_t Leave_Polls() {
        return s_leave_polls;
    }

    uint64_t Polls() {
        return input_trace::Polls();
    }

    bool Take_Request(s_request* request) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (s_requests.empty()) {
            return false;
        }
        *request = std::move(s_requests.front());
        s_requests.pop_front();
        return true;
    }

    void Answer_Request(uint64_t id, int32_t value) {
        Answer_Request_Text(id, value, std::string());
    }

    void Answer_Request_Text(uint64_t id, int32_t value, const std::string& text) {
        std::lock_guard<std::mutex> lock(s_mutex);
        // The first answer counts: a live window's timed step must not overwrite a button
        // pressed just before it (the bombing's STOP).
        if (id == s_waiting_request && !s_answered) {
            s_answered = true;
            s_answer = value;
            s_answer_text = text;
        }
    }

    uint64_t Request_Sprite(const std::string& lbx, int32_t entry) {
        std::lock_guard<std::mutex> lock(s_mutex);
        const uint64_t id = s_next_id++;
        s_sprite_requests.push_back({id, lbx, entry});
        return id;
    }

    bool Take_Sprite(uint64_t* id, sprites::s_sprite* sprite) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (s_sprites.empty()) {
            return false;
        }
        *id = s_sprites.front().first;
        *sprite = std::move(s_sprites.front().second);
        s_sprites.pop_front();
        return true;
    }

    std::vector<std::string> Resource_Packs(uint64_t* generation) {
        std::lock_guard<std::mutex> lock(s_mutex);
        if (generation != nullptr) {
            *generation = s_packs_generation;
        }
        return s_packs;
    }

    std::vector<std::string> Packages() {
        std::lock_guard<std::mutex> lock(s_mutex);
        return s_package_ids;
    }

    void Update_Packages() {
        if (!host::Active()) {
            return;
        }
        const std::vector<vfs::s_package_source> sources = vfs::Package_Sources();
        std::string key;
        for (const auto& source : sources) {
            key += source.package_id + "=" + source.source_path + ";";
        }
        if (key == s_packages_key) {
            return;
        }
        s_packages_key = key;
        std::vector<std::string> packs;
        // Lowest priority first: sources are highest first.
        for (auto it = sources.rbegin(); it != sources.rend(); ++it) {
            std::vector<std::string> found;
            if (it->is_archive) {
                (void)SDL_CreateDirectory(Pack_Cache_().c_str());
                Extract_Archive_Packs(*it, &found);
            } else {
                const std::string dir = it->source_path + "godot/";
                (void)SDL_EnumerateDirectory(dir.c_str(), Collect_Pack, &found);
            }
            std::sort(found.begin(), found.end());
            for (std::string& path : found) {
                path = Absolute(path);
            }
            packs.insert(packs.end(), found.begin(), found.end());
        }
        std::vector<std::string> ids;
        for (const auto& source : sources) {
            ids.push_back(source.package_id);
        }
        std::lock_guard<std::mutex> lock(s_mutex);
        if (packs != s_packs || ids != s_package_ids || s_packs_generation == 0) {
            s_packs = std::move(packs);
            s_package_ids = std::move(ids);
            ++s_packs_generation;
        }
    }

    bool Galaxy_Will_Be_Native() {
        return Frontend() && Claimed(SCREEN_MAIN) && Native_Allowed(SCREEN_MAIN);
    }

    bool Run_Screen(int16_t screen) {
        if (!Frontend()) {
            return false;
        }
        const bool autoload = screen == SCREEN_MAIN_MENU && MAINMENU::autoload_save_slot >= 0;
        // -load-save: the legacy menu loads it before drawing anything (Redone 43f85211) and goes
        // straight on to the reports and the galaxy, so the screen to wait for is the galaxy.
        const int16_t wait_for = autoload ? SCREEN_MAIN : screen;
        if (screen == SCREEN_MAIN_MENU && host::Active() && host::Native_UI() && !Claimed(wait_for)) {
            // WP3.13: the first title screen comes before the frontend has had time to claim its
            // screens (it is instanced once the packages are known): wait for it once, briefly,
            // rather than starting the legacy menu's animation (or, after a startup load, the
            // legacy galaxy) and handing over after it.
            static bool waited = false;
            if (!waited) {
                waited = true;
                for (int i = 0; i < 600 && !Claimed(wait_for); ++i) {
                    RUSS::Mox_Update();
                    SDL_Delay(5);
                }
            }
        }
        if (autoload) {
            return false;
        }
        if (!Claimed(screen) || !Native_Allowed(screen)) {
            return false;
        }
        if (screen == SCREEN_MAIN) {
            Enter_Galaxy();
        } else if (screen == SCREEN_MAIN_MENU || screen == SCREEN_NEW_GAME || screen == SCREEN_HALL_OF_FAME ||
                   screen == SCREEN_MULTI_PLAYER) {
            lobby::Enter(screen);
        } else if (screen == SCREEN_HOTSEAT_SELECT_PLAYER) {
            hotseat::Enter(); // WP6.4: may leave at once (one human left, or the turn)
        }
        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "native: screen %d", (int)screen);
        sound::Release_Held_Sounds(); // back in a native view: what the legacy screen started plays
        host::On_Publish();
        ++s_native_visit;
        s_native_screen = screen;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            s_turn_notice.clear(); // the turns stopped: a screen of its own
        }
        Refresh_Snapshots(screen);
        // As Main_Screen on entry, the message about a loaded save's packages, but once the native
        // galaxy is up and has had its first commands (its watches and art) for a moment: asked at
        // once, it showed over the last legacy frame and then an empty map (owner, 2026-11-11).
        std::string entry_message = screen == SCREEN_MAIN ? SAVEGAME::Consume_Loaded_Config_Message() : std::string();
        constexpr uint32_t k_entry_message_ticks = 100; // about half a second
        // And the first turn's home star renaming, as Main_Screen asks it (a "text" request).
        bool rename_home = screen == SCREEN_MAIN && Home_Star_Rename_Due();
        uint32_t ticks = 0;
        // Commands that arrived for an earlier native screen still run: they were sent while the
        // frontend showed a native view, and each checks the screen it needs.
        // WP6.5: a network player's audience request hands the galaxy to the legacy one, which
        // answers it (Network_Request_Pending) and gives it back.
        while (MOX::current_screen == screen && Claimed(screen) && !(screen == SCREEN_MAIN && Network_Request_Pending())) {
            Tick();
            Serve_Sprites(20);
            std::deque<s_command> commands;
            {
                std::lock_guard<std::mutex> lock(s_mutex);
                commands.swap(s_commands);
            }
            bool changed = false;
            while (!commands.empty()) {
                s_command command = std::move(commands.front());
                commands.pop_front();
                if (MOX::current_screen != screen) {
                    // An earlier command left this screen: the rest wait for the next one.
                    std::lock_guard<std::mutex> lock(s_mutex);
                    s_commands.insert(s_commands.begin(), commands.begin(), commands.end());
                    s_commands.push_front(std::move(command));
                    break;
                }
                std::string result = Run_Command(screen, command.id, command.json);
                changed = true;
                std::lock_guard<std::mutex> lock(s_mutex);
                s_results.push_back(std::move(result));
            }
            if (changed || ++ticks % 20 == 0) {
                host::On_Publish();
                if (MOX::current_screen == screen) {
                    Refresh_Snapshots(screen);
                }
            }
            if (!entry_message.empty() && ticks >= k_entry_message_ticks && MOX::current_screen == screen) {
                const std::string message = std::move(entry_message);
                entry_message.clear();
                GENDRAW::Message_Box(message.c_str()); // a "message" request when claimed
            }
            if (rename_home && entry_message.empty() && ticks >= k_entry_message_ticks && MOX::current_screen == screen) {
                rename_home = false;
                MOX::given_chance_to_rename_home_star[MOX::PLAYER_NUM] = 1;
                const int16_t star = MOX::planet[MOX::player[MOX::PLAYER_NUM].home_planet_id].star_index;
                namestar::Change_Home_Star_Name_Popup(namestar::Star_Name_Popup_Map_Center_X(), namestar::Star_Name_Popup_Map_Center_Y(), star);
                Refresh_Snapshots(screen); // the new name on the map
                host::On_Publish();
            }
        }
        if (screen == SCREEN_MAIN) {
            Leave_Galaxy();
        }
        Drop_Legacy_Input();
        // The frontend shows its view until the legacy screen has drawn (and the turn's screens
        // may stay behind the galaxy): the legacy screen's sounds wait for its picture
        // (Release_Sounds; owner, 2026-11-13).
        sound::Hold_New_Sounds();
        s_leave_polls = input_trace::Polls();
        s_leave_frame = host::Frame_Generation(); // before the screen, so the frontend never misses it
        s_native_screen = -1;
        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "native: screen %d leaves for %d", (int)screen, (int)MOX::current_screen);
        return true;
    }

    void Release_Sounds() {
        sound::Release_Held_Sounds();
    }

    bool Wants_Screen(int16_t screen) {
        return Frontend() && Claimed(screen) && Native_Allowed(screen);
    }

    bool Run_Hall_Of_Fame(int16_t entry_to_flash) {
        if (!Wants_Screen(SCREEN_HALL_OF_FAME)) {
            return false;
        }
        // The end of a game calls the screen directly (score.cpp, End_Of_Game_Hi_Score) and
        // sets the main menu after it: the native loop runs while the screen is the Hall of Fame.
        lobby::Set_Flash_Entry(entry_to_flash);
        MOX::current_screen = SCREEN_HALL_OF_FAME;
        Run_Screen(SCREEN_HALL_OF_FAME);
        lobby::Set_Flash_Entry(-1);
        return true;
    }

    namespace {
        // The game's paragraph codes (fmtpara): "\a" settings up to a '.', and "\x1A" + a column
        // digit. A native box has no columns: the first column starts the line, the next is set
        // apart by a tab. Used for Text_Box texts like the planet's potential (owner, 2026-11-13).
        // A paragraph item's argument: one hex digit (FMTPARA::Get_Insert_Argument_Next).
        int Paragraph_Argument(char c) {
            const int u = toupper((unsigned char)c);
            if (u >= '0' && u <= '9') {
                return u - '0';
            }
            if (u >= 'A' && u <= 'F') {
                return u - 'A' + 10;
            }
            return -1;
        }

        std::string Without_Paragraph_Codes(const char* text) {
            std::string out;
            for (const char* c = text; c != nullptr && *c != '\0'; ++c) {
                if (*c == '\x18' && c[1] != '\0') {
                    // An item insert (FMTPARA::Insert_Item; owner 2026-11-23: a capture's result
                    // showed "B6", "B0B3"): its value from the paragraph variables the caller set
                    // just before the box. Numbers (B, C, D) and the plural endings read from a
                    // value (F, H); other inserts are left out.
                    const char kind = c[1];
                    const int arg = Paragraph_Argument(c[2]);
                    c += arg >= 0 ? 2 : 1;
                    if (arg < 0) {
                        continue;
                    }
                    const int32_t value = (int32_t)FMTPARA::Get_Item_Value((uint16_t)arg);
                    if (kind == 'B' || kind == 'C' || kind == 'D') {
                        out += std::to_string(value);
                    } else if (kind == 'F' && value != 1) {
                        out += "s";
                    } else if (kind == 'H' && value != 1) {
                        out += "es";
                    }
                } else if (*c == '\a') {
                    // A column move (\aX<n>.) keeps the columns apart; other \a codes are style.
                    const bool column = c[1] == 'X';
                    while (c[1] != '\0' && c[1] != '.') {
                        ++c;
                    }
                    if (c[1] == '.') {
                        ++c;
                    }
                    if (column && !out.empty() && out.back() != '\n' && out.back() != ' ') {
                        out += "     ";
                    }
                } else if (*c == '\r') {
                    // The game's line break (ESTRINGS' "%s destroyed\r", owner 2026-11-20: the
                    // bombing summary ran its lines together); a "\r\n" is one break.
                    out += '\n';
                    if (c[1] == '\n') {
                        ++c;
                    }
                } else if (*c == '\x1A') {
                    if (c[1] != '\0') {
                        if (c[1] != '0') {
                            out += '\t';
                        }
                        ++c;
                    }
                } else {
                    out += *c;
                }
            }
            return out;
        }
    } // namespace

    Legacy_Combat_Scope::Legacy_Combat_Scope() {
        s_legacy_combat.fetch_add(1);
    }

    Legacy_Combat_Scope::~Legacy_Combat_Scope() {
        s_legacy_combat.fetch_sub(1);
    }

    uint64_t Last_Request_Ms() {
        return s_last_request_ms.load();
    }

    bool In_Legacy_Combat() {
        return s_legacy_combat.load() != 0;
    }

    std::string Combat_Fleet_Field(int16_t star, const std::vector<int16_t>& sides) {
        std::string list;
        for (const int16_t side : sides) {
            list += (list.empty() ? "" : ",") + std::to_string(side);
        }
        return ",\"fleet\":" + Run_Command((int16_t)MOX::current_screen, 0,
            "{\"verb\":\"query\",\"what\":\"combat_fleet\",\"star\":" + std::to_string(star) + ",\"sides\":[" + list + "]}");
    }

    std::vector<std::string> Colony_Defences(int16_t colony) {
        std::vector<std::string> names;
        if (colony < 0 || colony >= MOX::NUM_COLONIES) {
            return names;
        }
        for (const int16_t building : {(int16_t)BUILDING_STAR_FORTRESS, (int16_t)BUILDING_STAR_BASE, (int16_t)BUILDING_BATTLESTATION,
                 (int16_t)BUILDING_MISSILE_BASE, (int16_t)BUILDING_GROUND_BATTERIES, (int16_t)BUILDING_STELLAR_CONVERTER,
                 (int16_t)BUILDING_FIGHTER_GARRISON, (int16_t)BUILDING_BARRIER_SHIELD, (int16_t)BUILDING_FLUX_SHIELD,
                 (int16_t)BUILDING_RADIATION_SHIELD}) {
            if (MOX::colony[colony].buildings[building] != 0) {
                names.push_back(TECHDATA::buildings[building].name);
            }
        }
        return names;
    }

    namespace {
        void Show_Lost_Colony_Message(int16_t planet, uint8_t outpost, int16_t reason) {
            s_MSG msg;
            memset(&msg, 0, sizeof(s_MSG));
            msg.msg_type = MSG_TYPE_LOST_COLONY;
            msg.u.lost_colony.planet_idx = planet;
            msg.u.lost_colony.reason = reason;
            msg.u.lost_colony.leader_idx = -1;
            msg.u.lost_colony.colony_or_outpost = outpost;
            char text[600];
            MSG_::sprintf_msg(text, sizeof(text), &msg);
            GENDRAW::Message_Box(text);
        }

        struct s_lost_colony {
            int16_t planet;
            uint8_t outpost;
        };
        std::vector<s_lost_colony> s_lost_in_combat;
    } // namespace

    namespace {
        bool s_officer_panel_command = false;
    }

    void Set_Officer_Panel_Command(bool running) {
        s_officer_panel_command = running;
    }

    bool Officer_Panel_Command() {
        return s_officer_panel_command;
    }

    void Note_Colony_Lost_In_Combat(int16_t colony) {
        if (colony < 0 || colony >= MOX::NUM_COLONIES) {
            return;
        }
        const s_colony& c = MOX::colony[colony];
        const int16_t owner = c.owner;
        if (owner < 0 || owner >= MAX_PLAYERS || MOX::player[owner].objectives != PLAYER_OBJECTIVE_HUMAN ||
            (MOX::game_type >= 2 && MOX::player[owner].network_player_id != NETMOX::net.local_net_id)) {
            return; // a computer player's, or another human's in a network game
        }
        s_lost_in_combat.push_back({c.planet, (uint8_t)c.outpost_flag});
    }

    void Show_Colony_Lost_Notices() {
        std::vector<s_lost_colony> lost;
        lost.swap(s_lost_in_combat);
        for (const s_lost_colony& l : lost) {
            Show_Lost_Colony_Message(l.planet, l.outpost, 1); // Destroy_Colony's reason after a combat
        }
    }

    void Planet_Destroyed_Notice(int16_t planet, uint8_t outpost) {
        ERIC::Play_Planetary_Destruction_Flic();
        COMBFIND::messed_up_fleet_palette = 1;
        s_MSG msg;
        memset(&msg, 0, sizeof(s_MSG));
        msg.msg_type = MSG_TYPE_LOST_COLONY;
        msg.u.lost_colony.planet_idx = planet;
        msg.u.lost_colony.reason = 2; // destroyed (Destroy_Colony's reason for a stellar converter)
        msg.u.lost_colony.leader_idx = -1;
        msg.u.lost_colony.colony_or_outpost = outpost;
        char text[600];
        MSG_::sprintf_msg(text, sizeof(text), &msg);
        GENDRAW::Message_Box(text);
    }

    // Play-test (owner's game, 2026-12-05): a control command (the test tools' nq) that brought up
    // a classic box (buy's "spend ... BC?") waited for a click the blocked control channel could
    // not send. While one runs, the boxes are answered at once (Yes, or dismissed) and noted.
    namespace {
        int s_control_depth = 0;
        std::vector<std::string> s_control_notes;
    } // namespace

    Control_Command_Scope::Control_Command_Scope() {
        ++s_control_depth;
    }

    Control_Command_Scope::~Control_Command_Scope() {
        --s_control_depth;
    }

    bool Control_Answers(const std::string& note) {
        if (s_control_depth <= 0) {
            return false;
        }
        s_control_notes.push_back(note);
        MOX::FULL_DRAW_SCREEN_FLAG = 1;
        return true;
    }

    std::vector<std::string> Take_Control_Notes() {
        std::vector<std::string> notes;
        notes.swap(s_control_notes);
        return notes;
    }

    bool Message(const char* title, const char* raw_text, uint16_t timeout_ticks) {
        if (Control_Answers(std::string("message: ") + Without_Paragraph_Codes(raw_text))) {
            return true;
        }
        if (!Claimed_Kind(KIND_MESSAGE)) {
            return false;
        }
        const std::string cleaned = Without_Paragraph_Codes(raw_text);
        const char* text = cleaned.c_str();
        std::string fields;
        if (title != nullptr) {
            fields += "\"title\":" + Json_Quote(Utf8(title));
        }
        if (timeout_ticks != 0) {
            fields += std::string(fields.empty() ? "" : ",") + "\"timeout_ticks\":" + std::to_string(timeout_ticks);
            // WP6.6: a timed box closes by itself after its ticks (about 55 ms each:
            // specs/config/main.json5 confirm_battle_message_timeout), as the legacy box does. In
            // network games these come during the turn (an attack's notice to the defender), and
            // WP6.1 had shown them legacy, behind the native next-turn wait, where nobody could
            // click them and the battle never started. The default 32767 is about 30 minutes, as
            // in MOO2 1.50: in practice a click.
            const uint32_t ms = (uint32_t)timeout_ticks * 55u;
            fields += ",\"timeout_ms\":" + std::to_string(ms);
        }
        (void)Ask("message", text, fields);
        MOX::FULL_DRAW_SCREEN_FLAG = 1; // as Do_Text_Box leaves it
        return true;
    }

    bool Confirm(const char* text, int16_t* answer) {
        if (Control_Answers(std::string("confirm (yes): ") + (text != nullptr ? text : ""))) {
            *answer = 1;
            return true;
        }
        if (!Claimed_Kind(KIND_CONFIRM)) {
            return false;
        }
        *answer = Ask("confirm", text, "") != 0 ? 1 : 0;
        MOX::FULL_DRAW_SCREEN_FLAG = 1; // as Confirmation_Box leaves it
        return true;
    }

    bool Text_Input(const char* prompt, char* text, size_t text_size, int16_t max_chars, int8_t* accepted) {
        if (!Claimed_Kind(KIND_TEXT) || text == nullptr || text_size == 0) {
            return false;
        }
        const std::string fields = "\"value\":" + Json_Quote(Utf8(text)) + ",\"max_chars\":" + std::to_string(max_chars);
        const int32_t ok = Ask("text", prompt, fields);
        std::string answer;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            answer = s_answer_text;
        }
        *accepted = ok != 0 ? 1 : 0;
        if (ok != 0) {
            // The game's text is its own 8-bit set: keep the printable ASCII the input box takes.
            std::string kept;
            for (const char c : answer) {
                if (c >= 0x20 && c < 0x7F && (int)kept.size() < max_chars) {
                    kept.push_back(c);
                }
            }
            strlcpy(text, kept.c_str(), text_size);
        }
        MOX::FULL_DRAW_SCREEN_FLAG = 1;
        return true;
    }

    bool Warning(const char* text) {
        if (Control_Answers(std::string("warning: ") + (text != nullptr ? text : ""))) {
            return true;
        }
        if (!Claimed_Kind(KIND_WARNING)) {
            return false;
        }
        (void)Ask("warning", text, "");
        return true;
    }

    bool Choose(const char* title, const char* list, int32_t item_size, const uint8_t* flags, int8_t* selected, int16_t* answer, const int16_t* helps) {
        if (!Claimed_Kind(KIND_CHOOSE) || list == nullptr || item_size <= 0) {
            return false;
        }
        std::string options;
        int16_t count = 0;
        for (const char* item = list; *item != '\0'; item += item_size, ++count) {
            const bool enabled = flags == nullptr || flags[count] != 0;
            options += std::string(count == 0 ? "" : ",") + "{\"text\":" +
                Json_Quote(Utf8(std::string(item, strnlen(item, (size_t)item_size)).c_str())) +
                ",\"enabled\":" + (enabled ? "true" : "false") +
                (helps != nullptr && helps[count] > 0 ? ",\"help\":" + Json_Quote(Application_Help(helps[count])) : std::string()) + "}";
        }
        std::string fields = "\"options\":[" + options + "]";
        if (selected != nullptr) {
            fields += ",\"selected\":" + std::to_string(*selected);
        }
        while (true) {
            const int32_t value = Ask("choose", title, fields);
            // The legacy list ignores clicks on disabled items: ask again.
            if (value < 0 || value >= count) {
                *answer = -1;
                return true;
            }
            if (flags == nullptr || flags[value] != 0) {
                *answer = (int16_t)value;
                if (selected != nullptr) {
                    *selected = (int8_t)value;
                }
                return true;
            }
        }
    }

    bool Popup(const char* popup, const char* text, const std::string& fields, int32_t* answer) {
        if (!Claimed_Kind(KIND_POPUP)) {
            return false;
        }
        const std::string all = "\"popup\":" + Json_Quote(popup) + (fields.empty() ? "" : ",") + fields;
        const int32_t value = Ask("popup", text != nullptr ? text : "", all);
        if (answer != nullptr) {
            *answer = value;
        }
        MOX::FULL_DRAW_SCREEN_FLAG = 1; // as the legacy popups leave it
        return true;
    }

    // WP6.8: a popup answered with text (a JSON choice: the network race pick).
    bool Popup_Text(const char* popup, const char* text, const std::string& fields, int32_t* answer, std::string* answer_text) {
        if (!Claimed_Kind(KIND_POPUP)) {
            return false;
        }
        const std::string all = "\"popup\":" + Json_Quote(popup) + (fields.empty() ? "" : ",") + fields;
        const int32_t value = Ask("popup", text != nullptr ? text : "", all);
        if (answer != nullptr) {
            *answer = value;
        }
        if (answer_text != nullptr) {
            std::lock_guard<std::mutex> lock(s_mutex);
            *answer_text = s_answer_text;
        }
        MOX::FULL_DRAW_SCREEN_FLAG = 1;
        return true;
    }

    void Click_Sound() {
        if (s_clicks < 4) {
            ++s_clicks;
        }
    }

    void Play_Game_Sound(int16_t sound, int32_t tag, int32_t pitch) {
        std::lock_guard<std::mutex> lock(s_game_sound_mutex);
        if (sound >= 0 && sound < 256 && s_game_sounds.size() < 64) {
            s_game_sounds.push_back({sound, tag, pitch});
        }
    }

    void Fade_Game_Sound(int32_t tag, int32_t ticks) {
        std::lock_guard<std::mutex> lock(s_game_sound_mutex);
        if (s_game_sounds.size() < 64) {
            s_game_sounds.push_back({-1, tag, ticks});
        }
    }

    bool Popups_Native() {
        return Claimed_Kind(KIND_POPUP);
    }

    // ---- WP6.5: the network next-turn wait (netturn.cpp) ----
    namespace {
        std::atomic<bool> s_net_wait_active{false}; // read by the frontend's thread (Live_View_Shown)
        bool s_net_turn = false; // inside NETTURN::Net_Next_Turn (Net_Wait_Begin .. Net_Wait_End)
        uint32_t s_net_wait_ticks = 0;

        // The legacy "Network Players" screen's content: the humans, who has ended the turn, the
        // chat lines (CHAT::chat_info, filled by Receive_Chat_Msg).
        std::string Net_Wait_Json(bool active) {
            std::string json = "{\"active\":" + std::string(active ? "true" : "false");
            if (!active || MOX::player == nullptr) {
                return json + "}";
            }
            json += ",\"stardate\":" + std::to_string((int)MOX::stardate) + ",\"me\":" + std::to_string((int)MOX::PLAYER_NUM);
            json += ",\"players\":[";
            bool first = true;
            for (int16_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
                const s_player& player = MOX::player[p];
                if (player.objectives != PLAYER_OBJECTIVE_HUMAN || player.eliminated != 0) {
                    continue;
                }
                json += std::string(first ? "" : ",") + "{\"player\":" + std::to_string(p) +
                    ",\"name\":" + Json_Quote(Utf8(player.name)) + ",\"race\":" + Json_Quote(Utf8(player.race_name)) +
                    ",\"color\":" + std::to_string((int)player.color) +
                    ",\"done\":" + (NETMOX::net.players_hit_next_turn[p] != 0 ? "true" : "false") +
                    // Item 64: what the player is doing (net_status.h), for the waiting room.
                    ",\"status\":\"" + net_status::Key(net_status::For_Player(p, NETMOX::net.players_hit_next_turn[p] != 0)) + "\"}";
                first = false;
            }
            // The session's chat (play-test 2026-11-29: net_chat.cpp keeps every line, not only
            // those that arrive while this wait is up).
            json += "],\"chat\":" + net_chat::Lines_Array(); // every conversation's (WP6.13: each line has "conv")
            return json + "}";

        }
    } // namespace

    void Net_Wait_Refresh() {
        if (s_net_wait_active) {
            Post_Snapshot_Json("net_wait", Net_Wait_Json(true));
        }
    }

    bool Net_Wait_Tick() {
        // The whole network turn, not only while current_screen says SCREEN_NET_NEXT_TURN: a battle
        // in the middle of it leaves current_screen changed, and the rest of the wait (the other
        // players' battles, the host's turn) fell back to the legacy screen (WP6.6).
        if (!(s_net_turn || MOX::current_screen == SCREEN_NET_NEXT_TURN) || !Claimed_Kind(KIND_NET_WAIT)) {
            return false;
        }
        if (!s_net_wait_active) {
            s_net_wait_active = true;
            s_net_wait_ticks = 0;
            Drop_Legacy_Input();
        }
        Tick(); // the network (RUSS::Mox_Update -> NETMOX::Mox_Net_Update), music, sounds
        Serve_Sprites(5);
        std::deque<s_command> commands;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            commands.swap(s_commands);
        }
        bool changed = false;
        for (s_command& command : commands) {
            std::string result = Run_Command(SCREEN_NET_NEXT_TURN, command.id, command.json);
            changed = true;
            std::lock_guard<std::mutex> lock(s_mutex);
            s_results.push_back(std::move(result));
        }
        if (changed || s_net_wait_ticks++ % 10 == 0) {
            Post_Snapshot_Json("net_wait", Net_Wait_Json(true));
            host::On_Publish();
        }
        SDL_Delay(10); // the legacy loop waited on the frame; here nothing else paces it
        return true;
    }

    // WP6.7: a scene waiting on another machine (network diplomacy's handshake and listen mode):
    // no request is open, so the scene's state comes as a "scene_live" snapshot, and commands
    // (dip_listen) are run here, as Net_Wait_Tick does for the next-turn wait.
    namespace {
        bool s_scene_live = false;
        uint32_t s_scene_live_ticks = 0;
        std::string s_scene_live_last;
    } // namespace

    void Scene_Live_Tick(const std::string& json) {
        if (!s_scene_live) {
            s_scene_live = true;
            s_scene_live_ticks = 0;
            s_scene_live_last.clear();
            Drop_Legacy_Input();
        }
        Tick();
        Serve_Sprites(5);
        std::deque<s_command> commands;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            commands.swap(s_commands);
        }
        for (s_command& command : commands) {
            std::string result = Run_Command(MOX::current_screen, command.id, command.json);
            std::lock_guard<std::mutex> lock(s_mutex);
            s_results.push_back(std::move(result));
        }
        if (json != s_scene_live_last || s_scene_live_ticks++ % 20 == 0) {
            s_scene_live_last = json;
            Post_Snapshot_Json("scene_live", json);
            host::On_Publish();
        }
        SDL_Delay(10);
    }

    void Scene_Live_End() {
        if (!s_scene_live) {
            return;
        }
        s_scene_live = false;
        Post_Snapshot_Json("scene_live", "{\"active\":false}");
        host::On_Publish();
    }

    // WP6.8: the network setup's waits as a native view ("net_setup" claimed): the legacy status
    // screens (MULTPLAY's generic info screens, the host's waiting-for-joiners screen) call this
    // instead of drawing. It ticks, runs commands (net_setup_start) and posts the "net_setup"
    // snapshot; the frontend hides the view when the snapshots stop (the legacy loop is over).
    namespace {
        uint32_t s_net_setup_ticks = 0;
        std::string s_net_setup_last;
        std::atomic<bool> s_net_setup_start{false};
        std::mutex s_net_setup_mutex;
        std::string s_net_setup_action; // join | cancel (the join list), with its index
        int32_t s_net_setup_index = -1;
    } // namespace

    bool Net_Setup_Tick(const std::string& json) {
        if (!Claimed_Kind(KIND_NET_SETUP)) {
            return false;
        }
        Tick();
        Serve_Sprites(5);
        std::deque<s_command> commands;
        {
            std::lock_guard<std::mutex> lock(s_mutex);
            commands.swap(s_commands);
        }
        for (s_command& command : commands) {
            std::string result = Run_Command(MOX::current_screen, command.id, command.json);
            std::lock_guard<std::mutex> lock(s_mutex);
            s_results.push_back(std::move(result));
        }
        if (json != s_net_setup_last || s_net_setup_ticks++ % 10 == 0) {
            s_net_setup_last = json;
            Post_Snapshot_Json("net_setup", json);
            host::On_Publish();
        }
        SDL_Delay(10);
        return true;
    }

    bool Net_Setup_Shown() {
        return Claimed_Kind(KIND_NET_SETUP);
    }

    bool Live_View_Shown() {
        return s_net_wait_active.load();
    }

    void Net_Setup_Request_Start() {
        s_net_setup_start = true;
    }

    bool Net_Setup_Take_Start() {
        return s_net_setup_start.exchange(false);
    }

    void Net_Setup_Request_Action(const std::string& action, int32_t index) {
        std::lock_guard<std::mutex> lock(s_net_setup_mutex);
        s_net_setup_action = action;
        s_net_setup_index = index;
    }

    bool Net_Setup_Take_Action(std::string* action, int32_t* index) {
        std::lock_guard<std::mutex> lock(s_net_setup_mutex);
        if (s_net_setup_action.empty()) {
            return false;
        }
        *action = s_net_setup_action;
        *index = s_net_setup_index;
        s_net_setup_action.clear();
        s_net_setup_index = -1;
        return true;
    }

    void Net_Wait_Begin() {
        s_net_turn = true;
    }

    void Net_Wait_End() {
        s_net_turn = false;
        if (!s_net_wait_active) {
            return;
        }
        s_net_wait_active = false;
        Post_Snapshot_Json("net_wait", Net_Wait_Json(false));
        host::On_Publish();
    }

    bool Scenes_Native() {
        // WP6.1: a scene window (the research room, the GNN) opens over the native galaxy, which
        // is single player only; over the legacy galaxy of a hotseat or network game it never
        // showed and the turn waited on it (Godot joiner, 2026-11-29).
        return Galaxy_Game_Type() && Popups_Native();
    }

    void Hold_Music(int16_t music_id) {
        if (music_id < 0 && s_music_hold.load() >= 0) {
            s_music_release = true;
        }
        s_music_hold = music_id;
    }

    void Set_Scene(std::function<std::string()> describe, std::function<void()> tick) {
        s_scene = std::move(describe);
        s_scene_tick = std::move(tick);
    }

    void Clear_Scene() {
        s_scene = nullptr;
        s_scene_tick = nullptr;
    }

    bool Combat_Native() {
        // WP6.4: hotseat battles with a human side, two humans at one machine included (the view
        // follows whose ship acts). WP6.6 (D32): network games: a battle runs on a machine only
        // when its player fights (Client_Combat_Loop), against the AI or another human in lockstep.
        return Claimed_Kind(KIND_COMBAT) &&
            (MOX::game_type == 0 || MOX::game_type == 2 || MOX::game_type == 3 || (MOX::game_type == 1 && hotseat::Battle_Native()));
    }

    bool Animate_Native() {
        return Combat_Native() && Claimed_Kind(KIND_ANIMATE);
    }

    void Ask_Animate(const std::string& fields) {
        if (Animate_Native()) {
            Ask("animate", "", fields);
        }
    }

    int32_t Ask_Combat(const std::string& fields, std::string* answer) {
        const int32_t value = Ask("combat", "", fields);
        if (answer != nullptr) {
            std::lock_guard<std::mutex> lock(s_mutex);
            *answer = s_answer_text;
        }
        return value;
    }

    namespace {
        std::string s_scene_snapshot_last; // Post_Scene_Snapshot (game thread)
    }

    void Post_Scene_Snapshot(const char* name) {
        if (!s_scene || name == nullptr) {
            return;
        }
        std::string state = s_scene();
        if (state == s_scene_snapshot_last) {
            return;
        }
        s_scene_snapshot_last = state;
        std::string snapshot = "{\"snapshot\":" + Json_Quote(name) + ",\"seq\":" + std::to_string(++s_snapshot_seq) +
            ",\"result\":" + state + "}";
        std::lock_guard<std::mutex> lock(s_mutex);
        s_snapshots.push_back(std::move(snapshot));
    }

    void Serve_Sprites_Now(uint64_t budget_ms) {
        Serve_Sprites(budget_ms);
    }

    void Post_Snapshot_Json(const char* name, const std::string& json) {
        s_scene_snapshot_last.clear();
        std::string snapshot = "{\"snapshot\":" + Json_Quote(name) + ",\"seq\":" + std::to_string(++s_snapshot_seq) +
            ",\"result\":" + json + "}";
        std::lock_guard<std::mutex> lock(s_mutex);
        s_snapshots.push_back(std::move(snapshot));
    }

    bool Todo_Native() {
        // WP6.1: the to-do list lives on the native galaxy, which is single player only
        // (Native_Allowed). In hotseat and network games the legacy galaxy shows these prompts.
        return Galaxy_Game_Type() && Claimed_Kind(KIND_TODO);
    }

    std::string Leader_Json(int16_t leader, int16_t owner) {
        if (MOX::leaders == nullptr || leader < 0 || leader >= MAX_LEADERS) {
            return "{}";
        }
        return commands::internal::Leader_Card_Json(leader, owner);
    }

    std::string System_Json(int16_t star) {
        if (MOX::star == nullptr || star < 0 || star >= MOX::NUM_STARS) {
            return "{}";
        }
        return commands::internal::System_Json(star);
    }

    std::string Potential_Json(int16_t planet) {
        if (MOX::planet == nullptr || planet < 0 || planet >= MOX::planet_count) {
            return std::string();
        }
        return commands::internal::Potential_Json(planet);
    }

    std::string Research_Json() {
        if (MOX::player == nullptr) {
            return "{}";
        }
        return commands::internal::Research_Json();
    }

    std::string Application_Help(int16_t app) {
        return commands::internal::Application_Help(app);
    }

    bool Apply_Research_Choice(int32_t field, int32_t app) {
        return MOX::player != nullptr && commands::internal::Apply_Research_Choice(field, app);
    }

    std::string Special_Description(int16_t special) {
        if (special <= 0 || special >= SYSTEM_SPECIAL_COUNT) {
            return std::string();
        }
        return commands::internal::Special_Description(special);
    }

    std::string Quote_Utf8(const std::string& text) {
        return Json_Quote(text);
    }

    std::string Quote(const char* text) {
        return Json_Quote(Utf8(text != nullptr ? text : ""));
    }

    void Refresh_Snapshots_For_Test(int16_t screen) {
        Refresh_Snapshots(screen);
    }

    std::string Run_Command_For_Test(int16_t screen, const std::string& json) {
        return Run_Command(screen, 0, json);
    }

} // namespace antares::native
