#include "pch.h"

#include "doctest/doctest.h"
#include "antares/user_folder.h"
#include "game/user_paths.h"
#include "startup_directory.h"

#include <chrono>
#include <filesystem>
#include <fstream>

#if !defined(_WIN32)
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace {
    namespace fs = std::filesystem;
    const char* const managed_variables[] = {
        "HOME",
        "XDG_CONFIG_HOME",
        "XDG_DATA_HOME",
        "XDG_STATE_HOME",
        "XDG_CACHE_HOME",
        "XDG_DATA_DIRS",
        "ORION2RE_XDG",
        "ANTARES_XDG",
        "ANTARES_USER_FOLDER",
        "APPDATA",
    };

    void Set_Variable_(const char* name, const std::string& value) {
        DOCTEST_REQUIRE(SDL_SetEnvironmentVariable(SDL_GetEnvironment(), name, value.c_str(), true));
    }

    void Unset_Variable_(const char* name) {
        SDL_UnsetEnvironmentVariable(SDL_GetEnvironment(), name);
    }

    struct s_user_environment {
        struct s_saved_variable {
            const char* name;
            bool present;
            std::string value;
        };
        fs::path root;
        std::vector<s_saved_variable> saved;

        s_user_environment() {
            root = fs::temp_directory_path() / ("orion2re-user-paths-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
            fs::create_directories(root / "home");
            fs::create_directories(root / "install");
            for (const char* name : managed_variables) {
                const char* value = SDL_getenv(name);
                saved.push_back({name, value != nullptr, value != nullptr ? value : ""});
                Unset_Variable_(name);
            }
            Set_Variable_("HOME", Path("home"));
            Set_Variable_("XDG_DATA_DIRS", Path("system"));
            Set_Variable_("ORION2RE_XDG", "1");
        }

        ~s_user_environment() {
            user_paths::Shutdown();
            for (const s_saved_variable& variable : saved) {
                if (variable.present) {
                    SDL_SetEnvironmentVariable(SDL_GetEnvironment(), variable.name, variable.value.c_str(), true);
                } else {
                    Unset_Variable_(variable.name);
                }
            }
            std::error_code error;
            fs::permissions(root / "install", fs::perms::owner_all, fs::perm_options::add, error);
            fs::remove_all(root, error);
        }

        std::string Path(const char* relative) const {
            return (root / relative).string();
        }

        void Write_File(const char* relative, const char* contents) const {
            const fs::path full_path = root / relative;
            fs::create_directories(full_path.parent_path());
            std::ofstream output(full_path, std::ios::binary);
            DOCTEST_REQUIRE(output.good());
            output << contents;
            DOCTEST_REQUIRE(output.good());
        }

        bool Init() const {
            return user_paths::Init((Path("install") + "/").c_str(), true);
        }
    };

    std::string Redirect_(const char* path, bool writing = false) {
        char output[1024] = {};
        return user_paths::Redirect_Legacy_Path(path, writing, output, sizeof(output)) ? output : "";
    }
} // namespace

DOCTEST_TEST_SUITE("user paths") {
    DOCTEST_TEST_CASE("session directory isolates user files with or without XDG initialization") {
        s_user_environment environment;
        environment.Write_File("install/ORIONCD.INI", ".");
        for (bool xdg : {false, true}) {
            const bool enabled = user_paths::Init((environment.Path("install") + "/").c_str(), xdg);
#if defined(_WIN32)
            // The fixture's native Windows HOME is not a POSIX absolute path.
            DOCTEST_REQUIRE_FALSE(enabled);
#else
            DOCTEST_REQUIRE(enabled == xdg);
#endif
            DOCTEST_CHECK(user_paths::Is_Enabled() == enabled);
            const auto asset_paths = user_paths::Get_Game_Asset_Directories();
            const std::string directory = environment.Path("session");
            user_paths::Set_Session_Directory(directory);
            DOCTEST_CHECK(user_paths::Save_Backup_Directory() == directory + "/saves/");
            for (const char* name : {"SAVE10.GAM", GAME_SETTINGS_FILENAME, "HOF.M2", "LANGUAGE.INI", "TEMP.TMP"}) {
                DOCTEST_CHECK(Redirect_(name, true) == directory + "/" + name);
                DOCTEST_CHECK(Redirect_(name, false) == directory + "/" + name);
            }
            DOCTEST_CHECK(user_paths::Is_Enabled() == enabled);
            DOCTEST_CHECK(Redirect_("ORIONCD.INI") == (enabled ? environment.Path("install/ORIONCD.INI") : ""));
            DOCTEST_CHECK(Redirect_("ORIONCD.INI", true).empty());
            DOCTEST_CHECK(Redirect_("explicit/SAVE1.GAM", true).empty());
            DOCTEST_CHECK(user_paths::Get_Game_Asset_Directories() == asset_paths);
            user_paths::Set_Session_Directory("");
            DOCTEST_CHECK(Redirect_("SAVE10.GAM", true) != directory + "/SAVE10.GAM");
            user_paths::Shutdown();
            DOCTEST_CHECK(Redirect_("SAVE10.GAM", true).empty());
        }
    }

    DOCTEST_TEST_CASE("non-XDG platforms and writable portable installations stay isolated") {
        s_user_environment environment;
        DOCTEST_CHECK_FALSE(user_paths::Init((environment.Path("install") + "/").c_str(), false));
        DOCTEST_CHECK_FALSE(user_paths::Is_Enabled());
        DOCTEST_CHECK(user_paths::Save_Backup_Directory() == "data/saves/");
        DOCTEST_CHECK(Redirect_("SAVE1.GAM", true).empty());

        Unset_Variable_("ORION2RE_XDG");
        DOCTEST_CHECK_FALSE(environment.Init());
        DOCTEST_CHECK_FALSE(fs::exists(environment.Path("home/.local/share/orion2re")));
        DOCTEST_CHECK(user_paths::Get_Game_Asset_Directories().empty());
    }

    // Antares: the setup wizard copies a translated copy's LANGUAGE.INI into game/.
    DOCTEST_TEST_CASE("portable: LANGUAGE.INI is read from game/ when the game's folder has none") {
        s_user_environment environment;
        DOCTEST_REQUIRE_FALSE(user_paths::Init((environment.Path("install") + "/").c_str(), false));
        struct s_working_folder {
            fs::path previous = fs::current_path();
            ~s_working_folder() {
                std::error_code error;
                fs::current_path(previous, error);
            }
        } working_folder;
        fs::current_path(environment.root / "install");
        DOCTEST_CHECK(Redirect_("language.ini").empty());
        environment.Write_File("install/game/LANGUAGE.INI", "2");
        Clear_Directory_Indexes();
        DOCTEST_CHECK(strcasecmp(Redirect_("language.ini").c_str(), "game/LANGUAGE.INI") == 0);
        DOCTEST_CHECK(Redirect_("language.ini", true).empty()); // the game's options write beside the game
        DOCTEST_CHECK(Redirect_("HOF.M2").empty());
        environment.Write_File("install/language.ini", "1");
        Clear_Directory_Indexes();
        DOCTEST_CHECK(Redirect_("language.ini").empty());
    }

#if !defined(_WIN32)
    DOCTEST_TEST_CASE("XDG mode uses home defaults and private directories") {
        s_user_environment environment;
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(user_paths::Save_Backup_Directory() == environment.Path("home/.local/share/antares/saves/"));
        const char* defaults[] = {"home/.config/antares/", "home/.local/share/antares/", "home/.local/state/antares/", "home/.cache/antares/"};
        for (int index = 0; index < user_paths::USER_DIRECTORY_COUNT; ++index) {
            const char* path = user_paths::Get_Directory(static_cast<user_paths::e_user_directory>(index));
            DOCTEST_CHECK(std::string(path) == environment.Path(defaults[index]));
            DOCTEST_CHECK(fs::is_directory(path));
#if !defined(_WIN32)
            struct stat info;
            DOCTEST_REQUIRE(stat(path, &info) == 0);
            DOCTEST_CHECK((info.st_mode & 0777) == 0700);
#endif
        }
    }

    DOCTEST_TEST_CASE("XDG paths accept absolute overrides and reject relative or empty values") {
        s_user_environment environment;
        Set_Variable_("XDG_CONFIG_HOME", environment.Path("config"));
        Set_Variable_("XDG_DATA_HOME", environment.Path("data") + "/");
        Set_Variable_("XDG_STATE_HOME", "relative/state");
        Set_Variable_("XDG_CACHE_HOME", "");
        Set_Variable_("XDG_DATA_DIRS", environment.Path("first") + ":relative::" + environment.Path("second") + "/");
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_CONFIG)) == environment.Path("config/antares/"));
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_DATA)) == environment.Path("data/antares/"));
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_STATE)) == environment.Path("home/.local/state/antares/"));
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_CACHE)) == environment.Path("home/.cache/antares/"));
        const auto& paths = user_paths::Get_Game_Asset_Directories();
        DOCTEST_REQUIRE(paths.size() == 4);
        DOCTEST_CHECK(paths[0] == environment.Path("data/antares/game/"));
        DOCTEST_CHECK(paths[1] == environment.Path("data/antares/"));
        DOCTEST_CHECK(paths[2] == environment.Path("first/antares/game/"));
        DOCTEST_CHECK(paths[3] == environment.Path("second/antares/game/"));
    }

    DOCTEST_TEST_CASE("environment override takes precedence over marker and clears all XDG state") {
        s_user_environment environment;
        DOCTEST_REQUIRE(environment.Init());
        Set_Variable_("ORION2RE_XDG", "");
        DOCTEST_CHECK_FALSE(environment.Init());
        environment.Write_File("install/xdg", "");
        DOCTEST_CHECK(environment.Init());
        Set_Variable_("ORION2RE_XDG", "0");
        DOCTEST_CHECK_FALSE(environment.Init());
        DOCTEST_CHECK_FALSE(user_paths::Is_Enabled());
        DOCTEST_CHECK(user_paths::Get_Game_Asset_Directories().empty());
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_DATA)).empty());
        DOCTEST_CHECK(Redirect_("SAVE1.GAM", true).empty());
        DOCTEST_CHECK(Redirect_("ORIONCD.INI").empty());
    }

#if !defined(_WIN32)
    DOCTEST_TEST_CASE("read-only executable directory selects XDG unless portable mode is forced") {
        s_user_environment environment;
        Unset_Variable_("ORION2RE_XDG");
        fs::permissions(environment.root / "install", fs::perms::owner_read | fs::perms::owner_exec);
        if (access(environment.Path("install").c_str(), W_OK) == 0) return;
        DOCTEST_CHECK(environment.Init());
        Set_Variable_("ORION2RE_XDG", "0");
        DOCTEST_CHECK_FALSE(environment.Init());
    }
#endif

    DOCTEST_TEST_CASE("legacy names map to the right directories and explicit paths are untouched") {
        s_user_environment environment;
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(Redirect_("SAVE10.GAM", true) == environment.Path("home/.local/share/antares/SAVE10.GAM"));
        DOCTEST_CHECK(Redirect_("save?.gam") == environment.Path("home/.local/share/antares/save?.gam"));
        DOCTEST_CHECK(Redirect_("HOF.M2") == environment.Path("home/.local/share/antares/HOF.M2"));
        DOCTEST_CHECK(Redirect_("ORION2RE.RAC", true) == environment.Path("home/.local/share/antares/ORION2RE.RAC"));
        DOCTEST_CHECK(Redirect_("ORION2RE.SET", true) == environment.Path("home/.config/antares/ORION2RE.SET"));
        DOCTEST_CHECK(Redirect_("TEMP.TMP", true) == environment.Path("home/.cache/antares/TEMP.TMP"));
        DOCTEST_CHECK(Redirect_("ORION2.LBX").empty());
        DOCTEST_CHECK(Redirect_("saves/SAVE1.GAM", true).empty());
        DOCTEST_CHECK(Redirect_("C:SAVE1.GAM", true).empty());
        DOCTEST_CHECK(Redirect_("./language.ini", true).empty());

        char small[4] = {};
        DOCTEST_CHECK(user_paths::Redirect_Legacy_Path("SAVE1.GAM", true, small, sizeof(small)));
        DOCTEST_CHECK(small[0] == '\0');
        DOCTEST_CHECK(errno == ENAMETOOLONG);
    }

    DOCTEST_TEST_CASE("installation INI files use executable installed and XDG fallback directories") {
        s_user_environment environment;
        environment.Write_File("home/.local/share/antares/game/ORIONCD.INI", "game");
        environment.Write_File("home/.local/share/antares/ORIONCD.INI", "root");
        environment.Write_File("system/antares/game/LANGUAGE.INI", "1");
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(strcasecmp(Redirect_("orioncd.ini").c_str(), environment.Path("home/.local/share/antares/game/ORIONCD.INI").c_str()) == 0);
        DOCTEST_CHECK(strcasecmp(Redirect_("language.ini").c_str(), environment.Path("system/antares/game/LANGUAGE.INI").c_str()) == 0);
        DOCTEST_CHECK(Redirect_("language.ini", true) == environment.Path("home/.config/antares/language.ini"));
        environment.Write_File("home/.config/antares/language.ini", "2");
        DOCTEST_CHECK(Redirect_("language.ini") == environment.Path("home/.config/antares/language.ini"));

        environment.Write_File("installed/ORIONCD.INI", "installed");
        DOCTEST_REQUIRE(user_paths::Init((environment.Path("install") + "/").c_str(), true, environment.Path("installed").c_str()));
        DOCTEST_CHECK(strcasecmp(Redirect_("orioncd.ini").c_str(), environment.Path("installed/ORIONCD.INI").c_str()) == 0);
        environment.Write_File("install/orioncd.ini", "executable");
        DOCTEST_CHECK(strcasecmp(Redirect_("ORIONCD.INI").c_str(), environment.Path("install/orioncd.ini").c_str()) == 0);
        DOCTEST_CHECK(Redirect_("ORIONCD.INI", true).empty());
    }

    DOCTEST_TEST_CASE("legacy helpers write list reopen timestamp and delete XDG saves") {
        s_user_environment environment;
        DOCTEST_REQUIRE(environment.Init());
        FILE* file = fopen_case("SAVE3.GAM", "wb");
        DOCTEST_REQUIRE(file != nullptr);
        fputs("save", file);
        fclose(file);
        DOCTEST_CHECK(File_Exists("save3.gam"));
        DOCTEST_CHECK(fs::is_regular_file(environment.Path("home/.local/share/antares/SAVE3.GAM")));
        file = fopen_case("save3.gam", "rb");
        DOCTEST_REQUIRE(file != nullptr);
        char contents[5] = {};
        DOCTEST_CHECK(fread(contents, 1, 4, file) == 4);
        DOCTEST_CHECK(std::string(contents) == "save");
        fclose(file);
        char found[64] = {};
        DOCTEST_REQUIRE(dos::DIR("save?.gam", found, sizeof(found)));
        DOCTEST_CHECK(std::string(found) == "SAVE3.GAM");
        DOCTEST_CHECK(dos::Time_Stamp(found) != nullptr);
        dos::Delete_File(found);
        DOCTEST_CHECK_FALSE(File_Exists("SAVE3.GAM"));
        DOCTEST_CHECK_FALSE(dos::DIR("save?.gam", found, sizeof(found)));
    }

    DOCTEST_TEST_CASE("runtime data never selects an XDG runtime tree regardless of mode") {
        s_user_environment environment;
        environment.Write_File("home/.local/share/antares/data/base.zip", "user runtime marker");
        environment.Write_File("installed/data/base.zip", "installed runtime marker");
        const std::string installed = environment.Path("installed");
        for (const char* mode : {"0", "1"}) {
            Set_Variable_("ORION2RE_XDG", mode);
            environment.Init();
            std::string directory;
            DOCTEST_REQUIRE(startup::Resolve_Data_Directory(environment.Path("install"), installed.c_str(), &directory));
            DOCTEST_CHECK(directory == installed);
            DOCTEST_REQUIRE(startup::Resolve_Data_Directory(environment.Path("install"), nullptr, &directory));
            DOCTEST_CHECK(directory == environment.Path("install"));
        }
    }

    DOCTEST_TEST_CASE("case-insensitive lookups follow changes to an indexed directory") {
        s_user_environment environment;
        environment.Write_File("assets/FIRST.LBX", "first");
        // Old enough for the listing to be kept between lookups. A
        // case-insensitive filesystem resolves the names without the index,
        // so the results are compared by file, not by spelling.
        fs::last_write_time(environment.root / "assets", fs::file_time_type::clock::now() - std::chrono::hours(1));
        char resolved[1024] = {};
        DOCTEST_REQUIRE(Resolve_File_Path_Case(environment.Path("assets/first.lbx").c_str(), resolved, sizeof(resolved)));
        DOCTEST_CHECK(fs::equivalent(resolved, environment.Path("assets/FIRST.LBX")));
        DOCTEST_CHECK_FALSE(Resolve_File_Path_Case(environment.Path("assets/second.lbx").c_str(), resolved, sizeof(resolved)));
        environment.Write_File("assets/SECOND.LBX", "second");
        DOCTEST_REQUIRE(Resolve_File_Path_Case(environment.Path("assets/second.lbx").c_str(), resolved, sizeof(resolved)));
        DOCTEST_CHECK(fs::equivalent(resolved, environment.Path("assets/SECOND.LBX")));
        fs::remove(environment.root / "assets" / "FIRST.LBX");
        DOCTEST_CHECK_FALSE(Resolve_File_Path_Case(environment.Path("assets/first.lbx").c_str(), resolved, sizeof(resolved)));
    }

    DOCTEST_TEST_CASE("clearing the directory indexes finds a file added with the directory time preserved") {
        s_user_environment environment;
        environment.Write_File("assets/FIRST.LBX", "first");
        const fs::path assets = environment.root / "assets";
        fs::last_write_time(assets, fs::file_time_type::clock::now() - std::chrono::hours(1));
        const fs::file_time_type indexed_time = fs::last_write_time(assets);
        // Only a case-sensitive filesystem reaches the index for a file that exists.
        const bool case_sensitive = !fs::exists(assets / "first.lbx");
        char resolved[1024] = {};
        DOCTEST_CHECK_FALSE(Resolve_File_Path_Case(environment.Path("assets/second.lbx").c_str(), resolved, sizeof(resolved)));
        environment.Write_File("assets/SECOND.LBX", "second");
        fs::last_write_time(assets, indexed_time);
        if (case_sensitive) {
            // The kept listing answers, which is what makes repeat lookups cheap.
            DOCTEST_CHECK_FALSE(Resolve_File_Path_Case(environment.Path("assets/second.lbx").c_str(), resolved, sizeof(resolved)));
        }
        Clear_Directory_Indexes();
        DOCTEST_REQUIRE(Resolve_File_Path_Case(environment.Path("assets/second.lbx").c_str(), resolved, sizeof(resolved)));
        DOCTEST_CHECK(fs::equivalent(resolved, environment.Path("assets/SECOND.LBX")));
    }
#endif
}

DOCTEST_TEST_SUITE("user folder (WP5.9)") {
    namespace uf = antares::user_folder;

    DOCTEST_TEST_CASE("Windows keeps everything in APPDATA\\Battle at Antares") {
        s_user_environment environment;
        Set_Variable_("APPDATA", environment.Path("roaming"));
        uf::s_layout layout;
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        const std::string root = environment.Path("roaming") + "/Battle at Antares/";
        DOCTEST_CHECK(layout.config == root);
        DOCTEST_CHECK(layout.data == root);
        DOCTEST_CHECK(layout.state == root);
        DOCTEST_CHECK(layout.cache == root + "cache/");
        DOCTEST_REQUIRE(layout.game_asset_directories.size() == 2);
        DOCTEST_CHECK(layout.game_asset_directories[0] == root + "game/");

        Set_Variable_("APPDATA", "C:\\Users\\x\\AppData\\Roaming");
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        DOCTEST_CHECK(layout.data == "C:\\Users\\x\\AppData\\Roaming/Battle at Antares/");
        Set_Variable_("APPDATA", "relative");
        DOCTEST_CHECK_FALSE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
    }

    DOCTEST_TEST_CASE("a chosen folder (location.txt) holds everything on Windows; missing, it is reported") {
        s_user_environment environment;
        Set_Variable_("APPDATA", environment.Path("roaming"));
        const std::string root = environment.Path("roaming") + "/Battle at Antares/";
        const std::string chosen = environment.Path("games") + "/Antares/";
        uf::s_layout layout;
        std::string error;
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, environment.Path("games") + "/Antares", &error));
        DOCTEST_REQUIRE(fs::exists(fs::path(root) / uf::LOCATION_FILE));
        // Not there yet (a drive not connected): the layout points there and says so.
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        DOCTEST_CHECK(layout.chosen == chosen);
        DOCTEST_CHECK(layout.unreachable);
        DOCTEST_CHECK(layout.data == chosen);
        DOCTEST_CHECK(layout.default_data == root);
        DOCTEST_CHECK(layout.location_directory == root);
        fs::create_directories(environment.Path("games") + "/Antares");
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        DOCTEST_CHECK_FALSE(layout.unreachable);
        DOCTEST_CHECK(layout.config == chosen);
        DOCTEST_CHECK(layout.state == chosen);
        DOCTEST_CHECK(layout.cache == chosen + "cache/");
        DOCTEST_REQUIRE(layout.game_asset_directories.size() == 2);
        DOCTEST_CHECK(layout.game_asset_directories[0] == chosen + "game/");
        DOCTEST_CHECK(layout.game_asset_directories[1] == chosen);
        // Edited by hand: a BOM, spaces and Windows line ends are fine; a relative path is ignored.
        environment.Write_File("roaming/Battle at Antares/location.txt", "\xEF\xBB\xBF  D:\\Games\\Antares  \r\n");
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        DOCTEST_CHECK(layout.chosen == "D:\\Games\\Antares/");
        environment.Write_File("roaming/Battle at Antares/location.txt", "Games\\Antares\n");
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_WINDOWS, &layout));
        DOCTEST_CHECK(layout.chosen.empty());
        DOCTEST_CHECK(layout.data == root);
        // Back to the usual place: the file goes; choosing the usual folder itself does the same.
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, chosen, &error));
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, root, &error));
        DOCTEST_CHECK_FALSE(fs::exists(fs::path(root) / uf::LOCATION_FILE));
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, chosen, &error));
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, "", &error));
        DOCTEST_CHECK_FALSE(fs::exists(fs::path(root) / uf::LOCATION_FILE));
        DOCTEST_CHECK_FALSE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_WINDOWS, "relative", &error));
    }

    DOCTEST_TEST_CASE("a chosen folder on Linux takes data, logs and cache; the config stays; a missing one isn't created") {
        s_user_environment environment;
        const std::string chosen = environment.Path("drive") + "/antares/";
        std::string error;
        DOCTEST_REQUIRE(uf::Set_Location(environment.Path("install"), uf::PLATFORM_LINUX, chosen, &error));
        DOCTEST_CHECK(fs::exists(environment.Path("home") + "/.config/antares/" + uf::LOCATION_FILE));
        uf::s_layout layout;
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_LINUX, &layout));
        DOCTEST_CHECK(layout.config == environment.Path("home") + "/.config/antares/");
        DOCTEST_CHECK(layout.data == chosen);
        DOCTEST_CHECK(layout.state == chosen);
        DOCTEST_CHECK(layout.cache == chosen + "cache/");
        DOCTEST_CHECK(layout.game_asset_directories[0] == chosen + "game/");
        DOCTEST_CHECK(layout.game_asset_directories[1] == chosen);
        DOCTEST_CHECK(layout.game_asset_directories[2] == environment.Path("system") + "/antares/game/");
        DOCTEST_CHECK(layout.unreachable);
        DOCTEST_CHECK(uf::Unreachable_Location(environment.Path("install")) == chosen);
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK_FALSE(fs::exists(environment.Path("drive")));
        fs::create_directories(chosen);
        DOCTEST_CHECK(uf::Unreachable_Location(environment.Path("install")).empty());
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(std::string(user_paths::Get_Directory(user_paths::USER_DIRECTORY_DATA)) == chosen);
        DOCTEST_CHECK(uf::Saves_Directory(environment.Path("install")) == chosen);
    }

    DOCTEST_TEST_CASE("macOS uses Application Support") {
        s_user_environment environment;
        uf::s_layout layout;
        DOCTEST_REQUIRE(uf::Resolve(environment.Path("install"), uf::PLATFORM_MACOS, &layout));
        const std::string root = environment.Path("home") + "/Library/Application Support/Battle at Antares/";
        DOCTEST_CHECK(layout.config == root);
        DOCTEST_CHECK(layout.data == root);
        DOCTEST_CHECK(layout.game_asset_directories[0] == root + "game/");
    }

    DOCTEST_TEST_CASE("the user-folder marker, the overrides and portable folders") {
        s_user_environment environment;
        Unset_Variable_("ORION2RE_XDG");
        uf::s_layout layout;
        // A writable folder with no marker is portable, on every platform.
        DOCTEST_CHECK_FALSE(uf::Resolve(environment.Path("install"), uf::PLATFORM_LINUX, &layout));
        DOCTEST_CHECK_FALSE(uf::Resolve(environment.Path("install"), uf::PLATFORM_MACOS, &layout));
        DOCTEST_CHECK(uf::Logs_Directory(environment.Path("install")) == environment.Path("install") + "/logs/");
        // The installers' marker.
        environment.Write_File("install/user-folder", "");
        DOCTEST_CHECK(uf::Resolve(environment.Path("install"), uf::PLATFORM_LINUX, &layout));
        DOCTEST_CHECK(layout.data == environment.Path("home/.local/share/antares/"));
        DOCTEST_CHECK(uf::Logs_Directory(environment.Path("install")) == environment.Path("home/.local/state/antares/logs/"));
        // The overrides beat the marker, in order.
        Set_Variable_("ORION2RE_XDG", "0");
        DOCTEST_CHECK_FALSE(uf::Selected(environment.Path("install")));
        Set_Variable_("ANTARES_XDG", "1");
        DOCTEST_CHECK(uf::Selected(environment.Path("install")));
        Set_Variable_("ANTARES_USER_FOLDER", "0");
        DOCTEST_CHECK_FALSE(uf::Selected(environment.Path("install")));
        // Never for the portable-only platform.
        Unset_Variable_("ANTARES_USER_FOLDER");
        DOCTEST_CHECK_FALSE(uf::Resolve(environment.Path("install"), uf::PLATFORM_PORTABLE_ONLY, &layout));
    }

    DOCTEST_TEST_CASE("saves and config folders follow user_paths") {
        s_user_environment environment;
        const std::string install = environment.Path("install") + "/";
        DOCTEST_CHECK(uf::Saves_Directory(install) == install);
        DOCTEST_CHECK(uf::Config_Directory(install) == install + "data/");
        DOCTEST_REQUIRE(environment.Init());
        DOCTEST_CHECK(uf::Saves_Directory(install) == environment.Path("home/.local/share/antares/"));
        DOCTEST_CHECK(uf::Config_Directory(install) == environment.Path("home/.config/antares/"));
    }
}
