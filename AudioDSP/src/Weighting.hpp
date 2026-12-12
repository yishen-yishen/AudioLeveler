#pragma once
#include <cmath>

namespace al {
class Weighting {
    struct Section {
        double b0,b1,b2,a1,a2;
        double z1 = 0, z2 = 0;
        double run(double x) noexcept {
            double y = b0*x + z1;
            z1 = b1*x - a1*y + z2;
            z2 = b2*x - a2*y;
            if (std::abs(z1) < 1e-30) z1 = 0;
            if (std::abs(z2) < 1e-30) z2 = 0;
            return y;
        }
    };
    Section shelf, highpass;
public:
    explicit Weighting(unsigned rate) {
        // BS.1770 pre-filter and RLB stage, bilinear transform at the device rate.
        double k = std::tan(M_PI * 1681.974450955533 / rate);
        double t = k / .7071752369554196;
        double d = 1 + t + k*k;
        double h = std::pow(10., 3.999843853973347/20);
        double b = std::pow(h, .4996667741545416);
        shelf = {(h+b*t+k*k)/d, 2*(k*k-h)/d, (h-b*t+k*k)/d,
                 2*(k*k-1)/d, (1-t+k*k)/d};
        k = std::tan(M_PI * 38.13547087602444 / rate);
        t = k / .5003270373238773;
        d = 1 + t + k*k;
        highpass = {1,-2,1,2*(k*k-1)/d,(1-t+k*k)/d};
    }
    double run(double x) noexcept { return highpass.run(shelf.run(x)); }
};
}
