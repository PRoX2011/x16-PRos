com_01h:
    call dos_kbd_read
    test al, al
    jz .done
    push ax
    push dx
    mov dl, al
    mov ah, 0x02
    int 0x21
    pop dx
    pop ax
.done:
    iret