/* tinyos: input matrix */
#include "tinyos.h"

/* A compact argument supplies one digit per element. Signed lists are
 * decoded once before timing. In a 255-byte command line, two lists
 * containing L elements together require at least 2*L - 2 characters. */
static unsigned values[128];

struct matrix {
    const char *digits;
    const unsigned *list;
};

static int parse(struct matrix *a, const char *s, unsigned count, unsigned *used)
{
    unsigned i = 0;
    while (s[i] >= '0' && s[i] <= '9') ++i;
    if (i == count && !s[i]) {
        a->digits = s;
        return 1;
    }
    if (count > 128 - *used) return 0;
    a->digits = 0;
    a->list = values + *used;
    for (i = 0; i < count; ++i) {
        if (i && *s++ != ',') return 0;
        int neg = *s == '-';
        if (neg) ++s;
        if (*s < '0' || *s > '9') return 0;
        unsigned x = 0;
        do {
            x = 10*x + (*s++ - '0');
        } while (*s >= '0' && *s <= '9');
        values[(*used)++] = neg ? 0u - x : x;
    }
    return !*s;
}

static unsigned element(const struct matrix *a, unsigned index)
{
    return a->digits ? (unsigned)(a->digits[index] - '0') : a->list[index];
}

int main(int argc, char **argv)
{
    unsigned m = 2, k = 2, n = 2;
    const char *x = "1234", *y = "5678";
    if (argc == 4) m = k = n = tiny_decimal(argv[1], 32);
    else if (argc == 6) {
        m = tiny_decimal(argv[1], 32);
        k = tiny_decimal(argv[2], 32);
        n = tiny_decimal(argv[3], 32);
    } else if (argc != 1 && argc != 3) goto invalid;
    if (argc != 1) {
        x = argv[argc - 2];
        y = argv[argc - 1];
    }
    if (!m || m > 32 || !k || k > 32 || !n || n > 32) goto invalid;
    unsigned used = 0;
    struct matrix a, b;
    if (!parse(&a, x, m*k, &used) || !parse(&b, y, k*n, &used)) goto invalid;

    /* Row-major M x K times K x N. Use unsigned wraparound for RV32
     * low-word arithmetic. Exclude parsing, UART and yields from Compute. */
    volatile unsigned row[32];
    unsigned ticks = 0;
    for (unsigned i = 0; i < m; ++i) {
        unsigned start = req(CYCLE, 0);
        for (unsigned j = 0; j < n; ++j) {
            unsigned sum = 0;
            for (unsigned t = 0; t < k; ++t)
                sum += element(&a, i*k+t) * element(&b, t*n+j);
            row[j] = sum;
        }
        ticks += (unsigned)req(CYCLE, 0) - start;
        for (unsigned j = 0; j < n; ++j) {
            if (j) putchar(' ');
            print_int((int)row[j]);
        }
        putchar('\n');
        if (i + 1 < m) yield();
    }
    tiny_write("Compute: ");
    print_uint(ticks);
    puts(" cycles");
    return 0;
invalid:
    puts("EINVAL");
    return 1;
}
