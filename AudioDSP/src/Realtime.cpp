#include "Processor.hpp"
#include <atomic>
#include <new>

namespace {
template<class T, unsigned N> class Queue {
    static_assert(std::atomic<unsigned>::is_always_lock_free);
    std::array<T,N> entries{};
    std::atomic<unsigned> write{0}, read{0};
public:
    bool push(T item) noexcept {
        unsigned index = write.load(std::memory_order_relaxed);
        unsigned next = (index+1)%N;
        if (next == read.load(std::memory_order_acquire)) return false;
        entries[index] = item;
        write.store(next,std::memory_order_release);
        return true;
    }
    bool latest(T &item) noexcept {
        unsigned end = write.load(std::memory_order_acquire);
        if (read.load(std::memory_order_relaxed) == end) return false;
        item = entries[(end+N-1)%N];
        read.store(end,std::memory_order_release);
        return true;
    }
};
}

struct ALDSP {
    al::Processor processor;
    uint32_t capacity;
    Queue<ALParams,8> params;
    Queue<ALMetrics,16> metrics;
    ALDSP(uint32_t rate, uint32_t size) : processor(rate), capacity(size) {}
};

ALDSP *al_dsp_create(uint32_t rate, uint32_t capacity) {
    if (rate < 8000 || rate > 384000 || !capacity || capacity > 65536) return nullptr;
    try { return new ALDSP(rate, capacity); }
    catch (const std::bad_alloc &) { return nullptr; }
}
void al_dsp_destroy(ALDSP *d) { delete d; }
int al_dsp_publish(ALDSP *d, ALParams p) {
    return d && p.boostLimit <= 15 && p.mode <= 2 && p.compression <= 1 && p.targetLUFS >= -30 && p.targetLUFS <= -12 && d->params.push(p);
}
int al_dsp_read(ALDSP *d, ALMetrics *m) {
    return d && m && d->metrics.latest(*m);
}
int al_dsp_process(ALDSP *d, float *stereo, uint32_t frames) {
    if (!d || !stereo || !frames || frames > d->capacity) return 0;
    ALParams p;
    if (d->params.latest(p)) d->processor.configure(p);
    auto &processor = d->processor;
    auto previous = processor.metrics().frames;
    for (uint32_t i=0; i<frames; ++i) {
        auto y = processor.process({stereo[2*i],stereo[2*i+1]});
        stereo[2*i] = y.left;
        stereo[2*i+1] = y.right;
    }
    if (processor.metrics().frames != previous) d->metrics.push(processor.metrics());
    return 1;
}
