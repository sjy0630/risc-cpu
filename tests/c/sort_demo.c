/* sort_demo.c - 开关输入 4 位十六进制数；按钮控制是否排序。
 * 上键(btn[0]) 切换排序使能：0=SEG 显示开关原值，1=SEG 显示排序结果。
 * 左键(btn[2]) = 升序，右键(btn[3]) = 降序（松开保持）。
 * LED 始终显示开关原值。 */
#define SWITCH (*(volatile unsigned *)0x40000000u)
#define BUTTON (*(volatile unsigned *)0x40000004u)
#define LED    (*(volatile unsigned *)0x40000008u)
#define SEG    (*(volatile unsigned *)0x4000000cu)

int main(void)
{
    int desc = 0;        /* 0 = 升序, 1 = 降序 */
    int sort_en = 0;     /* 0 = 不排序(显示原值), 1 = 排序 */
    unsigned prev_up = 0;     /* 上键上次电平，用于边沿检测 */

    for (;;) {
        unsigned sw  = SWITCH & 0xFFFFu;
        unsigned btn = BUTTON & 0x0Fu;   /* bit0=上, bit1=下, bit2=左, bit3=右 */
        unsigned up  = btn & 0x01u;

        LED = sw;

        /* 上键按下瞬间翻转一次排序使能（硬件已消抖，这里做软件边沿检测） */
        if (up && !prev_up) sort_en ^= 1;

        prev_up = up;

        if (btn & 0x08u)      desc = 1;  /* 右键：降序 */
        else if (btn & 0x04u) desc = 0;  /* 左键：升序 */

        
        if (sort_en) {
            unsigned v[4];
            v[0] = (sw >> 12) & 0xFu;
            v[1] = (sw >> 8)  & 0xFu;
            v[2] = (sw >> 4)  & 0xFu;
            v[3] = sw & 0xFu;

            unsigned temp;

            for (int i = 0; i < 4; i++) {
                for (int j = 0; j < 3 - i; j++) {
                    int do_swap = desc ? (v[j] < v[j + 1]) : (v[j] > v[j + 1]);
                    if (do_swap) {
                        temp = v[j];
                        v[j] = v[j + 1];
                        v[j + 1] = temp;
                    }
                }
            }
            SEG = ((v[0] << 12) | (v[1] << 8) | (v[2] << 4) | v[3]);
        } else {
            SEG = sw;
        }
        
    }
}