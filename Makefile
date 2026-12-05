# ============================================================
# Makefile ของ MicroDOS
#
# ลำดับการ build:
#   boot/boot.asm  --nasm-->  build/boot.bin        (512 byte, sector แรก)
#   src/*.c, entry --gcc/nasm--> build/*.o
#   *.o + linker.ld --ld--> build/kernel.elf
#   kernel.elf     --objcopy--> build/kernel.bin   (binary ดิบ เริ่มที่ 0x1000)
#   boot.bin + kernel.bin --dd--> build/os.img     (floppy 1.44 MB)
#
# คำสั่งที่ใช้บ่อย:
#   make          สร้าง build/os.img
#   make run      เปิดใน QEMU
#   make debug    เปิดใน QEMU และบันทึก log การ reset/interrupt
#   make clean    ลบโฟลเดอร์ build
# ============================================================

# ---- เครื่องมือ (เปลี่ยนได้ผ่าน environment หรือ command line) ----
CC      ?= i686-elf-gcc
LD      ?= i686-elf-ld
OBJCOPY ?= i686-elf-objcopy
NASM    ?= nasm
QEMU    ?= qemu-system-i386

# ---- ตัวเลือกคอมไพเลอร์ ----
#  -ffreestanding        ไม่พึ่งไลบรารี C มาตรฐาน (เหมาะกับ kernel)
#  -fno-pie              ไม่ให้สร้างโค้ดที่ย้ายตำแหน่งได้ เพราะเราต้องการ address คงที่
#  -fno-stack-protector  ปิดตัวป้องกัน stack ที่ต้องการ libc
#  -Iinclude             ค้นหาไฟล์ header ในโฟลเดอร์ include
CFLAGS  = -std=gnu99 -ffreestanding -O2 -Wall -Wextra \
          -fno-pie -fno-stack-protector -Iinclude

# ---- ค่าคงที่ของโปรเจกต์ ----
KERNEL_SECTORS = 32                       # ต้องตรงกับ KERNEL_SECTORS ใน boot/boot.asm
KERNEL_MAX     = $(shell echo $$(( $(KERNEL_SECTORS) * 512 )))
IMG_SECTORS    = 2880                     # floppy 1.44 MB = 2880 sector ขนาด 512 byte

BUILD   = build
OBJS    = $(BUILD)/entry.o $(BUILD)/kernel.o $(BUILD)/vga.o

.PHONY: all run debug clean

all: $(BUILD)/os.img

$(BUILD):
	mkdir -p $(BUILD)

# ---- Bootloader: assemble เป็น binary ดิบ (-f bin) ----
$(BUILD)/boot.bin: boot/boot.asm | $(BUILD)
	$(NASM) -f bin $< -o $@

# ---- Kernel entry: assemble เป็น ELF 32-bit เพื่อให้ linker ใช้ได้ ----
$(BUILD)/entry.o: src/entry.asm | $(BUILD)
	$(NASM) -f elf32 $< -o $@

# ---- ไฟล์ C ทุกไฟล์ใน src/ ----
$(BUILD)/%.o: src/%.c include/vga.h | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

# ---- ลิงก์ทุก object เข้าเป็น kernel.elf ตาม linker.ld ----
$(BUILD)/kernel.elf: $(OBJS) linker.ld
	$(LD) -T linker.ld -o $@ $(OBJS)

# ---- แปลงเป็น binary ดิบ และตรวจว่าไม่เกินขนาดที่ bootloader อ่าน ----
$(BUILD)/kernel.bin: $(BUILD)/kernel.elf
	$(OBJCOPY) -O binary $< $@
	@size=$$(stat -c%s $@); \
	if [ $$size -gt $(KERNEL_MAX) ]; then \
	    echo "ERROR: kernel.bin ใหญ่ $$size byte เกิน $(KERNEL_MAX) byte"; \
	    echo "       เพิ่ม KERNEL_SECTORS ใน boot/boot.asm และใน Makefile"; \
	    exit 1; \
	fi
	@echo "kernel.bin: $$(stat -c%s $@) byte (สูงสุด $(KERNEL_MAX))"

# ---- ประกอบ floppy image: boot sector ที่ LBA 0 และ kernel เริ่มที่ LBA 1 ----
$(BUILD)/os.img: $(BUILD)/boot.bin $(BUILD)/kernel.bin
	dd if=/dev/zero of=$@ bs=512 count=$(IMG_SECTORS) status=none
	dd if=$(BUILD)/boot.bin of=$@ conv=notrunc status=none
	dd if=$(BUILD)/kernel.bin of=$@ bs=512 seek=1 conv=notrunc status=none
	@echo "สร้าง $@ แล้ว"

run: $(BUILD)/os.img
	$(QEMU) -fda $<

debug: $(BUILD)/os.img
	$(QEMU) -fda $< -no-reboot -no-shutdown -d int,cpu_reset -D $(BUILD)/qemu.log

clean:
	rm -rf $(BUILD)
