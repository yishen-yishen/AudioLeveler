#include "Processor.hpp"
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

static void tone(Processor &p, unsigned rate, double level, double seconds) {
    double amp = std::pow(10.,level/20);
    for (unsigned i=0; i<unsigned(rate*seconds); ++i) {
        float x = amp*std::sin(2*M_PI*1000*i/rate);
        auto y = p.process({x,x});
        assert(y.left == y.right && std::abs(y.left) <= .891252);
    }
    assert(p.metrics().gainDB >= -24.001 && p.metrics().gainDB <= 12.001);
}

static void testControl(unsigned rate) {
    for (double level : {-26.,-18.,-10.}) {
        Processor p(rate);
        tone(p,rate,level,12);
        assert(std::abs(p.metrics().outputLUFS+18) <= 2);
    }
    Processor p(rate);
    tone(p,rate,-68,4);
    assert(p.metrics().gainDB == 0);
    tone(p,rate,-28,12);
    double before = p.metrics().gainDB;
    tone(p,rate,-10,1);
    double after = p.metrics().gainDB;
    tone(p,rate,-10,5);
    double loud = p.metrics().gainDB;
    tone(p,rate,-28,1);
    assert(before > 7 && after < -4 && p.metrics().gainDB-loud < before-after);
    std::printf("step gains %.2f -> %.2f / %.2f -> %.2f dB\n",before,after,loud,p.metrics().gainDB);
    tone(p,rate,-45,12);
    assert(p.metrics().gainDB > 11.8);
    for (unsigned i=0; i<10*rate; ++i) {
        auto y = p.process({});
        if (i>rate/100) assert(y.left == 0 && y.right == 0);
    }
    assert(std::abs(p.metrics().gainDB)<1 && p.metrics().outputRMS == -INFINITY);
    p.process({NAN,INFINITY});
    tone(p,rate,15,5);
    assert(p.metrics().invalid == 2 && p.metrics().gainDB < -23.9);
}

static void testBlocks(unsigned rate) {
    std::vector<float> source(rate*8);
    for (unsigned i=0; i<source.size(); ++i)
        source[i] = .05*std::sin(.03*i);
    std::vector<float> reference;
    for (unsigned size : {128,256,512,0}) {
        auto data = source;
        auto d = al_dsp_create(rate,512);
        assert(d && !al_dsp_process(d,data.data(),513));
        assert(!al_dsp_publish(d,{NAN}));
        for (int i=0; i<7; ++i) assert(al_dsp_publish(d,{-20}));
        assert(!al_dsp_publish(d,{-21}));
        ALMetrics metrics{};
        for (unsigned i=0; i<rate*4;) {
            unsigned n = std::min(rate*4-i,size ? size : (i%511)+1);
            assert(al_dsp_process(d,data.data()+2*i,n));
            al_dsp_read(d,&metrics);
            i += n;
        }
        assert(metrics.frames == rate*4 && metrics.gainDB > 0);
        if (reference.empty()) reference = data;
        assert(data == reference);
        al_dsp_destroy(d);
    }
}

int main() {
    for (unsigned rate : {44100,48000,96000}) {
        testMeter(rate);
        testBlocks(rate);
        testControl(rate);
        testLimiter(rate);
        std::printf("%u Hz OK\n", rate);
    }
}
