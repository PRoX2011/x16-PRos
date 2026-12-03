com_6Ch:
    push bp
    mov bp, sp
    push dx
    push bx
    push di
    push es

    mov [cs:.action], dx
    mov [cs:dosf_access], bl
    mov dx, si

    xor al, al
    call dosfile_open_handle
    jc .not_exist

    mov bl, [cs:.action]
    and bl, 0x0F
    cmp bl, 0x01
    je .opened
    cmp bl, 0x02
    je .replace

    ; Exists and action says fail
    mov bx, ax
    call .drop_handle
    mov ax, 0x0050
    jmp .fail

.opened:
    mov cx, 1
    jmp .ok

.replace:
    mov bx, ax
    call .drop_handle
    mov al, 1
    call dosfile_open_handle
    jc .fail
    mov cx, 3
    jmp .ok

.not_exist:
    cmp ax, 0x0002
    jne .fail
    test byte [cs:.action], 0x10
    jz .fail
    mov al, 1
    call dosfile_open_handle
    jc .fail
    mov cx, 2

.ok:
    and word [bp + 6], 0xFFFE
    jmp .done

.fail:
    or word [bp + 6], 1

.done:
    pop es
    pop di
    pop bx
    pop dx
    pop bp
    iret

.drop_handle:
    push ax
    push di
    push es
    call dosfile_jft_entry
    jc .drop_ret
    mov al, 0xFF
    xchg al, [es:di]
    cmp al, 0xFF
    je .drop_ret
    call dosfile_release
.drop_ret:
    pop es
    pop di
    pop ax
    ret

.action dw 0
