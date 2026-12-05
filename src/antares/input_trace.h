#pragma once

#include <atomic>
#include <cstdint>

// Counts how often a screen with fields polls for input (fields::Get_Input). A screen that polls
// is ready for clicks, so test scripts wait on it (`wait_input`) instead of guessing a delay.
// Header-only so targets that link fields.cpp need no build changes.
namespace antares::input_trace {
    inline std::atomic<uint64_t> g_polls{0};
    // Bumped when the polling screen's field count changes (a dialog opens or closes).
    inline std::atomic<uint64_t> g_layout{0};
    inline int32_t g_last_field_count = -1; // game thread only

    // Every input poll, a one-field box too (fields::Get_Input skips Note_Poll below two fields):
    // play-test item 62, the "attacks you" box (one hidden field) left g_polls still, so the bare
    // wait's check below read true under it.
    inline std::atomic<uint64_t> g_all_polls{0};

    inline void Note_Any_Poll() {
        ++g_all_polls;
    }

    inline void Note_Poll(int32_t field_count) {
        if (field_count != g_last_field_count) {
            g_last_field_count = field_count;
            ++g_layout;
        }
        ++g_polls;
    }

    inline uint64_t Layout() {
        return g_layout.load();
    }

    inline uint64_t Polls() {
        return g_polls.load();
    }

    // The poll count right after the network next-turn wait's own poll (multplay.cpp,
    // Chat_Box_Input_Loop). Test tools tell the bare wait from a box drawn over it (a combat
    // question, "attacks you"), which polls from its own loop on the same screen (play-test
    // 2026-12-04: the turn player waited on such a box while the other player waited on it).
    inline std::atomic<uint64_t> g_net_wait_poll{0};

    inline void Note_Net_Wait_Poll() {
        g_net_wait_poll = g_all_polls.load();
    }

    // The last polls came from the wait's loop (one other poll in between allowed).
    inline bool In_Net_Wait_Loop() {
        const uint64_t at = g_net_wait_poll.load();
        return at != 0 && g_all_polls.load() - at <= 1;
    }
} // namespace antares::input_trace
