#include "pch.h"
#include "antares/utf8_files.h"

#include "antares/combat_native.h"
#include "antares/beam_bench.h"

#include "antares/commands.h"
#include "antares/commands_internal.h"
#include "antares/identity.h"
#include "antares/native.h"
#include "antares/render/capture.h"
#include "antares/sprites.h"
#define STB_IMAGE_WRITE_STATIC // spike 3.9: a private copy for the capture dumps
#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STBIW_WINDOWS_UTF8 // file names are UTF-8 (WP5.15: non-ASCII Windows user names)
#include "stb_image_write.h"
#include "yyjson.h"

#include <atomic>
#include <map>

// WP3.9a: the battle as a native scene (combat_native.h). Everything here reads the battle globals
// the legacy screen reads, or applies an action through COMBAT1::Apply_Tactical_Action.

namespace antares::combat {
    bool Torpedo_On_Path(int16_t ship_idx, int16_t gx, int16_t gy); // below: the battle state's torpedo_squares

    using commands::s_out;

    namespace {
        // Where a battle ship's beam attack, beam defense and missile evasion come from, as
        // CMBTFIR2's Offensive_Combat_Bonus and Defensive_Combat_Bonus add them up now:
        // {stat, name, value} in `bonus_parts`. Left out when the parts don't give the values the
        // battle holds (they are refreshed as the ship moves).
        void Battle_Bonus_Parts(int16_t i, s_out scan) {
            const s_combat_data& ship = MOX::combat_data[i];
            struct s_part {
                const char* stat;
                std::string name;
                int16_t value;
                bool always = false; // shown at 0 too (the computer, the speed)
            };
            std::vector<s_part> parts;
            const int8_t owner = ship.owner;
            const std::string crew = commands::internal::Utf8(CMBTDRW1::Crew_Quality_String(ship.crew_quality), 60);
            const std::string race = owner >= 0 && owner < MAX_PLAYERS ?
                commands::internal::Utf8(MOX::player[owner].race_name, sizeof(MOX::player[owner].race_name)) + " race" : std::string("Race");

            const int16_t computer = CMBTFIR2::Computer_Bonus(i);
            parts.push_back({"attack", ship.computer_current_hits < 1 ? std::string("Computer (destroyed)") :
                commands::internal::Utf8(TECHDATA::computers[ship.computer_type].name, 40), computer, true});
            parts.push_back({"attack", crew, CMBTFIR2::Crew_Attack_Bonus(i)});
            parts.push_back({"attack", "Specials", CMBTFIR2::Ship_Specials_Offensive_Bonus(i)});
            parts.push_back({"attack", "Fleet (officers, specials)", CMBTFIR2::Fleet_Offensive_Bonus(owner)});
            if (owner < MAX_PLAYERS) {
                parts.push_back({"attack", race, (int16_t)MOX::player[owner].traits[TRAIT_SHIP_ATTACK]});
            }

            for (int16_t target_type = 0; target_type < 2; ++target_type) {
                const char* stat = target_type == 0 ? "defense" : "evasion";
                int16_t crew_bonus = CMBTFIR2::Crew_Defense_Bonus(i);
                if (target_type == 0) {
                    const int16_t speed = ship.current_speed;
                    parts.push_back({stat, speed == 0 ? std::string("Not moving") : "Speed " + std::to_string(speed) + " x 5",
                        (int16_t)(speed == 0 ? -20 : speed * 5), true});
                } else {
                    crew_bonus /= 2;
                }
                parts.push_back({stat, crew, crew_bonus});
                int16_t specials_base = 0;
                int16_t fleet_base = 0;
                int16_t specials = CMBTFIR2::Ship_Specials_Defensive_Bonus(i, target_type, &specials_base);
                int16_t fleet = CMBTFIR2::Fleet_Defensive_Bonus(owner, target_type, &fleet_base);
                if (fleet_base > specials_base) {
                    specials -= specials_base;
                } else {
                    fleet -= fleet_base;
                }
                parts.push_back({stat, "Specials", specials});
                parts.push_back({stat, "Fleet (officers, specials)", fleet});
                if ((ship.ship_idx != -1 || CMBTFIR2::satellite_racial_defense_bonus) && owner < MAX_PLAYERS) {
                    parts.push_back({stat, race, (int16_t)MOX::player[owner].traits[TRAIT_SHIP_DEFENSE]});
                }
            }

            int attack = 0, defense = 0, evasion = 0;
            for (const s_part& part : parts) {
                (part.stat[0] == 'a' ? attack : part.stat[0] == 'd' ? defense : evasion) += part.value;
            }
            if (attack != ship.tac_val_attack || defense != ship.tac_val_defense || evasion != ship.tac_val_evade) {
                return;
            }
            s_out list = scan.Add_List("bonus_parts");
            for (const s_part& part : parts) {
                if (part.value == 0 && !part.always) {
                    continue;
                }
                s_out item = list.Append_Object();
                item.Str("stat", part.stat);
                item.Str("name", part.name);
                item.Int("value", part.value);
            }
        }
    } // namespace

    namespace {
        bool s_active = false;
        int16_t s_star = -1;
        uint64_t s_last_frame_ms = 0;
        void Flush_Motion(); // WP3.9d, below

        // The legacy shield's outline layers (cmbtdrw1.cpp, Draw_Ship_To_Bitmap's switch on
        // (shield_arc_max + 19) / 10): 2, 4, 6, 8 or 10 layers, by the arc's maximum.
        int32_t Shield_Layers(const s_combat_data& ship) {
            if (ship.shield_type <= 0 || ship.shield_arc_max <= 0) {
                return 0;
            }
            int32_t value = (ship.shield_arc_max + 19) / 10;
            if (value > 10) {
                value = 10;
            }
            if (value < 1) {
                return 0;
            }
            return ((value - 1) / 2 + 1) * 2;
        }

        // The sprite the legacy screen draws for a combat ship (cmbtdrw1.cpp, Draw_Ship_To_Bitmap).
        void Ship_Sprite(const s_combat_data& ship, std::string* lbx, int32_t* entry) {
            const uint8_t previous_owner = ship.previous_owner;
            if (previous_owner < MAX_PLAYERS && ship.picture_num != 0x2C) {
                *lbx = "cmbtshp.lbx";
                *entry = MOX::player[previous_owner].color * 45 + ship.picture_num;
            } else {
                *lbx = "monster.lbx";
                *entry = ship.picture_num == 0x2C ? 25 : ship.picture_num;
                // Its colours: MONSTER.LBX entry owner + 5 (13-19, palettes at 0x20), which
                // COMBINIT::Load_Combat_Ship_Palette loads for a monster player. Without it the
                // picture took the attacker's colours at 0x20-0x3F when there's no HD art (sweep
                // 2026-11-25, after the owner's one-colour battle).
                const int32_t palette = (int32_t)ship.owner + 5;
                if (ship.owner >= MAX_PLAYERS && palette >= 13 && palette <= 19) {
                    *lbx += "@" + std::to_string(palette);
                }
            }
        }

        // The armour a ship starts with (Draw_Grey_Damage_Bars' total).
        int32_t Armor_Total(int16_t ship_idx) {
            const s_combat_data& ship = MOX::combat_data[ship_idx];
            int16_t hull_size = COMBINIT::Is_Combat_Satellite(&ship)
                ? COMBINIT::Combat_Satellite_Hull_Class(&ship)
                : ship.size_class;
            const int32_t hull_armor = TECHDATA::hull_data[hull_size].armor_hp;
            const int32_t percent = TECHDATA::armor[ship.armor_type].ships_bonus;
            int32_t total = hull_armor + (percent * hull_armor) / 100;
            if (COMBINIT::Does_Combat_Ship_Have_Special(ship_idx, SPECIAL_HEAVY_ARMOR) != 0) {
                total *= 3;
            }
            return total;
        }

        // A colony's ground defences still standing (missile base, ground batteries, stellar
        // converter, fighter garrison): each takes one ground defence's structure to destroy.
        int32_t Planet_Defences() {
            const int16_t bits = CMBTFIRE::Does_Combat_Planet_Have_Defenses();
            int32_t n = 0;
            for (int16_t b = bits; b != 0; b &= (int16_t)(b - 1)) {
                ++n;
            }
            return n;
        }
        int32_t s_planet_defences_at_start = -1; // the battle's first count (Begin)

        int32_t Ground_Defence_Pool() {
            const int16_t best = INITSHIP::Best_Armor(MOX::combat_data[0].owner);
            return CMBTFIRE::Ground_Defense_Structure(TECHDATA::armor[best].ships_bonus);
        }

        bool Colony_Planet(int16_t i) {
            return i == 0 && MOX::cmbt_colony_id != -1;
        }

        // A ship's structure pool's top. A colony's is all its ground defences together, as many as
        // it had when the battle began (owner 2026-11-24: the original's bar, one defence at a time,
        // filled again each time one fell, and read the colony hit count once none were left).
        int32_t Structure_Max(int16_t i) {
            const s_combat_data& ship = MOX::combat_data[i];
            if (Colony_Planet(i)) {
                const int32_t now = Planet_Defences();
                if (now > s_planet_defences_at_start) {
                    s_planet_defences_at_start = now; // never fewer than stand now
                }
                const int32_t count = s_planet_defences_at_start;
                return Ground_Defence_Pool() * (count > 0 ? count : 1);
            }
            return ship.structure_max;
        }

        // What is left of it: a colony's standing defences less the damage towards the next to fall
        // (structure_damage wraps as each falls), nothing once none stand.
        int32_t Structure_Now(int16_t i, int32_t structure_damage) {
            if (Colony_Planet(i)) {
                const int32_t standing = Planet_Defences();
                return standing > 0 ? Ground_Defence_Pool() * standing - structure_damage : 0;
            }
            return MOX::combat_data[i].structure_max - structure_damage;
        }

        bool In_Grid(int64_t x, int64_t y) {
            return x >= 0 && y >= 0 && x < MOX::combat_grid_width && y < MOX::combat_grid_height;
        }

        bool Ship_Alive(int64_t ship_idx) {
            return ship_idx >= 0 && ship_idx < MOX::combat_total_ship_count &&
                MOX::combat_data[ship_idx].unit_status == 0;
        }

        std::string Text_Message(int32_t id) {
            char buffer[80] = {};
            KEN::Ken_Get_Text_Message(id, buffer, sizeof(buffer));
            return commands::internal::Utf8(buffer, sizeof(buffer));
        }

        void Ship_Out(int16_t i, s_out item) {
            const s_combat_data& ship = MOX::combat_data[i];
            item.Int("i", i);
            item.Str("name", commands::internal::Utf8(ship.name, sizeof(ship.name)));
            item.Int("owner", ship.owner);
            item.Int("color", ship.owner >= 0 && ship.owner < MAX_PLAYERS ? MOX::player[ship.owner].color : -1);
            item.Int("x", ship.x);
            item.Int("y", ship.y);
            item.Int("facing", ship.facing_dir);
            item.Int("size", ship.size_class);
            item.Int("status", ship.unit_status);
            item.Bool("planet", i == 0 && MOX::cmbt_colony_id != -1);
            item.Bool("retreating", ship.is_retreating != 0);
            item.Int("special_status", ship.special_status_flag);
            item.Bool("stasis", CMBTMOV1::Ship_Is_In_Stasis(i) != 0);
            item.Int("moves", ship.movement_left);
            item.Int("speed", ship.current_speed);
            item.Int("flags", ship.combat_status_flags);
            // The centre in combat pixels (square * 20 + Ship_Center_Offsets), as the legacy screen draws it.
            int16_t off_x = 0;
            int16_t off_y = 0;
            COMBINIT::Ship_Center_Offsets(i, &off_x, &off_y);
            item.Int("cx", ship.x * 20 + off_x);
            item.Int("cy", ship.y * 20 + off_y);
            std::string lbx;
            int32_t entry = 0;
            Ship_Sprite(ship, &lbx, &entry);
            if (i == 0 && MOX::cmbt_colony_id != -1) {
                // The colony's planet (Load_Combat_Colony_Picture).
                const s_planet_data& planet = MOX::planet[MOX::colony[MOX::cmbt_colony_id].planet];
                lbx = "cmbtplnt.lbx";
                entry = planet.size + planet.climate * 6;
            }
            s_out sprite = item.Add_Object("sprite");
            sprite.Str("lbx", lbx);
            sprite.Int("entry", entry);

            s_out shield = item.Add_Object("shield");
            shield.Int("type", ship.shield_type);
            shield.Int("max", ship.shield_arc_max);
            shield.Int("layers", ship.shield_current_hits > 0 ? Shield_Layers(ship) : 0);
            s_out arcs = shield.Add_List("arcs");
            for (int a = 0; a < 4; ++a) {
                arcs.Append_Int(ship.shield_arc_current[a]);
            }

            s_out armor = item.Add_Object("armor");
            armor.Int("now", ship.armor_remaining);
            armor.Int("max", Armor_Total(i));
            const int32_t structure_max = Structure_Max(i);
            s_out structure = item.Add_Object("structure");
            structure.Int("now", Structure_Now(i, ship.structure_damage));
            structure.Int("max", structure_max);
            s_out systems = item.Add_Object("systems");
            systems.Int("now", CMBTFIR2::Total_Internal_Space(i));
            systems.Int("max", CMBTFIR2::Max_Total_Internal_Space(i));
            systems.Int("drive", ship.drive_current_hits);
            systems.Int("drive_max", ship.drive_max_hits);
            systems.Int("computer", ship.computer_current_hits);
            systems.Int("computer_max", ship.computer_max_hits);
            systems.Int("shield", ship.shield_current_hits);
            systems.Int("shield_max", ship.shield_max_hits);

            s_out weapons = item.Add_List("weapons");
            for (int w = 0; w < 8; ++w) {
                const s_combat_weapon_slot& slot = ship.weapons[w];
                if (slot.weapon_id <= 0 && slot.count == 0) {
                    continue;
                }
                s_out weapon = weapons.Append_Object();
                weapon.Int("slot", w);
                weapon.Int("weapon", slot.weapon_id);
                weapon.Str("name", commands::internal::Utf8(TECHDATA::weapons[slot.weapon_id].name, 40));
                weapon.Int("count", slot.count);
                weapon.Int("arc", slot.arc);
                weapon.Int("ammo", slot.ammo);
                weapon.Int("active", slot.active);
                weapon.Int("shots_left", slot.shots_left);
                weapon.Int("help", TECHDATA::weapons[slot.weapon_id].tech_app_id); // right-click help (HELP.LBX)
                weapon.Int("damage_min", TECHDATA::weapons[slot.weapon_id].min_damage);
                weapon.Int("damage_max", TECHDATA::weapons[slot.weapon_id].max_damage);
                // Its modifications, as the original's Scan lists them (Combat_Draw_View_Ship: each bit
                // of the slot's specials, by the modification's short tag, its name_plural).
                s_out mods = weapon.Add_List("mods");
                for (int m = 1; m < WEAPON_MOD_COUNT; ++m) {
                    if ((slot.specials >> m) & 1) {
                        s_out mod = mods.Append_Object();
                        mod.Int("id", m);
                        mod.Str("name", commands::internal::Utf8(TECHDATA::weapon_modifications[m].name_plural, 40));
                    }
                }
                // Can still fire this turn (the legacy weapon list's lit lines: on, shots left).
                weapon.Bool("ready", COMBAT1::Weapon_Is_On(i, (int16_t)w));
                // Spent this turn, as the original's weapon list greys it (cmbtdrw1_hud.cpp): no shots
                // left, a launcher without ammo, a torpedo loading (owner 2026-11-22: fired weapons
                // still showed ready).
                const uint8_t kind = TECHDATA::weapons[slot.weapon_id].type;
                const bool empty = (kind == WEAPON_TYPE_MISSILE || kind == WEAPON_TYPE_BOMB || kind == WEAPON_TYPE_FIGHTER) && slot.ammo == 0;
                const bool recharging = kind == WEAPON_TYPE_TORPEDO && slot.ammo > 0; // ammo: turns until it can fire
                const bool fired = slot.shots_left == 0 && slot.status != 1;
                weapon.Bool("spent", empty || recharging || fired);
                // Which of those: out of ammo for the battle, a torpedo reloading, or its shots used this turn.
                weapon.Str("spent_kind", empty ? "empty" : recharging ? "recharging" : fired ? "fired" : "");
                // Charged (Hyper-X Capacitors, Fast Missile Racks: from the battle's start, or after a turn
                // without firing): a second volley after this one (combat_firing.cpp refills its shots).
                weapon.Bool("charged", slot.status == 1);
            }
            // Ships that cannot carry marines (not warships) hold 255 (combat_lifecycle: -1).
            item.Int("marines", ship.marine_count == UINT8_MAX ? -1 : ship.marine_count);
            item.Int("crew", ship.crew_quality);
            // Lasting looks (CMBTDRW1::Draw_Ship, Full_Draw_Combat_Screen): webbed, in a black hole
            // (its vortex's second half when black_hole_flag != 1), an absorber's charge, the ship a
            // tractor holds (combat graphics, owner 2026-11-22).
            item.Bool("webbed", ship.plasma_web_damage > 0);
            item.Bool("black_hole", CMBTMOV1::Ship_In_Black_Hole(i));
            item.Int("black_hole_flag", ship.black_hole_flag);
            item.Bool("absorbing", ship.reflected_damage_pool > 0);
            item.Int("tractor", ship.special_cooldown == COMBAT_SHIP_NONE ? -1 : (int)ship.special_cooldown);

            // The Scan view's facts (CMBTDRW1::Combat_Draw_View_Ship): parts, combat values, crew,
            // officer, specials (owner 2026-11-21: Scan in the order ring, as the original's).
            // Not for other empires' ships under a rule without scanning (combat disable_scan: the
            // original has no Scan button then, combat1.cpp); the player's own keep theirs, which
            // the bridge card shows.
            if (COMBAT1::disable_scan != 0 && ship.owner != MOX::PLAYER_NUM) {
                return;
            }
            using commands::internal::Utf8;
            s_out scan = item.Add_Object("scan");
            const bool planet = i == 0 && MOX::cmbt_colony_id != -1;
            if (planet && ship.owner != 8) {
                // The colony as the original's planet view lists it (CMBTDRW1::Combat_Draw_View_Ship):
                // its defences still standing (each goes when destroyed: CMBTFIRE::Destroy_Colony_Defense),
                // population, troops and tanks (owner 2026-11-23: not shown in the native battle).
                const s_colony& colony = MOX::colony[MOX::cmbt_colony_id];
                s_out colony_out = scan.Add_Object("colony");
                char label[80];
                KEN::Ken_Get_Text_Message(0, label, sizeof(label));
                colony_out.Str("pop_label", Utf8(label, sizeof(label)));
                colony_out.Int("pop", colony.n_pops);
                KEN::Ken_Get_Text_Message(1, label, sizeof(label));
                colony_out.Str("troops_label", Utf8(label, sizeof(label)));
                colony_out.Int("troops", colony.military[1]);
                KEN::Ken_Get_Text_Message(2, label, sizeof(label));
                colony_out.Str("tanks_label", Utf8(label, sizeof(label)));
                colony_out.Int("tanks", colony.military[0]);
                s_out defences = colony_out.Add_List("defences");
                for (const int16_t building : {BUILDING_MISSILE_BASE, BUILDING_GROUND_BATTERIES, BUILDING_FIGHTER_GARRISON, BUILDING_STELLAR_CONVERTER}) {
                    if (colony.buildings[building] != 0) {
                        s_out d = defences.Append_Object();
                        d.Str("name", Utf8(TECHDATA::buildings[building].name, 40));
                        d.Int("help", TECHDATA::buildings[building].tech_app);
                    }
                }
            }
            if (!planet) {
                scan.Str("hull", Utf8(TECHDATA::hull_data[SDL_clamp((int)ship.size_class, 0, 5)].name, 40));
                scan.Str("drive", Utf8(TECHDATA::drives[ship.ftl_type].name, 40));
                scan.Int("speed", ship.combat_speed_base);
                scan.Str("crew", Utf8(CMBTDRW1::Crew_Quality_String(ship.crew_quality), 60));
                scan.Int("parsecs", TECHDATA::drives[ship.ftl_type].warp_speed);
                scan.Str("structure_name", commands::internal::Structure_Name(
                    struct_::Test_Bit_Field(const_cast<uint8_t*>(ship.special_device_flags), SPECIAL_REINFORCED_HULL) != 0));
                // What a hit loses to the shield now (CMBTFIRE's rule): nothing with the generator
                // out, or in a nebula without Hard Shields.
                const bool hard = COMBINIT::Does_Combat_Ship_Have_Special(i, SPECIAL_HARD_SHIELDS) != 0;
                const bool up = ship.shield_type > 0 && ship.shield_current_hits > 0 && (MOX::in_nebula_flag == 0 || hard);
                scan.Int("shield_blocked", up ? commands::internal::Ship_Shield_Blocked(ship.shield_type, hard) : 0);
                if (ship.marine_count != UINT8_MAX) {
                    // The marines it came in with: the hull's, doubled by Troop Pods (combat_lifecycle).
                    int marines_max = TECHDATA::hull_data[SDL_clamp((int)ship.size_class, 0, 5)].marines;
                    if (struct_::Test_Bit_Field(const_cast<uint8_t*>(ship.special_device_flags), SPECIAL_TROOP_PODS)) {
                        marines_max *= 2;
                    }
                    scan.Int("marines_max", SDL_max(marines_max, (int)ship.marine_count));
                }
            }
            scan.Str("shield", Utf8(TECHDATA::shields[ship.shield_type].name, 40));
            scan.Str("computer", Utf8(TECHDATA::computers[ship.computer_type].name, 40));
            scan.Str("armor", Utf8(TECHDATA::armor[ship.armor_type].name, 40));
            // Each part's help record (the right click, as the design panel's).
            s_out help = scan.Add_Object("help");
            help.Int("shield", TECHDATA::shields[ship.shield_type].tech_app_id);
            help.Int("computer", TECHDATA::computers[ship.computer_type].tech_app_id);
            help.Int("armor", TECHDATA::armor[ship.armor_type].tech_app_id);
            if (!planet) {
                help.Int("drive", TECHDATA::drives[ship.ftl_type].tech_app_id);
            }
            scan.Int("attack", ship.tac_val_attack);
            scan.Int("defense", ship.tac_val_defense);
            scan.Int("evade", ship.tac_val_evade);
            Battle_Bonus_Parts(i, scan);
            // What its side's missiles take off a target's evasion (CMBTMIS: the best scanner the
            // empire has; monsters fire as with a Neutron Scanner).
            int16_t scanner = TECH_APP_NEUTRON_SCANNER;
            int missile_attack = CMBTMIS::missile_defense.neutron_scanner;
            if (ship.owner >= 0 && ship.owner < MAX_PLAYERS) {
                const auto& apps = MOX::player[ship.owner].tech_applications;
                scanner = -1;
                missile_attack = 0;
                if (apps[TECH_APP_SENSORS] == TECH_RESEARCH_STATUS_RESEARCHED) {
                    scanner = TECH_APP_SENSORS;
                    missile_attack = CMBTMIS::missile_defense.sensors;
                } else if (apps[TECH_APP_NEUTRON_SCANNER] == TECH_RESEARCH_STATUS_RESEARCHED) {
                    scanner = TECH_APP_NEUTRON_SCANNER;
                    missile_attack = CMBTMIS::missile_defense.neutron_scanner;
                } else if (apps[TECH_APP_TACHYON_SCANNER] == TECH_RESEARCH_STATUS_RESEARCHED) {
                    scanner = TECH_APP_TACHYON_SCANNER;
                    missile_attack = CMBTMIS::missile_defense.tachyon_scanner;
                }
            }
            scan.Int("missile_attack", missile_attack);
            if (scanner >= 0) {
                scan.Str("scanner", Utf8(TECH::Technology_Applications_Name(scanner, ship.owner < MAX_PLAYERS ? ship.owner : MOX::PLAYER_NUM), 64));
            }
            scan.Str("attack_label", Utf8(HAROLD::H_Message(0x99), 40));
            scan.Str("defense_label", Utf8(HAROLD::H_Message(0x9A), 40));
            if (ship.officer_idx >= 0) {
                scan.Str("officer", Utf8(OFFICER::Leader_Name(ship.officer_idx, 1), 80));
            }
            s_out specials = scan.Add_List("specials");
            for (int k = 0; k < 39; ++k) {
                if (struct_::Test_Bit_Field(const_cast<uint8_t*>(ship.special_device_flags), k)) {
                    s_out special = specials.Append_Object();
                    special.Str("name", Utf8(TECHDATA::specials[k].name, 60));
                    special.Bool("damaged", struct_::Test_Bit_Field(const_cast<uint8_t*>(ship.special_device_damage_flags), k) != 0);
                    special.Int("help", TECHDATA::specials[k].tech_app_id);
                }
            }
        }
    } // namespace

    bool Active() {
        return s_active;
    }

    namespace {
        std::atomic<bool> s_auto_off{false};
    }

    void Request_Auto_Off() {
        s_auto_off = true;
    }

    bool Take_Auto_Off() {
        return s_auto_off.exchange(false);
    }

    namespace {
        std::atomic<int> s_speed_request{-1};

        void Apply_Speed_Request() {
            const int want = s_speed_request.exchange(-1);
            if (want >= 0) {
                MOX::speedx2_flag = (uint8_t)want;
                MOX::settings.combat_speedx2_flag = (int8_t)want;
            }
        }

        struct s_health {
            bool valid = false;
            int32_t armor = 0, structure_damage = 0, structure_now = 0, systems = 0;
        };
        s_health s_volley_before;
        s_health s_volley_after[10];

        s_health Health_Of(int16_t ship_idx) {
            s_health h;
            if (ship_idx >= 0 && ship_idx < MOX::combat_total_ship_count) {
                const s_combat_data& ship = MOX::combat_data[ship_idx];
                h.valid = true;
                h.armor = ship.armor_remaining;
                h.structure_damage = ship.structure_damage;
                h.structure_now = Structure_Now(ship_idx, ship.structure_damage); // the defences standing then
                h.systems = CMBTFIR2::Total_Internal_Space(ship_idx);
            }
            return h;
        }

        void Health_Json(s_out out, int16_t ship_idx, const s_health& h) {
            out.Int("armor", h.armor);
            out.Int("structure", h.structure_now);
            out.Int("systems", h.systems);
        }
    } // namespace

    void Request_Speed_X2(bool on) {
        s_speed_request = on ? 1 : 0;
    }

    void Note_Volley_Before(int16_t target) {
        if (!s_active) {
            return;
        }
        s_volley_before = Health_Of(target);
        for (s_health& h : s_volley_after) {
            h = s_health{};
        }
    }

    void Note_Volley_Entry(int16_t entry, int16_t target) {
        if (!s_active || entry < 0 || entry >= 10) {
            return;
        }
        s_volley_after[entry] = Health_Of(target);
    }

    // WP6.4: whose battle the view shows. In hotseat the legacy battle takes the input of whichever
    // human owns the ship acting (combat1.cpp: its PLAYER_NUM checks skip game type 1), so the
    // view follows that player; between their ships, the battle's human side.
    int16_t View_Player() {
        if (MOX::game_type != 1) {
            return MOX::PLAYER_NUM;
        }
        const auto human = [](int16_t p) {
            return p >= 0 && p < MAX_PLAYERS && MOX::player[p].objectives == PLAYER_OBJECTIVE_HUMAN;
        };
        if (MOX::cur_ship >= 0 && MOX::cur_ship < MOX::combat_total_ship_count && human(MOX::combat_data[MOX::cur_ship].owner)) {
            return MOX::combat_data[MOX::cur_ship].owner;
        }
        if (human(MOX::combat_attacker_player)) {
            return MOX::combat_attacker_player;
        }
        return human(MOX::combat_defender_player) ? MOX::combat_defender_player : MOX::PLAYER_NUM;
    }

    std::string State_Json() {
        yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
        yyjson_mut_val* root = yyjson_mut_obj(doc);
        yyjson_mut_doc_set_root(doc, root);
        s_out out(doc, root);

        out.Str("scene", "combat");
        out.Bool("active", s_active);
        out.Int("round", MOX::combat_turn);
        out.Int("max_rounds", COMBAT1::max_combat_turns);
        out.Int("initiative", MOX::combat_init);
        const int16_t viewer = View_Player();
        out.Int("player", viewer);
        // WP6.4: a hotseat battle between two humans (the view changes hands between their ships).
        out.Bool("network", MOX::net_flag != 0); // WP6.6: two humans in lockstep over the network
        out.Bool("hotseat_versus", MOX::game_type == 1 && MOX::combat_attacker_player < MAX_PLAYERS &&
            MOX::combat_defender_player < MAX_PLAYERS &&
            MOX::player[MOX::combat_attacker_player].objectives == PLAYER_OBJECTIVE_HUMAN &&
            MOX::player[MOX::combat_defender_player].objectives == PLAYER_OBJECTIVE_HUMAN);
        out.Int("attacker", MOX::combat_attacker_player);
        out.Int("defender", MOX::combat_defender_player);
        out.Int("colony", MOX::cmbt_colony_id);
        if (s_star >= 0 && s_star < MOX::NUM_STARS) {
            out.Str("star", commands::internal::Utf8(MOX::star[s_star].name, sizeof(MOX::star[s_star].name)));
        }
        auto race = [](int16_t player_idx) -> std::string {
            if (player_idx >= 0 && player_idx < MAX_PLAYERS) {
                return commands::internal::Utf8(MOX::player[player_idx].race_name, sizeof(MOX::player[player_idx].race_name));
            }
            char name[40] = {};
            HACCESS::Race_Name(player_idx, name, sizeof(name));
            return commands::internal::Utf8(name, sizeof(name));
        };
        out.Str("attacker_race", race(MOX::combat_attacker_player));
        out.Str("defender_race", race(MOX::combat_defender_player));
        out.Int("nebula", MOX::in_nebula_flag);
        s_out grid = out.Add_Object("grid");
        grid.Int("width", MOX::combat_grid_width);
        grid.Int("height", MOX::combat_grid_height);
        out.Int("ship", MOX::cur_ship);
        out.Int("auto", MOX::auto_combat);
        // The player's own Auto (the side's flag): "auto" is the side moving now's.
        out.Int("auto_mine", MOX::auto_combat_flag[viewer == MOX::combat_attacker_player ? 0 : 1]);
        out.Bool("speedx2", MOX::speedx2_flag != 0 || MOX::net_flag != 0);
        // The missile warning (cmbtmov1.cpp): 1 a move stopped short of missiles in its path (the
        // legacy HUD's flashing lamp), 2 the player chose to move through them; "missile_warning"
        // cycles it.
        out.Int("missile_warning", MOX::missile_warning);
        out.Bool("can_wait", COMBAT1::Combat_Wait_Is_Available());
        out.Bool("can_scan", COMBAT1::disable_scan == 0); // combat disable_scan (ICE, VDC-GM3)
        out.Bool("can_side_wait", COMBAT1::Combat_Side_Wait_Is_Available());

        s_out ships = out.Add_List("ships");
        for (int16_t i = 0; i < MOX::combat_total_ship_count; ++i) {
            Ship_Out(i, ships.Append_Object());
        }

        // The ships still to act this round, in order (the turn loop's ship_turn_order from cur_ptr).
        s_out order = out.Add_List("order");
        for (int16_t p = 0; p < MOX::combat_total_ship_count; ++p) {
            const int16_t ship_idx = MOX::ship_turn_order[p];
            if (ship_idx >= 0 && ship_idx < MOX::combat_total_ship_count) {
                order.Append_Int(ship_idx);
            }
        }

        // The legal squares for the acting ship (Assign_Combat_Grids marks them 2000).
        s_out legal = out.Add_List("legal");
        if (MOX::cur_ship >= 0 && MOX::cur_ship < MOX::combat_total_ship_count) {
            for (int16_t x = 0; x < MOX::combat_grid_width; ++x) {
                for (int16_t y = 0; y < MOX::combat_grid_height; ++y) {
                    if (MOX::combat_grid[x][y] == 2000) {
                        legal.Append_Int(x * 1000 + y);
                    }
                }
            }
        }

        // The legal squares whose move would meet a torpedo aimed at the acting ship (owner
        // 2026-11-23): the original's missile warning (Test_Move_Until_Impact) skips torpedoes, so
        // the frontend only warns; the move itself is unchanged.
        s_out torpedo_squares = out.Add_List("torpedo_squares");
        if (MOX::cur_ship >= 0 && MOX::cur_ship < MOX::combat_total_ship_count) {
            for (int16_t x = 0; x < MOX::combat_grid_width; ++x) {
                for (int16_t y = 0; y < MOX::combat_grid_height; ++y) {
                    if (MOX::combat_grid[x][y] == 2000 && Torpedo_On_Path(MOX::cur_ship, x, y)) {
                        torpedo_squares.Append_Int(x * 1000 + y);
                    }
                }
            }
        }

        // For the acting ship, the weapons that reach each enemy (in arc, in range, a legal target), as
        // the legacy weapon list showed them for the ship under the pointer
        // (CMBTDRW1::Draw_Weapon_Status_Display): `slots` those that can fire now, `spent` those that
        // can't this turn (fired, out of ammo, a torpedo recharging: the list's greyed ones), `off`
        // those switched off.
        const auto ready = [](const s_combat_weapon_slot& slot) {
            const uint8_t kind = TECHDATA::weapons[slot.weapon_id].type;
            if ((kind == WEAPON_TYPE_MISSILE || kind == WEAPON_TYPE_BOMB || kind == WEAPON_TYPE_FIGHTER) && slot.ammo == 0) {
                return false;
            }
            if (kind == WEAPON_TYPE_TORPEDO && slot.ammo > 0) {
                return false;
            }
            return !(slot.shots_left == 0 && slot.status != 1);
        };
        // Why a weapon may not fire at a target (CMBTFIRE::Target_Is_Legal_For_Weapon's cases, in its
        // order), for the frontend's weapon rows and card; asked only where that says no.
        const auto illegal_reason = [](const s_combat_weapon_slot& slot, int16_t target, int16_t is_missile) -> std::string {
            const int16_t weapon = slot.weapon_id;
            if (is_missile != 0) {
                const s_missile& stack = MOX::missile[target];
                const uint8_t kind = TECHDATA::weapons[stack.type].type;
                if (kind == WEAPON_TYPE_TORPEDO) {
                    return "can't target torpedoes";
                }
                if (kind == WEAPON_TYPE_FIGHTER) {
                    std::string name = commands::internal::Utf8(TECHDATA::weapons[stack.type].name_plural, 40);
                    for (char& c : name) {
                        c = (char)SDL_tolower((unsigned char)c);
                    }
                    return "can't target " + name;
                }
                return "can't target missiles";
            }
            const s_combat_data& ship = MOX::combat_data[target];
            if (CMBTMOV1::Ship_Is_In_Stasis(target)) {
                return "target in stasis";
            }
            if ((TECHDATA::weapons[weapon].natural_mods & WEAPON_NATURAL_FLAG_IGNORES_ARMOR_STRUCTURE) != 0 &&
                ship.previous_owner >= MAX_PLAYERS && ship.previous_owner != NONPLAYER_SHIP_TYPE_GUARDIAN &&
                (ship.previous_owner != NONPLAYER_SHIP_TYPE_ANTARAN || CMBTFIRE::ion_affects_antarans == 0)) {
                return "no effect on monsters";
            }
            if (TECHDATA::weapons[weapon].type == WEAPON_TYPE_BOMB && target != 0) {
                return "only hits planets";
            }
            if (weapon == WEAPON_ANTI_MISSILE_ROCKET) {
                return "only hits missiles";
            }
            if (target == 0) {
                return weapon == WEAPON_ASSAULT_SHUTTLE ? "can't board planets" : "no effect on planets";
            }
            if (weapon == WEAPON_ASSAULT_SHUTTLE) {
                return "can't board monsters";
            }
            if (ship.black_hole_flag != 0 && weapon == WEAPON_BLACK_HOLE_GENERATOR) {
                return "already in a black hole";
            }
            return "can't target this";
        };
        s_out targets = out.Add_List("targets");
        // The same for each enemy missile, torpedo or fighter stack (`missile_targets`, by stack i),
        // as the original lights the list for a hovered stack: its bearing from the stack's point,
        // and range and legality for a missile target.
        s_out missile_targets = out.Add_List("missile_targets");
        if (MOX::cur_ship >= 0 && MOX::cur_ship < MOX::combat_total_ship_count && MOX::combat_data[MOX::cur_ship].unit_status == 0) {
            const s_combat_data& shooter = MOX::combat_data[MOX::cur_ship];
            const auto add_weapons = [&, illegal_reason](s_out& entry, uint8_t required_arc, int16_t target, int16_t is_missile) {
                s_out slots = entry.Add_List("slots");
                s_out spent = entry.Add_List("spent");
                s_out off = entry.Add_List("off");
                // Those that can't hit it, and why: not at this kind of target (with the rule's reason,
                // `why`), out of their arc, out of range.
                s_out wrong = entry.Add_List("wrong_target");
                s_out why = entry.Add_List("why");
                s_out out_of_arc = entry.Add_List("out_of_arc");
                s_out out_of_range = entry.Add_List("out_of_range");
                for (int16_t w = 0; w < 8; ++w) {
                    const s_combat_weapon_slot& slot = shooter.weapons[w];
                    if (slot.weapon_id == 0) {
                        continue;
                    }
                    if (CMBTFIRE::Target_Is_Legal_For_Weapon(slot.weapon_id, slot.specials, target, is_missile) == 0) {
                        wrong.Append_Int(w);
                        s_out reason = why.Append_Object();
                        reason.Int("slot", w);
                        reason.Str("text", illegal_reason(slot, target, is_missile));
                        continue;
                    }
                    if ((slot.arc & required_arc) == 0) {
                        out_of_arc.Append_Int(w);
                        continue;
                    }
                    if (CMBTFIRE::Weapon_In_Range(w, MOX::cur_ship, target, is_missile, 0) == 0) {
                        out_of_range.Append_Int(w);
                        continue;
                    }
                    if (!COMBAT1::Weapon_Is_On(MOX::cur_ship, w)) {
                        off.Append_Int(w);
                    } else if (!ready(slot)) {
                        spent.Append_Int(w);
                    } else {
                        slots.Append_Int(w);
                    }
                }
            };
            for (int16_t t = 0; t < MOX::combat_total_ship_count; ++t) {
                const s_combat_data& target = MOX::combat_data[t];
                if (target.unit_status != 0 || target.owner == shooter.owner) {
                    continue;
                }
                s_out entry = targets.Append_Object();
                entry.Int("ship", t);
                add_weapons(entry, CMBTDRW1::Get_Weapon_Arc(CMBTDRW1::Relative_Bearing(MOX::cur_ship, t)), t, 0);
            }
            for (int16_t m = 0; m < MAX_COMBAT_FLYERS; ++m) {
                const s_missile& missile = MOX::missile[m];
                if (missile.is_active == 0 || missile.quantity <= 0 || missile.owner == shooter.owner) {
                    continue;
                }
                s_out entry = missile_targets.Append_Object();
                entry.Int("stack", m);
                add_weapons(entry, CMBTDRW1::Get_Weapon_Arc(CMBTDRW1::Relative_Bearing_XY(MOX::cur_ship, missile.x, missile.y)), m, 1);
            }
        }

        s_out missiles = out.Add_List("missiles");
        for (int16_t m = 0; m < MAX_COMBAT_FLYERS; ++m) {
            const s_missile& missile = MOX::missile[m];
            if (missile.is_active == 0 || missile.quantity <= 0) {
                continue;
            }
            s_out item = missiles.Append_Object();
            item.Int("i", m);
            item.Int("type", missile.type);
            item.Int("owner", missile.owner);
            item.Int("target", missile.target_unit_idx);
            item.Bool("target_missile", missile.target_is_missile != 0); // `target` is a missile stack's i
            // The stack's weapon, as the original's missile status box names it (Draw_Missile_Status).
            item.Str("name", commands::internal::Utf8(TECHDATA::weapons[missile.type].name, 40));
            item.Str("name_plural", commands::internal::Utf8(TECHDATA::weapons[missile.type].name_plural, 40));
            item.Int("x", missile.x);
            item.Int("y", missile.y);
            item.Int("count", missile.quantity);
            item.Int("facing", missile.facing_dir);
            // The stack's pictures as the original lays them out (CMBTMIS::Draw_Missile and
            // Draw_Fighter, their x/y quirk included): art entry and each picture's top-left from
            // the stack's point (combat graphics, owner 2026-11-22).
            const bool fighter = TECHDATA::weapons[missile.type].type == WEAPON_TYPE_FIGHTER;
            const int16_t type_idx = CMBTMIS::Missile_Type(m);
            const int16_t owner = CMBTMIS::Missile_Owner(m);
            const int16_t facing = (int16_t)(uint8_t)missile.facing_dir;
            int16_t xs[10] = {}, ys[10] = {};
            int16_t pictures = 0, corner = 12;
            if (fighter) {
                pictures = (int16_t)SDL_clamp(missile.quantity / 4, 1, 9);
                CMBTMIS::Get_Multiple_Missile_Coords(m, pictures, xs, ys);
                item.Str("lbx", "CMBTFGTR.LBX");
                item.Int("entry", owner < MAX_PLAYERS ? type_idx * 16 + facing : 64 + (type_idx * 16 + facing) % 16);
                item.Bool("fighter", true);
                item.Str("side", owner == MOX::combat_attacker_player ? "attacker" : "defender");
                item.Bool("monster", owner >= MAX_PLAYERS);
            } else {
                pictures = CMBTMIS::Picture_Count(m);
                if (TECHDATA::weapons[missile.type].type != WEAPON_TYPE_MISSILE && missile.type != WEAPON_ANTI_MATTER_TORP) {
                    CMBTMIS::Get_Multiple_Torpedo_Coords(m, pictures, ys, xs);
                    corner = 23;
                } else {
                    CMBTMIS::Get_Multiple_Missile_Coords(m, pictures, ys, xs);
                }
                item.Str("lbx", "CMBTMISL.LBX");
                item.Int("entry", type_idx * 16 + facing);
            }
            s_out list = item.Add_List("pictures");
            for (int16_t p = 0; p < SDL_min(pictures, (int16_t)10); ++p) {
                s_out at = list.Append_List();
                at.Append_Int(xs[p] - corner);
                at.Append_Int(ys[p] - corner);
            }
        }

        // The sides' ship colours (palette 0x20-0x2F attacker, 0x60-0x6F defender, 8-bit): fighters
        // take them for their own 0x50-0x5F (COMBINIT's Replace_Color_Range).
        s_out sides = out.Add_Object("side_colors");
        for (int k = 0; k < 2; ++k) {
            s_out list = sides.Add_List(k == 0 ? "attacker" : "defender");
            for (int i = 0; i < 16; ++i) {
                const auto& c = video::current_palette[(k == 0 ? 0x20 : 0x60) + i];
                list.Append_Int(((c.r * 255 / 63) << 16) | ((c.g * 255 / 63) << 8) | (c.b * 255 / 63));
            }
        }

        char* text = yyjson_mut_write(doc, 0, nullptr);
        std::string json = text != nullptr ? text : "{}";
        free(text);
        yyjson_mut_doc_free(doc);
        return json;
    }

    bool Will_Be_Native() {
        // WP6.6: network battles too (two humans in lockstep: Apply_Action sends each action as
        // the legacy screen does, and the legacy loop applies the opponent's).
        return native::Combat_Native();
    }

    void Loading(int16_t star_idx) {
        if (!Will_Be_Native() || star_idx < 0 || star_idx >= MOX::NUM_STARS) {
            return;
        }
        const std::string star = commands::internal::Utf8(MOX::star[star_idx].name, sizeof(MOX::star[star_idx].name));
        native::Post_Snapshot_Json("combat_loading", "{\"star\":" + native::Quote(star.c_str()) + "}");
    }

    void Begin(int16_t star_idx) {
        if (!Will_Be_Native()) {
            return;
        }
        s_active = true;
        s_star = star_idx;
        s_planet_defences_at_start = -1; // counted at the first state with the colony set
        native::Set_Scene(State_Json);
        native::Post_Scene_Snapshot("combat");
    }

    void End() {
        if (!s_active) {
            return;
        }
        Flush_Motion();
        s_active = false;
        native::Post_Snapshot_Json("combat", State_Json());
        native::Clear_Scene();
    }

    void Frame() {
        Apply_Speed_Request();
        if (!s_active) {
            return;
        }
        // Every redraw of a moving ship is a step; a few per frame are enough for the frontend.
        const uint64_t now = SDL_GetTicks();
        if (now - s_last_frame_ms < 15) {
            return;
        }
        s_last_frame_ms = now;
        native::Post_Scene_Snapshot("combat");
        native::Serve_Sprites_Now(4); // the scene's art while no request waits (AI turns)
    }

    namespace {
        // A move or turn being gathered (Turn_Step, Move_Step), posted as one segment.
        struct s_motion {
            int kind = 0; // 0 none, 1 turn, 2 move
            int16_t ship = -1;
            int16_t from_facing = 0, to_facing = 0, dir = 0;
            int16_t from_x = 0, from_y = 0, to_x = 0, to_y = 0;
            int32_t steps = 0;
        };
        s_motion s_motion_pending;
        uint64_t s_event_seq = 0;

        std::string Write(yyjson_mut_doc* doc) {
            char* text = yyjson_mut_write(doc, 0, nullptr);
            std::string json = text != nullptr ? text : "{}";
            free(text);
            yyjson_mut_doc_free(doc);
            return json;
        }

        // Posts one effect: an "animate" request while Animating (the rules wait for it), else
        // the 3.9c "combat_event" snapshot for observers.
        void Post_Event(const std::string& event) {
            Apply_Speed_Request();
            if (Animating()) {
                native::Ask_Animate("\"event\":" + event);
            } else {
                native::Post_Scene_Snapshot("combat");
                native::Post_Snapshot_Json("combat_event", event);
            }
        }

        void Flush_Motion() {
            s_motion& m = s_motion_pending;
            if (m.kind == 0) {
                return;
            }
            yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
            yyjson_mut_val* root = yyjson_mut_obj(doc);
            yyjson_mut_doc_set_root(doc, root);
            s_out out(doc, root);
            out.Str("kind", m.kind == 1 ? "turn" : "move");
            out.Int("seq", (int64_t)++s_event_seq);
            out.Int("ship", m.ship);
            out.Int("steps", m.steps);
            if (m.kind == 1) {
                out.Int("from", m.from_facing);
                out.Int("to", m.to_facing);
                out.Int("dir", m.dir);
            } else {
                out.Int("x0", m.from_x);
                out.Int("y0", m.from_y);
                out.Int("x1", m.to_x);
                out.Int("y1", m.to_y);
                out.Int("facing", MOX::combat_data[m.ship].facing_dir);
            }
            m = s_motion{};
            Post_Event(Write(doc));
        }

        // Every other effect: the motion so far first, so the frontend has the ship where it is.
        void Post_Effect(yyjson_mut_doc* doc) {
            Flush_Motion();
            Post_Event(Write(doc));
        }

        yyjson_mut_doc* Effect_Doc(const char* kind, s_out* out) {
            yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
            yyjson_mut_val* root = yyjson_mut_obj(doc);
            yyjson_mut_doc_set_root(doc, root);
            *out = s_out(doc, root);
            out->Str("kind", kind);
            out->Int("seq", (int64_t)++s_event_seq);
            return doc;
        }
    } // namespace

    bool Animating() {
        return s_active && MOX::super_fast_flag == 0 && native::Animate_Native();
    }

    bool Legacy_Draws() {
        return MOX::super_fast_flag == 0 && !Animating();
    }

    void Effect(const char* kind, std::initializer_list<std::pair<const char*, int64_t>> fields) {
        if (!s_active) {
            return;
        }
        s_out out(nullptr, nullptr);
        yyjson_mut_doc* doc = Effect_Doc(kind, &out);
        for (const auto& field : fields) {
            out.Int(field.first, field.second);
        }
        Post_Effect(doc);
    }

    void Turn_Step(int16_t ship, int16_t from, int16_t to) {
        if (!s_active) {
            return;
        }
        s_motion& m = s_motion_pending;
        if (m.kind != 1 || m.ship != ship) {
            Flush_Motion();
            m.kind = 1;
            m.ship = ship;
            m.from_facing = from;
            m.dir = (int16_t)(((to - from + 16) % 16) == 1 ? 1 : -1);
        }
        m.to_facing = to;
        m.steps++;
    }

    void Move_Step(int16_t ship, int16_t from_x, int16_t from_y, int16_t to_x, int16_t to_y) {
        if (!s_active) {
            return;
        }
        s_motion& m = s_motion_pending;
        if (m.kind != 2 || m.ship != ship) {
            Flush_Motion();
            m.kind = 2;
            m.ship = ship;
            m.from_x = from_x;
            m.from_y = from_y;
        }
        m.to_x = to_x;
        m.to_y = to_y;
        m.steps++;
    }

    void Motion_End() {
        if (s_active) {
            Flush_Motion();
        }
    }

    void Teleport(int16_t ship, int16_t to_x, int16_t to_y) {
        if (!s_active) {
            return;
        }
        s_out out(nullptr, nullptr);
        yyjson_mut_doc* doc = Effect_Doc("teleport", &out);
        out.Int("ship", ship);
        out.Int("x0", MOX::combat_data[ship].x);
        out.Int("y0", MOX::combat_data[ship].y);
        out.Int("x1", to_x);
        out.Int("y1", to_y);
        Post_Effect(doc);
    }

    void Destroyed(int16_t ship, int16_t killer, int16_t death) {
        if (!s_active) {
            return;
        }
        s_out out(nullptr, nullptr);
        yyjson_mut_doc* doc = Effect_Doc("destroyed", &out);
        out.Int("ship", ship);
        out.Int("killer", killer);
        out.Int("death", death);
        out.Int("size", MOX::combat_data[ship].size_class);
        // A monster's own death (CMBTSPEC::Destroy_Ship_FX): CMBTSFX 0x45-0x4E by kind, 5 directions
        // x 16 frames, and its sound.
        const s_combat_data& d = MOX::combat_data[ship];
        int32_t monster_entry = -1, monster_sound = -1;
        switch (d.previous_owner) {
            case 10: monster_entry = d.size_class == 2 ? 0x48 : 0x47; monster_sound = 0x3F; break;
            case 11: monster_entry = d.size_class == 2 ? 0x4A : 0x49; monster_sound = 0x42; break;
            case 12: monster_entry = d.size_class == 2 ? 0x46 : 0x45; monster_sound = 0x41; break;
            case 13: monster_entry = d.size_class == 2 ? 0x4C : 0x4B; monster_sound = 0x40; break;
            case 14: monster_entry = d.size_class == 2 ? 0x4E : 0x4D; monster_sound = 0x3E; break;
            default: break;
        }
        // The officer's cry (sound 0x21, CMBTSPEC::Play_Leader_Death_SFX) as the original plays it:
        // always in a drive-core blast (Do_Spherical_SFX type 3), with "leaders leader_dies_with_no"
        // also in an ordinary explosion and a quantum detonation (owner 2026-11-23: missing in a
        // native battle).
        bool officer_sound = false;
        if (d.previous_owner < 10 && d.officer_idx >= 0) {
            officer_sound = death == 3 || ((death == 1 || death == 4) && CMBTSPEC::leader_dies_with_no != 0);
        }
        out.Bool("officer_sound", officer_sound);
        if (d.previous_owner >= 10) {
            out.Int("monster_entry", monster_entry);
            out.Int("monster_sound", monster_sound);
            out.Int("facing", d.facing_dir);
        }
        Post_Effect(doc);
    }

    // Would `ship_idx` moving to grid square (gx, gy) meet a torpedo aimed at it on the way? As
    // CMBTMOV1::Test_Move_Until_Impact steps the move (2 px, each missile moving its share), but for
    // the torpedoes that test skips, on copies (Move_Missile has side effects), without the turn
    // to face the square. Read only.
    bool Torpedo_On_Path(int16_t ship_idx, int16_t gx, int16_t gy) {
        struct s_torp {
            int16_t x, y, dist;
            uint8_t speed;
        };
        std::vector<s_torp> torps;
        for (int16_t i = 0; i < MAX_COMBAT_FLYERS; ++i) {
            const s_missile& m = MOX::missile[i];
            const bool torpedo = m.type == WEAPON_ANTI_MATTER_TORP || m.type == WEAPON_PROTON_TORPEDO || m.type == WEAPON_PLASMA_TORPEDO;
            if (torpedo && m.is_active == 1 && CMBTMIS::Missile_Targets_Ship(&m, ship_idx) && m.source_unit_idx != ship_idx) {
                torps.push_back({m.x, m.y, m.travel_dist, m.speed});
            }
        }
        if (torps.empty()) {
            return false;
        }
        const s_combat_data& ship = MOX::combat_data[ship_idx];
        int16_t center_x = 0, center_y = 0;
        COMBINIT::Ship_Center_Offsets(ship_idx, &center_x, &center_y);
        const int16_t start_x = ship.x * 20, start_y = ship.y * 20;
        const int16_t target_x = gx * 20, target_y = gy * 20;
        const int32_t radius = MOX::missile_hit_radius[ship.size_class];
        int16_t x = start_x, y = start_y;
        for (int steps = 0; steps < 4000 && (x != target_x || y != target_y); ++steps) {
            special::Absolute_Interpolate_Line(&x, &y, start_x, start_y, target_x, target_y, 2);
            const int16_t px = x + center_x, py = y + center_y;
            for (s_torp& t : torps) {
                int16_t step = 5;
                if (ship.current_speed != 0) {
                    step = (int16_t)((t.speed * 2) / ship.current_speed);
                }
                step = std::max<int16_t>(step, 2);
                step = std::min<int16_t>(step, t.dist);
                if (step > 0 && (t.x != px || t.y != py)) {
                    int16_t dx = 0, dy = 0;
                    CMBTMIS::Coord_Movement(t.x, t.y, px, py, (uint8_t)step, &dx, &dy);
                    t.x += dx;
                    t.y += dy;
                }
                const int32_t ddx = px - t.x, ddy = py - t.y;
                if (ddx * ddx + ddy * ddy < radius * radius) {
                    return true;
                }
            }
        }
        return false;
    }

    void Missile_Launch(int16_t stack, int16_t from, int16_t to, bool at_missile, int16_t tx, int16_t ty) {
        if (!s_active) {
            return;
        }
        const s_missile& msl = MOX::missile[stack];
        s_out out(nullptr, nullptr);
        yyjson_mut_doc* doc = Effect_Doc("missile_launch", &out);
        out.Int("stack", stack);
        out.Int("from", from);
        out.Int("to", to);
        out.Bool("at_missile", at_missile);
        out.Int("weapon", msl.type);
        out.Str("name", commands::internal::Utf8(TECHDATA::weapons[msl.type].name, 40));
        out.Int("weapon_type", TECHDATA::weapons[msl.type].type);
        out.Int("count", msl.quantity);
        out.Int("x", msl.x);
        out.Int("y", msl.y);
        out.Int("tx", tx);
        out.Int("ty", ty);
        // The launch sound, as CMBTSPEC::Missile_Launch_FX plays it on the legacy screen (only
        // when that screen draws, so a native battle played none: owner 2026-11-23).
        int32_t launch_sound = 0x20, launch_pitch = 0;
        switch (msl.type) {
            case WEAPON_NUCLEAR_MISSILE: launch_pitch = 500; break;
            case WEAPON_PULSON_MISSILE: launch_pitch = -1500; break;
            case WEAPON_ZEON_MISSILE: launch_pitch = -2500; break;
            case WEAPON_ANTI_MATTER_TORP: launch_sound = 0x3D; break;
            case WEAPON_PROTON_TORPEDO: launch_sound = 0x3C; break;
            case WEAPON_PLASMA_TORPEDO: launch_sound = 0x3B; break;
            default: break;
        }
        out.Int("sound", launch_sound);
        out.Int("pitch", launch_pitch);
        Post_Effect(doc);
    }

    void Missile_Arrive(int16_t stack, int16_t x, int16_t y) {
        if (!s_active) {
            return;
        }
        const s_missile& msl = MOX::missile[stack];
        s_out out(nullptr, nullptr);
        yyjson_mut_doc* doc = Effect_Doc("missile_arrive", &out);
        out.Int("stack", stack);
        out.Int("to", msl.target_unit_idx);
        out.Bool("at_missile", msl.target_is_missile != 0);
        out.Int("weapon", msl.type);
        out.Int("count", msl.quantity);
        out.Int("x", x);
        out.Int("y", y);
        Post_Effect(doc);
    }

    namespace {
        // Spike 3.9: the capture to name in the next Beam event ("capture": {...}), or empty.
        std::string s_beam_capture_json;
    } // namespace

    namespace {
        // A ship's place in a beam event: its picture's top-left (as Beam_SFX gets it), its
        // centre, its square, size class, facing and owner (WP3.9 stage 1).
        void Beam_Ship(s_out out, int16_t ship, int16_t x, int16_t y) {
            int16_t cx = 0, cy = 0;
            if (ship >= 0 && ship < MOX::combat_total_ship_count) {
                COMBINIT::Ship_Center_Offsets(ship, &cx, &cy);
            }
            out.Int("ship", ship);
            out.Int("x", x);
            out.Int("y", y);
            s_out center = out.Add_List("center");
            center.Append_Int(x + cx);
            center.Append_Int(y + cy);
            if (ship >= 0 && ship < MOX::combat_total_ship_count) {
                const s_combat_data& d = MOX::combat_data[ship];
                s_out grid = out.Add_List("grid");
                grid.Append_Int(d.x);
                grid.Append_Int(d.y);
                out.Int("size", d.size_class);
                out.Int("facing", d.facing_dir);
                out.Int("owner", d.owner);
                // The shield hit's size (BEAMS::Draw_Shield_Hit): a planet's by its size (owner
                // 2026-11-23: a large planet's shield flash was a small ship's), a ship's by its hull.
                if (ship == 0) { // the planet, Antares too (COMBINIT::Combat_Planet_Size, Redone #48)
                    out.Int("shield_size", BEAMS::Planet_Size_To_Shield_Size(COMBINIT::Combat_Planet_Size()));
                } else {
                    out.Int("shield_size", BEAMS::Ship_Size_To_Shield_Size(d.size_class));
                }
            }
        }
    } // namespace

    void Beam(int16_t from, int16_t from_x, int16_t from_y, int16_t to, int16_t to_x, int16_t to_y, int16_t non_ship_target, const s_beam_fx_entry* entries) {
        if (!s_active || entries == nullptr) {
            return;
        }
        Flush_Motion();
        yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
        yyjson_mut_val* root = yyjson_mut_obj(doc);
        yyjson_mut_doc_set_root(doc, root);
        s_out out(doc, root);
        out.Str("kind", "beam");
        out.Int("seq", (int64_t)++s_event_seq);
        out.Int("from", from);
        out.Int("to", to);
        out.Bool("missile", non_ship_target != 0);
        if (non_ship_target != 0 && to >= 0 && to < MAX_COMBAT_FLYERS) {
            out.Int("tx", MOX::missile[to].x);
            out.Int("ty", MOX::missile[to].y);
        }
        // WP3.9 stage 1: what the frontend's port of the volley (views/beam_volley.gd) needs that
        // only the game knows: where the ships are, the fire points, the modifiers, the
        // non-recipe weapons' palette fragments and the shield animation's length.
        // Beam_SFX's positions are on the scrolled combat screen; the event's are world pixels
        // (square * 20), as the frontend places ships.
        const int16_t ox = (int16_t)(MOX::cur_combat_x * 20), oy = (int16_t)(MOX::cur_combat_y * 20);
        Beam_Ship(out.Add_Object("attacker"), from, (int16_t)(from_x + ox), (int16_t)(from_y + oy));
        Beam_Ship(out.Add_Object("target"), non_ship_target != 0 ? -1 : to, (int16_t)(to_x + ox), (int16_t)(to_y + oy));
        out.Bool("speedx2", MOX::speedx2_flag != 0 || MOX::net_flag != 0);
        out.Int("shield_frames", animate::Get_Animation_Frame_Count(BEAMS::Shield_Anims(0, 0, 0, 0)));
        int16_t bearing = 0;
        if (from >= 0 && from < MOX::combat_total_ship_count) {
            bearing = non_ship_target != 0 ? CMBTDRW1::Relative_Bearing_XY(from, to_x, to_y) : CMBTDRW1::Relative_Bearing(from, to);
            bearing = CMBTFIRE::Facing_Shield(bearing);
        }
        if (s_volley_before.valid && non_ship_target == 0 && to >= 0 && to < MOX::combat_total_ship_count) {
            Health_Json(out.Add_Object("before"), to, s_volley_before);
        }
        bool fragments = false;
        s_out shots = out.Add_List("shots");
        for (int i = 0; i < 10 && entries[i].weapon_id != 0; ++i) {
            const s_beam_fx_entry& e = entries[i];
            s_out shot = shots.Append_Object();
            shot.Int("weapon", e.weapon_id);
            shot.Str("name", commands::internal::Utf8(TECHDATA::weapons[e.weapon_id].name, 40));
            shot.Int("type", TECHDATA::weapons[e.weapon_id].type);
            shot.Int("count", e.shot_count);
            shot.Int("flags", e.result_flags);
            shot.Int("special", e.special_flag);
            shot.Int("hits", e.accum_hit_x);
            shot.Int("specials", e.specials);
            shot.Bool("damage_entry", e.is_damage_entry != 0);
            if (s_volley_before.valid && s_volley_after[i].valid && non_ship_target == 0) {
                Health_Json(shot.Add_Object("after"), to, s_volley_after[i]);
            }
            // Beam_SFX's fire points (FIREPTS), as offsets from the shooter's centre.
            const int16_t owner = from >= 0 && from < MOX::combat_total_ship_count ? MOX::combat_data[from].owner : MAX_PLAYERS;
            const int16_t points = from <= 0 || owner >= MAX_PLAYERS ? 1 : FIREPTS::N_Fire_Points(e.weapon_id, e.shot_count);
            s_out list = shot.Add_List("fire_points");
            for (int16_t fp = 0; fp < points; ++fp) {
                int16_t fx = 0, fy = 0;
                if (from > 0) {
                    FIREPTS::Calc_FP_Offsets(&fx, &fy, e.weapon_id, e.shot_count, owner, from, MOX::combat_data[from].picture_num, (uint8_t)MOX::combat_data[from].facing_dir, (uint8_t)bearing, fp);
                }
                s_out point = list.Append_List();
                point.Append_Int(fx);
                point.Append_Int(fy);
            }
            fragments = fragments || !BEAMS::Is_Steve_Stuff_Weapon(e.weapon_id);
        }
        if (fragments && BEAMS::l_anims != nullptr) {
            // The non-recipe weapons' colours: BEAMS.LBX 0's palette fragments (6-bit), of which
            // Fire_Weapon copies one into the slot's 16 colours.
            s_out list = out.Add_List("fragments");
            for (int16_t f = 0; f < 10; ++f) {
                s_out fragment = list.Append_List();
                for (int16_t i = 0; i < 16; ++i) {
                    uint8_t r = 0, g = 0, b = 0;
                    remap::Get_Palette_Animation_Color(BEAMS::l_anims, f * 16 + i, &r, &g, &b);
                    s_out rgb = fragment.Append_List();
                    rgb.Append_Int(r);
                    rgb.Append_Int(g);
                    rgb.Append_Int(b);
                }
            }
        }
        s_volley_before = s_health{};
        Post_Event(Write(doc));
    }

    std::string Apply_Action(const std::string& json, int16_t active_player_id, int16_t* next_ship_flag) {
        yyjson_doc* doc = yyjson_read(json.data(), json.size(), 0);
        if (doc == nullptr || !yyjson_is_obj(yyjson_doc_get_root(doc))) {
            if (doc != nullptr) {
                yyjson_doc_free(doc);
            }
            return "bad action";
        }
        const commands::s_args args(yyjson_doc_get_root(doc));
        std::string action;
        args.Str("action", &action);
        int64_t x = -1;
        int64_t y = -1;
        int64_t target = -1;
        int64_t slot = -1;
        args.Int("x", &x);
        args.Int("y", &y);
        args.Int("target", &target);
        args.Int("slot", &slot);
        yyjson_doc_free(doc);

        const int16_t cur = MOX::cur_ship;
        if (cur < 0 || cur >= MOX::combat_total_ship_count) {
            return "no ship is acting";
        }
        s_combat_data& ship = MOX::combat_data[cur];
        // WP6.6: in a network battle (net_flag) each action goes to the opponent first, with the
        // rules seed (Send_Tactical_Combat_Message), and both sides meet at the barrier after it,
        // as the legacy screen's buttons do (combat1.cpp). The opponent replays it through the
        // same Apply_Tactical_Action.
        const bool network = MOX::net_flag != 0 && MOX::PLAYER_NUM != MOX::net_destination;
        auto apply = [&](int16_t code, int64_t a1, int64_t a2, int64_t a3) {
            if (network) {
                COMBAT1::Send_Tactical_Combat_Message(MOX::net_destination, code, (int16_t)a1, (int16_t)a2, (int16_t)a3);
            }
            // Apply_Tactical_Action's self-destruct marks the network choice (the replay's
            // bookkeeping); on the acting side that would read as an opponent's action waiting.
            const int16_t choice = MOX::tactical_net_choice;
            COMBAT1::Apply_Tactical_Action(code, (int16_t)a1, (int16_t)a2, (int16_t)a3, active_player_id, next_ship_flag);
            if (network) {
                MOX::tactical_net_choice = choice;
                NETMOX::Net_Debug_Log("Wait_Until_Net_Opponent_Finished: caller=%s:%d", __FILE__, __LINE__);
                CMBTMOV1::Wait_Until_Net_Opponent_Finished(1);
            }
        };

        if (action == "move") {
            if (!In_Grid(x, y) || MOX::combat_grid[x][y] != 2000) {
                return "can't move there";
            }
            apply(TACTICAL_NET_MSG_MOVE_SHIP, x, y, 0);
            return "";
        }
        if (action == "turn") {
            if (!In_Grid(x, y)) {
                return "outside the field";
            }
            apply(TACTICAL_NET_MSG_TURN_TO_FACE, x, y, 0);
            return "";
        }
        if (action == "fire") {
            if (!Ship_Alive(target) || MOX::combat_data[target].owner == ship.owner) {
                return "not an enemy ship";
            }
            if (CMBTMOV1::Ship_Is_In_Stasis((int16_t)target) != 0) {
                return Text_Message(61); // the legacy question; answer it with "remove_stasis"
            }
            if (MOX::combat_data[target].special_status_flag == 4) {
                return Text_Message(80);
            }
            apply(TACTICAL_NET_MSG_FIRE_WEAPON, target, 0, 0);
            return "";
        }
        if (action == "fire_missile") {
            if (target < 0 || target >= MAX_COMBAT_FLYERS || MOX::missile[target].is_active == 0 ||
                CMBTMIS::Missile_Owner((int16_t)target) == ship.owner) {
                return "not an enemy missile";
            }
            apply(TACTICAL_NET_MSG_FIRE_WEAPON, target, 1, 0);
            return "";
        }
        if (action == "remove_stasis") {
            if (!Ship_Alive(target) || CMBTMOV1::Ship_Is_In_Stasis((int16_t)target) == 0) {
                return "not in stasis";
            }
            apply(TACTICAL_NET_MSG_REMOVE_STASIS, target, 0, 0);
            return "";
        }
        if (action == "wait") {
            if (!COMBAT1::Combat_Wait_Is_Available()) {
                return "can't wait now";
            }
            apply(TACTICAL_NET_MSG_WAIT, 0, 0, 0);
            return "";
        }
        if (action == "side_wait") {
            if (!COMBAT1::Combat_Side_Wait_Is_Available()) {
                return "can't wait now";
            }
            apply(TACTICAL_NET_MSG_SIDE_WAIT, 0, 0, 0);
            return "";
        }
        if (action == "done") {
            // As the Done button: the ship is marked done first (the network replay leaves it out).
            CMBTFIR2::Set_Combat_Ship_Done(cur);
            apply(TACTICAL_NET_MSG_SHIP_DONE, 0, 0, 0);
            return "";
        }
        if (action == "end_turn") {
            apply(TACTICAL_NET_MSG_END_TURN, MOX::cur_combat_x, MOX::cur_combat_y, 0); // the legacy message's arguments
            return "";
        }
        if (action == "retreat") {
            if (ship.is_retreating != 0) {
                return "already retreating";
            }
            if (COMBAT1::Enemy_Dissipator_Exists(ship.owner) != 0) {
                return Text_Message(58);
            }
            if (cur == 0 || COMBINIT::Is_Combat_Satellite(&ship)) {
                return Text_Message(59);
            }
            if (ship.current_speed < 1) {
                return Text_Message(79);
            }
            apply(TACTICAL_NET_MSG_RETREAT, 0, 0, 0);
            return "";
        }
        if (action == "toggle_weapon") {
            if (slot < 0 || slot >= 8 || ship.weapons[slot].count == 0) {
                return "no such weapon";
            }
            apply(TACTICAL_NET_MSG_TOGGLE_WEAPON, slot, 0, 0);
            return "";
        }
        if (action == "select") {
            if (MOX::combat_init != 0) {
                return "the turn order decides";
            }
            if (!Ship_Alive(target) || MOX::combat_data[target].owner != ship.owner) {
                return "not your ship";
            }
            apply(TACTICAL_NET_MSG_SELECT_SHIP, target, 0, 0);
            return "";
        }
        if (action == "self_destruct") {
            if (cur == 0) {
                return Text_Message(56);
            }
            apply(TACTICAL_NET_MSG_SELF_DESTRUCT, 0, 0, 0);
            return "";
        }
        if (action == "missile_warning") {
            apply(TACTICAL_NET_MSG_CYCLE_MISSILE_WARNING, 0, 0, 0);
            return "";
        }
        if (action == "auto") {
            // As the Auto button (combat1.cpp): the side's flag flips; off also ends super fast.
            // A network battle tells the opponent (TOGGLE_AUTO_COMBAT) and meets at the barrier.
            if (network) {
                COMBAT1::Send_Tactical_Combat_Message(MOX::net_destination, TACTICAL_NET_MSG_TOGGLE_AUTO_COMBAT, 0, 0, 0);
            }
            const int side = ship.owner == MOX::combat_attacker_player ? 0 : 1;
            MOX::auto_combat_flag[side] = 1 - MOX::auto_combat_flag[side];
            MOX::auto_combat = MOX::auto_combat_flag[side];
            if (MOX::auto_combat == 0) {
                MOX::super_fast_flag = 0;
            }
            if (network) {
                NETMOX::Net_Debug_Log("Wait_Until_Net_Opponent_Finished: caller=%s:%d", __FILE__, __LINE__);
                CMBTMOV1::Wait_Until_Net_Opponent_Finished(1);
            }
            return "";
        }
        if (action == "board" || action == "board_check") {
            // Boarding (owner 2026-11-22), as the legacy BOARD order: the checks first (their
            // warnings come back as the error); "board_check" answers "board:ok <most marines>" when
            // the ship may board, for the frontend's popup; "board" with marines and mode (1 raid,
            // 2 capture) carries it out (COMBAT1::Apply_Boarding, the legacy path after its popup).
            if (!Ship_Alive(target)) {
                return "not a ship";
            }
            // As the legacy Board button (combat1.cpp): once a turn (message 60). WP6.3: without it a
            // native player could board twice where a Redone player can't.
            if (CMBTFIR2::Already_Boarded(cur) != 0) {
                char text[80] = {};
                KEN::Ken_Get_Text_Message(60, text, sizeof(text));
                return text[0] != '\0' ? std::string(text) : std::string("already boarded this turn");
            }
            std::string warning_1, warning_2;
            if (!COMBAT1::Boarding_Check(cur, (int16_t)target, &warning_1, &warning_2)) {
                std::string text = warning_1;
                if (!warning_2.empty()) {
                    text += (text.empty() ? "" : "\n") + warning_2;
                }
                return text.empty() ? std::string("can't board") : text;
            }
            const int16_t most = (int16_t)((ship.marine_count + 1) / 2);
            if (action == "board_check") {
                return "board:ok " + std::to_string(most);
            }
            int64_t marines = most;
            int64_t mode = 0;
            yyjson_doc* again = yyjson_read(json.data(), json.size(), 0);
            if (again != nullptr) {
                const commands::s_args more(yyjson_doc_get_root(again));
                more.Int("marines", &marines);
                more.Int("mode", &mode);
                yyjson_doc_free(again);
            }
            if (mode != 1 && mode != 2) {
                return "choose raid or capture";
            }
            COMBAT1::Apply_Boarding(cur, (int16_t)target, (int16_t)mode, (int16_t)SDL_clamp(marines, 0, (int64_t)most));
            return "";
        }
        return "unknown action";
    }

    bool Native_Action(int16_t active_player_id, int16_t* next_ship_flag) {
        if (!s_active) {
            return false;
        }
        COMBAT1::Assign_Combat_Grids(MOX::cur_ship);
        std::string error;
        for (;;) {
            std::string fields = error.empty() ? std::string() : "\"error\":" + native::Quote_Utf8(error);
            std::string answer;
            native::Ask_Combat(fields, &answer);
            error = Apply_Action(answer, active_player_id, next_ship_flag);
            if (error.empty()) {
                return true;
            }
        }
    }

    // ---- Spike 3.9: beam volleys captured from the legacy drawing (combat_native.h) ----

    namespace {
        struct s_world_frame {
            int32_t x = 0; // world position (combat pixels, 1x) of the crop's top-left
            int32_t y = 0;
            int32_t width = 0; // plane pixels
            int32_t height = 0;
            std::vector<uint8_t> rgba;
            std::vector<uint8_t> glass;
        };

        struct s_capture_set {
            std::vector<s_world_frame> frames;      // empty entries: nothing painted that frame
            int32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0; // world bounds, 1x
        };

        std::map<int32_t, s_capture_set> s_captures;
        int32_t s_capture_next = 1;
        int32_t s_volleys = 0;

        // Sounds asked for during a capture: (frame, sound) instead of played.
        bool s_sound_recording = false; // a capture pass runs: sounds aren't played
        bool s_sound_collect = false;   // ...and this pass's are kept (the first capturing pass)
        int32_t s_sound_frame = 0;
        std::vector<std::pair<int32_t, int32_t>> s_sounds;

        // Draw_Beam2 calls of the first capturing pass (spike 3.9, native beams test), as JSON
        // objects, and the window that pass used.
        std::vector<std::string> s_beam_records;
        int16_t s_record_cx = 0, s_record_cy = 0;

        enum e_pass { PASS_REFERENCE,
            PASS_COMPARE,
            PASS_TILE,
            PASS_SEAM };

        int32_t Env_Int(const char* name, int32_t fallback) {
            const char* value = antares::Get_Env(name);
            return value != nullptr ? atoi(value) : fallback;
        }

        // A page frame placed in the world (the window was at cx, cy squares).
        s_world_frame To_World(const render::capture::s_frame& f, int32_t cx, int32_t cy) {
            s_world_frame w;
            w.x = f.x + cx * 20;
            w.y = f.y + cy * 20;
            w.width = f.width;
            w.height = f.height;
            w.rgba = f.rgba;
            w.glass = f.glass;
            return w;
        }

        // Frames laid over each other by world position (later over earlier where both painted).
        s_world_frame Stitch(const std::vector<const s_world_frame*>& parts) {
            const int32_t S = render::capture::Scale();
            s_world_frame out;
            int32_t x0 = INT32_MAX, y0 = INT32_MAX, x1 = INT32_MIN, y1 = INT32_MIN;
            for (const s_world_frame* p : parts) {
                if (p == nullptr || p->width == 0) {
                    continue;
                }
                x0 = SDL_min(x0, p->x);
                y0 = SDL_min(y0, p->y);
                x1 = SDL_max(x1, p->x + p->width / S);
                y1 = SDL_max(y1, p->y + p->height / S);
            }
            if (x1 <= x0) {
                return out;
            }
            out.x = x0;
            out.y = y0;
            out.width = (x1 - x0) * S;
            out.height = (y1 - y0) * S;
            out.rgba.assign((size_t)out.width * out.height * 4, 0);
            out.glass.assign((size_t)out.width * out.height, 0);
            for (const s_world_frame* p : parts) {
                if (p == nullptr || p->width == 0) {
                    continue;
                }
                const int32_t ox = (p->x - x0) * S;
                const int32_t oy = (p->y - y0) * S;
                for (int32_t y = 0; y < p->height; ++y) {
                    for (int32_t x = 0; x < p->width; ++x) {
                        const size_t si = (size_t)y * p->width + x;
                        const size_t di = (size_t)(oy + y) * out.width + (ox + x);
                        if (p->rgba[si * 4 + 3] != 0) {
                            memcpy(&out.rgba[di * 4], &p->rgba[si * 4], 4);
                        }
                        if (p->glass[si] != 0) {
                            out.glass[di] = p->glass[si];
                        }
                    }
                }
            }
            return out;
        }

        // Pixels (plane scale) that differ by more than `tolerance` in any channel between two world
        // frames, over the pixels either one paints; also the painted count.
        void World_Diff(const s_world_frame& a, const s_world_frame& b, uint64_t* differ, uint64_t* painted) {
            std::vector<const s_world_frame*> both = {&a, &b};
            const int32_t S = render::capture::Scale();
            int32_t x0 = INT32_MAX, y0 = INT32_MAX, x1 = INT32_MIN, y1 = INT32_MIN;
            for (const s_world_frame* p : both) {
                if (p->width == 0) {
                    continue;
                }
                x0 = SDL_min(x0, p->x);
                y0 = SDL_min(y0, p->y);
                x1 = SDL_max(x1, p->x + p->width / S);
                y1 = SDL_max(y1, p->y + p->height / S);
            }
            if (x1 <= x0) {
                return;
            }
            auto at = [&](const s_world_frame& f, int32_t wx, int32_t wy, uint8_t* out) {
                const int32_t lx = wx - f.x * S;
                const int32_t ly = wy - f.y * S;
                if (f.width == 0 || lx < 0 || ly < 0 || lx >= f.width || ly >= f.height) {
                    memset(out, 0, 5);
                    return;
                }
                const size_t i = (size_t)ly * f.width + lx;
                memcpy(out, &f.rgba[i * 4], 4);
                out[4] = f.glass[i];
            };
            uint8_t pa[5], pb[5];
            for (int32_t y = y0 * S; y < y1 * S; ++y) {
                for (int32_t x = x0 * S; x < x1 * S; ++x) {
                    at(a, x, y, pa);
                    at(b, x, y, pb);
                    if (pa[3] == 0 && pb[3] == 0 && pa[4] == 0 && pb[4] == 0) {
                        continue;
                    }
                    ++*painted;
                    bool same = pa[4] == pb[4] && abs((int)pa[3] - (int)pb[3]) <= 32;
                    for (int32_t c = 0; c < 3 && same; ++c) {
                        same = abs((int)pa[c] * pa[3] / 255 - (int)pb[c] * pb[3] / 255) <= 32;
                    }
                    if (!same) {
                        ++*differ;
                    }
                }
            }
        }

        void Dump_Png(const std::string& name, const uint8_t* rgba, int32_t width, int32_t height) {
            const char* dir = antares::Get_Env("CAPTURE_DUMP");
            if (dir == nullptr || width <= 0 || height <= 0) {
                return;
            }
            const std::string path = std::string(dir) + "/" + name + ".png";
            stbi_write_png(path.c_str(), width, height, 4, rgba, width * 4);
        }
    } // namespace

    bool Capturing() {
        // The capture is the reference the native drawing is compared against (WP3.9 stage 1),
        // never shipped: on only with ANTARES_COMBAT_CAPTURE=1.
        static const bool on = [] {
            const char* value = antares::Get_Env("COMBAT_CAPTURE");
            return value != nullptr && strcmp(value, "1") == 0;
        }();
        return on && Animating() && render::capture::Available();
    }

    void Record_Beam2(int32_t start_x, int32_t start_y, int32_t end_x, int32_t end_y, int32_t x1, int32_t y1, int32_t x2, int32_t y2, int32_t frame_index, int32_t palette_base, int32_t style, int32_t sfx_sprite_id, int32_t wide_bolt_size_bonus) {
        if (!s_sound_collect) {
            return;
        }
        const int32_t ox = s_record_cx * 20, oy = s_record_cy * 20;
        std::string ramp = "[";
        for (int32_t i = 0; i < 16; ++i) {
            const auto& c = video::current_palette[(palette_base + i) & 0xFF];
            char rgb[24];
            snprintf(rgb, sizeof(rgb), "%s[%d,%d,%d]", i ? "," : "", c.r * 255 / 63, c.g * 255 / 63, c.b * 255 / 63);
            ramp += rgb;
        }
        ramp += "]";
        char json[512];
        snprintf(json, sizeof(json), "{\"frame\":%d,\"frame_index\":%d,\"style\":%d,\"start\":[%d,%d],\"end\":[%d,%d],\"from\":[%d,%d],\"to\":[%d,%d],\"palette_base\":%d,"
                                     "\"sfx_sprite_id\":%d,\"wide_bolt_size_bonus\":%d,\"ramp\":",
            s_sound_frame,
            frame_index,
            style,
            start_x + ox,
            start_y + oy,
            end_x + ox,
            end_y + oy,
            x1 + ox,
            y1 + oy,
            x2 + ox,
            y2 + oy,
            palette_base,
            sfx_sprite_id,
            wide_bolt_size_bonus);
        s_beam_records.push_back(std::string(json) + ramp + "}");
    }

    void Record_Strand(int32_t x1, int32_t y1, int32_t x2, int32_t y2, const uint8_t* colors, int32_t count) {
        beam_bench::Strand(x1, y1, x2, y2, colors, count);
        if (!s_sound_collect || s_beam_records.empty() && false) {
            return;
        }
        const int32_t ox = s_record_cx * 20, oy = s_record_cy * 20;
        std::string list = "[";
        for (int32_t i = 0; i < count; ++i) {
            list += (i ? "," : "") + std::to_string(colors[i]);
        }
        list += "]";
        char head[160];
        snprintf(head, sizeof(head), "{\"strand\":1,\"frame\":%d,\"a\":[%d,%d],\"b\":[%d,%d],\"colors\":", s_sound_frame, x1 + ox, y1 + oy, x2 + ox, y2 + oy);
        s_beam_records.push_back(std::string(head) + list + "}");
    }

    bool Capture_Sound(int16_t sound_id) {
        beam_bench::Sound(sound_id);
        if (!s_sound_recording) {
            return false;
        }
        if (s_sound_collect) {
            s_sounds.emplace_back(s_sound_frame, sound_id);
        }
        return true;
    }

    struct Beam_Capture::s_impl {
        bool active = false;
        int16_t from = 0, to = 0, non_ship = 0;
        int32_t wax = 0, way = 0, wtx = 0, wty = 0; // world positions (1x) the loop was given
        s_beam_fx_entry entries[16] = {};
        int16_t saved_cur_x = 0, saved_cur_y = 0;
        int16_t saved_near_x = 0, saved_near_y = 0, saved_mid_x = 0, saved_mid_y = 0, saved_far_x = 0, saved_far_y = 0;
        struct s_pass {
            e_pass kind;
            int16_t cx, cy;
        };
        std::vector<s_pass> passes;
        size_t pass = 0;
        int32_t frame = 0;
        std::vector<std::vector<s_world_frame>> pass_frames;
        // Comparison: legacy's own frames (window RGBA) and the background without the effect.
        std::vector<std::vector<uint8_t>> reference;
        std::vector<uint8_t> background;
        int32_t window_w = 0, window_h = 0;
        uint64_t reference_start = 0, reference_ms = 0;
        uint64_t capture_ns = 0, pass_start = 0;
        std::string ops, unported;
        int32_t tiles = 0;
        int32_t span_w = 0, span_h = 0;
        int32_t volley = 0;
        bool compare = false;
    };

    Beam_Capture::Beam_Capture(int16_t from, int16_t ax, int16_t ay, int16_t to, int16_t tx, int16_t ty, const s_beam_fx_entry* entries, int16_t non_ship_target)
        : impl_(new s_impl) {
        s_impl& m = *impl_;
        if (!Capturing() || entries == nullptr) {
            return;
        }
        m.active = true;
        m.from = from;
        m.to = to;
        m.non_ship = non_ship_target;
        m.wax = ax + MOX::cur_combat_x * 20;
        m.way = ay + MOX::cur_combat_y * 20;
        m.wtx = tx + MOX::cur_combat_x * 20;
        m.wty = ty + MOX::cur_combat_y * 20;
        memcpy(m.entries, entries, sizeof(m.entries));
        m.saved_cur_x = MOX::cur_combat_x;
        m.saved_cur_y = MOX::cur_combat_y;
        m.saved_near_x = MOX::combat_near_x;
        m.saved_near_y = MOX::combat_near_y;
        m.saved_mid_x = MOX::combat_mid_x;
        m.saved_mid_y = MOX::combat_mid_y;
        m.saved_far_x = MOX::combat_far_x;
        m.saved_far_y = MOX::combat_far_y;
        m.volley = ++s_volleys;
        m.compare = m.volley <= Env_Int("CAPTURE_COMPARE", 0);

        // The shooter's and target's centres, with 3 squares around them for the ships' size,
        // shields and impacts.
        int16_t ox = 0, oy = 0;
        COMBINIT::Ship_Center_Offsets(from, &ox, &oy);
        const int32_t acx = m.wax + ox, acy = m.way + oy;
        int32_t tcx = m.wtx, tcy = m.wty;
        if (non_ship_target == 0) {
            COMBINIT::Ship_Center_Offsets(to, &ox, &oy);
            tcx += ox;
            tcy += oy;
        }
        const int32_t sx0 = SDL_max(0, (SDL_min(acx, tcx) - 60) / 20);
        const int32_t sy0 = SDL_max(0, (SDL_min(acy, tcy) - 60) / 20);
        const int32_t sx1 = (SDL_max(acx, tcx) + 60) / 20 + 1;
        const int32_t sy1 = (SDL_max(acy, tcy) + 60) / 20 + 1;
        m.span_w = abs(acx - tcx) / 20;
        m.span_h = abs(acy - tcy) / 20;
        const int32_t max_x = SDL_max(0, MOX::combat_grid_width - COMBAT_GRID_VIEW_WIDTH);
        const int32_t max_y = SDL_max(0, MOX::combat_grid_height - COMBAT_GRID_VIEW_HEIGHT);
        // Tiles of 32 x 17 squares (the window's 351 rows hold 17 whole squares).
        for (int32_t y = sy0; y < sy1; y += 17) {
            for (int32_t x = sx0; x < sx1; x += 32) {
                m.passes.push_back({PASS_TILE, (int16_t)SDL_min(x, max_x), (int16_t)SDL_min(y, max_y)});
                ++m.tiles;
            }
        }
        m.compare = m.compare && m.tiles == 1;
        if (m.compare) {
            // Legacy's own frames at the tile's window (what legacy shows once it has snapped to
            // the volley), and the capture at the same window, before the tile pass.
            const s_impl::s_pass tile = m.passes.back();
            m.passes.insert(m.passes.begin(), {PASS_COMPARE, tile.cx, tile.cy});
            m.passes.insert(m.passes.begin(), {PASS_REFERENCE, tile.cx, tile.cy});
        }
        if (m.compare) {
            // The seam test: the same volley split at the middle between shooter and target.
            const int32_t mid = (acx + tcx) / 2 / 20;
            const int16_t cy = m.passes.back().cy;
            m.passes.push_back({PASS_SEAM, (int16_t)SDL_max(0, mid - 32), cy});
            m.passes.push_back({PASS_SEAM, (int16_t)SDL_min(mid, max_x), cy});
        }
        m.pass_frames.resize(m.passes.size());
    }

    Beam_Capture::~Beam_Capture() {
        if (impl_->active) {
            render::capture::End();
            s_sound_recording = false;
            MOX::cur_combat_x = impl_->saved_cur_x;
            MOX::cur_combat_y = impl_->saved_cur_y;
        }
        delete impl_;
    }

    bool Beam_Capture::Active() const {
        return impl_->active;
    }

    bool Beam_Capture::Reference_Pass() const {
        return impl_->active && impl_->passes[impl_->pass].kind == PASS_REFERENCE;
    }

    void Beam_Capture::Start_Pass(int16_t* ax, int16_t* ay, int16_t* tx, int16_t* ty, s_beam_fx_entry* entries) {
        s_impl& m = *impl_;
        if (!m.active) {
            return;
        }
        const s_impl::s_pass& p = m.passes[m.pass];
        MOX::cur_combat_x = p.cx;
        MOX::cur_combat_y = p.cy;
        *ax = (int16_t)(m.wax - p.cx * 20);
        *ay = (int16_t)(m.way - p.cy * 20);
        *tx = (int16_t)(m.wtx - p.cx * 20);
        *ty = (int16_t)(m.wty - p.cy * 20);
        memcpy(entries, m.entries, sizeof(m.entries));
        m.frame = 0;
        s_sound_frame = 0;
        s_sound_recording = true; // silent: the frontend plays the recorded sounds
        if (m.pass == 0) {
            s_sounds.clear();
        }
        bool first_capture = p.kind != PASS_REFERENCE;
        for (size_t i = 0; i < m.pass; ++i) {
            first_capture = first_capture && m.passes[i].kind == PASS_REFERENCE;
        }
        s_sound_collect = first_capture;
        if (first_capture) {
            s_beam_records.clear();
            s_record_cx = p.cx;
            s_record_cy = p.cy;
        }
        if (p.kind == PASS_REFERENCE) {
            video::Set_Page_Off();
            CMBTDRW1::Draw_Main_Combat_Screen();
            render::capture::Resolve_Window(&m.background, &m.window_w, &m.window_h);
            m.reference_start = SDL_GetTicks();
        } else {
            m.pass_start = SDL_GetTicksNS();
            render::capture::Begin(640, 351);
        }
    }

    void Beam_Capture::End_Frame() {
        s_impl& m = *impl_;
        if (!m.active) {
            return;
        }
        const s_impl::s_pass& p = m.passes[m.pass];
        if (p.kind == PASS_REFERENCE) {
            std::vector<uint8_t> window;
            int32_t w = 0, h = 0;
            render::capture::Resolve_Window(&window, &w, &h);
            m.reference.push_back(std::move(window));
        } else {
            render::capture::s_frame f;
            if (render::capture::Frame(&f)) {
                m.pass_frames[m.pass].push_back(To_World(f, p.cx, p.cy));
            } else {
                m.pass_frames[m.pass].emplace_back();
            }
        }
        ++m.frame;
        s_sound_frame = m.frame;
    }

    bool Beam_Capture::Next_Pass() {
        s_impl& m = *impl_;
        if (!m.active) {
            return false;
        }
        if (m.passes[m.pass].kind == PASS_REFERENCE) {
            m.reference_ms = SDL_GetTicks() - m.reference_start;
        } else {
            m.ops = render::capture::Ops();
            m.unported = render::capture::Unported();
            render::capture::End();
            m.capture_ns += SDL_GetTicksNS() - m.pass_start;
        }
        s_sound_recording = false;
        s_sound_collect = false;
        ++m.pass;
        if (m.pass >= m.passes.size()) {
            m.pass = m.passes.size() - 1;
            return false;
        }
        return true;
    }

    void Beam_Capture::Finish() {
        s_impl& m = *impl_;
        if (!m.active) {
            return;
        }
        s_sound_recording = false;
        MOX::cur_combat_x = m.saved_cur_x;
        MOX::cur_combat_y = m.saved_cur_y;
        MOX::combat_near_x = m.saved_near_x;
        MOX::combat_near_y = m.saved_near_y;
        MOX::combat_mid_x = m.saved_mid_x;
        MOX::combat_mid_y = m.saved_mid_y;
        MOX::combat_far_x = m.saved_far_x;
        MOX::combat_far_y = m.saved_far_y;
        const int32_t S = render::capture::Scale();

        // The tiles stitched frame by frame.
        std::vector<size_t> tiles, seams;
        size_t compare_pass = SIZE_MAX;
        for (size_t i = 0; i < m.passes.size(); ++i) {
            if (m.passes[i].kind == PASS_TILE) {
                tiles.push_back(i);
            } else if (m.passes[i].kind == PASS_SEAM) {
                seams.push_back(i);
            } else if (m.passes[i].kind == PASS_COMPARE) {
                compare_pass = i;
            }
        }
        size_t frames = 0;
        bool counts_agree = true;
        for (size_t t : tiles) {
            frames = SDL_max(frames, m.pass_frames[t].size());
            counts_agree = counts_agree && m.pass_frames[t].size() == m.pass_frames[tiles[0]].size();
        }
        auto stitch = [&](const std::vector<size_t>& from, size_t k) {
            std::vector<const s_world_frame*> parts;
            for (size_t t : from) {
                parts.push_back(k < m.pass_frames[t].size() ? &m.pass_frames[t][k] : nullptr);
            }
            return Stitch(parts);
        };
        s_capture_set set;
        set.x0 = INT32_MAX;
        set.y0 = INT32_MAX;
        set.x1 = INT32_MIN;
        set.y1 = INT32_MIN;
        uint64_t bytes = 0, glass_px = 0;
        for (size_t k = 0; k < frames; ++k) {
            s_world_frame f = stitch(tiles, k);
            if (f.width != 0) {
                set.x0 = SDL_min(set.x0, f.x);
                set.y0 = SDL_min(set.y0, f.y);
                set.x1 = SDL_max(set.x1, f.x + f.width / S);
                set.y1 = SDL_max(set.y1, f.y + f.height / S);
                bytes += f.rgba.size() + f.glass.size();
                for (uint8_t g : f.glass) {
                    glass_px += g != 0;
                }
            }
            set.frames.push_back(std::move(f));
        }
        if (set.x1 < set.x0) {
            set.x0 = set.y0 = set.x1 = set.y1 = 0;
        }
        // ANTARES_CAPTURE_DUMP_TILED=1: every stitched frame of volleys that needed several tiles.
        if (m.tiles > 1 && Env_Int("CAPTURE_DUMP_TILED", 0) != 0) {
            for (size_t k = 0; k < set.frames.size(); ++k) {
                const s_world_frame& f = set.frames[k];
                if (f.width != 0) {
                    char name[96];
                    snprintf(name, sizeof(name), "tiled_volley%d_frame%02zu_at_%d_%d", m.volley, k, f.x, f.y);
                    Dump_Png(name, f.rgba.data(), f.width, f.height);
                }
            }
            for (size_t t : tiles) {
                SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "capture: volley %d tile window at %d,%d squares", m.volley, (int)m.passes[t].cx, (int)m.passes[t].cy);
            }
        }

        // The comparison (ANTARES_CAPTURE_COMPARE): capture over the background against legacy's
        // own frames at the same window; the forced seam against the single-window capture.
        std::string compare_text;
        if (m.compare && compare_pass != SIZE_MAX) {
            const std::vector<s_world_frame>& cap = m.pass_frames[compare_pass];
            uint64_t differ = 0, effect = 0;
            uint64_t differ_glass = 0, differ_captured = 0, differ_outside = 0;
            const size_t n = SDL_min(cap.size(), m.reference.size());
            for (size_t k = 0; k < n; ++k) {
                std::vector<uint8_t> composite = m.background;
                if (cap[k].width != 0) {
                    render::capture::s_frame page;
                    page.x = cap[k].x - m.passes[compare_pass].cx * 20;
                    page.y = cap[k].y - m.passes[compare_pass].cy * 20;
                    page.width = cap[k].width;
                    page.height = cap[k].height;
                    page.rgba = cap[k].rgba;
                    page.glass = cap[k].glass;
                    render::capture::Composite(page, &composite, m.window_w);
                }
                const std::vector<uint8_t>& ref = m.reference[k];
                for (size_t i = 0; i + 3 < ref.size() && i + 3 < composite.size(); i += 4) {
                    const bool in_effect = memcmp(&ref[i], &m.background[i], 3) != 0 || memcmp(&composite[i], &m.background[i], 3) != 0;
                    if (!in_effect) {
                        continue;
                    }
                    ++effect;
                    if (abs((int)ref[i] - (int)composite[i]) > 24 || abs((int)ref[i + 1] - (int)composite[i + 1]) > 24 ||
                        abs((int)ref[i + 2] - (int)composite[i + 2]) > 24) {
                        ++differ;
                        // Which part of the capture the pixel is in (window pixel -> frame pixel).
                        const int32_t S4 = render::capture::Scale();
                        const int32_t wx = (int32_t)((i / 4) % (size_t)m.window_w);
                        const int32_t wy = (int32_t)((i / 4) / (size_t)m.window_w);
                        const int32_t fx = wx - (cap[k].x - m.passes[compare_pass].cx * 20) * S4;
                        const int32_t fy = wy - (cap[k].y - m.passes[compare_pass].cy * 20) * S4;
                        if (cap[k].width != 0 && fx >= 0 && fy >= 0 && fx < cap[k].width && fy < cap[k].height) {
                            const size_t fi = (size_t)fy * cap[k].width + fx;
                            if (cap[k].glass[fi] != 0) {
                                ++differ_glass;
                            } else if (cap[k].rgba[fi * 4 + 3] != 0) {
                                ++differ_captured;
                            } else {
                                ++differ_outside;
                            }
                        } else {
                            ++differ_outside;
                        }
                    }
                }
                // ANTARES_CAPTURE_DUMP_ALL=v1,v2: every frame of those volleys, else the middle one.
                const char* all = antares::Get_Env("CAPTURE_DUMP_ALL");
                const std::string tag = "," + std::to_string(m.volley) + ",";
                const bool every = all != nullptr && ("," + std::string(all) + ",").find(tag) != std::string::npos;
                if (k == n / 2 || every) {
                    char num[16];
                    snprintf(num, sizeof(num), "%02zu", k);
                    const std::string base = "volley" + std::to_string(m.volley) + "_frame" + num;
                    Dump_Png(base + "_legacy", ref.data(), m.window_w, m.window_h);
                    Dump_Png(base + "_capture_over_bg", composite.data(), m.window_w, m.window_h);
                    Dump_Png(base + "_background", m.background.data(), m.window_w, m.window_h);
                    if (cap[k].width != 0) {
                        Dump_Png(base + "_capture", cap[k].rgba.data(), cap[k].width, cap[k].height);
                    }
                }
            }
            char text[256];
            snprintf(text, sizeof(text), " compare: frames legacy %zu capture %zu, effect px %llu, differ %.2f%% (glass %.2f%%, captured %.2f%%, outside the capture %.2f%%), legacy %llu ms (%.1f ms/frame)", m.reference.size(), cap.size(), (unsigned long long)effect, effect != 0 ? 100.0 * differ / effect : 0.0, effect != 0 ? 100.0 * differ_glass / effect : 0.0, effect != 0 ? 100.0 * differ_captured / effect : 0.0, effect != 0 ? 100.0 * differ_outside / effect : 0.0, (unsigned long long)m.reference_ms, m.reference.empty() ? 0.0 : (double)m.reference_ms / m.reference.size());
            compare_text = text;
            if (seams.size() == 2 && !tiles.empty()) {
                uint64_t seam_differ = 0, seam_painted = 0;
                for (size_t k = 0; k < frames; ++k) {
                    const s_world_frame one = stitch(tiles, k);
                    const s_world_frame split = stitch(seams, k);
                    uint64_t frame_differ = 0, frame_painted = 0;
                    World_Diff(one, split, &frame_differ, &frame_painted);
                    seam_differ += frame_differ;
                    seam_painted += frame_painted;
                    const char* all = antares::Get_Env("CAPTURE_DUMP_ALL");
                    const bool every = all != nullptr && ("," + std::string(all) + ",").find("," + std::to_string(m.volley) + ",") != std::string::npos;
                    if ((k == frames / 2 || every) && split.width != 0) {
                        char num[16];
                        snprintf(num, sizeof(num), "%02zu", k);
                        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION, "capture: volley %d seam frame %zu: differ %llu of %llu px (one at %d,%d %dx%d, split at %d,%d %dx%d)", m.volley, k, (unsigned long long)frame_differ, (unsigned long long)frame_painted, one.x, one.y, one.width, one.height, split.x, split.y, split.width, split.height);
                        Dump_Png("volley" + std::to_string(m.volley) + "_seam_split_" + num, split.rgba.data(), split.width, split.height);
                        if (one.width != 0) {
                            Dump_Png("volley" + std::to_string(m.volley) + "_seam_one_" + num, one.rgba.data(), one.width, one.height);
                        }
                    }
                }
                snprintf(text, sizeof(text), "; seam (split at %d): differ %.2f%% of %llu px", (int)m.passes[seams[1]].cx, seam_painted != 0 ? 100.0 * seam_differ / seam_painted : 0.0, (unsigned long long)seam_painted);
                compare_text += text;
            }
        }

        std::string weapons;
        for (int32_t e = 0; e < 10 && m.entries[e].weapon_id != 0; ++e) {
            weapons += (weapons.empty() ? "" : ",") + std::to_string(m.entries[e].weapon_id);
        }
        // ANTARES_CAPTURE_DUMP_WEAPONS=7,10: volleys firing those weapons, every stitched frame
        // (PNG named with its world position) and the Draw_Beam2 calls (JSON).
        if (const char* want = antares::Get_Env("CAPTURE_DUMP_WEAPONS")) {
            bool match = false;
            for (int32_t e = 0; e < 10 && m.entries[e].weapon_id != 0; ++e) {
                match = match || ("," + std::string(want) + ",").find("," + std::to_string(m.entries[e].weapon_id) + ",") != std::string::npos;
            }
            const char* dir = antares::Get_Env("CAPTURE_DUMP");
            if (match && dir != nullptr) {
                for (size_t k = 0; k < set.frames.size(); ++k) {
                    const s_world_frame& f = set.frames[k];
                    if (f.width != 0) {
                        char name[96];
                        snprintf(name, sizeof(name), "w_volley%d_frame%02zu_at_%d_%d", m.volley, k, f.x, f.y);
                        Dump_Png(name, f.rgba.data(), f.width, f.height);
                    }
                }
                const std::string path = std::string(dir) + "/w_volley" + std::to_string(m.volley) + "_beams.json";
                if (FILE* out = antares::utf8::Open(path.c_str(), "w")) {
                    fprintf(out, "{\"volley\":%d,\"weapons\":[%s],\"scale\":%d,\"calls\":[\n", m.volley, weapons.c_str(), S);
                    for (size_t i = 0; i < s_beam_records.size(); ++i) {
                        fprintf(out, "%s%s\n", s_beam_records[i].c_str(), i + 1 < s_beam_records.size() ? "," : "");
                    }
                    fprintf(out, "]}\n");
                    fclose(out);
                }
            }
        }
        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION,
            "capture: volley %d weapons %s ship %d -> %d%s: span %dx%d squares, %d tile(s), %zu frames%s, %.1f ms, %llu KB, glass px %llu, tables %zu, sounds %zu; ops %s; unported %s;%s",
            m.volley,
            weapons.c_str(),
            (int)m.from,
            (int)m.to,
            m.non_ship != 0 ? " (missile)" : "",
            m.span_w,
            m.span_h,
            m.tiles,
            frames,
            counts_agree ? "" : " (tile frame counts differ)",
            (double)m.capture_ns / 1e6,
            (unsigned long long)(bytes / 1024),
            (unsigned long long)glass_px,
            render::capture::Tables().size(),
            s_sounds.size(),
            m.ops.c_str(),
            m.unported.empty() ? "none" : m.unported.c_str(),
            compare_text.c_str());

        const int32_t id = s_capture_next++;
        char json[256];
        std::string sounds = "[";
        for (size_t i = 0; i < s_sounds.size(); ++i) {
            sounds += (i ? "," : "") + std::string("[") + std::to_string(s_sounds[i].first) + "," + std::to_string(s_sounds[i].second) + "]";
        }
        sounds += "]";
        snprintf(json, sizeof(json), "{\"lbx\":\"capture\",\"entry\":%d,\"x\":%d,\"y\":%d,\"frames\":%zu,\"glass_px\":%llu,", id, set.x0, set.y0, set.frames.size(), (unsigned long long)glass_px);
        s_beam_capture_json = std::string(json) + "\"sounds\":" + sounds + "}";
        s_captures[id] = std::move(set);
        while (s_captures.size() > 48) {
            s_captures.erase(s_captures.begin());
        }
        m.active = false;
        Beam(m.from, (int16_t)(m.wax - MOX::cur_combat_x * 20), (int16_t)(m.way - MOX::cur_combat_y * 20), m.to, (int16_t)(m.wtx - MOX::cur_combat_x * 20), (int16_t)(m.wty - MOX::cur_combat_y * 20), m.non_ship, m.entries);
    }

    bool Export_Capture(int32_t entry, sprites::s_sprite* out) {
        auto it = s_captures.find(entry);
        if (it == s_captures.end()) {
            out->error = "no such capture";
            return false;
        }
        const s_capture_set& set = it->second;
        const int32_t S = render::capture::Scale();
        out->lbx = "capture";
        out->entry = entry;
        out->width = SDL_max(1, set.x1 - set.x0);
        out->height = SDL_max(1, set.y1 - set.y0);
        out->scale = S;
        out->hd = true;
        for (const s_world_frame& f : set.frames) {
            sprites::s_frame frame;
            if (f.width == 0) {
                frame.width = S;
                frame.height = S;
                frame.rgba.assign((size_t)S * S * 4, 0);
            } else {
                frame.width = f.width;
                frame.height = f.height;
                frame.origin_x = f.x - set.x0;
                frame.origin_y = f.y - set.y0;
                frame.rgba = f.rgba;
            }
            out->frames.push_back(std::move(frame));
        }
        return true;
    }

} // namespace antares::combat
