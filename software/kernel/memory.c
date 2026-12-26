/* Even with -ffreestanding, GCC may lower structure copies to memcpy.
 * Keep this symbol available when the linker performs LTO. */
#include <stddef.h>

__attribute__((used, externally_visible, noinline))
void *memcpy(void *restrict dst, const void *restrict src, size_t n)
{
    unsigned char *to = dst;
    const unsigned char *from = src;
    while (n--) *to++ = *from++;
    return dst;
}
