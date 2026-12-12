#pragma once
#include "Weighting.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

namespace al {
struct Stereo { float left = 0, right = 0; };
inline double db(double amplitude) noexcept {
    return amplitude > 0 ? 20 * std::log10(amplitude) : -INFINITY;
}

// One entry per 100 ms. Accumulate energy before converting to decibels.
struct Energy {
    double sum = 0, weighted = 0;
    unsigned frames = 0;
};
class Meter {
    std::array<Energy, 30> history{};
    Energy partial{};
    unsigned next = 0;
    Weighting left, right;
public:
    explicit Meter(unsigned rate) : left(rate), right(rate) {}
    void add(Stereo x) noexcept {
        partial.sum += (double(x.left)*x.left + double(x.right)*x.right) * .5;
        double l = left.run(x.left), r = right.run(x.right);
        partial.weighted += l*l + r*r;
        ++partial.frames;
    }
    void commit() noexcept {
        history[next] = partial;
        partial = {};
        next = (next + 1) % history.size();
    }
    Energy window(unsigned blocks) const noexcept {
        Energy total{};
        for (unsigned i = 0; i < blocks; ++i) {
            const auto &entry = history[(next + 29 - i) % 30];
            total.sum += entry.sum;
            total.weighted += entry.weighted;
            total.frames += entry.frames;
        }
        return total;
    }
    double lufs(unsigned blocks) const noexcept {
        auto total = window(blocks);
        return total.weighted > 0 ? -.691 + 10*std::log10(total.weighted/total.frames) : -INFINITY;
    }
    double rms(unsigned blocks = 4) const noexcept {
        auto total = window(blocks);
        return total.frames ? db(std::sqrt(total.sum / total.frames)) : -INFINITY;
    }
};

class Limiter {
    struct Peak { uint64_t index; double value; };
    std::vector<Stereo> delay;
    std::vector<Peak> peaks;
    size_t head = 0, count = 0;
    uint64_t frame = 0;
    double gain = 1;
    const double release;
public:
    static constexpr double ceiling = 0.8912509381337456; // -1 dBFS
    explicit Limiter(unsigned rate)
        : delay(std::max(1L, std::lround(.005 * rate))), peaks(delay.size()+1),
          release(std::exp(-1.0 / (.1 * rate))) {}
    double reduction() const noexcept { return -db(gain); }
    Stereo process(Stereo x) noexcept {
        const size_t n = delay.size(), capacity = peaks.size();
        // Keep the delayed frame in the closed interval [frame-N, frame].
        if (count && peaks[head].index + n < frame) {
            head = (head+1) % capacity;
            --count;
        }
        const double peak = std::max(std::abs(x.left), std::abs(x.right));
        while (count && peaks[(head+count-1)%capacity].value <= peak) --count;
        peaks[(head+count)%capacity] = {frame, peak};
        ++count;
        double required = ceiling / std::max(ceiling, peaks[head].value);
        gain = std::min(required, 1 - (1-gain)*release);
        Stereo y = delay[frame % n];
        delay[frame % n] = x;
        ++frame;
        return {float(y.left*gain), float(y.right*gain)};
    }
};
}
