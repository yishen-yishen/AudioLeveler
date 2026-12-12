#include "AudioDSP.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <new>

static_assert(std::atomic<float>::is_always_lock_free &&
              std::atomic<UInt64>::is_always_lock_free);

struct ALContext {
    UInt32 skip, capacity, ramp;
    bool planarIn, planarOut;
    std::atomic<float> requested{1};
    std::atomic<UInt64> ticks{0}, errors{0}, active{0};
    float gain = 0, target = 0;
    UInt32 remaining = 0;
    ALDSP *dsp = nullptr;
    float *scratch = nullptr;
    ~ALContext() {
        al_dsp_destroy(dsp);
        delete[] scratch;
    }
};

ALContext *al_create(UInt32 skip, bool in, bool out, UInt32 capacity, UInt32 ramp) {
    if (skip > 128 || !capacity || !ramp) return nullptr;
    return new (std::nothrow) ALContext{skip, capacity, ramp, in, out};
}
// Called once before IOProc registration. The session owns all allocations.
bool al_prepare_leveler(ALContext *c, UInt32 rate, ALParams params) {
    if (!c || c->dsp || c->scratch) return false;
    c->dsp = al_dsp_create(rate,c->capacity);
    if (!al_dsp_publish(c->dsp,params)) return false;
    c->scratch = new (std::nothrow) float[2*c->capacity]();
    return c->scratch != nullptr;
}
int al_update(ALContext *c, ALParams params) {
    return c && al_dsp_publish(c->dsp,params);
}
int al_metrics(ALContext *c, ALMetrics *metrics) {
    return c && al_dsp_read(c->dsp,metrics);
}
void al_gain(ALContext *c, float g) {
    if (g == 0 || g == .5f || g == 1) c->requested.store(g, std::memory_order_relaxed);
}
UInt64 al_ticks(ALContext *c) { return c->ticks.load(); }
UInt64 al_errors(ALContext *c) { return c->errors.load(); }
// Caller must successfully unregister before attempting release.
bool al_release(ALContext *c) {
    if (c->active.load()) return false;
    delete c;
    return true;
}

static UInt32 frames(const AudioBufferList *list, UInt32 skip, bool planar) noexcept {
    if (!list || list->mNumberBuffers != skip + (planar ? 2 : 1)) return 0;
    const UInt32 channels = planar ? 1 : 2;
    const auto bytes = list->mBuffers[skip].mDataByteSize;
    if (bytes % (channels * sizeof(float))) return 0;
    for (UInt32 i = skip; i < list->mNumberBuffers; ++i) {
        const auto &b = list->mBuffers[i];
        if (!b.mData || uintptr_t(b.mData) % alignof(float) ||
            b.mNumberChannels != channels || b.mDataByteSize != bytes) return 0;
    }
    return bytes / (channels * sizeof(float));
}

OSStatus al_render(AudioDeviceID, const AudioTimeStamp *, const AudioBufferList *in,
                   const AudioTimeStamp *, AudioBufferList *out, const AudioTimeStamp *, void *raw) {
    auto *c = static_cast<ALContext *>(raw);
    if (c) ++c->active;
    if (out) for (UInt32 i = 0; i < out->mNumberBuffers; ++i) {
        auto &b = out->mBuffers[i];
        if (b.mData) std::memset(b.mData, 0, b.mDataByteSize);
    }
    if (!c) return noErr;
    const auto n = frames(in, c->skip, c->planarIn);
    if (!n || n > c->capacity || n != frames(out, 0, c->planarOut)) {
        ++c->errors;
    } else if (c->dsp) {
        for (UInt32 ch=0; ch<2; ++ch) {
            auto src = static_cast<const float *>(in->mBuffers[c->skip+(c->planarIn ? ch : 0)].mData);
            for (UInt32 i=0; i<n; ++i)
                c->scratch[2*i+ch] = src[c->planarIn ? i : 2*i+ch];
        }
        if (al_dsp_process(c->dsp,c->scratch,n)) {
            for (UInt32 ch=0; ch<2; ++ch) {
                auto dst = static_cast<float *>(out->mBuffers[c->planarOut ? ch : 0].mData);
                for (UInt32 i=0; i<n; ++i)
                    dst[c->planarOut ? i : 2*i+ch] = c->scratch[2*i+ch];
            }
            ++c->ticks;
        } else {
            ++c->errors;
        }
    } else {
        const auto g = c->requested.load(std::memory_order_relaxed);
        if (g != c->target) {
            c->target = g;
            c->remaining = c->ramp;
        }
        for (UInt32 i = 0; i < n; ++i) {
            if (c->remaining) {
                c->gain += (g - c->gain) / c->remaining;
                if (!--c->remaining) c->gain = g;
            }
            for (UInt32 ch = 0; ch < 2; ++ch) {
                const auto &src = in->mBuffers[c->skip + (c->planarIn ? ch : 0)];
                auto &dst = out->mBuffers[c->planarOut ? ch : 0];
                float x = static_cast<const float *>(src.mData)[c->planarIn ? i : 2*i + ch];
                static_cast<float *>(dst.mData)[c->planarOut ? i : 2*i + ch] =
                    std::isfinite(x) ? x * c->gain : 0;
            }
        }
        ++c->ticks;
    }
    --c->active;
    return noErr;
}
AudioDeviceIOProc al_callback() { return al_render; }
