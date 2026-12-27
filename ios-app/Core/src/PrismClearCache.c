#include <stddef.h>

#if defined(__APPLE__)
#include <libkern/OSCacheControl.h>

/* MIR calls GCC's __clear_cache, which the iOS linker does not provide. */
void __clear_cache(void *start, void *end) {
    if (start != NULL && end != NULL && (char *)end > (char *)start) {
        sys_icache_invalidate(start, (size_t)((char *)end - (char *)start));
    }
}
#endif
