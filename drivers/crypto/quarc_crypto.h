// SPDX-License-Identifier: Apache-2.0
#ifndef QUARC_CRYPTO_H
#define QUARC_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define QUARC_CRYPTO_ABI 1
#define QUARC_PK_BYTES 1184u
#define QUARC_CT_BYTES 1088u

enum quarc_operation {
    QUARC_DECAPSULATE = 1,
    QUARC_GENERATE = 2,
    QUARC_ENCAPSULATE = 5
};

enum quarc_status {
    QUARC_OK, QUARC_INVALID, QUARC_BUSY, QUARC_IO, QUARC_TIMEOUT,
    QUARC_REJECTED, QUARC_PROTOCOL, QUARC_CANCELLED
};

// Exclusive owner. All platform callbacks must return in bounded time.
// APB read/write return zero on success, nonzero on any transfer error.
struct quarc_port {
    void *context;
    int (*read)(void *, uint8_t offset, uint32_t *word);
    int (*write)(void *, uint8_t offset, uint32_t word);
    // Mandatory out-of-band abort. Keep isolated until fresh authorization.
    void (*abort_job)(void *);
    // Optional bounded, level-sensitive IRQ wait. NULL selects polling.
    // Return 0 to check status again, positive on timeout, negative to cancel.
    int (*wait_irq)(void *);
};

// Call after boot and authorization. The budget limits post-submit status
// reads. Input and output are exact-length public byte strings. Use NULL
// and zero for absent buffers. Only QUARC_OK makes the result usable.
enum quarc_status quarc_run(const struct quarc_port *port,
                            enum quarc_operation op, unsigned slot,
                            const uint8_t *input, size_t input_size,
                            uint8_t *output, size_t output_size,
                            uint32_t budget);

#ifdef __cplusplus
}
#endif
#endif
