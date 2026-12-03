#include "pch.h"

#include "antares/chat_conversations.h"

#include <cstring>

namespace antares::chat {
    namespace {
        constexpr uint32_t k_pair_flag = 0x80000000u;
    } // namespace

    uint8_t Bit(int player) {
        return player >= 0 && player < 8 ? (uint8_t)(1u << player) : 0;
    }

    uint32_t Pair_Id(int a, int b) {
        return k_pair_flag | (uint32_t)(Bit(a) | Bit(b));
    }

    bool Is_Pair(uint32_t conv) {
        return (conv & k_pair_flag) != 0;
    }

    uint32_t New_Id(int creator, uint32_t counter) {
        // 1 + creator in bits 24-27 (never 0, so never the global channel), the counter below.
        return ((uint32_t)((creator & 0x7) + 1) << 24) | (counter & 0xFFFFFFu);
    }

    s_packet Encode(uint32_t conv, uint8_t members, e_kind kind, const std::string& text) {
        s_packet packet = {};
        packet.conv = conv;
        packet.members = members;
        packet.kind = (uint8_t)kind;
        const size_t n = text.size() < k_text_max ? text.size() : k_text_max;
        memcpy(packet.text, text.data(), n);
        packet.text[n] = '\0';
        return packet;
    }

    bool Decode(const void* payload, size_t len, s_packet* out) {
        if (payload == nullptr || len != sizeof(s_packet)) {
            return false;
        }
        memcpy(out, payload, sizeof(s_packet));
        out->text[sizeof(out->text) - 1] = '\0';
        if (out->conv == k_global || out->members == 0 || (out->kind != k_line && out->kind != k_members)) {
            return false;
        }
        return true;
    }

    uint8_t Recipients(uint8_t members, uint8_t playing_humans, int sender) {
        return (uint8_t)(members & playing_humans & ~Bit(sender));
    }

    s_hello Hello() {
        return {k_hello_magic, 1, k_cap_conversations};
    }

    uint16_t Hello_Caps(const void* payload, size_t len) {
        if (payload == nullptr || len != sizeof(s_hello)) {
            return 0;
        }
        s_hello hello;
        memcpy(&hello, payload, sizeof(hello));
        return hello.magic == k_hello_magic && hello.version >= 1 ? hello.caps : 0;
    }

    std::string Fallback_Text(const std::vector<std::string>& names, const std::string& text) {
        std::string head = "(private";
        for (size_t i = 0; i < names.size(); ++i) {
            head += (i == 0 ? ": " : ", ") + names[i];
        }
        head += ") ";
        std::string line = head + text;
        if (line.size() > k_text_max) {
            line.resize(k_text_max);
        }
        return line;
    }

    s_conversation* Store::Find_(uint32_t conv) {
        for (s_conversation& c : conversations_) {
            if (c.id == conv) {
                return &c;
            }
        }
        return nullptr;
    }

    const s_conversation* Store::Find(uint32_t conv) const {
        for (const s_conversation& c : conversations_) {
            if (c.id == conv) {
                return &c;
            }
        }
        return nullptr;
    }

    e_received Store::Receive(int from, int me, const s_packet& packet) {
        const uint8_t from_bit = Bit(from);
        const uint8_t me_bit = Bit(me);
        if (from_bit == 0 || me_bit == 0 || from == me) {
            return k_rejected;
        }
        if ((packet.members & from_bit) == 0 || (packet.members & me_bit) == 0) {
            return k_rejected;
        }
        if (Is_Pair(packet.conv) && packet.members != (uint8_t)(packet.conv & 0xFF)) {
            return k_rejected; // a pair is exactly its two leaders
        }
        if (s_conversation* known = Find_(packet.conv)) {
            if ((known->members & from_bit) == 0) {
                return k_rejected; // a line or a member list from someone not in it
            }
            const uint8_t grown = (uint8_t)(known->members | packet.members);
            const bool changed = grown != known->members;
            known->members = grown;
            if (packet.kind == k_members) {
                return changed ? k_updated : k_rejected;
            }
            return packet.text[0] != '\0' ? k_said : (changed ? k_updated : k_rejected);
        }
        conversations_.push_back({packet.conv, packet.members});
        return packet.kind == k_line && packet.text[0] != '\0' ? k_said : k_updated;
    }

    const s_conversation& Store::Ensure(uint32_t conv, uint8_t members) {
        if (s_conversation* known = Find_(conv)) {
            known->members |= members;
            return *known;
        }
        conversations_.push_back({conv, members});
        return conversations_.back();
    }

    bool Store::Invite(uint32_t conv, int player) {
        s_conversation* known = Find_(conv);
        if (known == nullptr || Is_Pair(conv) || Bit(player) == 0) {
            return false; // a meeting's conversation stays the two leaders'
        }
        known->members |= Bit(player);
        return true;
    }
} // namespace antares::chat
