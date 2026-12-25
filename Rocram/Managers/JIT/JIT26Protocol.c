#include "JIT26Protocol.h"

#if defined(__APPLE__)
#include <libkern/OSCacheControl.h>
#endif

#if defined(__arm64__)

// The universal script recognizes x16 = 1 as "prepare region" (arguments in
// x0 and x1) and x16 = 0 as "detach". The breakpoint immediate is 0xf00d.

__attribute__((noinline, optnone, naked))
void *rocram_jit26_prepare_region(void *address, size_t length) {
    __asm__ volatile(
        "mov x16, #1\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

__attribute__((noinline, optnone, naked))
void rocram_jit26_detach(void) {
    __asm__ volatile(
        "mov x16, #0\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

#if defined(__APPLE__)
void rocram_clear_icache(void *start, size_t length) {
    sys_icache_invalidate(start, length);
}
#else

void rocram_clear_icache(void *start, size_t length) {
    __builtin___clear_cache((char *)start, (char *)start + length);
}

#endif

#else

// The simulator and other architectures never have the TXM protocol.
void *rocram_jit26_prepare_region(void *address, size_t length) {
    (void)address;
    (void)length;
    return NULL;
}

void rocram_jit26_detach(void) {
}

void rocram_clear_icache(void *start, size_t length) {
    (void)start;
    (void)length;
}

#endif
