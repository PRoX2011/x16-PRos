com_2Bh:
    cmp cx, 1980
    jb .invalid
    cmp cx, 2099
    ja .invalid
    cmp dh, 1
    jb .invalid
    cmp dh, 12
    ja .invalid
    cmp dl, 1
    jb .invalid
    cmp dl, 31
    ja .invalid
    xor al, al
    iret
.invalid:
    mov al, 0xFF
    iret
