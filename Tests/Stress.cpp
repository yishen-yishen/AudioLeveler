// Accelerated synthetic DSP test. No HAL, output device or captured PCM.
#include "Leveler.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <vector>

int main() {
    using Clock = std::chrono::steady_clock;
    constexpr unsigned rate = 48000, frames = 256, seconds = 1800;
    constexpr unsigned blocks = seconds*rate/frames;
    ALDSP *d = al_dsp_create(rate, frames);
    if (!d || !al_dsp_publish(d,{-18,1,1,15,0})) return 1;
    std::vector<double> times(blocks);
    std::array<float,2*frames> buf{}, source{};
    for (unsigned i = 0; i < frames; ++i) {
        source[2*i] = std::sin(2*3.141592653589793*5*i/frames);
        source[2*i+1] = .5f*source[2*i];
    }
    ALMetrics m{};
    double peak = 0;
    for (unsigned b=0; b<blocks; ++b) {
        float amplitude = (b/1500)%2 ? .025f : 1.25f;
        for (unsigned i=0; i<buf.size(); ++i) buf[i] = source[i]*amplitude;
        auto before = Clock::now();
        if (!al_dsp_process(d,buf.data(),frames)) return 2;
        times[b] = std::chrono::duration<double,std::micro>(Clock::now()-before).count();
        al_dsp_read(d,&m);
        for (unsigned i=0; i<frames; ++i) {
            if (!std::isfinite(buf[2*i]) || buf[2*i+1] != .5f*buf[2*i]) return 3;
            peak = std::max(peak,std::abs(double(buf[2*i])));
        }
    }
    al_dsp_destroy(d);
    std::sort(times.begin(),times.end());
    const double p99 = times[blocks*99/100];
    std::printf("%llu frames, peak %.6f dBFS, DSP p99 %.2f us (%.3f%% of block)\n",
                (unsigned long long)m.frames,20*std::log10(peak),p99,p99*rate/frames/10000);
    return m.invalid || m.frames != rate*seconds || peak > .891252;
}
