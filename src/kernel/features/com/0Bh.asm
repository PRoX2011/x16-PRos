com_0Bh:
    cmp byte [cs:dos_kbd_pending], 0
    jne .ready
    mov ah, 0x01
    int 0x16
    jz .empty
.ready:
    mov al, 0xFF
    iret
.empty:
    mov al, 0x00
    iret