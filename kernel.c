/* ============================================================
 * src/kernel.c : ฟังก์ชันหลักของ kernel ของ MicroDOS
 *
 * ขั้นที่ 1 ของโปรเจกต์: แค่แสดงแบนเนอร์และ prompt "READY."
 * เพื่อยืนยันว่า bootloader โหลด kernel ถูกต้อง และเข้าสู่โหมด 32-bit ได้แล้ว
 * ยังไม่มี keyboard, shell หรือ interrupt ในขั้นนี้
 * ============================================================ */

#include "vga.h"

/* kmain ถูกเรียกจาก src/entry.asm หลังจากตั้งค่า stack และ segment เรียบร้อยแล้ว */
void kmain(void) {
    vga_clear();

    vga_puts(" MICRO-DOS 1.0  (C) 1979 HOMEBREW SYSTEMS\n");
    vga_puts(" MEMORY: 640K\n");
    vga_puts("\n");
    vga_puts(" READY.\n");
    vga_puts(" _");

    /* ไม่มีอะไรให้ทำต่อในขั้นนี้ จึงหยุด CPU ไว้ตรงนี้
     * hlt จะรอ interrupt ถัดไปโดยไม่กินซีพียูเปล่าๆ */
    for (;;) {
        __asm__ volatile ("hlt");
    }
}
