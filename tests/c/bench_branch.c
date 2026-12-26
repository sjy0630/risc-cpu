/* bench_branch.c - 分支/循环密集：外层后向分支 + 内层数据相关分支。 */
static volatile unsigned sink;

int main(void)
{
    volatile unsigned n = 240u;
    unsigned i;
    unsigned acc = 0;

    for (i = 0; i < n; i++) {
        unsigned v = i & 7u;
        if (v == 0u)
            acc += 3u;
        else if (v == 1u)
            acc ^= 5u;
        else if (v < 4u)
            acc += v;
        else
            acc -= v;
        if ((acc & 1u) != 0u)
            acc ^= 0x55u;
    }
    sink = acc;
    return 0;
}
