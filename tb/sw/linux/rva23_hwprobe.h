/* Linux v6.12 UAPI numbers for freestanding fixtures without a new sysroot. */
#ifndef MINTS_TEST_RVA23_HWPROBE_H
#define MINTS_TEST_RVA23_HWPROBE_H
#include <stdint.h>

#define MINTS_HWPROBE_IMA_EXT_0 4
#define MINTS_HWPROBE_ZICBOZ_BLOCK_SIZE 6
#define MINTS_IMA_FD (UINT64_C(1) << 0)
#define MINTS_IMA_C (UINT64_C(1) << 1)
#define MINTS_IMA_V (UINT64_C(1) << 2)
#define MINTS_EXT_ZBA (UINT64_C(1) << 3)
#define MINTS_EXT_ZBB (UINT64_C(1) << 4)
#define MINTS_EXT_ZBS (UINT64_C(1) << 5)
#define MINTS_EXT_ZICBOZ (UINT64_C(1) << 6)
#define MINTS_CANDIDATE_EXTRA (MINTS_IMA_FD | MINTS_IMA_V | MINTS_EXT_ZBA | \
                               MINTS_EXT_ZBB | MINTS_EXT_ZBS | MINTS_EXT_ZICBOZ)

struct mints_hwprobe {
    int64_t key;
    uint64_t value;
};

static inline unsigned long mints_linux_hwcap(const unsigned long *stack)
{
    const unsigned long *env = stack + 2 + stack[0];
    while (*env++)
        ;
    for (const unsigned long *aux = env; aux[0]; aux += 2)
        if (aux[0] == 16) /* AT_HWCAP */
            return aux[1];
    return 0;
}
#endif
