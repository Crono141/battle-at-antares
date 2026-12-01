// Where the player's files are kept (owner 2026-12-01, a Reddit request: not in AppData\Roaming).
// The Folder button (and the setup wizard's "Kept in" row) opens a window that copies the user
// folder to a folder the player chooses, points the user folder there (user_folder.h,
// LOCATION_FILE), then deletes the old copy. A failure before the switch leaves the old folder in
// use; the launcher then closes, because its config folder and mounts are fixed at start.
#include "pch.h"

#include "launcher/launcher_app.h"

#include "antares/user_folder.h"
#include "antares/utf8_files.h"
#include "game/user_paths.h"

#include <imgui.h>

#include <filesystem>
#include <fstream>

namespace launcher {
    namespace fs = std::filesystem;
    namespace uf = antares::user_folder;

    namespace {
        std::string With_Separator_(std::string folder) {
            if (!folder.empty() && folder.back() != '/' && folder.back() != '\\') folder += '/';
            return folder;
        }

        // Inside, or the same folder (both made absolute and tidied, not resolved through links).
        bool Inside_(const fs::path& path, const fs::path& folder) {
            std::error_code code;
            const fs::path a = fs::weakly_canonical(path, code).lexically_normal();
            const fs::path b = fs::weakly_canonical(folder, code).lexically_normal();
            auto i = a.begin();
            for (auto j = b.begin(); j != b.end(); ++j, ++i) {
                if (j->empty()) continue; // a trailing separator
                if (i == a.end() || *i != *j) return false;
            }
            return true;
        }

        // An earlier Battle at Antares folder: kept as it is, never merged into.
        bool Looks_Like_User_Folder_(const fs::path& folder) {
            std::error_code code;
            for (const char* name : {"antares.cfg", "launcher.json", "profiles", "mods", "game", "SAVE1.GAM", "SAVE10.GAM"}) {
                if (fs::exists(folder / name, code)) return true;
            }
            return false;
        }

        // Nothing in it but, at most, LOCATION_FILE (the usual place, once a folder was chosen).
        bool Empty_(const fs::path& folder) {
            std::error_code code;
            for (fs::directory_iterator it(folder, code), end; !code && it != end; it.increment(code)) {
                if (it->path().filename() != uf::LOCATION_FILE) return false;
            }
            return true;
        }

        bool Same_(const fs::path& a, const fs::path& b) {
            std::error_code code;
            return fs::weakly_canonical(a, code).lexically_normal() == fs::weakly_canonical(b, code).lexically_normal();
        }

        bool Writable_(const fs::path& folder) {
            std::error_code code;
            fs::create_directories(folder, code);
            const fs::path probe = folder / ".antares-write-test";
            {
                std::ofstream file(probe, std::ios::binary);
                if (!file.good()) return false;
            }
            fs::remove(probe, code);
            return true;
        }

        // The Flatpak sees the player's folders read-only (build-flatpak.sh): nowhere else to go.
        bool Sandboxed_() {
            return SDL_getenv("FLATPAK_ID") != nullptr;
        }
    } // namespace

    bool c_launcher::Folder_Available_() const {
        return user_paths::Is_Enabled() && !Sandboxed_();
    }

    std::string c_launcher::Folder_Current_() const {
        uf::s_layout layout;
        if (!uf::Resolve(game_dir_, uf::CURRENT_PLATFORM, &layout)) return "";
        return layout.data;
    }

    void c_launcher::Open_Folder_Window() {
        if (!Folder_Available_()) return;
        if (folder_.worker.joinable() && !folder_.busy) folder_.worker.join();
        folder_.window = true;
        folder_.stage = FOLDER_IDLE;
        folder_.error.clear();
    }

    // Why the move can't start now, or "".
    std::string c_launcher::Folder_Refusal_(const std::string& target, bool* use_existing) const {
        *use_existing = false;
        if (Game_Running()) return "Close the game first.";
        if (hd_.busy) return "Wait for the HD art download to finish, or stop it.";
        if (setup_.worker.joinable()) return "Wait for the game files to finish copying.";
        const std::string current = Folder_Current_();
        const fs::path to = antares::utf8::Path(target);
        const fs::path from = antares::utf8::Path(current);
        if (!to.is_absolute()) return "Choose a full path, such as D:\\Games\\Battle at Antares.";
        if (Inside_(to, from) || Inside_(from, to)) return "That folder is inside the current one, or holds it. Choose a folder elsewhere.";
        if (Inside_(to, antares::utf8::Path(game_dir_))) return "That folder is inside the program's own folder, which updates replace. Choose a folder elsewhere.";
        if (target.size() > 200) return "That path is too long for the game. Choose a shorter one.";
        if (!Empty_(to)) {
            if (Looks_Like_User_Folder_(to)) {
                *use_existing = true;
                return "";
            }
            return "That folder isn't empty. Choose an empty folder, or make a new one inside it.";
        }
        if (!Writable_(to)) return "Battle at Antares can't write to that folder.";
        return "";
    }

    void c_launcher::Folder_Start_(const std::string& target, bool use_existing) {
        const std::string current = Folder_Current_();
        uf::s_layout layout;
        uf::Resolve(game_dir_, uf::CURRENT_PLATFORM, &layout);
        // Linux keeps logs apart (XDG state): they come along into the chosen folder.
        const std::string logs = layout.state != layout.data ? layout.state + "logs/" : std::string();
        const std::string location_file = layout.location_directory + uf::LOCATION_FILE;
        const std::string game_dir = game_dir_;
        folder_.stage = FOLDER_COPYING;
        folder_.busy = true;
        folder_.done_bytes = 0;
        folder_.total_bytes = 0;
        folder_.failed = false;
        {
            std::lock_guard<std::mutex> lock(folder_.mutex);
            folder_.error.clear();
            folder_.note.clear();
        }
        folder_.worker = std::thread([this, current, target, use_existing, logs, location_file, game_dir]() {
            const fs::path from = antares::utf8::Path(current);
            const fs::path to = antares::utf8::Path(target);
            const fs::path skip = antares::utf8::Path(location_file);
            std::error_code code;
            auto fail = [&](const std::string& text) {
                std::lock_guard<std::mutex> lock(folder_.mutex);
                folder_.error = text;
                folder_.failed = true;
                folder_.busy = false;
            };
            // 1. Copy (unless the folder already holds a Battle at Antares folder).
            std::vector<std::pair<fs::path, fs::path>> files; // source, destination
            if (!use_existing) {
                auto list = [&](const fs::path& root, const fs::path& into) {
                    for (fs::recursive_directory_iterator it(root, fs::directory_options::skip_permission_denied, code), end; !code && it != end; it.increment(code)) {
                        std::error_code entry_code;
                        if (!it->is_regular_file(entry_code) || Same_(it->path(), skip)) continue;
                        files.emplace_back(it->path(), into / it->path().lexically_relative(root));
                        folder_.total_bytes += it->file_size(entry_code);
                    }
                };
                list(from, to);
                if (!logs.empty() && fs::exists(antares::utf8::Path(logs), code)) list(antares::utf8::Path(logs), to / "logs");
                if (code) return fail("Couldn't list " + current + ": " + code.message());
                fs::create_directories(to, code);
                for (const auto& [source, destination] : files) {
                    fs::create_directories(destination.parent_path(), code);
                    fs::copy_file(source, destination, fs::copy_options::overwrite_existing, code);
                    if (code) return fail("Couldn't copy " + antares::utf8::Text(source) + ": " + code.message() + ". Nothing was changed; your files are still in " + current + ".");
                    folder_.done_bytes += fs::file_size(source, code);
                }
            }
            // 2. Switch.
            std::string error;
            if (!uf::Set_Location(game_dir, uf::CURRENT_PLATFORM, target, &error)) {
                return fail("Copied, but couldn't switch to it: " + error + ". Your files are still used from " + current + ".");
            }
            // 3. The old copies go: only the files copied (a move, whatever the folder held), then
            // the folders left empty. Not when the new folder was an existing one: the old stays.
            std::string note;
            if (!use_existing) {
                bool left = false;
                for (const auto& [source, destination] : files) {
                    std::error_code remove_code;
                    if (!fs::remove(source, remove_code) && remove_code) left = true;
                }
                std::vector<fs::path> folders;
                for (const std::string& root : {current, logs}) {
                    if (root.empty()) continue;
                    folders.push_back(antares::utf8::Path(root)); // before its contents: removed after them
                    for (fs::recursive_directory_iterator it(antares::utf8::Path(root), code), end; !code && it != end; it.increment(code)) {
                        std::error_code entry_code;
                        if (it->is_directory(entry_code)) folders.push_back(it->path());
                    }
                    code.clear();
                }
                for (auto it = folders.rbegin(); it != folders.rend(); ++it) {
                    std::error_code remove_code;
                    if (fs::is_empty(*it, remove_code)) fs::remove(*it, remove_code); // deepest first
                }
                if (left) note = "Some old files couldn't be deleted; they're still in " + current + ".";
            } else {
                note = "Your previous folder was kept: " + current;
            }
            std::lock_guard<std::mutex> lock(folder_.mutex);
            folder_.note = note;
            folder_.busy = false;
        });
    }

    bool c_launcher::Move_Folder(const std::string& picked, std::string* error) {
        if (!Folder_Available_()) {
            *error = "no user folder (portable, or the Flatpak)";
            return false;
        }
        const std::string target = Folder_Target_(picked);
        bool use_existing = false;
        *error = Folder_Refusal_(target, &use_existing);
        if (!error->empty()) return false;
        Folder_Start_(target, use_existing);
        folder_.worker.join();
        std::lock_guard<std::mutex> lock(folder_.mutex);
        if (folder_.failed) {
            *error = folder_.error;
            return false;
        }
        SDL_Log("launcher: moved the user folder to %s%s%s", target.c_str(), folder_.note.empty() ? "" : "; ", folder_.note.c_str());
        return true;
    }

    // A pick goes into a "Battle at Antares" folder inside it, unless it's empty already, is one,
    // or is the usual place (so D:\Games gives D:\Games\Battle at Antares).
    std::string c_launcher::Folder_Target_(const std::string& picked) const {
        uf::s_layout layout;
        uf::Resolve(game_dir_, uf::CURRENT_PLATFORM, &layout);
        fs::path to = antares::utf8::Path(picked);
        if (!Same_(to, antares::utf8::Path(layout.default_data)) && !Empty_(to) && !Looks_Like_User_Folder_(to)) to /= uf::FOLDER_NAME;
        return With_Separator_(antares::utf8::Text(to));
    }

    void c_launcher::Draw_Folder_Window_() {
        if (!folder_.window) return;
        const char* title = "Where your files are kept";
        ImGui::OpenPopup(title);
        const ImVec2 center = ImGui::GetMainViewport()->GetCenter();
        ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
        ImGui::SetNextWindowSize(ImVec2(ImGui::GetFontSize() * 36.0f, 0.0f), ImGuiCond_Appearing);
        if (!ImGui::BeginPopupModal(title, nullptr, ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_AlwaysAutoResize)) return;
        ImGui::PushTextWrapPos(ImGui::GetFontSize() * 35.0f);
        uf::s_layout layout;
        uf::Resolve(game_dir_, uf::CURRENT_PLATFORM, &layout);
        if (folder_.stage == FOLDER_COPYING && !folder_.busy) {
            if (folder_.worker.joinable()) folder_.worker.join();
            folder_.stage = folder_.failed ? FOLDER_IDLE : FOLDER_DONE;
        }
        switch (folder_.stage) {
            case FOLDER_IDLE: {
                ImGui::TextUnformatted("Your saved games, settings, HD art and the copy of the Master of Orion II files are kept in:");
                ImGui::TextColored(ImVec4(0.95f, 0.8f, 0.45f, 1.0f), "%s", layout.data.c_str());
                if (layout.chosen.empty()) ImGui::TextDisabled("(the usual place)");
                ImGui::Spacing();
                {
                    std::lock_guard<std::mutex> lock(folder_.mutex);
                    if (!folder_.error.empty()) ImGui::TextColored(ImVec4(1.0f, 0.45f, 0.4f, 1.0f), "%s", folder_.error.c_str());
                }
                if (ImGui::Button("Choose another folder...")) {
                    auto callback = [](void* userdata, const char* const* list, int) {
                        auto* self = static_cast<c_launcher*>(userdata);
                        if (list == nullptr || list[0] == nullptr) return;
                        std::lock_guard<std::mutex> lock(self->folder_.mutex);
                        self->folder_.picked = list[0];
                    };
                    SDL_ShowOpenFolderDialog(callback, this, SDL_GetKeyboardFocus(), nullptr, false);
                }
                if (!layout.chosen.empty()) {
                    ImGui::SameLine();
                    if (ImGui::Button("Back to the usual place")) {
                        std::lock_guard<std::mutex> lock(folder_.mutex);
                        folder_.picked = layout.default_data;
                    }
                }
                ImGui::SameLine();
                if (ImGui::Button("Close")) {
                    folder_.window = false;
                    ImGui::CloseCurrentPopup();
                }
                std::string picked;
                {
                    std::lock_guard<std::mutex> lock(folder_.mutex);
                    picked.swap(folder_.picked);
                }
                if (!picked.empty()) {
                    folder_.target = Folder_Target_(picked);
                    folder_.error = Folder_Refusal_(folder_.target, &folder_.use_existing);
                    if (folder_.error.empty()) folder_.stage = FOLDER_CONFIRM;
                }
                break;
            }
            case FOLDER_CONFIRM:
                if (folder_.use_existing) {
                    ImGui::Text("%s already holds Battle at Antares files.", folder_.target.c_str());
                    ImGui::TextUnformatted("Use them as they are? Your current folder is kept, unchanged, as a backup.");
                } else {
                    ImGui::Text("Move everything to %s?", folder_.target.c_str());
                    ImGui::TextUnformatted("The files are copied first; the old folder is deleted only once the copy is complete. "
                                           "The launcher then closes: start it again.");
                }
                ImGui::Spacing();
                if (ImGui::Button(folder_.use_existing ? "Use it" : "Move")) Folder_Start_(folder_.target, folder_.use_existing);
                ImGui::SameLine();
                if (ImGui::Button("Cancel")) folder_.stage = FOLDER_IDLE;
                break;
            case FOLDER_COPYING: {
                const uint64_t total = folder_.total_bytes;
                const uint64_t done = folder_.done_bytes;
                ImGui::Text("Moving your files to %s ...", folder_.target.c_str());
                ImGui::ProgressBar(total != 0 ? (float)((double)done / (double)total) : 0.0f, ImVec2(-FLT_MIN, 0.0f), (std::to_string(done / (1024 * 1024)) + " of " + std::to_string(total / (1024 * 1024)) + " MB").c_str());
                break;
            }
            case FOLDER_DONE: {
                ImGui::Text("Your files are now kept in %s", folder_.target.c_str());
                {
                    std::lock_guard<std::mutex> lock(folder_.mutex);
                    if (!folder_.note.empty()) ImGui::TextUnformatted(folder_.note.c_str());
                }
                ImGui::TextUnformatted("The launcher closes now. Start it again to carry on.");
                if (ImGui::Button("Close the launcher")) quit_ = true;
                break;
            }
        }
        ImGui::PopTextWrapPos();
        ImGui::EndPopup();
    }
} // namespace launcher
