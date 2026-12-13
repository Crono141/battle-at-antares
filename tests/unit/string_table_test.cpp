#include "pch.h"

#include "doctest/doctest.h"
#include "antares/string_table.h"

#include <string>

using namespace antares::string_table;

DOCTEST_TEST_CASE("string table: holds its texts, whatever its size (#90)") {
    const std::string table("one\0two\0three\0", 14);
    DOCTEST_CHECK(Holds_Strings(table.data(), table.size(), 3));
    DOCTEST_CHECK(Holds_Strings(table.data(), table.size(), 2));
    DOCTEST_CHECK_FALSE(Holds_Strings(table.data(), table.size(), 4));
    // Padding after the texts, as the original files have, is fine.
    const std::string padded("one\0two\0\0\0\0", 11);
    DOCTEST_CHECK(Holds_Strings(padded.data(), padded.size(), 2));
    // The last text cut off before its terminator.
    const std::string cut("one\0tw", 6);
    DOCTEST_CHECK_FALSE(Holds_Strings(cut.data(), cut.size(), 2));
    DOCTEST_CHECK(Holds_Strings(cut.data(), cut.size(), 1));
    // Empty texts count, as the tables have some.
    const std::string empties("\0\0\0", 3);
    DOCTEST_CHECK(Holds_Strings(empties.data(), empties.size(), 3));
    DOCTEST_CHECK_FALSE(Holds_Strings(empties.data(), empties.size(), 4));
    DOCTEST_CHECK_FALSE(Holds_Strings(nullptr, 0, 1));
    DOCTEST_CHECK(Holds_Strings(nullptr, 0, 0));
}

DOCTEST_TEST_CASE("string table: each language's H strings size") {
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x34D1) == 0);
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x3D01) == 1);
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x408D) == 2);
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x3CE8) == 3);
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x36F0) == 4);
    DOCTEST_CHECK(Language_Of_H_Strings_Size(0x34D2) == -1);
    DOCTEST_CHECK(std::string(Language_Name(1)) == "German");
    DOCTEST_CHECK(std::string(Language_Name(-1)) == "unknown");
}
