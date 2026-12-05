#pragma once
// Play-test 2026-11-29 (owner): network chat kept for the session and sendable mid-turn. The game
// throws a chat line away unless the receiver is on the legacy next-turn wait
// (mainscr_network.cpp, CHAT::chat_info); every line is also kept here, for the native galaxy's
// chat drop-down and the native next-turn wait.
// WP6.13 (owner, 2026-12-03): conversations besides the global channel (chat_conversations.h):
// lines carry their conversation (0 global), sent only to the members in an Antares packet.

#include <cstdint>
#include <string>

namespace antares::net_chat {
    // A global line received (NET_PACKET_CHAT; the sender's own lines come back to it too).
    void Append(int32_t from_player, const char* text);
    // A new session (or the end of one): the log and the conversations start empty.
    void Clear();
    // {"lines": [{"seq", "player", "name", "color", "text", "stardate", "conv"}, ...], "convs":
    // [{"id", "members": [...], "pair"}, ...], "me"}: the last 60 lines of each conversation.
    std::string Json();
    // The "lines" array alone (the next-turn wait's snapshot embeds it).
    std::string Lines_Array();

    // WP6.13. This player's line in a conversation (0: the global channel, sent as before):
    // false when the conversation isn't known or the game isn't a network one.
    bool Say(uint32_t conv, const std::string& text);
    // A new conversation of this player and `others` (a bit per player): its id, 0 if none of
    // them is a playing human. The members hear of it at once.
    uint32_t Start(uint8_t others);
    // Adds a playing human to a started conversation (not a meeting's); the members hear of it.
    bool Invite(uint32_t conv, int32_t player);
    // The meeting conversation of this player and `other`, opened here (its first line opens it
    // on the other machine): its id, 0 if `other` isn't a playing human.
    uint32_t Pair(int32_t other);
    // A conversation packet received (mainscr_network.cpp).
    void Receive_Packet(int32_t from_player, const void* payload, uint32_t len);
    // WP6.3: this build's capabilities to the other humans (each network turn), and theirs
    // received (mainscr_network.cpp). A member who never sent them reads only the original chat.
    void Announce();
    void Receive_Hello(int32_t from_player, const void* payload, uint32_t len);
    // Item 64: whether `player` runs an Antares build (its hello arrived; Redone builds send none).
    bool Reads_Antares(int32_t player);
    // A diplomacy meeting's own chat line (dip_scrn.cpp, either side), kept in the leaders' pair
    // conversation too, so a meeting has one history.
    void Note_Meeting_Line(int32_t speaker, int32_t partner, const char* text);
} // namespace antares::net_chat
