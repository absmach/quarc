// SPDX-License-Identifier: Apache-2.0
#include "Vtb_crypto_driver_soc.h"
#include "quarc_crypto.h"
#include <array>
#include <cassert>
#include <cstdio>
#include <fstream>

using Key = std::array<uint8_t, QUARC_PK_BYTES>;
using Ciphertext = std::array<uint8_t, QUARC_CT_BYTES>;

struct Platform {
    Vtb_crypto_driver_soc m;
    unsigned cycles = 0, waits = 0, aborts = 0;
    bool cancel = false;

    void tick() {
        assert(cycles < 10000000);
        ++cycles;
        m.clk = 1;
        m.eval();
        m.clk = 0;
        m.eval();
    }

    void authorize() {
        m.grant = 1;
        m.abort_req = 0;
        do tick(); while (!m.booted);
    }

    Platform() {
        m.clk = m.grant = m.abort_req = m.transition = m.check_session = 0;
        m.sel = m.en = m.wr = m.addr = m.wd = 0;
        m.eval();
        for (int i = 0; i < 5; ++i) tick();
        authorize();
    }

    int transfer(bool write, uint8_t reg, uint32_t &word) {
        m.sel = 1;
        m.wr = write;
        m.addr = reg;
        m.wd = write ? word : 0;
        tick();
        m.en = 1;
        m.eval();
        // This platform only maps the single-cycle APB port after boot.
        assert(m.ready);
        bool failed = m.err;
        if (!write) word = m.rd;
        tick();
        m.sel = m.en = 0;
        m.eval();
        return failed;
    }

    static int read(void *ctx, uint8_t reg, uint32_t *word) {
        return static_cast<Platform *>(ctx)->transfer(false, reg, *word);
    }
    static int write(void *ctx, uint8_t reg, uint32_t word) {
        return static_cast<Platform *>(ctx)->transfer(true, reg, word);
    }
    static void abort_job(void *ctx) {
        auto &p = *static_cast<Platform *>(ctx);
        ++p.aborts;
        p.m.grant = 0;
        p.m.abort_req = 1;
        p.m.eval();
        p.tick();
    }
    static int wait_irq(void *ctx) {
        auto &p = *static_cast<Platform *>(ctx);
        ++p.waits;
        for (unsigned i = 0; i < (1u << 21); ++i) {
            if (p.m.irq) return 0;
            // Scheduled host cancellation, independent of private signals.
            if (p.cancel && i == 100000) return -1;
            p.tick();
        }
        return 1;
    }
    quarc_port port{this, read, write, abort_job, nullptr};

    void check(unsigned vector) {
        m.check_session = vector;
        tick();
        m.check_session = 0;
        assert(!m.irq);
    }
};

// Read public test data only. Private comparisons stay in SystemVerilog.
template<size_t N>
std::array<uint8_t, N> public_vector(unsigned offset) {
    std::ifstream stream("kat/kem_private.mem");
    assert(stream);
    for (unsigned i = 0; i < offset; ++i) stream.ignore(100, '\n');
    std::array<uint8_t, N> data{};
    for (unsigned i = 0; i < N; i += 4) {
        uint32_t word;
        stream >> std::hex >> word;
        assert(stream);
        for (unsigned j = 0; j < 4; ++j) data[i+j] = word >> (8*j);
    }
    return data;
}

int main() {
    Platform p;
    Key pk{};
    Ciphertext ct{};
    auto generate = [&](unsigned slot, Key &out) {
        return quarc_run(&p.port, QUARC_GENERATE, slot, nullptr, 0,
                         out.data(), out.size(), 1u << 21);
    };
    auto encap = [&]() {
        return quarc_run(&p.port, QUARC_ENCAPSULATE, 0, pk.data(), pk.size(),
                         ct.data(), ct.size(), 2);
    };
    auto decap = [&](const Ciphertext &in) {
        return quarc_run(&p.port, QUARC_DECAPSULATE, 1, in.data(), in.size(), nullptr, 0, 2);
    };
    Key unused{};
    assert(generate(2, unused) == QUARC_REJECTED && !p.m.starts);
    assert(generate(1, pk) == QUARC_OK && pk == public_vector<QUARC_PK_BYTES>(0));
    assert(!p.waits && p.m.starts == 1);
    p.port.wait_irq = Platform::wait_irq;
    assert(generate(1, unused) == QUARC_REJECTED);
    assert(encap() == QUARC_REJECTED && p.m.starts == 1);
    p.m.transition = 1;
    p.tick();
    p.m.transition = 0;
    while (!p.m.provisioned) p.tick();
    while (!p.m.booted) p.tick();

    // Follow the entropy consumption order in tb_crypto_soc.sv.
    for (unsigned i = 0; i < 3; ++i) {
        auto sample = public_vector<QUARC_CT_BYTES>(296);
        if (i == 1) sample.front() ^= 1;
        if (i == 2) sample.back() ^= 1;
        assert(decap(sample) == QUARC_OK);
        p.check(i + 1);
    }
    assert(encap() == QUARC_OK && ct == public_vector<QUARC_CT_BYTES>(592));
    p.check(4);
    assert(decap(ct) == QUARC_OK);
    p.check(4);
    assert(p.m.starts == 6 && p.waits && !p.aborts);
    p.cancel = true;
    assert(decap(ct) == QUARC_CANCELLED && p.aborts == 1 && p.m.starts == 7);
    p.cancel = false;
    p.authorize();
    assert(decap(ct) == QUARC_REJECTED && p.m.starts == 7 && !p.m.irq);
    std::printf("PASS: Crypto C driver on Ibex, ML-KEM known answers, private sessions, denial, abort and reboot (%u clocks)\n", p.cycles);
    p.m.final();
}
