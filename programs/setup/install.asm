INSTALL_FILE_SEG     equ 0x4000
INSTALL_FILE_MAX_HI  equ (0xA000 - INSTALL_FILE_SEG) >> 12
INSTALL_MAX_ENTRIES  equ 224
INSTALL_LIST_BYTES   equ INSTALL_MAX_ENTRIES * 18
INSTALL_MAX_DEPTH    equ 6
INSTALL_LISTS_OFF    equ 0x0000

INSTALL_FAT12_ENTS   equ 224
INSTALL_FAT12_RSECS  equ 14
INSTALL_FAT12_MAX    equ 4084

INSTALL_FAT16_ENTS   equ 512
INSTALL_FAT16_RSECS  equ 32
INSTALL_FAT16_MIN    equ 4085
INSTALL_FAT16_MAX    equ 65524

INSTALL_MAX_HDD      equ 14
INSTALL_MAX_DRIVES   equ 16
INSTALL_ENTRY_BYTES  equ 16

INST_BOX_X           equ 1
INST_BOX_Y           equ 2
INST_BOX_W           equ 30
INST_BOX_H           equ 26
INST_LIST_X          equ INST_BOX_X + 2
INST_LIST_Y          equ INST_BOX_Y + 3

INST_INFO_X          equ 32
INST_INFO_Y          equ 2
INST_INFO_W          equ 47
INST_INFO_H          equ 26
INST_INFO_INNER_X    equ INST_INFO_X + 2
INST_INFO_INNER_Y    equ INST_INFO_Y + 3

INST_IC_X            equ INST_INFO_X + 4
INST_IC_Y            equ INST_INFO_Y + 4
INST_IC_W            equ 14
INST_IC_H            equ 8

INST_ATTR_NORMAL     equ 0x1F
INST_ATTR_HIGHLIGHT  equ 0x70
INST_ATTR_BORDER     equ 0x1F
INST_ATTR_DIM        equ 0x17
INST_ATTR_TITLE_BAR  equ 0x1F
INST_ATTR_HINT_BAR   equ 0x1F
INST_ATTR_BG         equ 0x01
INST_ATTR_OK         equ 0x1A
INST_ATTR_ERR        equ 0x1C
INST_ATTR_BUSY       equ 0x1E

%include "programs/lib/font.inc"
%include "programs/lib/tui.inc"

install_run:
    pusha
    push es

    mov byte [install_fs_mode], 0
    call install_probe_drives
    cmp byte [install_count], 0
    je .leave_text

    mov ah, 0x14
    int 0x22
    mov [install_current_letter], al
    call install_init_index

    mov ax, 0x0012
    int 0x10
    push cs
    pop ds
    push cs
    pop es
    cld
    call tui_init
    call tui_reset_palette          ; ignore the active theme, use VGA colors

    call install_draw_screen

.loop:
    call tui_wait_for_key
    cmp al, 27
    je .leave_gfx
    cmp al, 13
    je .pick
    cmp ah, 0x48
    je .up
    cmp ah, 0x50
    je .down
    cmp ah, 0x4B
    je .fs_prev
    cmp ah, 0x4D
    je .fs_next
    cmp al, 'f'
    je .fs_next
    cmp al, 'F'
    je .fs_next
    jmp .loop

.up:
    cmp byte [install_index], 0
    je .loop
    dec byte [install_index]
    call install_draw_list
    call install_draw_info
    jmp .loop

.down:
    mov al, [install_index]
    inc al
    cmp al, [install_count]
    jae .loop
    mov [install_index], al
    call install_draw_list
    call install_draw_info
    jmp .loop

.fs_prev:
    mov al, [install_fs_mode]
    test al, al
    jnz .fs_dec
    mov al, 3
.fs_dec:
    dec al
    mov [install_fs_mode], al
    call install_draw_info
    jmp .loop

.fs_next:
    mov al, [install_fs_mode]
    inc al
    cmp al, 3
    jb .fs_set
    xor al, al
.fs_set:
    mov [install_fs_mode], al
    call install_draw_info
    jmp .loop

.pick:
    xor bh, bh
    mov bl, [install_index]
    shl bx, 4
    add bx, install_table
    mov al, [bx]
    mov [install_chosen_letter], al

    cmp al, [install_current_letter]
    je .switch_only

    call install_resolve_fs
    jnc .fs_valid
    mov si, install_msg_fs_bad
    mov bl, INST_ATTR_ERR
    call install_status_paint
    jmp .loop

.fs_valid:
    mov [install_target_fs], al
    call install_status_busy
    call install_clone_disk
    jc .err

.switch_only:
    mov al, [install_chosen_letter]
    mov [install_letter_buf], al
    mov byte [install_letter_buf + 1], 0
    mov ah, 0x12
    mov si, install_letter_buf
    int 0x22

    call install_status_done
    call tui_wait_for_key
    jmp .leave_gfx

.err:
    call install_status_err
    call tui_wait_for_key

.leave_gfx:
    mov ax, 0x0003
    int 0x10
.leave_text:
    pop es
    popa
    ret

; =======================================================================
; INSTALL_RESOLVE_FS
; IN : BX = pointer to 16-byte install_table entry
; OUT: AL = resolved FS (1 = FAT12, 2 = FAT16)
;      CF = 1 if selected mode is incompatible with drive capacity
; =======================================================================
install_resolve_fs:
    cmp byte [install_fs_mode], 1
    je .force_fat12
    cmp byte [install_fs_mode], 2
    je .force_fat16

    ; HDD > 16 MiB (> 32768 sectors)? -> FAT16, else FAT12
    cmp byte [bx + 2], 2
    jne .auto_fat12
    cmp word [bx + 10], 0
    jne .auto_fat16
    cmp word [bx + 8], 32768
    ja .auto_fat16
.auto_fat12:
    mov al, 1
    clc
    ret
.auto_fat16:
    mov al, 2
    clc
    ret

.force_fat12:
    mov al, 1
    ; reject FAT12 on >= 32 MiB (>= 65536 sectors)
    cmp word [bx + 10], 0
    jne .incompatible
    clc
    ret

.force_fat16:
    mov al, 2
    ; reject FAT16 on < +-2.1 MiB (< 4200 sectors, cannot reach 4085 clusters)
    cmp word [bx + 10], 0
    jne .ok16
    cmp word [bx + 8], 4200
    jb .incompatible
.ok16:
    clc
    ret

.incompatible:
    stc
    ret

install_init_index:
    push ax
    push bx
    push cx
    mov al, [install_current_letter]
    mov bx, install_table
    xor cx, cx
.scan:
    cmp cl, [install_count]
    jae .pick_zero
    cmp [bx], al
    je .got
    add bx, INSTALL_ENTRY_BYTES
    inc cl
    jmp .scan
.pick_zero:
    xor cl, cl
.got:
    mov [install_index], cl
    pop cx
    pop bx
    pop ax
    ret

install_probe_drives:
    pusha
    mov byte [install_count], 0
    mov byte [install_next_hdd], 'C'

    ; --- Floppy slots ---
    mov dl, 0x00
    call install_probe_one
    mov dl, 0x01
    call install_probe_one

    push es
    xor ax, ax
    mov es, ax
    xor di, di
    mov ah, 0x08
    mov dl, 0x80
    int 0x13
    pop es
    jc .hdd_count_bda
    xor ch, ch
    mov cl, dl
    jmp .hdd_count_ready
.hdd_count_bda:
    push ds
    xor ax, ax
    mov ds, ax
    mov al, [0x0475]
    pop ds
    xor ch, ch
    mov cl, al
.hdd_count_ready:
    test cx, cx
    jz .probe_done
    cmp cx, INSTALL_MAX_HDD
    jbe .probe_hdd
    mov cx, INSTALL_MAX_HDD
.probe_hdd:
    mov dl, 0x80
.probe_hdd_loop:
    push cx
    push dx
    call install_probe_one
    pop dx
    pop cx
    inc dl
    cmp dl, 0x80 + INSTALL_MAX_HDD
    jae .probe_done
    dec cx
    jnz .probe_hdd_loop

.probe_done:
    popa
    ret

install_probe_one:
    pusha
    push es

    mov [.in_dl], dl
    xor ax, ax
    mov es, ax
    xor di, di
    mov ah, 0x08
    int 0x13
    mov [.bios_ah], ah
    mov byte [.bios_cf], 0
    jnc .no_cf
    mov byte [.bios_cf], 1
.no_cf:
    mov [.r_ch], ch
    mov [.r_cl], cl
    mov [.r_dh], dh

    pop es
    cmp byte [.bios_cf], 0
    jne .leave
    cmp byte [.bios_ah], 0
    jne .leave

    mov al, [install_count]
    cmp al, INSTALL_MAX_DRIVES
    jae .leave

    xor bh, bh
    mov bl, al
    shl bx, 4
    add bx, install_table

    mov dl, [.in_dl]
    cmp dl, 0x80
    jae .hdd_letter
    push bx
    push es
    push ds
    pop es
    mov si, 3
.read_boot:
    mov ax, 0x0201
    mov cx, 0x0001
    xor dh, dh
    mov dl, [.in_dl]
    mov bx, install_sector_buf
    stc
    int 0x13
    jnc .read_boot_ok
    xor ah, ah
    mov dl, [.in_dl]
    int 0x13
    dec si
    jnz .read_boot
    pop es
    pop bx
    jmp .floppy_letter
.read_boot_ok:
    pop es
    pop bx
    cmp word [install_sector_buf + 11], 512
    jne .floppy_letter
    cmp byte [install_sector_buf + 21], 0xF8
    je .hdd_letter
    mov ax, [install_sector_buf + 19]
    test ax, ax
    jnz .volume_size
    cmp word [install_sector_buf + 34], 0
    jne .hdd_letter
    mov ax, [install_sector_buf + 32]
.volume_size:
    cmp ax, 5760
    ja .hdd_letter
.floppy_letter:
    mov al, 'A'
    add al, [.in_dl]
    mov ah, 1
    jmp .set_letter
.hdd_letter:
    mov al, [install_next_hdd]
    inc byte [install_next_hdd]
    mov ah, 2
.set_letter:
    mov [bx + 0], al
    mov dl, [.in_dl]
    mov [bx + 1], dl
    mov [bx + 2], ah
    mov byte [bx + 3], 0

    mov al, [.r_ch]
    mov ah, [.r_cl]
    shr ah, 6
    inc ax
    mov [bx + 4], ax                ; cylinders

    mov al, [.r_dh]
    inc al
    jnz .heads_ok
    mov al, 255
.heads_ok:
    mov [bx + 6], al                ; heads

    mov al, [.r_cl]
    and al, 0x3F
    jz .leave
    mov [bx + 7], al                ; spt

    xor ah, ah
    mov al, [bx + 6]
    xor dh, dh
    mov dl, [bx + 7]
    mul dx
    mul word [bx + 4]
    mov [bx + 8], ax
    mov [bx + 10], dx

    cmp byte [.in_dl], 0x80
    jb .clamp_cap

    push bx
    mov ah, 0x41
    mov bx, 0x55AA
    mov dl, [.in_dl]
    stc
    int 0x13
    mov ax, bx
    pop bx
    jc .clamp_cap
    cmp ax, 0xAA55
    jne .clamp_cap
    test cl, 0x01
    jz .clamp_cap
    or byte [bx + 3], 0x01

    push bx
    mov word [install_edd_buf], 26
    mov word [install_edd_buf + 16], 0
    mov word [install_edd_buf + 18], 0
    mov word [install_edd_buf + 20], 0
    mov word [install_edd_buf + 22], 0
    mov si, install_edd_buf
    mov dl, [.in_dl]
    mov ah, 0x48
    stc
    int 0x13
    pop bx
    jc .clamp_cap

    mov ax, [install_edd_buf + 16]
    mov dx, [install_edd_buf + 18]
    mov cx, ax
    or cx, dx
    or cx, [install_edd_buf + 20]
    or cx, [install_edd_buf + 22]
    jz .clamp_cap

    cmp word [install_edd_buf + 20], 0
    jne .cap_2gb
    cmp word [install_edd_buf + 22], 0
    jne .cap_2gb
    mov [bx + 8], ax
    mov [bx + 10], dx
    jmp .clamp_cap

.cap_2gb:
    mov word [bx + 8], 0xFE00
    mov word [bx + 10], 0x003F

.clamp_cap:
    cmp word [bx + 10], 0x0040
    jae .set_max16
    cmp word [bx + 10], 0x003F
    jne .cap_ok
    cmp word [bx + 8], 0xFE00
    jbe .cap_ok
.set_max16:
    mov word [bx + 8], 0xFE00
    mov word [bx + 10], 0x003F
.cap_ok:
    inc byte [install_count]
.leave:
    popa
    ret
.in_dl   db 0
.bios_ah db 0
.bios_cf db 0
.r_ch    db 0
.r_cl    db 0
.r_dh    db 0


; ==================================================================
; Drawing routines
; ==================================================================
install_draw_screen:
    call install_draw_bg
    call install_draw_box
    call install_draw_list
    call install_draw_info_box
    call install_draw_info
    ret

install_draw_bg:
    pusha

    mov al, INST_ATTR_BG
    call font_clear_screen

    mov si, setup_welcome_msg
    mov ch, 0
    call install_render_bar

    mov si, setup_bottom_msg
    mov ch, 29
    call install_render_bar

    mov si, install_hint_str
    mov cl, 1
    mov ch, 28
    mov bl, INST_ATTR_HINT_BAR
    call font_print_string

    popa
    ret

install_render_bar:
    pusha
    xor cl, cl
    mov bl, INST_ATTR_TITLE_BAR
.loop:
    lodsb
    call font_put_char
    inc cl
    cmp cl, 80
    jb .loop
    popa
    ret

install_draw_box:
    pusha
    mov cl, INST_BOX_X
    mov ch, INST_BOX_Y
    mov dl, INST_BOX_W
    mov dh, INST_BOX_H
    mov bl, INST_ATTR_BORDER
    call tui_draw_box

    mov si, install_box_title
    mov cl, INST_BOX_X + 2
    mov ch, INST_BOX_Y + 1
    mov bl, INST_ATTR_DIM
    call font_print_string
    popa
    ret

install_draw_info_box:
    pusha
    mov cl, INST_INFO_X
    mov ch, INST_INFO_Y
    mov dl, INST_INFO_W
    mov dh, INST_INFO_H
    mov bl, INST_ATTR_BORDER
    call tui_draw_box

    mov si, install_info_title
    mov cl, INST_INFO_X + 2
    mov ch, INST_INFO_Y + 1
    mov bl, INST_ATTR_DIM
    call font_print_string
    popa
    ret


install_draw_list:
    pusha

    mov al, INST_ATTR_NORMAL >> 4
    mov cl, INST_LIST_X - 1
    mov ch, INST_LIST_Y
    mov dl, INST_BOX_W - 4
    mov dh, INSTALL_MAX_DRIVES + 1
    call font_fill_rect

    mov byte [.idx], 0
.row_loop:
    mov al, [.idx]
    cmp al, [install_count]
    jae .done

    mov al, [.idx]
    add al, INST_LIST_Y
    mov [.row_y], al

    xor bh, bh
    mov bl, [.idx]
    shl bx, 4
    add bx, install_table
    mov [.entry], bx

    mov al, [.idx]
    cmp al, [install_index]
    jne .normal

    mov al, INST_ATTR_HIGHLIGHT >> 4
    mov cl, INST_LIST_X - 1
    mov ch, [.row_y]
    mov dl, INST_BOX_W - 4
    mov dh, 1
    call font_fill_rect

    mov al, 0x10
    mov cl, INST_LIST_X
    mov ch, [.row_y]
    mov bl, INST_ATTR_HIGHLIGHT
    call font_put_char

    mov byte [.attr], INST_ATTR_HIGHLIGHT
    jmp .draw_text

.normal:
    mov byte [.attr], INST_ATTR_NORMAL

.draw_text:
    mov al, '['
    mov cl, INST_LIST_X + 2
    mov ch, [.row_y]
    mov bl, [.attr]
    call font_put_char

    mov bx, [.entry]
    mov al, [bx]
    mov cl, INST_LIST_X + 3
    mov ch, [.row_y]
    mov bl, [.attr]
    call font_put_char

    mov al, ']'
    mov cl, INST_LIST_X + 4
    mov ch, [.row_y]
    mov bl, [.attr]
    call font_put_char

    mov bx, [.entry]
    cmp byte [bx + 2], 1
    jne .lbl_hdd
    mov si, install_lbl_floppy
    jmp .lbl_print
.lbl_hdd:
    mov si, install_lbl_hdd
.lbl_print:
    mov cl, INST_LIST_X + 6
    mov ch, [.row_y]
    mov bl, [.attr]
    call font_print_string

    mov bx, [.entry]
    mov al, [bx]
    cmp al, [install_current_letter]
    jne .next
    mov si, install_lbl_cur
    mov cl, INST_LIST_X + 14
    mov ch, [.row_y]
    mov bl, [.attr]
    call font_print_string

.next:
    inc byte [.idx]
    jmp .row_loop
.done:
    popa
    ret
.idx   db 0
.row_y db 0
.entry dw 0
.attr  db 0


install_draw_info:
    pusha

    mov al, INST_ATTR_NORMAL >> 4
    mov cl, INST_INFO_X + 1
    mov ch, INST_INFO_Y + 2
    mov dl, INST_INFO_W - 2
    mov dh, INST_INFO_H - 3
    call font_fill_rect

    xor bh, bh
    mov bl, [install_index]
    shl bx, 4
    add bx, install_table
    mov [.entry], bx

    cmp byte [bx + 2], 2
    jne .floppy_colors
    mov byte [.accent], 0x01
    mov byte [.bar_attr], 0x71
    jmp .draw_icon
.floppy_colors:
    mov byte [.accent], 0x02
    mov byte [.bar_attr], 0x72

.draw_icon:
    mov al, 0x08
    mov cl, INST_IC_X + 1
    mov ch, INST_IC_Y + 1
    mov dl, INST_IC_W
    mov dh, INST_IC_H
    call font_fill_rect

    mov al, 0x0F
    mov cl, INST_IC_X
    mov ch, INST_IC_Y
    mov dl, INST_IC_W
    mov dh, INST_IC_H
    call font_fill_rect

    mov al, [.bar_attr]
    shr al, 4
    mov cl, INST_IC_X + 2
    mov ch, INST_IC_Y + 1
    mov dl, INST_IC_W - 4
    mov dh, 2
    call font_fill_rect

    mov al, [.accent]
    mov cl, INST_IC_X
    mov ch, INST_IC_Y + INST_IC_H - 1
    mov dl, INST_IC_W
    mov dh, 1
    call font_fill_rect

    mov al, 0x07
    mov cl, INST_IC_X + 3
    mov ch, INST_IC_Y + 4
    mov dl, INST_IC_W - 6
    mov dh, 3
    call font_fill_rect

    mov bx, [.entry]
    mov al, [bx]
    mov cl, INST_IC_X + 5
    mov ch, INST_IC_Y + 5
    mov bl, 0x70
    call font_put_char
    mov al, ':'
    mov cl, INST_IC_X + 6
    mov ch, INST_IC_Y + 5
    mov bl, 0x70
    call font_put_char

    mov bx, [.entry]
    cmp byte [bx + 2], 2
    jne .brand_floppy
    mov si, install_lbl_brand
    mov bl, 0x1F
    jmp .brand_print
.brand_floppy:
    mov si, install_lbl_brand
    mov bl, 0x2F
.brand_print:
    mov cl, INST_IC_X + 3
    mov ch, INST_IC_Y + INST_IC_H - 1
    call font_print_string

    mov bx, [.entry]
    mov byte [.line], INST_INFO_INNER_Y + INST_IC_H + 2

    mov si, install_lbl_drive
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string
    mov bx, [.entry]
    mov al, [bx]
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call font_put_char
    inc byte [.line]

    mov si, install_lbl_type
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string
    mov bx, [.entry]
    cmp byte [bx + 2], 1
    jne .t_hdd
    mov si, install_lbl_floppy
    jmp .t_print
.t_hdd:
    mov si, install_lbl_hdd
.t_print:
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call font_print_string
    inc byte [.line]

    mov si, install_lbl_bios
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string
    mov bx, [.entry]
    mov al, [bx + 1]
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call install_print_hex
    inc byte [.line]

    mov si, install_lbl_chs
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string
    mov bx, [.entry]
    mov ax, [bx + 4]
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    mov al, '/'
    mov bl, INST_ATTR_DIM
    call font_put_char
    inc cl
    mov bx, [.entry]
    xor ah, ah
    mov al, [bx + 6]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    mov al, '/'
    mov bl, INST_ATTR_DIM
    call font_put_char
    inc cl
    mov bx, [.entry]
    xor ah, ah
    mov al, [bx + 7]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    inc byte [.line]

    mov si, install_lbl_size
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string
    mov bx, [.entry]
    mov ax, [bx + 8]
    mov dx, [bx + 10]
    test dx, dx
    jnz .size_mb
    cmp ax, 20480
    jae .size_mb

    shr ax, 1
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    mov al, ' '
    mov bl, INST_ATTR_NORMAL
    call font_put_char
    inc cl
    mov si, install_lbl_kb
    mov bl, INST_ATTR_DIM
    call font_print_string
    jmp .size_done

.size_mb:
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    shr dx, 1
    rcr ax, 1
    shr dx, 1
    rcr ax, 1
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    mov al, ' '
    mov bl, INST_ATTR_NORMAL
    call font_put_char
    inc cl
    mov si, install_lbl_mb
    mov bl, INST_ATTR_DIM
    call font_print_string
.size_done:
    inc byte [.line]

    mov si, install_lbl_fs
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    mov bl, INST_ATTR_DIM
    call font_print_string

    mov bx, [.entry]
    call install_resolve_fs
    mov [.res_fs], al
    mov byte [.fs_bad], 0
    jnc .fs_attr_ok
    mov byte [.fs_bad], 1
.fs_attr_ok:

    cmp byte [install_fs_mode], 0
    je .fs_str_auto
    cmp byte [install_fs_mode], 1
    je .fs_str_12
    mov si, install_fs_str_16
    jmp .fs_str_draw
.fs_str_12:
    mov si, install_fs_str_12
    jmp .fs_str_draw
.fs_str_auto:
    mov si, install_fs_auto_12
    cmp byte [.res_fs], 2
    jne .fs_str_draw
    mov si, install_fs_auto_16

.fs_str_draw:
    mov bl, INST_ATTR_BUSY
    cmp byte [.fs_bad], 0
    je .fs_do_print
    mov bl, INST_ATTR_ERR
.fs_do_print:
    mov cl, INST_INFO_INNER_X + 8
    mov ch, [.line]
    call font_print_string

    add byte [.line], 2

    mov bx, [.entry]
    mov al, [bx]
    cmp al, [install_current_letter]
    jne .target_msg
    mov si, install_msg_source
    mov bl, INST_ATTR_OK
    jmp .footer_print

.target_msg:
    cmp byte [.fs_bad], 0
    je .target_ok
    mov si, install_msg_fs_small
    cmp byte [.res_fs], 2
    je .target_bad_pr
    mov si, install_msg_fs_large
.target_bad_pr:
    mov bl, INST_ATTR_ERR
    jmp .footer_print

.target_ok:
    mov si, install_msg_target
    mov bl, INST_ATTR_BUSY
.footer_print:
    mov cl, INST_INFO_INNER_X
    mov ch, [.line]
    call font_print_string

    popa
    ret
.entry    dw 0
.accent   db 0
.bar_attr db 0
.line     db 0
.res_fs   db 1
.fs_bad   db 0

install_status_busy:
    pusha
    mov si, install_msg_busy
    mov bl, INST_ATTR_BUSY
    call install_status_paint
    popa
    ret

install_status_done:
    pusha
    cmp word [install_skipped], 0
    jne .with_skips
    mov si, install_msg_done
    mov bl, INST_ATTR_OK
    call install_status_paint
    popa
    ret
.with_skips:
    mov si, install_msg_skip
    mov bl, INST_ATTR_ERR
    call install_status_paint
    mov ax, [install_skipped]
    mov cl, INST_INFO_X + 11
    mov ch, INST_INFO_Y + INST_INFO_H - 2
    mov bl, INST_ATTR_ERR
    call install_print_dec
    inc cl
    mov si, install_skip_name
    mov bl, INST_ATTR_ERR
    call font_print_string
    popa
    ret

install_status_err:
    pusha
    mov si, install_msg_err
    mov bl, INST_ATTR_ERR
    call install_status_paint
    popa
    ret

install_status_paint:
    push si
    push bx

    mov al, INST_ATTR_NORMAL >> 4
    mov cl, INST_INFO_X + 1
    mov ch, INST_INFO_Y + INST_INFO_H - 2
    mov dl, INST_INFO_W - 2
    mov dh, 1
    call font_fill_rect

    pop bx
    pop si
    push si
    mov cl, INST_INFO_X + 2
    mov ch, INST_INFO_Y + INST_INFO_H - 2
    call font_print_string
    pop si
    ret


install_draw_progress:
    pusha
    mov al, INST_ATTR_NORMAL >> 4
    mov cl, INST_INFO_X + 1
    mov ch, INST_INFO_Y + INST_INFO_H - 4
    mov dl, INST_INFO_W - 2
    mov dh, 1
    call font_fill_rect

    mov si, install_lbl_prog
    mov cl, INST_INFO_X + 2
    mov ch, INST_INFO_Y + INST_INFO_H - 4
    mov bl, INST_ATTR_DIM
    call font_print_string

    mov ax, [install_lba]
    mov cl, INST_INFO_X + 12
    mov ch, INST_INFO_Y + INST_INFO_H - 4
    mov bl, INST_ATTR_NORMAL
    call install_print_dec

    mov al, '/'
    mov bl, INST_ATTR_DIM
    call font_put_char
    inc cl
    mov ax, [install_total]
    mov bl, INST_ATTR_NORMAL
    call install_print_dec
    popa
    ret

; ==================================================================
; Clone / Format + Recur. Copy
; ==================================================================
install_clone_disk:
    pusha
    push es
    push ds
    pop es

    mov al, [install_current_letter]
    mov bx, install_table
    xor cx, cx
.find_src:
    cmp cl, [install_count]
    jae .src_default
    cmp [bx], al
    je .src_found
    add bx, INSTALL_ENTRY_BYTES
    inc cl
    jmp .find_src
.src_default:
    mov bx, install_table
.src_found:
    mov al, [bx + 1]
    mov [install_source_bios], al
    mov al, [bx + 2]
    mov [install_src_type], al
    mov al, [bx + 3]
    and al, 1
    mov [install_src_lba_ok], al
    xor ah, ah
    mov al, [bx + 6]
    mov [install_src_heads], ax
    xor ah, ah
    mov al, [bx + 7]
    mov [install_src_spt], ax
    mov ax, [bx + 8]
    mov [install_src_total_lo], ax
    mov [install_total], ax
    mov ax, [bx + 10]
    mov [install_src_total_hi], ax

    xor bh, bh
    mov bl, [install_index]
    shl bx, 4
    add bx, install_table
    mov al, [bx + 0]
    mov [install_target_letter], al
    mov al, [bx + 1]
    mov [install_target_bios], al
    mov al, [bx + 3]
    and al, 1
    mov [install_tgt_lba_ok], al
    xor ah, ah
    mov al, [bx + 6]
    mov [install_tgt_heads], ax
    xor ah, ah
    mov al, [bx + 7]
    mov [install_tgt_spt], ax
    mov ax, [bx + 8]
    mov [install_tgt_total_lo], ax
    mov dx, [bx + 10]
    mov [install_tgt_total_hi], dx

    mov word [install_lba], 0
    call install_draw_progress

    ; sector by sector clone ONLY for identical FAT12 floppies in auto mode
    cmp byte [install_fs_mode], 0
    jne .format_and_copy
    cmp byte [install_target_fs], 1
    jne .format_and_copy
    cmp byte [bx + 2], 1
    jne .format_and_copy
    cmp byte [install_src_type], 1
    jne .format_and_copy
    cmp word [install_src_total_hi], 0
    jne .format_and_copy
    cmp word [install_tgt_total_hi], 0
    jne .format_and_copy
    mov ax, [install_src_heads]
    cmp ax, [install_tgt_heads]
    jne .format_and_copy
    mov ax, [install_src_spt]
    cmp ax, [install_tgt_spt]
    jne .format_and_copy
    mov ax, [install_src_total_lo]
    cmp ax, [install_tgt_total_lo]
    jne .format_and_copy

.copy:
    mov ax, [install_lba]
    cmp ax, [install_total]
    jae .ok

    mov ax, [install_lba]
    xor dx, dx
    call install_read_source
    jc .fail

    mov ax, [install_lba]
    xor dx, dx
    call install_write_target
    jc .fail

    inc word [install_lba]
    mov ax, [install_lba]
    test ax, 0x001F
    jnz .copy
    call install_draw_progress
    jmp .copy

.format_and_copy:
    call install_format_target
    jc .fail
    call install_copy_tree
    pop es
    popa
    clc
    ret

.ok:
    call install_draw_progress
    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

; =======================================================================
; INSTALL_FORMAT_TARGET - Format target as FAT12 or FAT16 superfloppy
; =======================================================================
install_format_target:
    pusha
    push es
    push ds
    pop es

    cmp byte [install_target_fs], 2
    je .fmt_fat16

    ; ================== FAT12 SIZING ==================
    mov word [install_fmt_rents], INSTALL_FAT12_ENTS
    mov word [install_fmt_rsecs], INSTALL_FAT12_RSECS
    mov word [install_fmt_spc], 1

.pick12:
    mov ax, [install_tgt_total_lo]
    cmp ax, 64
    jbe .fail
    sub ax, 1 + INSTALL_FAT12_RSECS + 2
    xor dx, dx
    div word [install_fmt_spc]
    cmp ax, INSTALL_FAT12_MAX
    jbe .have_spc12
.bigger12:
    shl word [install_fmt_spc], 1
    cmp word [install_fmt_spc], 64
    jbe .pick12
    jmp .fail

.have_spc12:
    call install_fat12_secs
    mov [install_fmt_spf], ax

.recheck12:
    mov ax, [install_fmt_spf]
    shl ax, 1
    add ax, 1 + INSTALL_FAT12_RSECS
    mov [install_fmt_data], ax

    mov bx, ax
    mov ax, [install_tgt_total_lo]
    sub ax, bx
    jbe .fail
    xor dx, dx
    div word [install_fmt_spc]
    cmp ax, INSTALL_FAT12_MAX
    ja .bigger12

    call install_fat12_secs
    cmp ax, [install_fmt_spf]
    jbe .copy_boot12
    mov [install_fmt_spf], ax
    jmp .recheck12

.copy_boot12:
    mov si, install_boot12
    jmp .write_bpb

    ; ================== FAT16 SIZING ==================
.fmt_fat16:
    mov word [install_fmt_rents], INSTALL_FAT16_ENTS
    mov word [install_fmt_rsecs], INSTALL_FAT16_RSECS
    mov word [install_fmt_spc], 1

.pick16:
    mov ax, [install_tgt_total_lo]
    mov dx, [install_tgt_total_hi]
    sub ax, 1 + INSTALL_FAT16_RSECS + 32
    sbb dx, 0
    jb .fail
    call install_div_spc_32
    test dx, dx
    jnz .bigger16
    cmp ax, INSTALL_FAT16_MAX
    ja .bigger16
    cmp ax, INSTALL_FAT16_MIN
    jb .fail
    jmp .have_spc16

.bigger16:
    shl word [install_fmt_spc], 1
    cmp word [install_fmt_spc], 64
    jbe .pick16
    jmp .fail

.have_spc16:
    call install_fat16_secs
    mov [install_fmt_spf], ax

.recheck16:
    mov ax, [install_fmt_spf]
    shl ax, 1
    add ax, 1 + INSTALL_FAT16_RSECS
    mov [install_fmt_data], ax

    mov ax, [install_tgt_total_lo]
    mov dx, [install_tgt_total_hi]
    sub ax, [install_fmt_data]
    sbb dx, 0
    jb .fail
    call install_div_spc_32
    test dx, dx
    jnz .bigger16
    cmp ax, INSTALL_FAT16_MAX
    ja .bigger16
    cmp ax, INSTALL_FAT16_MIN
    jb .fail

    call install_fat16_secs
    cmp ax, [install_fmt_spf]
    jbe .copy_boot16
    mov [install_fmt_spf], ax
    jmp .recheck16

.copy_boot16:
    mov si, install_boot16

    ; ================== PATCH & WRITE BOOT SECTOR ==================
.write_bpb:
    mov di, install_sector_buf
    mov cx, 256
    cld
    rep movsw

    mov byte [install_fmt_media], 0xF8
    cmp byte [install_target_bios], 0x80
    jae .media_set
    cmp word [install_tgt_total_hi], 0
    jne .media_set
    cmp word [install_tgt_total_lo], 5760
    ja .media_set
    mov byte [install_fmt_media], 0xF0
.media_set:

    mov word [install_sector_buf + 11], 512
    mov ax, [install_fmt_spc]
    mov [install_sector_buf + 13], al
    mov word [install_sector_buf + 14], 1
    mov byte [install_sector_buf + 16], 2
    mov ax, [install_fmt_rents]
    mov [install_sector_buf + 17], ax

    cmp word [install_tgt_total_hi], 0
    jne .big_total
    mov ax, [install_tgt_total_lo]
    mov [install_sector_buf + 19], ax
    mov word [install_sector_buf + 32], 0
    mov word [install_sector_buf + 34], 0
    jmp .after_total
.big_total:
    mov word [install_sector_buf + 19], 0
    mov ax, [install_tgt_total_lo]
    mov [install_sector_buf + 32], ax
    mov ax, [install_tgt_total_hi]
    mov [install_sector_buf + 34], ax
.after_total:

    mov al, [install_fmt_media]
    mov [install_sector_buf + 21], al
    mov ax, [install_fmt_spf]
    mov [install_sector_buf + 22], ax
    mov ax, [install_tgt_spt]
    mov [install_sector_buf + 24], ax
    mov ax, [install_tgt_heads]
    mov [install_sector_buf + 26], ax
    mov word [install_sector_buf + 28], 0
    mov word [install_sector_buf + 30], 0
    mov al, [install_target_bios]
    and al, 0x80
    mov [install_sector_buf + 36], al

    xor ax, ax
    xor dx, dx
    call install_write_target
    jc .fail

    ; ================== WRITE 2 FAT COPIES ==================
    mov word [install_fmt_copy], 0
.fat_copy:
    mov ax, [install_fmt_copy]
    cmp ax, 2
    jae .fats_done
    mul word [install_fmt_spf]
    inc ax
    mov [install_fmt_lba], ax

    call install_blank_buf
    mov al, [install_fmt_media]
    mov [install_sector_buf + 0], al
    mov byte [install_sector_buf + 1], 0xFF
    mov byte [install_sector_buf + 2], 0xFF
    cmp byte [install_target_fs], 2
    jne .fat_hdr_ready
    mov byte [install_sector_buf + 3], 0xFF
.fat_hdr_ready:

    mov word [install_fmt_left], 0
.fat_sector:
    mov ax, [install_fmt_lba]
    xor dx, dx
    call install_write_target
    jc .fail
    cmp word [install_fmt_left], 0
    jne .already_blank
    call install_blank_buf
.already_blank:
    inc word [install_fmt_lba]
    inc word [install_fmt_left]
    mov ax, [install_fmt_left]
    cmp ax, [install_fmt_spf]
    jb .fat_sector

    inc word [install_fmt_copy]
    jmp .fat_copy

    ; ================== WRITE ROOT DIRECTORY ==================
.fats_done:
    call install_blank_buf
    mov ax, [install_fmt_data]
    sub ax, [install_fmt_rsecs]
    mov [install_fmt_lba], ax
    mov word [install_fmt_left], 0
.root_sector:
    mov ax, [install_fmt_lba]
    xor dx, dx
    call install_write_target
    jc .fail
    inc word [install_fmt_lba]
    inc word [install_fmt_left]
    mov ax, [install_fmt_left]
    cmp ax, [install_fmt_rsecs]
    jb .root_sector

    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

install_div_spc_32:
    push cx
    mov cx, [install_fmt_spc]
.shift:
    cmp cx, 1
    jbe .done
    shr dx, 1
    rcr ax, 1
    shr cx, 1
    jmp .shift
.done:
    pop cx
    ret

install_blank_buf:
    pusha
    push es
    push ds
    pop es
    mov di, install_sector_buf
    mov cx, 256
    xor ax, ax
    cld
    rep stosw
    pop es
    popa
    ret

install_read_source:
    push bx
    push cx
    mov cx, [install_src_heads]
    mov [install_chs_heads], cx
    mov cx, [install_src_spt]
    mov [install_chs_spt], cx
    mov cl, [install_src_lba_ok]
    mov [install_io_lba_ok], cl
    mov bl, [install_source_bios]
    mov bh, 0x02
    call install_sector_io
    pop cx
    pop bx
    ret

install_write_target:
    push bx
    push cx
    mov cx, [install_tgt_heads]
    mov [install_chs_heads], cx
    mov cx, [install_tgt_spt]
    mov [install_chs_spt], cx
    mov cl, [install_tgt_lba_ok]
    mov [install_io_lba_ok], cl
    mov bl, [install_target_bios]
    mov bh, 0x03
    call install_sector_io
    pop cx
    pop bx
    ret

install_sector_io:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    mov [.lba_lo], ax
    mov [.lba_hi], dx
    mov [.op], bh
    mov [.drive], bl
    mov di, 3

.retry:
    cmp byte [install_io_lba_ok], 0
    je .chs

    mov word [install_dap + 0], 0x0010
    mov word [install_dap + 2], 1
    mov word [install_dap + 4], install_sector_buf
    mov [install_dap + 6], ds
    mov ax, [.lba_lo]
    mov [install_dap + 8], ax
    mov ax, [.lba_hi]
    mov [install_dap + 10], ax
    mov word [install_dap + 12], 0
    mov word [install_dap + 14], 0

    mov si, install_dap
    mov dl, [.drive]
    mov ax, 0x4200
    cmp byte [.op], 0x02
    je .do_int13
    mov ax, 0x4300
    jmp .do_int13

.chs:
    mov bx, [install_chs_spt]
    test bx, bx
    jz .fail
    mov cx, [.lba_lo]
    mov ax, [.lba_hi]
    xor dx, dx
    div bx
    xchg ax, cx
    div bx
    inc dl
    mov si, dx

    mov bx, [install_chs_heads]
    test bx, bx
    jz .fail
    cmp cx, bx
    jae .fail
    mov dx, cx
    div bx
    cmp ax, 1024
    jae .fail

    mov dh, dl
    mov cx, si
    mov ch, al
    shl ah, 6
    or cl, ah
    mov dl, [.drive]
    mov bx, install_sector_buf
    mov ah, [.op]
    mov al, 1

.do_int13:
    stc
    int 0x13
    jnc .ok
    dec di
    jz .fail
    xor ah, ah
    mov dl, [.drive]
    int 0x13
    jmp .retry

.ok:
    clc
    jmp .done
.fail:
    stc
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

.lba_lo dw 0
.lba_hi dw 0
.op     db 0
.drive  db 0

install_print_hex:
    push ax
    push bx
    mov [.byte], al
    mov [.attr], bl

    mov al, '0'
    call font_put_char
    inc cl
    mov al, 'x'
    mov bl, [.attr]
    call font_put_char
    inc cl

    mov al, [.byte]
    shr al, 4
    call .nibble
    inc cl
    mov al, [.byte]
    and al, 0x0F
    call .nibble
    inc cl

    pop bx
    pop ax
    ret
.nibble:
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    jmp .out
.digit:
    add al, '0'
.out:
    push bx
    mov bl, [.attr]
    call font_put_char
    pop bx
    ret
.byte db 0
.attr db 0

install_print_dec:
    push ax
    push bx
    push dx
    push si
    mov [.attr], bl

    mov si, .buf + 6
    mov byte [si], 0
    mov bx, 10
.div:
    xor dx, dx
    div bx
    add dl, '0'
    dec si
    mov [si], dl
    test ax, ax
    jnz .div

.emit:
    mov al, [si]
    or al, al
    jz .done
    push bx
    mov bl, [.attr]
    call font_put_char
    pop bx
    inc cl
    inc si
    jmp .emit
.done:
    pop si
    pop dx
    pop bx
    pop ax
    ret
.buf  times 7 db 0
.attr db 0

install_copy_tree:
    pusha
    mov byte [install_depth], 0
    mov word [install_skipped], 0
    mov byte [install_skip_name], 0
    call install_copy_level
    call install_sel_target
    call install_enter_path
    call install_sel_source
    call install_enter_path
    popa
    ret

install_copy_level:
    pusha

    call install_sel_source
    call install_enter_path
    jc .done
    call install_list_base
    mov si, di
    mov ah, 0x01
    int 0x22
    jc .done

    call install_depth_slot
    mov [install_counts + bx], dx
    mov word [install_idxs + bx], 0

    cmp byte [install_depth], 0
    jne .scan
    mov [install_total], dx

.scan:
    call install_depth_slot
    mov ax, [install_idxs + bx]
    cmp ax, [install_counts + bx]
    jae .done

    mov cx, 18
    mul cx
    call install_list_base
    add di, ax

    cmp byte [di], '.'
    je .advance

    call install_make_name

    test byte [di + 16], 0x10
    jnz .subdir

    mov ax, [di + 12]
    mov [install_fsize_lo], ax
    mov ax, [di + 14]
    mov [install_fsize_hi], ax

    cmp ax, INSTALL_FILE_MAX_HI
    jb .fits
    call install_note_skip
    jmp .advance
.fits:
    call install_sel_source
    call install_enter_path
    jnc .src_dir_ok
    call install_note_skip
    jmp .advance
.src_dir_ok:
    mov si, install_name
    xor cx, cx
    mov dx, INSTALL_FILE_SEG
    mov ah, 0x10
    int 0x22
    jnc .loaded
    call install_note_skip
    jmp .advance

.loaded:
    call install_sel_target
    call install_enter_path
    jnc .tgt_dir_ok
    call install_note_skip
    jmp .advance
.tgt_dir_ok:
    mov si, install_name
    xor cx, cx
    mov dx, INSTALL_FILE_SEG
    mov bx, [install_fsize_lo]
    mov di, [install_fsize_hi]
    mov ah, 0x13
    int 0x22
    jnc .advance
    call install_note_skip
    jmp .advance

.subdir:
    call install_sel_target
    call install_enter_path
    jc .subdir_skip
    mov si, install_name
    mov ah, 0x0B
    int 0x22

    mov al, [install_depth]
    cmp al, INSTALL_MAX_DEPTH - 1
    jae .advance

    call install_push_path
    inc byte [install_depth]
    call install_copy_level
    dec byte [install_depth]
    jmp .advance
.subdir_skip:
    call install_note_skip
    jmp .advance

.advance:
    call install_depth_slot
    inc word [install_idxs + bx]
    cmp byte [install_depth], 0
    jne .scan
    mov ax, [install_idxs]
    mov [install_lba], ax
    call install_draw_progress
    jmp .scan

.done:
    popa
    ret

install_note_skip:
    pusha
    inc word [install_skipped]
    cmp byte [install_skip_name], 0
    jne .done
    mov si, install_name
    mov di, install_skip_name
    mov cx, 16
.copy:
    lodsb
    stosb
    test al, al
    jz .done
    loop .copy
.done:
    popa
    ret

install_depth_slot:
    xor bx, bx
    mov bl, [install_depth]
    shl bx, 1
    ret

install_list_base:
    push ax
    push dx
    xor ax, ax
    mov al, [install_depth]
    mov dx, INSTALL_LIST_BYTES
    mul dx
    mov di, INSTALL_LISTS_OFF
    add di, ax
    pop dx
    pop ax
    ret

install_sel_source:
    push ax
    push si
    mov al, [install_current_letter]
    jmp install_sel_letter

install_sel_target:
    push ax
    push si
    mov al, [install_target_letter]

install_sel_letter:
    mov [install_letter_buf], al
    mov byte [install_letter_buf + 1], 0
    mov si, install_letter_buf
    mov ah, 0x12
    int 0x22
    pop si
    pop ax
    ret

install_enter_path:
    pusha
.to_root:
    mov ah, 0x0A
    int 0x22
    jnc .to_root

    xor cx, cx
.walk:
    cmp cl, [install_depth]
    jae .ok
    mov al, 13
    mul cl
    mov si, install_path
    add si, ax
    push cx
    mov ah, 0x09
    int 0x22
    pop cx
    jc .fail
    inc cl
    jmp .walk
.ok:
    popa
    clc
    ret
.fail:
    popa
    stc
    ret

install_push_path:
    pusha
    mov al, 13
    mul byte [install_depth]
    mov di, install_path
    add di, ax
    mov si, install_name
    mov cx, 13
.copy:
    lodsb
    stosb
    test al, al
    jz .done
    loop .copy
.done:
    popa
    ret

install_make_name:
    pusha
    mov bx, di
    mov di, install_name
    xor si, si
.name:
    cmp si, 8
    jae .ext
    mov al, [bx + si]
    cmp al, ' '
    je .ext
    mov [di], al
    inc di
    inc si
    jmp .name
.ext:
    mov al, [bx + 9]
    cmp al, ' '
    je .term
    mov byte [di], '.'
    inc di
    mov si, 9
.ext_char:
    cmp si, 12
    jae .term
    mov al, [bx + si]
    cmp al, ' '
    je .term
    mov [di], al
    inc di
    inc si
    jmp .ext_char
.term:
    mov byte [di], 0
    popa
    ret

install_fat12_secs:
    push bx
    push cx
    push dx
    add ax, 2
    mov bx, 3
    mul bx
    inc ax
    shr ax, 1
    add ax, 511
    mov cl, 9
    shr ax, cl
    pop dx
    pop cx
    pop bx
    ret

install_fat16_secs:
    push dx
    xor dx, dx
    add ax, 2
    adc dx, 0
    add ax, 255
    adc dx, 0
    mov al, ah
    mov ah, dl
    pop dx
    ret

; ==================================================================
; Data section
; ==================================================================

section .data

install_boot12:
    incbin "bin/BOOT.BIN"

install_boot16:
    incbin "bin/BOOT16.BIN"

install_count            db 0
install_next_hdd         db 'C'
install_index            db 0
install_fs_mode          db 0       ; 0 = Auto, 1 = FAT12, 2 = FAT16
install_target_fs        db 1       ; 1 = FAT12, 2 = FAT16
install_current_letter   db 'A'
install_chosen_letter    db 'A'
install_source_bios      db 0
install_target_bios      db 0
install_src_type         db 1
install_src_lba_ok       db 0
install_tgt_lba_ok       db 0
install_io_lba_ok        db 0
install_src_total_lo     dw 2880
install_src_total_hi     dw 0
install_tgt_total_lo     dw 0
install_tgt_total_hi     dw 0
install_letter_buf       db 0, 0

install_src_heads        dw 2
install_src_spt          dw 18
install_tgt_heads        dw 2
install_tgt_spt          dw 18
install_chs_heads        dw 2
install_chs_spt          dw 18
install_lba              dw 0
install_total            dw 2880

install_hint_str         db 'Up/Dn: Drive   Left/Right: FS   Enter: Install   Esc: Skip', 0

install_box_title        db 'Available drives:', 0
install_info_title       db 'Selected drive:', 0

install_lbl_floppy       db 'Floppy', 0
install_lbl_hdd          db 'HDD',    0
install_lbl_cur          db '(current)', 0
install_lbl_brand        db 'x16-PRos', 0

install_lbl_drive        db 'Drive: ', 0
install_lbl_type         db 'Type:  ', 0
install_lbl_bios         db 'BIOS:  ', 0
install_lbl_chs          db 'C/H/S: ', 0
install_lbl_size         db 'Size:  ', 0
install_lbl_fs           db 'FS:    ', 0
install_lbl_kb           db 'KiB', 0
install_lbl_mb           db 'MiB', 0
install_lbl_prog         db 'Item: ', 0

install_fs_auto_12       db 'Auto (FAT12)', 0
install_fs_auto_16       db 'Auto (FAT16)', 0
install_fs_str_12        db 'FAT12', 0
install_fs_str_16        db 'FAT16', 0

install_msg_source       db 'Currently active drive.', 0
install_msg_target       db 'Will be formatted and filled.', 0
install_msg_fs_small     db 'Disk too small for FAT16 (min 3 MiB).', 0
install_msg_fs_large     db 'Disk >= 32 MiB: select Auto or FAT16.', 0
install_msg_fs_bad       db 'Incompatible FS! Use Left/Right.', 0
install_msg_skip         db 'Skipped: ', 0
install_msg_busy         db 'Installing, please wait...', 0
install_msg_done         db 'Done. Press any key to continue.', 0
install_msg_err          db 'Disk error. Press any key.', 0

install_target_letter    db 'C'

install_fmt_spc          dw 1
install_fmt_spf          dw 1
install_fmt_rents        dw 224
install_fmt_rsecs        dw 14
install_fmt_data         dw 33
install_fmt_lba          dw 0
install_fmt_left         dw 0
install_fmt_copy         dw 0
install_fmt_media        db 0xF8

install_depth            db 0
install_skipped          dw 0
install_fsize_lo         dw 0
install_fsize_hi         dw 0
install_skip_name        times 16 db 0
install_name             times 16 db 0
install_path             times INSTALL_MAX_DEPTH * 13 db 0
install_counts           times INSTALL_MAX_DEPTH dw 0
install_idxs             times INSTALL_MAX_DEPTH dw 0

install_dap              times 16 db 0
install_edd_buf          times 32 db 0
install_table            times INSTALL_MAX_DRIVES * INSTALL_ENTRY_BYTES db 0
install_sector_buf       times 512 db 0
