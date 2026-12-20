#include "pch.h"

#include "antares/commands_internal.h"
#include "antares/native.h"
#include "doctest/doctest.h"

#include <set>
#include <string>
#include <vector>

// WP3.3a: the native galaxy's queries and commands (src/antares/galaxy_queries.cpp) against the
// stand-ins in tests/fakes/fake_galaxy_runtime.cpp. What the rules functions themselves do is
// checked by the rules replay (select_star scenario); these cover the arguments, the errors and
// the decisions the commands make around those calls.

namespace TEST_GALAXY {
    extern std::set<int16_t> colony_stars;
    extern std::set<int16_t> visited;
    extern std::set<int16_t> viewable;
    extern int16_t last_colony;
    extern int last_colony_calls;
    extern std::vector<int16_t> colony_screens;
    extern std::vector<int16_t> toggles;
    extern int fleet_deselects;
    extern int box_to_top;
    extern int box_vanished;
    extern int16_t cycle_to;
    extern std::set<int> leader_skills;
    extern int stream_volume;
} // namespace TEST_GALAXY

namespace {
    s_player g_players_[2];
    s_star_data g_stars_[3];
    s_planet_data g_planets_[3];
    s_colony g_colonies_[2];
    s_nebula g_nebulae_[1];
    char g_text_[] = "text";

    bool Contains_(const std::string& text, const char* part) {
        return text.find(part) != std::string::npos;
    }

    std::string Run_(int16_t screen, const std::string& json) {
        return antares::native::Run_Command_For_Test(screen, json);
    }

    // Star 0: the player's (visited, viewable), with planet 0 (the player's colony 0) and planet 1
    // (a gas giant). Star 1: unvisited, planet 2 the other player's outpost colony 1. Star 2: a
    // black hole.
    void Set_Up_Galaxy_() {
        for (auto& p : g_players_) {
            p = s_player{};
        }
        g_players_[1].color = 3;
        MOX::player = g_players_;
        MOX::NUM_PLAYERS = 2;
        MOX::PLAYER_NUM = 0;
        MOX::current_screen = SCREEN_MAIN;
        for (int i = 0; i < 3; ++i) {
            g_stars_[i] = s_star_data{};
            snprintf(g_stars_[i].name, sizeof(g_stars_[i].name), "Star%d", i);
            g_stars_[i].x = (int16_t)(100 * (i + 1));
            g_stars_[i].y = 50;
            g_stars_[i].owner = -1;
            g_stars_[i].wormhole_star_id = -1;
            for (size_t slot_i = 0; slot_i < sizeof(g_stars_[i].planet_index) / sizeof(g_stars_[i].planet_index[0]); ++slot_i) { // packed: no references
                g_stars_[i].planet_index[slot_i] = -1;
            }
            for (size_t officer_i = 0; officer_i < sizeof(g_stars_[i].officer_index) / sizeof(g_stars_[i].officer_index[0]); ++officer_i) { // packed: no references
                g_stars_[i].officer_index[officer_i] = -1;
            }
            g_planets_[i] = s_planet_data{};
            g_planets_[i].colony_index = -1;
            g_planets_[i].planet_type = PLANET_TYPE_PLANET;
            g_planets_[i].max_population = 12;
        }
        g_stars_[0].owner = 0;
        g_stars_[0].spectral_class = 2;
        g_stars_[0].size = 1;
        g_stars_[0].planet_index[0] = 0;
        g_stars_[0].planet_index[3] = 1;
        g_stars_[1].planet_index[2] = 2;
        g_stars_[2].spectral_class = STAR_CLASS_BLACK_HOLE;
        g_planets_[0].star_index = 0;
        g_planets_[0].colony_index = 0;
        g_planets_[1].star_index = 0;
        g_planets_[1].orbit = 3;
        g_planets_[1].planet_type = PLANET_TYPE_GAS_GIANT;
        g_planets_[2].star_index = 1;
        g_planets_[2].colony_index = 1;
        g_colonies_[0] = s_colony{};
        g_colonies_[0].owner = 0;
        g_colonies_[0].planet = 0;
        g_colonies_[0].n_pops = 5;
        g_colonies_[1] = s_colony{};
        g_colonies_[1].owner = 1;
        g_colonies_[1].planet = 2;
        g_colonies_[1].outpost_flag = 1;
        MOX::star = g_stars_;
        MOX::NUM_STARS = 3;
        MOX::planet = g_planets_;
        MOX::planet_count = 3;
        MOX::colony = g_colonies_;
        MOX::NUM_COLONIES = 2;
        g_nebulae_[0] = s_nebula{40, 60, 2};
        MOX::nebula = g_nebulae_;
        MOX::NUM_NEBULAS = 1;
        MOX::ship_icon_count = 0;
        MOX::settings.auto_select_colony = 0;
        MOX::moveable_box[0].id = -1;
        MOX::system_star_id_for_auto_select = -1;
        for (auto* table : {MOX::planet_size_string, MOX::planet_climate_string}) {
            for (int i = 0; i < PLANET_SIZE_COUNT; ++i) {
                table[i] = g_text_;
            }
        }
        for (int i = 0; i < PLANET_CLIMATE_COUNT; ++i) {
            MOX::planet_climate_string[i] = g_text_;
        }
        for (int i = 0; i < MINERAL_RESOURCE_COUNT; ++i) {
            MOX::mineral_class_string[i] = g_text_;
        }
        for (int i = 0; i < PLANET_GRAVITY_COUNT; ++i) {
            MOX::planet_gravity_string[i] = g_text_;
        }
        TEST_GALAXY::visited = {0};
        TEST_GALAXY::viewable = {0};
        TEST_GALAXY::last_colony = -1;
        TEST_GALAXY::last_colony_calls = 0;
        TEST_GALAXY::colony_screens.clear();
        TEST_GALAXY::toggles.clear();
        TEST_GALAXY::fleet_deselects = 0;
        TEST_GALAXY::box_to_top = 0;
        TEST_GALAXY::box_vanished = 0;
        TEST_GALAXY::cycle_to = -1;
    }

    void Tear_Down_Galaxy_() {
        MOX::player = nullptr;
        MOX::star = nullptr;
        MOX::NUM_STARS = 0;
        MOX::planet = nullptr;
        MOX::planet_count = 0;
        MOX::colony = nullptr;
        MOX::NUM_COLONIES = 0;
        MOX::NUM_NEBULAS = 0;
    }
} // namespace

DOCTEST_TEST_CASE("the galaxy query labels stars as the legacy map does") {
    Set_Up_Galaxy_();
    const std::string galaxy = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"galaxy\"}");
    DOCTEST_CHECK(Contains_(galaxy, "\"ok\":true"));
    // The player's visited star is named; an unvisited star with no known colony and a black hole
    // are not.
    DOCTEST_CHECK(Contains_(galaxy, "\"label\":\"Star0\""));
    DOCTEST_CHECK_FALSE(Contains_(galaxy, "\"label\":\"Star1\""));
    DOCTEST_CHECK_FALSE(Contains_(galaxy, "\"label\":\"Star2\""));
    // Pictures: class 2, size 1 is BUFFER0.LBX 148 + 2 * 6 + 1; a black hole has no size offset.
    DOCTEST_CHECK(Contains_(galaxy, "\"sprite\":161"));
    DOCTEST_CHECK(Contains_(galaxy, "\"sprite\":184"));
    // The nebula's picture is STARBG.LBX 6 + type * 4, placed by its top-left.
    DOCTEST_CHECK(Contains_(galaxy, "{\"type\":2,\"x\":40,\"y\":60,\"sprite\":14}"));
    Tear_Down_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"galaxy\"}"), "\"error\":\"no_game\""));
}

DOCTEST_TEST_CASE("a star click opens the system panel and keeps the saved box record") {
    Set_Up_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"select_star\"}"), "\"error\":\"bad_args\""));
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"select_star\",\"star\":3}"), "\"error\":\"bad_args\""));
    DOCTEST_CHECK(Contains_(Run_(SCREEN_FLEET, "{\"verb\":\"select_star\",\"star\":0}"), "\"error\":\"wrong_screen\""));

    // Auto-select colony off: the system, as Do_System_Popup records it (box 0 on the star, placed
    // and on top, fleet ships deselected), and the F5/F6 start when the system is viewable.
    const std::string system = Run_(SCREEN_MAIN, "{\"verb\":\"select_star\",\"star\":0}");
    DOCTEST_CHECK(Contains_(system, "\"opened\":\"system\""));
    DOCTEST_CHECK(TEST_GALAXY::last_colony_calls == 0);
    DOCTEST_CHECK(MOX::moveable_box[0].id == 0);
    DOCTEST_CHECK(MOX::moveable_box[0].x == 100);
    DOCTEST_CHECK(TEST_GALAXY::box_to_top == 1);
    DOCTEST_CHECK(TEST_GALAXY::fleet_deselects == 1);
    DOCTEST_CHECK(MOX::system_star_id_for_auto_select == 0);
    // An unviewable system leaves the F5/F6 start where it was.
    Run_(SCREEN_MAIN, "{\"verb\":\"select_star\",\"star\":1}");
    DOCTEST_CHECK(MOX::system_star_id_for_auto_select == 0);
    // Closing the panel closes the record.
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"close_system\"}"), "\"ok\":true"));
    DOCTEST_CHECK(TEST_GALAXY::box_vanished == 1);

    // Auto-select colony on: the rules pick the colony (and may record the choice), its screen
    // opens; black holes never ask.
    MOX::settings.auto_select_colony = 1;
    TEST_GALAXY::last_colony = 0;
    const std::string colony = Run_(SCREEN_MAIN, "{\"verb\":\"select_star\",\"star\":0}");
    DOCTEST_CHECK(Contains_(colony, "\"opened\":\"colony\""));
    DOCTEST_CHECK(TEST_GALAXY::colony_screens == std::vector<int16_t>{0});
    DOCTEST_CHECK(MOX::current_screen == SCREEN_COLONY);
    MOX::current_screen = SCREEN_MAIN;
    TEST_GALAXY::last_colony_calls = 0;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"select_star\",\"star\":2}"), "\"opened\":\"system\""));
    DOCTEST_CHECK(TEST_GALAXY::last_colony_calls == 0);
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("open_colony opens only the player's colonies") {
    Set_Up_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"open_colony\",\"planet\":2}"), "\"error\":\"refused\""));
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"open_colony\",\"planet\":1}"), "\"error\":\"refused\""));
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"open_colony\",\"planet\":7}"), "\"error\":\"bad_args\""));
    DOCTEST_CHECK(TEST_GALAXY::colony_screens.empty());
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"open_colony\",\"planet\":0}"), "\"opened\":\"colony\""));
    DOCTEST_CHECK(MOX::current_screen == SCREEN_COLONY);
    // One of the player's outposts: its message instead (a request), and the galaxy stays.
    g_colonies_[0].outpost_flag = 1;
    MOX::current_screen = SCREEN_MAIN;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"open_colony\",\"planet\":0}"), "\"opened\":\"none\""));
    DOCTEST_CHECK(MOX::current_screen == SCREEN_MAIN);
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("F5 and F6 cycle the player's colony systems by name") {
    Set_Up_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"cycle_colony_star\",\"dir\":2}"), "\"error\":\"bad_args\""));
    // No colonies: nothing opens.
    TEST_GALAXY::colony_stars.clear();
    MOX::system_star_id_for_auto_select = -1;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"cycle_colony_star\",\"dir\":0}"), "\"opened\":\"none\""));
    // Names that sort apart from the star list: alpha (1), Mira (2), Zeta (0), case aside.
    snprintf(g_stars_[0].name, sizeof(g_stars_[0].name), "Zeta");
    snprintf(g_stars_[1].name, sizeof(g_stars_[1].name), "alpha");
    snprintf(g_stars_[2].name, sizeof(g_stars_[2].name), "Mira");
    TEST_GALAXY::colony_stars = {0, 1, 2};
    const auto step = [](int dir) {
        Run_(SCREEN_MAIN, std::string("{\"verb\":\"cycle_colony_star\",\"dir\":") + std::to_string(dir) + "}");
        return MOX::system_star_id_for_auto_select;
    };
    DOCTEST_CHECK(step(0) == 1); // from none: the first by name
    DOCTEST_CHECK(step(0) == 2);
    DOCTEST_CHECK(step(0) == 0);
    DOCTEST_CHECK(step(0) == 1); // round again
    DOCTEST_CHECK(step(1) == 0); // back: wraps to the last
    DOCTEST_CHECK(step(1) == 2);
    const std::string result = Run_(SCREEN_MAIN, "{\"verb\":\"cycle_colony_star\",\"dir\":1}");
    DOCTEST_CHECK(Contains_(result, "\"opened\":\"system\""));
    DOCTEST_CHECK(Contains_(result, "\"star\":1"));
    DOCTEST_CHECK(MOX::moveable_box[0].id == 1);
    // From a system with no colony (Zeta): the next name after it, or the one before.
    TEST_GALAXY::colony_stars = {1, 2};
    MOX::system_star_id_for_auto_select = 0;
    DOCTEST_CHECK(step(0) == 1);
    MOX::system_star_id_for_auto_select = 0;
    DOCTEST_CHECK(step(1) == 2);
    // From the system the player selected since (`from`), not the last one stepped to.
    TEST_GALAXY::colony_stars = {0, 1, 2};
    MOX::system_star_id_for_auto_select = 1;
    Run_(SCREEN_MAIN, "{\"verb\":\"cycle_colony_star\",\"dir\":0,\"from\":2}");
    DOCTEST_CHECK(MOX::system_star_id_for_auto_select == 0); // after Mira: Zeta
    Run_(SCREEN_MAIN, "{\"verb\":\"cycle_colony_star\",\"dir\":1,\"from\":-1}");
    DOCTEST_CHECK(MOX::system_star_id_for_auto_select == 2); // none selected: from the last shown (Zeta), back to Mira
    TEST_GALAXY::colony_stars.clear();
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("toggle_option takes the Alt+F1..F8 options") {
    Set_Up_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"toggle_option\",\"option\":3}"), "\"error\":\"bad_args\""));
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"toggle_option\",\"option\":8}"), "\"error\":\"bad_args\""));
    DOCTEST_CHECK(TEST_GALAXY::toggles.empty());
    const std::string result = Run_(SCREEN_MAIN, "{\"verb\":\"toggle_option\",\"option\":6}");
    DOCTEST_CHECK(Contains_(result, "\"on\":true"));
    DOCTEST_CHECK(TEST_GALAXY::toggles == std::vector<int16_t>{6});
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("the system query shows what the box shows") {
    Set_Up_Galaxy_();
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\"}"), "\"error\":\"bad_args\""));
    // Unvisited: hidden, with the star's description and no planets.
    const std::string hidden = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":1}");
    DOCTEST_CHECK(Contains_(hidden, "\"view\":\"hidden\""));
    DOCTEST_CHECK(Contains_(hidden, "\"description\":"));
    DOCTEST_CHECK_FALSE(Contains_(hidden, "\"planets\""));
    // Viewable: its planets with the box's text, pictures and places.
    const std::string full = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}");
    DOCTEST_CHECK(Contains_(full, "\"view\":\"full\""));
    DOCTEST_CHECK(Contains_(full, "\"type\":\"gas_giant\""));
    DOCTEST_CHECK(Contains_(full, "\"mine\":true"));
    DOCTEST_CHECK(Contains_(full, "\"population\":5"));
    DOCTEST_CHECK(Contains_(full, "\"ring_sprite\":80")); // 0x4D + slot 3
    DOCTEST_CHECK(Contains_(full, "\"lines\":[{\"text\":"));
    // Colony information: not for gas giants.
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"potential_colony\",\"planet\":1}"), "\"error\":\"refused\""));
    const std::string potential = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"potential_colony\",\"planet\":0}");
    DOCTEST_CHECK(Contains_(potential, "\"max_population\":12"));
    DOCTEST_CHECK(Contains_(potential, "\"industry_per_worker\":3"));
    DOCTEST_CHECK(Contains_(potential, "\"planet\":0"));
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("the system query v4: governor and its skills, planet words, morale and government (WP3.3f)") {
    Set_Up_Galaxy_();
    std::vector<s_leader_data> leaders(MAX_LEADERS);
    snprintf(leaders[4].name, sizeof(leaders[4].name), "Androgena");
    snprintf(leaders[4].title, sizeof(leaders[4].title), "Governor");
    leaders[4].pict_num = 7;
    leaders[4].type = LEADER_TYPE_COLONY; // a governor: colony skills
    s_leader_data* saved_leaders = MOX::leaders;
    MOX::leaders = leaders.data();
    // No governor: none in the answer.
    DOCTEST_CHECK_FALSE(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}"), "\"governor\""));
    g_stars_[0].officer_index[0] = 4;
    g_players_[0].traits[TRAIT_CURRENT_GOVERNMENT] = GOVERNMENT_DEMOCRACY;
    g_colonies_[0].morale = 6;
    const std::string full = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}");
    DOCTEST_CHECK(Contains_(full, "\"governor\":{\"leader\":4,\"name\":\"Androgena\",\"title\":\"Governor\""));
    DOCTEST_CHECK(Contains_(full, "\"portrait\":217")); // 0xD2 + 7
    DOCTEST_CHECK(Contains_(full, "\"skills\":[]"));
    // v4: the governor's skills as the officer screen lists them, colony skills first.
    static char farming[] = "Farming Leader";
    static char farming_fmt[] = "+%d%%";
    static char tactics[] = "Tactics";
    static char tactics_fmt[] = "+%d";
    MOX::skill_data[6] = {0, 0, 2, 0, 0, 0, farming, farming_fmt};
    MOX::skill_data[2] = {0, 0, 0, 0, 0, 0, tactics, tactics_fmt};
    TEST_GALAXY::leader_skills = {2, 6};
    const std::string skilled = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}");
    DOCTEST_CHECK(Contains_(skilled, "\"skills\":[{\"skill\":6,\"name\":\"Farming Leader\",\"bonus\":\"+16%\",\"icon\":91,\"description\":\"\"},{\"skill\":2,\"name\":\"Tactics\",\"bonus\":\"+12\",\"icon\":89,\"description\":\"\"}]"));
    TEST_GALAXY::leader_skills.clear();
    MOX::skill_data[6] = {};
    MOX::skill_data[2] = {};
    DOCTEST_CHECK(Contains_(full, "\"size_name\":"));
    DOCTEST_CHECK(Contains_(full, ("\"government_sprite\":" + std::to_string(0x13 + GOVERNMENT_DEMOCRACY)).c_str()));
    DOCTEST_CHECK(Contains_(full, "\"morale_icons\":3"));
    DOCTEST_CHECK(Contains_(full, "\"morale_sprite\":16"));
    // From Unification up the masks don't show.
    g_players_[0].traits[TRAIT_CURRENT_GOVERNMENT] = GOVERNMENT_UNIFICATION;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}"), "\"morale_icons\":0"));
    MOX::leaders = saved_leaders;
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("leaders aboard go out for the player's own fleets only (fleets v3, system v6)") {
    Set_Up_Galaxy_();
    std::vector<s_leader_data> leaders(MAX_LEADERS);
    snprintf(leaders[4].name, sizeof(leaders[4].name), "Hawk");
    leaders[4].type = LEADER_TYPE_SHIP;
    leaders[4].player_index = 0;
    snprintf(leaders[5].name, sizeof(leaders[5].name), "Raven");
    leaders[5].type = LEADER_TYPE_SHIP;
    leaders[5].player_index = 1;
    leaders[5].eta = 2; // on the way: would show as "leader_coming"
    s_leader_data* saved_leaders = MOX::leaders;
    MOX::leaders = leaders.data();
    // Star 0: the player's ship 0 with Hawk aboard, the other player's ship 1 with Raven.
    s_ship_data ships[2] = {};
    for (int16_t s = 0; s < 2; ++s) {
        ships[s].owner = (int8_t)s;
        ships[s].d.previous_owner = (uint8_t)s;
        ships[s].location = 0;
        ships[s].x = g_stars_[0].x;
        ships[s].y = g_stars_[0].y;
        ships[s].officer_index = (int16_t)(4 + s);
        MOX::ship_node[s] = s_ship_node{s, -1, 0};
        MOX::ship_icon[s] = s_ship_icon{};
        MOX::ship_icon[s].node_idx = s;
    }
    s_ship_data* saved_ships = MOX::ship;
    MOX::ship = ships;
    MOX::NUM_SHIPS = 2;
    MOX::ship_icon_count = 2;

    const std::string fleets = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"fleets\"}");
    const size_t other = fleets.find("{\"icon\":1,");
    DOCTEST_REQUIRE(other != std::string::npos);
    DOCTEST_CHECK(Contains_(fleets.substr(0, other), "\"leader\":true,\"leader_coming\":false"));
    DOCTEST_CHECK(Contains_(fleets.substr(other), "\"leader\":false,\"leader_coming\":false"));

    const std::string system = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"system\",\"star\":0}");
    const size_t other_here = system.find("{\"icon\":1,");
    DOCTEST_REQUIRE(other_here != std::string::npos);
    DOCTEST_CHECK(Contains_(system.substr(0, other_here), "\"leaders\":[{\"name\":\"Hawk\",\"level\":0,\"eta\":0}]"));
    const std::string other_fleet = system.substr(other_here, system.find(']', system.find("\"hulls\"", other_here)) - other_here);
    DOCTEST_CHECK_FALSE(Contains_(other_fleet, "\"leaders\""));
    DOCTEST_CHECK_FALSE(Contains_(system, "Raven"));

    MOX::ship_icon_count = 0;
    MOX::NUM_SHIPS = 0;
    MOX::ship = saved_ships;
    MOX::leaders = saved_leaders;
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("only the player's own leaders count as the player's officers (the battle's officer_level)") {
    Set_Up_Galaxy_();
    std::vector<s_leader_data> leaders(MAX_LEADERS);
    for (auto& leader : leaders) {
        leader.player_index = -1; // in the pool
    }
    leaders[4].player_index = 0;
    leaders[5].player_index = 1;
    s_leader_data* saved_leaders = MOX::leaders;
    MOX::leaders = leaders.data();
    using antares::commands::internal::Player_Officer;
    DOCTEST_CHECK(Player_Officer(0, 4));
    DOCTEST_CHECK_FALSE(Player_Officer(1, 5));   // another empire's ship and its own leader
    DOCTEST_CHECK_FALSE(Player_Officer(0, 5));   // a leader the player doesn't hold
    DOCTEST_CHECK_FALSE(Player_Officer(1, 4));   // the player's leader, another empire's ship
    DOCTEST_CHECK_FALSE(Player_Officer(0, -1));  // no officer
    DOCTEST_CHECK_FALSE(Player_Officer(0, 0x42)); // the Antaran fortress's marker
    DOCTEST_CHECK_FALSE(Player_Officer(MAX_PLAYERS + 2, 0x42));
    DOCTEST_CHECK_FALSE(Player_Officer(0, MAX_LEADERS));
    MOX::leaders = saved_leaders;
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("the designs query lists the player's design slots (WP3.3f)") {
    Set_Up_Galaxy_();
    static char hull_name[] = "Cruiser";
    TECHDATA::hull_data[SHIP_SIZE_LARGE].name = hull_name;
    g_players_[0].color = 2;
    for (auto& design : g_players_[0].ship_designs) {
        design = s_ship_design{};
    }
    snprintf(g_players_[0].ship_designs[2].name, sizeof(g_players_[0].ship_designs[2].name), "Corvette VII");
    g_players_[0].ship_designs[2].size = SHIP_SIZE_LARGE;
    g_players_[0].ship_designs[2].picture_num = 5;
    g_players_[0].ship_designs[2].cost = 529;
    // Pre-warp (no range, no speed): the build list offers no designs, so neither does the list.
    g_players_[0].ship_range = 0;
    g_players_[0].ship_speed = 0;
    const std::string prewarp = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"designs\"}");
    DOCTEST_CHECK(Contains_(prewarp, "\"cost\":529,\"buildable\":false,\"locked\":false}]"));
    g_players_[0].ship_range = 4;
    g_players_[0].ship_speed = 2;
    const std::string designs = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"designs\"}");
    DOCTEST_CHECK(Contains_(designs, "\"designs\":[{\"slot\":2,\"name\":\"Corvette VII\",\"hull\":2,\"hull_name\":\"Cruiser\",\"picture\":105,\"cost\":529,\"buildable\":true,\"locked\":false}],\"color\":2"));
    // A Titan without Titan Construction (owner, 2026-11-20): listed, locked, with the tech it needs.
    snprintf(g_players_[0].ship_designs[4].name, sizeof(g_players_[0].ship_designs[4].name), "War Ship");
    g_players_[0].ship_designs[4].size = SHIP_SIZE_TITAN;
    const std::string locked = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"designs\"}");
    DOCTEST_CHECK(Contains_(locked, "\"name\":\"War Ship\",\"hull\":4"));
    DOCTEST_CHECK(Contains_(locked, "\"buildable\":true,\"locked\":true,\"needs\":\"Titan Construction\"}"));
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("set_volume sets the music and sound levels as the game menu's sliders (WP3.3g)") {
    Set_Up_Galaxy_();
    MOX::settings.music_on = 1;
    MOX::settings.music_level = 80;
    MOX::settings.sound_fx_on = 1;
    MOX::settings.sound_fx_level = 70;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"options\"}"), "\"music\":80,\"sound\":70"));
    const std::string set = Run_(SCREEN_MAIN, "{\"verb\":\"set_volume\",\"music\":40,\"sound\":3}");
    DOCTEST_CHECK(Contains_(set, "\"music\":40,\"sound\":0"));
    DOCTEST_CHECK(MOX::settings.music_level == 40);
    DOCTEST_CHECK(TEST_GALAXY::stream_volume == 40);
    DOCTEST_CHECK(MOX::settings.sound_fx_on == 0);
    // 5 or less turns the music off.
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"set_volume\",\"music\":5}"), "\"music\":0"));
    DOCTEST_CHECK(MOX::settings.music_on == 0);
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"set_volume\",\"music\":101}"), "bad_args"));
    Tear_Down_Galaxy_();
}

DOCTEST_TEST_CASE("the research query and choose_research follow the change-research screen (WP3.3g)") {
    Set_Up_Galaxy_();
    s_player& p = g_players_[0];
    // Construction (group 4) starts at Engineering (29): known, so its next field (30) is offered.
    TECHDATA::technology_fields[TECH_FIELD_ENGINEERING].next_field_id = 30;
    TECHDATA::technology_fields[30].tech[0] = 11;
    TECHDATA::technology_fields[30].tech[1] = 12;
    p.tech_fields[TECH_FIELD_ENGINEERING] = 3; // known
    p.tech_fields[30] = 2;                       // researchable
    p.tech_applications[11] = TECH_RESEARCH_STATUS_AVAILABLE;
    p.tech_applications[12] = 0;                 // not available
    p.research_accumulated = 500;
    p.current_research_field = 30;
    p.current_research_application = 11;
    p.research_breakthrough = 1;
    const std::string research = Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"research\"}");
    DOCTEST_CHECK(Contains_(research, "\"field\":30,\"app\":11,\"accumulated\":500"));
    DOCTEST_CHECK(Contains_(research, "{\"group\":4,\"area\":\"Construction\",\"field\":30,\"field_name\":\"Field 30\",\"cost\":2500,\"all\":false,\"apps\":[{\"app\":11,\"name\":\"App 11\",\"description\":\"\"}]}"));
    p.traits[TRAIT_CREATIVE] = 1; // creative: every application of the field
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"query\",\"what\":\"research\"}"), "\"cost\":2500,\"all\":true"));
    p.traits[TRAIT_CREATIVE] = 0;
    // Areas with nothing researchable: no field.
    DOCTEST_CHECK(Contains_(research, "{\"group\":2,\"area\":\"Power\",\"field\":0}"));
    // Keeping the field keeps the breakthrough; a choice not on offer is refused.
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"choose_research\",\"field\":30,\"app\":11}"), "\"ok\":true"));
    DOCTEST_CHECK(p.research_breakthrough == 1);
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"choose_research\",\"field\":30,\"app\":12}"), "refused"));
    // Another field loses it.
    p.current_research_field = 5;
    DOCTEST_CHECK(Contains_(Run_(SCREEN_MAIN, "{\"verb\":\"choose_research\",\"field\":30,\"app\":11}"), "\"field\":30,\"app\":11"));
    DOCTEST_CHECK(p.research_breakthrough == 0);
    p = s_player{};
    TECHDATA::technology_fields[TECH_FIELD_ENGINEERING] = {};
    TECHDATA::technology_fields[30] = {};
    Tear_Down_Galaxy_();
}
