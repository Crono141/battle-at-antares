#pragma once
// WP3.13 (D30): the title screen, the new game and the Hall of Fame as native views (lobby.cpp).

#include <cstdint>
#include <string>

struct s_player;

namespace antares::lobby {
    // What the legacy screen does on entry that isn't drawing (the native loop calls it).
    void Enter(int16_t screen);
    // The Hall of Fame entry to flash: the new entry at the end of a game, or -1.
    int16_t Flash_Entry();
    void Set_Flash_Entry(int16_t entry);
    // WP6.1b: the saved multiplayer connection decides the game type (multiplayer_lobby.cpp).
    void Apply_Multiplayer_Connection();
    // WP6.8: the multiplayer race pick's answer ({"race", "color", "leader", "custom"?}); false
    // when it isn't one. `custom_json` is the custom picks' object, or empty.
    bool Parse_Race_Pick(const std::string& json, int* race, int* color, std::string* leader, std::string* custom_json);
    // The custom picks onto the player, as the new game's custom Accept: "" or the refusal text.
    std::string Apply_Custom_Race(const std::string& custom_json, s_player* player);
} // namespace antares::lobby
