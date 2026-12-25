// leak_soc.cpp - first-order leakage check of the masked firmware on the SoC
//
// Usage: leak STEP TRACES [unshared]
// Runs one step of fw/boot_leak.c on the full chip with freshly shared inputs,
// for a fixed (zero) and for random secrets. Whatever the CPU writes to its
// registers, reads from them, or moves over the data bus and into the RAM, and
// every change of those values, must have the same mean in both groups. So this
// also covers what the compiler does with the shares. The step must take the
// same number of cycles every time.
//
// Limits: zero-delay simulation, no glitches or coupling, first order only.
#include "Vquarc_top.h"
#include "Vquarc_top___024root.h"
#include "verilated.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <random>
#include <vector>

static const int Q = 3329, OBS = 9, PLANES = 16;
static const double LIMIT = 7;
static const char *NAME[OBS] = {"register write", "register read a", "register read b", "ALU a", "ALU b",
                                "intermediate", "store bus", "load bus", "RAM word"};
static std::mt19937_64 rng(1);
static Vquarc_top *t;

#define TOP(x) (r->quarc_top__DOT__##x)
#define CPU(x) TOP(u_ibex__DOT__u_ibex_core__DOT__##x)
#define MEM TOP(u_bus__DOT__u_data_ram__DOT__mem)

struct Counters {   // per-bit counters, bit-sliced
    std::vector<uint64_t> planes;
    void add(size_t word, uint64_t v) {
        for (uint64_t *p = &planes[word * PLANES]; v; p++) { uint64_t c = *p & v; *p ^= v; v = c; }
    }
    uint32_t get(size_t bit) const {
        uint32_t n = 0;
        for (int i = 0; i < PLANES; i++) n |= (uint32_t)((planes[bit / 64 * PLANES + i] >> (bit % 64)) & 1) << i;
        return n;
    }
};

// The RAM is indexed by the low address bits, not from its base address
static uint32_t ram(uint32_t addr) { return (addr & 0x7FFF) / 4; }

static void place_inputs(int step, bool random, bool shared) {
    auto *r = t->rootp;
    uint32_t *s0 = &MEM[ram(0x17000)], *s1 = s0 + 128;
    MEM[ram(0x17804)] = step;
    for (int i = 0; i < 128; i++) {
        uint32_t w0 = 0, w1 = 0;
        if (step == 2 || step == 6) {                 // arithmetic, 16-bit coefficients
            for (int h = 0; h < 2; h++) {
                uint32_t s = random ? rng() % Q : 0, m = shared ? rng() % Q : 0;
                w0 |= ((s + Q - m) % Q) << (16 * h);
                w1 |= m << (16 * h);
            }
        } else {                                       // Boolean
            w1 = shared ? (uint32_t)rng() : 0;
            w0 = w1 ^ (random ? (uint32_t)rng() : 0);
        }
        s0[i] = w0;
        s1[i] = w1;
    }
}

int main(int argc, char **argv) {
    int step = atoi(argv[1]), traces = atoi(argv[2]);
    bool shared = argc < 4;
    t = new Vquarc_top;
    auto *r = t->rootp;
    t->uart_rx = 1; t->spi_cs_n = 1;

    Counters cnt[2];
    std::vector<uint32_t> pcs;
    std::vector<uint64_t> trace;
    uint32_t regs[32] = {0}, old[OBS] = {0};
    int size[2] = {0, 0}, g = 0, done = 0;
    size_t length = 0;
    bool on = false;
    for (uint64_t cycle = 0; done < traces; cycle++) {
        if (cycle > 400000000ull || (cycle > 2000000 && !done)) { puts("FAIL: the firmware does not run"); return 1; }
        t->clk_25mhz = 0; t->eval();
        uint32_t cur[OBS], mark = 0;
        memcpy(cur, old, sizeof cur);
        // A register or RAM word overwritten: `cur` is the new value, and the
        // difference is taken to the value it replaces
        uint32_t reg_diff = 0, ram_diff = 0;
        if (CPU(rf_we_wb)) {
            cur[0] = CPU(rf_wdata_wb);
            reg_diff = cur[0] ^ regs[CPU(rf_waddr_wb)];
            regs[CPU(rf_waddr_wb)] = cur[0];
        }
        cur[1] = CPU(rf_rdata_a); cur[2] = CPU(rf_rdata_b);
        cur[3] = CPU(alu_operand_a_ex); cur[4] = CPU(alu_operand_b_ex);
        cur[5] = (uint32_t)CPU(imd_val_q_ex)[0];
        cur[6] = TOP(data_wdata); cur[7] = TOP(data_rdata);
        if (TOP(data_req) && TOP(data_gnt) && TOP(data_we)) {
            uint32_t a = TOP(data_addr);
            if (a == 0x17800) mark = TOP(data_wdata);
            if (a >= 0x14000 && a < 0x1C000) {
                uint32_t be = 0, o = MEM[ram(a)];
                for (int i = 0; i < 4; i++) if (TOP(data_be) >> i & 1) be |= 0xFFu << (8 * i);
                cur[8] = (o & ~be) | (TOP(data_wdata) & be);
                ram_diff = o ^ cur[8];
            }
        }
        if (on) {
            for (int i = 0; i < OBS; i++) {
                uint32_t d = i == 0 ? reg_diff : i == 8 ? ram_diff : cur[i] ^ old[i];
                trace.push_back(cur[i] | (uint64_t)d << 32);
            }
            if (!done) pcs.push_back(CPU(pc_id));
        }
        memcpy(old, cur, sizeof old);
        t->clk_25mhz = 1; t->eval();

        if (mark == 1) {
            g = rng() & 1;
            place_inputs(step, g, shared);
        } else if (mark == 2) {
            on = true;
            trace.clear();
        } else if (mark == 3 && on) {
            on = false;
            if (!done) {
                length = trace.size();
                for (auto &c : cnt) c.planes.resize(length * PLANES);
            }
            if (trace.size() != length) {
                printf("FAIL: step %d takes %zu or %zu cycles\n", step, length / OBS, trace.size() / OBS);
                return 1;
            }
            for (size_t i = 0; i < length; i++) cnt[g].add(i, trace[i]);
            size[g]++;
            done++;
        }
    }

    double worst = 0;
    std::map<std::pair<uint32_t, int>, double> bad;
    for (size_t i = 0; i < length * 64; i++) {
        double n0 = cnt[0].get(i), n1 = cnt[1].get(i), p = (n0 + n1) / traces;
        if (p * traces < 40 || (1 - p) * traces < 40) continue;
        double v = std::fabs(n0 / size[0] - n1 / size[1]) / std::sqrt(p * (1 - p) * (1.0 / size[0] + 1.0 / size[1]));
        worst = std::max(worst, v);
        if (v >= LIMIT) {
            size_t w = i / 64;
            auto &b = bad[{pcs[w / OBS], (int)(w % OBS) * 2 + (i % 64 >= 32)}];
            b = std::max(b, v);
        }
    }
    bool ok = shared ? worst < LIMIT : worst > 2 * LIMIT;
    printf("%s: step %d, %s, %zu cycles, %d runs, max |t| %.1f (limit %.0f)\n", ok ? "PASS" : "FAIL",
           step, shared ? "shared" : "unshared control", length / OBS, traces, worst, LIMIT);
    if (shared) for (auto &b : bad)
        printf("  leak at pc %05x: %s%s, |t| %.1f\n", b.first.first, NAME[b.first.second / 2],
               b.first.second & 1 ? " transition" : "", b.second);
    fflush(stdout);
    return !ok;
}
