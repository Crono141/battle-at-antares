#include "pch.h"

#include <map>
#include <string>

// Stand-ins for what src/antares/save_queries.cpp calls (the native Load and Save), for
// tests/unit/save_queries_test.cpp: the slots are an in-memory table, not SAVE*.GAM files.

namespace TEST_SAVE {
    struct s_fake_slot {
        int32_t type;
        std::string description;
        int32_t stardate;
    };
    std::map<int, s_fake_slot> slots; // by slot number (SAVE<n+1>.GAM)
    int saves = 0;
    int loads = 0;
    int16_t last_slot = -1;
    bool load_ok = true;

    void Reset() {
        slots.clear();
        saves = loads = 0;
        last_slot = -1;
        load_ok = true;
    }

    void Put(int16_t slot, int32_t type, const char* description, int32_t stardate) {
        slots[slot] = {type, description, stardate};
    }

    int Slot_Of(const char* path) {
        int n = 0;
        return sscanf(path, "SAVE%d.GAM", &n) == 1 ? n - 1 : -1;
    }
} // namespace TEST_SAVE

namespace MOX {
    s_save_game_description save_game_description[10];
} // namespace MOX

bool File_Exists(const char* path) {
    return TEST_SAVE::slots.count(TEST_SAVE::Slot_Of(path)) != 0;
}

// The header as a save starts: type, description, stardate.
// user_paths.cpp's case lookup (native.cpp's theme pack cache reaches user_paths): the path as is.
bool Resolve_File_Path_Case(const char* path, char* resolved_path, size_t resolved_path_size) {
    if (path == nullptr || resolved_path == nullptr || resolved_path_size == 0) return false;
    SDL_strlcpy(resolved_path, path, resolved_path_size);
    return true;
}

FILE* fopen_case(const char* path, const char* mode) {
    const auto it = TEST_SAVE::slots.find(TEST_SAVE::Slot_Of(path));
    if (it == TEST_SAVE::slots.end() || mode[0] != 'r') {
        return nullptr;
    }
    // As a save starts (play-test 2026-11-29: the first field is the save format, 0xE1; the game
    // type is the byte at 0x2D, FILEDEF::Get_Game_Type_From_Saved_Game).
    FILE* file = tmpfile();
    char description[sizeof(MOX::save_game_description[0].description)] = {};
    strlcpy(description, it->second.description.c_str(), sizeof(description));
    const uint32_t format = 0xE1;
    fwrite(&format, sizeof(format), 1, file);
    fwrite(description, sizeof(description), 1, file);
    fwrite(&it->second.stardate, sizeof(int32_t), 1, file);
    while (ftell(file) < 0x2D) {
        fputc(0, file);
    }
    const int8_t game_type = (int8_t)it->second.type;
    fseek(file, 0x2D, SEEK_SET);
    fwrite(&game_type, 1, 1, file);
    rewind(file);
    return file;
}

namespace LOADSAVE {
    uint8_t loaded_new_game = 0;
    bool __cdecl Is_Valid_Game_Type(uint32_t type) {
        return type == 0xE0 || type == 0xE1; // as the game's (loadsave.cpp)
    }
    void __cdecl Save_Session_Related_Settings() {}
} // namespace LOADSAVE

namespace FILEDEF {
    // As the game's (filedef.cpp): the byte at 0x2D of SAVE<n+1>.GAM.
    int8_t __cdecl Get_Game_Type_From_Saved_Game(int16_t save_slot) {
        int8_t game_type = -1;
        char name[16];
        snprintf(name, sizeof(name), "SAVE%d.GAM", save_slot + 1);
        FILE* file = fopen_case(name, "rb");
        if (file != nullptr) {
            if (fseek(file, 0x2D, SEEK_SET) != 0 || fread(&game_type, 1, 1, file) != 1) {
                game_type = -1;
            }
            fclose(file);
        }
        return game_type;
    }

    bool __cdecl Save_Game(int16_t slot) { // bool since Redone 450575dd
        ++TEST_SAVE::saves;
        TEST_SAVE::last_slot = slot;
        return true;
    }
    uint32_t __cdecl Load_Game(int16_t slot, std::string*) { // the warning since Redone (2026-12)
        ++TEST_SAVE::loads;
        TEST_SAVE::last_slot = slot;
        return TEST_SAVE::load_ok ? 1 : 0;
    }
} // namespace FILEDEF

namespace COLXPORT {
    int16_t __cdecl N_Colonies(int16_t) {
        return 3;
    }
} // namespace COLXPORT

namespace MISC {
    void __cdecl Get_Time_Stamp(const char*, int16_t* month, int16_t* day, int16_t* year, int16_t* hour, int16_t* minute, int16_t* second) {
        *month = 10;
        *day = 13;
        *year = 2026;
        *hour = 14;
        *minute = 5;
        *second = 0;
    }
} // namespace MISC
