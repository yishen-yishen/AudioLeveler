#include "Leveler.hpp"
#include <cassert>
#include <cstdio>
using namespace al;

static void testMeter(unsigned rate) {
    Meter m(rate);
    for (unsigned i = 0; i < rate; ++i) {
        float v = std::pow(10., -.3)*std::sin(2*M_PI*1000*i/rate);
        m.add({v,v});
        if ((i+1) % (rate/10) == 0) m.commit();
    }
    assert(std::abs(m.rms()+9.0103)<.1);
}

static void testLimiter(unsigned rate) {
    Limiter limiter(rate);
    unsigned n = std::lround(rate*.005);
    for (unsigned i = 0; i < rate; ++i) {
        float x = i == 127 || i == 512 ? 8 : i >= 1024 ? 2 : 0;
        auto y = limiter.process({x*.25f,-x});
        assert(std::abs(y.right) <= Limiter::ceiling + 1e-6);
        assert(y.left == -.25f*y.right);
        if (i < n+127) assert(y.right == 0);
        if (i == n+127) assert(std::abs(y.right+Limiter::ceiling)<1e-6);
    }
}

int main() {
    for (unsigned rate : {44100,48000,96000}) {
        testMeter(rate);
        testLimiter(rate);
        std::printf("%u Hz OK\n", rate);
    }
}
