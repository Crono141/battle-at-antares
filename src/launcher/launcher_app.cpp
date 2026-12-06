#include "pch.h"

#include "launcher/launcher_app.h"

#include <imgui.h>

#include <algorithm>
#include <chrono>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <cstring>
#include <sstream>

#include "antares/identity.h"
#include "antares/profile_file.h"
#include "antares/user_folder.h"
#include "launcher/launcher_chrome.h"
#include "game/user_paths.h"
#include "command_line.h"
#include "version.h"
#include "yyjson.h"
#include "antares/utf8_files.h"

namespace launcher {
    namespace {
        constexpr char SETTINGS_FILE[] = "launcher.json";
        constexpr char PAYLOAD_TYPE[] = "ANTARES_PACKAGE";

        const ImVec4 COLOUR_OK(0.55f, 0.90f, 0.47f, 1.0f);
        const ImVec4 COLOUR_ERROR(1.0f, 0.45f, 0.40f, 1.0f);
        const ImVec4 COLOUR_DIM(0.67f, 0.67f, 0.71f, 1.0f);

        bool Read_Text_(const std::string& path, std::string* text) {
            std::ifstream file(antares::utf8::Path(path), std::ios::binary);
            if (!file) return false;
            std::ostringstream stream;
            stream << file.rdbuf();
            *text = stream.str();
            return true;
        }

        // Writes through a temporary file, so a crash never leaves half a profile.
        bool Write_Text_(const std::string& path, const std::string& text, std::string* error) {
            const std::string temporary = path + ".tmp";
            std::error_code directory_error; // the user folder's profiles/ may not exist yet
            std::filesystem::create_directories(antares::utf8::Path(path).parent_path(), directory_error);
            {
                std::ofstream file(antares::utf8::Path(temporary), std::ios::binary | std::ios::trunc);
                if (!file || !file.write(text.data(), static_cast<std::streamsize>(text.size()))) {
                    *error = "unable to write " + temporary;
                    return false;
                }
            }
            std::error_code code;
            std::filesystem::rename(antares::utf8::Path(temporary), antares::utf8::Path(path), code);
            if (code) {
                *error = "unable to replace " + path + ": " + code.message();
                std::filesystem::remove(antares::utf8::Path(temporary), code);
                return false;
            }
            return true;
        }

        void Help_Marker_(const char* text) {
            ImGui::SameLine();
            ImGui::TextDisabled("(?)");
            if (ImGui::BeginItemTooltip()) {
                ImGui::PushTextWrapPos(ImGui::GetFontSize() * 30.0f);
                ImGui::TextUnformatted(text);
                ImGui::PopTextWrapPos();
                ImGui::EndTooltip();
            }
        }

        std::string Join_(const std::vector<std::string>& items) {
            std::string text;
            for (const std::string& item : items) {
                if (!text.empty()) text += ", ";
                text += item;
            }
            return text;
        }
    } // namespace

    bool c_launcher::Init(const std::string& game_dir, const std::string& start_profile, const std::string& select_package) {
        selected_package_ = select_package;
        game_dir_ = game_dir;
        if (!game_dir_.empty() && game_dir_.back() != '/' && game_dir_.back() != '\\') {
            game_dir_ += '/';
        }
        data_dir_ = game_dir_ + "data/";
        // Installed builds keep profiles, antares.cfg and launcher.json in the user folder; the
        // bundled copies in data/ are read until the player changes one (WP5.9).
        config_dir_ = antares::user_folder::Config_Directory(game_dir_);
        settings_path_ = user_paths::Is_Enabled() ? config_dir_ + SETTINGS_FILE : game_dir_ + SETTINGS_FILE;
        Load_Settings_();
        Update_Begin_(); // after the settings: they say whether to look
        News_Begin_();   // this release's notes on its first start
        Init_Settings_();
        if (!start_profile.empty()) {
            last_profile_ = start_profile;
        }
        Refresh_Packages_();
        Refresh_Profiles_();
        Check_Files_();
        if (!files_.ok) Open_Setup(); // first run, or the files went missing (WP5.11)
        size_t index = 0;
        for (size_t candidate = 0; candidate < profiles_.size(); ++candidate) {
            if (profiles_[candidate].name == last_profile_ || (last_profile_.empty() && profiles_[candidate].is_base)) {
                index = candidate;
            }
        }
        Select_Profile_(index);
        if (!hd_defaults_done_) Enable_Installed_Hd_Packs_();
        if (!router_default_done_) Add_Default_Router_();
        return true;
    }

    // 1.0 (owner, 2026-12-06): online play through the community router is on by default
    // (data/antares.cfg), but an update keeps the player's own antares.cfg, which before 1.0 had no
    // router line. The first start of a 1.0 launcher appends the line to it when it assigns no router
    // of its own; nothing is overwritten. Done once: a router the player removes later stays removed.
    void c_launcher::Add_Default_Router_() {
        router_default_done_ = true;
        Save_Settings_();
        const std::string path = config_dir_ + antares::CONFIG_FILE;
        std::error_code code;
        std::string text;
        if (!std::filesystem::exists(antares::utf8::Path(path), code) || !Read_Text_(path, &text)) {
            SDL_Log("launcher: default router: no antares.cfg of the player's own (the shipped one has it)");
            return;
        }
        config::t_variable_id router = config::CONFIG_NO_VARIABLE;
        if (!config::Find_Variable("interface.router", SDL_strlen("interface.router"), &router)) return;
        const std::vector<config::t_variable_id> settings = antares::profile::Profile_Settings(text);
        if (std::find(settings.begin(), settings.end(), router) != settings.end()) {
            SDL_Log("launcher: default router: antares.cfg has its own router line; left as it is");
            return;
        }
        std::string updated = antares::profile::With_Setting(text, router, antares::profile::Quote_Cfg_String(antares::DEFAULT_ROUTER));
        std::string error;
        if (!Write_Text_(path, updated, &error)) {
            SDL_Log("launcher: default router: %s", error.c_str());
            return;
        }
        SDL_Log("launcher: default router: interface router = \"%s\" added to %s", antares::DEFAULT_ROUTER, path.c_str());
        if (profiles_[profile_index_].is_base) Select_Profile_(profile_index_); // show the new line
        message_ = (message_.empty() || message_is_error_ ? "" : message_ + " ") + "Online play switched on (community router).";
        message_is_error_ = false;
    }

    // 1.0 (owner, 2026-12-04): HD art is on by default. The first time this launcher runs, every
    // installed HD art pack is switched on in the selected profile (a pack downloaded later is
    // switched on when it arrives, Hd_Poll_). Done once: a pack the player switches off stays off.
    void c_launcher::Enable_Installed_Hd_Packs_() {
        std::string names;
        for (const antares::s_package_info& package : packages_) {
            if (!package.hd_art || !package.valid) continue;
            if (std::find(enabled_.begin(), enabled_.end(), package.id) != enabled_.end()) continue;
            const std::string id = package.id; // Set_Package_Enabled refreshes the list
            if (Set_Package_Enabled(id, true, true)) names += (names.empty() ? "" : ", ") + Package_Name_(id);
        }
        hd_defaults_done_ = true;
        Save_Settings_();
        if (!names.empty()) {
            message_ = "HD art switched on: " + names + ".";
            message_is_error_ = false;
        }
        SDL_Log("launcher: HD packs on by default: %s", names.empty() ? "none to switch on" : names.c_str());
    }

    void c_launcher::Shutdown() {
        Setup_Close_(); // stops a copy in progress
        Hd_Stop_();     // a partial download is kept and resumed next time
        Update_Stop_();
        News_Stop_();
        Gog_Stop_();
        if (folder_.worker.joinable()) folder_.worker.join(); // a folder move finishes (stopping half way would leave two copies)
        Save_Settings_();
        if (game_ != nullptr) {
            SDL_DestroyProcess(game_); // the game keeps running
            game_ = nullptr;
        }
    }

    void c_launcher::Load_Settings_() {
        std::string text;
        if (!Read_Text_(settings_path_, &text)) {
            return;
        }
        yyjson_doc* document = yyjson_read(text.data(), text.size(), 0);
        if (document == nullptr) {
            return;
        }
        yyjson_val* root = yyjson_doc_get_root(document);
        if (yyjson_is_str(yyjson_obj_get(root, "profile"))) last_profile_ = yyjson_get_str(yyjson_obj_get(root, "profile"));
        skip_intro_ = yyjson_get_bool(yyjson_obj_get(root, "skip_intro"));
        hd_defaults_done_ = yyjson_get_bool(yyjson_obj_get(root, "hd_defaults_done"));
        router_default_done_ = yyjson_get_bool(yyjson_obj_get(root, "router_default_done"));
        close_on_launch_ = yyjson_get_bool(yyjson_obj_get(root, "close_on_launch"));
        if (yyjson_is_bool(yyjson_obj_get(root, "auto_window_size"))) auto_window_ = yyjson_get_bool(yyjson_obj_get(root, "auto_window_size"));
        if (yyjson_is_bool(yyjson_obj_get(root, "check_updates"))) update_.check = yyjson_get_bool(yyjson_obj_get(root, "check_updates"));
        if (yyjson_is_str(yyjson_obj_get(root, "launcher_look")))
            chrome::Set_Look(SDL_strcmp(yyjson_get_str(yyjson_obj_get(root, "launcher_look")), "glass") == 0 ? chrome::LOOK_GLASS : chrome::LOOK_CHROME);
        load_save_ = std::clamp(static_cast<int>(yyjson_get_int(yyjson_obj_get(root, "load_save"))), 0, 10);
        if (yyjson_is_str(yyjson_obj_get(root, "whats_new_seen"))) seen_version_ = yyjson_get_str(yyjson_obj_get(root, "whats_new_seen"));
        yyjson_doc_free(document);
    }

    void c_launcher::Save_Settings_() {
        yyjson_mut_doc* document = yyjson_mut_doc_new(nullptr);
        yyjson_mut_val* root = yyjson_mut_obj(document);
        yyjson_mut_doc_set_root(document, root);
        const std::string profile = profiles_.empty() ? "" : profiles_[profile_index_].name;
        yyjson_mut_obj_add_strcpy(document, root, "profile", profile.c_str());
        yyjson_mut_obj_add_bool(document, root, "skip_intro", skip_intro_);
        yyjson_mut_obj_add_bool(document, root, "hd_defaults_done", hd_defaults_done_);
        yyjson_mut_obj_add_bool(document, root, "router_default_done", router_default_done_);
        yyjson_mut_obj_add_int(document, root, "load_save", load_save_);
        yyjson_mut_obj_add_bool(document, root, "close_on_launch", close_on_launch_);
        yyjson_mut_obj_add_bool(document, root, "auto_window_size", auto_window_);
        yyjson_mut_obj_add_bool(document, root, "check_updates", update_.check);
        yyjson_mut_obj_add_str(document, root, "launcher_look", chrome::Look() == chrome::LOOK_GLASS ? "glass" : "chrome");
        if (!seen_version_.empty()) yyjson_mut_obj_add_strcpy(document, root, "whats_new_seen", seen_version_.c_str());
        size_t length = 0;
        char* json = yyjson_mut_write(document, YYJSON_WRITE_PRETTY, &length);
        yyjson_mut_doc_free(document);
        if (json != nullptr) {
            std::string error;
            (void)Write_Text_(settings_path_, std::string(json, length) + "\n", &error);
            free(json);
        }
    }

    void c_launcher::Refresh_Packages_() {
        packages_ = antares::Discover_Packages();
        previews_.clear();
        saves_dirty_ = true;
    }

    void c_launcher::Refresh_Profiles_() {
        profiles_.clear();
        profiles_.push_back({"Default (antares.cfg)", antares::CONFIG_FILE, "", true});
        std::vector<std::string> names;
        for (const std::string& folder : {config_dir_, data_dir_}) {
            std::error_code code;
            for (const auto& entry : std::filesystem::directory_iterator(antares::utf8::Path(folder + "profiles"), code)) {
                const std::string file = antares::utf8::Text(entry.path().filename());
                if (entry.is_regular_file() && file.size() > 4 && file.compare(file.size() - 4, 4, ".cfg") == 0 &&
                    file[0] != '.') {
                    names.push_back(file.substr(0, file.size() - 4));
                }
            }
        }
        std::sort(names.begin(), names.end());
        names.erase(std::unique(names.begin(), names.end()), names.end());
        for (const std::string& name : names) {
            profiles_.push_back({name, "profiles/" + name + ".cfg", name, false});
        }
    }

    std::string c_launcher::Profile_File_Path_(const s_profile_entry& entry) const {
        return config_dir_ + entry.vfs_path;
    }

    std::string c_launcher::Profile_Read_Path_(const s_profile_entry& entry) const {
        std::error_code code;
        const std::string own = Profile_File_Path_(entry);
        return std::filesystem::exists(antares::utf8::Path(own), code) ? own : data_dir_ + entry.vfs_path;
    }

    const antares::s_package_info* c_launcher::Find_Package_(const std::string& id) const {
        return antares::Find_Package(packages_, id); // 1.0: an old id (v150i) finds its package by alias
    }

    void c_launcher::Select_Profile_(size_t index) {
        profile_index_ = std::min(index, profiles_.size() - 1);
        profile_text_.clear();
        if (!Read_Text_(Profile_Read_Path_(profiles_[profile_index_]), &profile_text_)) {
            profile_text_.clear(); // a missing base config is fine: the game uses defaults
        }
        // 1.0: a profile from before Redone's rename (enable v150i;) shows its packages by their
        // current ids; the file is rewritten with them only when a package is switched.
        enabled_ = antares::Canonical_Package_Ids(packages_, antares::profile::Enabled_Packages(profile_text_));
        profile_settings_ = antares::profile::Profile_Settings(profile_text_);
        Run_Check_();
    }

    bool c_launcher::Write_Profile_Text_(const std::string& text) {
        std::string error;
        if (!Write_Text_(Profile_File_Path_(profiles_[profile_index_]), text, &error)) {
            message_ = error;
            message_is_error_ = true;
            return false;
        }
        profile_text_ = text;
        profile_settings_ = antares::profile::Profile_Settings(profile_text_);
        return true;
    }

    void c_launcher::Apply_Enabled_(const std::vector<std::string>& enabled) {
        if (Write_Profile_Text_(antares::profile::With_Enabled_Packages(profile_text_, enabled))) {
            enabled_ = enabled;
        }
        Run_Check_();
    }

    bool c_launcher::Set_Package_Enabled(const std::string& package_id, bool on, bool confirmed) {
        const bool is_on = std::find(enabled_.begin(), enabled_.end(), package_id) != enabled_.end();
        const antares::s_package_info* package = Find_Package_(package_id);
        if (on == is_on || (on && (package == nullptr || !package->valid))) {
            message_ = on == is_on ? package_id + " is already " + (on ? "on." : "off.") : "No valid package '" + package_id + "' to switch on.";
            message_is_error_ = on != is_on;
            return false;
        }
        // Conflicting packages, and those that would still load one being switched off, follow it;
        // the owner confirms that first (Draw_Toggle_Popup_).
        antares::s_package_toggle toggle = antares::Toggle_Package(packages_, enabled_, package_id, on);
        if (!toggle.removed.empty() && !confirmed) {
            pending_toggle_ = {package_id, on, std::move(toggle)};
            return false;
        }
        std::string message;
        for (size_t index = 0; index < toggle.removed.size(); ++index) {
            message += std::string(index == 0 ? "Also switched off " : "; ") + Package_Name_(toggle.removed[index]) +
                " (" + toggle.reasons[index] + ")";
        }
        Apply_Enabled_(toggle.enabled);
        if (enabled_ != toggle.enabled) return false; // the profile couldn't be written: message_ says why
        if (!message.empty()) {
            message_ = message + ".";
            message_is_error_ = false;
        }
        // D27: ticking a theme or a UI package turns the legacy interface off (the theme shows
        // nothing with it on); turning it back on is the setting's own.
        if (on && package->godot_ui && !Native_UI_On_()) {
            config::t_variable_id native = config::CONFIG_NO_VARIABLE;
            if (config::Find_Variable("interface.legacy_ui", SDL_strlen("interface.legacy_ui"), &native)) {
                const std::string before = message_;
                Set_Setting_(native, "false");
                message_ = (message.empty() ? std::string() : before + " ") + "Legacy interface off: the Godot interface shows " + Package_Name_(package_id) + ".";
            }
        }
        return true;
    }



    std::string c_launcher::Package_Name_(const std::string& package_id) const {
        const antares::s_package_info* package = Find_Package_(package_id);
        return package != nullptr && package->valid ? package->manifest.name : package_id;
    }

    void c_launcher::Check_Files_() {
        files_ = antares::game_files::Check_Original_Files();
        if (!files_.ok) {
            SDL_LogWarn(SDL_LOG_CATEGORY_APPLICATION, "launcher: %s", antares::game_files::Describe(files_).c_str());
        }
    }

    // The game logs to logs/game.<pid>.log (the user folder's when installed). A fatal message is
    // "CRITICAL: fatal exit: <message>", and the message may run over several lines; the Godot
    // build puts the time first ("15:59:20 INFO: ...").
    void c_launcher::Read_Exit_Log_(int exit_code) {
        exit_ = {};
        exit_.show = true;
        exit_.code = exit_code;
        exit_.log_path = antares::user_folder::Logs_Directory(game_dir_) + "game." + std::to_string(game_pid_) + ".log";
        std::string text;
        if (game_pid_ == 0 || !Read_Text_(exit_.log_path, &text)) {
            exit_.reason = "It left no log at " + exit_.log_path + ".";
            exit_.log_path.clear();
            return;
        }
        std::vector<std::string> lines;
        std::istringstream stream(text);
        for (std::string line; std::getline(stream, line);) {
            if (!line.empty() && line.back() == '\r') line.pop_back();
            lines.push_back(line);
        }
        const auto starts_entry = [](const std::string& line) {
            size_t at = 0;
            if (line.size() > 9 && line[2] == ':' && line[5] == ':' && line[8] == ' ') at = 9;
            for (const char* level : {"TRACE: ", "VERBOSE: ", "DEBUG: ", "INFO: ", "WARN: ", "WARNING: ", "ERROR: ", "CRITICAL: "}) {
                if (line.compare(at, strlen(level), level) == 0) return true;
            }
            return false;
        };
        for (size_t index = 0; index < lines.size(); ++index) {
            const size_t found = lines[index].find("fatal exit: ");
            if (found == std::string::npos) continue;
            exit_.reason = lines[index].substr(found + strlen("fatal exit: "));
            for (size_t next = index + 1; next < lines.size() && !starts_entry(lines[next]); ++next) {
                exit_.reason += "\n" + lines[next];
            }
            break;
        }
        while (!exit_.reason.empty() && exit_.reason.back() == '\n') exit_.reason.pop_back();
        const size_t first = lines.size() > 25 ? lines.size() - 25 : 0;
        for (size_t index = first; index < lines.size(); ++index) exit_.log_tail += lines[index] + "\n";
    }

    void c_launcher::Draw_Exit_Popup_() {
        if (!exit_.show) return;
        const char* title = "The game stopped";
        ImGui::OpenPopup(title);
        const ImVec2 center = ImGui::GetMainViewport()->GetCenter();
        ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
        ImGui::SetNextWindowSizeConstraints(ImVec2(ImGui::GetFontSize() * 26.0f, 0.0f), ImVec2(ImGui::GetFontSize() * 40.0f, FLT_MAX));
        if (!ImGui::BeginPopupModal(title, nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
            return;
        }
        ImGui::PushTextWrapPos(ImGui::GetFontSize() * 38.0f);
        if (!exit_.reason.empty()) {
            ImGui::TextUnformatted(exit_.reason.c_str());
        } else {
            ImGui::Text("The game stopped with an error (code %d) without saying why.", exit_.code);
        }
        ImGui::PopTextWrapPos();
        if (!exit_.log_tail.empty()) {
            ImGui::Spacing();
            if (ImGui::CollapsingHeader("The end of the game's log")) {
                ImGui::BeginChild("log", ImVec2(ImGui::GetFontSize() * 38.0f, ImGui::GetFontSize() * 14.0f), ImGuiChildFlags_Borders, ImGuiWindowFlags_HorizontalScrollbar);
                ImGui::TextUnformatted(exit_.log_tail.c_str());
                ImGui::EndChild();
            }
            ImGui::PushTextWrapPos(ImGui::GetFontSize() * 38.0f);
            ImGui::TextColored(COLOUR_DIM, "%s", exit_.log_path.c_str());
            ImGui::PopTextWrapPos();
        }
        ImGui::Spacing();
        if (ImGui::Button("OK", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f))) {
            exit_.show = false;
            ImGui::CloseCurrentPopup();
        }
        if (!exit_.log_path.empty()) {
            ImGui::SameLine();
            if (ImGui::Button("Open the logs folder")) {
                const std::string folder = antares::user_folder::Logs_Directory(game_dir_);
                (void)SDL_OpenURL(("file://" + folder).c_str());
            }
        }
        ImGui::EndPopup();
    }

    void c_launcher::Draw_Toggle_Popup_() {
        if (pending_toggle_.id.empty()) return;
        const char* title = pending_toggle_.on ? "Conflicting packages" : "Packages that need it";
        ImGui::OpenPopup(title);
        const ImVec2 center = ImGui::GetMainViewport()->GetCenter();
        ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
        ImGui::SetNextWindowSizeConstraints(ImVec2(ImGui::GetFontSize() * 22.0f, 0.0f), ImVec2(ImGui::GetFontSize() * 36.0f, FLT_MAX));
        if (!ImGui::BeginPopupModal(title, nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
            return;
        }
        const std::string name = Package_Name_(pending_toggle_.id);
        const size_t count = pending_toggle_.toggle.removed.size();
        ImGui::PushTextWrapPos(ImGui::GetFontSize() * 34.0f);
        if (pending_toggle_.on) {
            ImGui::Text("%s conflicts with %s. %s will be disabled:", name.c_str(), count == 1 ? "this package" : "these packages", count == 1 ? "It" : "They");
        } else {
            ImGui::Text("%s is needed by %s. %s will be disabled too:", name.c_str(), count == 1 ? "this package" : "these packages",
                count == 1 ? "It" : "They");
        }
        ImGui::Spacing();
        for (size_t index = 0; index < count; ++index) {
            ImGui::Bullet();
            ImGui::TextUnformatted(Package_Name_(pending_toggle_.toggle.removed[index]).c_str());
            ImGui::SameLine();
            ImGui::TextColored(COLOUR_DIM, "%s", pending_toggle_.toggle.reasons[index].c_str());
        }
        ImGui::PopTextWrapPos();
        ImGui::Spacing();
        bool close = false;
        if (ImGui::Button("OK", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f)) || ImGui::IsKeyPressed(ImGuiKey_Enter)) {
            const s_pending_toggle pending = pending_toggle_;
            pending_toggle_ = {};
            Set_Package_Enabled(pending.id, pending.on, true);
            close = true;
        }
        ImGui::SameLine();
        if (ImGui::Button("Cancel", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f)) || ImGui::IsKeyPressed(ImGuiKey_Escape)) {
            close = true;
        }
        if (close) {
            pending_toggle_ = {};
            ImGui::CloseCurrentPopup();
        }
        ImGui::EndPopup();
    }

    void c_launcher::Run_Check_() {
        const auto start = std::chrono::steady_clock::now();
        const s_profile_entry& entry = profiles_[profile_index_];
        std::error_code code;
        if (entry.is_base && !std::filesystem::exists(Profile_Read_Path_(entry), code)) {
            check_ = {};
            check_.ok = true; // the game starts with defaults
        } else {
            check_ = antares::Check_Config(entry.vfs_path);
        }
        saves_dirty_ = true; // saves load with the profile's art packages and settings
        check_ms_ = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    }

    std::string c_launcher::Godot_Executable_() const {
#if defined(_WIN32)
        return game_dir_ + "antares-godot.exe";
#elif defined(__APPLE__)
        // 0.5.0: on macOS the Godot build is an app bundle beside the launcher; its program is the
        // one file in Contents/MacOS (named by the export).
        std::error_code error;
        const std::filesystem::path folder = antares::utf8::Path(game_dir_) / "antares-godot.app" / "Contents" / "MacOS";
        for (std::filesystem::directory_iterator entry(folder, error), end; !error && entry != end; entry.increment(error)) {
            if (entry->is_regular_file(error)) {
                return antares::utf8::Text(entry->path());
            }
        }
        return antares::utf8::Text(folder / "antares-godot");
#else
        return game_dir_ + "antares-godot";
#endif
    }

    bool c_launcher::Godot_Available_() const {
        SDL_PathInfo info;
        return SDL_GetPathInfo(Godot_Executable_().c_str(), &info) && info.type == SDL_PATHTYPE_FILE;
    }

    void c_launcher::Launch_(int load_save) {
        const s_profile_entry& entry = profiles_[profile_index_];
        // 0.5.0 (owner): the Godot build is the game; the classic build only when it is missing.
        // The original screens are the "Legacy interface" setting inside it.
        const bool godot = Godot_Available_();
#if defined(_WIN32)
        const std::string executable = godot ? Godot_Executable_() : game_dir_ + "antares.exe";
#else
        const std::string executable = godot ? Godot_Executable_() : game_dir_ + "antares";
#endif
        const std::string prefix(1, command_line::OPTION_PREFIX);
        // Both builds take the same options in the platform's style (/config on Windows).
        std::vector<std::string> arguments = {executable};
        if (!godot) {
            arguments.push_back(prefix + "log"); // a log to explain an error (the Godot build always writes one)
        }
        if (!entry.is_base) {
            arguments.push_back(prefix + "config");
            arguments.push_back(entry.vfs_path);
        }
        if (skip_intro_) {
            arguments.push_back(prefix + "skip-intro");
        }
        if (load_save > 0) {
            arguments.push_back(prefix + "load-save");
            arguments.push_back(std::to_string(load_save));
        }
        std::vector<const char*> argv;
        for (const std::string& argument : arguments) argv.push_back(argument.c_str());
        argv.push_back(nullptr);

        SDL_PropertiesID properties = SDL_CreateProperties();
        SDL_SetPointerProperty(properties, SDL_PROP_PROCESS_CREATE_ARGS_POINTER, argv.data());
        SDL_SetStringProperty(properties, SDL_PROP_PROCESS_CREATE_WORKING_DIRECTORY_STRING, game_dir_.c_str());
        game_ = SDL_CreateProcessWithProperties(properties);
        SDL_DestroyProperties(properties);
        std::string command;
        for (size_t index = 1; index < arguments.size(); ++index) command += " " + arguments[index];
        if (game_ == nullptr) {
            message_ = std::string("Unable to start ") + executable + ": " + SDL_GetError();
            message_is_error_ = true;
            return;
        }
        game_pid_ = SDL_GetNumberProperty(SDL_GetProcessProperties(game_), SDL_PROP_PROCESS_PID_NUMBER, 0);
        const char* name = godot ? "antares-godot" : "antares";
        SDL_Log("launcher: started %s%s", name, command.c_str());
        message_ = std::string("Game running: ") + name + command;
        message_is_error_ = false;
        Save_Settings_();
        if (close_on_launch_) {
            quit_ = true;
        }
    }

    bool c_launcher::Play() {
        if (!files_.ok) {
            const std::string text = antares::game_files::Describe(files_);
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "launcher: %s", text.c_str());
            SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "Battle at Antares launcher", text.c_str(), nullptr);
            return false;
        }
        if (!check_.ok) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "launcher: %s: %s", profiles_[profile_index_].vfs_path.c_str(), check_.error.c_str());
            SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "Battle at Antares launcher", check_.error.c_str(), nullptr);
            return false;
        }
        if (load_save_ > 0) {
            Refresh_Saves_();
            const s_save_row* row = Find_Save_(load_save_);
            const std::string problem = row != nullptr ? Save_Problem_(*row) : "no such save";
            if (!problem.empty()) {
                const std::string text = "Save " + std::to_string(load_save_) + " won't load: " + problem;
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "launcher: %s", text.c_str());
                SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "Battle at Antares launcher", text.c_str(), nullptr);
                return false;
            }
        }
        Launch_(load_save_);
        if (game_ == nullptr) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "launcher: %s", message_.c_str());
            return false;
        }
        return true;
    }

    void c_launcher::Update() {
        Setup_Poll_();
        Hd_Poll_();
        Update_Poll_();
        News_Poll_();
        if (game_ == nullptr) return;
        int exit_code = 0;
        if (SDL_WaitProcess(game_, false, &exit_code)) {
            SDL_DestroyProcess(game_);
            game_ = nullptr;
            message_ = exit_code == 0 ? "The game closed." : "The game stopped with an error (code " + std::to_string(exit_code) + ").";
            message_is_error_ = exit_code != 0;
            if (exit_code != 0) Read_Exit_Log_(exit_code);
            Check_Files_();      // a player may have fixed the files while it ran
            Refresh_Profiles_(); // the game doesn't write profiles, but a player may have
            saves_dirty_ = true; // it may have saved
        }
    }

    bool c_launcher::Draw() {
        const ImGuiViewport* viewport = ImGui::GetMainViewport();
        ImGui::SetNextWindowPos(viewport->WorkPos);
        ImGui::SetNextWindowSize(viewport->WorkSize);
        ImGui::Begin("Launcher", nullptr, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoBringToFrontOnFocus);
        if (setup_.active) { // the setup wizard has the whole window (WP5.11)
            Draw_Setup_();
            Draw_Folder_Window_();
            ImGui::End();
            return !quit_;
        }
        const bool chrome_look = chrome::Ready(); // look B (WP5.11b), as the wizard
        if (chrome_look) {
            const ImVec2 window_min = ImGui::GetWindowPos();
            const ImVec2 window_size = ImGui::GetWindowSize();
            chrome::Background(ImGui::GetWindowDrawList(), window_min, ImVec2(window_min.x + window_size.x, window_min.y + window_size.y));
            const ImVec2 at = ImGui::GetCursorScreenPos();
            const char* title = "BATTLE AT ANTARES";
            chrome::Shadowed_Text(ImGui::GetWindowDrawList(), chrome::Title_Font(), 24.0f, at, chrome::GOLD, title);
            const float title_width = chrome::Title_Font()->CalcTextSizeA(24.0f, FLT_MAX, 0.0f, title).x;
            // The release label when there is one (version.txt), the program's own otherwise.
            const std::string version = (update_.installed.empty() ? std::string(antares::PRODUCT_VERSION) : update_.installed) + "  ·  launcher";
            ImGui::GetWindowDrawList()->AddText(chrome::Body_Font(), 17.0f, ImVec2(at.x + title_width + 14.0f, at.y + 7.0f), ImGui::ColorConvertFloat4ToU32(COLOUR_DIM), version.c_str());
            const float version_width = chrome::Body_Font()->CalcTextSizeA(17.0f, FLT_MAX, 0.0f, version.c_str()).x;
            Draw_Update_Notice_(at.x + title_width + 14.0f + version_width + 28.0f, at.y);
            ImGui::Dummy(ImVec2(0.0f, 32.0f));
        } else {
            ImGui::TextUnformatted(antares::PRODUCT_NAME);
            ImGui::SameLine();
            ImGui::TextColored(COLOUR_DIM, "%s  ·  launcher", antares::PRODUCT_VERSION);
            ImGui::Separator();
        }

        Draw_Profile_Bar_();
        ImGui::Spacing();

        const ImGuiStyle& style = ImGui::GetStyle();
        // Below the table: the check (one or two lines, plus a message line) and the launch bar.
        const float bottom = ImGui::GetFrameHeightWithSpacing() + ImGui::GetTextLineHeightWithSpacing() * 3.0f + style.ItemSpacing.y * 3.0f;
        const float body = std::max(120.0f, ImGui::GetContentRegionAvail().y - bottom);
        const int wanted_tab = force_tab_ ? tab_ : -1;
        if (chrome_look) ImGui::PushFont(chrome::Title_Font(), 16.0f);
        if (ImGui::BeginTabBar("tabs")) {
            if (ImGui::BeginTabItem(chrome_look ? " PACKAGES ###packages" : "Packages###packages", nullptr, wanted_tab == 0 ? ImGuiTabItemFlags_SetSelected : 0)) {
                tab_ = 0;
                ImGui::EndTabItem();
            }
            if (ImGui::BeginTabItem(chrome_look ? " SETTINGS ###settings" : "Settings###settings", nullptr, wanted_tab == 1 ? ImGuiTabItemFlags_SetSelected : 0)) {
                tab_ = 1;
                ImGui::EndTabItem();
            }
            if (ImGui::BeginTabItem(chrome_look ? " SAVES ###saves" : "Saves###saves", nullptr, wanted_tab == 2 ? ImGuiTabItemFlags_SetSelected : 0)) {
                tab_ = 2;
                ImGui::EndTabItem();
            }
            ImGui::EndTabBar();
            force_tab_ = false;
        }
        if (chrome_look) ImGui::PopFont();
        float tab_body = std::max(120.0f, body - ImGui::GetFrameHeightWithSpacing());
        // Look B: the tab's content sits in the bezel, as the wizard's pages.
        constexpr float BEZEL_INSET = 16.0f;
        if (chrome_look) {
            const ImVec2 min = ImGui::GetCursorScreenPos();
            const ImVec2 max(min.x + ImGui::GetContentRegionAvail().x, min.y + tab_body);
            chrome::Bezel(ImGui::GetWindowDrawList(), min, max);
            ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(BEZEL_INSET, BEZEL_INSET - 2.0f));
            ImGui::BeginChild("tab-body", ImVec2(0.0f, tab_body), ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NoBackground | ImGuiWindowFlags_NoScrollbar);
            ImGui::PopStyleVar();
            tab_body -= BEZEL_INSET * 2.0f - 4.0f;
        }
        if (tab_ == 0) {
            const float table_width = ImGui::GetContentRegionAvail().x * 0.60f;
            ImGui::BeginChild("mods", ImVec2(table_width, tab_body));
            Draw_Mods_Table_(tab_body);
            ImGui::EndChild();
            ImGui::SameLine();
            ImGui::BeginChild("details", ImVec2(0.0f, tab_body), ImGuiChildFlags_Borders);
            Draw_Package_Details_(tab_body);
            ImGui::EndChild();
        } else if (tab_ == 1) {
            Draw_Settings_(tab_body);
        } else {
            Draw_Saves_(tab_body);
        }
        if (chrome_look) ImGui::EndChild();

        ImGui::Spacing();
        Draw_Check_();
        // The launch bar sits on the bottom edge, however many lines the check took.
        const float bar_top = ImGui::GetWindowHeight() - style.WindowPadding.y - ImGui::GetFrameHeight() - style.ItemSpacing.y;
        ImGui::SetCursorPosY(std::max(ImGui::GetCursorPosY(), bar_top - style.ItemSpacing.y));
        ImGui::Separator();
        Draw_Launch_Bar_();
        Draw_Profile_Popups_();
        Draw_Toggle_Popup_();
        Draw_Exit_Popup_();
        Draw_Hd_Window_();
        Draw_Folder_Window_();
        Draw_News_();
        ImGui::End();
        return !quit_;
    }

    void c_launcher::Draw_Profile_Bar_() {
        ImGui::AlignTextToFramePadding();
        ImGui::TextUnformatted("Profile");
        ImGui::SameLine();
        ImGui::SetNextItemWidth(ImGui::GetFontSize() * 18.0f);
        if (ImGui::BeginCombo("##profile", profiles_[profile_index_].label.c_str())) {
            for (size_t index = 0; index < profiles_.size(); ++index) {
                const bool selected = index == profile_index_;
                if (ImGui::Selectable(profiles_[index].label.c_str(), selected)) {
                    Select_Profile_(index);
                    Save_Settings_();
                }
                if (selected) ImGui::SetItemDefaultFocus();
            }
            ImGui::EndCombo();
        }
        const bool is_base = profiles_[profile_index_].is_base;
        const auto open = [&](int popup, const std::string& initial) {
            popup_ = popup;
            popup_error_.clear();
            SDL_strlcpy(name_buffer_, initial.c_str(), sizeof(name_buffer_));
        };
        ImGui::SameLine();
        if (ImGui::Button("New")) open(1, "");
        ImGui::SameLine();
        if (ImGui::Button("Copy")) open(2, (is_base ? std::string("default") : profiles_[profile_index_].name) + " copy");
        ImGui::SameLine();
        ImGui::BeginDisabled(is_base);
        if (ImGui::Button("Rename")) open(3, profiles_[profile_index_].name);
        ImGui::SameLine();
        if (ImGui::Button("Delete")) open(4, profiles_[profile_index_].name);
        ImGui::EndDisabled();
        ImGui::SameLine();
        if (ImGui::Button("Game files")) Open_Setup();
        ImGui::SameLine();
        if (ImGui::Button("HD art")) hd_.window = true;
        if (Folder_Available_()) {
            ImGui::SameLine();
            if (ImGui::Button("Folder")) Open_Folder_Window();
            if (ImGui::IsItemHovered()) ImGui::SetTooltip("Where your saves, settings, HD art and game files are kept: %s", Folder_Current_().c_str());
        }
        ImGui::SameLine();
        if (ImGui::Button("Rescan")) {
            const std::string current = profiles_[profile_index_].vfs_path;
            Check_Files_();
            Refresh_Packages_();
            Refresh_Profiles_();
            size_t index = 0;
            for (size_t candidate = 0; candidate < profiles_.size(); ++candidate) {
                if (profiles_[candidate].vfs_path == current) index = candidate;
            }
            Select_Profile_(index);
        }
        Help_Marker_("Profiles are files in profiles/ (in data/, or in your user folder when installed). The game starts with one through "
                     "-config profiles/<name>.cfg. The launcher only changes their enable lines; "
                     "anything else you write in them is kept. Rescan reads the packages and the "
                     "profiles again.");
    }

    void c_launcher::Draw_Profile_Popups_() {
        static const char* const TITLES[] = {"", "New profile", "Copy profile", "Rename profile", "Delete profile"};
        if (popup_ == 0) return;
        ImGui::OpenPopup(TITLES[popup_]);
        const ImVec2 center = ImGui::GetMainViewport()->GetCenter();
        ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
        if (!ImGui::BeginPopupModal(TITLES[popup_], nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
            return;
        }
        bool close = false;
        if (popup_ == 4) {
            ImGui::Text("Delete the profile \"%s\"?", name_buffer_);
            ImGui::TextColored(COLOUR_DIM, "%s is removed. Packages are not touched.", Profile_File_Path_(profiles_[profile_index_]).c_str());
            if (ImGui::Button("Delete", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f))) {
                std::error_code code;
                std::filesystem::remove(Profile_File_Path_(profiles_[profile_index_]), code);
                if (code) {
                    popup_error_ = code.message();
                } else {
                    Refresh_Profiles_();
                    Select_Profile_(0);
                    close = true;
                }
            }
        } else {
            if (ImGui::IsWindowAppearing()) ImGui::SetKeyboardFocusHere();
            ImGui::SetNextItemWidth(ImGui::GetFontSize() * 16.0f);
            const bool entered = ImGui::InputText("Name", name_buffer_, sizeof(name_buffer_), ImGuiInputTextFlags_EnterReturnsTrue);
            const std::string name = name_buffer_;
            if (ImGui::Button("OK", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f)) || entered) {
                const std::string path = config_dir_ + "profiles/" + name + ".cfg";
                std::error_code code;
                if (!antares::profile::Is_Valid_Profile_Name(name)) {
                    popup_error_ = "Use letters, digits, spaces, '-', '_' and '.'.";
                } else if (std::filesystem::exists(antares::utf8::Path(path), code) || std::filesystem::exists(antares::utf8::Path(data_dir_ + "profiles/" + name + ".cfg"), code)) {
                    popup_error_ = "A profile with that name already exists.";
                } else {
                    std::filesystem::create_directories(antares::utf8::Path(config_dir_ + "profiles"), code);
                    std::string error;
                    bool done = false;
                    if (popup_ == 3 && Profile_Read_Path_(profiles_[profile_index_]) != Profile_File_Path_(profiles_[profile_index_])) {
                        done = Write_Text_(path, profile_text_, &error); // a bundled profile: rename a copy
                    } else if (popup_ == 3) {
                        std::filesystem::rename(Profile_File_Path_(profiles_[profile_index_]), path, code);
                        done = !code;
                        if (code) error = code.message();
                    } else {
                        std::string text = antares::profile::New_Profile_Text();
                        if (popup_ == 2) {
                            text = profile_text_;
                            if (profiles_[profile_index_].is_base) {
                                // A copy of the base config gets the base's enable lines; its
                                // settings come through the include.
                                text = antares::profile::With_Enabled_Packages(antares::profile::New_Profile_Text(), enabled_);
                            }
                        }
                        done = Write_Text_(path, text, &error);
                    }
                    if (done) {
                        Refresh_Profiles_();
                        for (size_t index = 0; index < profiles_.size(); ++index) {
                            if (profiles_[index].name == name) Select_Profile_(index);
                        }
                        Save_Settings_();
                        close = true;
                    } else {
                        popup_error_ = error;
                    }
                }
            }
        }
        ImGui::SameLine();
        if (ImGui::Button("Cancel", ImVec2(ImGui::GetFontSize() * 7.0f, 0.0f)) || ImGui::IsKeyPressed(ImGuiKey_Escape)) {
            close = true;
        }
        if (!popup_error_.empty()) {
            ImGui::TextColored(COLOUR_ERROR, "%s", popup_error_.c_str());
        }
        if (close) {
            popup_ = 0;
            ImGui::CloseCurrentPopup();
        }
        ImGui::EndPopup();
    }

    void c_launcher::Draw_Mods_Table_(float height) {
        // Rows: the profile's packages in load order (file order: the last loaded wins, Redone
        // 845cf6a5), then the rest by id.
        std::vector<std::string> rows = enabled_;
        for (const antares::s_package_info& package : packages_) {
            if (std::find(enabled_.begin(), enabled_.end(), package.id) == enabled_.end()) {
                rows.push_back(package.id);
            }
        }
        std::vector<std::string> enabled = enabled_;
        bool changed = false;
        std::string toggle_id;
        bool toggle_on = false;

        const ImGuiTableFlags flags = ImGuiTableFlags_RowBg | ImGuiTableFlags_BordersInnerH | ImGuiTableFlags_ScrollY |
            ImGuiTableFlags_SizingFixedFit;
        if (!ImGui::BeginTable("packages", 5, flags, ImVec2(0.0f, height))) {
            return;
        }
        ImGui::TableSetupScrollFreeze(0, 1);
        ImGui::TableSetupColumn("On");
        ImGui::TableSetupColumn("#");
        ImGui::TableSetupColumn("Package", ImGuiTableColumnFlags_WidthStretch);
        ImGui::TableSetupColumn("Version");
        ImGui::TableSetupColumn("Order", ImGuiTableColumnFlags_WidthFixed, ImGui::GetFrameHeight() * 2.0f + ImGui::GetStyle().ItemSpacing.x);
        ImGui::TableHeadersRow();

        for (size_t row = 0; row < rows.size(); ++row) {
            const std::string& id = rows[row];
            const antares::s_package_info* package = Find_Package_(id);
            const bool on = row < enabled_.size();
            ImGui::PushID(id.c_str());
            ImGui::TableNextRow();

            ImGui::TableNextColumn();
            bool checked = on;
            ImGui::BeginDisabled(!on && (package == nullptr || !package->valid));
            if (ImGui::Checkbox("##on", &checked)) {
                toggle_id = id; // applied after the table, with what it brings along
                toggle_on = checked;
            }
            ImGui::EndDisabled();

            ImGui::TableNextColumn();
            if (on) {
                ImGui::AlignTextToFramePadding();
                ImGui::Text("%zu", row + 1);
            }

            ImGui::TableNextColumn();
            ImGui::AlignTextToFramePadding();
            std::string label = package != nullptr && package->valid ? package->manifest.name : id;
            if (ImGui::Selectable(label.c_str(), selected_package_ == id, ImGuiSelectableFlags_AllowOverlap)) {
                selected_package_ = id;
            }
            if (on && ImGui::BeginDragDropSource()) {
                ImGui::SetDragDropPayload(PAYLOAD_TYPE, &row, sizeof(row));
                ImGui::Text("Move %s", label.c_str());
                ImGui::EndDragDropSource();
            }
            if (on && ImGui::BeginDragDropTarget()) {
                if (const ImGuiPayload* payload = ImGui::AcceptDragDropPayload(PAYLOAD_TYPE)) {
                    const size_t from = *static_cast<const size_t*>(payload->Data);
                    if (from < enabled.size() && from != row) {
                        const std::string moved = enabled[from];
                        enabled.erase(enabled.begin() + static_cast<std::ptrdiff_t>(from));
                        enabled.insert(enabled.begin() + static_cast<std::ptrdiff_t>(row), moved);
                        changed = true;
                    }
                }
                ImGui::EndDragDropTarget();
            }
            if (package == nullptr) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_ERROR, "not installed");
            } else if (!package->valid) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_ERROR, "invalid");
            } else if (package->godot_theme) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_DIM, "Theme");
            } else if (package->godot_pastime) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_DIM, "Pastime");
            } else if (package->godot_ui) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_DIM, "UI");
            } else if (package->art_only) {
                ImGui::SameLine();
                ImGui::TextColored(COLOUR_DIM, "art");
            }

            ImGui::TableNextColumn();
            ImGui::AlignTextToFramePadding();
            if (package != nullptr && package->valid) {
                ImGui::TextColored(COLOUR_DIM, "%s", package->manifest.version_text.c_str());
            }

            ImGui::TableNextColumn();
            if (on) {
                ImGui::BeginDisabled(row == 0);
                if (ImGui::ArrowButton("##up", ImGuiDir_Up)) {
                    std::swap(enabled[row], enabled[row - 1]);
                    changed = true;
                }
                ImGui::EndDisabled();
                ImGui::SameLine();
                ImGui::BeginDisabled(row + 1 >= enabled_.size());
                if (ImGui::ArrowButton("##down", ImGuiDir_Down)) {
                    std::swap(enabled[row], enabled[row + 1]);
                    changed = true;
                }
                ImGui::EndDisabled();
            }
            ImGui::PopID();
        }
        ImGui::EndTable();
        if (!toggle_id.empty()) {
            Set_Package_Enabled(toggle_id, toggle_on);
        } else if (changed) {
            Apply_Enabled_(enabled);
        }
    }

    void c_launcher::Draw_Package_Details_(float /*height*/) {
        const antares::s_package_info* package = Find_Package_(selected_package_);
        if (selected_package_.empty()) {
            ImGui::TextColored(COLOUR_DIM, "Select a package to see its details.");
            ImGui::Spacing();
            ImGui::PushTextWrapPos(0.0f);
            ImGui::TextColored(COLOUR_DIM,
                "Tick a package to enable it in this profile. Packages load from the top of the "
                "list down, and a later package wins over an earlier one: where two change the "
                "same file, setting or picture, the lower one's version is used. Drag a name or "
                "use the arrows to change the order.");
            ImGui::PopTextWrapPos();
            return;
        }
        ImGui::PushTextWrapPos(0.0f);
        if (package == nullptr) {
            ImGui::Text("%s", selected_package_.c_str());
            ImGui::TextColored(COLOUR_ERROR, "Not installed: there is no data/mods/%s/ or %s.zip.", selected_package_.c_str(), selected_package_.c_str());
            ImGui::PopTextWrapPos();
            return;
        }
        if (!package->valid) {
            ImGui::Text("%s", package->id.c_str());
            ImGui::TextColored(COLOUR_ERROR, "%s", package->error.c_str());
            ImGui::PopTextWrapPos();
            return;
        }
        const config::s_mod_manifest& manifest = package->manifest;
        ImGui::TextUnformatted(manifest.name.c_str());
        ImGui::TextColored(COLOUR_DIM, "%s  ·  version %s  ·  %s", manifest.id.c_str(), manifest.version_text.c_str(), package->archive ? "zip" : "folder");
        ImGui::Spacing();
        if (!manifest.description.empty()) {
            ImGui::TextUnformatted(manifest.description.c_str());
            ImGui::Spacing();
        }
        if (package->godot_theme && package->art_only) {
            ImGui::TextColored(COLOUR_DIM, "Theme: changes how the Godot build's own interface looks (Antares UI, or a UI package that loads themes), not how the game plays. Ticking it turns the legacy interface off. Saves don't record it.");
        } else if (package->godot_pastime && package->art_only) {
            ImGui::TextColored(COLOUR_DIM, "Pastime: a small game for the waits in network games and the title's Pastimes room (Godot build). Ticking it turns the legacy interface off. Saves and network games don't record it: the other players don't need it.");
            ImGui::TextColored(COLOUR_DIM, "It runs its own code with the game's rights, as themes and UI packages do: enable pastimes from people you trust.");
        } else if (package->godot_ui && package->art_only) {
            ImGui::TextColored(COLOUR_DIM, "UI: changes how the Godot build shows and controls the game, not how it plays. Ticking it turns the legacy interface off. Saves don't record it.");
        } else if (package->art_only) {
            ImGui::TextColored(COLOUR_DIM, "Art only: changes how the game looks, not how it plays. Saves don't record it.");
        } else {
            ImGui::TextColored(COLOUR_DIM, "Changes the rules: saves made with it record it and need it to load.");
        }
        ImGui::Spacing();
        const auto field = [](const char* name, const std::string& value) {
            if (value.empty()) return;
            ImGui::TextColored(COLOUR_DIM, "%s", name);
            ImGui::SameLine();
            ImGui::TextUnformatted(value.c_str());
        };
        field("Engine", manifest.engine_range);
        field("Antares", manifest.antares_range);
        std::vector<std::string> items;
        for (const config::s_mod_dependency& dependency : manifest.dependencies) items.push_back(dependency.id + " " + dependency.version);
        field("Requires", Join_(items));
        items.clear();
        for (const config::s_mod_dependency& dependency : manifest.optional_dependencies) items.push_back(dependency.id + " " + dependency.version);
        field("Uses if present", Join_(items));
        field("Conflicts with", Join_(manifest.conflicts));
        field("Loads after", Join_(manifest.load_after));
        ImGui::PopTextWrapPos();
        ImGui::Spacing();
        // WP5.5: the package's own README, then what it changes, worked out from its files.
        // The README's "## Keys" section (what the package changes about the keys, compared with no
        // packages) gets its own header, so it isn't buried at the end of a long README.
        std::string about = package->readme;
        std::string keys;
        const size_t keys_at = about.find("\n## Keys\n");
        if (keys_at != std::string::npos) {
            const size_t body = keys_at + SDL_strlen("\n## Keys\n");
            const size_t end = std::min(about.find("\n## ", body), about.size());
            keys = about.substr(body, end - body);
            about.erase(keys_at + 1, end - keys_at - 1);
        }
        if (!keys.empty() && ImGui::CollapsingHeader("Keys", ImGuiTreeNodeFlags_DefaultOpen)) {
            Draw_Markdown(keys);
            ImGui::Spacing();
        }
        if (!about.empty() && ImGui::CollapsingHeader("About", ImGuiTreeNodeFlags_DefaultOpen)) {
            Draw_Markdown(about);
            ImGui::Spacing();
        }
        if (ImGui::CollapsingHeader("What it changes", package->readme.empty() ? ImGuiTreeNodeFlags_DefaultOpen : 0)) {
            ImGui::PushTextWrapPos(0.0f);
            Draw_Package_Changes_(*package);
            ImGui::PopTextWrapPos();
        }
    }

    void c_launcher::Draw_Check_() {
        ImGui::PushTextWrapPos(0.0f);
        if (!files_.ok) {
            ImGui::TextColored(COLOUR_ERROR, "Can't play yet.");
            ImGui::SameLine();
            ImGui::TextUnformatted(antares::game_files::Describe(files_).c_str());
        } else if (check_.ok) {
            ImGui::TextColored(COLOUR_OK, "Ready.");
            ImGui::SameLine();
            if (check_.package_order.empty()) {
                ImGui::TextUnformatted("The game will start with no packages: the original 1.31 rules (with bug fixes) and art.");
            } else {
                // package_order is highest priority first, so the last loaded comes first.
                const std::vector<std::string> load_order(check_.package_order.rbegin(), check_.package_order.rend());
                ImGui::Text("The game will load, in order (later ones win): %s", Join_(load_order).c_str());
                std::vector<std::string> added;
                for (const std::string& id : check_.package_order) {
                    if (std::find(enabled_.begin(), enabled_.end(), id) == enabled_.end()) added.push_back(id);
                }
                if (!added.empty()) {
                    ImGui::TextColored(COLOUR_DIM, "Added by dependencies or an included file: %s", Join_(added).c_str());
                }
            }
        } else {
            ImGui::TextColored(COLOUR_ERROR, "The game would refuse this profile:");
            ImGui::SameLine();
            ImGui::TextUnformatted(check_.error.c_str());
        }
        if (load_save_ > 0) {
            const s_save_row* row = Find_Save_(load_save_);
            const std::string problem = row != nullptr ? Save_Problem_(*row) : "";
            if (!problem.empty()) {
                ImGui::TextColored(COLOUR_ERROR, "Save %d won't load:", load_save_);
                ImGui::SameLine();
                ImGui::TextUnformatted(problem.c_str());
            }
        }
        ImGui::PopTextWrapPos();
        if (hd_.busy) Draw_Hd_Bars_(true); // up to three bars, one per HD pack (owner 2026-11-24)
        if (!message_.empty()) {
            ImGui::TextColored(message_is_error_ ? COLOUR_ERROR : COLOUR_DIM, "%s", message_.c_str());
        }
    }

    void c_launcher::Draw_Launch_Bar_() {
        ImGui::Checkbox("Skip intro", &skip_intro_);
        ImGui::SameLine(0.0f, ImGui::GetFontSize() * 1.5f);
        ImGui::AlignTextToFramePadding();
        ImGui::TextUnformatted("Continue");
        ImGui::SameLine();
        ImGui::SetNextItemWidth(ImGui::GetFontSize() * 20.0f);
        Draw_Continue_Combo_();
        Help_Marker_("Main menu starts normally. A save loads it straight away (-load-save); the Saves tab "
                     "shows what each one needs. Slot 10 is the autosave.");
        ImGui::SameLine(0.0f, ImGui::GetFontSize() * 1.5f);
        ImGui::Checkbox("Close launcher", &close_on_launch_);

        const float button_width = ImGui::GetFontSize() * 8.0f;
        ImGui::SameLine(ImGui::GetContentRegionMax().x - button_width);
        const s_save_row* save = Find_Save_(load_save_);
        const bool save_fails = load_save_ > 0 && (save == nullptr || !Save_Problem_(*save).empty());
        if (chrome::Ready()) { // look B: the game's metal button, glowing amber (WP5.11b)
            const bool can_play = files_.ok && check_.ok && !save_fails && game_ == nullptr && !hd_.busy && !update_.downloading; // not mid-download (owner 2026-11-24)
            const ImVec2 size(button_width, ImGui::GetFrameHeight() * 1.25f);
            ImGui::SetCursorPosY(ImGui::GetCursorPosY() - (size.y - ImGui::GetFrameHeight()) * 0.5f);
            if (chrome::Button(game_ != nullptr ? "Running##play" : "Play##play", size, true, can_play)) Launch_(load_save_);
            return;
        }
        ImGui::BeginDisabled(!files_.ok || !check_.ok || save_fails || game_ != nullptr || hd_.busy);
        ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.20f, 0.45f, 0.25f, 1.0f));
        ImGui::PushStyleColor(ImGuiCol_ButtonHovered, ImVec4(0.25f, 0.55f, 0.30f, 1.0f));
        ImGui::PushStyleColor(ImGuiCol_ButtonActive, ImVec4(0.30f, 0.62f, 0.35f, 1.0f));
        if (ImGui::Button(game_ != nullptr ? "Running" : "Play", ImVec2(button_width, 0.0f))) {
            Launch_(load_save_);
        }
        ImGui::PopStyleColor(3);
        ImGui::EndDisabled();
    }
} // namespace launcher
