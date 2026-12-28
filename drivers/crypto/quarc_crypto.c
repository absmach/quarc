// SPDX-License-Identifier: Apache-2.0
#include "quarc_crypto.h"

enum { COMMAND = 0, STATUS = 4, IRQ_ENABLE = 8, CLEAR = 12, UPLOAD = 16, DOWNLOAD = 20 };
enum { IDLE = 1, REPORT = 2, FAILED = 4, READABLE = 8 };

enum quarc_status quarc_run(const struct quarc_port *port,
                            enum quarc_operation op, unsigned slot,
                            const uint8_t *input, size_t input_size,
                            uint8_t *output, size_t output_size,
                            uint32_t budget)
{
    size_t in_len = 0, out_len = 0;
    if (!port || !port->read || !port->write || !port->abort_job || !budget)
        return QUARC_INVALID;
    switch (op) {
    case QUARC_GENERATE: out_len = QUARC_PK_BYTES; break;
    case QUARC_ENCAPSULATE: in_len = QUARC_PK_BYTES; out_len = QUARC_CT_BYTES; break;
    case QUARC_DECAPSULATE: in_len = QUARC_CT_BYTES; break;
    default: return QUARC_INVALID;
    }
    if (slot > 7 || ((slot == 0) != (op == QUARC_ENCAPSULATE)) ||
        input_size != in_len || output_size != out_len ||
        (in_len && !input) || (out_len && !output))
        return QUARC_INVALID;

    void *ctx = port->context;
    uint32_t status;
    // Do not discard another transaction or adopt a stale result.
    if (port->read(ctx, STATUS, &status)) return QUARC_IO;
    if (status != IDLE) return QUARC_BUSY;

    enum quarc_status error = QUARC_IO;
    if (port->write(ctx, IRQ_ENABLE, port->wait_irq != NULL)) goto abort;
    for (size_t i = 0; i < in_len; i += 4) {
        uint32_t word = 0;
        for (unsigned j = 0; j < 4; ++j)
            word |= (uint32_t)input[i + j] << (8 * j);
        if (port->write(ctx, UPLOAD, word)) goto abort;
    }
    if (port->write(ctx, COMMAND, (slot << 4) | (unsigned)op)) goto abort;

    for (;;) {
        if (port->read(ctx, STATUS, &status)) goto abort;
        if (status & REPORT) break;
        // The upload count remains visible until service completion.
        if (status != 0 && status != (uint32_t)(in_len / 4) << 4) {
            error = QUARC_PROTOCOL;
            goto abort;
        }
        if (--budget == 0) {
            error = QUARC_TIMEOUT;
            goto abort;
        }
        if (port->wait_irq) {
            int rc = port->wait_irq(ctx);
            if (rc) {
                error = rc > 0 ? QUARC_TIMEOUT : QUARC_CANCELLED;
                goto abort;
            }
        }
    }

    uint32_t expected = REPORT;
    if (out_len) expected |= READABLE | ((uint32_t)(out_len / 4) << 16);
    if (status != expected && status != (REPORT | FAILED)) {
        error = QUARC_PROTOCOL;
        goto abort;
    }
    if (!(status & FAILED)) {
        for (size_t i = 0; i < out_len; i += 4) {
            uint32_t word;
            if (port->read(ctx, DOWNLOAD, &word)) goto abort;
            for (unsigned j = 0; j < 4; ++j)
                output[i + j] = (uint8_t)(word >> (8 * j));
        }
    }
    if (port->write(ctx, CLEAR, 1) ||
        (port->wait_irq && port->write(ctx, IRQ_ENABLE, 0))) goto abort;
    return (status & FAILED) ? QUARC_REJECTED : QUARC_OK;

abort:
    port->abort_job(ctx);
    for (size_t i = 0; i < out_len; ++i) output[i] = 0;
    return error;
}
