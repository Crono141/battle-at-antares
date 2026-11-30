#pragma once
// Play-test 2026-11-29 (owner): network chat kept for the session and sendable mid-turn. The game
// throws a chat line away unless the receiver is on the legacy next-turn wait
// (mainscr_network.cpp, CHAT::chat_info); every line is also kept here, for the native galaxy's
// chat drop-down and the native next-turn wait. Nothing on the wire changes.

#include <cstdint>
#include <string>

namespace antares::net_chat {
    // A line received (NET_PACKET_CHAT; the sender's own lines come back to it too).
    void Append(int32_t from_player, const char* text);
    // A new session (or the end of one): the log starts empty.
    void Clear();
    // {"lines": [{"seq", "player", "name", "color", "text", "stardate"}, ...]}, the last 60.
    std::string Json();
} // namespace antares::net_chat
