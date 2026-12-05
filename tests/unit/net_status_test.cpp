#include "pch.h"

#include <cstring>
#include <vector>

#include "doctest/doctest.h"

#include "antares/net_status.h"
#include "game/netcode.h"

// Play-test item 64: the waiting room's status (net_status.cpp) against a small fake network.
namespace {
    struct s_sent {
        int16_t to;
        uint16_t type;
        antares::net_status::s_status status;
    };
    std::vector<s_sent> sent;
    uint8_t antares_peers = 0; // a bit per player whose hello arrived
    s_player players[MAX_PLAYERS] = {};
} // namespace

namespace NETMOX {
    s_network net;
    uint8_t in_receive_message = 0;
} // namespace NETMOX

namespace {
    std::vector<int16_t> members; // the session's members (net ids)
    bool send_throws = false;
} // namespace

namespace netcode {
    int32_t __cdecl Net_Get_Users(int16_t* users) {
        if (users != nullptr) {
            for (size_t i = 0; i < members.size(); ++i) {
                users[i] = members[i];
            }
        }
        return (int32_t)members.size();
    }
    uint32_t __cdecl Net_Send_Message(int32_t target_id, int16_t msg_type, void* data, uint32_t size) {
        if (send_throws) {
            throw session_lost{};
        }
        s_sent s{(int16_t)target_id, (uint16_t)msg_type, {}};
        if (size == sizeof(s.status)) {
            memcpy(&s.status, data, sizeof(s.status));
        }
        sent.push_back(s);
        return 1;
    }
} // namespace netcode

namespace MOX {
    int16_t PLAYER_NUM = 0;
    int16_t NUM_PLAYERS = 0;
    int32_t stardate = 0;
    s_player* player = nullptr;
} // namespace MOX

namespace antares::native {
    void Net_Wait_Refresh() {}
} // namespace antares::native

namespace antares::net_chat {
    bool Reads_Antares(int32_t player) {
        return (antares_peers & (1u << player)) != 0;
    }
} // namespace antares::net_chat

namespace {
    using antares::net_status::e_label;

    // Three humans: 0 (this machine), 1 (Antares), 2 (Redone: no hello); turn 3511.0.
    void Setup() {
        sent.clear();
        memset(players, 0, sizeof(players));
        memset(&NETMOX::net, 0, sizeof(NETMOX::net));
        NETMOX::net.is_network_active = 1;
        NETMOX::in_receive_message = 0;
        MOX::player = players;
        MOX::NUM_PLAYERS = 3;
        MOX::PLAYER_NUM = 0;
        MOX::stardate = 35110;
        for (int p = 0; p < 3; ++p) {
            players[p].objectives = PLAYER_OBJECTIVE_HUMAN;
            players[p].network_player_id = (int16_t)(10 + p);
        }
        antares_peers = 1u << 1;
        members = {10, 11, 12};
        send_throws = false;
        antares::net_status::Clear();
    }

    antares::net_status::s_status Packet(uint16_t stardate, e_label label) {
        return {antares::net_status::k_status_magic, stardate, (uint8_t)label, 0};
    }
} // namespace

TEST_CASE("net_status: scopes nest and only Antares peers are told, once per change") {
    Setup();
    using antares::net_status::Tick;
    CHECK(antares::net_status::Local() == e_label::playing);
    {
        const antares::net_status::Scope turn(e_label::turn_ended);
        Tick();
        {
            const antares::net_status::Scope fight(e_label::in_combat);
            Tick();
            {
                const antares::net_status::Scope box(e_label::awaiting_combat);
                CHECK(antares::net_status::Local() == e_label::awaiting_combat);
                Tick();
            }
            CHECK(antares::net_status::Local() == e_label::in_combat);
            Tick();
            Tick(); // unchanged: nothing more sent
        }
        CHECK(antares::net_status::Local() == e_label::turn_ended);
        Tick();
    }
    CHECK(antares::net_status::Local() == e_label::playing);
    Tick();
    // Every change went to player 1 only (net id 11); player 2 runs Redone.
    const e_label expected[] = {e_label::turn_ended, e_label::in_combat, e_label::awaiting_combat, e_label::in_combat,
        e_label::turn_ended, e_label::playing};
    REQUIRE(sent.size() == std::size(expected));
    for (size_t i = 0; i < sent.size(); ++i) {
        CHECK(sent[i].to == 11);
        CHECK(sent[i].type == antares::net_status::k_status_packet);
        CHECK(sent[i].status.magic == antares::net_status::k_status_magic);
        CHECK(sent[i].status.stardate == 35110);
        CHECK(sent[i].status.label == (uint8_t)expected[i]);
    }
}

TEST_CASE("net_status: nothing is sent while a packet is being received or outside a network game") {
    Setup();
    const antares::net_status::Scope fight(e_label::in_combat);
    NETMOX::in_receive_message = 1;
    antares::net_status::Tick();
    CHECK(sent.empty());
    NETMOX::in_receive_message = 0;
    NETMOX::net.is_network_active = 0;
    antares::net_status::Tick();
    CHECK(sent.empty());
}

TEST_CASE("net_status: scopes send nothing themselves; the network update does") {
    Setup();
    {
        const antares::net_status::Scope talk(e_label::diplomacy);
        CHECK(sent.empty()); // sending can throw (a dropped router): never from a scope
        antares::net_status::Tick();
        REQUIRE(sent.size() == 1);
        CHECK(sent[0].status.label == (uint8_t)e_label::diplomacy);
    }
    CHECK(sent.size() == 1);
    antares::net_status::Tick();
    REQUIRE(sent.size() == 2);
    CHECK(sent[1].status.label == (uint8_t)e_label::playing);
}

TEST_CASE("net_status: received labels, their turn, and the Redone fallback") {
    Setup();
    // Player 1 is in combat this turn.
    auto fight = Packet(35110, e_label::in_combat);
    antares::net_status::Receive(1, &fight, sizeof(fight));
    CHECK(antares::net_status::For_Player(1, true) == e_label::in_combat);
    // Player 2 (Redone) never sends: the original flag decides.
    CHECK(antares::net_status::For_Player(2, false) == e_label::playing);
    CHECK(antares::net_status::For_Player(2, true) == e_label::turn_ended);
    // A late label from the turn before is dropped; one from the next turn (they have it already) is kept.
    auto late = Packet(35109, e_label::post_combat);
    antares::net_status::Receive(1, &late, sizeof(late));
    CHECK(antares::net_status::For_Player(1, true) == e_label::in_combat);
    auto next = Packet(35111, e_label::playing);
    antares::net_status::Receive(1, &next, sizeof(next));
    CHECK(antares::net_status::For_Player(1, true) == e_label::playing);
    // Once this machine reaches 3511.2 the 3511.1 label is old: the flag decides again.
    MOX::stardate = 35112;
    CHECK(antares::net_status::For_Player(1, true) == e_label::turn_ended);
    // This machine's own row is its own label.
    CHECK(antares::net_status::For_Player(0, true) == e_label::playing);
}

TEST_CASE("net_status: malformed packets are ignored") {
    Setup();
    auto good = Packet(35110, e_label::in_combat);
    auto bad_magic = good;
    bad_magic.magic = 0;
    auto bad_label = Packet(35110, (e_label)99);
    CHECK(antares::net_status::Parse(&good, sizeof(good), 35110) == e_label::in_combat);
    CHECK(antares::net_status::Parse(&good, sizeof(good) - 1, 35110) == e_label::none);
    CHECK(antares::net_status::Parse(&bad_magic, sizeof(bad_magic), 35110) == e_label::none);
    CHECK(antares::net_status::Parse(&bad_label, sizeof(bad_label), 35110) == e_label::none);
    CHECK(antares::net_status::Parse(nullptr, 0, 35110) == e_label::none);
    antares::net_status::Receive(99, &good, sizeof(good)); // no such player: no crash
    CHECK(antares::net_status::Key(e_label::post_combat) == std::string("post_combat"));
}

TEST_CASE("net_status: a player who left the session gets nothing, and a failed send is no crash") {
    // RC3 play-test (owner, 2026-12-05): the host quit to the title and its changed label went to a
    // player who had left; the game's own send ends the game on a failure ("net send error!").
    Setup();
    members = {10}; // player 1 (net id 11) has left
    {
        const antares::net_status::Scope fight(e_label::in_combat);
        antares::net_status::Tick();
    }
    CHECK(sent.empty());
    members = {10, 11};
    send_throws = true; // the router is gone mid-send
    {
        const antares::net_status::Scope fight(e_label::in_combat);
        CHECK_NOTHROW(antares::net_status::Tick());
    }
    CHECK(sent.empty());
}

