#pragma once

// WP3.4d: the start-of-turn to-do list (owner, 2026-11-13). When a frontend claims "todo"
// requests, the reports chain (REPORT::Display_Report_Aux) no longer walks the player through
// every item one by one: the rules part of each item still runs where it always ran, and what
// it would have shown or asked is parked here for the frontend's TO DO flyout.
//  - to do: colonies with an empty build queue (computed live), colony and outpost ships that
//    arrived at a system (REPORT::Colonization without a colony base), the leader for hire;
//  - news, read once (it must be read before the turn ends): systems explored (with the special found and a marooned leader joining or
//    not), leaders gaining a level, the turn summary.
// Spy reports that only inform go to the SUMMARY panel (Note_Report).
// The rest of the chain (research pick, diplomacy, events, stolen tech, the Antarans, a colony
// base's planet, occupation policy) still asks at once.

#include <cstddef>
#include <cstdint>

struct s_MSG;

namespace antares::todo {

    // A frontend answers "todo": the reports chain parks its items here.
    bool Active();

    // From the reports chain (report.cpp, officer.cpp).
    void Note_New_System(int16_t star, int16_t special, int16_t marooned_leader, bool joined);
    void Note_Leader_Level(int16_t leader, int16_t star);
    void Note_Summary();
    void Note_Colonize(int16_t star);
    void Note_Hire(int16_t leader);
    // A report that only informs (REPORT::Has_Report: a spy's sabotage, an enemy's; owner,
    // 2026-11-14: it blanked the UI as a message box): it goes to the SUMMARY panel with this
    // turn's summary, shown even with the summary option off. `serious`: bad news.
    void Note_Report(const char* text, bool serious);

    // A turn summary message as the interface lists it (the to-do list, the Info panel's Turn
    // Summary, the native summary popup): the game's text, except that in English a lost spy reads
    // as yours, and by whom (owner 2026-12-04: "A defending spy was killed" read as a catch).
    void Message_Text(char* out, size_t size, s_MSG* msg);

    // Items still open: colonies with nothing to build, news not read, ships and offers not
    // answered. The turn may not end while any is open (owner, 2026-11-13: nothing is ignored;
    // cancelling a colony ship's prompt is an answer). 0 when the list is off.
    int32_t Open_Count();

    // MAINSCR::Do_Next_Turn: what the turn's end settles. With the list kept, nothing should be
    // left; an offer still waiting (a turn ended some other way) is declined, as the window's REJECT.
    void Before_Next_Turn();

} // namespace antares::todo
