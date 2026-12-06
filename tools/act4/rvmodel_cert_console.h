// The Sail signature build overrides these DUT I/O macros independently.
#undef RVMODEL_IO_WRITE_STR
#define RVMODEL_IO_WRITE_STR(r1, r2, r3, ptr) \
  li r2, 0x10000000; \
1: lbu r1, 0(ptr); beqz r1, 2f; \
   sb r1, 0(r2); addi ptr, ptr, 1; j 1b; \
2:
