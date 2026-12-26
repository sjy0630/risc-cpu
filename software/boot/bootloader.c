/* RV01 (8 KiB IMEM) and RV02 (16 KiB IMEM) share the same 8 KiB data segment. */
typedef unsigned int u32;
#define REG(addr) (*(volatile u32 *)(addr))
#define RXDATA    REG(0x40000010u)
#define TXDATA    REG(0x40000014u)
#define STATUS    REG(0x40000018u)
#define CTRL      REG(0x4000001cu)
#define BOOT_CTRL REG(0x40000020u)

enum {
    RX_READY = 1, TX_READY = 2, RX_ERRORS = 4 | 8, TX_IDLE = 16,
    ACK = 0x06, NAK = 0x15,
    IMEM_WINDOW = 0x10000000u, APP_RAM = 0x2000u, SEGMENT_BYTES = 8192u
};

#ifndef BOOT_CLOCK_HZ
#define BOOT_CLOCK_HZ 50000000u
#endif

static inline u32 ticks(void)
{
    u32 t;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(t));
    return t;
}

static void send_byte(u32 c)
{
    while (!(STATUS & TX_READY)) {}
    TXDATA = c;
}

/* 采用无符号差值，允许 mcycle 的低 32 位在接收期间回绕。 */
static int receive_byte(int waiting_for_header)
{
    u32 start = ticks();
    for (;;) {
        u32 status = STATUS;
        if (status & RX_ERRORS)
            return -1;
        if (status & RX_READY)
            return (int)(RXDATA & 255u);
        if (ticks() - start >= BOOT_CLOCK_HZ) {
            if (!waiting_for_header)
                return -1;
            for (const char *p = "READY\r\n"; *p; ++p)
                send_byte(*p);
            start = ticks();
        }
    }
}

static u32 update_crc(u32 crc, u32 byte)
{
    crc ^= byte;
    for (unsigned i = 0; i < 8; ++i)
        crc = (crc >> 1) ^ ((0u - (crc & 1u)) & 0xedb88320u);
    return crc;
}

static int receive_image(void)
{
    static const unsigned char headers[][12] = {
        { 'R', 'V', '0', '1', 0, 0x20, 0, 0, 0, 0x20, 0, 0 },
        { 'R', 'V', '0', '2', 0, 0x40, 0, 0, 0, 0x20, 0, 0 }
    };
    for (const char *p = "READY\r\n"; *p; ++p)
        send_byte(*p);
    u32 crc = ~0u, large = 0;
    for (unsigned i = 0; i < sizeof(headers[0]); ++i) {
        int b = receive_byte(i == 0);
        if (i == 3 && b == '2') large = 1;
        if (b != headers[large][i])
            return 0;
        crc = update_crc(crc, (u32)b);
    }

    /* 地址和字数均由固件限定，绝不把主机发来的长度作为写入上界。 */
    for (unsigned seg = 0; seg < 2; ++seg) {
        u32 base = seg ? APP_RAM : IMEM_WINDOW;
        u32 size = (!seg && large) ? 2 * SEGMENT_BYTES : SEGMENT_BYTES;
        for (u32 offset = 0; offset < size; offset += 4) {
            u32 word = 0;
            for (unsigned shift = 0; shift < 32; shift += 8) {
                int b = receive_byte(0);
                if (b < 0)
                    return 0;
                crc = update_crc(crc, (u32)b);
                word |= (u32)b << shift;
            }
            REG(base + offset) = word;
        }
    }

    u32 expected = 0;
    for (unsigned shift = 0; shift < 32; shift += 8) {
        int b = receive_byte(0);
        if (b < 0)
            return 0;
        expected |= (u32)b << shift;
    }
    return expected == ~crc && !(STATUS & RX_ERRORS);
}

static void discard_tail(void)
{
    u32 last = ticks();
    do {
        u32 status = STATUS;
        if (status & RX_READY)
            (void)RXDATA;
        if (status & RX_ERRORS)
            CTRL = RX_ERRORS;
        if (status & (RX_READY | RX_ERRORS))
            last = ticks();
    } while (ticks() - last < BOOT_CLOCK_HZ / 4u);
}

void boot_main(void)
{
    for (;;) {
        if (receive_image()) {
            BOOT_CTRL = 1;
            if (BOOT_CTRL & 1u) {
                send_byte(ACK);
                while (!(STATUS & TX_IDLE)) {}
                return;
            }
        }
        send_byte(NAK);
        discard_tail();
    }
}
