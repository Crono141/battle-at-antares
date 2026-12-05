#include "pch.h"

#include "antares/net_chat.h"
#include "antares/chat_conversations.h"
#include "antares/native.h"

#include <deque>

namespace antares::net_chat {
    namespace {
        struct s_line {
            int64_t seq;
            int32_t player;
            std::string text;
            int64_t stardate;
            uint32_t conv;
        };
        std::deque<s_line> s_lines;
        int64_t s_next_seq = 1;
        constexpr size_t k_kept = 60; // per conversation
        chat::Store s_store;
        uint32_t s_counter = 0;
        uint8_t s_reads_conversations = 0; // a bit per player whose hello said so (WP6.3)

        std::string Clean(const char* text) {
            std::string out;
            for (const char* c = text; c != nullptr && *c != '\0' && out.size() < chat::k_text_max; ++c) {
                if ((unsigned char)*c >= 0x20 && (unsigned char)*c < 0x7F) {
                    out.push_back(*c);
                }
            }
            return out;
        }

        bool Network_Game() {
            return NETMOX::net.is_network_active != 0 && MOX::player != nullptr;
        }

        // The playing humans: a bit each (the conversation rules' "recipients").
        uint8_t Playing_Humans() {
            uint8_t mask = 0;
            for (int32_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
                if (MOX::player[p].objectives == PLAYER_OBJECTIVE_HUMAN && MOX::player[p].eliminated == 0) {
                    mask |= chat::Bit(p);
                }
            }
            return mask;
        }

        void Keep(int32_t player, const std::string& text, uint32_t conv) {
            s_lines.push_back({s_next_seq++, player, text, (int64_t)MOX::stardate, conv});
            size_t in_conv = 0;
            for (const s_line& l : s_lines) {
                in_conv += l.conv == conv ? 1 : 0;
            }
            for (auto it = s_lines.begin(); in_conv > k_kept && it != s_lines.end();) {
                if (it->conv == conv) {
                    it = s_lines.erase(it);
                    --in_conv;
                } else {
                    ++it;
                }
            }
        }

        void Post() {
            native::Post_Snapshot_Json("chat", Json());
        }

        void Send_Hello_To(int32_t p) {
            chat::s_hello hello = chat::Hello();
            NETMOX::Mox_Send_Message(MOX::player[p].network_player_id, chat::k_hello_packet, &hello, sizeof(hello));
        }

        void Send(const chat::s_packet& packet) {
            chat::s_packet copy = packet;
            const uint8_t to = chat::Recipients(packet.members, Playing_Humans(), MOX::PLAYER_NUM);
            for (int32_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
                if ((to & chat::Bit(p)) == 0) {
                    continue;
                }
                if ((s_reads_conversations & chat::Bit(p)) != 0) {
                    NETMOX::Mox_Send_Message(MOX::player[p].network_player_id, chat::k_conversation_packet, &copy, sizeof(copy));
                } else if (packet.kind == chat::k_line) {
                    // WP6.3: a Redone player (or a build that hasn't said hello yet) reads only the
                    // original chat: the line as one, to them only, marked with the other members.
                    std::vector<std::string> names;
                    for (int32_t m = 0; m < MOX::NUM_PLAYERS && m < MAX_PLAYERS; ++m) {
                        if ((packet.members & chat::Bit(m)) != 0 && m != p && m != MOX::PLAYER_NUM) {
                            names.push_back(MOX::player[m].name);
                        }
                    }
                    char line[chat::k_text_max + 1] = {};
                    strlcpy(line, chat::Fallback_Text(names, packet.text).c_str(), sizeof(line));
                    NETMOX::Mox_Send_Message(MOX::player[p].network_player_id, NET_PACKET_CHAT, line, (uint32_t)(strlen(line) + 1));
                }
            }
            RUSS::Mox_Update();
        }
    } // namespace

    void Append(int32_t from_player, const char* text) {
        const std::string clean = Clean(text);
        if (clean.empty()) {
            return;
        }
        Keep(from_player, clean, chat::k_global);
        Post();
    }

    void Clear() {
        s_lines.clear();
        s_store.Clear();
        s_counter = 0;
        s_reads_conversations = 0;
        Post();
    }

    std::string Lines_Array() {
        std::string json = "[";
        bool first = true;
        for (const s_line& line : s_lines) {
            const bool person = line.player >= 0 && line.player < MAX_PLAYERS && MOX::player != nullptr && line.player < MOX::NUM_PLAYERS;
            const std::string name = person ? std::string(MOX::player[line.player].name) : std::string("GNN");
            json += std::string(first ? "" : ",") + "{\"seq\":" + std::to_string(line.seq) + ",\"player\":" + std::to_string(line.player) +
                ",\"name\":" + native::Quote(name.c_str()) + ",\"color\":" + std::to_string(person ? (int)MOX::player[line.player].color : -1) +
                ",\"text\":" + native::Quote(line.text.c_str()) + ",\"stardate\":" + std::to_string(line.stardate) +
                ",\"conv\":" + std::to_string(line.conv) + "}";
            first = false;
        }
        return json + "]";
    }

    std::string Json() {
        std::string json = "{\"lines\":" + Lines_Array() + ",\"convs\":[";
        bool first = true;
        for (const chat::s_conversation& c : s_store.All()) {
            json += std::string(first ? "" : ",") + "{\"id\":" + std::to_string(c.id) + ",\"pair\":" + (chat::Is_Pair(c.id) ? "true" : "false") + ",\"members\":[";
            bool first_member = true;
            for (int32_t p = 0; p < MAX_PLAYERS; ++p) {
                if ((c.members & chat::Bit(p)) != 0) {
                    json += std::string(first_member ? "" : ",") + std::to_string(p);
                    first_member = false;
                }
            }
            json += "]}";
            first = false;
        }
        // The playing humans, for the conversations' names and the invitation list.
        json += "],\"humans\":[";
        first = true;
        const uint8_t humans = MOX::player != nullptr ? Playing_Humans() : 0;
        for (int32_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
            if ((humans & chat::Bit(p)) != 0) {
                json += std::string(first ? "" : ",") + "{\"player\":" + std::to_string(p) + ",\"name\":" + native::Quote(MOX::player[p].name) +
                    ",\"race\":" + native::Quote(MOX::player[p].race_name) + ",\"color\":" + std::to_string((int)MOX::player[p].color) + "}";
                first = false;
            }
        }
        return json + "],\"me\":" + std::to_string(MOX::player != nullptr ? (int)MOX::PLAYER_NUM : -1) + "}";
    }

    bool Say(uint32_t conv, const std::string& text) {
        const std::string clean = Clean(text.c_str());
        if (clean.empty() || !Network_Game()) {
            return false;
        }
        if (conv == chat::k_global) {
            char line[chat::k_text_max + 1] = {};
            strlcpy(line, clean.c_str(), sizeof(line));
            CHAT::Send_Chat_Msg(line); // to every human, this machine too (it comes back as Append)
            return true;
        }
        const chat::s_conversation* c = s_store.Find(conv);
        if (c == nullptr) {
            return false;
        }
        if (chat::Is_Pair(conv)) {
            // In an open meeting with them: as the audience's own chat, which a classic partner's
            // audience shows too (it lands in this conversation on both sides).
            for (int32_t p = 0; p < MAX_PLAYERS; ++p) {
                if (p != MOX::PLAYER_NUM && (c->members & chat::Bit(p)) != 0 && DIP_SCRN::Send_Meeting_Chat((int16_t)p, clean.c_str())) {
                    return true;
                }
            }
        }
        Keep(MOX::PLAYER_NUM, clean, conv); // conversation lines aren't echoed back: kept here
        Send(chat::Encode(conv, c->members, chat::k_line, clean));
        Post();
        return true;
    }

    uint32_t Start(uint8_t others) {
        if (!Network_Game()) {
            return 0;
        }
        const uint8_t members = (uint8_t)((others & Playing_Humans()) | chat::Bit(MOX::PLAYER_NUM));
        if (members == chat::Bit(MOX::PLAYER_NUM)) {
            return 0;
        }
        const uint32_t id = chat::New_Id(MOX::PLAYER_NUM, ++s_counter);
        s_store.Ensure(id, members);
        Send(chat::Encode(id, members, chat::k_members, ""));
        Post();
        return id;
    }

    bool Invite(uint32_t conv, int32_t player) {
        if (!Network_Game() || (Playing_Humans() & chat::Bit(player)) == 0 || !s_store.Invite(conv, player)) {
            return false;
        }
        Send(chat::Encode(conv, s_store.Find(conv)->members, chat::k_members, ""));
        Post();
        return true;
    }

    uint32_t Pair(int32_t other) {
        if (!Network_Game() || other == MOX::PLAYER_NUM || (Playing_Humans() & chat::Bit(other)) == 0) {
            return 0;
        }
        const uint32_t id = chat::Pair_Id(MOX::PLAYER_NUM, other);
        s_store.Ensure(id, (uint8_t)(chat::Bit(MOX::PLAYER_NUM) | chat::Bit(other)));
        Post();
        return id;
    }

    void Receive_Packet(int32_t from_player, const void* payload, uint32_t len) {
        chat::s_packet packet;
        if (!chat::Decode(payload, len, &packet)) {
            return;
        }
        const chat::e_received got = s_store.Receive(from_player, MOX::PLAYER_NUM, packet);
        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "net_chat: conversation %u packet (kind %d, members 0x%02x) from player %d: %s", (unsigned)packet.conv,
            (int)packet.kind, (unsigned)packet.members, (int)from_player, got == chat::k_rejected ? "rejected" : (got == chat::k_said ? "said" : "updated"));
        if (got == chat::k_rejected) {
            return;
        }
        if (got == chat::k_said) {
            const std::string clean = Clean(packet.text);
            Keep(from_player, clean, packet.conv);
            if (CHAT::chat_info != nullptr) {
                // The legacy next-turn wait shows one list: a conversation line marked private.
                std::string marked = "(private) " + clean;
                char line[chat::k_text_max + 1] = {};
                strlcpy(line, marked.c_str(), sizeof(line));
                CHAT::Receive_Chat_Msg((uint8_t)from_player, line);
            }
        }
        Post();
    }

    void Announce() {
        if (!Network_Game() || antares::Get_Env("DEV_NO_HELLO") != nullptr) { // tests: act as a Redone build

            return;
        }
        const uint8_t humans = Playing_Humans();
        for (int32_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
            if (p != MOX::PLAYER_NUM && (humans & chat::Bit(p)) != 0) {
                Send_Hello_To(p);
            }
        }
        RUSS::Mox_Update();
    }

    void Receive_Hello(int32_t from_player, const void* payload, uint32_t len) {
        const uint16_t caps = chat::Hello_Caps(payload, len);
        const uint8_t bit = chat::Bit(from_player);
        if (bit == 0 || from_player == MOX::PLAYER_NUM || (caps & chat::k_cap_conversations) == 0 || antares::Get_Env("DEV_NO_HELLO") != nullptr) {
            return;
        }
        const bool first = (s_reads_conversations & bit) == 0;
        s_reads_conversations |= bit;
        if (first && Network_Game()) {
            Send_Hello_To(from_player); // a late or reloaded peer learns ours at once
        }
    }

    bool Reads_Antares(int32_t player) {
        return (s_reads_conversations & chat::Bit(player)) != 0;
    }

    void Note_Meeting_Line(int32_t speaker, int32_t partner, const char* text) {
        const std::string clean = Clean(text);
        if (clean.empty() || !Network_Game() || chat::Bit(speaker) == 0 || chat::Bit(partner) == 0 || speaker == partner) {
            return;
        }
        const uint32_t id = chat::Pair_Id(speaker, partner);
        s_store.Ensure(id, (uint8_t)(chat::Bit(speaker) | chat::Bit(partner)));
        Keep(speaker, clean, id);
        Post();
    }
} // namespace antares::net_chat
