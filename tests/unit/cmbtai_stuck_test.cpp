#include "pch.h"

#include "doctest/doctest.h"
#include "game/cmbtai_stuck.h"

// Item 97: the auto ship's weapon loop moves on only after a pass that changed nothing at all.
DOCTEST_TEST_CASE("an auto ship's pass that changes nothing is told from one that does") {
    uint8_t ships[64] = {};
    uint8_t flyers[32] = {};
    CMBTAI::s_pass_state before;
    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 7)); // nothing taken yet

    before.Take(ships, sizeof(ships), flyers, sizeof(flyers), 7);
    DOCTEST_CHECK(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 7));

    ships[40] = 1; // a weapon's shots, a ship's damage, a move: anything in the ships
    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 7));
    ships[40] = 0;

    flyers[3] = 2; // a missile launched or shot down
    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 7));
    flyers[3] = 0;

    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 8)); // a roll was made
    DOCTEST_CHECK(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 7));
}

DOCTEST_TEST_CASE("a battle without flyers compares its ships alone") {
    uint8_t ships[16] = {};
    CMBTAI::s_pass_state before;
    before.Take(ships, sizeof(ships), nullptr, 0, 1);
    DOCTEST_CHECK(before.Unchanged(ships, sizeof(ships), nullptr, 0, 1));
    uint8_t flyers[4] = {};
    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), flyers, sizeof(flyers), 1)); // flyers appeared
    ships[0] = 9;
    DOCTEST_CHECK_FALSE(before.Unchanged(ships, sizeof(ships), nullptr, 0, 1));
}
