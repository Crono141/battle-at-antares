#pragma once

#include <cstdint>
#include <functional>
#include <string>

// Battle at Antares product identity. The product version is what players see (title, README,
// releases). It is separate from orion2re::ENGINE_VERSION in version.h, which is the mod API
// version that packages check with `requires.engine`; that stays at Redone's 2.x so Redone mods
// keep loading. Antares-only packages add `requires.antares`, checked against PRODUCT_VERSION.
namespace antares {
    inline constexpr char PRODUCT_NAME[] = "Battle at Antares";
    inline constexpr uint32_t PRODUCT_VERSION_MAJOR = 1;
    inline constexpr uint32_t PRODUCT_VERSION_MINOR = 0;
    inline constexpr uint32_t PRODUCT_VERSION_PATCH = 0;
    inline constexpr char PRODUCT_VERSION[] = "1.0.0";
    /** Shown on the main menu where the original prints "Version 2.00". */
    inline constexpr char PRODUCT_VERSION_LABEL[] = "Antares 1.0.0";
    /** The network build string (D31): the router, the setup packets and the Lua network identity
     *  compare it, so Antares refuses Redone clients and other Antares versions at join. It was
     *  Redone's GAME_BUILD_DATE. Changes with every release, since rules can change between them. */
    inline constexpr const char* NETWORK_BUILD = PRODUCT_VERSION_LABEL;

    inline constexpr char CONFIG_FILE[] = "antares.cfg";
    /** The online router data/antares.cfg ships with (1.0: the community router Redone's default
     *  config uses); the launcher appends it once to a player's own antares.cfg that has none. */
    inline constexpr char DEFAULT_ROUTER[] = "209.38.39.19";
    /** Read on first run when antares.cfg doesn't exist yet. */
    inline constexpr char LEGACY_CONFIG_FILE[] = "orion2re.cfg";

    /** Picks the startup config: an explicit -config path as given, otherwise antares.cfg, or
     *  orion2re.cfg when only that one exists. */
    std::string Resolve_Startup_Config_Path(const std::string& requested, bool selected, const std::function<bool(const char*)>& file_exists);

    // The game folder (Redone cd117a3 uses the executable's folder). Hosted (the Godot build), the
    // executable is the host's, which has already changed into the game folder: keep that.
    bool Set_Game_Directory(std::string* directory, std::string* error);

    /** The folder that decides portable or user folder (WP5.9): the executable's, or hosted the
     *  host's game folder (its working directory), since a macOS app's executable sits deeper. */
    std::string Install_Directory();

    /** Reads ANTARES_<name>, falling back to the legacy ORION2RE_<name> for one release. */
    const char* Get_Env(const char* name);
} // namespace antares
