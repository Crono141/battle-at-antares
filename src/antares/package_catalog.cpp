#include "pch.h"

#include "antares/package_catalog.h"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <filesystem>
#include <map>
#include <set>

#include "antares/packages.h"
#include "config/config_loader.h"
#include "game/vfs.h"
#include "game/vfs_detail.h"
#include "antares/utf8_files.h"

namespace antares {
    namespace {
        // A file inside a package folder or zip, by its '/'-separated path.
        bool Read_Package_File_(const std::string& source_path, bool archive, const char* relative, std::string* bytes) {
            if (!archive) {
                size_t size = 0;
                void* data = SDL_LoadFile((source_path + relative).c_str(), &size);
                if (data == nullptr) {
                    return false;
                }
                bytes->assign(static_cast<const char*>(data), size);
                SDL_free(data);
                return true;
            }
            mz_zip_archive zip{};
            if (!mz_zip_reader_init_file(&zip, source_path.c_str(), 0)) {
                return false;
            }
            size_t size = 0;
            void* data = mz_zip_reader_extract_file_to_heap(&zip, relative, &size, 0);
            mz_zip_reader_end(&zip);
            if (data == nullptr) {
                return false;
            }
            bytes->assign(static_cast<const char*>(data), size);
            mz_free(data);
            return true;
        }

        bool Has_Package_File_(const std::string& source_path, bool archive, const char* relative) {
            if (!archive) {
                std::error_code error;
                return std::filesystem::is_regular_file(antares::utf8::Path(source_path + relative), error);
            }
            mz_zip_archive zip{};
            if (!mz_zip_reader_init_file(&zip, source_path.c_str(), 0)) {
                return false;
            }
            const bool found = mz_zip_reader_locate_file(&zip, relative, nullptr, 0) >= 0;
            mz_zip_reader_end(&zip);
            return found;
        }

        // godot/*.pck or godot/*.zip, the files the Godot build loads as resource packs (native.cpp).
        bool Is_Godot_Pack_Path_(std::string path) {
            for (char& character : path) {
                character = static_cast<char>(std::tolower(static_cast<unsigned char>(character)));
            }
            const auto ends_with = [&](const char* suffix) {
                const size_t length = std::strlen(suffix);
                return path.size() > length && path.compare(path.size() - length, length, suffix) == 0;
            };
            return path.rfind("godot/", 0) == 0 && path.find('/', 6) == std::string::npos && (ends_with(".pck") || ends_with(".zip"));
        }

        bool Has_Godot_Pack_(const std::string& source_path, bool archive) {
            if (!archive) {
                std::error_code error;
                for (std::filesystem::directory_iterator entry(antares::utf8::Path(source_path + "godot"), error), end; !error && entry != end; entry.increment(error)) {
                    if (entry->is_regular_file(error) && Is_Godot_Pack_Path_("godot/" + antares::utf8::Text(entry->path().filename()))) {
                        return true;
                    }
                }
                return false;
            }
            mz_zip_archive zip{};
            if (!mz_zip_reader_init_file(&zip, source_path.c_str(), 0)) {
                return false;
            }
            bool found = false;
            const mz_uint count = mz_zip_reader_get_num_files(&zip);
            for (mz_uint index = 0; !found && index < count; ++index) {
                char name[512];
                mz_zip_reader_get_filename(&zip, index, name, sizeof(name));
                found = Is_Godot_Pack_Path_(name);
            }
            mz_zip_reader_end(&zip);
            return found;
        }

        // A Godot zip's file names (a .pck can't be listed: none).
        void Zip_Names_(mz_zip_archive* zip, std::vector<std::string>* names) {
            const mz_uint count = mz_zip_reader_get_num_files(zip);
            for (mz_uint index = 0; index < count; ++index) {
                char name[512];
                mz_zip_reader_get_filename(zip, index, name, sizeof(name));
                names->push_back(name);
            }
        }

        // The file names in a package's godot/*.zip packs, also inside a zipped package.
        std::vector<std::string> Godot_Zip_Names_(const std::string& source_path, bool archive) {
            std::vector<std::string> names;
            if (!archive) {
                std::error_code error;
                for (std::filesystem::directory_iterator entry(antares::utf8::Path(source_path + "godot"), error), end; !error && entry != end; entry.increment(error)) {
                    const std::string file = antares::utf8::Text(entry->path());
                    if (!entry->is_regular_file(error) || file.size() < 4 || file.compare(file.size() - 4, 4, ".zip") != 0) {
                        continue;
                    }
                    mz_zip_archive zip{};
                    if (mz_zip_reader_init_file(&zip, file.c_str(), 0)) {
                        Zip_Names_(&zip, &names);
                        mz_zip_reader_end(&zip);
                    }
                }
            } else {
                mz_zip_archive outer{};
                if (!mz_zip_reader_init_file(&outer, source_path.c_str(), 0)) {
                    return names;
                }
                const mz_uint count = mz_zip_reader_get_num_files(&outer);
                for (mz_uint index = 0; index < count; ++index) {
                    char name[512];
                    mz_zip_reader_get_filename(&outer, index, name, sizeof(name));
                    std::string lower = name;
                    for (char& c : lower) {
                        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
                    }
                    if (!Is_Godot_Pack_Path_(lower) || lower.compare(lower.size() - 4, 4, ".zip") != 0) {
                        continue;
                    }
                    size_t size = 0;
                    void* data = mz_zip_reader_extract_to_heap(&outer, index, &size, 0);
                    if (data == nullptr) {
                        continue;
                    }
                    mz_zip_archive inner{};
                    if (mz_zip_reader_init_mem(&inner, data, size, 0)) {
                        Zip_Names_(&inner, &names);
                        mz_zip_reader_end(&inner);
                    }
                    mz_free(data);
                }
                mz_zip_reader_end(&outer);
            }
            return names;
        }

        // Whether a Godot zip holds packages/<id>/<file> for some id.
        bool Holds_Package_File_(const std::vector<std::string>& names, const char* file) {
            const std::string suffix = std::string("/") + file;
            for (const std::string& name : names) {
                if (name.rfind("packages/", 0) == 0 && name.size() >= suffix.size() &&
                    name.compare(name.size() - suffix.size(), suffix.size(), suffix) == 0) {
                    return true;
                }
            }
            return false;
        }

        // D27: a theme package's Godot zip holds packages/<id>/theme.gd and no frontend.tscn (a UI
        // package's holds frontend.tscn). WP6.12: a pastime package's holds pastimes.gd (and
        // neither of the others).
        bool Is_Godot_Theme_(const std::vector<std::string>& names) {
            return Holds_Package_File_(names, "theme.gd") && !Holds_Package_File_(names, "frontend.tscn");
        }

        bool Is_Godot_Pastime_(const std::vector<std::string>& names) {
            return Holds_Package_File_(names, "pastimes.gd") && !Holds_Package_File_(names, "frontend.tscn") &&
                !Holds_Package_File_(names, "theme.gd");
        }

        void Describe_(s_package_info* package) {
            std::string text;
            if (!Read_Package_File_(package->source_path, package->archive, "mod.json5", &text)) {
                package->error = "mods/" + package->id + "/mod.json5: mod manifest not found";
                return;
            }
            config::s_cfg_diagnostic diagnostic;
            if (!config::Parse_Mod_Manifest(package->id, text, &package->manifest, &diagnostic)) {
                package->error = diagnostic.message.empty() ? "mods/" + package->id + "/mod.json5: invalid package ID" : Format_Diagnostic(diagnostic);
                return;
            }
            package->valid = true;
            package->art_only = Is_Art_Only_Package(package->id);
            // The game turns HD drawing on when an enabled package has an art pack (render.cpp).
            for (const char* marker : {"data/art/pack.json", "data/hd/pack.json", "data/art/index.json", "data/hd/index.json"}) {
                package->hd_art = package->hd_art || Has_Package_File_(package->source_path, package->archive, marker);
            }
            package->godot_ui = Has_Godot_Pack_(package->source_path, package->archive);
            if (package->godot_ui) {
                const std::vector<std::string> names = Godot_Zip_Names_(package->source_path, package->archive);
                package->godot_theme = Is_Godot_Theme_(names);
                package->godot_pastime = Is_Godot_Pastime_(names);
            }
            Read_Package_File_(package->source_path, package->archive, "README.md", &package->readme);
        }
    } // namespace

    std::vector<s_package_file> Read_Mounted_Package_Files(const char* relative) {
        std::vector<s_package_file> files;
        const std::string path = relative;
        const size_t slash = path.find_last_of('/');
        for (const vfs::s_package_source& source : vfs::Package_Sources()) {
            s_package_file file;
            if (!Read_Package_File_(source.source_path, source.is_archive, relative, &file.bytes)) {
                continue;
            }
            file.package_id = source.package_id;
            if (!source.is_archive) {
                file.disk_directory = source.source_path + (slash == std::string::npos ? std::string() : path.substr(0, slash));
                while (!file.disk_directory.empty() && (file.disk_directory.back() == '/' || file.disk_directory.back() == '\\')) {
                    file.disk_directory.pop_back();
                }
            }
            files.push_back(std::move(file));
        }
        return files;
    }

    std::vector<s_package_info> Discover_Packages() {
        std::vector<s_package_info> packages;
        const vfs_detail::s_vfs_state& state = vfs_detail::g_vfs_state;
        if (!state.initialized) {
            return packages;
        }
        // The player's packages (installed builds, WP5.9) come first and win over a bundled one of
        // the same id, as in the game's VFS (vfs::Mount_Package).
        std::vector<std::pair<std::filesystem::path, bool>> roots;
        if (state.user_mods_path[0] != '\0') {
            roots.emplace_back(antares::utf8::Path(state.user_mods_path), true);
        }
        roots.emplace_back(antares::utf8::Path(state.base_path) / vfs_detail::VFS_MODS_PATH, false);
        std::map<std::string, s_package_info> found; // sorted by id
        for (const auto& [root, user] : roots) {
            std::map<std::string, s_package_info> in_root;
            std::error_code error;
            for (const std::filesystem::directory_entry& entry : std::filesystem::directory_iterator(root, error)) {
                const std::string name = antares::utf8::Text(entry.path().filename());
                if (name.empty() || name[0] == '.') {
                    continue;
                }
                std::error_code type_error;
                s_package_info package;
                package.user_folder = user;
                if (entry.is_directory(type_error)) {
                    package.id = name;
                    package.source_path = antares::utf8::Text(entry.path()) + "/";
                } else if (entry.is_regular_file(type_error) && name.size() > 4 &&
                    SDL_strcasecmp(name.c_str() + name.size() - 4, ".zip") == 0) {
                    package.id = name.substr(0, name.size() - 4);
                    package.source_path = antares::utf8::Text(entry.path());
                    package.archive = true;
                } else {
                    continue;
                }
                const auto existing = in_root.find(package.id);
                if (existing != in_root.end()) {
                    existing->second.valid = false;
                    existing->second.error = "package '" + package.id + "' has both directory and ZIP forms";
                    continue;
                }
                in_root.emplace(package.id, std::move(package));
            }
            for (auto& [id, package] : in_root) {
                found.emplace(id, std::move(package)); // a user package already there stays
            }
        }
        for (auto& [id, package] : found) {
            if (package.error.empty()) {
                Describe_(&package);
            }
            packages.push_back(std::move(package));
        }
        return packages;
    }

    s_config_check Check_Config(const std::string& entry_path) {
        s_config_check check;
        config::s_cfg_diagnostic diagnostic;
        auto effective = std::make_shared<config::s_effective_config>();
        check.ok = config::Check_Config_File(entry_path.c_str(), "base_game", &check.package_order, &diagnostic, effective.get());
        if (check.ok) {
            check.effective = std::move(effective);
        }
        if (!check.ok) {
            check.error = Format_Diagnostic(diagnostic);
            if (check.error.empty()) {
                check.error = entry_path + ": unable to load the configuration";
            }
        }
        return check;
    }

    s_config_check Check_Package(const std::string& package_id) {
        s_config_check check;
        config::s_cfg_diagnostic diagnostic;
        auto effective = std::make_shared<config::s_effective_config>();
        const std::string text = "enable " + package_id + ";\n";
        check.ok = config::Check_Config_Text("package preview", text, "base_game", &check.package_order, &diagnostic, effective.get());
        if (check.ok) {
            check.effective = std::move(effective);
        } else {
            check.error = Format_Diagnostic(diagnostic);
            if (check.error.empty()) check.error = "unable to load package " + package_id;
        }
        return check;
    }

    s_config_check Check_Save(const std::string& entry_path, const std::vector<config::s_mod_requirement>* required_mods, const config::s_config_state* state) {
        s_config_check check;
        config::s_cfg_diagnostic diagnostic;
        check.ok = config::Check_Save_Config_File(entry_path.c_str(), "base_game", required_mods, state, &check.package_order, &diagnostic);
        if (!check.ok) {
            check.error = Format_Diagnostic(diagnostic);
            if (check.error.empty()) {
                check.error = "unable to load the save's configuration";
            }
        }
        return check;
    }

    std::string Format_Diagnostic(const config::s_cfg_diagnostic& diagnostic) {
        const config::s_source_location& location = diagnostic.location;
        std::string text;
        if (!location.source.empty()) {
            text = location.source;
            if (location.offset > 0 || location.line > 1 || location.column > 1) {
                text += ":" + std::to_string(location.line) + ":" + std::to_string(location.column);
            }
            text += ": ";
        }
        return text + diagnostic.message;
    }
    namespace {
        const s_package_info* Find_Info_(const std::vector<s_package_info>& packages, const std::string& id) {
            for (const s_package_info& package : packages) {
                if (package.id == id) return package.valid ? &package : nullptr;
            }
            return nullptr;
        }

        // What the game loads for one enable line: the package and its dependencies, recursively
        // (Resolve_Package in config/mod_manager.cpp; optional ones only when installed).
        std::set<std::string> Loads_(const std::vector<s_package_info>& packages, const std::string& id) {
            std::set<std::string> loads;
            std::vector<std::string> pending = {id};
            while (!pending.empty()) {
                const std::string next = pending.back();
                pending.pop_back();
                if (!loads.insert(next).second) continue;
                const s_package_info* package = Find_Info_(packages, next);
                if (package == nullptr) continue;
                for (const config::s_mod_dependency& dependency : package->manifest.dependencies) pending.push_back(dependency.id);
                for (const config::s_mod_dependency& dependency : package->manifest.optional_dependencies) {
                    if (Find_Info_(packages, dependency.id) != nullptr) pending.push_back(dependency.id);
                }
            }
            return loads;
        }

        bool Declares_Conflict_(const std::vector<s_package_info>& packages, const std::string& id, const std::string& other) {
            const s_package_info* package = Find_Info_(packages, id);
            if (package == nullptr) return false;
            const std::vector<std::string>& conflicts = package->manifest.conflicts;
            return std::find(conflicts.begin(), conflicts.end(), other) != conflicts.end();
        }

        // The first conflict between what `left_id` and `right_id` load, as a reason for switching
        // off `right_id` ("mirror conflicts with mirror_hw", "needs mirror_hw, which conflicts
        // with mirror"), or "".
        std::string Conflict_(const std::vector<s_package_info>& packages, const std::string& left_id, const std::set<std::string>& left,
            const std::string& right_id, const std::set<std::string>& right) {
            for (const std::string& a : left) {
                for (const std::string& b : right) {
                    if (a == b || (!Declares_Conflict_(packages, a, b) && !Declares_Conflict_(packages, b, a))) continue;
                    std::string reason = b == right_id ? b : "needs " + b + ", which";
                    reason += " conflicts with " + a;
                    if (a != left_id) reason += " (needed by " + left_id + ")";
                    return reason;
                }
            }
            return {};
        }
    } // namespace

    const s_package_info* Find_Package(const std::vector<s_package_info>& packages, const std::string& id) {
        for (const s_package_info& package : packages) {
            if (package.id == id) return &package;
        }
        for (const s_package_info& package : packages) {
            const std::vector<std::string>& aliases = package.manifest.aliases;
            if (std::find(aliases.begin(), aliases.end(), id) != aliases.end()) return &package;
        }
        return nullptr;
    }

    std::vector<std::string> Canonical_Package_Ids(const std::vector<s_package_info>& packages, const std::vector<std::string>& ids) {
        std::vector<std::string> out;
        for (const std::string& id : ids) {
            const s_package_info* package = Find_Package(packages, id);
            const std::string& canonical = package != nullptr ? package->id : id;
            if (std::find(out.begin(), out.end(), canonical) == out.end()) out.push_back(canonical);
        }
        return out;
    }

    s_package_toggle Toggle_Package(const std::vector<s_package_info>& packages, const std::vector<std::string>& enabled, const std::string& package_id, bool on) {
        s_package_toggle result;
        const auto keep = [&](const std::string& id) { result.enabled.push_back(id); };
        if (on) {
            const std::set<std::string> loads = Loads_(packages, package_id);
            for (const std::string& id : enabled) {
                if (id == package_id) continue;
                const std::string conflict = Conflict_(packages, package_id, loads, id, Loads_(packages, id));
                if (conflict.empty() || loads.contains(id)) {
                    keep(id);
                } else {
                    result.removed.push_back(id);
                    result.reasons.push_back(conflict);
                }
            }
            keep(package_id);
        } else {
            for (const std::string& id : enabled) {
                if (id == package_id) continue;
                if (Loads_(packages, id).contains(package_id)) {
                    result.removed.push_back(id);
                    result.reasons.push_back(id + " needs " + package_id);
                } else {
                    keep(id);
                }
            }
        }
        return result;
    }
} // namespace antares
