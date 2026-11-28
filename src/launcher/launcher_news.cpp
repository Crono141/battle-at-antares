#include "pch.h"

// What's New (owner 2026-11-28): a release's notes, shown
// - before Update installs it (Update now / Later): the notes of GitHub's release, as its page shows
//   them;
// - once on this release's first start (Close): its WHATS-NEW.md, shipped beside version.txt, or
//   when that is missing (the Mac disk image) this release's notes from GitHub.
// launcher.json's "whats_new_seen" names the release last shown, so neither shows twice; Update
// now marks the new release seen, as the player has just read its notes.

#include <filesystem>
#include <fstream>
#include <sstream>

#include "antares/hd_packs.h"
#include "antares/updates.h"
#include "antares/utf8_files.h"
#include "launcher/launcher_app.h"
#include "launcher/launcher_chrome.h"

namespace launcher {
    namespace up = antares::updates;

    void c_launcher::News_Begin_() {
        const std::string& installed = update_.installed;
        if (installed.empty() || installed == seen_version_) return; // a development build, or shown
        std::ifstream file(antares::utf8::Path(game_dir_ + up::WHATS_NEW_FILE), std::ios::binary);
        if (file) {
            std::stringstream text;
            text << file.rdbuf();
            Open_News_(installed, text.str(), "", false);
            return;
        }
        // Not shipped with this copy: GitHub's notes of this release, if it answers.
        news_.worker = std::thread([this, installed]() {
            std::string text, error, notes;
            up::s_release release;
            const char* override_url = SDL_getenv("ANTARES_NEWS_URL"); // tests: a local release
            const std::string url = override_url != nullptr && override_url[0] != '\0' ? override_url : std::string(up::RELEASE_TAG_API_URL) + installed;
            if (antares::hd_packs::Fetch_Text(url, &text, &error) && up::Parse_Release(text, &release, &error)) {
                notes = release.notes;
            } else {
                SDL_Log("launcher: no notes for %s: %s", installed.c_str(), error.c_str());
            }
            std::lock_guard<std::mutex> lock(news_.mutex);
            news_.fetched_notes = notes;
            news_.fetched = true;
        });
    }

    void c_launcher::News_Poll_() {
        if (news_auto_ && !news_.open) {
            std::lock_guard<std::mutex> lock(update_.mutex);
            if (update_.available) {
                news_auto_ = false;
                Open_News_(update_.release.version, update_.release.notes, update_.release.page_url, true);
            }
        }
        std::string notes;
        {
            std::lock_guard<std::mutex> lock(news_.mutex);
            if (!news_.fetched) return;
            news_.fetched = false;
            notes.swap(news_.fetched_notes);
        }
        if (news_.worker.joinable()) news_.worker.join();
        if (!notes.empty() && !news_.open) Open_News_(update_.installed, notes, "", false);
    }

    void c_launcher::News_Stop_() {
        if (news_.worker.joinable()) news_.worker.join();
    }

    void c_launcher::Open_News_(const std::string& version, const std::string& notes, const std::string& page_url, bool for_update) {
        news_.version = version;
        news_.page_url = page_url;
        news_.blocks = up::Note_Blocks(notes);
        news_.for_update = for_update;
        news_.open = true;
    }

    void c_launcher::Draw_News_() {
        if (!news_.open) return;
        const std::string title = "What's new in " + news_.version + "###whats-new";
        ImGui::OpenPopup(title.c_str());
        const ImGuiViewport* viewport = ImGui::GetMainViewport();
        ImGui::SetNextWindowPos(viewport->GetCenter(), ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
        const float em = ImGui::GetFontSize();
        ImGui::SetNextWindowSize(ImVec2(std::min(em * 44.0f, viewport->WorkSize.x * 0.92f), std::min(em * 32.0f, viewport->WorkSize.y * 0.9f)), ImGuiCond_Appearing);
        if (!ImGui::BeginPopupModal(title.c_str(), nullptr, ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse)) return;
        const float buttons = ImGui::GetFrameHeightWithSpacing() + ImGui::GetStyle().ItemSpacing.y;
        ImGui::BeginChild("notes", ImVec2(0.0f, -buttons), ImGuiChildFlags_None);
        ImGui::PushTextWrapPos(0.0f);
        bool first = true;
        for (const up::s_note_block& block : news_.blocks) {
            switch (block.kind) {
                case up::NOTE_TITLE:
                    if (chrome::Ready()) ImGui::PushFont(chrome::Title_Font(), 20.0f);
                    ImGui::TextColored(chrome::GOLD, "%s", block.text.c_str());
                    if (chrome::Ready()) ImGui::PopFont();
                    break;
                case up::NOTE_HEADING:
                    if (!first) ImGui::Spacing();
                    if (chrome::Ready()) ImGui::PushFont(chrome::Bold_Font(), 0.0f);
                    ImGui::TextColored(chrome::AMBER, "%s", block.text.c_str());
                    if (chrome::Ready()) ImGui::PopFont();
                    break;
                case up::NOTE_BULLET:
                    ImGui::Bullet();
                    ImGui::TextWrapped("%s", block.text.c_str());
                    break;
                case up::NOTE_ROW: // a table row: its first cell, then the rest
                    if (!block.cells.empty()) {
                        ImGui::Bullet();
                        std::string rest;
                        for (size_t i = 1; i < block.cells.size(); ++i) rest += (rest.empty() ? "" : "  ") + block.cells[i];
                        ImGui::TextWrapped("%s%s%s", block.cells[0].c_str(), rest.empty() ? "" : ": ", rest.c_str());
                    }
                    break;
                case up::NOTE_PARAGRAPH:
                    ImGui::TextWrapped("%s", block.text.c_str());
                    break;
            }
            first = false;
        }
        ImGui::PopTextWrapPos();
        ImGui::EndChild();
        ImGui::Separator();
        auto close = [this]() {
            seen_version_ = news_.version;
            Save_Settings_();
            news_.open = false;
            ImGui::CloseCurrentPopup();
        };
        if (news_.for_update) {
            if (ImGui::Button("Update now")) {
                update_.start_requested = true; // started by Update_Poll_
                close();                         // the new release's notes are read: not again on its first start
            }
            ImGui::SameLine();
            if (ImGui::Button("Later")) {
                news_.open = false; // not seen: Update shows them again
                ImGui::CloseCurrentPopup();
            }
        } else if (ImGui::Button("Close")) {
            // Closing the notes of a release not installed yet (What's new beside Release page)
            // mustn't mark it seen: its first start shows them.
            if (news_.version == update_.installed) {
                close();
            } else {
                news_.open = false;
                ImGui::CloseCurrentPopup();
            }
        }
        if (!news_.page_url.empty()) {
            ImGui::SameLine();
            if (ImGui::Button("Release page")) (void)SDL_OpenURL(news_.page_url.c_str());
        }
        ImGui::EndPopup();
    }
} // namespace launcher
