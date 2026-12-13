#pragma once

// Shared by the files that fill the command table (commands.cpp, galaxy_queries.cpp).

#include "antares/commands.h"

#include <optional>
#include <string>
#include <vector>

struct s_ship_design;
struct s_help_record;

namespace antares::commands::internal {

    // Game text (CP850, with colour and layout control bytes) as clean UTF-8.
    std::string Utf8(const char* text, size_t max_length);
    // An application's help text (HELP.LBX), empty if none (colony_queries.cpp).
    std::string Application_Help(int16_t app);
    // A help record's body (CP850, the help box's markup) as plain UTF-8 for the native views
    // (item 73): a leading "Cost[n]" (a race pick's cost, may be negative) goes to `cost`;
    // a "^" line is a bullet ("•  "); a line that starts at a column stop ("\aX13.") continues
    // the line before it; a line with several stops is a table row (cells split by tabs); a tab
    // inside a sentence is a space; other control bytes are dropped (colony_queries.cpp).
    std::string Help_Text(const char* text, size_t max_length, std::optional<int>* cost = nullptr);
    // Record-table LBX entries (the help LBX): one record's bytes as UTF-8, the record count, and
    // a whole help record (colony_queries.cpp).
    std::string Lbx_Record(const char* lbx, int32_t entry, uint16_t record, size_t offset, size_t length);
    uint16_t Lbx_Record_Count(const char* lbx, int32_t entry);
    bool Lbx_Record_Bytes(const char* lbx, int32_t entry, uint16_t record, void* bytes, size_t length);
    bool Help_Record(uint16_t topic, s_help_record* record);
    // Fails `out` with "no_game" when no game is loaded.
    bool Have_Game(s_out& out);
    // A Titan or Doom Star hull needs its construction tech (owner, 2026-11-20: the interface
    // hides those designs and sizes until then; the original listed them and refused the build).
    inline bool Hull_Researched(int16_t player, int16_t size) {
        const int16_t app = size == SHIP_SIZE_TITAN ? TECH_APP_TITAN_CONSTRUCTION
            : size == SHIP_SIZE_DOOM_STAR           ? TECH_APP_DOOM_STAR_CONSTRUCTION
                                                    : -1;
        return app < 0 || MOX::player[player].tech_applications[app] == TECH_RESEARCH_STATUS_RESEARCHED;
    }

    // WP3.3a: the galaxy's queries and commands (galaxy_queries.cpp).
    void Add_Galaxy_Entries(std::vector<s_entry>* table);
    // WP3.3c: the fleet box and fleet orders (fleet_orders.cpp).
    void Add_Fleet_Entries(std::vector<s_entry>* table);
    // WP3.4: the colony pane (colony_queries.cpp).
    void Add_Colony_Entries(std::vector<s_entry>* table);
    void Add_Planet_Entries(std::vector<s_entry>* table);
    void Add_Fleet_Panel_Entries(std::vector<s_entry>* table);
    void Add_Empire_Panel_Entries(std::vector<s_entry>* table);
    // WP3.7: the Info panel (info_queries.cpp).
    void Add_Info_Entries(std::vector<s_entry>* table);
    // WP3.6: the Ship Design panel (design_queries.cpp).
    void Add_Design_Entries(std::vector<s_entry>* table);
    // A design's parts as the build list shows them (hull, shield, ..., weapons, specials).
    void Design_Parts(s_ship_design& design, s_out item);
    // A shield as the design screen gives it: each arc's strength (the class times the hull's
    // multiplier, more with Multi-Phased Shields) and the damage it blocks per hit (the class, more
    // with Hard Shields). 0 without a shield.
    int32_t Ship_Shield_Strength(int16_t size, int16_t shield, bool multi_phased);
    int32_t Ship_Shield_Blocked(int16_t shield, bool hard_shields);
    // The structure row's name: Reinforced Hull, or the standard structure.
    std::string Structure_Name(bool reinforced);
    // `parsecs_label` and `speed_label`: the drive's units as the original's ship view prints them
    // after the number (KENTEXT.LBX 15 and 17, with their leading space).
    void Drive_Unit_Labels(s_out out);
    void Weapon_Text(s_ship_weapons& weapon, char* text, size_t size);
    // `bonus_parts`: where a design's (ship_idx -1) or a ship's beam attack, beam defense and missile
    // evasion come from, as {stat: "attack" | "defense" | "evasion", name, value}, each stat's values
    // adding up to its total (INITSHIP::Combat_Bonus_Parts).
    void Combat_Bonus_Parts(const s_ship_design& design, int16_t ship_idx, s_out out);
    void Add_Save_Entries(std::vector<s_entry>* table);
    // WP3.4c: `preview_popup`, a developer verb (popup_preview.cpp).
    void Add_Preview_Entries(std::vector<s_entry>* table);
    // WP3.4d: the to-do list's query and commands (todo.cpp).
    void Add_Todo_Entries(std::vector<s_entry>* table);
    // WP3.13: the title screen, the new game and the Hall of Fame (lobby.cpp).
    void Add_Lobby_Entries(std::vector<s_entry>* table);
    // WP6.1b: the Multiplayer setup screen and its Load list (multiplayer_lobby.cpp).
    void Add_Multiplayer_Entries(std::vector<s_entry>* table);
    // WP6.4: the hotseat player switch (hotseat.cpp).
    void Add_Hotseat_Entries(std::vector<s_entry>* table);
    // The new game's multiplayer Accept: the network name, then hosting or the hotseat picks.
    void Finish_Multiplayer_New_Game(const std::string& net_game_name);
    // "name" for a network new game: empty when not given, else 1-8 printable characters.
    bool Multiplayer_Net_Name(const s_args& args, std::string* name, s_out& out);
    // A leader's card for native views and popups (galaxy_queries.cpp): name, title, level, type,
    // portrait, skills with bonuses for `owner`.
    void Leader_Card(int16_t leader_idx, int16_t owner, s_out g);
    std::string Leader_Card_Json(int16_t leader_idx, int16_t owner);
    // A system special's description (the discovery window's text), read from its file.
    std::string Special_Description(int16_t special);
    // The `system` query's answer for a star, as JSON (popups that zoom into a system).
    std::string System_Json(int16_t star);
    // The `potential_colony` answer for a planet as JSON, or "" for a gas giant (popups carry it).
    std::string Potential_Json(int16_t planet);
    // The `research` query's answer as JSON (the research window's picker carries it).
    std::string Research_Json();
    // A research choice as the change-research screen commits one; false if it isn't one of the
    // choices.
    bool Apply_Research_Choice(int32_t field, int32_t app);

} // namespace antares::commands::internal
