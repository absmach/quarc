// masked.h - arithmetic on secrets split into two shares (first order)
//
// Boolean sharing:    x = x0 ^ x1
// Arithmetic sharing: x = x0 + x1 mod q
//
// Each share alone is uniformly random. No variable here may ever depend on
// both shares of a secret unless a fresh random value hides it. Everything runs
// in constant time.
//
// That is not enough on a real CPU: when one share follows the other through
// the same register, operand path or bus, the change between them depends on the
// secret. Code that handles both shares therefore uses only the op_ functions
// below. Each clears its destination first and ends with an instruction that
// drives the operand paths to zero. boot_leak.c and tb/leak_soc.cpp check this
// on the simulated SoC.
//
// Needs u32/u16/u8, Q and rnd32() from the including file.

// Inlined so that the compiler does not pass both shares through the stack
#define INLINE inline __attribute__((always_inline))

// Hide a value's origin from the optimizer, so that masked selects do not turn
// into branches and masked sums are evaluated in the order written.
static INLINE u32 ct_barrier(u32 x)
{
    __asm__ volatile("" : "+r"(x));
    return x;
}

#if defined(__riscv) && __riscv_xlen == 32
#define FLUSH "\n\tadd zero,zero,zero"
#define OP2(name, insn, expr)                                                  \
    static INLINE u32 name(u32 a, u32 b)                                       \
    {                                                                          \
        u32 d;                                                                 \
        __asm__ volatile("li %0,0\n\t" insn " %0,%1,%2" FLUSH                   \
                         : "=&r"(d) : "r"(a), "r"(b));                         \
        return d;                                                              \
    }
#define OP_LOAD(name, insn, type)                                              \
    static INLINE u32 name(const type *p)                                      \
    {                                                                          \
        u32 d;                                                                 \
        __asm__ volatile("li %0,0\n\t" insn " %0,0(%1)" FLUSH                   \
                         : "=&r"(d) : "r"(p), "m"(*p));                        \
        return d;                                                              \
    }
#define OP_STORE(name, insn, type)                                             \
    static INLINE void name(type *p, u32 v)                                    \
    {                                                                          \
        __asm__ volatile(insn " zero,0(%2)" FLUSH "\n\t" insn " %1,0(%2)" FLUSH \
                         "\n\tli %1,0"                                         \
                         : "=m"(*p), "+&r"(v) : "r"(p));                       \
    }
#else       // host builds: function only
#define OP2(name, insn, expr) static INLINE u32 name(u32 a, u32 b) { return expr; }
#define OP_LOAD(name, insn, type) static INLINE u32 name(const type *p) { return *p; }
#define OP_STORE(name, insn, type) static INLINE void name(type *p, u32 v) { *p = (type)v; }
#endif
#if defined(__riscv) && __riscv_xlen == 32
// To a device register, without the clearing write
static INLINE void op_mmio_sw(u32 addr, u32 v)
{
    __asm__ volatile("sw %0,0(%1)" FLUSH "\n\tli %0,0" : "+&r"(v) : "r"(addr) : "memory");
}
#endif
OP2(op_xor, "xor", a ^ b)
OP2(op_and, "and", a & b)
OP2(op_add, "add", a + b)
OP2(op_sub, "sub", a - b)
OP2(op_srl, "srl", a >> (b & 31))
OP_LOAD(op_lw, "lw", u32)
OP_LOAD(op_lhu, "lhu", u16)
OP_LOAD(op_lbu, "lbu", u8)
OP_STORE(op_sw, "sw", u32)
OP_STORE(op_sh, "sh", u16)

// *a ^= b in place, for a b that is fresh or belongs to the same share
static INLINE void op_xor_to(u32 *a, u32 b)
{
#if defined(__riscv) && __riscv_xlen == 32
    __asm__ volatile("xor %0,%0,%1" FLUSH : "+r"(*a) : "r"(b));
#else
    *a ^= b;
#endif
}

// *a = b - *a in place, for a public b
static INLINE void op_sub_from(u32 *a, u32 b)
{
#if defined(__riscv) && __riscv_xlen == 32
    __asm__ volatile("sub %0,%1,%0" FLUSH : "+&r"(*a) : "r"(b));
#else
    *a = b - *a;
#endif
}

// t in [0, 2q) -> t mod q
static INLINE u32 op_cond_sub_q(u32 t)
{
    t = op_sub(t, Q);
    return op_add(t, op_and(op_sub(0, op_srl(t, 31)), Q));
}

// m ? b : a, for m = 0 or all ones
static INLINE u32 op_select(u32 m, u32 a, u32 b)
{
    return op_xor(a, op_and(m, op_xor(a, b)));
}

// The same for code that handles one share at a time
static INLINE u32 cond_sub_q(u32 t)            // t in [0, 2q) -> t mod q
{
    t -= Q;
    return t + (ct_barrier(0u - (t >> 31)) & Q);
}

// Uniform in 0..q-1, up to a bias of 2^-20
static INLINE u32 rnd_q(void)
{
    return (u32)(((unsigned long long)rnd32() * Q) >> 32);
}

// (z0,z1) = (a0,a1) & (b0,b1), bitwise. The sharings of a and b must be
// independent of each other.
static INLINE void sec_and(u32 *z0, u32 *z1, u32 a0, u32 a1, u32 b0, u32 b1)
{
    u32 r = rnd32();
    u32 t = op_xor(r, op_and(a0, b1));
    t = op_xor(t, op_and(a1, b0));
    *z0 = op_xor(op_and(a0, b0), r);
    *z1 = op_xor(op_and(a1, b1), t);
}

// One Boolean-shared bit to arithmetic shares. With u = x0 - r:
//   x1 = 0: x = u + r          x1 = 1: x = (1 - u) + (-r)
static INLINE void b2a_bit(u32 *a0, u32 *a1, u32 x0, u32 x1)
{
    u32 r = rnd_q();
    u32 u = op_cond_sub_q(op_sub(op_add(x0, Q), r));
    u32 m = op_sub(0, x1);
    *a0 = op_select(m, u, op_cond_sub_q(op_sub(Q + 1, u)));
    *a1 = op_select(m, r, op_cond_sub_q(op_sub(Q, r)));
}

// Transpose a 32x32 bit matrix: bit j of a[i] <-> bit i of a[j]
static void transpose32(u32 *a)
{
    u32 m = 0x0000FFFF, j, k, t;
    for (j = 16; j; j >>= 1, m ^= m << j)
        for (k = 0; k < 32; k = (k + j + 1) & ~j) {
            t = ((a[k] >> j) ^ a[k + j]) & m;
            a[k] ^= t << j;
            a[k + j] ^= t;
        }
}

// For 32 arithmetically shared values w and public ranges, bit i of the
// Boolean-shared result says whether (w[i] - lo[i]) mod q < width[i].
//
// With s = ((w0 - lo) mod q) + w1, that is s < width or q <= s < q + width:
// the XOR of the signs of s - width, s - q and s - (q + width). Each sign comes
// from a bitsliced 14-bit masked addition; the constants go into share 0.
static __attribute__((noinline)) void masked_in_range(u32 *out0, u32 *out1, const u16 *w0, const u16 *w1,
                            const u16 *lo, const u16 *width)
{
    u32 x01[32], x2[32], y[32];
    u32 n0 = 0, n1 = 0, i, j;

    for (i = 0; i < 32; i++) {
        u32 x = cond_sub_q((u32)w0[i] + Q - lo[i]);
        x01[i] = ((x - width[i]) & 0x3FFF) | (x - Q) << 16;
        x2[i]  = x - Q - width[i];
    }
    for (i = 0; i < 32; i++) y[i] = w1[i];
    transpose32(x01);
    transpose32(x2);
    transpose32(y);

    for (j = 0; j < 3; j++) {
        const u32 *x = (j == 0) ? x01 : (j == 1) ? x01 + 16 : x2;
        u32 c0 = 0, c1 = 0;
        for (i = 0; i < 13; i++) {
            // carry' = c ^ ((x ^ c) & (y ^ c)), with x and y freshly shared
            u32 a = rnd32(), b = rnd32(), z0, z1;
            sec_and(&z0, &z1, op_xor(op_xor(op_lw(&x[i]), a), c0), op_xor(a, c1),
                    op_xor(b, c0), op_xor(op_xor(op_lw(&y[i]), b), c1));
            op_xor_to(&c0, z0);
            op_xor_to(&c1, z1);
        }
        op_xor_to(&n0, op_xor(op_lw(&x[13]), c0));
        op_xor_to(&n1, c1);
    }
    op_sw(out0, n0);
    op_sw(out1, n1);
}
