#pragma once
#include "Leveler.hpp"

namespace al {
struct Preset {
    double strength, boost, deadZone, ratio;
};
constexpr Preset presets[] = {{.65,6,2,1}, {1,12,1.5,2}, {1,15,.5,4}};

class Compressor {
    const double attack, release;
    double reduction = 0;
public:
    explicit Compressor(unsigned rate)
        : attack(-std::expm1(-1/(.010*rate))), release(-std::expm1(-1/(.250*rate))) {}
    double reductionDB() const noexcept { return reduction; }

    Stereo process(Stereo x, double ratio) noexcept {
        if (ratio == 1 && reduction == 0) return x;
        const double peak = std::max(std::abs(x.left),std::abs(x.right));
        // Positive attenuation in dB, threshold -18, soft knee +/-3.
        double desired = 0;
        if (ratio > 1 && peak > 0) {
            double over = db(peak)+18;
            if (over > -3) {
                double knee = over >= 3 ? over : (over+3)*(over+3)/12;
                desired = (1-1/ratio)*knee;
            }
        }
        reduction += (desired-reduction)*(desired > reduction ? attack : release);
        if (reduction < 1e-10) reduction = 0;
        double scale = std::pow(10.,-reduction/20);
        return {float(x.left*scale),float(x.right*scale)};
    }
};
}
