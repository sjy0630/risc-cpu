/* Force actual reads from .rodata, .data and .bss even at -O2. */
static const unsigned table[] = {3, 7, 1, 9, 2};
static volatile unsigned index_value = 3;
static volatile unsigned accumulator;

int main(void) {
    unsigned i = index_value;
    if (i >= 5 || accumulator != 0) return 1;
    accumulator += table[i] + 33;
    *(volatile unsigned *)0x40000008u = accumulator;
    *(volatile unsigned *)0x4000000cu = accumulator;
    return accumulator;
}
