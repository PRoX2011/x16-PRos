com_2Dh:
    cmp ch, 23
    ja .invalid
    cmp cl, 59
    ja .invalid
    cmp dh, 59
    ja .invalid
    cmp dl, 99
    ja .invalid
    xor al, al
    iret
.invalid:
    mov al, 0xFF
    iret
