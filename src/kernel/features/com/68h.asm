com_68h:
    push bp
    mov bp, sp
    push si
    push ds

    cmp bx, DOSF_FIRST
    jb .ok

    mov ax, KERNEL_DATA_SEG
    mov ds, ax

    call dosfile_slot
    jc .bad_handle

    call dosfile_flush_slot
    jc .write_err
    call dosvars_sync_sft

.ok:
    xor ax, ax
    and word [bp+6], 0xFFFE
    pop ds
    pop si
    pop bp
    iret

.bad_handle:
    mov ax, 0x0006
    jmp .err
.write_err:
    mov ax, 0x001D
.err:
    or word [bp+6], 1
    pop ds
    pop si
    pop bp
    iret
