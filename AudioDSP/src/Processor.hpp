#pragma once
#include "Compressor.hpp"
#include "../include/Leveler.h"

namespace al {
class Processor {
    Meter input, output;
    Compressor compressor;
    Preset preset = presets[1];
    double ratio = 1;
    Limiter limiter;
    unsigned rate, untilUpdate, block = 0, warm = 0;
    uint64_t frames = 0, invalid = 0, revision = 0;
    double gainDB = 0, gain = 1, step = 0;
    double peakIn = 0, peakOut = 0;
    double target = -18;
    ALMetrics latest{};

    void control(unsigned elapsed) noexcept {
        double desired = gainDB;
        double tau = 3;
        // Keep the last gain across gaps. Exclude silent blocks from the
        // next estimate, but honor a lower boost cap even while paused.
        if (input.rms(1) < -55) {
            warm = 0;
        } else {
            warm = std::min(30u, warm+1);
            if (warm >= 4) {
                double momentary = input.lufs(4);
                double measured = warm < 30 ? momentary : input.lufs(30);
                if (momentary > measured + 6) measured = momentary;
                if (std::isfinite(measured)) {
                    double error = target - measured;
                    desired = std::copysign(preset.strength*std::max(0.,std::abs(error)-preset.deadZone),error);
                    desired = std::clamp(desired,-24.,preset.boost);
                    tau = desired < gainDB ? .25 : 2.;
                }
            }
        }
        desired = std::min(desired, preset.boost);
        double alpha = -std::expm1(-double(elapsed)/rate/tau);
        gainDB += alpha*(desired-gainDB);
        // Carry fractional frames through the 10 Hz control clock.
        uint64_t tick = (frames*10 + 9) / rate;
        untilUpdate = static_cast<unsigned>((tick+1)*rate/10 - frames);
        step = (std::pow(10.,gainDB/20)-gain) / untilUpdate;
    }
public:
    explicit Processor(unsigned hz) : input(hz), output(hz), compressor(hz), limiter(hz), rate(hz), untilUpdate(hz/10) {}
    void configure(ALParams p) noexcept {
        if (p.mode > 2 || !(p.targetLUFS >= -30 && p.targetLUFS <= -12)) return;
        target = p.targetLUFS;
        preset = presets[p.mode];
        preset.boost = std::min(preset.boost, double(p.boostLimit));
        revision = p.revision;
        ratio = p.compression ? preset.ratio : 1;
    }
    const ALMetrics &metrics() const noexcept { return latest; }

    Stereo process(Stereo x) noexcept {
        for (auto p : {&x.left,&x.right}) {
            if (!std::isfinite(*p) || std::abs(*p) > 1e30f) { *p = 0; ++invalid; }
        }
        input.add(x);
        peakIn = std::max({peakIn,std::abs(double(x.left)),std::abs(double(x.right))});
        gain += step;
        // Preserve compression through digital silence. Keep clocking the
        // lookahead limiter so its delayed samples drain and peaks stay safe.
        Stereo linked = (x.left == 0 && x.right == 0 && ratio > 1)
            ? Stereo{} : compressor.process({float(x.left*gain),float(x.right*gain)},ratio);
        Stereo y = limiter.process(linked);
        if (frames < rate/50) {
            float fade = float(frames+1)/(rate/50);
            y.left *= fade;
            y.right *= fade;
        }
        output.add(y);
        peakOut = std::max({peakOut,std::abs(double(y.left)),std::abs(double(y.right))});
        ++frames;
        ++block;
        if (--untilUpdate == 0) {
            input.commit();
            output.commit();
            unsigned window = frames < rate*3 ? 4 : 30;
            latest = {input.rms(),output.rms(),input.lufs(window),output.lufs(window),
                      db(gain),limiter.reduction(),db(peakIn),db(peakOut),compressor.reductionDB(),frames,invalid,revision};
            control(block);
            block = 0;
            peakIn = peakOut = 0;
        }
        return y;
    }
};
}
