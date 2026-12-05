/* ============================================================
 * src/vga.c : ไดรเวอร์ VGA text mode อย่างง่าย
 *
 * หลักการทำงาน:
 *   - หน่วยความจำวิดีโอเริ่มที่ 0xB8000 เป็นอาร์เรย์ของ uint16_t ยาว 80*25
 *   - ตำแหน่ง (แถว r, คอลัมน์ c) อยู่ที่ index = r * 80 + c
 *   - ค่า 16 บิตของช่องหนึ่ง = (สี << 8) | รหัสตัวอักษร
 *   - ไม่มี hardware cursor ในขั้นนี้ เพราะจะเพิ่มทีหลังในขั้น keyboard
 * ============================================================ */

#include "vga.h"

/* ตัวชี้ไปยัง VGA buffer: volatile ไม่จำเป็นที่นี่เพราะเราเขียนอย่างเดียว
 * แต่ใส่ const ที่ตัวชี้เพื่อกันการแก้ค่าของตัวชี้โดยไม่ตั้งใจ */
static uint16_t *const vga_buffer = (uint16_t *)0xB8000;

/* ตำแหน่งปัจจุบันของการพิมพ์ (แถวและคอลัมน์) */
static int cur_row = 0;
static int cur_col = 0;

/* สีปัจจุบันที่ใช้พิมพ์ตัวอักษร */
static uint8_t cur_color = VGA_COLOR_GREEN_ON_BLACK;

/* สร้างค่า 16 บิตของช่องหนึ่งช่องจากตัวอักษรและสี */
static uint16_t make_cell(char c, uint8_t color) {
    return (uint16_t)((uint8_t)c | ((uint16_t)color << 8));
}

/* เลื่อนทุกบรรทัดขึ้นหนึ่งแถว แล้วล้างแถวล่างสุด
 * เรียกใช้เมื่อพิมพ์เกินแถวสุดท้าย */
static void scroll(void) {
    /* คัดลอกแถว 1..24 ไปไว้ที่แถว 0..23 */
    for (int r = 1; r < VGA_ROWS; r++) {
        for (int c = 0; c < VGA_COLS; c++) {
            vga_buffer[(r - 1) * VGA_COLS + c] = vga_buffer[r * VGA_COLS + c];
        }
    }
    /* ล้างแถวสุดท้ายด้วยช่องว่าง */
    for (int c = 0; c < VGA_COLS; c++) {
        vga_buffer[(VGA_ROWS - 1) * VGA_COLS + c] = make_cell(' ', cur_color);
    }
}

void vga_clear(void) {
    /* เติมทุกช่องด้วยช่องว่างที่มีสีปัจจุบัน */
    for (int i = 0; i < VGA_COLS * VGA_ROWS; i++) {
        vga_buffer[i] = make_cell(' ', cur_color);
    }
    cur_row = 0;
    cur_col = 0;
}

void vga_putc(char c) {
    if (c == '\n') {
        /* ขึ้นบรรทัดใหม่: กลับไปคอลัมน์ 0 และลงแถวถัดไป */
        cur_col = 0;
        cur_row++;
    } else if (c == '\r') {
        /* กลับต้นบรรทัด (carriage return) โดยไม่ขึ้นแถว */
        cur_col = 0;
    } else {
        /* ตัวอักษรปกติ: วางลงในตำแหน่งปัจจุบันแล้วขยับไปทางขวา */
        vga_buffer[cur_row * VGA_COLS + cur_col] = make_cell(c, cur_color);
        cur_col++;
    }

    /* ตัดบรรทัดเมื่อเต็มคอลัมน์ */
    if (cur_col >= VGA_COLS) {
        cur_col = 0;
        cur_row++;
    }

    /* ถ้าลงเกินแถวสุดท้าย ให้เลื่อนจอขึ้นหนึ่งแถวแล้วอยู่แถวสุดท้ายเหมือนเดิม */
    if (cur_row >= VGA_ROWS) {
        scroll();
        cur_row = VGA_ROWS - 1;
    }
}

void vga_puts(const char *s) {
    /* วนพิมพ์ทีละตัวจนเจอ '\0' ซึ่งเป็นจุดจบของสตริงใน C */
    while (*s != '\0') {
        vga_putc(*s);
        s++;
    }
}
