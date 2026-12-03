#pragma once
// WP6.13 (owner, 2026-12-03; play-test item 55): chat conversations in network games, Teams-style.
// A global channel (the original's NET_PACKET_CHAT, unchanged) plus conversations: any player
// starts one and invites others; a diplomacy meeting between two humans uses the conversation of
// exactly those two leaders. Lines travel in one Antares packet, sent only to the members.
//
// This file is the rules alone, with no game state, so they are unit-tested
// (tests/unit/chat_conversations_test.cpp): ids, the packet's layout and checks, who receives a
// line, and what a receiver accepts. net_chat.cpp ties them to the game.

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace antares::chat {
    // The packet id: Antares-only, well clear of the original's (0x00-0x4A, 100) and of the
    // diplomacy and tactical ranges (1000 and up), so a later Redone packet can't take it.
    constexpr uint16_t k_conversation_packet = 0x200;
    constexpr uint32_t k_global = 0; // the global channel, not a conversation
    constexpr size_t k_text_max = 80; // as the original's chat line

    enum e_kind : uint8_t {
        k_line = 0, // a line said in the conversation
        k_members = 1, // the member list (a new conversation, an invitation)
    };

#pragma pack(push, 1)
    struct s_packet {
        uint32_t conv;
        uint8_t members; // a bit per player (MAX_PLAYERS is 8)
        uint8_t kind;
        char text[k_text_max + 2]; // NUL-terminated, always
    };
#pragma pack(pop)
    static_assert(sizeof(s_packet) == 88, "the conversation packet is part of the network protocol");

    uint8_t Bit(int player); // 0 for a player outside 0..7
    // The conversation of exactly two leaders (a diplomacy meeting): the same id on both machines,
    // with no handshake. Pair ids have the top bit set and carry their members.
    uint32_t Pair_Id(int a, int b);
    bool Is_Pair(uint32_t conv);
    // A started conversation: its creator and a counter of the creator's own (never a pair id).
    uint32_t New_Id(int creator, uint32_t counter);

    s_packet Encode(uint32_t conv, uint8_t members, e_kind kind, const std::string& text);
    // A received payload: false if it isn't one (wrong size, unknown kind, no members); the text
    // is cut to its NUL.
    bool Decode(const void* payload, size_t len, s_packet* out);

    // Who gets a packet the sender sends: the members who are playing humans, not the sender.
    uint8_t Recipients(uint8_t members, uint8_t playing_humans, int sender);

    // WP6.3 (owner, 2026-12-03: cross-play with Redone): each Antares build says what it reads,
    // once a network turn, in this packet; Redone ignores it (its dispatchers drop unknown ids). A
    // member who never said so gets conversation lines as the original chat line, sent to them
    // only and marked with the members (Fallback_Text).
    constexpr uint16_t k_hello_packet = 0x201;
    constexpr uint32_t k_hello_magic = 0x52544E41; // "ANTR"
    constexpr uint16_t k_cap_conversations = 1;
#pragma pack(push, 1)
    struct s_hello {
        uint32_t magic;
        uint16_t version; // 1
        uint16_t caps;
    };
#pragma pack(pop)
    static_assert(sizeof(s_hello) == 8, "the hello packet is part of the network protocol");
    s_hello Hello();
    // The capabilities in a received hello, 0 if it isn't one.
    uint16_t Hello_Caps(const void* payload, size_t len);
    // A conversation line for a member who reads only the original chat: "(private: A, B) text",
    // cut to the original's 80 characters. `names`: the other members, as that member sees them.
    std::string Fallback_Text(const std::vector<std::string>& names, const std::string& text);

    struct s_conversation {
        uint32_t id;
        uint8_t members;
    };

    enum e_received : uint8_t {
        k_rejected = 0,
        k_updated = 1, // the member list changed or arrived
        k_said = 2, // a line to show
    };

    // The conversations this machine is in.
    class Store {
    public:
        // Applies a packet from player `from` on the machine of player `me`. Rejected: either of
        // them not a member, a pair whose members aren't its own, or a known conversation's line
        // from someone who isn't in it. A known conversation's member list only grows.
        e_received Receive(int from, int me, const s_packet& packet);
        // This machine's own: a new conversation, an invitation, a pair opened for a meeting.
        const s_conversation& Ensure(uint32_t conv, uint8_t members);
        bool Invite(uint32_t conv, int player);
        const s_conversation* Find(uint32_t conv) const;
        const std::vector<s_conversation>& All() const { return conversations_; }
        void Clear() { conversations_.clear(); }

    private:
        s_conversation* Find_(uint32_t conv);
        std::vector<s_conversation> conversations_;
    };
} // namespace antares::chat
