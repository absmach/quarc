// leak_keccak_masked.cpp - first-order leakage check of the masked Keccak
//
// Fixed-versus-random test: half of the runs permute the all-zero state, half a
// random one, always freshly shared. Every register bit, multiplier output,
// memory read and write bit, and their cycle-to-cycle transitions, must have
// the same mean in both groups.
// The same check runs on two broken setups, which must fail:
//   no fresh randomness in the multipliers, and an unshared input state.
//
// Limits: zero-delay simulation, so no glitches or coupling, and first order
// only. This does not replace measurements on a device.
#include "Vkeccak_masked.h"
#include "Vkeccak_masked___024root.h"
#include "verilated.h"
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>

static const int CYCLES = 160;  // just over two rounds
static const int WORDS = 30;    // observed 64-bit words
static const double LIMIT = 7;  // about 600,000 comparisons per setup

static std::mt19937_64 rng(1);
static Vkeccak_masked *t;

static void tick(uint64_t r) {
    t->rnd = r;
    t->clk = 1; t->eval();
    t->clk = 0; t->eval();
}

static void observe(uint64_t *o) {
    auto *r = t->rootp;
    int n = 0;
    auto ring = [&](const VlWide<10> &w) {
        for (int i = 0; i < 5; i++) o[n++] = w[2 * i] | (uint64_t)w[2 * i + 1] << 32;
    };
    ring(r->keccak_masked__DOT__u_share0__DOT__row);
    ring(r->keccak_masked__DOT__u_share1__DOT__row);
    ring(r->keccak_masked__DOT__u_share0__DOT__par);
    ring(r->keccak_masked__DOT__u_share1__DOT__par);
    o[n++] = r->keccak_masked__DOT__u_and__DOT__p00;
    o[n++] = r->keccak_masked__DOT__u_and__DOT__p01;
    o[n++] = r->keccak_masked__DOT__u_and__DOT__p10;
    o[n++] = r->keccak_masked__DOT__u_and__DOT__p11;
    o[n++] = r->keccak_masked__DOT__q0;
    o[n++] = r->keccak_masked__DOT__q1;
    o[n++] = r->keccak_masked__DOT__u_share0__DOT__wdata;
    o[n++] = r->keccak_masked__DOT__u_share1__DOT__wdata;
    o[n++] = r->keccak_masked__DOT__u_share0__DOT__rdata;
    o[n++] = r->keccak_masked__DOT__u_share1__DOT__rdata;
}

// Per-bit counters for 64-bit words, bit-sliced so that adding a word is cheap
struct Counters {
    static const int PLANES = 16;  // up to 65,535 runs per group
    std::vector<uint64_t> planes;
    explicit Counters(size_t words) : planes(words * PLANES) {}
    void add(size_t word, uint64_t v) {
        for (uint64_t *p = &planes[word * PLANES]; v; p++) {
            uint64_t carry = *p & v;
            *p ^= v;
            v = carry;
        }
    }
    uint32_t get(size_t bit) const {
        uint32_t n = 0;
        for (int i = 0; i < PLANES; i++)
            n |= (uint32_t)((planes[bit / 64 * PLANES + i] >> (bit % 64)) & 1) << i;
        return n;
    }
};

// Returns the largest |t| over all observed bits
static double run(int traces, bool fresh, bool shared) {
    const size_t words = (size_t)CYCLES * 2 * WORDS;
    Counters cnt[2] = {Counters(words), Counters(words)};
    int size[2] = {0, 0};
    for (int k = 0; k < traces; k++) {
        int g = rng() & 1;
        size[g]++;
        for (int i = 0; i < 50; i++) {
            uint32_t d = g ? (uint32_t)rng() : 0, m = shared ? (uint32_t)rng() : 0;
            t->s_we = 1; t->s_xor = 0; t->s_addr = i;
            t->s_wdata0 = d ^ m; t->s_wdata1 = m;
            tick(0);
        }
        t->s_we = 0; t->start = 1; tick(0); t->start = 0;
        uint64_t cur[WORDS], old[WORDS];
        observe(old);
        for (int c = 0; c < CYCLES; c++) {
            tick(fresh ? rng() : 0);
            observe(cur);
            for (int w = 0; w < WORDS; w++) {
                size_t at = ((size_t)c * WORDS + w) * 2;
                cnt[g].add(at, cur[w]);
                cnt[g].add(at + 1, cur[w] ^ old[w]);
                old[w] = cur[w];
            }
        }
        t->rst_n = 0; tick(0); t->rst_n = 1;
    }
    double worst = 0;
    for (size_t i = 0; i < words * 64; i++) {
        double n0 = cnt[0].get(i), n1 = cnt[1].get(i);
        double a = n0 / size[0], b = n1 / size[1], p = (n0 + n1) / traces;
        if (p <= 0 || p >= 1) continue;
        worst = std::max(worst, std::fabs(a - b) / std::sqrt(p * (1 - p) * (1.0 / size[0] + 1.0 / size[1])));
    }
    return worst;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    t = new Vkeccak_masked;
    t->clk = 0; t->rnd_valid = 1; t->rst_n = 0;
    tick(0); tick(0);
    t->rst_n = 1;
    double good = run(20000, true, true);
    double norand = run(20000, false, true);
    double noshare = run(20000, true, false);
    printf("max |t|: masked %.1f, no fresh randomness %.1f, unshared input %.1f (limit %.0f)\n",
           good, norand, noshare, LIMIT);
    bool ok = good < LIMIT && norand > 2 * LIMIT && noshare > 2 * LIMIT;
    puts(ok ? "PASS: no first-order leakage found" : "FAIL: leakage check");
    return !ok;
}
