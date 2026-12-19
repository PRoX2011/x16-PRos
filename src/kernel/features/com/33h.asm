com_33h:
    cmp al, 0x00
    je .get
    cmp al, 0x01
    je .set
    cmp al, 0x05
    je .boot_drive
    cmp al, 0x06
    je .true_ver
    mov al, 0xFF
.set:
    iret
.get:
    xor dl, dl
    iret
.boot_drive:
    push ax
    push ds
    push si
    push cx
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov dl, 1
    mov si, drives_table
    xor cx, cx
    mov cl, [drive_count]
.chk_c:
    jcxz .boot_done
    cmp byte [si], 'C'
    je .have_c
    add si, 3
    dec cx
    jmp .chk_c
.have_c:
    mov dl, 3
.boot_done:
    pop cx
    pop si
    pop ds
    pop ax
    iret
.true_ver:
    mov bx, [cs:cfg_dos_version]
    xor dx, dx
    iret
