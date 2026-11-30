#include "pch.h"

#include "antares/net_chat.h"
#include "antares/native.h"

#include <deque>

namespace antares::net_chat {
    namespace {
        struct s_line {
            int64_t seq;
            int32_t player;
            std::string text;
            int64_t stardate;
        };
        std::deque<s_line> s_lines;
        int64_t s_next_seq = 1;
        constexpr size_t k_kept = 60;

        std::string Clean(const char* text) {
            std::string out;
            for (const char* c = text; c != nullptr && *c != '\0' && out.size() < 80; ++c) {
                if ((unsigned char)*c >= 0x20 && (unsigned char)*c < 0x7F) {
                    out.push_back(*c);
                }
            }
            return out;
        }
    } // namespace

    void Append(int32_t from_player, const char* text) {
        const std::string clean = Clean(text);
        if (clean.empty()) {
            return;
        }
        s_lines.push_back({s_next_seq++, from_player, clean, (int64_t)MOX::stardate});
        while (s_lines.size() > k_kept) {
            s_lines.pop_front();
        }
        native::Post_Snapshot_Json("chat", Json());
    }

    void Clear() {
        s_lines.clear();
        native::Post_Snapshot_Json("chat", Json());
    }

    std::string Json() {
        std::string json = "{\"lines\":[";
        bool first = true;
        for (const s_line& line : s_lines) {
            const bool person = line.player >= 0 && line.player < MAX_PLAYERS && MOX::player != nullptr && line.player < MOX::NUM_PLAYERS;
            const std::string name = person ? std::string(MOX::player[line.player].name) : std::string("GNN");
            json += std::string(first ? "" : ",") + "{\"seq\":" + std::to_string(line.seq) + ",\"player\":" + std::to_string(line.player) +
                ",\"name\":" + native::Quote(name.c_str()) + ",\"color\":" + std::to_string(person ? (int)MOX::player[line.player].color : -1) +
                ",\"text\":" + native::Quote(line.text.c_str()) + ",\"stardate\":" + std::to_string(line.stardate) + "}";
            first = false;
        }
        return json + "]}";
    }
} // namespace antares::net_chat
