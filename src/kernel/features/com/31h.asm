com_31h:
    cli
    cld
    mov cx, KERNEL_DATA_SEG
    mov ds, cx
    mov byte [dos_stack_busy], 0
    mov [last_return_code], al
    mov byte [last_return_type], 3

    mov ax, [dos_current_psp]
    mov bx, dx
    cmp bx, 0x0010
    jae .keep_ok
    mov bx, 0x0010
.keep_ok:
    call dosmem_resize

    mov es, [dos_current_psp]
    mov ax, [es:0x16]
    test ax, ax
    jz .top_level
    mov bx, es
    cmp ax, bx
    je .top_level

    push ds
    mov ds, ax
    cmp word [0x30], 0
    pop ds
    je .top_level

    push ax
    mov ax, es
    call dosfile_close_psp

    push ds
    push es
    push es
    pop ds
    mov si, 0x0E
    xor di, di
    mov es, di
    mov di, 0x23 * 4
    mov cx, 4
    rep movsw
    pop es
    pop ds

    pop ax
    mov [dos_current_psp], ax
    mov [dta_segment], ax
    mov word [dta_offset], 0x0080
    call dosvars_stamp_psp

    mov bx, [es:0x0A]
    mov cx, [es:0x0C]
    mov es, ax
    xor dx, dx
    mov ss, [es:0x30]
    mov sp, [es:0x2E]
    mov [es:0x30], dx
    mov bp, sp
    mov [bp + 18], bx
    mov [bp + 20], cx
    and word [bp + 22], 0xFFFE
    jmp dos_frame_iret

.top_level:
    jmp dos_terminate
