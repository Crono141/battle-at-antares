#pragma once
// Play-test item 64 (owner, 2026-12-05): the waiting room shows what every human is doing, as a
// courtesy to the players who aren't fighting: "Playing turn", "Turn ended", "Awaiting combat",
// "In combat", "Post-combat", "Diplomacy" (an AI audience), "Processing" (the host working out the
// turn). Each Antares build works out its own label (scopes around the game's own phases) and
// sends it to the other humans when it changes; only the label leaves the machine (the dragon
// bribe shows as "Playing turn", so it gives nothing away). Redone builds neither send nor read
// it: the receiver falls back to the original "turn ended" flag for them.

#include <cstdint>
#include <string>

namespace antares::net_status {
    enum class e_label : uint8_t {
        none = 0, // no scope: worked out from the game (playing, or turn ended in the wait)
        playing = 1,
        turn_ended = 2,
        awaiting_combat = 3,
        in_combat = 4,
        post_combat = 5,
        diplomacy = 6,
        processing = 7,
    };

    // Antares-only packet ids follow chat_conversations.h (0x200, 0x201); Redone's dispatchers drop
    // unknown ids (mainscr_network.cpp has no default case, in Redone too).
    constexpr uint16_t k_status_packet = 0x202;
    constexpr uint32_t k_status_magic = 0x54415453; // "STAT"
#pragma pack(push, 1)
    struct s_status {
        uint32_t magic;
        uint16_t stardate; // the sender's; a label from another turn is dropped
        uint8_t label;     // e_label
        uint8_t reserved;
    };
#pragma pack(pop)
    static_assert(sizeof(s_status) == 8, "the status packet is part of the network protocol");

    // While one lives, this machine's label is `label` (the innermost scope wins). It sends
    // nothing itself: the next network update does.
    class Scope {
    public:
        explicit Scope(e_label label);
        ~Scope();
        Scope(const Scope&) = delete;
        Scope& operator=(const Scope&) = delete;

    private:
        e_label m_previous;
    };

    // This machine's label now.
    e_label Local();
    // Sends this machine's label to the other humans when it has changed (the network update).
    void Tick();
    // A status packet received (mainscr_network.cpp).
    void Receive(int32_t from_player, const void* payload, uint32_t len);
    // A new session: nothing known.
    void Clear();
    // A player's label for the waiting room: this machine's own, the last one received from that
    // player this turn, else from the original flag (`done`: the player has ended the turn).
    e_label For_Player(int32_t player, bool done);
    // The label's key for the frontend ("playing", "turn_ended", ...).
    const char* Key(e_label label);
    // Pure: a received packet's label, or none when it isn't a valid status for `stardate`.
    e_label Parse(const void* payload, uint32_t len, uint16_t stardate);
} // namespace antares::net_status
