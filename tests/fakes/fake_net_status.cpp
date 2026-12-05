#include "pch.h"
#include "antares/net_status.h"

// Play-test item 64: the waiting room's status (net_status.cpp); nothing is sent in these tests.
namespace antares::net_status {
    Scope::Scope(e_label) : m_previous(e_label::none) {}
    Scope::~Scope() = default;
    e_label Local() {
        return e_label::playing;
    }
    void Tick() {}
    void Receive(int32_t, const void*, uint32_t) {}
    void Clear() {}
    e_label For_Player(int32_t, bool done) {
        return done ? e_label::turn_ended : e_label::playing;
    }
    const char* Key(e_label label) {
        return label == e_label::turn_ended ? "turn_ended" : "playing";
    }
    e_label Parse(const void*, uint32_t, uint16_t) {
        return e_label::none;
    }
} // namespace antares::net_status
