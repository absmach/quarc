// boot_leak.c - runs one masked step of the ML-KEM firmware again and again
// for tb/leak_soc.cpp, which chooses the step and places the shares in RAM.
#define main mlkem_main
#include "mlkem_sw.c"
#undef main

#define IN    ((u8 (*)[512])0x00017000)              // the two shares
#define OUT   ((u8 (*)[512])0x00017400)
#define MARK  (*(volatile u32 *)0x00017800)
#define STEP  (*(volatile u32 *)0x00017804)

static u16 pub[N];                                   // public operand

int main(void)
{
    u32 one[32], i;
    u16 *lo = (u16 *)one, *width = lo + 32;

    if (sha3_seed() != 0) return 1;
    for (i = 0; i < N; i++) pub[i] = (u16)rnd_q();
    for (i = 0; i < 32; i++) compress_range(&lo[i], &width[i], i * 31, DU);
    for (;;) {
        MARK = 1;                                    // new inputs, please
        i = STEP;
        MARK = 2;                                    // start
        switch (i) {
        case 0: {
            u32 *a = (u32 *)IN[0], *b = (u32 *)IN[1], z0, z1;
            sec_and(&z0, &z1, op_lw(&a[0]), op_lw(&b[0]), op_lw(&a[1]), op_lw(&b[1]));
            op_sw((u32 *)OUT[0], z0);
            op_sw((u32 *)OUT[1], z1);
            break;
        }
        case 1: cbd((u16 *)OUT[0], (u16 *)OUT[1], IN[0], IN[1], 16); break;
        case 2: masked_in_range((u32 *)OUT[0], (u32 *)OUT[1], (u16 *)IN[0], (u16 *)IN[1], lo, width); break;
        case 3: add_message((u16 *)OUT[0], (u16 *)OUT[1], IN[0], IN[1], 16); break;
        case 4: sha3_run(SHAKE256_MODE, IN[0], IN[1], 32, 33, OUT[0], OUT[1], 32); break;
        case 5: {
            // ok, key and jb, one share after the other
            u32 *in0 = (u32 *)IN[0], *in1 = (u32 *)IN[1], *x = (u32 *)OUT[0];
            for (i = 0; i < 8; i++) op_sw(&x[i], op_lw(&in0[1 + i]));
            for (i = 0; i < 8; i++) op_sw(&x[16 + i], op_lw(&in0[9 + i]));
            for (i = 0; i < 8; i++) op_sw(&x[8 + i], op_lw(&in1[1 + i]));
            for (i = 0; i < 8; i++) op_sw(&x[24 + i], op_lw(&in1[9 + i]));
            op_sw(&x[32], op_lw(&in0[0]));
            op_sw(&x[33], op_lw(&in1[0]));
            select_key((u8 (*)[32])&x[40], &x[32], (u8 (*)[32])x, (u8 (*)[32])&x[16]);
            break;
        }
        case 6: add_product((u16 (*)[N])OUT, pub, (u16 (*)[N])IN); break;
        }
        MARK = 3;                                    // done
    }
}
