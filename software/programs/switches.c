#include "apps.h"

int main(void)
{
    req(SLEEP_MS, 50);
    return req(SWITCH, 0);
}
