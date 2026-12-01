#include <stdint.h>

enum { capacity = 144 };

struct sample_pair {
    int32_t x, y;
};

static uint8_t u8_a[capacity], u8_b[capacity];
static uint16_t sums[capacity];
static struct sample_pair pairs[capacity];
static int32_t xs[capacity], ys[capacity];
static float fp_a[capacity], fp_b[capacity];
static double accum[capacity];

/* Keep the trip count dynamic so each call runs the generated VLA loop. */
__attribute__((noipa))
void add_wide(uint16_t *restrict out, const uint8_t *restrict a,
              const uint8_t *restrict b, unsigned n)
{
    for (unsigned i = 0; i < n; ++i)
        out[i] = a[i] + b[i];
}

__attribute__((noipa))
void split_pairs(int32_t *restrict x, int32_t *restrict y,
                 const struct sample_pair *restrict input, unsigned n)
{
    for (unsigned i = 0; i < n; ++i) {
        x[i] = input[i].x;
        y[i] = input[i].y;
    }
}

__attribute__((noipa))
void accumulate_wide(double *restrict out, const float *restrict a,
                     const float *restrict b, unsigned n)
{
    for (unsigned i = 0; i < n; ++i)
        out[i] += (double)a[i] * (double)b[i];
}

/* Keep data preparation and the oracle scalar. Guard every output tail. */
__attribute__((optimize("no-tree-vectorize")))
int vector_c_main(void)
{
    static const unsigned lengths[] = {0, 1, 3, 7, 8, 15, 16, 17, 31, 64, 65, 127};
    for (unsigned i = 0; i < capacity; ++i) {
        u8_a[i] = (uint8_t)(241 + 37 * i);
        u8_b[i] = (uint8_t)(19 + 43 * i);
        pairs[i].x = 3000 - 67 * (int)i;
        pairs[i].y = -5000 + 113 * (int)i;
        fp_a[i] = ((int)(i % 19) - 9) * 0.25f;
        fp_b[i] = ((int)(i % 13) - 6) * 0.5f;
    }
    for (unsigned k = 0; k < sizeof lengths / sizeof lengths[0]; ++k) {
        unsigned n = lengths[k];
        for (unsigned i = 0; i < capacity; ++i) {
            sums[i] = 0xaaaa;
            xs[i] = 0x12345678;
            ys[i] = 0x23456789;
            accum[i] = 5.25;
        }
        add_wide(sums, u8_a, u8_b, n);
        split_pairs(xs, ys, pairs, n);
        accumulate_wide(accum, fp_a, fp_b, n);
        for (unsigned i = 0; i < capacity; ++i) {
            if (sums[i] != (i < n ? u8_a[i] + u8_b[i] : 0xaaaa))
                return 3;
            if (xs[i] != (i < n ? pairs[i].x : 0x12345678) ||
                ys[i] != (i < n ? pairs[i].y : 0x23456789))
                return 5;
            double expected = 5.25;
            if (i < n)
                expected += (double)fp_a[i] * (double)fp_b[i];
            if (accum[i] != expected)
                return 7;
        }
    }
    return 1; /* HTIF success. */
}
