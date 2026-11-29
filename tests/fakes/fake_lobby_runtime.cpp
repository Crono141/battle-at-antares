// WP3.13: lobby.cpp (title screen, new game, Hall of Fame) needs most of the game's new-game code;
// the bridge tests run without it, so its entries and entry steps are empty here.
#include "antares/commands_internal.h"
#include "antares/lobby.h"
#include "antares/hotseat.h"

namespace antares::lobby {
    void Enter(int16_t) {}
    int16_t Flash_Entry() {
        return -1;
    }
    void Set_Flash_Entry(int16_t) {}
    void Apply_Multiplayer_Connection() {}
} // namespace antares::lobby

namespace antares::hotseat { // WP6.4: hotseat.cpp needs the game's turn code
    int8_t Player_Status(int16_t) {
        return 0;
    }
    void Enter() {}
    void Finish_Pick(int16_t) {}
    bool Battle_Native() {
        return false;
    }
} // namespace antares::hotseat

namespace antares::commands::internal {
    void Add_Lobby_Entries(std::vector<s_entry>*) {}
    void Add_Multiplayer_Entries(std::vector<s_entry>*) {} // WP6.1b: multiplayer_lobby.cpp
    void Add_Hotseat_Entries(std::vector<s_entry>*) {} // WP6.4: hotseat.cpp
    void Finish_Multiplayer_New_Game(const std::string&) {}
    bool Multiplayer_Net_Name(const s_args&, std::string*, s_out&) {
        return true;
    }
} // namespace antares::commands::internal

namespace MAINMENU {
    int16_t autoload_save_slot = -1; // native.cpp: -load-save stays with the legacy menu
} // namespace MAINMENU
