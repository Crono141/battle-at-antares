#pragma once

// WP3.1b, gate G5 (PLAN section 4, "Phase 3"): native screens and the command bridge.
//
// MOX2::Screen_Control asks Run_Screen before calling a screen's legacy handler. When the frontend
// has claimed that SCREEN_* and the game state allows it, the game thread runs the native loop
// instead: it executes the frontend's commands (each calls the same rules functions the legacy
// screen called), answers its queries and keeps sound, network and exit checks running, until a
// command changes MOX::current_screen. Everything else falls back to the legacy handler, whose
// frames the frontend shows as a texture.
//
// Blocking rules code asks the player through requests: the generic dialogs (TEXTBOX, GENDRAW,
// fields::Get_List_Field) post one and wait for the answer when the frontend has claimed that kind,
// else they run the old popup.
//
// Threading: Run_Screen, the request calls and Update_Packages run on the game thread. The frontend calls
// the rest from its own thread; they only touch queues behind a mutex, never game memory.
//
// Commands, queries, results, snapshots and requests are JSON text, so any frontend can speak them.
// The contract is notes/antares/native-bridge.md, "The interface" (WP3.2b); the verbs themselves
// are one table in antares/commands.h, which the native loop, the control channel and the tests
// share. This file adds the bridge verbs "watch" and "unwatch" (snapshots).

#include "antares/sprites.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace antares::native {

    // ---- Frontend side (any thread) ----

    // The frontend says which SCREEN_* values it shows natively.
    void Claim_Screen(int16_t screen, bool claimed);
    // The request kinds the frontend answers itself ("message", "confirm", "warning", "choose");
    // the others keep the legacy popup. An empty list hands every kind back.
    void Claim_Requests(const std::vector<std::string>& kinds);

    // The control channel (ANTARES_CONTROL, input scripts) acts as the frontend in the SDL build:
    // with it attached, claimed screens run natively and claimed requests wait for its answers,
    // with no Godot host.
    void Attach_Control(bool attached);
    bool Control_Attached();

    // Queues a command; returns its id (results carry it back).
    uint64_t Send_Command(const std::string& json);
    bool Take_Result(std::string* json);

    // The SCREEN_* the native loop is running, or -1 while a legacy handler runs.
    int16_t Native_Screen();
    // Counts native screen entries, so a frontend notices a return to the same screen that
    // happened between two of its frames (a quiet turn leaves the galaxy and comes back in
    // under one frame).
    uint64_t Native_Visit();
    // The legacy frame generation (host::Frame_Generation) when the native loop last handed over to
    // a legacy screen. Until a newer frame arrives, the legacy frame still shows what was on screen
    // before the native view took over (the old galaxy), so the frontend keeps its native view up.
    uint64_t Leave_Frame_Generation();
    // Input polls (antares::input_trace) counted when the native view handed over, and now. The
    // legacy screen has drawn and presented once it has polled twice since.
    uint64_t Leave_Polls();
    uint64_t Polls();

    struct s_request {
        uint64_t id = 0;
        std::string kind; // "message", "confirm", "warning", "choose", "text"
        std::string text; // UTF-8
        std::string json; // the whole request, as the contract describes it
    };
    bool Take_Request(s_request* request);
    // True while the game thread waits for the answer to a request.
    bool Request_Pending();
    // value: 1 for OK or Yes, 0 for No; for "choose" the option's index, or -1 to cancel.
    void Answer_Request(uint64_t id, int32_t value);
    /** Answers a "text" request: `value` 1 accepted (with `text`), 0 cancelled. */
    void Answer_Request_Text(uint64_t id, int32_t value, const std::string& text);

    // Snapshots of watched queries ({"verb": "watch", "what": "empire"}): the game thread re-runs
    // each one while a native screen runs and posts it when its answer changed.
    bool Take_Snapshot(std::string* json);

    // The auto next turn's notice (owner, 2026-11-13): with End Of Turn Wait off, quiet turns pass
    // by themselves and the game shows "<race>: Stardate N" over a mini galaxy each turn
    // (MAINSCR2's auto branch). Set_Turn_Notice (game thread) posts it, refreshing the watched
    // queries so a native galaxy follows the turns; "" when the turns stop. Take_Turn_Notice
    // hands a change to the frontend; the notice also ends once the game is on another screen
    // than the turn's (a combat, the turn summary).
    void Set_Turn_Notice(const char* text);
    bool Take_Turn_Notice(std::string* text);
    // A film that plays in a box over the screen (SMACK::Play_Cinematic without its fade: the
    // dimensional portal, planet destruction, Orion taken, the Antarans' attack, the amoeba; WP3.11b,
    // owner 2026-11-19): its 1x rectangle while it plays, an empty one when it ends. The frontend
    // shows that part of the game's frames in a window sized to the film, over the native galaxy.
    void Set_Film(int32_t x, int32_t y, int32_t width, int32_t height);
    bool Take_Film(int32_t rect[4]);
    // The frontend's click on those turns: they stop at the next turn's input check, as a click
    // or Esc on the legacy galaxy stops them (MAINSCR's auto mode). Taken once (game thread).
    void Stop_Auto_Turns();
    bool Take_Auto_Turn_Stop();

    // The game's art as images (antares/sprites.h, WP3.3a): queues one LBX entry; the game thread
    // exports it while a native screen runs, and Take_Sprite hands it out with the request's id.
    uint64_t Request_Sprite(const std::string& lbx, int32_t entry);
    bool Take_Sprite(uint64_t* id, sprites::s_sprite* sprite);

    // Godot resource packs (or zips) from the enabled packages' godot/ folders, lowest priority
    // first, so loading them in order lets the highest-priority package win. The generation
    // changes when the package set changes.
    std::vector<std::string> Resource_Packs(uint64_t* generation);

    // The enabled packages' ids, highest priority first (D26: the frontend looks for a frontend
    // package among them). Changes with the same generation as Resource_Packs.
    std::vector<std::string> Packages();

    // ---- Game side (game thread) ----

    // Called by Screen_Control before a screen's handler. Returns true when the screen ran
    // natively (MOX::current_screen then names the next screen).
    bool Run_Screen(int16_t screen);

    // The galaxy will run natively when the game gets there (a frontend claims it and it's
    // allowed). Reports_Screen then skips its fade into the legacy galaxy, which showed for a frame
    // before the native one after a load (owner, 2026-11-12).
    bool Galaxy_Will_Be_Native();

    // True when the frontend wants this screen natively and may have it now. A legacy handler that
    // can be left between inputs (Main_Screen) checks it and returns to the dispatcher.
    bool Wants_Screen(int16_t screen);
    // WP3.13: the Hall of Fame natively when the frontend claims it (score.cpp's one-line hook,
    // so the end of a game's entry flashes there too); false: the legacy screen runs.
    bool Run_Hall_Of_Fame(int16_t entry_to_flash);

    // The frontend shows the legacy screen's picture (or a question over its own view): the sounds
    // held since the game left the native view play now (sound::Hold_New_Sounds).
    void Release_Sounds();

    // A legacy tactical combat is on screen (owner, 2026-11-20: a boarding's result box went to the
    // native galaxy, which took the screen from the combat until its timeout): while one is, the
    // frontend claims no requests and the game draws its own boxes over the combat, as the
    // original. COMBINIT::Tactical_Combat holds one for its length.
    struct Legacy_Combat_Scope {
        Legacy_Combat_Scope();
        ~Legacy_Combat_Scope();
        Legacy_Combat_Scope(const Legacy_Combat_Scope&) = delete;
        Legacy_Combat_Scope& operator=(const Legacy_Combat_Scope&) = delete;
    };
    bool In_Legacy_Combat();
    // When the game last asked the frontend anything or had its answer (SDL ticks, ms); 0 never.
    // The combat watchdog (item 97) tells a battle that went quiet from one waiting for the player.
    uint64_t Last_Request_Ms();

    // The select-combat window's sides at `star` (the combat_fleet query), as a request field
    // ',"fleet":{...}': the game answers no queries while a popup waits, so it comes with it.
    std::string Combat_Fleet_Field(int16_t star, const std::vector<int16_t>& sides);
    // A colony's orbital and planetary defences, the planetary shield included (the select-combat
    // window's targets and the player's own colonies in it), by building name.
    std::vector<std::string> Colony_Defences(int16_t colony);
    // An enemy's stellar converter destroyed the player's colony on `planet` after a combat
    // (combfind.cpp): the destruction film and the lost-colony message at once, as the player's
    // own destruction of a planet and the network path show it (owner, 2026-11-21: nothing showed).
    void Planet_Destroyed_Notice(int16_t planet, uint8_t outpost);
    // A colony emptied in a combat (its population and buildings all gone, combat.cpp and
    // combat_lifecycle.cpp remove it silently; owner, 2026-11-21: "no popup or message"): when
    // the player's own, its lost-colony message is kept and shown once the combat screen is gone
    // (Show_Colony_Lost_Notices, after the combat in combfind.cpp).
    void Note_Colony_Lost_In_Combat(int16_t colony);
    // The Leaders panel's commands run the Leaders screen's code without its screen: its boxes
    // must not redraw the screen behind them (OFFICER::Officer_Screen_User_Box; owner,
    // 2026-11-21: assigning a ship officer crashed in Draw_Officer_Screen_To_Back, its art never
    // loaded). Set while such a command runs.
    void Set_Officer_Panel_Command(bool running);
    bool Officer_Panel_Command();
    void Show_Colony_Lost_Notices();

    // Requests from the game's generic dialogs (WP3.2b). Each returns true when the frontend
    // answered, so the legacy popup is skipped; false when no frontend claimed that kind.
    // TEXTBOX::Do_Text_Box (GENDRAW::Message_Box, Text_Box, Timed_Text_Box, User_Box 0, 2, 4, 5):
    // While one lives (a control command for the test tools runs), the game's message, warning and
    // confirmation boxes are answered at once (confirm: Yes) and their texts kept for the reply.
    struct Control_Command_Scope {
        Control_Command_Scope();
        ~Control_Command_Scope();
        Control_Command_Scope(const Control_Command_Scope&) = delete;
        Control_Command_Scope& operator=(const Control_Command_Scope&) = delete;
    };
    bool Control_Answers(const std::string& note);
    std::vector<std::string> Take_Control_Notes();
    bool Message(const char* title, const char* text, uint16_t timeout_ticks);
    // GENDRAW::Confirmation_Box (User_Box 1): *answer is 1 for Yes, 0 for No.
    bool Confirm(const char* text, int16_t* answer);
    /** The game's text input box as a "text" request (`prompt`, the current `text`, at most
     * `max_chars`); false when the frontend doesn't answer them. `accepted`: 0 when cancelled. */
    bool Text_Input(const char* prompt, char* text, size_t text_size, int16_t max_chars, int8_t* accepted);
    // GENDRAW::Message_Box_Exploding (Warning_Box, User_Box 3):
    bool Warning(const char* text);
    // fields::Get_List_Field: `list` holds items of `item_size` bytes up to an empty one; `flags`
    // (may be null) marks enabled items. *answer is the item, or -1; *selected follows it.
    // `helps` (may be null): each item's tech application, whose help text a right click shows.
    bool Choose(const char* title, const char* list, int32_t item_size, const uint8_t* flags, int8_t* selected, int16_t* answer, const int16_t* helps = nullptr);

    // The legacy popups that draw their own window (WP3.4, owner 2026-11-13: leader level, leader
    // for hire, turn summary, bombing...): a "popup" request whose "popup" field names it and whose
    // other fields carry its data (JSON members, without braces). False when no frontend claims
    // "popup": the legacy window then draws. `answer`: the frontend's value (a button's index).
    bool Popup(const char* popup, const char* text, const std::string& fields, int32_t* answer);
    // WP6.8: as Popup, with the frontend's answer text (a JSON choice) too.
    bool Popup_Text(const char* popup, const char* text, const std::string& fields, int32_t* answer, std::string* answer_text);
    // A frontend answers "popup" requests (a legacy window can skip its own drawing up front).
    bool Popups_Native();
    // WP6.5: the network next-turn wait as a native view ("net_wait" claimed): called from
    // MULTPLAY::Chat_Box_Input_Loop, which the wait spins on; pumps the network, runs the
    // frontend's commands (net_chat) and posts the "net_wait" snapshot instead of drawing. False
    // when the legacy screen should draw. Net_Wait_End: after Net_Next_Turn (the dispatcher).
    bool Net_Wait_Tick();
    void Net_Wait_Begin(); // before Net_Next_Turn: its waits are native until Net_Wait_End
    // WP6.7: one pass of a scene's wait on another machine (network diplomacy): ticks, runs
    // commands, posts `json` as the "scene_live" snapshot. Scene_Live_End: {"active": false}.
    void Scene_Live_Tick(const std::string& json);
    void Scene_Live_End();
    // WP6.8: one pass of a network setup wait as the native "net_setup" view (claimed): false when
    // the legacy screen should draw. The host's START NET GAME comes as net_setup_start.
    bool Net_Setup_Tick(const std::string& json);
    bool Net_Setup_Shown(); // the frontend shows the net_setup view (the legacy screen needn't draw)
    // WP6.10: the network wait's live view stands in for the legacy screen, which never draws
    // under it: the frontend mustn't hold its input waiting for that screen's first frame (it held
    // the wait's chat and pastime for 10 s).
    bool Live_View_Shown();
    void Net_Setup_Request_Start();
    bool Net_Setup_Take_Start();
    // The join list's choice (net_setup_choose: "join" with the game's index, or "cancel").
    void Net_Setup_Request_Action(const std::string& action, int32_t index);
    bool Net_Setup_Take_Action(std::string* action, int32_t* index);
    void Net_Wait_End();
    // Item 64: the wait's snapshot again now (another player's status arrived while this machine
    // isn't in the wait's own loop, e.g. waiting for a battle to start); nothing outside a wait.
    void Net_Wait_Refresh();
    // WP6.1: popups that open a scene window over the galaxy (research room, GNN): single player.
    bool Scenes_Native();
    // A scene window open behind the requests (owner, 2026-11-14: diplomacy as a native window):
    // while set, every request carries "scene_state", the JSON object `describe` returns at that
    // moment (the room, the ambassador, the current statement), so a frontend keeps the window
    // up and current under the scene's lists. `tick`, if given, runs as the game waits for each
    // answer (the scene's music: JIM's stream switch needs calling until it has faded across).
    // Game thread only.
    // Keeps STREAM.LBX track `music_id` playing (the game's Play_Streaming_Music, called every tick
    // of the native loop, as a legacy screen calls it from its draw); -1 lets go and the galaxy's
    // music comes back (Play_Background_Music). WP3.6: the design theme while a design is open.
    void Hold_Music(int16_t music_id);
    void Set_Scene(std::function<std::string()> describe, std::function<void()> tick = nullptr);
    void Clear_Scene();
    // A frontend keeps the start-of-turn to-do list (WP3.4d, "todo"): the reports chain parks its
    // items instead of showing them one by one (antares/todo.h).
    bool Todo_Native();
    // WP3.9a: space combat as a native scene (antares/combat_native.h). True when a frontend claims
    // "combat" requests and the battle is single player (network battles stay legacy).
    bool Combat_Native();
    // Posts a "combat" request (`fields`: JSON members without braces) and waits for the answer;
    // *answer gets the answer's text (the action, as JSON). Returns the answer's value.
    int32_t Ask_Combat(const std::string& fields, std::string* answer);
    // WP3.9d: the frontend plays combat effects ("animate" requests). Each effect is posted as an
    // "animate" request (`fields`: JSON members without braces, "event" the effect) and the rules
    // wait until the frontend has played it (or skipped it). Without a claim nothing is asked, so
    // scripts that claim only "combat" see no change.
    bool Animate_Native();
    void Ask_Animate(const std::string& fields);
    // Posts the current scene state (Set_Scene) as snapshot `name` when it changed since the last
    // post, so a frontend follows steps that ask nothing (AI turns, a ship's move, step by step).
    void Post_Scene_Snapshot(const char* name);
    // Posts `json` as snapshot `name` unconditionally (the scene's end).
    void Post_Snapshot_Json(const char* name, const std::string& json);
    // Exports queued sprites for at most `budget_ms` (a native scene that runs inside legacy code: combat).
    void Serve_Sprites_Now(uint64_t budget_ms);
    // A native button was pressed: the game's click sound, played by the game thread while a
    // native screen runs or a request waits (any thread).
    void Click_Sound();
    // WP3.9 stage 1: a game sound the frontend plays (a native battle's beams), by the game thread
    // as the click. `tag` >= 0 names it for a later Fade_Game_Sound; `pitch` bends it
    // (sound::Pitch_Bend_Sound; 0 none). Any thread.
    void Play_Game_Sound(int16_t sound, int32_t tag, int32_t pitch);
    // Fades the sound played with `tag` over `ticks` (sound::Fadeout_Sound), as the game fades a
    // beam's firing sound when it stops.
    void Fade_Game_Sound(int32_t tag, int32_t ticks);
    // A leader's card as JSON (name, title, level, type, portrait, skills), for popups' fields.
    std::string Leader_Json(int16_t leader, int16_t owner);
    /** The `system` query's answer for `star` (planets, orbits, fleets) as JSON, for the popups that
     * zoom into a system (WP3.4c: queries don't run while a request waits). "{}" without a game. */
    std::string System_Json(int16_t star);
    // The `potential_colony` answer for a planet, or "" for a gas giant.
    std::string Potential_Json(int16_t planet);
    // The `research` query's answer (the research window's picker, owner 2026-11-14), and a
    // choice from it applied as the change-research screen does (false: not a choice).
    std::string Research_Json();
    // An application's help text (HELP.LBX's record body), UTF-8.
    std::string Application_Help(int16_t app);
    bool Apply_Research_Choice(int32_t field, int32_t app);
    // A system special's description (read from its file: MAINPUPS::System_Special_Desc's cached
    // pointer goes stale), UTF-8; "" when there is none.
    std::string Special_Description(int16_t special);
    // A game string as a JSON string (quoted, UTF-8).
    std::string Quote(const char* text);
    // Text already in UTF-8 as a JSON string.
    std::string Quote_Utf8(const std::string& text);

    // Called by Screen_Control between screens: refreshes Resource_Packs when packages changed.
    void Update_Packages();

    // Test seams (tests/unit/native_test.cpp): the command interpreter without the loop, and one
    // snapshot refresh.
    std::string Run_Command_For_Test(int16_t screen, const std::string& json);
    void Refresh_Snapshots_For_Test(int16_t screen);

} // namespace antares::native
