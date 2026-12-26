/* Volatile inputs prevent constant folding of the RV32M instructions. */
static volatile int x = 12345, y = 37;

int main(void)
{
    int a = x, b = y;
    return a * b + a / b + a % b;  /* 456765 + 333 + 24 = 457122 */
}
