/* tinyos: background */
#include "apps.h"

/* Leaves the shell responsive so the user can inspect and kill this task. */
int main(void)
{
    for (;;)
        yield();
}
