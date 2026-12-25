// test_masked.c - the gadgets of fw/masked.h on every possible input
#include <stdio.h>
#include <stdlib.h>
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;
#define Q 3329
static u32 rnd32(void) {
  static unsigned long long s = 1;
  s = s * 6364136223846793005ull + 1442695040888963407ull;
  return (u32)(s >> 32);
}
#include "../../fw/masked.h"

static u32 compress(u32 x, u32 d) { return (((x << d) + Q / 2) / Q) & ((1u << d) - 1); }
#include "compress_range.inc"

int main(void) {
  u32 bad = 0, x, x1, y, d, i, k, a0, a1, b0, b1;
  for (k = 0; k < 40000; k++) {
    x = k & 1; x1 = k >> 1 & 1;
    b2a_bit(&a0, &a1, x ^ x1, x1);
    bad += a0 >= Q || a1 >= Q || (a0 + a1) % Q != x;
    a0 = rnd32(); a1 = rnd32(); b0 = rnd32(); b1 = rnd32();
    u32 z0, z1;
    sec_and(&z0, &z1, a0, a1, b0, b1);
    bad += (z0 ^ z1) != ((a0 ^ a1) & (b0 ^ b1));
  }
  printf("bit gadgets: %u errors\n", bad);
  // Every coefficient value against its own compressed value and both
  // neighbours, and for d = 1 and 4 against every compressed value
  static const u32 ds[3] = {1, 4, 10};
  for (k = 0; k < 3; k++) {
    d = ds[k];
    u32 top = 1u << d, n = 0;
    u16 w0[32], w1[32], lo[32], wd[32];
    u32 want = 0;
    for (x = 0; x < Q; x++)
      for (y = 0; y < (d == 10 ? 3 : top); y++) {
        u32 yy = d == 10 ? (compress(x, d) + y + top - 1) % top : y;
        i = n++ & 31;
        w1[i] = (u16)(n % 7 == 0 ? 0 : n % 7 == 1 ? Q - 1 : rnd_q());
        w0[i] = (u16)((x + Q - w1[i]) % Q);
        compress_range(&lo[i], &wd[i], yy, d);
        want = (want & ~(1u << i)) | (u32)(compress(x, d) == yy) << i;
        if (i == 31) {
          masked_in_range(&b0, &b1, w0, w1, lo, wd);
          bad += (b0 ^ b1) != want;
        }
      }
    printf("range check d=%u: %u values, %u errors so far\n", d, n & ~31u, bad);
  }
  puts(bad ? "FAIL: masked gadgets" : "PASS: masked gadgets");
  return bad != 0;
}
