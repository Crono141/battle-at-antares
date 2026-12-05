#include "pch.h"
#include "antares/net_status.h"
#include "antares/net_chat.h"
#include "antares/native.h"
#include "game/netcode.h"

#include <cstring>

namespace antares::net_status {
    namespace {
        e_label s_scope = e_label::none;      // the innermost Scope's label (game thread)
        e_label s_sent[MAX_PLAYERS] = {};     // the label each peer last got from us
        uint16_t s_sent_date[MAX_PLAYERS] = {};
        e_label s_heard[MAX_PLAYERS] = {};    // the label each peer last sent us
        uint16_t s_heard_date[MAX_PLAYERS] = {};

        bool Network_Game() {
            return NETMOX::net.is_network_active != 0 && MOX::player != nullptr;
        }

        bool Playing_Human(int32_t p) {
            return p >= 0 && p < MOX::NUM_PLAYERS && p < MAX_PLAYERS && MOX::player[p].objectives == PLAYER_OBJECTIVE_HUMAN &&
                MOX::player[p].eliminated == 0;
        }
    } // namespace

    // Scopes only record: sending can throw session_lost (a dropped router) and pump the network,
    // so it happens in Tick from the network update (NETMOX::Mox_Net_Update), never from a
    // destructor.
    Scope::Scope(e_label label) : m_previous(s_scope) {
        s_scope = label;
    }

    Scope::~Scope() {
        s_scope = m_previous;
    }

    e_label Local() {
        if (s_scope != e_label::none) {
            return s_scope;
        }
        return e_label::playing;
    }

    void Tick() {
        if (!Network_Game() || NETMOX::in_receive_message != 0) {
            return;
        }
        const e_label now = Local();
        const uint16_t date = (uint16_t)MOX::stardate;
        int16_t members[64];
        int32_t member_count = -1; // asked for only when something is to be sent
        for (int32_t p = 0; p < MOX::NUM_PLAYERS && p < MAX_PLAYERS; ++p) {
            if (p == MOX::PLAYER_NUM || !Playing_Human(p) || !net_chat::Reads_Antares(p)) {
                continue; // Redone builds (no hello) never get it
            }
            if (s_sent[p] == now && s_sent_date[p] == date) {
                continue;
            }
            s_sent[p] = now;
            s_sent_date[p] = date;
            // RC3 play-test (owner, 2026-12-05): after the host quit a game to the title, its label
            // changed and the send went to a player who had left: NETMOX::Mox_Send_Message ends the
            // game on a failed send ("net send error!"). A status is a courtesy: only to players
            // still in the session, and a failed send is dropped.
            if (member_count < 0) {
                member_count = SDL_min(netcode::Net_Get_Users(nullptr), (int32_t)SDL_arraysize(members));
                member_count = member_count > 0 ? netcode::Net_Get_Users(members) : 0;
                member_count = SDL_min(member_count, (int32_t)SDL_arraysize(members));
            }
            const int16_t net_id = MOX::player[p].network_player_id;
            bool member = false;
            for (int32_t m = 0; m < member_count && !member; ++m) {
                member = members[m] == net_id;
            }
            if (!member || net_id == -1) {
                continue;
            }
            s_status status{k_status_magic, date, (uint8_t)now, 0};
            try {
                (void)netcode::Net_Send_Message(net_id, (int16_t)k_status_packet, &status, sizeof(status));
            } catch (const netcode::session_lost&) {
                // the network update that follows sees the lost session and handles it
            }
        }
    }

    e_label Parse(const void* payload, uint32_t len, uint16_t stardate) {
        if (payload == nullptr || len != sizeof(s_status)) {
            return e_label::none;
        }
        s_status status;
        memcpy(&status, payload, sizeof(status));
        if (status.magic != k_status_magic || status.stardate != stardate || status.label == 0 ||
            status.label > (uint8_t)e_label::processing) {
            return e_label::none;
        }
        return (e_label)status.label;
    }

    void Receive(int32_t from_player, const void* payload, uint32_t len) {
        if (from_player < 0 || from_player >= MAX_PLAYERS || MOX::player == nullptr) {
            return;
        }
        // A label sent at the end of a turn can arrive after this machine has the next one: the
        // sender's stardate must be ours (or the one just before, while our turn hasn't come yet).
        const uint16_t date = (uint16_t)MOX::stardate;
        e_label label = Parse(payload, len, date);
        uint16_t at = date;
        if (label == e_label::none) {
            label = Parse(payload, len, (uint16_t)(date + 1));
            at = (uint16_t)(date + 1);
        }
        if (label == e_label::none) {
            return;
        }
        const bool changed = s_heard[from_player] != label || s_heard_date[from_player] != at;
        s_heard[from_player] = label;
        s_heard_date[from_player] = at;
        if (changed) {
            native::Net_Wait_Refresh(); // the waiting room shows it even when this machine isn't in its loop
        }
    }

    void Clear() {
        s_scope = e_label::none;
        for (int32_t p = 0; p < MAX_PLAYERS; ++p) {
            s_sent[p] = s_heard[p] = e_label::none;
            s_sent_date[p] = s_heard_date[p] = 0;
        }
    }

    e_label For_Player(int32_t player, bool done) {
        if (player == MOX::PLAYER_NUM) {
            return Local();
        }
        if (player >= 0 && player < MAX_PLAYERS && s_heard[player] != e_label::none &&
            (s_heard_date[player] == (uint16_t)MOX::stardate || s_heard_date[player] == (uint16_t)(MOX::stardate + 1))) {
            return s_heard[player];
        }
        return done ? e_label::turn_ended : e_label::playing;
    }

    const char* Key(e_label label) {
        switch (label) {
            case e_label::turn_ended: return "turn_ended";
            case e_label::awaiting_combat: return "awaiting_combat";
            case e_label::in_combat: return "in_combat";
            case e_label::post_combat: return "post_combat";
            case e_label::diplomacy: return "diplomacy";
            case e_label::processing: return "processing";
            default: return "playing";
        }
    }
} // namespace antares::net_status
