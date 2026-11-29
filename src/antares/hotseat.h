#pragma once
// WP6.4 (D32): the hotseat player switch as a native view (hotseat.cpp).

#include <cstdint>

namespace antares::hotseat {
    // Hotseat_Player_Status: 2 waiting for their turn, 1 done, 0 not a live human.
    int8_t Player_Status(int16_t player);
    // What SCREEN_HOTSEAT_SELECT_PLAYER does before it asks: one live human left (single player
    // from then on) or everyone done (the turn) leave the screen at once.
    void Enter();
    // A pick: that player's map view, then their reports (Hotseat_Select_Player's end).
    void Finish_Pick(int16_t player);
    // A hotseat battle the native view can show: any with a human side (the view follows the
    // human whose ship acts, two humans at one machine included).
    bool Battle_Native();
} // namespace antares::hotseat
