/* bench_mem.c - Load/Store 密集：数组写入、双向读取与求和。 */
static volatile unsigned sink;
static unsigned buffer[256];

int main(void)
{
    volatile unsigned n = 256u;
    unsigned i;
    unsigned sum = 0;

    for (i = 0; i < n; i++)
        buffer[i] = (i << 3) ^ (i + 7u);
    for (i = 0; i < n; i++)
        sum += buffer[i] + buffer[n - 1u - i];
    sink = sum;
    return 0;
}
