#include "pch.h"

#include "antares/game_files.h"
#include "antares/game_install.h"
#include "doctest/doctest.h"
#include "miniz.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <thread>

// The setup wizard's file work (WP5.11): detection on fake folder trees, the checklist, the copy
// and the save import.
namespace {
    namespace fs = std::filesystem;
    namespace gi = antares::game_install;

    struct s_tree {
        fs::path root = fs::temp_directory_path() / ("antares-install-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
        s_tree() {
            fs::create_directories(root);
        }
        ~s_tree() {
            std::error_code error;
            fs::remove_all(root, error);
        }
        std::string Path(const std::string& relative) const {
            return (root / relative).string();
        }
        void Write(const std::string& relative, const std::string& text) const {
            const fs::path path = root / relative;
            fs::create_directories(path.parent_path());
            std::ofstream(path, std::ios::binary) << text;
        }
        // A Master of Orion II folder: every required file (one byte each), plus a language file.
        void Game(const std::string& relative, size_t skip = 0) const {
            const auto& files = antares::game_files::Required_Files();
            for (size_t index = skip; index < files.size(); ++index) Write(relative + "/" + files[index], "x");
            Write(relative + "/DIPLOMSG.LBX", "german");
            Write(relative + "/ORION95.EXE", "exe");
        }
    };

    std::string Read_(const fs::path& path) {
        std::ifstream file(path, std::ios::binary);
        return std::string(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
    }

    // The names in `folder`, as they are on disk.
    std::vector<std::string> Names_(const fs::path& folder) {
        std::vector<std::string> names;
        for (const auto& entry : fs::directory_iterator(folder)) names.push_back(entry.path().filename().string());
        std::sort(names.begin(), names.end());
        return names;
    }

    bool Has_(const std::vector<std::string>& names, const std::string& name) {
        return std::find(names.begin(), names.end(), name) != names.end();
    }

    // How many of `names` are `upper` in any case (more than one only on a disk that keeps case apart).
    size_t Count_Any_Case_(const std::vector<std::string>& names, const std::string& upper) {
        return static_cast<size_t>(std::count_if(names.begin(), names.end(), [&](std::string name) {
            for (char& character : name) character = static_cast<char>(std::toupper(static_cast<unsigned char>(character)));
            return name == upper;
        }));
    }

    const gi::s_candidate* Find_(const std::vector<gi::s_candidate>& found, const std::string& path) {
        for (const auto& candidate : found) {
            if (candidate.path == path + "/") return &candidate;
        }
        return nullptr;
    }
} // namespace

DOCTEST_TEST_SUITE("setup wizard (WP5.11)") {
    DOCTEST_TEST_CASE("Steam's library list, with Windows paths unescaped") {
        const std::string vdf = "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"/home/a/.local/share/Steam\"\n\t}\n"
                                "\t\"1\"\n\t{\n\t\t\"path\"\t\t\"D:\\\\Games\\\\Steam\"\n\t\t\"label\"\t\t\"\"\n\t}\n}\n";
        DOCTEST_CHECK(gi::Parse_Steam_Libraries(vdf) == std::vector<std::string>{"/home/a/.local/share/Steam", "D:\\Games\\Steam"});
    }

    DOCTEST_TEST_CASE("detection finds Steam, GOG and Lutris copies, best first") {
        s_tree tree;
        const std::string home = tree.Path("home");
        tree.Write("home/.local/share/Steam/steamapps/libraryfolders.vdf",
            "\"libraryfolders\" { \"0\" { \"path\" \"" + home + "/.local/share/Steam\" } \"1\" { \"path\" \"" + tree.Path("lib2") + "\" } }");
        tree.Game("lib2/steamapps/common/Master of Orion 2/MOO2");        // a bundle: one folder down
        tree.Game("home/GOG Games/Master of Orion 2", 10);                // a partial copy
        tree.Game("home/Games/moo2/drive_c/GOG Games/Master of Orion 2"); // a Lutris prefix
        tree.Write("home/GOG Games/Other Game/game.dat", "not this");
        // Steam installs Master of Orion 1 beside 2; it has a DIPLOMAT.LBX too, and is no candidate.
        tree.Write("lib2/steamapps/common/Master of Orion 1/MOO1/DIPLOMAT.LBX", "moo1");
        tree.Write("lib2/steamapps/common/Master of Orion 1/MOO1/ORION.EXE", "moo1");

        const std::vector<gi::s_candidate> found = gi::Detect(gi::Detect_Roots(home));
        const gi::s_candidate* steam = Find_(found, tree.Path("lib2/steamapps/common/Master of Orion 2/MOO2"));
        const gi::s_candidate* gog = Find_(found, tree.Path("home/GOG Games/Master of Orion 2"));
        const gi::s_candidate* lutris = Find_(found, tree.Path("home/Games/moo2/drive_c/GOG Games/Master of Orion 2"));
        DOCTEST_REQUIRE(steam != nullptr);
        DOCTEST_REQUIRE(gog != nullptr);
        DOCTEST_REQUIRE(lutris != nullptr);
        DOCTEST_CHECK(steam->source == "Steam");
        DOCTEST_CHECK(gog->source == "GOG");
        DOCTEST_CHECK(steam->found == 353);
        DOCTEST_CHECK(gog->found == 343);
        DOCTEST_CHECK(found.size() == 3);
        DOCTEST_CHECK(found.back().path == gog->path); // the partial copy last
    }

    DOCTEST_TEST_CASE("detection: Heroic's installed list, a Wine prefix, the registry's folders first") {
        s_tree tree;
        const std::string home = tree.Path("home");
        tree.Game("elsewhere/heroic/Master of Orion 2");
        tree.Write("home/.config/heroic/gog_store/installed.json",
            "{ \"installed\": [ { \"appName\": \"1207661633\", \"install_path\": \"" + tree.Path("elsewhere/heroic/Master of Orion 2") + "\" } ] }");
        tree.Game("home/.wine/drive_c/GOG Games/Master of Orion 2");
        tree.Game("registry/MOO2");
        const std::vector<gi::s_root> roots = gi::Detect_Roots(home, {{tree.Path("registry/MOO2"), "GOG", 1}});
        DOCTEST_REQUIRE_FALSE(roots.empty());
        DOCTEST_CHECK(roots.front().path == tree.Path("registry/MOO2")); // exact places before broad ones
        const std::vector<gi::s_candidate> found = gi::Detect(roots);
        DOCTEST_REQUIRE(found.size() == 3);
        DOCTEST_CHECK(found[0].path == tree.Path("registry/MOO2") + "/");
        DOCTEST_CHECK(Find_(found, tree.Path("elsewhere/heroic/Master of Orion 2"))->source == "Heroic");
        DOCTEST_CHECK(Find_(found, tree.Path("home/.wine/drive_c/GOG Games/Master of Orion 2"))->source == "Wine");
    }

    DOCTEST_TEST_CASE("the checklist: missing, empty, 1.31, a bundle's inner folder") {
        s_tree tree;
        tree.Game("bundle/MOO2");
        gi::s_folder_check check = gi::Check_Folder(tree.Path("bundle"));
        DOCTEST_CHECK(check.ok());
        DOCTEST_CHECK(check.folder == tree.Path("bundle/MOO2") + "/");
        DOCTEST_CHECK(check.patched);
        DOCTEST_CHECK(check.to_copy.size() == 354); // the required files and the German text, not the EXE
        DOCTEST_CHECK(check.bytes == 353 + 6);

        fs::remove(tree.root / "bundle/MOO2/PATCH13.LBX");
        tree.Write("bundle/MOO2/FONTS.LBX", "");
        check = gi::Check_Folder(tree.Path("bundle/MOO2"));
        DOCTEST_CHECK_FALSE(check.ok());
        DOCTEST_CHECK_FALSE(check.patched);
        DOCTEST_CHECK(check.missing == std::vector<std::string>{"PATCH13.LBX"});
        DOCTEST_CHECK(check.empty == std::vector<std::string>{"FONTS.LBX"});

        DOCTEST_CHECK_FALSE(gi::Check_Folder(tree.Path("nowhere")).exists);
    }

    DOCTEST_TEST_CASE("the copy: every LBX, no half files, identical files kept, cancel") {
        s_tree tree;
        tree.Game("moo2");
        tree.Write("target/fonts.lbx", "old"); // another case and size: replaced
        const gi::s_folder_check check = gi::Check_Folder(tree.Path("moo2"));
        gi::s_copy_progress progress;
        DOCTEST_REQUIRE(gi::Copy_Files(check, tree.Path("target"), &progress));
        DOCTEST_CHECK(progress.finished);
        DOCTEST_CHECK(progress.bytes_done == check.bytes);
        DOCTEST_CHECK(gi::Check_Folder(tree.Path("target")).ok());
        DOCTEST_CHECK_FALSE(fs::exists(tree.root / "target/fonts.lbx"));
        size_t parts = 0;
        for (const auto& entry : fs::directory_iterator(tree.root / "target")) parts += entry.path().extension() == ".part";
        DOCTEST_CHECK(parts == 0);

        gi::s_copy_progress again; // everything there: nothing written
        DOCTEST_REQUIRE(gi::Copy_Files(check, tree.Path("target"), &again));

        gi::s_copy_progress cancelled;
        cancelled.cancel = true;
        DOCTEST_CHECK_FALSE(gi::Copy_Files(check, tree.Path("other"), &cancelled));
        DOCTEST_CHECK(cancelled.failed);
        DOCTEST_CHECK(fs::is_empty(tree.root / "other"));

        gi::s_copy_progress same; // the folder itself: nothing to do
        DOCTEST_CHECK(gi::Copy_Files(check, tree.Path("moo2"), &same));
    }

    DOCTEST_TEST_CASE("importing another copy: its content wins, the earlier copy's own files go, nothing else") {
        s_tree tree;
        tree.Game("english");
        tree.Game("french");
        tree.Write("french/DIPLOMAT.LBX", "y");     // the size of English's, other content
        tree.Write("french/diplomsf.lbx", "french"); // French only, in another case
        tree.Write("french/language.ini", "2");
        const gi::s_folder_check french = gi::Check_Folder(tree.Path("french"));
        const gi::s_folder_check english = gi::Check_Folder(tree.Path("english"));
        gi::s_copy_progress first;
        DOCTEST_REQUIRE(gi::Copy_Files(french, tree.Path("game"), &first));
        DOCTEST_CHECK(Read_(tree.root / "game/DIPLOMAT.LBX") == "y");
        tree.Write("game/SAVE1.GAM", "a save");
        tree.Write("game/README.TXT", "notes");
        tree.Write("game/hd/FONTS.LBX", "a pack");

        // Stopped before anything is copied: the earlier copy's files are all kept.
        gi::s_copy_progress stopped;
        stopped.cancel = true;
        DOCTEST_CHECK_FALSE(gi::Copy_Files(english, tree.Path("game"), &stopped));
        DOCTEST_CHECK(Read_(tree.root / "game/language.ini") == "2");
        DOCTEST_CHECK(fs::exists(tree.root / "game/diplomsf.lbx"));

        gi::s_copy_progress second;
        DOCTEST_REQUIRE_MESSAGE(gi::Copy_Files(english, tree.Path("game"), &second), second.error);
        DOCTEST_CHECK(second.bytes_done == english.bytes);
        DOCTEST_CHECK(Read_(tree.root / "game/DIPLOMAT.LBX") == "x");
        const std::vector<std::string> names = Names_(tree.root / "game");
        DOCTEST_CHECK_FALSE(Has_(names, "language.ini"));
        DOCTEST_CHECK_FALSE(Has_(names, "diplomsf.lbx"));
        for (const char* kept : {"SAVE1.GAM", "README.TXT", "hd"}) DOCTEST_CHECK_MESSAGE(Has_(names, kept), kept);
        DOCTEST_CHECK(Read_(tree.root / "game/hd/FONTS.LBX") == "a pack");
        DOCTEST_CHECK(names.size() == english.to_copy.size() + 3);
        for (const std::string& name : english.to_copy) DOCTEST_CHECK_MESSAGE(Read_(tree.root / "game" / name) == Read_(tree.root / "english" / name), name);

        // A copy stopped part-way, then carried on from the same folder: the files there are kept,
        // the missing and the damaged ones written.
        fs::remove(tree.root / "game/FONTS.LBX");
        tree.Write("game/PATCH13.LBX", "z");
        gi::s_copy_progress resumed;
        DOCTEST_REQUIRE_MESSAGE(gi::Copy_Files(english, tree.Path("game"), &resumed), resumed.error);
        DOCTEST_CHECK(resumed.bytes_done == english.bytes);
        DOCTEST_CHECK(Read_(tree.root / "game/FONTS.LBX") == "x");
        DOCTEST_CHECK(Read_(tree.root / "game/PATCH13.LBX") == "x");
        DOCTEST_CHECK(Names_(tree.root / "game") == names);

        // French again over English: its LANGUAGE.INI and own files are back.
        gi::s_copy_progress third;
        DOCTEST_REQUIRE_MESSAGE(gi::Copy_Files(french, tree.Path("game"), &third), third.error);
        DOCTEST_CHECK(Read_(tree.root / "game/language.ini") == "2");
        DOCTEST_CHECK(Read_(tree.root / "game/DIPLOMAT.LBX") == "y");
        DOCTEST_CHECK(Read_(tree.root / "game/diplomsf.lbx") == "french");
        DOCTEST_CHECK(Names_(tree.root / "game").size() == french.to_copy.size() + 3);
    }

    DOCTEST_TEST_CASE("a translated copy's LANGUAGE.INI is copied with the LBX files, in its own case") {
        s_tree tree;
        tree.Game("french");
        tree.Write("french/language.ini", "2");
        const gi::s_folder_check french = gi::Check_Folder(tree.Path("french"));
        DOCTEST_CHECK(french.ok());
        DOCTEST_CHECK(std::count(french.to_copy.begin(), french.to_copy.end(), "language.ini") == 1);
        DOCTEST_CHECK(french.to_copy.size() == 355);
        DOCTEST_CHECK(french.bytes == 353 + 6 + 1);
        gi::s_copy_progress progress;
        DOCTEST_REQUIRE(gi::Copy_Files(french, tree.Path("target"), &progress));
        std::ifstream language(tree.root / "target/language.ini", std::ios::binary);
        DOCTEST_CHECK(std::string(std::istreambuf_iterator<char>(language), std::istreambuf_iterator<char>()) == "2");
    }

    DOCTEST_TEST_CASE("saves: found beside the game and in cloud_saves; taken slots kept or replaced") {
        s_tree tree;
        tree.Game("moo2");
        tree.Write("moo2/SAVE1.GAM", "original one");
        tree.Write("moo2/SAVE2.GAM", "older two");
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
        tree.Write("moo2/cloud_saves/save2.gam", "newer two");
        tree.Write("moo2/SAVE11.GAM", "not a slot");
        tree.Write("antares/SAVE1.GAM", "antares one");

        const std::vector<gi::s_found_save> saves = gi::Find_Saves(tree.Path("moo2"), "", tree.Path("antares"));
        DOCTEST_REQUIRE(saves.size() == 2);
        DOCTEST_CHECK(saves[0].slot == 1);
        DOCTEST_CHECK(saves[0].taken);
        DOCTEST_CHECK(saves[1].slot == 2);
        DOCTEST_CHECK_FALSE(saves[1].taken);
        DOCTEST_CHECK(saves[1].path.find("cloud_saves") != std::string::npos);

        const auto read = [&](const char* name) {
            std::ifstream file(tree.root / "antares" / name, std::ios::binary);
            return std::string(std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>());
        };
        std::string error;
        DOCTEST_CHECK(gi::Import_Saves(saves, tree.Path("antares"), false, &error) == 1);
        DOCTEST_CHECK(read("SAVE1.GAM") == "antares one");
        DOCTEST_CHECK(read("SAVE2.GAM") == "newer two");
        DOCTEST_CHECK(gi::Import_Saves(saves, tree.Path("antares"), true, &error) == 2);
        DOCTEST_CHECK(read("SAVE1.GAM") == "original one");
        DOCTEST_CHECK(error.empty());
    }

    DOCTEST_TEST_CASE("Steam: libraries, and the app's manifest while it installs and once it's there") {
        s_tree tree;
        const std::string home = tree.Path("home");
        tree.Write("home/.local/share/Steam/steamapps/libraryfolders.vdf",
            "\"libraryfolders\" { \"0\" { \"path\" \"" + home + "/.local/share/Steam\" } \"1\" { \"path\" \"" + tree.Path("Storage/SteamLibrary") + "\" } }");
        tree.Write("Storage/SteamLibrary/steamapps/.keep", "");
        tree.Write("nosteam/.keep", "");
        const std::vector<std::string> libraries = gi::Steam_Libraries(home);
        DOCTEST_REQUIRE(libraries.size() == 2);
        DOCTEST_CHECK(libraries[1] == tree.Path("Storage/SteamLibrary") + "/");
        DOCTEST_CHECK(gi::Steam_Libraries(tree.Path("nosteam")).empty()); // no Steam: no handoff

        DOCTEST_CHECK_FALSE(gi::Steam_App(libraries, gi::STEAM_APP_ID).known);
        // Downloading (StateFlags 1026: update required and running).
        const std::string manifest = "Storage/SteamLibrary/steamapps/appmanifest_410980.acf";
        tree.Write(manifest, "\"AppState\"\n{\n\t\"appid\"\t\t\"410980\"\n\t\"StateFlags\"\t\t\"1026\"\n\t\"installdir\"\t\t\"Master of Orion 2\"\n"
                             "\t\"BytesToDownload\"\t\t\"400000000\"\n\t\"BytesDownloaded\"\t\t\"100000000\"\n}\n");
        gi::s_steam_app app = gi::Steam_App(libraries, gi::STEAM_APP_ID);
        DOCTEST_CHECK(app.known);
        DOCTEST_CHECK_FALSE(app.installed);
        DOCTEST_CHECK(app.done == 100000000ull);
        DOCTEST_CHECK(app.total == 400000000ull);
        DOCTEST_CHECK(app.folder == tree.Path("Storage/SteamLibrary") + "/steamapps/common/Master of Orion 2/");
        // Installed (StateFlags 4), the files in data/ as on the owner's copy: detection finds them.
        tree.Write(manifest, "\"AppState\" { \"StateFlags\" \"4\" \"installdir\" \"Master of Orion 2\" }");
        DOCTEST_CHECK(gi::Steam_App(libraries, gi::STEAM_APP_ID).installed);
        tree.Game("Storage/SteamLibrary/steamapps/common/Master of Orion 2/data");
        const auto found = gi::Detect(gi::Detect_Roots(home));
        DOCTEST_REQUIRE(found.size() == 1);
        DOCTEST_CHECK(found[0].source == "Steam");
        DOCTEST_CHECK(found[0].path == tree.Path("Storage/SteamLibrary/steamapps/common/Master of Orion 2/data") + "/");
    }

    // A GOG Linux installer as 2.0.0.6 is: a shell script, then a zip whose data/noarch/data/
    // holds the game (checked 2026-11-24 on the owner's gog_master_of_orion_2_2.0.0.6.sh).
    DOCTEST_TEST_CASE("GOG installers: found in Downloads, checked, extracted into game/") {
        s_tree tree;
        mz_zip_archive archive{};
        mz_zip_zero_struct(&archive);
        DOCTEST_REQUIRE(mz_zip_writer_init_heap(&archive, 0, 0));
        for (const std::string& name : antares::game_files::Required_Files()) {
            const std::string entry = "data/noarch/data/" + name, text = "lbx:" + name;
            DOCTEST_REQUIRE(mz_zip_writer_add_mem(&archive, entry.c_str(), text.data(), text.size(), MZ_BEST_SPEED));
        }
        const std::string language = "3";
        DOCTEST_REQUIRE(mz_zip_writer_add_mem(&archive, "data/noarch/data/LANGUAGE.INI", language.data(), language.size(), MZ_BEST_SPEED));
        const std::string other = "manual";
        DOCTEST_REQUIRE(mz_zip_writer_add_mem(&archive, "data/noarch/docs/MANUAL.PDF", other.data(), other.size(), MZ_BEST_SPEED));
        DOCTEST_REQUIRE(mz_zip_writer_add_mem(&archive, "scripts/config.lua", other.data(), other.size(), MZ_BEST_SPEED));
        void* zip = nullptr;
        size_t zip_size = 0;
        DOCTEST_REQUIRE(mz_zip_writer_finalize_heap_archive(&archive, &zip, &zip_size));
        const std::string script = "#!/bin/sh\n# This script was generated using Makeself 2.1.5\nexit 0\n" + std::string(5000, '#') + "\n";
        tree.Write("Downloads/gog_master_of_orion_2_2.0.0.6.sh", script + std::string(static_cast<const char*>(zip), zip_size));
        mz_zip_writer_end(&archive);
        mz_free(zip); // the finished archive is the caller's
        tree.Write("Downloads/setup_master_of_orion_2_1.40b_(28044).exe", "MZ");
        tree.Write("Downloads/gog_master_of_orion_2.0.0.6.zip", "not an installer");
        tree.Write("Downloads/setup_master_of_orion_1.exe", "MZ");

        DOCTEST_CHECK(gi::Installer_Kind("SETUP_MASTER_OF_ORION_2_1.40B_(28044).EXE") == gi::INSTALLER_WINDOWS);
        DOCTEST_CHECK(gi::Installer_Kind("master_of_orion_2_mac.pkg") == gi::INSTALLER_MAC);
        DOCTEST_CHECK(gi::Installer_Kind("setup_master_of_orion_1.exe") == gi::INSTALLER_NONE);
        const auto installers = gi::Find_Installers(tree.Path("Downloads"));
        DOCTEST_REQUIRE(installers.size() == 2);

        std::string error;
        const std::string sh = tree.Path("Downloads/gog_master_of_orion_2_2.0.0.6.sh");
        const gi::s_folder_check check = gi::Check_Installer(sh, &error);
        DOCTEST_REQUIRE_MESSAGE(check.ok(), error);
        DOCTEST_CHECK(check.installer == gi::INSTALLER_LINUX);
        DOCTEST_CHECK(check.archive_offset == script.size());
        DOCTEST_CHECK(check.patched);
        DOCTEST_CHECK(check.found == 353);
        DOCTEST_CHECK(check.to_copy.size() == 354); // the LBX files and LANGUAGE.INI: no manual, no scripts

        // An earlier, different copy in game/: a same-size FONTS.LBX, a file only it had, its
        // language.ini in another case; and a save, which isn't the setup's.
        tree.Write("game/FONTS.LBX", "LBX:fonts.lbx");
        tree.Write("game/DIPLOMSF.LBX", "french");
        tree.Write("game/language.ini", "2");
        tree.Write("game/SAVE1.GAM", "a save");
        gi::s_copy_progress stopped;
        stopped.cancel = true;
        DOCTEST_CHECK_FALSE(gi::Extract_Installer(check, tree.Path("game"), &stopped));
        DOCTEST_CHECK(fs::exists(tree.root / "game/DIPLOMSF.LBX")); // nothing removed when stopped
        gi::s_copy_progress progress;
        DOCTEST_REQUIRE_MESSAGE(gi::Extract_Installer(check, tree.Path("game"), &progress), progress.error);
        DOCTEST_CHECK(progress.bytes_done == check.bytes);
        const std::vector<std::string> names = Names_(tree.root / "game");
        DOCTEST_CHECK_FALSE(Has_(names, "DIPLOMSF.LBX"));
        DOCTEST_CHECK(Count_Any_Case_(names, "LANGUAGE.INI") == 1);
        DOCTEST_CHECK(Read_(tree.root / "game/SAVE1.GAM") == "a save");
        DOCTEST_CHECK(names.size() == check.to_copy.size() + 1);
        gi::s_copy_progress again; // the same installer again: still whole
        DOCTEST_REQUIRE_MESSAGE(gi::Extract_Installer(check, tree.Path("game"), &again), again.error);
        DOCTEST_CHECK(Names_(tree.root / "game") == names);
        DOCTEST_CHECK(gi::Check_Folder(tree.Path("game")).ok());
        std::ifstream fonts(tree.root / "game/FONTS.LBX", std::ios::binary);
        DOCTEST_CHECK(std::string(std::istreambuf_iterator<char>(fonts), std::istreambuf_iterator<char>()) == "lbx:FONTS.LBX");
        std::ifstream language_file(tree.root / "game/LANGUAGE.INI", std::ios::binary);
        DOCTEST_CHECK(std::string(std::istreambuf_iterator<char>(language_file), std::istreambuf_iterator<char>()) == "3");
        size_t parts = 0;
        for (const auto& entry : fs::directory_iterator(tree.root / "game")) parts += entry.path().extension() == ".part";
        DOCTEST_CHECK(parts == 0);

        // A Windows "installer" that isn't one: refused with a clear message (the real reader is
        // checked on the owner's installer, see launcher.md).
        const gi::s_folder_check windows = gi::Check_Installer(tree.Path("Downloads/setup_master_of_orion_2_1.40b_(28044).exe"), &error);
        DOCTEST_CHECK_FALSE(windows.ok());
        DOCTEST_CHECK(error.find("isn't an Inno Setup installer") != std::string::npos);
        // Something that isn't an installer at all.
        tree.Write("Downloads/master_of_orion_2_fake.sh", "#!/bin/sh\necho hello\n");
        DOCTEST_CHECK_FALSE(gi::Check_Installer(tree.Path("Downloads/master_of_orion_2_fake.sh"), &error).exists);
        DOCTEST_CHECK(error.find("doesn't look like") != std::string::npos);
    }

    // A GOG Mac installer as 1.40b is: a xar whose Scripts entry (stored) is a gzip'd odc cpio with
    // the game in ./payload/Contents/Resources/game/ (the owner's master_of_orion_2_enUS_1_40b_33251.pkg).
    DOCTEST_TEST_CASE("GOG Mac installer: xar, gzip and cpio read as a stream") {
        s_tree tree;
        const auto octal = [](uint64_t value, int width) {
            char text[32];
            snprintf(text, sizeof(text), "%0*llo", width, static_cast<unsigned long long>(value));
            return std::string(text);
        };
        std::string cpio;
        const auto add = [&](const std::string& name, const std::string& data) {
            cpio += "070707" + octal(0, 6) + octal(0, 6) + octal(0100644, 6) + octal(0, 6) + octal(0, 6) + octal(1, 6) + octal(0, 6) +
                octal(0, 11) + octal(name.size() + 1, 6) + octal(data.size(), 11) + name + std::string(1, '\0') + data;
        };
        add(".", "");
        add("./postinstall", "#!/bin/sh\n");
        for (const std::string& name : antares::game_files::Required_Files()) add("./payload/Contents/Resources/game/" + name, "lbx:" + name);
        add("./payload/Contents/Resources/game/language.ini", "1");
        add("./payload/Contents/Resources/game/DOSBOX.CONF", "not an lbx");
        add("TRAILER!!!", "");
        // gzip: a 10-byte header, raw deflate, CRC-32 and size.
        size_t deflated_size = 0;
        void* deflated = tdefl_compress_mem_to_heap(cpio.data(), cpio.size(), &deflated_size, TDEFL_DEFAULT_MAX_PROBES);
        DOCTEST_REQUIRE(deflated != nullptr);
        std::string gzip("\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03", 10);
        gzip.append(static_cast<const char*>(deflated), deflated_size);
        mz_free(deflated);
        const uint32_t crc = static_cast<uint32_t>(mz_crc32(MZ_CRC32_INIT, reinterpret_cast<const unsigned char*>(cpio.data()), cpio.size()));
        for (uint32_t value : {crc, static_cast<uint32_t>(cpio.size())}) {
            for (int shift = 0; shift < 32; shift += 8) gzip += static_cast<char>((value >> shift) & 0xFF);
        }
        // xar: a big-endian 28-byte header, the zlib-compressed TOC, then the heap.
        const std::string toc = "<?xml version=\"1.0\"?><xar><toc><file id=\"1\"><name>Distribution</name></file>"
                                "<file id=\"2\"><type>directory</type><name>package.pkg</name><file id=\"3\"><data><length>" +
            std::to_string(gzip.size()) +
            "</length><encoding style=\"application/octet-stream\"/><offset>20</offset><size>" + std::to_string(gzip.size()) +
            "</size></data><type>file</type><name>Scripts</name></file></file></toc></xar>";
        mz_ulong toc_size = mz_compressBound(static_cast<mz_ulong>(toc.size()));
        std::string toc_z(toc_size, '\0');
        DOCTEST_REQUIRE(mz_compress(reinterpret_cast<unsigned char*>(toc_z.data()), &toc_size, reinterpret_cast<const unsigned char*>(toc.data()), static_cast<mz_ulong>(toc.size())) == MZ_OK);
        toc_z.resize(toc_size);
        std::string xar = "xar!";
        const auto big = [&](uint64_t value, int bytes) {
            for (int index = bytes - 1; index >= 0; --index) xar += static_cast<char>((value >> (index * 8)) & 0xFF);
        };
        big(28, 2);
        big(1, 2);
        big(toc_z.size(), 8);
        big(toc.size(), 8);
        big(1, 4);
        xar += toc_z + std::string(20, 'x') + gzip; // 20 bytes of other heap data before Scripts
        tree.Write("Downloads/master_of_orion_2_enUS_1_40b_33251.pkg", xar);

        std::string error;
        const gi::s_folder_check check = gi::Check_Installer(tree.Path("Downloads/master_of_orion_2_enUS_1_40b_33251.pkg"), &error);
        DOCTEST_REQUIRE_MESSAGE(check.ok(), error);
        DOCTEST_CHECK(check.installer == gi::INSTALLER_MAC);
        DOCTEST_CHECK(check.found == 353);
        DOCTEST_CHECK(check.patched);
        DOCTEST_CHECK(check.to_copy.size() == 354); // with language.ini
        // An earlier, different copy in game/, as in the Linux installer's test.
        tree.Write("game/FONTS.LBX", "LBX:fonts.lbx");
        tree.Write("game/DIPLOMSF.LBX", "french");
        tree.Write("game/LANGUAGE.INI", "2");
        tree.Write("game/README.TXT", "notes");
        gi::s_copy_progress progress;
        DOCTEST_REQUIRE_MESSAGE(gi::Extract_Installer(check, tree.Path("game"), &progress), progress.error);
        DOCTEST_CHECK(gi::Check_Folder(tree.Path("game")).ok());
        std::ifstream fonts(tree.root / "game/FONTS.LBX", std::ios::binary);
        DOCTEST_CHECK(std::string(std::istreambuf_iterator<char>(fonts), std::istreambuf_iterator<char>()) == "lbx:FONTS.LBX");
        std::ifstream language(tree.root / "game/language.ini", std::ios::binary);
        DOCTEST_CHECK(std::string(std::istreambuf_iterator<char>(language), std::istreambuf_iterator<char>()) == "1");
        DOCTEST_CHECK_FALSE(fs::exists(tree.root / "game/DOSBOX.CONF"));
        const std::vector<std::string> names = Names_(tree.root / "game");
        DOCTEST_CHECK_FALSE(Has_(names, "DIPLOMSF.LBX"));
        DOCTEST_CHECK(Count_Any_Case_(names, "LANGUAGE.INI") == 1);
        DOCTEST_CHECK(Has_(names, "README.TXT"));
        DOCTEST_CHECK(names.size() == check.to_copy.size() + 1);

        // A damaged payload: a clear failure, no half file left.
        std::string broken = xar;
        broken.resize(broken.size() - gzip.size() / 2);
        tree.Write("Downloads/master_of_orion_2_broken.pkg", broken);
        DOCTEST_CHECK_FALSE(gi::Check_Installer(tree.Path("Downloads/master_of_orion_2_broken.pkg"), &error).ok());
    }
}
