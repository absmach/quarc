#include "mlkem_kat.h"

#ifdef HOST_DEBUG
#include <stdio.h>
#endif

// mlkem_sw.c - Software ML-KEM-768 (FIPS 203) for the Quarc SoC
//
// Implements the full keygen / encaps / decaps in C for the split architecture
// (Keccak + NTT in fabric, ML-KEM in software). Drives the sha3 coprocessor
// (0x1000_0000, SHA3-256/512 + SHAKE-128/256) and the ntt coprocessor
// (0x1000_0800, NTT/invNTT/basemul) over MMIO. Verifies against the FIPS 203
// KATs embedded in mlkem_kat.h and prints "MLKEM SW OK" / "MLKEM SW FAIL".
//
// The same file compiles for the BeagleV-Fire hard RISC-V cores (RV64GC) by
// overriding the MMIO bases (see BVF_MMIO below) and keeping the algorithm
// unchanged.

#ifdef BVF_MMIO
// BeagleV-Fire cape build: the Quarc crypto fabric lives in the FIC3 APB
// window (sha3 @ 0x4110_0000, ntt @ 0x4110_0800) and is reached from Linux
// through /dev/mem.
#define SHA3_BASE     0x41100000u
#define NTT_BASE      0x41100800u
#else
#define SHA3_BASE     0x10000000u
#define NTT_BASE      0x10000800u
#define TRNG_BASE     0x10000500u
#endif
#define TRNG_CTRL     0x00
#define TRNG_STATUS   0x04
#define TRNG_RANDOM   0x08
#define SHA3_CTRL     0x00
#define SHA3_STATUS   0x04
#define SHA3_MODE     0x08
#define SHA3_DATA_IN  0x0C
#define SHA3_DATA_OUT 0x10
#define SHA3_LEN      0x14
#define SHA3_SQ_LEN   0x18
#define SHA3_SHARE1_IN  0x20
#define SHA3_SHARE0_OUT 0x24
#define SHA3_SHARE1_OUT 0x28
#define SHA3_SEED     0x2C
#define SHA3_RANDOM   0x30

#define NTT_CTRL      0x00
#define NTT_STATUS    0x04
#define NTT_COEFF     0x08

#define UART_BASE     0x20000100u
#define UART_TX_DATA  0x00
#define UART_STATUS   0x04
#define UART_TXBUSY   0x01

#define Q      3329
#define N      256
#define K      3
#define ETA1   2
#define ETA2   2
#define DU     10
#define DV     4

#define SHA3_256_MODE   0
#define SHA3_512_MODE   1
#define SHAKE128_MODE   2
#define SHAKE256_MODE   3

#define NTT_OP_FWD  1
#define NTT_OP_INV  2
#define NTT_OP_MUL  3
#define NTT_OP_WIPE 4

typedef unsigned int   u32;
typedef unsigned short u16;
typedef unsigned char  u8;

// The steps that join shares stay separate functions: boot_leak.c tests them
#define NOINLINE __attribute__((noinline))
// Byte strings in shares are handled as words
#define ALIGNED __attribute__((aligned(4)))

// ---------------------------------------------------------------------------
// MMIO access
// ---------------------------------------------------------------------------
#ifdef BVF_MMIO
// BeagleV-Fire build: 32-bit MMIO through an mmap of /dev/mem. Both fabric
// bases share one 4 KiB page (0x4110_0000), so a single mapping suffices.
// Run as root (sudo) to open /dev/mem. Requires root, so we check at entry.
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

static volatile uint8_t *bvf_mem = (volatile uint8_t *)0;
static int               bvf_fd  = -1;

static int bvf_open(void)
{
    uintptr_t page = (uintptr_t)(SHA3_BASE & ~0xFFFu);
    if (bvf_mem) return 0;                    // already mapped
    bvf_fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (bvf_fd < 0) return -1;
    bvf_mem = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED,
                   bvf_fd, (off_t)page);
    if (bvf_mem == MAP_FAILED) {
        bvf_mem = (volatile uint8_t *)0;
        close(bvf_fd);
        bvf_fd = -1;
        return -1;
    }
    return 0;
}

static inline void put32(u32 addr, u32 val)
{
    *(volatile u32 *)(bvf_mem + ((uintptr_t)addr - (uintptr_t)(SHA3_BASE & ~0xFFFu))) = val;
}
static inline u32 get32(u32 addr)
{
    return *(volatile u32 *)(bvf_mem + ((uintptr_t)addr - (uintptr_t)(SHA3_BASE & ~0xFFFu)));
}
#elif defined(HOST_TEST)
// Host-side build: the test harness emulates the sha3/ntt/UART peripherals.
extern void host_put32(u32 addr, u32 val);
extern u32  host_get32(u32 addr);
static inline void put32(u32 addr, u32 val) { host_put32(addr, val); }
static inline u32  get32(u32 addr)          { return host_get32(addr); }
#else
static inline void put32(u32 addr, u32 val) { *(volatile u32 *)addr = val; }
static inline u32 get32(u32 addr)           { return *(volatile u32 *)addr; }
#endif

// Randomness for masks. The cape has no mask generator and an unmasked SHA-3,
// so nothing is protected there; the shares only keep the code the same.
static inline u32 rnd32(void)
{
#ifdef BVF_MMIO
    static u32 x = 0x12345678;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    return x;
#else
    return get32(SHA3_BASE + SHA3_RANDOM);
#endif
}

#include "masked.h"

static inline u32 minu(u32 a, u32 b) { return a < b ? a : b; }

// ---------------------------------------------------------------------------
// sha3 coprocessor: absorb a message, squeeze n bytes
// ---------------------------------------------------------------------------
// The SoC's masked SHA-3 refuses to run until its mask generator is seeded.
// Raw noise is enough for that; keys would need the DRBG. Returns nonzero if
// the noise source fails its health tests. The BeagleV-Fire cape and the host
// emulation have neither block.
static int sha3_seed(void)
{
#if !defined(BVF_MMIO) && !defined(HOST_TEST)
    u32 i, st;

    put32(TRNG_BASE + TRNG_CTRL, 1);
    for (i = 0; i < 5; i++) {
        do {
            st = get32(TRNG_BASE + TRNG_STATUS);
            if (st & 0x02) return 1;
        } while (!(st & 0x01));
        put32(SHA3_BASE + SHA3_SEED, get32(TRNG_BASE + TRNG_RANDOM));
    }
    put32(TRNG_BASE + TRNG_CTRL, 0);
#endif
    return 0;
}

// Next message word, or output word, in two shares at word-aligned addresses
static void sha3_put_shares(const u8 *p0, const u8 *p1)
{
#ifdef BVF_MMIO
    put32(SHA3_BASE + SHA3_DATA_IN, *(const u32 *)p0 ^ *(const u32 *)p1);
#elif defined(HOST_TEST)
    put32(SHA3_BASE + SHA3_SHARE1_IN, *(const u32 *)p1);
    put32(SHA3_BASE + SHA3_DATA_IN, *(const u32 *)p0);
#else
    op_mmio_sw(SHA3_BASE + SHA3_SHARE1_IN, op_lw((const u32 *)p1));
    op_mmio_sw(SHA3_BASE + SHA3_DATA_IN, op_lw((const u32 *)p0));
#endif
}

static void sha3_get_shares(u8 *p0, u8 *p1)
{
#ifdef BVF_MMIO
    *(u32 *)p0 = get32(SHA3_BASE + SHA3_DATA_OUT);
    *(u32 *)p1 = 0;
#elif defined(HOST_TEST)
    *(u32 *)p0 = get32(SHA3_BASE + SHA3_SHARE0_OUT);
    *(u32 *)p1 = get32(SHA3_BASE + SHA3_SHARE1_OUT);
#else
    op_sw((u32 *)p0, op_lw((const u32 *)(SHA3_BASE + SHA3_SHARE0_OUT)));
    op_sw((u32 *)p1, op_lw((const u32 *)(SHA3_BASE + SHA3_SHARE1_OUT)));
#endif
}

static u32 load_bytes(const u8 *p, u32 n)
{
    u32 w = 0, k;
    for (k = 0; k < n; k++) w |= (u32)p[k] << (8 * k);
    return w;
}

static void store_bytes(u8 *p, u32 w, u32 n)
{
    u32 k;
    for (k = 0; k < n; k++) p[k] = (u8)(w >> (8 * k));
}

// Hash `msg`. Its first len1 bytes are secret and also have a second share in
// msg1. If out1 is given the output comes in two shares, else unmasked. len1,
// outlen and all four buffers must be word-aligned where shares are used.
static NOINLINE void sha3_run(u32 mode, const u8 *msg, const u8 *msg1, u32 len1, u32 len,
                     u8 *out, u8 *out1, u32 outlen)
{
    u32 i;

    put32(SHA3_BASE + SHA3_MODE, mode);
    put32(SHA3_BASE + SHA3_LEN, len);
    for (i = 0; i < len; i += 4) {
        if (i < len1) sha3_put_shares(msg + i, msg1 + i);
        else put32(SHA3_BASE + SHA3_DATA_IN, load_bytes(msg + i, minu(4, len - i)));
    }
    put32(SHA3_BASE + SHA3_CTRL, 1);                       // absorb_start
    while (!(get32(SHA3_BASE + SHA3_STATUS) & 0x02)) ;      // absorb_done

    put32(SHA3_BASE + SHA3_SQ_LEN, outlen);
    put32(SHA3_BASE + SHA3_CTRL, 2);                       // squeeze_start
    while (!(get32(SHA3_BASE + SHA3_STATUS) & 0x04)) ;      // squeeze_done

    for (i = 0; i < outlen; i += 4) {
        if (out1) sha3_get_shares(out + i, out1 + i);
        else store_bytes(out + i, get32(SHA3_BASE + SHA3_DATA_OUT), minu(4, outlen - i));
    }
}

// ---------------------------------------------------------------------------
// ntt coprocessor
// ---------------------------------------------------------------------------
// ntt_op(op, a, b, out): a,b may be NULL. basemul uses a as A (0..255) and b
// as B (256..511). forward/inverse use a only. Results land back in 0..255.
static void ntt_op(u32 op, const u16 *a, const u16 *b, u16 *out)
{
    int i;

    put32(NTT_BASE + NTT_CTRL, op);                       // set op, reset ptrs
    for (i = 0; i < N; i++) put32(NTT_BASE + NTT_COEFF, a[i]);
    if (op == NTT_OP_MUL) {
        for (i = 0; i < N; i++) put32(NTT_BASE + NTT_COEFF, b[i]);
    }
    put32(NTT_BASE + NTT_CTRL, op | 0x10);                // go
    while (!(get32(NTT_BASE + NTT_STATUS) & 0x02)) ;      // done
    for (i = 0; i < N; i++) out[i] = (u16)(get32(NTT_BASE + NTT_COEFF) & 0xFFF);
    put32(NTT_BASE + NTT_CTRL, NTT_OP_WIPE | 0x10);       // leave nothing behind
    while (!(get32(NTT_BASE + NTT_STATUS) & 0x02)) ;
}

static void ntt_fwd(const u16 *a, u16 *out)   { ntt_op(NTT_OP_FWD, a, 0, out); }
static void ntt_inv(const u16 *a, u16 *out)   { ntt_op(NTT_OP_INV, a, 0, out); }
static void ntt_mul(const u16 *a, const u16 *b, u16 *out)
{
    ntt_op(NTT_OP_MUL, a, b, out);
}

// ---------------------------------------------------------------------------
// Poly arithmetic (normal domain for add/sub, NTT domain for mult via engine)
// ---------------------------------------------------------------------------
// These run on shares of secrets: no data-dependent branches or divisions.
static void poly_addmod(u16 *r, const u16 *a, const u16 *b)
{
    int i;
    for (i = 0; i < N; i++) r[i] = (u16)cond_sub_q((u32)a[i] + b[i]);
}

static void poly_submod(u16 *r, const u16 *a, const u16 *b)
{
    int i;
    for (i = 0; i < N; i++) r[i] = (u16)cond_sub_q((u32)a[i] + Q - b[i]);
}

// ---------------------------------------------------------------------------
// Byte encode / decode (bit packing, LSB-first)
// ---------------------------------------------------------------------------
static void byte_encode(u8 *out, u32 outlen, const u16 *coeffs, u32 d)
{
    u32 acc = 0, bits = 0, k = 0;
    u32 ncoeff = (outlen * 8) / d;
    u32 i;
    for (i = 0; i < ncoeff; i++) {
        acc |= (u32)(coeffs[i] & ((1u << d) - 1)) << bits;
        bits += d;
        while (bits >= 8) {
            out[k >> 3] = (u8)(acc & 0xFF);
            acc >>= 8;
            bits -= 8;
            k += 8;
        }
    }
}

static void byte_decode(u16 *coeffs, u32 ncoeff, const u8 *in, u32 d)
{
    u32 acc = 0, bits = 0, k = 0;
    u32 i;
    for (i = 0; i < ncoeff; i++) {
        while (bits < d) {
            acc |= (u32)in[k >> 3] << bits;
            bits += 8;
            k += 8;
        }
        coeffs[i] = (u16)(acc & ((1u << d) - 1));
        acc >>= d;
        bits -= d;
    }
}

// ---------------------------------------------------------------------------
// Compress / decompress (FIPS 203 section 4.2.1)
// ---------------------------------------------------------------------------
// Division by q uses a reciprocal multiply: a divide instruction can take
// operand-dependent time and leak the message ("KyberSlash").
// floor(n / q) == (n * 645084) >> 31 for all n reached here (x < q, d <= 10).
static u32 compress(u32 x, u32 d)
{
    u32 n = (x << d) + (Q >> 1);
    return (u32)(((unsigned long long)n * 645084u) >> 31) & ((1u << d) - 1);
}

static u32 decompress(u32 y, u32 d)
{
    return (y * Q + (1u << (d - 1))) >> d;      // < q for d <= 11
}

// compress(x, d) == y exactly when (x - lo) mod q < width. y is public.
static void compress_range(u16 *lo, u16 *width, u32 y, u32 d)
{
    u32 off = (Q << d) + (1u << d) - 1 - (Q >> 1);
    u32 a = (Q * y + off) >> d, b = (Q * (y + 1) + off) >> d;     // plus q
    *lo    = (u16)(a >= Q ? a - Q : a);
    *width = (u16)(b - a);
}

// ---------------------------------------------------------------------------
// Sampling
// ---------------------------------------------------------------------------
// SampleNTT(rho, i, j): SHAKE128(rho || j || i), 3-byte rejection, mod q.
// This function computes A[ROW][COL] for arguments (ROW, COL), matching
// FIPS 203: A[i][j] = SampleNTT(rho, i, j).
static void sample_ntt(u16 *out, const u8 *rho, u32 i, u32 j)
{
    u8 buf[768];
    u8 xi[34];
    u32 p, c = 0;

    for (p = 0; p < 32; p++) xi[p] = rho[p];
    xi[32] = (u8)(j & 0xFF);
    xi[33] = (u8)(i & 0xFF);
    sha3_run(SHAKE128_MODE, xi, 0, 0, 34, buf, 0, 768);

    for (p = 0; p + 2 < 768 && c < N; p += 3) {
        u32 b0 = buf[p], b1 = buf[p + 1], b2 = buf[p + 2];
        u32 d1 = b0 | ((b1 & 0x0F) << 8);
        u32 d2 = (b1 >> 4) | (b2 << 4);
        if (d1 < Q) out[c++] = (u16)d1;
        if (c < N && d2 < Q) out[c++] = (u16)d2;
    }
}

// Shared bits to shared coefficients: 4 bits each, as
// (bit 0 + bit 1) - (bit 2 + bit 3). ETA1 = ETA2 = 2 for ML-KEM-768.
static NOINLINE void cbd(u16 *out0, u16 *out1, const u8 *buf0, const u8 *buf1, u32 n)
{
    u32 i, k;

    for (i = 0; i < n; i++) {
        u32 x0 = op_srl(op_lbu(&buf0[i >> 1]), (i & 1) * 4);
        u32 x1 = op_srl(op_lbu(&buf1[i >> 1]), (i & 1) * 4);
        u32 s0 = 0, s1 = 0;
        for (k = 0; k < 4; k++) {
            u32 a0, a1;
            b2a_bit(&a0, &a1, op_and(op_srl(x0, k), 1), op_and(op_srl(x1, k), 1));
            if (k >= 2) {
                op_sub_from(&a0, Q);
                op_sub_from(&a1, Q);
            }
            s0 = op_cond_sub_q(op_add(s0, a0));
            s1 = op_cond_sub_q(op_add(s1, a1));
        }
        op_sh(&out0[i], s0);
        op_sh(&out1[i], s1);
    }
}

// SamplePolyCBD(sigma, nonce): cbd(SHAKE256(sigma || nonce))
static void sample_cbd(u16 out[2][N], u8 sigma[2][32], u32 nonce)
{
    u8 buf[2][128] ALIGNED, xi[33] ALIGNED;
    u32 i;

    for (i = 0; i < 32; i++) xi[i] = sigma[0][i];
    xi[32] = (u8)nonce;
    sha3_run(SHAKE256_MODE, xi, sigma[1], 32, 33, buf[0], buf[1], 128);
    cbd(out[0], out[1], buf[0], buf[1], N);
}

// ---------------------------------------------------------------------------
// K-PKE
// ---------------------------------------------------------------------------
// Secrets are pairs of shares, indexed [0] and [1]. The shares get separate
// buffers, and each goes through the NTT engine on its own.

// acc += invntt(a * s) for public a (NTT domain) and shared s
static NOINLINE void add_product(u16 acc[2][N], const u16 *a, u16 s[2][N])
{
    u16 t[2][N];
    int h;
    for (h = 0; h < 2; h++) {
        ntt_mul(a, s[h], t[h]);
        ntt_inv(t[h], t[h]);
        poly_addmod(acc[h], acc[h], t[h]);
    }
}

// Ciphertext part from a shared polynomial. Encapsulation (ok == 0) publishes
// it: join the shares, compress and write it to c. Decapsulation must not learn
// it: check in shares that it compresses to c, and AND the results into ok.
static void finish_poly(u8 *c, u16 w[2][N], u32 d, u32 *ok)
{
    u16 y[N], lo[32], width[32];
    u32 i, j;

    if (!ok) {
        poly_addmod(y, w[0], w[1]);
        for (i = 0; i < N; i++) y[i] = (u16)compress(y[i], d);
        byte_encode(c, 32 * d, y, d);
        return;
    }
    byte_decode(y, N, c, d);
    for (i = 0; i < N; i += 32) {
        u32 b0, b1;
        for (j = 0; j < 32; j++) compress_range(&lo[j], &width[j], y[i + j], d);
        masked_in_range(&b0, &b1, w[0] + i, w[1] + i, lo, width);
        sec_and(&ok[0], &ok[1], ok[0], ok[1], b0, b1);
    }
}

// acc += decompress(m, 1): each message bit times (q + 1) / 2, which is 1/2
static NOINLINE void add_message(u16 *acc0, u16 *acc1, const u8 *m0, const u8 *m1, u32 n)
{
    u32 i, a0, a1;

    for (i = 0; i < n; i++) {
        b2a_bit(&a0, &a1, op_and(op_srl(op_lbu(&m0[i >> 3]), i & 7), 1),
                op_and(op_srl(op_lbu(&m1[i >> 3]), i & 7), 1));
        a0 = op_srl(op_add(a0, op_and(op_sub(0, op_and(a0, 1)), Q)), 1);
        op_sh(&acc0[i], op_cond_sub_q(op_add(op_lhu(&acc0[i]), a0)));
        a1 = op_srl(op_add(a1, op_and(op_sub(0, op_and(a1, 1)), Q)), 1);
        op_sh(&acc1[i], op_cond_sub_q(op_add(op_lhu(&acc1[i]), a1)));
    }
}

// Encrypt m under ek_pk with randomness r. With ok == 0 the ciphertext is
// written to c, else c is compared with it (see finish_poly).
static void pke_encrypt(u8 *c, u32 *ok, const u8 *ek_pk, u8 m[2][32], u8 r[2][32])
{
    u16 yhat[K][2][N], acc[2][N], e[2][N], apoly[N];
    int i, j, h;

    for (j = 0; j < K; j++) {
        sample_cbd(e, r, j);
        for (h = 0; h < 2; h++) ntt_fwd(e[h], yhat[j][h]);
    }

    // u[i] = e1[i] + sum_j invntt(basemul(A[j][i], yhat[j]))
    for (i = 0; i < K; i++) {
        sample_cbd(acc, r, K + i);
        for (j = 0; j < K; j++) {
            sample_ntt(apoly, ek_pk + K * 384, j, i);   // A^T[i][j] = A[j][i]
            add_product(acc, apoly, yhat[j]);
        }
        finish_poly(c + i * 320, acc, DU, ok);
    }

    // v = e2 + sum_j invntt(basemul(that[j], yhat[j])) + decompress(m, 1)
    sample_cbd(acc, r, 2 * K);
    for (j = 0; j < K; j++) {
        byte_decode(apoly, N, ek_pk + j * 384, 12);
        add_product(acc, apoly, yhat[j]);
    }
    add_message(acc[0], acc[1], m[0], m[1], N);
    finish_poly(c + 960, acc, DV, ok);
}

// Decrypt ciphertext c with the shared key shat
static void pke_decrypt(u8 m[2][32], u16 shat[K][2][N], const u8 *c)
{
    u16 w[2][N], u[N], lo[32], width[32];
    int i, j, h;

    for (h = 0; h < 2; h++)
        for (j = 0; j < N; j++) w[h][j] = 0;
    for (i = 0; i < K; i++) {
        byte_decode(u, N, c + i * 320, DU);
        for (j = 0; j < N; j++) u[j] = (u16)decompress(u[j], DU);
        ntt_fwd(u, u);
        add_product(w, u, shat[i]);
    }

    // w = v - w; v is public and goes into share 0
    byte_decode(u, N, c + 960, DV);
    for (j = 0; j < N; j++) u[j] = (u16)decompress(u[j], DV);
    poly_submod(w[0], u, w[0]);
    for (j = 0; j < N; j++) u[j] = 0;
    poly_submod(w[1], u, w[1]);

    // Message bit = compress(w, 1)
    for (j = 0; j < 32; j++) compress_range(&lo[j], &width[j], 1, 1);
    for (i = 0; i < 8; i++) {
        masked_in_range((u32 *)(m[0] + 4 * i), (u32 *)(m[1] + 4 * i),
                        w[0] + 32 * i, w[1] + 32 * i, lo, width);
    }
}

// ---------------------------------------------------------------------------
// ML-KEM-768
// ---------------------------------------------------------------------------
// The decapsulation key is kept in shares. It is never put together.
typedef struct {
    u16 shat[K][2][N];
    u8  z[2][32] ALIGNED;
    u8  h[32];           // H(ek)
    u8  ek[1184];
} dkey;

static void mlkem_keygen(dkey *dk, u8 d[2][32], u8 z[2][32])
{
    u8 g[2][64] ALIGNED, sigma[2][32] ALIGNED, g_in[33] ALIGNED, *rho = dk->ek + 1152;
    u16 t[2][N], e[2][N], apoly[N];
    int i, j, h;

    for (i = 0; i < 32; i++) g_in[i] = d[0][i];
    g_in[32] = K;                                      // G(d || k), FIPS 203
    sha3_run(SHA3_512_MODE, g_in, d[1], 32, 33, g[0], g[1], 64);
    for (i = 0; i < 32; i++) rho[i] = g[0][i] ^ g[1][i];            // public
    for (h = 0; h < 2; h++)
        for (i = 0; i < 32; i++) sigma[h][i] = g[h][32 + i];

    for (j = 0; j < K; j++) {
        sample_cbd(e, sigma, j);
        for (h = 0; h < 2; h++) ntt_fwd(e[h], dk->shat[j][h]);
    }

    // that[i] = NTT(e[i]) + sum_j A[i][j] * shat[j]
    for (i = 0; i < K; i++) {
        sample_cbd(e, sigma, K + i);
        for (h = 0; h < 2; h++) ntt_fwd(e[h], t[h]);
        for (j = 0; j < K; j++) {
            sample_ntt(apoly, rho, i, j);
            for (h = 0; h < 2; h++) {
                ntt_mul(apoly, dk->shat[j][h], e[h]);
                poly_addmod(t[h], t[h], e[h]);
            }
        }
        poly_addmod(apoly, t[0], t[1]);                             // public
        byte_encode(dk->ek + i * 384, 384, apoly, 12);
    }

    sha3_run(SHA3_256_MODE, dk->ek, 0, 0, 1184, dk->h, 0, 32);
    for (h = 0; h < 2; h++)
        for (i = 0; i < 32; i++) dk->z[h][i] = z[h][i];
}

// (key, r) = G(m || H(ek))
static void derive(u8 key[2][32], u8 r[2][32], u8 m[2][32], const u8 *hash)
{
    u8 g[2][64] ALIGNED, mh[64] ALIGNED;
    int i, h;

    for (i = 0; i < 32; i++) { mh[i] = m[0][i]; mh[32 + i] = hash[i]; }
    sha3_run(SHA3_512_MODE, mh, m[1], 32, 64, g[0], g[1], 64);
    for (h = 0; h < 2; h++)
        for (i = 0; i < 32; i++) { key[h][i] = g[h][i]; r[h][i] = g[h][32 + i]; }
}

// Encaps(ek_pk, m) -> shared secret in shares, ct[1088]
static void mlkem_encaps(u8 ss[2][32], u8 *ct, const u8 *ek_pk, u8 m[2][32])
{
    u8 hash[32], r[2][32] ALIGNED;

    sha3_run(SHA3_256_MODE, ek_pk, 0, 0, 1184, hash, 0, 32);
    derive(ss, r, m, hash);
    pke_encrypt(ct, 0, ek_pk, m, r);
}

// ss = all bits of ok set ? key : jb, everything in shares
static NOINLINE void select_key(u8 ss[2][32], u32 ok[2], u8 key[2][32], u8 jb[2][32])
{
    u32 s, i;

    u32 k0 = op_lw(&ok[0]), k1 = op_lw(&ok[1]);

    for (s = 16; s; s >>= 1) sec_and(&k0, &k1, k0, k1, op_srl(k0, s), op_srl(k1, s));
    k0 = op_sub(0, op_and(k0, 1));
    k1 = op_sub(0, op_and(k1, 1));
    for (i = 0; i < 32; i += 4) {
        u32 j0 = op_lw((u32 *)(jb[0] + i)), j1 = op_lw((u32 *)(jb[1] + i)), z0, z1;
        sec_and(&z0, &z1, op_xor(op_lw((u32 *)(key[0] + i)), j0),
                op_xor(op_lw((u32 *)(key[1] + i)), j1), k0, k1);
        op_sw((u32 *)(ss[0] + i), op_xor(z0, j0));
        op_sw((u32 *)(ss[1] + i), op_xor(z1, j1));
    }
}

// Decaps(dk, c) -> shared secret in shares. Neither the decrypted message nor
// the outcome of the ciphertext check is ever unmasked.
static void mlkem_decaps(u8 ss[2][32], dkey *dk, u8 *c)
{
    u8 m[2][32] ALIGNED, r[2][32] ALIGNED, key[2][32] ALIGNED;
    u8 zc[1120] ALIGNED, jb[2][32] ALIGNED;
    u32 ok[2] = {0xFFFFFFFFu, 0};
    int i;

    pke_decrypt(m, dk->shat, c);
    derive(key, r, m, dk->h);
    pke_encrypt(c, ok, dk->ek, m, r);

    // Implicit rejection: always compute J(z || c)
    for (i = 0; i < 32; i++) zc[i] = dk->z[0][i];
    for (i = 0; i < 1088; i++) zc[32 + i] = c[i];
    sha3_run(SHAKE256_MODE, zc, dk->z[1], 32, 1120, jb[0], jb[1], 32);

    select_key(ss, ok, key, jb);
}

// ---------------------------------------------------------------------------
// UART
// ---------------------------------------------------------------------------
#ifdef BVF_MMIO
// Board build: firmware banner goes to the Linux console.
static void uart_putc(u8 ch)
{
    fputc(ch, stdout);
    fflush(stdout);
}
#else
static void uart_putc(u8 ch)
{
    while (get32(UART_BASE + UART_STATUS) & UART_TXBUSY) ;
    put32(UART_BASE + UART_TX_DATA, ch);
}
#endif

static void uart_puts(const char *s)
{
    while (*s) uart_putc((u8)*s++);
}

// ---------------------------------------------------------------------------
// main: self-test against the FIPS 203 KATs
// ---------------------------------------------------------------------------
static u8 kat_d[2][32] ALIGNED, kat_z[2][32] ALIGNED, kat_m[2][32] ALIGNED;
static dkey dk;
static u8 ct[1088], ss[2][32] ALIGNED;

static int mem_eq(const u8 *a, const u8 *b, u32 n)
{
    u32 i;
    for (i = 0; i < n; i++)
        if (a[i] != b[i]) return 0;
    return 1;
}

// The test joins shares to compare them with the reference values
static int shares_eq(u8 a[2][32], const u8 *b)
{
    u32 i, bad = 0;
    for (i = 0; i < 32; i++) bad |= (u32)(a[0][i] ^ a[1][i] ^ b[i]);
    return bad == 0;
}

static int dk_eq(const u8 *b)
{
    u16 s[N];
    u8 buf[384];
    int i, good = 1;
    for (i = 0; i < K; i++) {
        poly_addmod(s, dk.shat[i][0], dk.shat[i][1]);
        byte_encode(buf, 384, s, 12);
        good &= mem_eq(buf, b + i * 384, 384);
    }
    return good & mem_eq(dk.ek, b + 1152, 1184) & mem_eq(dk.h, b + 2336, 32) &
           shares_eq(dk.z, b + 2368);
}

static void share_seed(u8 a[2][32], u32 first)
{
    u32 i;
    for (i = 0; i < 32; i++) {
        a[1][i] = (u8)rnd32();
        a[0][i] = (u8)((first + i) ^ a[1][i]);
    }
}

#ifdef HOST_TEST
static int mlkem_self_test(void)
#else
int main(void)
#endif
{
#ifdef BVF_MMIO
    if (bvf_open() != 0) {
        fprintf(stderr, "open /dev/mem failed (run as root)\n");
        return 1;
    }
#endif
    u32 fail = 0;

    if (sha3_seed() != 0) {
        uart_puts("TRNG FAIL\r\n");
        return 1;
    }

    share_seed(kat_d, 0);
    share_seed(kat_z, 32);
    share_seed(kat_m, 64);

    mlkem_keygen(&dk, kat_d, kat_z);
    if (!dk_eq(kat_dk) || !mem_eq(dk.ek, kat_pk, 1184)) fail |= 1;

    mlkem_encaps(ss, ct, dk.ek, kat_m);
    if (!mem_eq(ct, kat_ct, 1088) || !shares_eq(ss, kat_ss)) fail |= 2;

    mlkem_decaps(ss, &dk, ct);
    if (!shares_eq(ss, kat_ss)) fail |= 4;

    // implicit rejection: corrupt the first, then the last ciphertext byte
    ct[0] ^= 1;
    mlkem_decaps(ss, &dk, ct);
    if (!shares_eq(ss, kat_ss_rej_first)) fail |= 8;
    ct[0] ^= 1;
    ct[1087] ^= 1;
    mlkem_decaps(ss, &dk, ct);
    if (!shares_eq(ss, kat_ss_rej_last)) fail |= 16;
    ct[1087] ^= 1;
#ifdef HOST_DEBUG
    printf("failed steps: %02x\n", fail);
#endif

    uart_puts("MLKEM SW ");
    uart_puts(fail ? "FAIL\r\n" : "OK\r\n");
    return fail ? 1 : 0;
}

#ifdef HOST_TEST
// Host test entry point: run the KAT self-test, print per-stage results.
int host_main(void)
{
    int r = mlkem_self_test();
    return r;
}
#endif
