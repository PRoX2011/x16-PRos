com_44h:
    push bp
    mov bp, sp
    push bx
    push cx
    push ds

    cmp al, 0x00
    je .get_info
    cmp al, 0x01
    je .set_info
    cmp al, 0x08
    je .removable
    cmp al, 0x09
    je .drive_local
    cmp al, 0x0A
    je .handle_local
    cmp al, 0x0B
    je .leave_ok
    cmp al, 0x0D
    je .generic
    cmp al, 0x0E
    je .logical
    jmp .unsupported

.get_info:
    cmp bx, DOSF_FIRST
    jae .info_file
    mov dx, 0x80D3
    jmp .leave_dx
.info_file:
    call .current_drive
    xor dx, dx
    mov dl, al
    jmp .leave_dx

.set_info:
    cmp bx, DOSF_FIRST
    jae .unsupported
    jmp .leave_ok

.removable:
    call .resolve_drive
    jc .bad_drive
    cmp al, 'C'
    jae .fixed
    xor ax, ax
    jmp .leave_ok
.fixed:
    mov ax, 1
    jmp .leave_ok

.drive_local:
    call .resolve_drive
    jc .bad_drive
.handle_local:
    xor dx, dx
    jmp .leave_dx

.logical:
    call .resolve_drive
    jc .bad_drive
    xor al, al

.leave_ok:
    and word [bp+6], 0xFFFE
    pop ds
    pop cx
    pop bx
    pop bp
    iret

.bad_drive:
    mov ax, 0x000F
    jmp .fail

.leave_dx:
    mov ax, dx
    and word [bp+6], 0xFFFE
    pop ds
    pop cx
    pop bx
    pop bp
    iret

.unsupported:
    mov ax, 0x0001
.fail:
    or word [bp+6], 1
    pop ds
    pop cx
    pop bx
    pop bp
    iret

.generic:
    cmp cx, 0x0860
    je .gen_get_params
    cmp cx, 0x0861
    je .gen_rw_track
    cmp cx, 0x0841
    je .gen_rw_track
    cmp cx, 0x0840
    je .leave_ok
    jmp .unsupported

.gen_rw_track:
    push es
    push si
    push di
    push dx
    mov [cs:.rw_op], cl
    mov di, dx
    push ds
    pop es
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    call save_current_dir
    mov al, bl
    add al, 'A' - 1
    test bl, bl
    jnz .rw_have_drive
    mov al, [current_drive_char]
.rw_have_drive:
    call fs_change_drive_letter
    jc .no_drive

    ; log. LBA = (cyl * sides + head) * SPT + first_sector
    mov ax, [es:di + 3]
    mul word [Sides]
    add ax, [es:di + 1]
    adc dx, 0
    mov cx, [SecsPerTrack]
    push ax
    mov ax, dx
    mul cx
    mov si, ax
    pop ax
    mul cx
    add dx, si
    add ax, [es:di + 5]
    adc dx, 0

    mov cx, [es:di + 7]
    mov bx, [es:di + 9]
    mov es, [es:di + 11]

    cmp byte [cs:.rw_op], 0x41
    je .rw_do_write
    call fs_sector_run
    jmp .rw_done
.rw_do_write:
    call fs_sector_write_run
.rw_done:
    pushf
    call restore_current_dir
    popf
    pop dx
    pop di
    pop si
    pop es
    jc .rw_fail
    xor ax, ax
    jmp .leave_ok
.rw_fail:
    mov ax, 0x001E
    cmp byte [cs:.rw_op], 0x41
    jne .fail
    mov ax, 0x001D
    jmp .fail

.rw_op db 0

.gen_get_params:
    push es
    push si
    push di
    push dx
    mov di, dx
    push ds
    pop es
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    call save_current_dir
    mov al, bl
    add al, 'A' - 1
    test bl, bl
    jnz .have_drive
    mov al, [current_drive_char]
.have_drive:
    call fs_change_drive_letter
    jc .no_drive

    xor ax, ax
    xor dx, dx
    call fs_read_buf
    jc .no_drive

    mov word [es:di + 1], 0x0007
    mov byte [es:di + 3], 0
    cmp byte [current_drive_char], 'C'
    jb .removable_disk
    mov word [es:di + 1], 0x0105
.removable_disk:
    mov ax, [SecsPerTrack]
    mul word [Sides]
    xchg ax, cx
    mov ax, [disk_buffer + 0x13]
    xor dx, dx
    test ax, ax
    jnz .div_cyls
    mov ax, [disk_buffer + 0x20]
    mov dx, [disk_buffer + 0x22]
.div_cyls:
    cmp dx, cx
    jb .do_div
    mov ax, 0xFFFF
    jmp .store_cyls
.do_div:
    div cx
.store_cyls:
    mov [es:di + 4], ax
    mov byte [es:di + 6], 0
    add di, 7
    mov si, disk_buffer + 0x0B
    mov cx, 31
    cld
    rep movsb
    call restore_current_dir
    pop dx
    pop di
    pop si
    pop es
    jmp .leave_ok

.no_drive:
    call restore_current_dir
    pop dx
    pop di
    pop si
    pop es
    mov ax, 0x000F
    jmp .fail

.current_drive:
    push ds
    push bx
    mov bx, KERNEL_DATA_SEG
    mov ds, bx
    mov al, [current_drive_char]
    sub al, 'A'
    pop bx
    pop ds
    ret

.resolve_drive:
    push ds
    push si
    push cx
    mov si, KERNEL_DATA_SEG
    mov ds, si
    mov al, bl
    test al, al
    jnz .rd_letter
    mov al, [current_drive_char]
    jmp .rd_check
.rd_letter:
    cmp al, 26
    ja .rd_bad
    add al, 'A' - 1
.rd_check:
    mov si, drives_table
    xor cx, cx
    mov cl, [drive_count]
.rd_loop:
    jcxz .rd_bad
    cmp [si], al
    je .rd_ok
    add si, 3
    dec cx
    jmp .rd_loop
.rd_ok:
    pop cx
    pop si
    pop ds
    clc
    ret
.rd_bad:
    pop cx
    pop si
    pop ds
    stc
    ret
