#include "pch.h"

#include "antares/native.h"
#include "doctest/doctest.h"
#include "game/build_queue.h"

#include <optional>
#include <string>
#include <vector>

// WP3.4: the colony pane's query and commands (src/antares/colony_queries.cpp).

namespace TEST_COLONY {
    extern int colony_calculations;
    extern int buys;
    extern bool refuse_job;
    extern int refuse_after;
    extern int sells;
    extern bool answer_sell;
    extern bool captured_people;
    extern std::vector<std::string> build_calls;
    extern int16_t anomaly_colony;
} // namespace TEST_COLONY

namespace TEST_MESSAGES {
    extern int16_t count;
} // namespace TEST_MESSAGES

namespace TEST_NATIVE {
    extern uint32_t random_seed;
    extern std::vector<uint32_t> seeds_set;
} // namespace TEST_NATIVE

namespace {
    s_player c_players_[2];
    s_star_data c_stars_[1];
    s_planet_data c_planets_[2];
    s_colony c_colonies_[2];
    char c_building_names_[49][16];
    s_ship_data c_ships_[MAX_SHIPS];

    bool Has_(const std::string& text, const char* part) {
        return text.find(part) != std::string::npos;
    }

    std::string Run_(const std::string& json) {
        return antares::native::Run_Command_For_Test(SCREEN_MAIN, json);
    }

    uint32_t Pop_(int race, int job) {
        return (uint32_t)race | ((uint32_t)job << 7) | 0x200u; // assigned
    }

    // Colony 0: the player's, three farmers, a worker and an android scientist; colony 1 another
    // player's.
    void Set_Up_() {
        for (auto& p : c_players_) {
            p = s_player{};
        }
        c_players_[0].race = 9;
        c_players_[0].color = 2;
        snprintf(c_players_[0].race_name, sizeof(c_players_[0].race_name), "Psilon");
        MOX::player = c_players_;
        MOX::NUM_PLAYERS = 2;
        MOX::PLAYER_NUM = 0;
        MOX::current_screen = SCREEN_MAIN;
        c_stars_[0] = s_star_data{};
        MOX::star = c_stars_;
        MOX::NUM_STARS = 1;
        for (auto& p : c_planets_) {
            p = s_planet_data{};
            p.star_index = 0;
        }
        MOX::planet = c_planets_;
        MOX::planet_count = 2;
        for (auto& c : c_colonies_) {
            c = s_colony{};
        }
        s_colony& col = c_colonies_[0];
        col.owner = 0;
        col.planet = 0;
        col.n_pops = 5;
        col.pop[0] = Pop_(0, 0);
        col.pop[1] = Pop_(0, 0);
        col.pop[2] = Pop_(0, 0);
        col.pop[3] = Pop_(0, 1);
        col.pop[4] = Pop_(8, 2); // android
        col.max_population = 12;
        col.max_farms = 255;
        col.morale = 6;
        col.production[ECON_FOOD] = 23;
        col.production[ECON_INDUSTRY] = 15;
        col.maintenance[ECON_INDUSTRY] = 3;
        col.pollution = 2;
        col.producing[0] = BUILDING_STAR_BASE;
        for (int i = 1; i < 7; ++i) {
            col.producing[i] = COLONY_PRODUCTION_NONE;
        }
        col.production_spent = 120;
        col.buildings[BUILDING_ARTEMIS_SYSTEM_NET] = 1;
        col.buildings[BUILDING_MARINE_BARRACKS] = 1;
        col.military[0] = 13;
        col.military[1] = 6;
        c_colonies_[1].owner = 1;
        MOX::colony = c_colonies_;
        MOX::NUM_COLONIES = 2;
        for (int i = 0; i < 49; ++i) {
            snprintf(c_building_names_[i], sizeof(c_building_names_[i]), "B%d", i);
            TECHDATA::buildings[i].name = c_building_names_[i];
            TECHDATA::buildings[i].group = 0;
        }
        TECHDATA::buildings[BUILDING_STAR_BASE].group = 7;
        TECHDATA::buildings[BUILDING_ARTEMIS_SYSTEM_NET].group = 7;
        TECHDATA::buildings[BUILDING_DIMENSIONAL_PORTAL].group = 7;
        for (auto& s : c_ships_) {
            s = s_ship_data{};
            s.owner = -1;
        }
        MOX::ship = c_ships_;
        TEST_COLONY::colony_calculations = 0;
        TEST_COLONY::buys = 0;
        TEST_COLONY::refuse_job = false;
        TEST_COLONY::refuse_after = -1;
        TEST_COLONY::sells = 0;
        TEST_COLONY::answer_sell = true;
        TECHDATA::buildings[BUILDING_MARINE_BARRACKS].cost = 300;
    }
} // namespace

DOCTEST_TEST_CASE("the colony query reads the colony screen's values (WP3.4)") {
    Set_Up_();
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":1}"), "bad_args")); // not the player's
    const std::string c = Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}");
    DOCTEST_CHECK(Has_(c, "\"race\":\"Psilon\""));
    DOCTEST_CHECK(Has_(c, "\"population\":5"));
    // Food 23: two tens (bags) and three units; industry 15 - 3 upkeep: 12, then pollution.
    DOCTEST_CHECK(Has_(c, "\"food\":{\"produced\":23,\"upkeep\":0,\"imports\":0,\"icons\":[{\"kind\":\"net\",\"sprite\":4,\"count\":2},{\"kind\":\"net\",\"sprite\":0,\"count\":3},{\"kind\":\"gap\"}]}"));
    DOCTEST_CHECK(Has_(c, "\"icons\":[{\"kind\":\"net\",\"sprite\":5,\"count\":1},{\"kind\":\"net\",\"sprite\":1,\"count\":2},{\"kind\":\"pollution\",\"sprite\":9,\"count\":2},{\"kind\":\"gap\"},{\"kind\":\"gap\"}]"));
    // Jobs: three farmers, one worker (race 9 * 13 + job * 2 + 1), the android scientist.
    // Each with what a click picks up there (COLMOVE::Get_Cluster): it and the identical ones after it.
    DOCTEST_CHECK(Has_(c, "{\"job\":0,\"colonists\":[{\"pop\":0,\"sprite\":118,\"state\":\"citizen\",\"cluster\":[0,1,2]},{\"pop\":1,"));
    DOCTEST_CHECK(Has_(c, "{\"pop\":2,\"sprite\":118,\"state\":\"citizen\",\"cluster\":[2]}"));
    DOCTEST_CHECK(Has_(c, "{\"job\":1,\"colonists\":[{\"pop\":3,\"sprite\":120,\"state\":\"citizen\",\"cluster\":[3]}]}"));
    DOCTEST_CHECK(Has_(c, "{\"job\":2,\"colonists\":[{\"pop\":4,\"sprite\":169,\"state\":\"android\",\"cluster\":[4]}]}"));
    // The build: the star base, with its price; its picture is the satellite's (COLONY.LBX 9 + 2).
    DOCTEST_CHECK(Has_(c, "\"build\":{\"id\":40,\"name\":\"B40\",\"auto\":false,\"picture\":{\"lbx\":\"COLONY.LBX\",\"entry\":11},\"cost\":500,\"spent\":120,\"bought\":0,\"turns\":4,\"buy_cost\":1200"));
    // Defences: the star base not built, Artemis built, no portal.
    DOCTEST_CHECK(Has_(c, "{\"building\":40,\"name\":\"B40\",\"built\":false,\"sprite\":11}"));
    DOCTEST_CHECK(Has_(c, "{\"building\":3,\"name\":\"B3\",\"built\":true,\"sprite\":16}"));
    // Garrison: race 9's marines (9 * 13 + 7) and tanks (+ 9).
    DOCTEST_CHECK(Has_(c, "\"garrison\":{\"marines\":13,\"marine_sprite\":124,\"armor\":6,\"armor_sprite\":126}"));
    // Buildings: the Artemis net in orbit too (1.0.1: satellites were left out and so could not be
    // sold), then the barracks.
    DOCTEST_CHECK(Has_(c, "\"buildings\":[{\"building\":3,\"name\":\"B3\",\"sellable\":true,"));
    DOCTEST_CHECK(Has_(c, "{\"building\":22,\"name\":\"B22\",\"sellable\":true,\"refund\":150,"));
}

DOCTEST_TEST_CASE("the build's progress fields follow Apply_Production") {
    Set_Up_();
    snprintf(TEXT_FORMAT::format[TEXT_FORMAT::ROW_PROD].template_text,
        sizeof(TEXT_FORMAT::format[TEXT_FORMAT::ROW_PROD].template_text), "$TURNS$ cycles ($TOTAL_PROD$ of $PRODUCT_COST$)");
    const auto query = [] { return Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}"); };
    const auto message = [](int16_t slot, MSG_COLONY_SUBTYPE subtype) {
        MSG_::msgs[slot] = s_MSG{};
        MSG_::msgs[slot].msg_type = MSG_TYPE_COLONY;
        MSG_::msgs[slot].u.colony.planet_idx = 0;
        MSG_::msgs[slot].u.colony.subtype = subtype;
    };

    // The turns in the CFG's words; 15 industry less 3 upkeep next turn; nothing finished, no multibuild.
    std::string c = query();
    DOCTEST_CHECK(Has_(c, "\"turns_text\":\"4 cycles (120 of 500)\",\"halted\":false,\"per_turn\":12,\"carried\":0,"
                          "\"multibuild\":false,\"next_by_autobuild\":false"));

    // A space anomaly stops production: nothing next turn.
    TEST_COLONY::anomaly_colony = 0;
    c = query();
    DOCTEST_CHECK(Has_(c, "\"halted\":true,\"per_turn\":0,"));
    TEST_COLONY::anomaly_colony = -1;

    // An item finished this turn: the store came over from it. Spies with no room still spent
    // theirs; an android with no room kept its cost in store.
    message(0, MSG_COLONY_SUBTYPE_PRODUCTION_COMPLETED);
    TEST_MESSAGES::count = 1;
    DOCTEST_CHECK(Has_(query(), "\"carried\":120,"));
    message(0, MSG_COLONY_SUBTYPE_NO_ROOM_FOR_SPY);
    DOCTEST_CHECK(Has_(query(), "\"carried\":120,"));
    message(0, MSG_COLONY_SUBTYPE_NO_ROOM_FOR_ANDROID);
    message(1, MSG_COLONY_SUBTYPE_PRODUCTION_COMPLETED);
    TEST_MESSAGES::count = 2;
    DOCTEST_CHECK(Has_(query(), "\"carried\":0,"));
    MSG_::msgs[0].u.colony.planet_idx = 1; // another colony's android
    DOCTEST_CHECK(Has_(query(), "\"carried\":120,"));
    TEST_MESSAGES::count = 0;

    // Multibuild: the leftover goes on into the queue's next item.
    COLCALC::multibuild = 1;
    s_colony& col = c_colonies_[0];
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":false,")); // nothing queued
    col.producing[1] = BUILDING_MARINE_BARRACKS;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":true,\"next_by_autobuild\":false"));
    col.producing[1] = COLONY_PRODUCTION_HOUSING;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":false,"));
    // Only from and into non-buildings under multibuild_nonbuilding_products_only; a repeating
    // item goes on into itself.
    COLCALC::multibuild_nonbuilding_products_only = 1;
    col.producing[1] = BUILDING_MARINE_BARRACKS;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":false,"));
    col.producing[0] = COLONY_PRODUCTION_SPY;
    col.producing[1] = COLONY_PRODUCTION_REPEAT;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":true,"));
    col.producing[1] = COLONY_PRODUCTION_FREIGHTERS;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":true,"));
    // With nothing usable next, legacy autobuild picks a building, housing or trade goods: only
    // without the non-building rule does the leftover go on.
    col.producing[1] = COLONY_PRODUCTION_NONE;
    col.auto_building = BUILD_QUEUE::AUTOBUILD_LEGACY;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":false,\"next_by_autobuild\":true"));
    COLCALC::multibuild_nonbuilding_products_only = 0;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":true,\"next_by_autobuild\":true"));
    col.producing[1] = COLONY_PRODUCTION_HOUSING;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":true,\"next_by_autobuild\":true"));
    COLCALC::multibuild = 0;
    DOCTEST_CHECK(Has_(query(), "\"multibuild\":false,\"next_by_autobuild\":true"));
    TEXT_FORMAT::format[TEXT_FORMAT::ROW_PROD].template_text[0] = '\0';
}

DOCTEST_TEST_CASE("every standing building but the capitol is listed and can be sold; a base under a better one is not (1.0.1)") {
    Set_Up_();
    s_colony& col = c_colonies_[0];
    for (int16_t id = 1; id < BUILDING_COUNT; ++id) {
        col.buildings[id] = 1;
    }
    // A colony with a star fortress has no lower base (ERICNET::Remove_Building's upgrade), but
    // the original shows only the best one anyway (Sat_Should_Be_Replaced).
    const std::string c = Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}");
    for (int16_t id = 1; id < BUILDING_COUNT; ++id) {
        char entry[64];
        snprintf(entry, sizeof(entry), "{\"building\":%d,\"name\":\"B%d\",\"sellable\":%s,", id, id, id == BUILDING_CAPITOL ? "false" : "true");
        const bool hidden = id == BUILDING_STAR_BASE || id == BUILDING_BATTLESTATION;
        DOCTEST_CHECK_MESSAGE(Has_(c, entry) != hidden, "building ", id);
    }
    // The fortress, the portal and the Artemis net sell; the hidden base and the capitol don't.
    for (const int16_t id : {(int16_t)BUILDING_STAR_FORTRESS, (int16_t)BUILDING_DIMENSIONAL_PORTAL, (int16_t)BUILDING_ARTEMIS_SYSTEM_NET}) {
        char verb[96];
        snprintf(verb, sizeof(verb), "{\"verb\":\"sell_building\",\"colony\":0,\"building\":%d}", id);
        DOCTEST_CHECK_MESSAGE(Has_(Run_(verb), "\"sold\":true"), "building ", id);
    }
    col.buildings[BUILDING_STAR_FORTRESS] = 1;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"sell_building\",\"colony\":0,\"building\":40}"), "refused"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"sell_building\",\"colony\":0,\"building\":9}"), "refused"));
    DOCTEST_CHECK(TEST_COLONY::sells == 3);
}

DOCTEST_TEST_CASE("colony_breakdowns gives the legacy right-click breakdowns and leaves the colony as it was") {
    Set_Up_();
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony_breakdowns\",\"colony\":1}"), "bad_args")); // not the player's
    const int32_t food_before = MOX::colony[0].production[ECON_FOOD];
    const std::string b = Run_("{\"verb\":\"query\",\"what\":\"colony_breakdowns\",\"colony\":0}");
    // The tab stops are gone; each line a row; the one after the blank line is the total.
    DOCTEST_CHECK(Has_(b, "\"food\":{\"title\":\"Food Summary\",\"rows\":[{\"total\":false,\"value\":\"+3\",\"label\":\"Produced by food\"},"
                          "{\"total\":false,\"value\":\"-1\",\"label\":\"Gravity penalty\"},{\"total\":true,\"value\":\"+2\",\"label\":\"Total food\"}]}"));
    for (const char* kind : {"\"bc\":", "\"industry\":", "\"research\":", "\"morale\":"}) {
        DOCTEST_CHECK(Has_(b, kind));
    }
    // The calculators rewrote the colony; the query put it back.
    const int32_t food_after = MOX::colony[0].production[ECON_FOOD]; // a copy: s_colony is packed
    DOCTEST_CHECK(food_after == food_before);
}

DOCTEST_TEST_CASE("the occupation policy: shown for captured people, set by set_occupation (owner, 2026-11-19)") {
    Set_Up_();
    TEST_COLONY::captured_people = false;
    DOCTEST_CHECK_FALSE(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}"), "\"occupation\""));
    TEST_COLONY::captured_people = true;
    c_colonies_[0].occupation_policy = 3;
    c_players_[0].traits[TRAIT_CURRENT_GOVERNMENT] = GOVERNMENT_DICTATORSHIP;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}"), "\"occupation\":{\"annihilate\":false,\"can_annihilate\":true}"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"set_occupation\",\"colony\":0,\"annihilate\":1}"), "\"annihilate\":true"));
    DOCTEST_CHECK(c_colonies_[0].occupation_policy == 0);
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"set_occupation\",\"colony\":0,\"annihilate\":0}"), "\"annihilate\":false"));
    DOCTEST_CHECK(c_colonies_[0].occupation_policy == 3);
    // Democracies keep conquered people: annihilation is refused, and the pane greys it out.
    c_players_[0].traits[TRAIT_CURRENT_GOVERNMENT] = GOVERNMENT_DEMOCRACY;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony\",\"colony\":0}"), "\"can_annihilate\":false"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"set_occupation\",\"colony\":0,\"annihilate\":1}"), "refused"));
    DOCTEST_CHECK(c_colonies_[0].occupation_policy == 3);
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"set_occupation\",\"colony\":0,\"annihilate\":2}"), "bad_args"));
    TEST_COLONY::captured_people = false;
}

// VIEW COLONY natively (2026-11-20): the landscape's layers back to front, the screen's tables put
// back afterwards.
DOCTEST_TEST_CASE("colony_landscape lists the landscape view's layers and restores the screen's tables") {
    Set_Up_();
    c_planets_[0].climate_bg_type = 1;
    c_colonies_[0].climate = 2; // the backdrop: PLANETS.LBX 1 + 2 * 3 = 7
    memset(COLONY::colony_bldgs, 0, sizeof(COLONY::colony_bldgs));
    const std::string land = Run_("{\"verb\":\"query\",\"what\":\"colony_landscape\",\"colony\":0}");
    DOCTEST_CHECK(Has_(land, "\"layers\":[{\"lbx\":\"COLONY2.LBX\",\"entry\":49,\"x\":0,\"y\":0,\"anchor\":\"top_left\"},{\"lbx\":\"PLANETS.LBX\",\"entry\":7"));
    DOCTEST_CHECK(Has_(land, "{\"lbx\":\"COLROADS.LBX@7\",\"entry\":7,\"x\":0,\"y\":0,\"anchor\":\"top_left\"}"));
    DOCTEST_CHECK(Has_(land, "{\"lbx\":\"COLVEGGI.LBX@7\",\"entry\":3,\"x\":100,\"y\":200,\"anchor\":\"bottom\"}"));
    // The Automated Factory (id 7): bldg0.lbx, cell (0, 0), its ten's seventh: 0 + 6 * 36.
    DOCTEST_CHECK(Has_(land, "{\"lbx\":\"BLDG0.LBX@7\",\"entry\":216,"));
    DOCTEST_CHECK(COLONY::colony_bldgs[0].buildings[0] == 0); // put back
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"colony_landscape\",\"colony\":1}"), "bad_args")); // not the player's
}

DOCTEST_TEST_CASE("the help query reads a help record by topic (the right click's help)") {
    Set_Up_();
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"help\"}"), "bad_args"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"query\",\"what\":\"help\",\"topic\":-1}"), "bad_args"));
    const std::string help = Run_("{\"verb\":\"query\",\"what\":\"help\",\"topic\":483}");
    DOCTEST_CHECK(Has_(help, "\"topic\":483"));
    DOCTEST_CHECK(Has_(help, "\"title\":")); // no HELP.LBX in the tests: empty, but there
}

DOCTEST_TEST_CASE("move_colonist and buy are the colony screen's actions (WP3.4)") {
    Set_Up_();
    // A farmer to research.
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":0,\"pop\":0,\"job\":2}"), "\"moved\":true"));
    DOCTEST_CHECK(((c_colonies_[0].pop[0] >> 7) & 3) == 2);
    DOCTEST_CHECK((c_colonies_[0].pop[0] & 0x200) != 0);
    DOCTEST_CHECK(TEST_COLONY::colony_calculations == 1);
    // A refusal (the game's help message) puts it back where it was, still assigned.
    TEST_COLONY::refuse_job = true;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":0,\"pop\":1,\"job\":1}"), "\"moved\":false"));
    DOCTEST_CHECK(((c_colonies_[0].pop[1] >> 7) & 3) == 0);
    DOCTEST_CHECK((c_colonies_[0].pop[1] & 0x200) != 0);
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":1,\"pop\":0,\"job\":1}"), "bad_args"));
    // BUY, then BUY again un-buys.
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"buy\",\"colony\":0}"), "\"bought\":true"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"buy\",\"colony\":0}"), "\"bought\":false"));
    DOCTEST_CHECK(TEST_COLONY::buys == 2);
}

DOCTEST_TEST_CASE("build_options lists what CHANGE offers; build_commit replays the edits (WP3.4b)") {
    Set_Up_();
    static char design_name[] = "Warship";
    snprintf(c_players_[0].ship_designs[0].name, sizeof(c_players_[0].ship_designs[0].name), "%s", design_name);
    static char hull[] = "Cruiser";
    TECHDATA::hull_data[0].name = hull;
    static char part[] = "Part";
    TECHDATA::shields[0].name = part;
    TECHDATA::computers[0].name = part;
    TECHDATA::armor[0].name = part;
    TECHDATA::drives[0].name = part;
    c_players_[0].ship_designs[0].ship_weapon[0].type = 1;
    c_players_[0].ship_designs[0].ship_weapon[0].count = 4;
    COLONY::colony_handle = -7; // the popup's globals before: put back after
    // The build time if built next: 200 already put in, 450 industry less 50 upkeep: 2,000 left
    // at 400 a turn is 5 turns (from nothing, cost / industry + 1, it would be 7).
    c_colonies_[0].production_spent = 200;
    c_colonies_[0].production[ECON_INDUSTRY] = 450;
    c_colonies_[0].maintenance[ECON_INDUSTRY] = 50;
    const std::string options = Run_("{\"verb\":\"query\",\"what\":\"build_options\",\"colony\":0}");
    DOCTEST_CHECK(Has_(options, "\"buildings\":[{\"id\":-2,"));
    DOCTEST_CHECK(Has_(options, "{\"id\":22,\"name\":\"B22\""));
    DOCTEST_CHECK(Has_(options, "\"cost\":2200,\"turns\":5,\"upkeep\":"));
    DOCTEST_CHECK(Has_(options, "{\"separator\":true}"));
    DOCTEST_CHECK(Has_(options, "\"name\":\"Warship\""));
    DOCTEST_CHECK(Has_(options, "\"hull\":\"Cruiser\",\"shield\":\"Part\""));
    DOCTEST_CHECK(Has_(options, "\"weapons\":[{\"text\":\"4 Laser\"}]"));
    DOCTEST_CHECK(Has_(options, "\"queue\":[{\"id\":40,"));
    DOCTEST_CHECK(COLONY::colony_handle == -7);
    // The commit: the edits in order, quietly, with the colony's seed, then the popup's OK.
    TEST_COLONY::build_calls.clear();
    TEST_NATIVE::seeds_set.clear();
    TEST_NATIVE::random_seed = 1234;
    const std::string commit = Run_("{\"verb\":\"build_commit\",\"colony\":0,\"auto\":true,\"edits\":["
                                    "{\"add\":22},{\"add\":-50,\"repeat\":true},{\"move\":[1,0]},{\"delete\":2}]}");
    DOCTEST_CHECK(Has_(commit, "\"applied\":4"));
    DOCTEST_CHECK(TEST_COLONY::build_calls ==
        std::vector<std::string>{"add 22 quiet", "add -50 repeat quiet", "move 1 0", "delete 2", "commit quiet"});
    DOCTEST_CHECK(TEST_NATIVE::seeds_set == std::vector<uint32_t>{0, 1234}); // the colony's number, then back
    DOCTEST_CHECK(TEST_NATIVE::random_seed == 1234);
    DOCTEST_CHECK(+c_colonies_[0].producing[0] == 22);
    DOCTEST_CHECK(+c_colonies_[0].producing[1] == BUILDING_STAR_BASE);
    DOCTEST_CHECK(c_colonies_[0].auto_building == 1);
    DOCTEST_CHECK_FALSE(COLBLDG::quiet_ui);
    DOCTEST_CHECK(COLONY::colony_handle == -7);
}

DOCTEST_TEST_CASE("build_commit keeps a bought front item first, as the popup does") {
    Set_Up_();
    c_colonies_[0].producing[0] = BUILDING_STAR_BASE;
    c_colonies_[0].producing[1] = COLONY_PRODUCTION_REPEAT;
    c_colonies_[0].producing[2] = 22;
    c_colonies_[0].producing[3] = 23;
    c_colonies_[0].bought_outright = 100;
    TEST_COLONY::build_calls.clear();
    const std::string commit = Run_("{\"verb\":\"build_commit\",\"colony\":0,\"edits\":["
                                    "{\"move\":[2,0]},{\"move\":[0,3]},{\"move\":[2,1]},{\"move\":[3,2]}]}");
    DOCTEST_CHECK(Has_(commit, "\"applied\":1"));
    DOCTEST_CHECK(TEST_COLONY::build_calls == std::vector<std::string>{"move 3 2", "commit quiet"});
    DOCTEST_CHECK(+c_colonies_[0].producing[0] == BUILDING_STAR_BASE);
    // Not bought: the same move to the front goes through.
    c_colonies_[0].bought_outright = 0;
    TEST_COLONY::build_calls.clear();
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"build_commit\",\"colony\":0,\"edits\":[{\"move\":[2,0]}]}"), "\"applied\":1"));
    DOCTEST_CHECK(TEST_COLONY::build_calls == std::vector<std::string>{"move 2 0", "commit quiet"});
}

DOCTEST_TEST_CASE("REFIT lists the warships in orbit and their designs; a refit edit queues the ship (WP3.4b)") {
    Set_Up_();
    s_ship_data* ships = c_ships_;
    ships[3].owner = 0;
    ships[3].status = 0;
    ships[3].location = 0;
    ships[3].d.ship_type = SHIP_TYPE_COMBAT;
    ships[3].d.size = 2;
    snprintf(ships[3].d.name, sizeof(ships[3].d.name), "Old Guard");
    ships[4] = ships[3];
    ships[4].location = 1; // elsewhere
    snprintf(c_players_[0].ship_designs[1].name, sizeof(c_players_[0].ship_designs[1].name), "New Guard");
    c_players_[0].ship_designs[1].size = 2;
    snprintf(c_players_[0].ship_designs[2].name, sizeof(c_players_[0].ship_designs[2].name), "Other Hull");
    c_players_[0].ship_designs[2].size = 3;
    static char hull[] = "Cruiser";
    for (auto& h : TECHDATA::hull_data) {
        h.name = hull;
    }
    // Without Chemistry and Nuclear Fission the button only says why.
    std::string options = Run_("{\"verb\":\"query\",\"what\":\"build_options\",\"colony\":0}");
    DOCTEST_CHECK(Has_(options, "\"refit\":{\"available\":false,\"message\":"));
    std::string commit = Run_("{\"verb\":\"build_commit\",\"colony\":0,\"edits\":[{\"refit\":3,\"design\":1}]}");
    DOCTEST_CHECK(Has_(commit, "\"applied\":0"));
    c_players_[0].tech_fields[TECH_FIELD_CHEMISTRY] = TECH_RESEARCH_STATUS_RESEARCHED;
    c_players_[0].tech_fields[TECH_FIELD_NUCLEAR_FISSION] = TECH_RESEARCH_STATUS_RESEARCHED;
    options = Run_("{\"verb\":\"query\",\"what\":\"build_options\",\"colony\":0}");
    DOCTEST_CHECK(Has_(options, "\"refit\":{\"available\":true,\"ships\":[{\"ship\":3,\"name\":\"Old Guard\""));
    DOCTEST_CHECK(Has_(options, "\"targets\":[{\"design\":1,\"name\":\"New Guard\",\"cost\":25}]"));
    DOCTEST_CHECK_FALSE(Has_(options, "\"ship\":4"));
    DOCTEST_CHECK(Has_(options, "\"slots\":7"));
    // A design of another size is refused, as the popup refuses it.
    commit = Run_("{\"verb\":\"build_commit\",\"colony\":0,\"edits\":[{\"refit\":3,\"design\":2},{\"refit\":3,\"design\":1}]}");
    DOCTEST_CHECK(Has_(commit, "\"applied\":1"));
    DOCTEST_CHECK(+c_colonies_[0].producing[1] == COLBLDG::Colony_Production_From_Ship_Index(3));
    DOCTEST_CHECK(ships[3].status == 4);
    DOCTEST_CHECK(std::string(ships[3].d.name) == "New Guard");
    // The queued ship is described from its own record: no option has its id.
    options = Run_("{\"verb\":\"query\",\"what\":\"build_options\",\"colony\":0}");
    const std::string queue = options.substr(options.find("\"queue\":["));
    DOCTEST_CHECK(Has_(queue, "New Guard"));
    // (The part names come from a table an earlier test case loads: not checked, so the case
    // also passes on its own.)
    DOCTEST_CHECK(Has_(queue, "\"cost\":250,\"turns\":11,\"hull\":\"Cruiser\""));
    // A refit taken off again in the same commit puts the ship back (the popup would scrap it).
    ships[3].status = 0;
    snprintf(ships[3].d.name, sizeof(ships[3].d.name), "Old Guard");
    c_colonies_[0].producing[1] = COLONY_PRODUCTION_NONE;
    commit = Run_("{\"verb\":\"build_commit\",\"colony\":0,\"edits\":[{\"refit\":3,\"design\":1},{\"delete\":1}]}");
    DOCTEST_CHECK(Has_(commit, "\"applied\":2"));
    DOCTEST_CHECK(ships[3].status == 0);
    DOCTEST_CHECK(std::string(ships[3].d.name) == "Old Guard");
    DOCTEST_CHECK(+c_colonies_[0].producing[1] == COLONY_PRODUCTION_NONE);
}

namespace TEST_NATIVE {
    extern int helps;
} // namespace TEST_NATIVE

DOCTEST_TEST_CASE("a cluster of colonists moves together; buildings sell with the game's question (WP3.4)") {
    Set_Up_();
    // The three farmers to industry: all move.
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":0,\"pops\":[0,1,2],\"job\":1}"), "\"count\":3"));
    for (int i = 0; i < 3; ++i) {
        DOCTEST_CHECK(((c_colonies_[0].pop[i] >> 7) & 3) == 1);
    }
    // Back to farming, refused after the first: the rest stay where they were, assigned.
    TEST_COLONY::refuse_after = 1;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":0,\"pops\":[0,1,2],\"job\":0}"), "\"count\":1"));
    DOCTEST_CHECK(((c_colonies_[0].pop[0] >> 7) & 3) == 0);
    DOCTEST_CHECK(((c_colonies_[0].pop[1] >> 7) & 3) == 1);
    DOCTEST_CHECK((c_colonies_[0].pop[1] & 0x200) != 0);
    DOCTEST_CHECK(((c_colonies_[0].pop[2] >> 7) & 3) == 1);
    // A colonist of another kind in the list doesn't come along (only a cluster moves).
    TEST_COLONY::refuse_after = -1;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"move_colonist\",\"colony\":0,\"pops\":[1,4],\"job\":2}"), "\"count\":1"));
    DOCTEST_CHECK(((c_colonies_[0].pop[4] >> 7) & 3) == 2);
    // Sell: the game's question; Yes takes it away and pays half its cost.
    const int32_t bc = c_players_[0].bc;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"sell_building\",\"colony\":0,\"building\":22}"), "\"sold\":true"));
    DOCTEST_CHECK(c_colonies_[0].buildings[BUILDING_MARINE_BARRACKS] == 0);
    DOCTEST_CHECK(+c_players_[0].bc == bc + 150);
    // Not standing, or one that can't be scrapped (the capitol): refused before any question.
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"sell_building\",\"colony\":0,\"building\":22}"), "refused"));
    c_colonies_[0].buildings[BUILDING_CAPITOL] = 1;
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"sell_building\",\"colony\":0,\"building\":9}"), "refused"));
    DOCTEST_CHECK(TEST_COLONY::sells == 1);
}

namespace TEST_COLONY {
    extern int16_t event_colony;
    extern int send_calls;
} // namespace TEST_COLONY

DOCTEST_TEST_CASE("the Colonies panel's list and settlers to another colony (WP3.5a)") {
    Set_Up_();
    // A second colony of the player's, and an outpost (not listed).
    s_colony extra[4] = {c_colonies_[0], c_colonies_[1], {}, {}};
    extra[2].owner = 0;
    extra[2].planet = 1;
    extra[2].n_pops = 1;
    extra[2].pop[0] = Pop_(0, 1);
    extra[2].producing[0] = BUILDING_MARINE_BARRACKS;
    extra[3].owner = 0;
    extra[3].planet = 1;
    extra[3].outpost_flag = 1;
    MOX::colony = extra;
    MOX::NUM_COLONIES = 4;
    TEST_COLONY::event_colony = 2;
    c_players_[0].bc = 777;
    c_players_[0].surplus_bc = -5;
    c_players_[0].total_pop = 6;
    const std::string list = Run_("{\"verb\":\"query\",\"what\":\"colonies\"}");
    DOCTEST_CHECK(Has_(list, "\"ok\":true"));
    DOCTEST_CHECK(Has_(list, "\"colony\":0"));
    DOCTEST_CHECK(Has_(list, "\"colony\":2"));
    DOCTEST_CHECK(!Has_(list, "\"colony\":1")); // another player's
    DOCTEST_CHECK(!Has_(list, "\"colony\":3")); // an outpost
    DOCTEST_CHECK(Has_(list, "\"event\":\"Plague\",\"event_good\":false"));
    DOCTEST_CHECK(Has_(list, "\"reserve\":777"));
    DOCTEST_CHECK(Has_(list, "\"income\":-5"));
    DOCTEST_CHECK(Has_(list, "\"turns\":4"));
    // The build ranks (the fake sorts by item id): the barracks (22) before the Star Base (40).
    DOCTEST_CHECK(Has_(list, "\"id\":22,\"rank\":0"));
    DOCTEST_CHECK(Has_(list, "\"id\":40,\"rank\":1"));
    // The three farmers (a cluster) to colony 2 as workers: they leave colony 0.
    const std::string sent = Run_("{\"verb\":\"send_colonists\",\"from\":0,\"pop\":0,\"to\":2,\"job\":1}");
    DOCTEST_CHECK(Has_(sent, "\"moved\":3"));
    DOCTEST_CHECK((uint8_t)extra[0].n_pops == 2);
    DOCTEST_CHECK((uint8_t)extra[2].n_pops == 4);
    DOCTEST_CHECK(((extra[2].pop[3] >> 7) & 3) == 1);
    DOCTEST_CHECK(TEST_COLONY::send_calls == 1);
    // Not to an outpost, not from another player's colony.
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"send_colonists\",\"from\":0,\"pop\":0,\"to\":3,\"job\":1}"), "bad_args"));
    DOCTEST_CHECK(Has_(Run_("{\"verb\":\"send_colonists\",\"from\":1,\"pop\":0,\"to\":2,\"job\":1}"), "bad_args"));
    DOCTEST_CHECK(TEST_COLONY::send_calls == 1);
    MOX::colony = c_colonies_;
    MOX::NUM_COLONIES = 2;
    TEST_COLONY::event_colony = -1;
}

// Item 73: the help file's markup as plain text (commands_internal.h Help_Text). Synthetic records
// in the original's and the mods' two styles.
namespace antares::commands::internal {
    std::string Help_Text(const char* text, size_t max_length, std::optional<int>* cost);
}

TEST_CASE("help text: the help box's markup becomes plain lines") {
    using antares::commands::internal::Help_Text;
    std::optional<int> cost;
    // The original's style: "Cost[n]:", " ^\t" bullets, a tab inside a sentence.
    const char original[] = "Cost[6]: A unified   government.\n ^\tAgents get a +15 bonus due to \tthe lack of traitors.\n ^\tMore.\n";
    CHECK(Help_Text(original, sizeof(original), &cost) ==
        "A unified government.\n\xE2\x80\xA2  Agents get a +15 bonus due to the lack of traitors.\n\xE2\x80\xA2  More.");
    CHECK(cost == 6);
    // The mods' style: "^  " bullets whose next line starts at a column stop ("\aX13.").
    const char mods[] = "Cost[-4] Intro:\n\n^  A +50% bonus to all food\n\aX13.and industry.\n^  Ignored.\n\nMore:\n\n^  Doubled.";
    CHECK(Help_Text(mods, sizeof(mods), &cost) ==
        "Intro:\n\n\xE2\x80\xA2  A +50% bonus to all food and industry.\n\xE2\x80\xA2  Ignored.\n\nMore:\n\n\xE2\x80\xA2  Doubled.");
    CHECK(cost == -4);
    // A table: a row's stops split it into cells; other control bytes go.
    const char table[] = "Sizes:\n\n \aX3.Hull \aX95.Space \n \aX3.Frigate \aX105.25 \n\n     * Note\x14.";
    CHECK(Help_Text(table, sizeof(table), &cost) == "Sizes:\n\nHull\tSpace\nFrigate\t25\n\n* Note.");
    CHECK(!cost.has_value());
    // No markup: unchanged; the length limit holds.
    CHECK(Help_Text("Plain text.", 6, nullptr) == "Plain");
}
