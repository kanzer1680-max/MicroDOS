; ============================================================
; src/kernel.asm : MicroDOS kernel (NASM only)
;
; Step 7: VBE graphics mode (set by the bootloader) with a PNG mouse pointer
;   - when the bootloader reports a 32-bpp framebuffer, the kernel draws a
;     colour test screen and moves the cursor image with the mouse
;   - ESC in graphics mode resets the machine (text shell returns on reboot)
;   - cursor image: asset/cursor.png -> build/cursor.raw (see tools/png2raw.py)
;
; Step 6: arrow keys (cursor and history) and a PS/2 mouse pointer (text mode)
;   - LEFT/RIGHT move the cursor inside the line, UP/DOWN recall history
;   - the mouse moves a highlighted cell across the 80x25 screen
;   - the PNG cursor needs graphics mode, which comes in a later step
;
; Step 5: PIT timer, CMOS clock, CALC, and non-blocking BEEP
;   - PIT channel 0 ticks at 100 Hz (IRQ0)
;   - TIME reads the real clock from CMOS RTC and shows uptime
;   - CALC evaluates + - * / and parentheses (32-bit signed)
;   - BEEP uses PIT ticks instead of a busy loop
;
; Step 4 (kept): in-memory file system and line editor
;   - RAM disk with up to 8 files, each up to 512 bytes
;   - the directory lives in the kernel's data area
;   - file contents live at FS_POOL (0x20000), cleared at boot
;   - commands: DIR, TYPE, ERASE (DEL), REN, EDLIN
;   - EDLIN NAME writes text one line at a time, a lone "." saves
; ============================================================

[BITS 32]
[ORG 0x1000]

VGA_BASE  equ 0xB8000
VGA_COLS  equ 80
VGA_ROWS  equ 25
VGA_TOTAL equ VGA_COLS * VGA_ROWS
COLOR     equ 0x0A

KEY_BACKSPACE equ 8
KEY_ENTER     equ 10
LINE_MAX      equ 127
BOOTINFO      equ 0x7300      ; written by the bootloader (graphics info)
BG_BUF        equ 0x30000     ; saves the pixels under the pointer (4 KB)

FS_MAX       equ 8              ; number of files
FS_ENTRY     equ 32             ; bytes per directory entry
FS_DATA_SIZE equ 512            ; bytes per file
FS_POOL      equ 0x20000        ; where file contents live in RAM
NAME_MAX     equ 12             ; longest name, e.g. "ABCDEFGH.TXT"

; directory entry layout (32 bytes)
;   +0  .. +12 : name, NUL-terminated, 13 bytes
;   +13        : in_use flag (0 = free, 1 = used)
;   +14 .. +15 : file size in bytes (word)

; ------------------------------------------------------------
; kernel_start : the bootloader jumps here, so it must be the first code
; ------------------------------------------------------------
kernel_start:
    call clear_screen
    call init_pic
    call init_idt
    call init_pit
    call init_mouse
    call fs_init
    call init_graphics
    cmp byte [gfx_on], 0
    jne .graphics

    mov esi, msg_banner
    call print_string

    mov esi, msg_memory
    call print_string

    mov esi, msg_ready
    call print_string

    call print_prompt
    call update_cursor
    call pointer_draw

.graphics:
    sti

.idle:
    hlt
    jmp .idle

; ============================================================
; SCREEN
; ============================================================

; clear_screen : fill the screen with blank cells, cursor to 0
clear_screen:
    pushad
    mov edi, VGA_BASE
    mov ax, (COLOR << 8) | ' '
    mov ecx, VGA_TOTAL
    rep stosw
    mov dword [cur_pos], 0
    popad
    ret

; print_char : print AL at cur_pos. Handles 10 (newline) and scrolling.
print_char:
    pushad
    cmp al, 10
    jne .normal

    mov eax, [cur_pos]
    xor edx, edx
    mov ecx, VGA_COLS
    div ecx
    inc eax
    mul ecx
    mov [cur_pos], eax
    jmp .check_scroll

.normal:
    mov edi, [cur_pos]
    shl edi, 1
    add edi, VGA_BASE
    mov ah, COLOR
    mov [edi], ax
    inc dword [cur_pos]

.check_scroll:
    cmp dword [cur_pos], VGA_TOTAL
    jl .done
    call scroll

.done:
    popad
    ret

; scroll : move rows up one line and move cur_pos and input_start with it
scroll:
    pushad
    mov esi, VGA_BASE + VGA_COLS * 2
    mov edi, VGA_BASE
    mov ecx, VGA_COLS * (VGA_ROWS - 1)
    rep movsw

    mov edi, VGA_BASE + VGA_COLS * (VGA_ROWS - 1) * 2
    mov ax, (COLOR << 8) | ' '
    mov ecx, VGA_COLS
    rep stosw

    mov dword [cur_pos], VGA_COLS * (VGA_ROWS - 1)

    mov eax, [input_start]
    cmp eax, VGA_COLS
    jb .clamp
    sub eax, VGA_COLS
    jmp .store
.clamp:
    xor eax, eax
.store:
    mov [input_start], eax
    popad
    ret

; print_string : print the 0-terminated string at ESI
print_string:
    pushad
.loop:
    lodsb
    test al, al
    jz .done
    call print_char
    jmp .loop
.done:
    popad
    ret

; print_prompt : print "> " (or "* " while editing) and remember where input starts
print_prompt:
    pushad
    mov esi, msg_prompt
    cmp byte [edit_mode], 0
    je .show
    mov esi, msg_edit_prompt
.show:
    call print_string
    mov eax, [cur_pos]
    mov [input_start], eax
    popad
    ret

; update_cursor : move the hardware cursor to cur_pos
update_cursor:
    pushad
    mov ebx, [cur_pos]

    mov dx, 0x3D4
    mov al, 0x0F
    out dx, al
    mov dx, 0x3D5
    mov al, bl
    out dx, al

    mov dx, 0x3D4
    mov al, 0x0E
    out dx, al
    mov dx, 0x3D5
    mov al, bh
    out dx, al

    popad
    ret

; print_dec : print EAX as an unsigned decimal number
print_dec:
    pushad
    mov ebx, 10
    xor ecx, ecx
.divide:
    xor edx, edx
    div ebx
    push edx
    inc ecx
    test eax, eax
    jnz .divide
.output:
    pop eax
    add al, '0'
    call print_char
    loop .output
    popad
    ret

; print_name_padded : print the NUL-terminated name at ESI, padded to 14 columns
print_name_padded:
    pushad
    mov ebx, esi
    xor ecx, ecx
.len:
    cmp byte [ebx + ecx], 0
    je .measured
    inc ecx
    jmp .len
.measured:
    call print_string           ; print_string keeps ECX intact, flags do not survive it
    mov edx, 14
    sub edx, ecx                ; EDX = number of spaces to add
    jle .done
.pad:
    mov al, ' '
    call print_char
    dec edx
    jnz .pad
.done:
    popad
    ret

; ============================================================
; INTERRUPTS AND KEYBOARD
; ============================================================

io_wait:
    push eax
    xor al, al
    out 0x80, al
    pop eax
    ret

; init_pic : remap IRQs to 0x20..0x2F and unmask only IRQ1 (keyboard)
init_pic:
    pushad

    mov al, 0x11
    out 0x20, al
    call io_wait
    out 0xA0, al
    call io_wait

    mov al, 0x20
    out 0x21, al
    call io_wait
    mov al, 0x28
    out 0xA1, al
    call io_wait

    mov al, 0x04
    out 0x21, al
    call io_wait
    mov al, 0x02
    out 0xA1, al
    call io_wait

    mov al, 0x01
    out 0x21, al
    call io_wait
    out 0xA1, al
    call io_wait

    mov al, 0xF8               ; unmask IRQ0 timer, IRQ1 keyboard, IRQ2 cascade
    out 0x21, al
    mov al, 0xEF               ; unmask IRQ12 (mouse) on the slave
    out 0xA1, al

    popad
    ret

; init_idt : exceptions 0..31 -> exception_stub, IRQ1 -> keyboard_isr
init_idt:
    pushad

    xor eax, eax
.exc_loop:
    mov ebx, exception_stub
    call set_gate
    inc eax
    cmp eax, 32
    jl .exc_loop

    mov eax, 0x20
    mov ebx, timer_isr
    call set_gate

    mov eax, 0x2C
    mov ebx, mouse_isr
    call set_gate

    mov eax, 0x21
    mov ebx, keyboard_isr
    call set_gate

    lidt [idt_descriptor]

    popad
    ret

; set_gate : write one 8-byte interrupt gate. EAX = vector, EBX = handler.
set_gate:
    pushad
    mov edi, eax
    shl edi, 3
    add edi, idt

    mov [edi], bx
    mov word [edi + 2], 0x08
    mov byte [edi + 4], 0
    mov byte [edi + 5], 0x8E
    shr ebx, 16
    mov [edi + 6], bx

    popad
    ret

; ============================================================
; LINE EDITING
; The typed line is cmd_buf[0..cmd_len-1]. edit_pos is the insertion point
; inside the line. On screen, the line starts at input_start, so the
; hardware cursor is at input_start + edit_pos.
; ============================================================

; handle_key : AL = ASCII character from the keyboard
handle_key:
    pushad

    cmp al, KEY_BACKSPACE
    je .backspace
    cmp al, KEY_ENTER
    je .enter

    cmp al, 32
    jb .update
    cmp al, 126
    ja .update
    cmp dword [cmd_len], LINE_MAX
    jae .update

    mov [key_char], al
    call ensure_room
    jc .update
    mov al, [key_char]

    ; insert AL at edit_pos by shifting the rest of the line right
    mov ecx, [cmd_len]
.shift:
    cmp ecx, [edit_pos]
    jbe .place
    mov bl, [cmd_buf + ecx - 1]
    mov [cmd_buf + ecx], bl
    dec ecx
    jmp .shift
.place:
    mov ebx, [edit_pos]
    mov [cmd_buf + ebx], al
    inc dword [cmd_len]
    inc dword [edit_pos]
    mov ebx, [cmd_len]
    mov byte [cmd_buf + ebx], 0
    call redraw_line
    jmp .update

.backspace:
    mov ebx, [edit_pos]
    test ebx, ebx
    jz .update                  ; nothing before the cursor
    dec ebx                     ; EBX = index of the character to delete
.bs_loop:
    mov ecx, ebx
    inc ecx
    cmp ecx, [cmd_len]
    ja .bs_done
    mov al, [cmd_buf + ecx]
    mov [cmd_buf + ebx], al
    inc ebx
    jmp .bs_loop
.bs_done:
    dec dword [cmd_len]
    dec dword [edit_pos]
    mov ebx, [cmd_len]
    mov byte [cmd_buf + ebx], 0
    call redraw_line
    jmp .update

.enter:
    cmp dword [cmd_len], 0
    je .no_history
    cmp byte [edit_mode], 0
    jne .no_history
    call hist_push
.no_history:
    mov eax, [cmd_len]
    mov [edit_pos], eax
    call redraw_line            ; move the cursor to the end before the newline
    mov al, 10
    call print_char
    call execute_line
    mov dword [cmd_len], 0
    mov dword [edit_pos], 0
    mov dword [shown_len], 0
    call print_prompt

.update:
    call update_cursor
    popad
    ret

; redraw_line : draw cmd_buf from input_start, blank out any old tail,
;               and place the cursor at input_start + edit_pos
redraw_line:
    pushad
    mov edi, [input_start]
    xor ecx, ecx
.draw:
    cmp ecx, [cmd_len]
    jae .blank
    mov al, [cmd_buf + ecx]
    call put_cell
    inc edi
    inc ecx
    jmp .draw
.blank:
    cmp ecx, [shown_len]
    jae .finish
    mov al, ' '
    call put_cell
    inc edi
    inc ecx
    jmp .blank
.finish:
    mov eax, [cmd_len]
    mov [shown_len], eax
    mov eax, [input_start]
    add eax, [edit_pos]
    mov [cur_pos], eax
    popad
    ret

; put_cell : AL = character, EDI = cell index. Keeps EDI and ECX.
put_cell:
    cmp edi, VGA_TOTAL
    jae .skip
    push ebx
    mov ebx, edi
    shl ebx, 1
    add ebx, VGA_BASE
    mov ah, COLOR
    mov [ebx], ax
    pop ebx
.skip:
    ret

; ensure_room : make sure the line can grow by one character on screen.
;               CF=0 if there is room, CF=1 if not even after scrolling.
ensure_room:
.check:
    mov eax, [input_start]
    add eax, [cmd_len]
    cmp eax, VGA_TOTAL - 2
    jbe .ok
    cmp dword [input_start], 0
    je .fail
    call scroll
    jmp .check
.ok:
    clc
    ret
.fail:
    stc
    ret

; handle_arrow : AL = make code (0x48 up, 0x50 down, 0x4B left, 0x4D right)
handle_arrow:
    pushad
    cmp al, 0x4B
    je .left
    cmp al, 0x4D
    je .right
    cmp al, 0x48
    je .up
    cmp al, 0x50
    je .down
    jmp .done

.left:
    cmp dword [edit_pos], 0
    je .sync
    dec dword [edit_pos]
    jmp .sync

.right:
    mov eax, [edit_pos]
    cmp eax, [cmd_len]
    jae .sync
    inc dword [edit_pos]
    jmp .sync

.up:
    mov eax, [hist_pos]
    test eax, eax
    jz .done
    dec dword [hist_pos]
    mov eax, [hist_pos]
    shl eax, 7                  ; slot * 128
    add eax, hist_buf
    mov esi, eax
    call load_line
    jmp .done

.down:
    mov eax, [hist_pos]
    cmp eax, [hist_count]
    jae .done
    inc dword [hist_pos]
    mov eax, [hist_pos]
    cmp eax, [hist_count]
    je .blank_line
    shl eax, 7
    add eax, hist_buf
    mov esi, eax
    call load_line
    jmp .done
.blank_line:
    mov esi, msg_empty
    call load_line
    jmp .done

.sync:
    mov eax, [input_start]
    add eax, [edit_pos]
    mov [cur_pos], eax
.done:
    call update_cursor
    popad
    ret

; load_line : ESI = 0-terminated text (max 127 chars). Replaces the input line.
load_line:
    pushad
    mov edi, cmd_buf
    xor ecx, ecx
.copy:
    mov al, [esi + ecx]
    test al, al
    jz .copied
    cmp ecx, LINE_MAX
    jae .copied
    mov [edi + ecx], al
    inc ecx
    jmp .copy
.copied:
    mov byte [edi + ecx], 0
    mov [cmd_len], ecx
    mov [edit_pos], ecx
    call redraw_line
    popad
    ret

; hist_push : save cmd_buf as the newest history entry (4 entries)
hist_push:
    pushad
    mov eax, [hist_count]
    cmp eax, 4
    jb .room
    ; history is full: drop the oldest entry by moving slots 1..3 down
    mov esi, hist_buf + 128
    mov edi, hist_buf
    mov ecx, 96                 ; 3 slots * 128 bytes = 96 dwords
    rep movsd
    mov eax, 3
    jmp .store
.room:
    inc dword [hist_count]      ; EAX still holds the slot index
.store:
    shl eax, 7
    add eax, hist_buf
    mov edi, eax
    mov esi, cmd_buf
    mov ecx, 128
    rep movsb
    mov eax, [hist_count]
    mov [hist_pos], eax
    popad
    ret

; ============================================================
; PS/2 MOUSE (auxiliary port, IRQ12, vector 0x2C)
; The mouse sends 3-byte packets: flags, dx, dy.
; Position is kept in pixels (640x400) and mapped to the 80x25 text grid
; as column = x / 8 and row = y / 16.
; ============================================================

; mouse_wait_write : wait until the controller can accept a byte
mouse_wait_write:
    mov ecx, 100000
.w:
    in al, 0x64
    test al, 0x02
    jz .ready
    loop .w
.ready:
    ret

; mouse_wait_read : wait until the controller has a byte for us
mouse_wait_read:
    mov ecx, 100000
.r:
    in al, 0x64
    test al, 0x01
    jnz .ready
    loop .r
.ready:
    ret

; init_mouse : enable the aux port, turn on IRQ12, start data reporting
init_mouse:
    pushad

    call mouse_wait_write
    mov al, 0xA8                ; enable the auxiliary (mouse) port
    out 0x64, al

    call mouse_wait_write
    mov al, 0x20                ; read the controller configuration byte
    out 0x64, al
    call mouse_wait_read
    in al, 0x60
    or al, 0x02                 ; bit 1: enable IRQ12
    and al, 0xDF                ; bit 5: enable the mouse clock
    mov bl, al

    call mouse_wait_write
    mov al, 0x60                ; write the configuration byte back
    out 0x64, al
    call mouse_wait_write
    mov al, bl
    out 0x60, al

    call mouse_wait_write
    mov al, 0xD4                ; the next byte goes to the mouse
    out 0x64, al
    call mouse_wait_write
    mov al, 0xF4                ; enable data reporting
    out 0x60, al
    call mouse_wait_read
    in al, 0x60                 ; discard the ACK (0xFA)

    mov dword [mouse_x], 320
    mov dword [mouse_y], 200
    mov byte [ptr_active], 0

    popad
    ret

; mouse_isr : IRQ12 handler. Collects 3 bytes, then applies the packet.
mouse_isr:
    pushad
    in al, 0x60

    movzx ebx, byte [mouse_cycle]
    test ebx, ebx
    jnz .store
    test al, 0x08               ; bit 3 is always 1 in the first byte
    jz .eoi                     ; out of sync: drop this byte
.store:
    mov [mouse_packet + ebx], al
    inc byte [mouse_cycle]
    cmp byte [mouse_cycle], 3
    jb .eoi
    mov byte [mouse_cycle], 0
    call mouse_apply

.eoi:
    mov al, 0x20
    out 0xA0, al                ; slave PIC (IRQ12)
    out 0x20, al                ; master PIC (cascade)
    popad
    iret

; mouse_apply : move the pointer by the packet's dx and dy
mouse_apply:
    pushad
    call pointer_erase

    movzx eax, byte [mouse_packet + 1]
    test byte [mouse_packet], 0x10
    jz .x_positive
    sub eax, 256                ; negative dx
.x_positive:
    add [mouse_x], eax
    mov eax, [mouse_x]
    cmp eax, 0
    jge .x_low_ok
    xor eax, eax
.x_low_ok:
    cmp eax, [mouse_max_x]
    jle .x_ok
    mov eax, [mouse_max_x]
.x_ok:
    mov [mouse_x], eax

    movzx eax, byte [mouse_packet + 2]
    test byte [mouse_packet], 0x20
    jz .y_positive
    sub eax, 256
.y_positive:
    neg eax                     ; PS/2 y grows upward, screen y grows downward
    add [mouse_y], eax
    mov eax, [mouse_y]
    cmp eax, 0
    jge .y_low_ok
    xor eax, eax
.y_low_ok:
    cmp eax, [mouse_max_y]
    jle .y_ok
    mov eax, [mouse_max_y]
.y_ok:
    mov [mouse_y], eax

    call pointer_draw
    popad
    ret

; pointer_draw : invert the colours of the cell under the pointer
pointer_draw:
    cmp byte [gfx_on], 0
    jne gfx_pointer_draw
    pushad
    mov eax, [mouse_y]
    shr eax, 4
    imul eax, eax, VGA_COLS
    mov ebx, [mouse_x]
    shr ebx, 3
    add eax, ebx                ; EAX = cell index
    mov [ptr_idx], eax

    mov edi, eax
    shl edi, 1
    add edi, VGA_BASE           ; EDI = cell address
    mov ax, [edi]
    mov [ptr_saved], ax         ; keep the original character and colour

    mov dl, ah                  ; DL = original attribute
    mov dh, dl
    and dh, 0x0F
    shl dh, 4                   ; old foreground becomes the background
    shr dl, 4
    or dl, dh                   ; DL = inverted attribute
    mov [ptr_inv], dl
    mov [edi + 1], dl           ; change only the attribute byte

    mov byte [ptr_active], 1
    popad
    ret

; pointer_erase : put the original cell back, unless text was written there
pointer_erase:
    cmp byte [gfx_on], 0
    jne gfx_pointer_erase
    pushad
    cmp byte [ptr_active], 0
    je .done
    mov ebx, [ptr_idx]
    shl ebx, 1
    add ebx, VGA_BASE
    mov dl, [ptr_inv]
    cmp [ebx + 1], dl
    jne .forget                 ; the screen changed under the pointer
    mov ax, [ptr_saved]
    mov [ebx], ax
.forget:
    mov byte [ptr_active], 0
.done:
    popad
    ret

; keyboard_isr : IRQ1 handler, runs for each key press and release
keyboard_isr:
    pushad

    in al, 0x60

    cmp al, 0xE0                ; prefix byte for arrow keys
    jne .not_prefix
    mov byte [e0_flag], 1
    jmp .eoi
.not_prefix:
    cmp byte [e0_flag], 0
    je .plain
    mov byte [e0_flag], 0
    test al, 0x80               ; ignore arrow key releases
    jnz .eoi
    call handle_arrow           ; AL = make code of the arrow key
    jmp .eoi

.plain:
    cmp al, 0x01                ; ESC
    jne .not_esc
    cmp byte [gfx_on], 0
    je .not_esc
    mov al, 0xFE
    out 0x64, al                ; pulse reset line
.not_esc:
    test al, 0x80
    jnz .released

    cmp al, 0x2A
    je .shift_down
    cmp al, 0x36
    je .shift_down

    movzx ebx, al
    cmp ebx, 0x3A
    jae .eoi

    cmp byte [shift_down_flag], 0
    jne .use_shift
    mov al, [scancode_normal + ebx]
    jmp .have_char
.use_shift:
    mov al, [scancode_shift + ebx]

.have_char:
    test al, al
    jz .eoi
    call handle_key
    jmp .eoi

.shift_down:
    mov byte [shift_down_flag], 1
    jmp .eoi

.released:
    and al, 0x7F
    cmp al, 0x2A
    je .shift_up
    cmp al, 0x36
    je .shift_up
    jmp .eoi

.shift_up:
    mov byte [shift_down_flag], 0

.eoi:
    mov al, 0x20
    out 0x20, al
    popad
    iret

; exception_stub : any CPU exception shows a message and stops
exception_stub:
    cli
    mov esi, msg_exception
    call print_string
.halt:
    hlt
    jmp .halt

; ============================================================
; STRINGS
; ============================================================

; str_eq : ESI and EDI are 0-terminated strings. ZF=1 if equal.
str_eq:
.loop:
    mov al, [esi]
    cmp al, [edi]
    jne .diff
    test al, al
    jz .same
    inc esi
    inc edi
    jmp .loop
.same:
    ret
.diff:
    ret

; skip_spaces : advance ESI past spaces
skip_spaces:
.loop:
    cmp byte [esi], ' '
    jne .done
    inc esi
    jmp .loop
.done:
    ret

; parse_name : read one name token from ESI into EDI (uppercase, NUL-terminated)
;   EDI buffer must be 13 bytes. Returns EAX = length, ESI at the token end.
;   If EAX > NAME_MAX the name is too long and must be rejected.
parse_name:
    xor ecx, ecx
.loop:
    mov al, [esi]
    test al, al
    jz .end
    cmp al, ' '
    je .end
    cmp al, 'a'
    jb .store
    cmp al, 'z'
    ja .store
    sub al, 32
.store:
    cmp ecx, NAME_MAX
    jae .skip
    mov [edi + ecx], al
.skip:
    inc ecx
    inc esi
    jmp .loop
.end:
    cmp ecx, NAME_MAX
    ja .done
    mov byte [edi + ecx], 0
.done:
    mov eax, ecx
    ret

; ============================================================
; FILE SYSTEM (RAM disk)
; ============================================================

; entry_addr : EAX = index -> EDX = address of that directory entry. EAX kept.
entry_addr:
    mov edx, eax
    shl edx, 5
    add edx, dir_table
    ret

; fs_find : name in name_buf -> EAX = index, or 0xFFFFFFFF if not found
fs_find:
    xor ebx, ebx
    mov edx, dir_table
.loop:
    cmp ebx, FS_MAX
    jae .none
    cmp byte [edx + 13], 0
    je .next
    mov esi, name_buf
    mov edi, edx
    call str_eq
    je .found
.next:
    add edx, FS_ENTRY
    inc ebx
    jmp .loop
.found:
    mov eax, ebx
    ret
.none:
    mov eax, 0xFFFFFFFF
    ret

; fs_alloc : -> EAX = a free index, or 0xFFFFFFFF if the directory is full
fs_alloc:
    xor ecx, ecx
    mov edx, dir_table
.loop:
    cmp ecx, FS_MAX
    jae .none
    cmp byte [edx + 13], 0
    je .got
    add edx, FS_ENTRY
    inc ecx
    jmp .loop
.got:
    mov eax, ecx
    ret
.none:
    mov eax, 0xFFFFFFFF
    ret

; fs_create : create a file named in name_buf -> EAX = index (or 0xFFFFFFFF)
fs_create:
    call fs_alloc
    cmp eax, 0xFFFFFFFF
    je .full
    call entry_addr
    mov esi, name_buf
    mov edi, edx
    mov ecx, 13
    rep movsb
    mov byte [edx + 13], 1
    mov word [edx + 14], 0
.full:
    ret

; fs_init : clear the RAM disk and create README.TXT
fs_init:
    pushad

    mov edi, dir_table
    mov ecx, FS_MAX * FS_ENTRY / 4
    xor eax, eax
    rep stosd

    mov edi, FS_POOL
    mov ecx, FS_MAX * FS_DATA_SIZE / 4
    rep stosd

    mov esi, seed_name
    mov edi, name_buf
    mov ecx, 13
    rep movsb

    call fs_create
    cmp eax, 0xFFFFFFFF
    je .done

    mov edi, eax
    shl edi, 9
    add edi, FS_POOL
    mov esi, seed_text
    mov ecx, seed_end - seed_text
    rep movsb

    mov ecx, seed_end - seed_text
    call entry_addr
    mov [edx + 14], cx

.done:
    popad
    ret

; ============================================================
; COMMANDS
; ============================================================

; execute_line : run the line in cmd_buf (or continue EDLIN if editing)
execute_line:
    pushad

    mov eax, [cmd_len]
    mov byte [cmd_buf + eax], 0

    cmp byte [edit_mode], 0
    je .parse
    call edit_line
    jmp .done

.parse:
    mov esi, cmd_buf
    call skip_spaces

    mov al, [esi]
    cmp al, '/'
    je .prefix
    cmp al, 92
    jne .have_word
.prefix:
    inc esi
    call skip_spaces

.have_word:
    cmp byte [esi], 0
    je .done

    mov edi, word_buf
    xor ecx, ecx
.copy:
    mov al, [esi]
    test al, al
    jz .copied
    cmp al, ' '
    je .copied
    cmp al, 'a'
    jb .store
    cmp al, 'z'
    ja .store
    sub al, 32
.store:
    cmp ecx, 15
    jae .next
    mov [edi + ecx], al
    inc ecx
.next:
    inc esi
    jmp .copy

.copied:
    mov byte [edi + ecx], 0
    call skip_spaces
    mov [args_ptr], esi

    mov ebx, command_table
.find:
    mov edx, [ebx]
    test edx, edx
    jz .unknown
    mov esi, word_buf
    mov edi, edx
    call str_eq
    je .run
    add ebx, 8
    jmp .find

.run:
    call dword [ebx + 4]
    jmp .done

.unknown:
    mov esi, msg_unknown
    call print_string
    mov esi, word_buf
    call print_string
    mov al, 10
    call print_char

.done:
    popad
    ret

; HELP
cmd_help:
    mov esi, msg_help
    call print_string
    ret

; CLS
cmd_cls:
    call clear_screen
    ret

; VER
cmd_ver:
    mov esi, msg_ver
    call print_string
    ret

; ECHO text
cmd_echo:
    mov esi, [args_ptr]
    call print_string
    mov al, 10
    call print_char
    ret

; ============================================================
; TIMER (PIT channel 0, IRQ0) AND TONES
; ============================================================

; init_pit : channel 0 in mode 3 at 100 Hz (divisor 1193182 / 100 = 11932)
init_pit:
    pushad
    mov al, 0x36                ; channel 0, low/high byte, mode 3, binary
    out 0x43, al
    mov ax, 11932
    out 0x40, al                ; low byte first
    mov al, ah
    out 0x40, al                ; then high byte
    popad
    ret

; timer_isr : IRQ0, runs 100 times per second
timer_isr:
    pushad
    inc dword [ticks]

    cmp byte [beep_on], 0
    je .eoi
    mov eax, [ticks]
    cmp eax, [beep_end]
    jb .eoi
    in al, 0x61                 ; time is up: turn the speaker off
    and al, 0xFC
    out 0x61, al
    mov byte [beep_on], 0

.eoi:
    mov al, 0x20
    out 0x20, al
    popad
    iret

; start_tone : PIT channel 2 = 1000 Hz square wave, speaker on
start_tone:
    mov al, 0xB6
    out 0x43, al
    mov al, 0xA9                ; 1193182 / 1000 = 1193 = 0x04A9
    out 0x42, al
    mov al, 0x04
    out 0x42, al
    in al, 0x61
    or al, 0x03                 ; bit 0 = PIT gate, bit 1 = speaker data
    out 0x61, al
    ret

; BEEP : start a 200 ms tone and return at once (timer_isr stops it)
cmd_beep:
    pushad
    call start_tone
    mov byte [beep_on], 1
    mov eax, [ticks]
    add eax, 20                 ; 20 ticks at 100 Hz = 200 ms
    mov [beep_end], eax
    popad
    ret

; ============================================================
; CLOCK (CMOS RTC)
; ============================================================

; cmos_read : AL = CMOS register -> AL = value
cmos_read:
    out 0x70, al
    in al, 0x71
    ret

; bcd_to_bin : AL = BCD value (0..99) -> EAX = binary value
bcd_to_bin:
    movzx ecx, al
    and ecx, 0x0F               ; units digit
    movzx eax, al
    shr eax, 4                  ; tens digit
    lea eax, [eax + eax * 4]    ; tens * 5
    add eax, eax                ; tens * 10
    add eax, ecx
    ret

; print_2digits : EAX (0..99) printed with two digits
print_2digits:
    pushad
    xor edx, edx
    mov ebx, 10
    div ebx                     ; EAX = tens, EDX = units
    push edx
    add al, '0'
    call print_char
    pop eax
    add al, '0'
    call print_char
    popad
    ret

; TIME : print HH:MM:SS from the clock and the uptime in seconds
cmd_time:
    pushad
.wait_update:
    mov al, 0x0A
    call cmos_read
    test al, 0x80               ; bit 7 = clock update in progress
    jnz .wait_update

    mov al, 0x04                ; hours
    call cmos_read
    and al, 0x7F
    mov [rtc_h], al
    mov al, 0x02                ; minutes
    call cmos_read
    mov [rtc_m], al
    mov al, 0x00                ; seconds
    call cmos_read
    mov [rtc_s], al

    mov al, 0x0B                ; status register B
    call cmos_read
    test al, 0x04               ; bit 2 = 1 means binary values
    jnz .show

    mov al, [rtc_h]
    call bcd_to_bin
    mov [rtc_h], al
    mov al, [rtc_m]
    call bcd_to_bin
    mov [rtc_m], al
    mov al, [rtc_s]
    call bcd_to_bin
    mov [rtc_s], al

.show:
    movzx eax, byte [rtc_h]
    call print_2digits
    mov al, ':'
    call print_char
    movzx eax, byte [rtc_m]
    call print_2digits
    mov al, ':'
    call print_char
    movzx eax, byte [rtc_s]
    call print_2digits
    mov al, 10
    call print_char

    mov esi, msg_uptime
    call print_string
    mov eax, [ticks]
    xor edx, edx
    mov ebx, 100
    div ebx                     ; EAX = seconds since boot
    call print_dec
    mov esi, msg_seconds
    call print_string
    popad
    ret

; ============================================================
; CALC : recursive descent parser
;   expr   := term (('+' | '-') term)*
;   term   := factor (('*' | '/') factor)*
;   factor := '-' factor | '(' expr ')' | number
; calc_ptr = current position in the text, calc_err = 1 on error
; Each function returns its value in EAX.
; ============================================================

cmd_calc:
    pushad
    mov esi, [args_ptr]
    mov [calc_ptr], esi
    mov byte [calc_err], 0

    call calc_expr
    cmp byte [calc_err], 0
    jne .error

    mov esi, [calc_ptr]         ; nothing may follow the expression
    call skip_spaces
    cmp byte [esi], 0
    jne .error

    call print_signed
    mov al, 10
    call print_char
    popad
    ret

.error:
    mov esi, msg_calc_err
    call print_string
    popad
    ret

calc_expr:
    call calc_term
    cmp byte [calc_err], 0
    jne .ret
.loop:
    mov esi, [calc_ptr]
    call skip_spaces
    mov [calc_ptr], esi
    mov al, [esi]
    cmp al, '+'
    je .add
    cmp al, '-'
    je .sub
    jmp .ret
.add:
    inc dword [calc_ptr]
    push eax                    ; keep the left value
    call calc_term
    pop ebx
    cmp byte [calc_err], 0
    jne .ret
    add eax, ebx
    jmp .loop
.sub:
    inc dword [calc_ptr]
    push eax
    call calc_term
    pop ebx
    cmp byte [calc_err], 0
    jne .ret
    sub ebx, eax                ; left - right
    mov eax, ebx
    jmp .loop
.ret:
    ret

calc_term:
    call calc_factor
    cmp byte [calc_err], 0
    jne .ret
.loop:
    mov esi, [calc_ptr]
    call skip_spaces
    mov [calc_ptr], esi
    mov al, [esi]
    cmp al, '*'
    je .mul
    cmp al, '/'
    je .div
    jmp .ret
.mul:
    inc dword [calc_ptr]
    push eax
    call calc_factor
    pop ebx
    cmp byte [calc_err], 0
    jne .ret
    imul eax, ebx
    jmp .loop
.div:
    inc dword [calc_ptr]
    push eax
    call calc_factor
    pop ebx                     ; EBX = left, EAX = right
    cmp byte [calc_err], 0
    jne .ret
    test eax, eax
    jz .divzero
    xchg eax, ebx               ; EAX = left, EBX = right
    cdq
    idiv ebx
    jmp .loop
.divzero:
    mov byte [calc_err], 1
.ret:
    ret

calc_factor:
    mov esi, [calc_ptr]
    call skip_spaces
    mov [calc_ptr], esi
    mov al, [esi]
    cmp al, '('
    je .paren
    cmp al, '-'
    je .neg
    cmp al, '0'
    jb .bad
    cmp al, '9'
    ja .bad

    xor eax, eax                ; read a decimal number
.digit:
    movzx ebx, byte [esi]
    sub ebx, '0'
    cmp ebx, 9
    ja .number_done
    imul eax, eax, 10
    add eax, ebx
    inc esi
    jmp .digit
.number_done:
    mov [calc_ptr], esi
    ret

.neg:
    inc esi
    mov [calc_ptr], esi
    call calc_factor
    neg eax
    ret

.paren:
    inc esi
    mov [calc_ptr], esi
    call calc_expr
    cmp byte [calc_err], 0
    jne .ret
    mov esi, [calc_ptr]
    call skip_spaces
    cmp byte [esi], ')'
    jne .bad
    inc esi
    mov [calc_ptr], esi
    ret

.bad:
    mov byte [calc_err], 1
.ret:
    ret

; print_signed : print EAX as a signed decimal number
print_signed:
    pushad
    test eax, eax
    jns .positive
    push eax
    mov al, '-'
    call print_char
    pop eax
    neg eax
.positive:
    call print_dec
    popad
    ret

; DIR : list every file
cmd_dir:
    pushad
    mov dword [dir_count], 0
    xor ecx, ecx
    mov edx, dir_table
.loop:
    cmp ecx, FS_MAX
    jae .summary
    cmp byte [edx + 13], 0
    je .next
    inc dword [dir_count]

    mov esi, edx
    call print_name_padded

    movzx eax, word [edx + 14]
    call print_dec
    mov esi, msg_bytes
    call print_string

.next:
    add edx, FS_ENTRY
    inc ecx
    jmp .loop

.summary:
    cmp dword [dir_count], 0
    jne .count
    mov esi, msg_nofiles
    call print_string
    popad
    ret
.count:
    mov eax, [dir_count]
    call print_dec
    mov esi, msg_files
    call print_string
    popad
    ret

; TYPE name
cmd_type:
    mov esi, [args_ptr]
    mov edi, name_buf
    call parse_name
    cmp eax, 0
    je .usage
    cmp eax, NAME_MAX
    ja err_badname
    call fs_find
    cmp eax, 0xFFFFFFFF
    je err_notfound

    call entry_addr
    movzx ecx, word [edx + 14]
    mov esi, eax
    shl esi, 9
    add esi, FS_POOL
.print:
    test ecx, ecx
    jz .end
    mov al, [esi]
    call print_char
    inc esi
    dec ecx
    jmp .print
.end:
    mov al, 10
    call print_char
    ret
.usage:
    mov esi, msg_usage_type
    call print_string
    ret

; ERASE name (also DEL)
cmd_erase:
    mov esi, [args_ptr]
    mov edi, name_buf
    call parse_name
    cmp eax, 0
    je .usage
    cmp eax, NAME_MAX
    ja err_badname
    call fs_find
    cmp eax, 0xFFFFFFFF
    je err_notfound
    call entry_addr
    mov byte [edx + 13], 0
    mov byte [edx], 0
    ret
.usage:
    mov esi, msg_usage_erase
    call print_string
    ret

; REN old new
cmd_ren:
    mov esi, [args_ptr]
    mov edi, name_buf
    call parse_name
    cmp eax, 0
    je .usage
    cmp eax, NAME_MAX
    ja err_badname
    mov [arg_ptr], esi
    call fs_find
    cmp eax, 0xFFFFFFFF
    je err_notfound
    mov [ren_idx], eax

    mov esi, [arg_ptr]
    call skip_spaces
    mov edi, name2_buf
    call parse_name
    cmp eax, 0
    je .usage
    cmp eax, NAME_MAX
    ja err_badname

    ; the new name must not already exist
    mov esi, name2_buf
    mov edi, name_buf
    mov ecx, 13
    rep movsb
    call fs_find
    cmp eax, 0xFFFFFFFF
    jne .exists

    mov eax, [ren_idx]
    call entry_addr
    mov esi, name2_buf
    mov edi, edx
    mov ecx, 13
    rep movsb
    ret
.exists:
    mov esi, msg_exists
    call print_string
    ret
.usage:
    mov esi, msg_usage_ren
    call print_string
    ret

; EDLIN name : start line-by-line editing of a file
cmd_edlin:
    mov esi, [args_ptr]
    mov edi, name_buf
    call parse_name
    cmp eax, 0
    je .usage
    cmp eax, NAME_MAX
    ja err_badname

    call fs_find
    cmp eax, 0xFFFFFFFF
    jne .have
    call fs_create
    cmp eax, 0xFFFFFFFF
    je .full
.have:
    mov [edit_idx], eax
    call entry_addr
    mov word [edx + 14], 0      ; start with an empty file
    mov byte [edit_mode], 1

    mov esi, msg_edlin_help
    call print_string
    ret
.usage:
    mov esi, msg_usage_edlin
    call print_string
    ret
.full:
    mov esi, msg_full
    call print_string
    ret

; edit_line : handle one typed line while in EDLIN mode
edit_line:
    cmp byte [cmd_buf], '.'
    jne .append
    cmp byte [cmd_buf + 1], 0
    jne .append
    mov byte [edit_mode], 0
    mov esi, msg_saved
    call print_string
    ret

.append:
    mov eax, [edit_idx]
    call entry_addr
    movzx ebx, word [edx + 14]  ; current size
    mov ecx, [cmd_len]
    lea eax, [ebx + ecx + 1]    ; new size including the newline
    cmp eax, FS_DATA_SIZE
    ja .full

    mov eax, [edit_idx]
    shl eax, 9
    add eax, FS_POOL
    add eax, ebx                ; write position = start + old size
    mov edi, eax
    mov esi, cmd_buf
    rep movsb
    mov byte [edi], 10

    lea eax, [ebx + ecx + 1]
    mov [edx + 14], ax
    ret

.full:
    mov byte [edit_mode], 0
    mov esi, msg_filefull
    call print_string
    ret

; error helpers
err_notfound:
    mov esi, msg_notfound
    call print_string
    ret

err_badname:
    mov esi, msg_badname
    call print_string
    ret

; ============================================================
; INTERRUPT TABLE AND DATA
; ============================================================

cur_pos         dd 0
input_start     dd 0
shift_down_flag db 0
cmd_len         dd 0
args_ptr        dd 0
arg_ptr         dd 0
ren_idx         dd 0
edit_mode       db 0
edit_idx        dd 0
dir_count       dd 0

cmd_buf         times 128 db 0
word_buf        times 16 db 0
name_buf        times 13 db 0
name2_buf       times 13 db 0

dir_table       times FS_MAX * FS_ENTRY db 0

seed_name       db "README.TXT", 0, 0, 0
seed_text       db "MICRO-DOS RAM FILE SYSTEM", 10
                db "FILES ARE KEPT IN MEMORY ONLY.", 10
                db "TRY: EDLIN HELLO.TXT", 10
seed_end:

msg_banner      db " MICRO-DOS 1.0  (C) 1979 HOMEBREW SYSTEMS", 10, 0
msg_memory      db " MEMORY: 640K", 10, 10, 0
msg_ready       db " READY.", 10, 0
msg_prompt      db "> ", 0
msg_edit_prompt db "* ", 0
msg_exception   db 10, " !! EXCEPTION - SYSTEM HALTED", 0
msg_unknown     db "UNKNOWN COMMAND: ", 0
msg_ver         db "MICRO-DOS VERSION 1.0 (STEP 6)", 10, 0
msg_bytes       db " BYTES", 10, 0
msg_files       db " FILE(S)", 10, 0
msg_nofiles     db "NO FILES", 10, 0
msg_notfound    db "FILE NOT FOUND", 10, 0
msg_badname     db "BAD FILE NAME", 10, 0
msg_exists      db "FILE ALREADY EXISTS", 10, 0
msg_full        db "DIRECTORY FULL", 10, 0
msg_filefull    db "FILE FULL - SAVED", 10, 0
msg_saved       db "FILE SAVED", 10, 0
msg_edlin_help  db "TYPE TEXT. A LINE WITH ONLY . SAVES AND EXITS.", 10, 0
msg_usage_type  db "USAGE: TYPE NAME", 10, 0
msg_usage_erase db "USAGE: ERASE NAME", 10, 0
msg_usage_ren   db "USAGE: REN OLDNAME NEWNAME", 10, 0
msg_usage_edlin db "USAGE: EDLIN NAME", 10, 0
msg_help        db "COMMANDS:", 10
                db " HELP         SHOW THIS LIST", 10
                db " CLS          CLEAR THE SCREEN", 10
                db " VER          SHOW VERSION", 10
                db " ECHO TEXT    PRINT TEXT", 10
                db " BEEP         PLAY A SHORT BEEP", 10
                db " DIR          LIST FILES", 10
                db " TYPE NAME    SHOW A FILE", 10
                db " ERASE NAME   DELETE A FILE (DEL)", 10
                db " REN OLD NEW  RENAME A FILE", 10
                db " EDLIN NAME   WRITE TEXT INTO A FILE", 10
                db " TIME         SHOW CLOCK AND UPTIME", 10
                db " CALC EXPR    CALCULATE + - * / ( )", 10
                db " UP/DOWN     RECALL PREVIOUS COMMANDS", 10
                db " LEFT/RIGHT  MOVE THE CURSOR IN A LINE", 10
                db " MOUSE        MOVE THE POINTER", 10
                db "A LEADING / IS OPTIONAL", 10, 0

name_help  db "HELP", 0
name_cls   db "CLS", 0
name_ver   db "VER", 0
name_echo  db "ECHO", 0
name_beep  db "BEEP", 0
name_dir   db "DIR", 0
name_type  db "TYPE", 0
name_erase db "ERASE", 0
name_del   db "DEL", 0
name_ren   db "REN", 0
name_edlin db "EDLIN", 0
name_time  db "TIME", 0
name_calc  db "CALC", 0

command_table:
    dd name_help,  cmd_help
    dd name_cls,   cmd_cls
    dd name_ver,   cmd_ver
    dd name_echo,  cmd_echo
    dd name_beep,  cmd_beep
    dd name_dir,   cmd_dir
    dd name_type,  cmd_type
    dd name_erase, cmd_erase
    dd name_del,   cmd_erase
    dd name_ren,   cmd_ren
    dd name_edlin, cmd_edlin
    dd name_time,  cmd_time
    dd name_calc,  cmd_calc
    dd 0, 0

scancode_normal:
    db 0, 0, '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '=', 8, 9
    db 'q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p', '[', ']', 10, 0, 'a', 's'
    db 'd', 'f', 'g', 'h', 'j', 'k', 'l', ';', 39, '`', 0, 92, 'z', 'x', 'c', 'v'
    db 'b', 'n', 'm', ',', '.', '/', 0, '*', 0, ' '

scancode_shift:
    db 0, 0, '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '_', '+', 8, 9
    db 'Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P', '{', '}', 10, 0, 'A', 'S'
    db 'D', 'F', 'G', 'H', 'J', 'K', 'L', ':', 34, '~', 0, 124, 'Z', 'X', 'C', 'V'
    db 'B', 'N', 'M', '<', '>', '?', 0, '*', 0, ' '

ticks       dd 0             ; timer ticks since boot (100 per second)
beep_on     db 0             ; 1 while the speaker is on
beep_end    dd 0             ; tick value when the beep stops
rtc_h       db 0
rtc_m       db 0
rtc_s       db 0
calc_ptr    dd 0
calc_err    db 0

msg_uptime   db "UPTIME ", 0
msg_seconds  db " SECONDS", 10, 0
msg_calc_err db "CALC ERROR", 10, 0

e0_flag     db 0
key_char    db 0
edit_pos    dd 0
shown_len   dd 0
hist_count  dd 0
hist_pos    dd 0
hist_buf    times 512 db 0
msg_empty   db 0

mouse_x      dd 320
mouse_y      dd 200
mouse_cycle  db 0
mouse_packet times 3 db 0
ptr_active   db 0
ptr_idx      dd 0
ptr_saved    dw 0
ptr_inv      db 0
ptr_x        dd 0
ptr_y        dd 0
mouse_max_x  dd 639
mouse_max_y  dd 399


; ============================================================
; GRAPHICS (linear framebuffer, 32 bits per pixel)
; ============================================================

; init_graphics : read BOOTINFO, switch the kernel to graphics mode if set
init_graphics:
    pushad
    cmp dword [BOOTINFO], 1
    jne .none

    mov eax, [BOOTINFO + 4]
    mov [fb_addr], eax
    mov eax, [BOOTINFO + 8]
    mov [fb_pitch], eax
    mov eax, [BOOTINFO + 12]
    mov [scr_w], eax
    mov eax, [BOOTINFO + 16]
    mov [scr_h], eax

    mov eax, [scr_w]            ; the pointer must stay fully on screen
    sub eax, 32
    mov [mouse_max_x], eax
    mov eax, [scr_h]
    sub eax, 32
    mov [mouse_max_y], eax

    mov eax, [scr_w]            ; start in the middle of the screen
    shr eax, 1
    mov [mouse_x], eax
    mov eax, [scr_h]
    shr eax, 1
    mov [mouse_y], eax

    mov byte [gfx_on], 1
    call draw_test_screen
    mov byte [ptr_active], 0
    call gfx_pointer_draw
.none:
    popad
    ret

; draw_test_screen : four colour bars: red, green, blue, white
draw_test_screen:
    pushad
    xor ebx, ebx                ; row
.row:
    cmp ebx, [scr_h]
    jae .done
    mov edi, ebx
    imul edi, [fb_pitch]
    add edi, [fb_addr]
    mov edx, [scr_w]
    shr edx, 2                  ; one quarter of the width
    mov ecx, edx
    mov eax, 0x00FF0000
    rep stosd
    mov ecx, edx
    mov eax, 0x0000FF00
    rep stosd
    mov ecx, edx
    mov eax, 0x000000FF
    rep stosd
    mov ecx, [scr_w]
    sub ecx, edx
    sub ecx, edx
    sub ecx, edx
    mov eax, 0x00FFFFFF
    rep stosd
    inc ebx
    jmp .row
.done:
    popad
    ret

; gfx_save_bg : copy the 32x32 pixels under (ptr_x, ptr_y) into BG_BUF
gfx_save_bg:
    pushad
    xor ebx, ebx
.row:
    cmp ebx, 32
    jae .done
    mov edi, [ptr_y]
    add edi, ebx
    imul edi, [fb_pitch]
    mov eax, [ptr_x]
    shl eax, 2
    add edi, eax
    add edi, [fb_addr]          ; EDI = start of this row on screen
    mov esi, edi
    mov eax, ebx
    shl eax, 7                  ; row * 128 bytes
    mov edi, BG_BUF
    add edi, eax
    mov ecx, 32
    rep movsd
    inc ebx
    jmp .row
.done:
    popad
    ret

; gfx_restore_bg : copy BG_BUF back to the screen at (ptr_x, ptr_y)
gfx_restore_bg:
    pushad
    xor ebx, ebx
.row:
    cmp ebx, 32
    jae .done
    mov edi, [ptr_y]
    add edi, ebx
    imul edi, [fb_pitch]
    mov eax, [ptr_x]
    shl eax, 2
    add edi, eax
    add edi, [fb_addr]          ; EDI = destination row on screen
    mov eax, ebx
    shl eax, 7
    mov esi, BG_BUF
    add esi, eax                ; ESI = saved row
    mov ecx, 32
    rep movsd
    inc ebx
    jmp .row
.done:
    popad
    ret

; gfx_blit_cursor : draw cursor_raw at (ptr_x, ptr_y) with alpha blending
gfx_blit_cursor:
    pushad
    xor ebx, ebx                ; row j
.row:
    cmp ebx, 32
    jae .done
    xor ecx, ecx                ; column i
.col:
    cmp ecx, 32
    jae .next_row

    mov eax, ebx
    shl eax, 5
    add eax, ecx                ; index = j * 32 + i
    mov esi, cursor_raw
    mov eax, [esi + eax * 4]    ; source pixel (B, G, R, A)
    test eax, 0xFF000000        ; alpha 0 = transparent, skip it
    jz .skip

    mov edi, [ptr_y]
    add edi, ebx
    imul edi, [fb_pitch]
    mov edx, [ptr_x]
    add edx, ecx
    shl edx, 2
    add edi, edx
    add edi, [fb_addr]          ; EDI = destination pixel
    call gfx_blend
.skip:
    inc ecx
    jmp .col
.next_row:
    inc ebx
    jmp .row
.done:
    popad
    ret

; gfx_blend : EAX = source pixel (0xAARRGGBB), EDI = destination address
;   each channel = (src * alpha + dst * (255 - alpha)) >> 8
gfx_blend:
    pushad
    mov [blend_addr], edi
    mov esi, eax                ; ESI = source
    mov ebp, [edi]              ; EBP = destination pixel
    mov ebx, esi
    shr ebx, 24                 ; EBX = alpha
    mov edi, 255
    sub edi, ebx                ; EDI = 255 - alpha
    xor edx, edx                ; EDX = result pixel
    xor ecx, ecx                ; ECX = bit shift: 0 (blue), 8 (green), 16 (red)
.channel:
    mov eax, esi
    shr eax, cl
    and eax, 0xFF
    imul eax, ebx               ; src * alpha
    push eax
    mov eax, ebp
    shr eax, cl
    and eax, 0xFF
    imul eax, edi               ; dst * (255 - alpha)
    add eax, [esp]
    add esp, 4
    shr eax, 8
    shl eax, cl
    or edx, eax
    add ecx, 8
    cmp ecx, 24
    jb .channel
    mov edi, [blend_addr]
    mov [edi], edx
    popad
    ret

; gfx_pointer_draw : save the background, then draw the cursor image
gfx_pointer_draw:
    pushad
    mov eax, [mouse_x]
    mov [ptr_x], eax
    mov eax, [mouse_y]
    mov [ptr_y], eax
    call gfx_save_bg
    call gfx_blit_cursor
    mov byte [ptr_active], 1
    popad
    ret

; gfx_pointer_erase : put the saved background back
gfx_pointer_erase:
    pushad
    cmp byte [ptr_active], 0
    je .done
    call gfx_restore_bg
    mov byte [ptr_active], 0
.done:
    popad
    ret

gfx_on       db 0
fb_addr      dd 0
fb_pitch     dd 0
scr_w        dd 0
scr_h        dd 0
blend_addr   dd 0

cursor_raw:
    incbin "build/cursor.raw"   ; 32x32 pixels, BGRA, made by tools/png2raw.py

idt:
    times 256 dq 0

idt_descriptor:
    dw 256 * 8 - 1
    dd idt

times 20480 - ($ - $$) db 0
