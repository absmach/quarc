// leak_mlkem.cpp - leakage check of cbd_masked and range_masked with glitches
//
// Glitch-extended probes: a glitching wire can depend on every register its
// logic is fed from, now and in the previous cycle. So for each logic cone this
// observes ALL its inputs together, over two consecutive cycles, and compares
// their joint distribution between a fixed and a random secret (G-test). Wide
// values are observed through several groups of bits.
// The same check without fresh randomness, and with unshared inputs, must fail.
//
// First order only; no coupling between wires.
#include "Vmlkem_masked_top.h"
#include "Vmlkem_masked_top___024root.h"
#include "verilated.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <random>
#include <unordered_map>
#include <vector>

static const int Q = 3329, CYCLES = 32, RUNS = 60000;
static const double LIMIT = 7;
static std::mt19937_64 rng(1);
static Vmlkem_masked_top *t;
#define C(x) (r->mlkem_masked_top__DOT__u_cbd__DOT__##x)
#define G(x) (r->mlkem_masked_top__DOT__u_rng__DOT__##x)

static uint32_t bits(uint32_t v, int lo, int n) { return v >> lo & ((1u << n) - 1); }

// Inputs of every logic cone, as small tuples (at most 6 bits per cycle)
static void probes(std::vector<uint32_t> &o) {
    auto *r = t->rootp;
    o.clear();
    // Sampler. A 12-bit value is seen as low, middle and high 3-bit groups.
    for (int k : {0, 4, 9}) {
        uint32_t x1 = C(x1_q), neg = C(neg);
        o.push_back(bits(C(u), k, 3) | x1 << 3 | neg << 4);                     // a0
        o.push_back(bits(C(r), k, 3) | x1 << 3 | neg << 4);                     // a1
        o.push_back(bits(C(u), k, 2) | x1 << 2 | bits(C(coef0), k, 3) << 3);    // sum, share 0
        o.push_back(bits(C(r), k, 2) | x1 << 2 | bits(C(coef1), k, 3) << 3);    // sum, share 1
    }
    o.push_back(C(b0) | bits(t->rnd_c, 30, 2) << 4);                            // u
    o.push_back(C(b1));
    // Range check, per adder
    for (int j = 0; j < 3; j++) {
        auto b = [&](uint32_t v) { return v >> j & 1; };
        uint32_t x = G(x)[j] & 1, y = G(y) & 1, rn = t->rnd_r;
        uint32_t c0 = b(G(c0)) | b(G(p00)) << 1 | b(G(p01)) << 2;
        uint32_t c1 = b(G(c1)) | b(G(p11)) << 1 | b(G(p10)) << 2;
        o.push_back(x | b(rn) << 1 | c0 << 2);              // u0
        o.push_back(b(rn) | c1 << 1);                       // u1
        o.push_back(b(rn >> 3) | c0 << 1);                  // v0
        o.push_back(y | b(rn >> 3) << 1 | c1 << 2);         // v1
        o.push_back(b(G(u0)) | b(G(v0)) << 1);              // products
        o.push_back(b(G(u0)) | b(G(v1)) << 1 | b(rn >> 6) << 2);
        o.push_back(b(G(u1)) | b(G(v0)) << 1 | b(rn >> 6) << 2);
        o.push_back(b(G(u1)) | b(G(v1)) << 1);
    }
    // Sign: all three adders of one share together (parities keep it small)
    uint32_t s0 = 0, s1 = 0;
    for (int j = 0; j < 3; j++) s0 |= ((G(x)[j] ^ G(c0) >> j) & 1) << j;
    s1 = G(c1) & 7;
    o.push_back(s0 | (G(p00) ^ G(p01)) << 3);
    o.push_back(s1 | (G(p10) ^ G(p11)) << 3);
    o.push_back(G(in0));
    o.push_back(G(in1));
    for (int k : {0, 4, 9}) { o.push_back(bits(G(xq), k, 3)); o.push_back(bits(G(y), k, 3)); }
}

static void tick() { t->clk = 1; t->eval(); t->clk = 0; t->eval(); }

static double run(bool fresh, bool shared) {
    std::vector<uint32_t> now, before;
    probes(now);
    const size_t n = now.size();
    std::vector<std::unordered_map<uint32_t, uint32_t>> hist[2];
    hist[0].resize(n * CYCLES);
    hist[1].resize(n * CYCLES);
    double size[2] = {0, 0};
    for (int k = 0; k < RUNS; k++) {
        int g = rng() & 1, s = g ? rng() % Q : 0, m = shared ? rng() % Q : 0;
        uint32_t d = g ? rng() & 15 : 0, dm = shared ? rng() & 15 : 0;
        size[g]++;
        t->b0 = d ^ dm; t->b1 = dm;
        t->w0 = (s + Q - m) % Q; t->w1 = m;
        t->lo = 833; t->width = 1664;               // message decoding
        t->cv = t->rv = 1;
        t->rnd_c = fresh ? (uint32_t)rng() : 0; t->rnd_r = fresh ? rng() & 511 : 0;
        t->eval();
        tick();
        t->cv = t->rv = 0; t->b0 = t->b1 = 0; t->w0 = t->w1 = 0;
        before.assign(n, 0);
        for (int c = 0; c < CYCLES; c++) {
            t->rnd_c = fresh ? (uint32_t)rng() : 0; t->rnd_r = fresh ? rng() & 511 : 0;
            t->eval();
            probes(now);
            for (size_t i = 0; i < n; i++) hist[g][c * n + i][now[i] | before[i] << 8]++;
            before = now;
            tick();
        }
    }
    double worst = 0;
    for (size_t i = 0; i < n * CYCLES; i++) {
        double stat = 0, rest[2] = {0, 0};
        int cells = 0;
        auto cell = [&](double a, double b) {
            double e0 = (a + b) * size[0] / RUNS, e1 = (a + b) * size[1] / RUNS;
            if (a > 0) stat += 2 * a * std::log(a / e0);
            if (b > 0) stat += 2 * b * std::log(b / e1);
            cells++;
        };
        for (auto &h : hist[0][i]) {
            auto f = hist[1][i].find(h.first);
            double a = h.second, b = f == hist[1][i].end() ? 0 : f->second;
            if (a + b < 20) { rest[0] += a; rest[1] += b; } else cell(a, b);
        }
        for (auto &h : hist[1][i]) if (!hist[0][i].count(h.first)) {
            if (h.second < 20) rest[1] += h.second; else cell(0, h.second);
        }
        if (rest[0] + rest[1] >= 20) cell(rest[0], rest[1]);
        if (cells < 2) continue;
        double df = cells - 1, v = 2 / (9 * df);    // chi-square to a normal score
        worst = std::max(worst, (std::cbrt(stat / df) - (1 - v)) / std::sqrt(v));
    }
    return worst;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    t = new Vmlkem_masked_top;
    t->rst_n = 0; t->clk = 0; tick(); tick(); t->rst_n = 1;
    double good = run(true, true), norand = run(false, true), noshare = run(true, false);
    printf("worst score: masked %.1f, no fresh randomness %.1f, unshared input %.1f (limit %.0f)\n",
           good, norand, noshare, LIMIT);
    bool ok = good < LIMIT && norand > 2 * LIMIT && noshare > 2 * LIMIT;
    puts(ok ? "PASS: no first-order leakage found, glitches included" : "FAIL: leakage check");
    return !ok;
}
