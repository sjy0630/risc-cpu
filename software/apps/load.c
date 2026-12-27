/* AP01/AP02/AP03 are task images, independent of the boot protocol. Only the shell
 * consumes RX. Keep scheduling other tasks, but defer their notifications
 * until binary mode has ended. The Boot stack is unused while TinyOS runs. */
#include "shell.h"

typedef unsigned u32;
#define REG(addr) (*(volatile u32 *)(addr))
#define STATUS REG(0x40000018u)
#define CTRL REG(0x4000001cu)
#define RX REG(0x40000010u)
#define CODE_CTRL REG(0x40000024u)
#define CODE ((volatile u32 *)0x10004000u)
#define SNAPSHOT ((volatile unsigned char *)APP_SNAPSHOT)
enum { RX_READY = 1, RX_ERRORS = 12, HZ = 50000000, LOAD = 1, EXEC = 2 };

static inline u32 ticks(void)
{
    u32 t;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(t) :: "memory");
    return t;
}

static int next_byte(void)
{
    u32 start = ticks();
    do {
        u32 status = STATUS;
        if (status & RX_ERRORS) break;
        if (status & RX_READY) return (int)(RX & 255u);
        yield();
    } while (ticks() - start < HZ);
    return -1;
}

unsigned kept; /* one bit per manual bank, all bits for AP01/AP02 */

static void restore_execution(void)
{
    unsigned any = 0;
    for (unsigned i = 0; i < NBANK; ++i)
        if (images[i].bytes) {
            if (!images[active_bank].bytes) active_bank = i;
            any = EXEC;
        }
    CODE_CTRL = any;
}

int unload_image(unsigned bank)
{
    if (!images[bank].bytes) return ESRCH;
    kept &= ~(images[bank].meta.abi == LIVE_ABI ? 7u : 1u << bank);
    images[bank].bytes = 0;
    restore_execution();
    return 0;
}

/* Never pass a corrupt frame's queued tail to the command parser. */
static int discard(void)
{
    restore_execution();
    u32 last = ticks();
    do {
        u32 status = STATUS;
        if (status & RX_ERRORS) CTRL = RX_ERRORS;
        if (status & RX_READY) (void)RX;
        if (status & (RX_READY | RX_ERRORS)) last = ticks();
        else yield();
    } while (ticks() - last < HZ / 20);
    return EIO;
}

static u32 crc_byte(u32 crc, u32 c)
{
    crc ^= c;
    for (int k = 0; k < 8; ++k)
        crc = (crc >> 1) ^ ((0u - (crc & 1u)) & 0xedb88320u);
    return crc;
}

static int valid_meta(const LiveMeta *m, int bank)
{
    if (bank < 0) {
        if (m->abi != LIVE_ABI || m->devices > DEV_ALL) return 0;
    } else if (m->abi != 2 || m->devices >> 2 != bank) return 0;
    const char *s = m->name;
    if (!s[0] || s[NAME_BYTES - 1]) return 0;
    for (unsigned i = 0; i < NAME_BYTES; ++i) {
        if (!s[i]) continue;
        if (i && !s[i-1]) return 0;
        if (s[i] >= 'a' && s[i] <= 'z') continue;
        if (!i || (s[i] != '_' && (s[i] < '0' || s[i] > '9'))) return 0;
    }
    for (unsigned i = 0; i <= APP; ++i)
        if (registry[i].entry && equal(s, registry[i].name)) return 0;
    for (unsigned i = 0; i < NBANK; ++i)
        if (images[i].bytes && equal(s, images[i].meta.name) &&
            (pid_of(APP+i) >= 0 || (bank >= 0 && (kept & (1u << i))))) return 0;
    return !topic(s, 0);
}

/* bank = -1 selects the legacy full-size image. The requested bank is
 * independently checked against the link address encoded in the packet. */
int receive_app(int bank, const char *name)
{
    unsigned target = bank < 0 ? 0 : (unsigned)bank;
    unsigned off = bank_offset(target);
    unsigned size = bank < 0 ? APP_BYTES : bank_size(target);
    Image *image = &images[target];
    u32 h[4] = {0}, crc = ~0u, word = 0;
    LiveMeta meta = { LIVE_ABI, 0, "app" };
    for (u32 i = 0; i < 16; ++i) {
        int c = next_byte();
        /* Ignore the optional LF after a terminal's load + CRLF. */
        if (!i && c == '\n') c = next_byte();
        if (c < 0) return discard();
        h[i / 4] |= (u32)c << (8 * (i & 3));
    }
    u32 code = h[1], data = h[2];
    int named = h[0] == 0x32305041u || h[0] == 0x33305041u;
    if ((bank >= 0) != (h[0] == 0x33305041u)) return discard();
    if ((!named && h[0] != 0x31305041u) || !code || (code & 3) ||
        code > size || data > size / 2) return discard();
    if (named) {
        for (unsigned i = 0; i < sizeof(meta); ++i) {
            int c = next_byte();
            if (c < 0) return discard();
            ((unsigned char *)&meta)[i] = c;
            crc = crc_byte(crc, c);
        }
        if (!valid_meta(&meta, bank) || (name && !equal(name, meta.name))) return discard();
        meta.devices &= DEV_ALL;
    }
    /* Keep the previous program executable through the header and up to
     * the first complete word. Only invalidate overlapping images. */
    for (u32 i = 0; i < code + data; ++i) {
        int c = next_byte();
        if (c < 0) return discard();
        crc = crc_byte(crc, c);
        if (i < code) {
            word |= (u32)c << (8 * (i & 3));
            if ((i & 3) == 3) {
                if (i == 3) {
                    if (bank < 0) {
                        kept = 0;
                        for (unsigned j = 0; j < NBANK; ++j) images[j].bytes = 0;
                    }
                    if (images[0].meta.abi == LIVE_ABI) images[0].bytes = 0;
                    image->bytes = 0;
                    CODE_CTRL = LOAD;
                }
                CODE[(off + i) / 4] = word;
                word = 0;
            }
        } else SNAPSHOT[off/2 + i - code] = (unsigned char)c;
        if ((i & 15) == 15) yield();
    }
    if (~crc != h[3] || (STATUS & RX_ERRORS)) return discard();
    /* Avoid exposing stale instructions or initializers from a larger app. */
    for (u32 i = code / 4; i < size / 4; ++i) CODE[off/4 + i] = 0x00100073u;
    for (u32 i = data; i < size/2; ++i) SNAPSHOT[off/2 + i] = 0;
    CODE_CTRL = EXEC;
    for (unsigned i = 0; i < NBANK; ++i)
        if (images[i].bytes && equal(meta.name, images[i].meta.name)) images[i].bytes = 0;
    image->meta = meta;
    image->data_bytes = data;
    image->crc = h[3];
    image->bytes = code;
    active_bank = target;
    return 0;
}
