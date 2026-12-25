// leak_ntt.cpp - first-order leakage check of the NTT engine on shared data
//
// A secret polynomial s is split into s0 + s1 mod q. Every ML-KEM operation on
// secrets is linear (the other basemul operand is public), so the engine runs
// on each share separately, with a wipe in between.
// Fixed-versus-random test: every register bit, memory write, and their
// transitions must have the same mean for s = 0 and for a random s.
// The same check runs on two broken setups, which must fail:
//   no wipe between the shares, and an unshared secret.
//
// Limits: zero-delay simulation, so no glitches or coupling, and first order
// only. This does not replace measurements on a device.
#include "Vntt.h"
#include "Vntt___024root.h"
#include "verilated.h"
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

static const int Q = 3329, WORDS = 9, MAXCYC = 4096;
static const double LIMIT = 7;
enum { FWD = 1, INV = 2, MUL = 3, WIPE = 4 };

static std::mt19937_64 rng(1);
static Vntt *t;
static uint16_t pub[256];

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

static Counters *cnt;       // counters of the current group, or null
static int cyc;
static uint64_t old[WORDS];

#define CORE(x) (r->ntt__DOT__u_core__DOT__##x)
#define RAM(g, x) CORE(gen_bank__BRA__##g##__KET____DOT__u_ram__DOT__##x)

static void registers(uint64_t *o) {
    auto *r = t->rootp;
    o[0] = CORE(a0_q) | (uint64_t)CORE(a1_q) << 12 | (uint64_t)CORE(out_x_q) << 24 |
           (uint64_t)CORE(out_y_q) << 36 | (uint64_t)CORE(m00_q) << 48;
    o[1] = CORE(m01_q) | (uint64_t)CORE(u_mul__DOT__a_q) << 12 |
           (uint64_t)CORE(u_mul__DOT__b_q) << 24 | (uint64_t)CORE(u_mul__DOT__r_o) << 36;
    o[2] = CORE(u_mul__DOT__prod_q) | (uint64_t)CORE(u_mul__DOT__prod2_q) << 24 |
           (uint64_t)CORE(u_mul__DOT__quot_q) << 48;
    o[3] = RAM(0, rdata_o) | (uint64_t)RAM(1, rdata_o) << 12;
    for (int i = 0; i < 4; i++) o[4 + i] = CORE(pipe_q)[i];
}

static void tick() {
    auto *r = t->rootp;
    t->eval();
    // A memory write shows the new value and its difference to the old one
    uint64_t mem = 0;
    if (RAM(0, we_i)) {
        uint32_t n = RAM(0, wdata_i), p = RAM(0, mem)[RAM(0, waddr_i)];
        mem |= n | (uint64_t)(n ^ p) << 12;
    }
    if (RAM(1, we_i)) {
        uint32_t n = RAM(1, wdata_i), p = RAM(1, mem)[RAM(1, waddr_i)];
        mem |= (uint64_t)n << 24 | (uint64_t)(n ^ p) << 36;
    }
    t->clk = 1; t->eval();
    t->clk = 0; t->eval();
    uint64_t cur[WORDS];
    registers(cur);
    cur[8] = mem;
    if (cnt) {
        for (int w = 0; w < WORDS; w++) {
            size_t at = ((size_t)cyc * WORDS + w) * 2;
            cnt->add(at, cur[w]);
            cnt->add(at + 1, cur[w] ^ old[w]);
        }
        if (++cyc >= MAXCYC) { puts("FAIL: trace too long"); exit(1); }
    }
    memcpy(old, cur, sizeof old);
}

static void write(int addr, uint32_t v) {
    t->bus_req = 1; t->bus_we = 1; t->bus_addr = addr; t->bus_wdata = v;
    tick();
    t->bus_req = 0; t->bus_we = 0; t->bus_wdata = 0;
}

static void op(int code) {
    write(0, code | 0x10);
    do tick(); while (!t->irq_done);
}

static void load(const uint16_t *p) {
    for (int i = 0; i < 256; i++) write(8, p[i]);
}

static void process(int code, const uint16_t *share) {
    write(0, 0);
    if (code == MUL) load(pub);
    load(share);
    op(code);
    write(0, 0);
    t->bus_req = 1; t->bus_addr = 8;
    for (int i = 0; i < 256; i++) { tick(); t->bus_req = 0; tick(); t->bus_req = 1; }
    t->bus_req = 0;
    tick();
}

// After a wipe no data register and no memory word may hold anything
static bool is_clean() {
    auto *r = t->rootp;
    uint64_t o[WORDS] = {0}, any = 0;
    registers(o);
    for (int i = 0; i < 4; i++) any |= o[i] | (o[4 + i] >> 1 & 0xFFF);   // pipe: side value
    for (int i = 0; i < 256; i++) any |= RAM(0, mem)[i] | RAM(1, mem)[i];
    return any == 0;
}

// Returns the largest |t| over all observed bits
static double run(int code, int traces, bool wipe, bool shared) {
    const size_t words = (size_t)MAXCYC * 2 * WORDS;
    Counters group[2] = {Counters(words), Counters(words)};
    int size[2] = {0, 0};
    for (int k = 0; k < traces; k++) {
        int g = rng() & 1;
        uint16_t s0[256], s1[256];
        for (int i = 0; i < 256; i++) {
            int s = g ? rng() % Q : 0;
            s1[i] = shared ? rng() % Q : 0;
            s0[i] = (s + Q - s1[i]) % Q;
        }
        cnt = nullptr;
        op(WIPE);
        if (!is_clean()) { puts("FAIL: wipe left data behind"); exit(1); }
        size[g]++;
        cyc = 0;
        cnt = &group[g];
        process(code, s0);
        if (wipe) op(WIPE);
        process(code, s1);
        cnt = nullptr;
    }
    double worst = 0;
    for (size_t i = 0; i < words * 64; i++) {
        double n0 = group[0].get(i), n1 = group[1].get(i), p = (n0 + n1) / traces;
        // The normal approximation needs a few events in each group
        if (p * traces < 40 || (1 - p) * traces < 40) continue;
        worst = std::max(worst, std::fabs(n0 / size[0] - n1 / size[1]) /
                                std::sqrt(p * (1 - p) * (1.0 / size[0] + 1.0 / size[1])));
    }
    return worst;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    t = new Vntt;
    t->clk = 0; t->rst_n = 0;
    tick(); tick();
    t->rst_n = 1;
    for (auto &p : pub) p = rng() % Q;
    double fwd = run(FWD, 4000, true, true);
    double inv = run(INV, 4000, true, true);
    double mul = run(MUL, 4000, true, true);
    double nowipe = run(MUL, 1000, false, true);
    double noshare = run(FWD, 1000, true, false);
    printf("max |t|: forward %.1f, inverse %.1f, basemul %.1f, no wipe %.1f, unshared %.1f (limit %.0f)\n",
           fwd, inv, mul, nowipe, noshare, LIMIT);
    bool ok = fwd < LIMIT && inv < LIMIT && mul < LIMIT && nowipe > 2 * LIMIT && noshare > 2 * LIMIT;
    puts(ok ? "PASS: no first-order leakage found" : "FAIL: leakage check");
    return !ok;
}
