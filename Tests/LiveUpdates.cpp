// Single producer / single consumer in each direction. No access to system audio.
#include "Leveler.h"
#include <array>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <thread>

int main() {
    auto dsp = al_dsp_create(48000, 256);
    assert(dsp);
    constexpr uint64_t finalRevision = 20000;
    std::atomic<bool> stop{false};
    std::thread audio([&] {
        std::array<float,512> samples;
        while (!stop.load()) {
            samples.fill(.15f);
            assert(al_dsp_process(dsp,samples.data(),256));
            for (float sample : samples) assert(std::isfinite(sample) && std::abs(sample) <= .891252);
        }
    });
    uint64_t next = 1, applied = 0;
    ALMetrics metrics{};
    auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(25);
    while (applied < finalRevision) {
        assert(std::chrono::steady_clock::now() < deadline);
        if (next <= finalRevision) {
            uint32_t mode = next % 3;
            ALParams p{-30.0 + double(next%19), mode, uint32_t(next%2), uint32_t(next%16), next};
            if (al_dsp_publish(dsp,p)) ++next;
        }
        if (al_dsp_read(dsp,&metrics)) {
            assert(metrics.revision >= applied && metrics.revision < next);
            applied = metrics.revision;
        }
        std::this_thread::yield();
    }
    stop.store(true);
    audio.join();
    al_dsp_destroy(dsp);
    std::printf("Live queue confirmed final revision %llu\n", (unsigned long long)applied);
}
