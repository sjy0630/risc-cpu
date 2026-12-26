/* Every launch must restore both the initialized variable and zeroed BSS. */
static volatile int seed = 41;
static volatile int visits;

int main(void)
{
    ++visits;
    return seed++ + visits;   /* 42 on every run */
}
