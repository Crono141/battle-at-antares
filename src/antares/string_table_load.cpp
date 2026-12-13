#include "pch.h"

#include "antares/string_table.h"

#include <climits>
#include <string>

#include "game/exitm.h"
#include "game/farload.h"
#include "game/vfs.h"

// The loading half of string_table.h, apart from the pure checks so their unit test needs no VFS.
namespace antares::string_table {
    namespace {
        // Where the entry was read from, for the player: the game's files, a package or overrides.
        std::string Source_Of(const char* filename) {
            const int32_t position = vfs::Lbx_Entry_Load_Position(filename, 0);
            if (position == 0) {
                return "the game's files";
            }
            if (position == INT32_MAX) {
                return "data/overrides";
            }
            for (const vfs::s_package_source& package : vfs::Package_Sources()) {
                if (vfs::Package_Load_Position(package.package_id) == position) {
                    return "the package " + package.package_id + " (" + package.source_path + ")";
                }
            }
            return "an unknown place";
        }
    } // namespace

    std::vector<char> Load_H_Strings(const char* filename, uint32_t expected_size, size_t count) {
        s_vfs_file* file = vfs::fopen_lbx(filename, 0);
        if (file == nullptr) {
            farload::Error_Handler(filename, 1, 0); // exits
            return {};
        }
        uint16_t record_count = 0;
        uint16_t record_size = 0;
        if (vfs::fread(&record_count, sizeof(record_count), 1, file) != 1 ||
            vfs::fread(&record_size, sizeof(record_size), 1, file) != 1 || record_count == 0 || record_size == 0) {
            vfs::fclose(file);
            farload::Error_Handler(filename, 7, 0); // exits
            return {};
        }
        std::vector<char> data(record_size);
        if (vfs::fread(data.data(), record_size, 1, file) != 1) {
            vfs::fclose(file);
            farload::Error_Handler(filename, 7, 0); // exits
            return {};
        }
        vfs::fclose(file);
        if (record_size == expected_size) {
            return data;
        }

        const int language = Language_Of_H_Strings_Size(record_size);
        const std::string source = Source_Of(filename);
        if (Holds_Strings(data.data(), data.size(), count)) {
            SDL_LogWarn(SDL_LOG_CATEGORY_APPLICATION,
                "string_table: %s [entry 0] from %s is %u bytes, not %u (%s size); it holds the %zu texts, so it is used",
                filename,
                source.c_str(),
                (unsigned)record_size,
                (unsigned)expected_size,
                language >= 0 ? Language_Name(language) : "no known language's",
                count);
            return data;
        }
        char message[512];
        snprintf(message, sizeof(message), "%s [entry 0] has an incorrect record size: %u bytes, where the game expects %u, and it doesn't hold "
                                           "the game's %zu texts. It was read from %s. The file may be damaged or from another version of "
                                           "Master of Orion II: copy it again from your game (version 1.31).",
            filename,
            (unsigned)record_size,
            (unsigned)expected_size,
            count,
            source.c_str());
        SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "string_table: %s", message);
        exitm::Exit_With_Message(message);
    }
} // namespace antares::string_table
