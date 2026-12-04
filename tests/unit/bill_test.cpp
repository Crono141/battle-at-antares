#include "pch.h"

#include "doctest/doctest.h"
#include "game/bill.h"

DOCTEST_TEST_CASE("population history includes freighted population") {
    struct s_history_fixture {
        s_player player = {};
        s_player* saved_players = MOX::player;
        int16_t saved_num_players = MOX::NUM_PLAYERS;
        int16_t saved_num_ships = MOX::NUM_SHIPS;
        int16_t saved_num_colonies = MOX::NUM_COLONIES;
        int16_t saved_history[6];

        s_history_fixture() {
            memcpy(saved_history, MOX::bill_savegame, sizeof(saved_history));
            MOX::player = &player;
            MOX::NUM_PLAYERS = 1;
            MOX::NUM_SHIPS = 0;
            MOX::NUM_COLONIES = 0;
            const int16_t history[6] = {2, 7, 1, 1, 1, 1};
            memcpy(MOX::bill_savegame, history, sizeof(history));
        }

        ~s_history_fixture() {
            MOX::player = saved_players;
            MOX::NUM_PLAYERS = saved_num_players;
            MOX::NUM_SHIPS = saved_num_ships;
            MOX::NUM_COLONIES = saved_num_colonies;
            memcpy(MOX::bill_savegame, saved_history, sizeof(saved_history));
        }
    } fixture;
    MOX::player[0].total_pop = 12;
    MOX::player[0].settlers_freighted = 3;

    BILL::Record_History();

    DOCTEST_CHECK(MOX::player[0].population_history[7] == 15);
    DOCTEST_CHECK(MOX::bill_savegame[1] == 8);
}
DOCTEST_TEST_CASE("a spy count stops at 63, never wrapping, and keeps the mission") {
    s_player players[2] = {};
    s_player* saved_players = MOX::player;
    MOX::player = players;
    players[0].spies[1] = (int8_t)(2 << 6); // the mission: hide

    BILL::Set_Their_Spy_Number(0, 1, 82); // 63 + 19: six bits would have kept 18
    DOCTEST_CHECK(BILL::Get_Their_Spy_Number(0, 1) == 63);
    DOCTEST_CHECK(((uint8_t)players[0].spies[1] >> 6) == 2);
    BILL::Set_Their_Spy_Number(0, 1, -3);
    DOCTEST_CHECK(BILL::Get_Their_Spy_Number(0, 1) == 0);
    BILL::Set_Their_Spy_Number(0, 0, 40);
    DOCTEST_CHECK(BILL::Get_Their_Spy_Number(0, 0) == 40);

    MOX::player = saved_players;
}
