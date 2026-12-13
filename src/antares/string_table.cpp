#include "pch.h"

#include "antares/string_table.h"

#include <cstring>

namespace antares::string_table {
    bool Holds_Strings(const char* data, size_t size, size_t count) {
        size_t pos = 0;
        for (size_t i = 0; i < count; ++i) {
            if (data == nullptr || pos >= size) {
                return false;
            }
            const void* end = memchr(data + pos, 0, size - pos);
            if (end == nullptr) {
                return false;
            }
            pos = size_t(static_cast<const char*>(end) - data) + 1;
        }
        return true;
    }

    int Language_Of_H_Strings_Size(uint32_t size) {
        // The sizes HAROLD::Load_H_Strings asks for, by language.
        static const uint32_t sizes[] = {0x34D1, 0x3D01, 0x408D, 0x3CE8, 0x36F0};
        for (int language = 0; language < 5; ++language) {
            if (sizes[language] == size) {
                return language;
            }
        }
        return -1;
    }

    const char* Language_Name(int language) {
        static const char* const names[] = {"English", "German", "French", "Spanish", "Italian"};
        return language >= 0 && language < 5 ? names[language] : "unknown";
    }
} // namespace antares::string_table
