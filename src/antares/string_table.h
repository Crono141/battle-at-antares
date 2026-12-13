#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

// Battle at Antares: the game's packed text tables (HESTRNGS and its translations), read
// whatever record size the file gives.
//
// The original loader insists on one record size per language (HESTRNGS 0x34D1 bytes, HGSTRNGS
// 0x3D01, HFSTRNGS 0x408D, HSSTRNGS 0x3CE8, HISTRNGS 0x36F0) and stops with "has an incorrect
// record size" for any other. The table is only ever read as a row of NUL-terminated texts, so a
// table of another size that holds them all is just as usable (issue #90: a player's game stopped
// at startup on its HESTRNGS.LBX).
namespace antares::string_table {
    // Whether `count` NUL-terminated texts fit in data[0, size).
    bool Holds_Strings(const char* data, size_t size, size_t count);

    // The language whose H strings file has this record size (0 English, 1 German, 2 French,
    // 3 Spanish, 4 Italian), or -1. Only for messages: a table isn't trusted by its size.
    int Language_Of_H_Strings_Size(uint32_t size);
    const char* Language_Name(int language);

    // Entry 0 of `filename`, record 0, at the file's own record size. A size other than
    // `expected_size` is logged, and accepted if the record holds `count` texts; otherwise the
    // game stops with a message giving the size, where the file came from and what to do.
    std::vector<char> Load_H_Strings(const char* filename, uint32_t expected_size, size_t count);
} // namespace antares::string_table
