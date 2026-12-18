#pragma once
// Battle at Antares (play-test item 97, 2026-12-18): Do_Auto_Ship_Turn's weapon loop moves on to
// the next weapon only when one is skipped or finds no target. Get_Current_Target picks a target
// any active weapon with shots has in arc and range, but Fire_Ship also asks
// Target_Is_Legal_For_Weapon (a special weapon at the planet, a bomb or an anti-missile rocket at a
// ship, an ion weapon at a monster): when the only such weapon is refused, nothing fires, nothing
// changes, and the same pass runs again forever (the battle hangs on an Auto ship, still drawing).
//
// The guard compares the battle before and after a pass: the ships, the flyers and the random seed.
// A pass that changed none of them will run again exactly the same, so the original would never
// leave the loop; only then does the loop move on to the next weapon. Every battle the original
// finishes plays out the same.

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

namespace CMBTAI {

    class s_pass_state {
      public:
        void Take(const void* ships, size_t ship_bytes, const void* flyers, size_t flyer_bytes, uint32_t seed) {
            bytes_.resize(ship_bytes + flyer_bytes);
            if (ship_bytes != 0 && ships != nullptr) {
                memcpy(bytes_.data(), ships, ship_bytes);
            }
            if (flyer_bytes != 0 && flyers != nullptr) {
                memcpy(bytes_.data() + ship_bytes, flyers, flyer_bytes);
            }
            ship_bytes_ = ship_bytes;
            has_flyers_ = flyers != nullptr;
            seed_ = seed;
            taken_ = true;
        }

        // The battle is as it was when taken: nothing at all happened since.
        bool Unchanged(const void* ships, size_t ship_bytes, const void* flyers, size_t flyer_bytes, uint32_t seed) const {
            if (!taken_ || seed != seed_ || ship_bytes != ship_bytes_ || bytes_.size() != ship_bytes + flyer_bytes ||
                (flyers != nullptr) != has_flyers_) {
                return false;
            }
            if (ship_bytes != 0 && (ships == nullptr || memcmp(bytes_.data(), ships, ship_bytes) != 0)) {
                return false;
            }
            return flyer_bytes == 0 || flyers == nullptr || memcmp(bytes_.data() + ship_bytes, flyers, flyer_bytes) == 0;
        }

      private:
        std::vector<uint8_t> bytes_;
        size_t ship_bytes_ = 0;
        bool has_flyers_ = false;
        uint32_t seed_ = 0;
        bool taken_ = false;
    };

} // namespace CMBTAI
