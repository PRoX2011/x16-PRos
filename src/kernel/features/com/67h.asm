com_67h:
    push bp
    mov bp, sp
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    mov ax, KERNEL_DATA_SEG
    mov ds, ax

    cmp bx, 20
    jbe .ok
    cmp bx, DOSF_SLOTS + DOSF_FIRST
    ja .no_mem

    mov [.want], bx
    mov ax, bx
    add ax, 15
    mov cl, 4
    shr ax, cl
    mov bx, ax
    call dosmem_alloc
    jc .no_mem
    mov [.new_seg], ax

    mov bx, [dos_current_psp]
    call dosmem_set_owner

    mov es, ax
    xor di, di
    mov cx, [.want]
    mov al, 0xFF
    cld
    rep stosb

    push ds
    mov ds, [dos_current_psp]
    mov cx, [0x32]
    cmp cx, [cs:.want]
    jbe .copy_cnt_ok
    mov cx, [cs:.want]
.copy_cnt_ok:
    mov ax, [0x36]
    mov [cs:.old_seg], ax
    lds si, [0x34]
    xor di, di
    rep movsb
    pop ds

    push es
    mov es, [dos_current_psp]
    mov ax, [.want]
    mov [es:0x32], ax
    mov word [es:0x34], 0
    mov ax, [.new_seg]
    mov [es:0x36], ax
    pop es

    mov ax, [.old_seg]
    cmp ax, [dos_current_psp]
    je .ok
    test ax, ax
    jz .ok
    call dosmem_free

.ok:
    and word [bp + 6], 0xFFFE
    jmp .done

.no_mem:
    mov ax, 0x0008
    or word [bp + 6], 1

.done:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop bp
    iret

.want    dw 0
.new_seg dw 0
.old_seg dw 0
