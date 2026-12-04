#include "pch.h"

#include "antares/todo.h"
#include "doctest/doctest.h"

#include <cstring>
#include <string>

namespace {
    std::string Text(s_MSG msg) {
        char out[256];
        antares::todo::Message_Text(out, sizeof(out), &msg);
        return out;
    }

    s_player t_players_[MAX_PLAYERS];

    struct s_spy_text_setup {
        s_player* saved_players = MOX::player;
        s_spy_text_setup() {
            memset(t_players_, 0, sizeof(t_players_));
            MOX::player = t_players_;
            MOX::settings.language = 0;
            MOX::PLAYER_NUM = 0;
            strncpy(MOX::player[0].race_name, "Human", sizeof(MOX::player[0].race_name));
            strncpy(MOX::player[1].race_name, "Klackon", sizeof(MOX::player[1].race_name));
        }
        ~s_spy_text_setup() {
            MOX::player = saved_players;
            MOX::settings.language = 0;
        }
    };
} // namespace

DOCTEST_TEST_CASE("a lost spy reads as the player's own, and by whom") {
    s_spy_text_setup setup;
    s_MSG msg = {};

    msg.msg_type = MSG_TYPE_LOST_ATTACKING_SPY;
    msg.u.lost_attacking_spy.player_idx = 1;
    DOCTEST_CHECK(Text(msg) == "Your spy in the Klackon empire was caught.");

    msg = {};
    msg.msg_type = MSG_TYPE_LOST_DEFENDING_SPY;
    msg.u.lost_defending_spy.count = 1;
    DOCTEST_CHECK(Text(msg) == "Enemy spies killed one of your defending spies.");
    msg.u.lost_defending_spy.count = 3;
    DOCTEST_CHECK(Text(msg) == "Enemy spies killed 3 of your defending spies.");
}

DOCTEST_TEST_CASE("an assassinated spy reads as lost for its owner only") {
    s_spy_text_setup setup;
    s_MSG msg = {};
    msg.msg_type = MSG_TYPE_SPY_ASSASSINATION;
    msg.u.spy_assasination.leader_id = 0;

    // The Klackons' leader (victim_id 1) killed our spy in their empire.
    msg.u.spy_assasination.plr_a = 0;
    msg.u.spy_assasination.plr_b = 1;
    msg.u.spy_assasination.victim_id = 1;
    DOCTEST_CHECK(Text(msg) == "Your spy in the Klackon empire was assassinated.");

    // A Klackon leader in our empire killed one of our defending spies.
    msg.u.spy_assasination.plr_a = 0;
    msg.u.spy_assasination.plr_b = 0;
    DOCTEST_CHECK(Text(msg) == "One of your defending spies was assassinated.");

    // Our leader made the kill: the game's own text.
    msg.u.spy_assasination.victim_id = 0;
    msg.u.spy_assasination.plr_a = 1;
    msg.u.spy_assasination.plr_b = 0;
    DOCTEST_CHECK(Text(msg).empty());
}

DOCTEST_TEST_CASE("other messages and other languages keep the game's text") {
    s_spy_text_setup setup;
    s_MSG msg = {};
    msg.msg_type = MSG_TYPE_ANOMALY;
    DOCTEST_CHECK(Text(msg).empty());

    MOX::settings.language = 1;
    msg.msg_type = MSG_TYPE_LOST_DEFENDING_SPY;
    msg.u.lost_defending_spy.count = 2;
    DOCTEST_CHECK(Text(msg).empty());
}
