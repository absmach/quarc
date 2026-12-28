// SPDX-License-Identifier: Apache-2.0
// Real APB mailbox with a deterministic public-stream service for driver tests.
#include "Vquarc_crypto_mailbox.h"
#include "quarc_crypto.h"
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <vector>

struct Fixture {
    // Each independent device owns a simulation context and its TOP scope.
    VerilatedContext context;
    Vquarc_crypto_mailbox m{&context};
    enum Mode { Normal, Reject, Stall, Deny, Short, Cancel, LostIRQ } mode = Normal;
    unsigned calls = 0, waits = 0, aborts = 0, commands = 0, downloads = 0;
    unsigned remaining = 0, produced = 0, consumed = 0, command = 0;
    bool active = false;
    std::vector<uint8_t> upload;

    Fixture() {
        m.rst_ni = m.abort_i = m.psel_i = m.penable_i = 0;
        m.access_i = 1;
        m.pprot_i = 1;
        m.wipe_done_i = 0;
        tick();
        m.rst_ni = 1;
        tick();
        tick();
        assert(!m.wipe_req_o);
    }

    void tick() {
        m.clk_i = 0;
        m.cmd_ready_i = mode != Stall;
        m.input_ready_i = 1;
        m.complete_i = m.failed_i = m.result_valid_i = 0;
        m.eval();
        bool finish = active && !remaining && !produced;
        m.failed_i = active && mode == Reject;
        m.complete_i = finish && !m.failed_i;
        m.result_valid_i = active && !remaining && produced && !m.failed_i;
        m.result_data_i = 0x80ff0100u + produced;
        m.eval();
        bool wipe = m.wipe_req_o;
        if (m.abort_i || m.failed_i || finish) active = false;
        else if (m.cmd_valid_o && m.cmd_ready_i) {
            command = m.cmd_o;
            ++commands;
            active = true;
            remaining = (command & 15) == 1 ? 272 : (command & 15) == 5 ? 296 : 0;
            produced = (command & 15) == 1 ? 0 : (command & 15) == 5 ? 272 : 296;
            upload.clear();
        } else if (m.input_valid_o) {
            assert(remaining);
            --remaining;
            for (int j = 0; j < 4; ++j) upload.push_back(m.input_data_o >> (8*j));
        } else if (m.result_valid_i && m.result_ready_o) --produced;
        m.clk_i = 1;
        m.eval();
        m.wipe_done_i = m.rst_ni && wipe && !m.wipe_done_i;
    }

    int transfer(bool write, uint8_t reg, uint32_t &word) {
        ++calls;
        m.psel_i = 1;
        m.penable_i = 0;
        m.paddr_i = reg;
        m.pwrite_i = write;
        m.pwdata_i = write ? word : 0;
        m.pstrb_i = write ? 15 : 0;
        tick();
        m.penable_i = 1;
        if (reg == 20 && ++downloads == 2 && mode == Deny) m.pprot_i = 0;
        m.eval();
        assert(m.pready_o);
        bool failed = m.pslverr_o;
        if (!write) word = m.prdata_o;
        if (mode == Short && reg == 4 && (word & 8)) word -= 1u << 16;
        tick();
        m.psel_i = m.penable_i = 0;
        m.pprot_i = 1;
        m.eval();
        return failed;
    }

    static int read(void *ctx, uint8_t reg, uint32_t *word) {
        return static_cast<Fixture *>(ctx)->transfer(false, reg, *word);
    }
    static int write(void *ctx, uint8_t reg, uint32_t word) {
        return static_cast<Fixture *>(ctx)->transfer(true, reg, word);
    }
    static void abort_job(void *ctx) {
        auto &f = *static_cast<Fixture *>(ctx);
        ++f.aborts;
        f.m.abort_i = 1;
        f.tick();
        assert(f.m.wipe_req_o && !f.m.irq_o && !f.m.cmd_valid_o);
    }
    static int wait_irq(void *ctx) {
        auto &f = *static_cast<Fixture *>(ctx);
        ++f.waits;
        if (f.mode == Cancel) return -1;
        if (f.mode == LostIRQ) return 1;
        for (int i = 0; i < 700 && !f.m.irq_o; ++i) f.tick();
        assert(f.m.irq_o);
        return 0;
    }
    quarc_port port{this, read, write, abort_job, nullptr};
};

static void check_words(const std::vector<uint8_t> &bytes) {
    for (size_t i = 0; i < bytes.size(); ++i) {
        uint32_t value = 0x80ff0100u + (bytes.size() - i + 3) / 4;
        assert(bytes[i] == uint8_t(value >> (8 * (i % 4))));
    }
}

int main() {
    Fixture f;
    std::vector<uint8_t> pk(QUARC_PK_BYTES), ct(QUARC_CT_BYTES);
    auto generate = [&pk](Fixture &dev, unsigned slot, unsigned budget) {
        return quarc_run(&dev.port, QUARC_GENERATE, slot, nullptr, 0,
                         pk.data(), pk.size(), budget);
    };
    assert(generate(f, 0, 500) == QUARC_INVALID);
    assert(generate(f, 8, 500) == QUARC_INVALID);
    assert(generate(f, 1, 0) == QUARC_INVALID);
    assert(quarc_run(&f.port, QUARC_ENCAPSULATE, 0, pk.data(), pk.size()-1,
                     ct.data(), ct.size(), 500) == QUARC_INVALID);
    assert(!f.calls);
    assert(generate(f, 7, 500) == QUARC_OK && f.command == 0x72);
    check_words(pk);
    f.port.wait_irq = Fixture::wait_irq;
    assert(quarc_run(&f.port, QUARC_ENCAPSULATE, 0, pk.data(), pk.size(),
                     ct.data(), ct.size(), 2) == QUARC_OK);
    assert(f.command == 5 && f.upload == pk && f.waits == 1 && !f.m.irq_o);
    check_words(ct);
    assert(quarc_run(&f.port, QUARC_DECAPSULATE, 1, ct.data(), ct.size(),
                     nullptr, 0, 2) == QUARC_OK);
    assert(f.command == 0x11 && f.upload == ct && f.commands == 3 && !f.aborts);
    f.mode = Fixture::Reject;
    assert(generate(f, 1, 5) == QUARC_REJECTED && !f.m.irq_o);
    f.mode = Fixture::Normal;
    assert(generate(f, 1, 5) == QUARC_OK);
    assert(!Fixture::write(&f, 16, 1));
    unsigned before = f.calls;
    assert(generate(f, 1, 5) == QUARC_BUSY && f.calls == before + 1 && !f.aborts);

    for (auto mode : {Fixture::Stall, Fixture::Deny, Fixture::Short,
                      Fixture::Cancel, Fixture::LostIRQ}) {
        Fixture dev;
        dev.mode = mode;
        if (mode == Fixture::Cancel || mode == Fixture::LostIRQ)
            dev.port.wait_irq = Fixture::wait_irq;
        std::fill(pk.begin(), pk.end(), 0xaa);
        auto rc = generate(dev, 1, mode == Fixture::Stall ? 3 : 500);
        assert(rc == (mode == Fixture::Deny ? QUARC_IO :
                      mode == Fixture::Short ? QUARC_PROTOCOL :
                      mode == Fixture::Cancel ? QUARC_CANCELLED : QUARC_TIMEOUT));
        assert(dev.aborts == 1 && dev.downloads == (mode == Fixture::Deny ? 2u : 0u));
        assert(std::all_of(pk.begin(), pk.end(), [](uint8_t v) { return !v; }));
    }
    puts("PASS: Crypto C driver over RTL APB, framing, IRQ, rejection, cancellation and abort");
}
