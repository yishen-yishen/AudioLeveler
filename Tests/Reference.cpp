#include "Leveler.hpp"
#include <ebur128.h>
#include <cassert>
#include <cstdio>

int main() {
    double worst = 0;
    for (unsigned rate : {44100,48000,96000}) {
        for (unsigned hz : {50, 1000, 8000}) {
            auto *ref = ebur128_init(2, rate, EBUR128_MODE_S);
            assert(ref);
            al::Meter meter(rate);
            std::vector<float> samples(rate/10 * 2);
            for (unsigned block = 0; block < 60; ++block) {
                for (unsigned i = 0; i < rate/10; ++i) {
                    float x = (block < 35 ? .1 : .4)*std::sin(2*M_PI*hz*i/rate);
                    samples[2*i] = x;
                    samples[2*i+1] = -.6f*x;
                    meter.add({x,-.6f*x});
                }
                meter.commit();
                assert(!ebur128_add_frames_float(ref,samples.data(),rate/10));
                double value;
                if (block >= 3) {
                    assert(!ebur128_loudness_momentary(ref,&value));
                    worst = std::max(worst,std::abs(value-meter.lufs(4)));
                    assert(std::isfinite(meter.lufs(4)) && std::isfinite(value));
                }
                if (block >= 29) {
                    assert(!ebur128_loudness_shortterm(ref,&value));
                    worst = std::max(worst,std::abs(value-meter.lufs(30)));
                    assert(std::isfinite(meter.lufs(30)) && std::isfinite(value));
                }
            }
            ebur128_destroy(&ref);
        }
    }
    std::printf("max error %.9g LU\n",worst);
    assert(worst <= .3);
}
