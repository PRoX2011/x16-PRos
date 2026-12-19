com_4Bh:
    push es
    push ds
    push bp
    push di
    push si
    push dx
    push cx
    push bx
    push ax
    mov bp, sp

    mov [cs:.caller_ss], ss
    mov [cs:.caller_sp], bp

    mov [cs:.subfn], al
    cmp al, 0x00
    je .subfn_ok
    cmp al, 0x03
    jne .unsupported
.subfn_ok:

    mov [cs:com_exec_blk_seg], es
    mov [cs:com_exec_blk_off], bx

    cmp byte [cs:dos_stack_busy], 0
    jne .stack_ready
    cli
    mov ss, [cs:com_ss_save]
    mov sp, [cs:com_stack_save]
    sub sp, 0x20
    sti
.stack_ready:

    call com_copy_path_from_caller

    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax

    cmp byte [cs:.subfn], 0x03
    je .load_overlay

    call com_exec_tail
    call com_exec_path
    jc .fail
    mov [.name], si

    mov ax, si
    call fs_get_file_size
    jc .fail
    add bx, 15
    adc dx, 0
    cmp dx, 0x1000
    jae .no_mem
    mov cl, 4
    shr bx, cl
    mov ax, dx
    mov cl, 12
    shl ax, cl
    or bx, ax
    add bx, 0x10
    jc .no_mem
    mov [.need], bx

    call com_exec_env_size
    call dosmem_alloc
    jc .no_mem
    mov [.env], ax
    mov bx, 0xFFFF
    call dosmem_alloc
    cmp bx, [.need]
    jb .no_mem_env
    call dosmem_alloc
    jc .no_mem_env

    mov [exe_psp_seg], ax
    add bx, ax
    mov [exe_mem_end], bx
    add ax, 0x10
    mov [exe_load_seg], ax
    mov ax, [.env]
    mov [dosmem_env_seg], ax

    mov bx, [exe_psp_seg]
    call dosmem_set_owner
    mov ax, bx
    call dosmem_set_owner

    mov ax, [dos_current_psp]
    mov [exe_parent_psp], ax
    push es
    mov es, ax
    mov ax, [cs:.caller_sp]
    mov [es:0x2E], ax
    mov ax, [cs:.caller_ss]
    mov [es:0x30], ax
    pop es

    mov byte [exe_nested], 1
    mov ax, [.name]
    call exe_execute

    push es
    mov es, [exe_parent_psp]
    mov word [es:0x30], 0
    pop es
    mov byte [exe_nested], 0
    mov word [exe_src_env_seg], 0
    mov ax, [exe_psp_seg]
    call dosmem_free
    mov word [exe_psp_seg], EXE_PSP_SEG
    mov word [exe_load_seg], EXE_LOAD_SEG
    mov word [dosmem_env_seg], DOSMEM_ENV_SEG
    mov ax, [.env]
    call dosmem_free
    jmp .fail

.load_overlay:
    push es
    mov es, [cs:com_exec_blk_seg]
    mov bx, [cs:com_exec_blk_off]
    mov ax, [es:bx]
    mov [.ovl_load], ax
    mov ax, [es:bx + 2]
    mov [.ovl_reloc], ax
    pop es

    call com_exec_path
    jc .fail
    mov ax, si
    call fs_get_file_size
    jc .fail

    mov [xswap_stream + FSS_SIZE], bx
    mov [xswap_stream + FSS_SIZE + 2], dx
    mov word [xswap_stream + FSS_POS], 0
    mov word [xswap_stream + FSS_POS + 2], 0
    mov [xswap_stream + FSS_FIRST], cx
    mov word [xswap_stream + FSS_CCLUS], 0
    mov word [xswap_stream + FSS_CIDX], 0

    mov si, xswap_stream
    mov bx, 32
    mov cx, xswap_mz_hdr
    mov dx, ds
    call fs_stream_read_desc
    cmp ax, 28
    jb .ovl_raw

    mov ax, [xswap_mz_hdr + MZ_SIGNATURE]
    cmp ax, 0x5A4D
    je .ovl_mz
    cmp ax, 0x4D5A
    jne .ovl_raw

.ovl_mz:
    mov ax, [xswap_mz_hdr + MZ_HEADER_PARAS]
    mov bx, 16
    mul bx
    mov [xswap_hdr_lo], ax
    mov [xswap_hdr_hi], dx

    mov ax, [xswap_stream + FSS_SIZE]
    mov dx, [xswap_stream + FSS_SIZE + 2]
    mov [xswap_mz_lo], ax
    mov [xswap_mz_hi], dx

    mov ax, [xswap_mz_hdr + MZ_PAGE_COUNT]
    test ax, ax
    jz .ovl_mz_sized
    cmp ax, 0x0800
    jae .ovl_mz_sized
    mov bx, 512
    mul bx
    mov bx, [xswap_mz_hdr + MZ_LAST_PAGE_BYTES]
    and bx, 0x01FF
    jz .ovl_whole
    sub ax, 512
    sbb dx, 0
    add ax, bx
    adc dx, 0
.ovl_whole:
    cmp dx, [xswap_hdr_hi]
    jb .ovl_mz_sized
    ja .ovl_chk_hi
    cmp ax, [xswap_hdr_lo]
    jbe .ovl_mz_sized
.ovl_chk_hi:
    cmp dx, [xswap_mz_hi]
    ja .ovl_mz_sized
    jb .ovl_use_mz
    cmp ax, [xswap_mz_lo]
    jae .ovl_mz_sized
.ovl_use_mz:
    mov [xswap_mz_lo], ax
    mov [xswap_mz_hi], dx

.ovl_mz_sized:
    mov ax, [xswap_mz_lo]
    mov dx, [xswap_mz_hi]
    sub ax, [xswap_hdr_lo]
    sbb dx, [xswap_hdr_hi]
    jb .bad_fmt
    mov [xswap_img_lo], ax
    mov [xswap_img_hi], dx
    or ax, dx
    jz .bad_fmt

    mov ax, [xswap_hdr_lo]
    mov dx, [xswap_hdr_hi]
    call xswap_stream_seek
    mov ax, [xswap_img_lo]
    mov dx, [xswap_img_hi]
    mov bx, [.ovl_load]
    call xswap_stream_read_far
    jc .fail

    mov ax, [xswap_mz_hdr + MZ_RELOC_COUNT]
    test ax, ax
    jz .ovl_ok
    mov [xswap_rel_left], ax
    mov ax, [xswap_mz_hdr + MZ_RELOC_TABLE_OFF]
    xor dx, dx
    call xswap_stream_seek

.ovl_rel_batch:
    mov cx, [xswap_rel_left]
    test cx, cx
    jz .ovl_ok
    cmp cx, XSWAP_REL_CHUNK
    jbe .ovl_rel_sized
    mov cx, XSWAP_REL_CHUNK
.ovl_rel_sized:
    mov [xswap_rel_cnt], cx
    mov bx, cx
    shl bx, 1
    shl bx, 1
    push bx
    mov si, xswap_stream
    mov cx, xswap_relbuf
    mov dx, ds
    call fs_stream_read_desc
    pop bx
    cmp ax, bx
    jne .fail

    mov si, xswap_relbuf
    mov di, [xswap_rel_cnt]
.ovl_rel_ent:
    mov bx, [si]
    mov dx, [si + 2]
    add si, 4
    mov ax, bx
    mov cl, 4
    shr ax, cl
    add ax, dx
    add ax, [.ovl_load]
    and bx, 0x000F
    mov es, ax
    mov dx, [.ovl_reloc]
    add [es:bx], dx
    dec di
    jnz .ovl_rel_ent

    mov ax, [xswap_rel_cnt]
    sub [xswap_rel_left], ax
    jmp .ovl_rel_batch

.ovl_raw:
    xor ax, ax
    xor dx, dx
    call xswap_stream_seek
    mov ax, [xswap_stream + FSS_SIZE]
    mov dx, [xswap_stream + FSS_SIZE + 2]
    mov bx, [.ovl_load]
    call xswap_stream_read_far
    jc .fail

.ovl_ok:
    mov ax, ds
    mov es, ax
    call exec_restore_dir
    cli
    mov ss, [cs:.caller_ss]
    mov sp, [cs:.caller_sp]
    sti
    mov bp, sp
    and word [bp + 22], 0xFFFE
    jmp dos_frame_iret

.bad_fmt:
    mov ax, 0x000B
    jmp .error
.fail:
    mov ax, 0x0002
    jmp .error
.no_mem_env:
    mov ax, [.env]
    call dosmem_free
.no_mem:
    mov ax, 0x0008
    jmp .error
.unsupported:
    mov ax, 0x0001
.error:
    call exec_restore_dir
    cli
    mov ss, [cs:.caller_ss]
    mov sp, [cs:.caller_sp]
    sti
    mov bp, sp
    mov [cs:dos_last_error], ax
    mov [bp], ax
    or word [bp + 22], 1
    jmp dos_frame_iret

.name      dw 0
.need      dw 0
.env       dw 0
.caller_ss dw 0
.caller_sp dw 0
.ovl_load  dw 0
.ovl_reloc dw 0
.subfn     db 0

; ==================================================================
; COM_EXEC_ENV_SIZE - determine source environment segment and
;                     paragraphs needed for the child's environment
; IN : DS = KERNEL_DATA_SEG
; OUT: [exe_src_env_seg] = source env segment (0 if none)
;      [exe_src_env_len] = bytes to copy (including terminating double NUL)
;      BX = paragraphs to allocate for the child's environment
; ==================================================================
com_exec_env_size:
    push ax
    push cx
    push si
    push es

    mov word [exe_src_env_seg], 0
    mov word [exe_src_env_len], 0

    xor ax, ax
    mov es, [cs:com_exec_blk_seg]
    mov si, [cs:com_exec_blk_off]
    mov ax, [es:si]
    test ax, ax
    jnz .have_src
    mov es, [dos_current_psp]
    mov ax, [es:0x2C]
.have_src:
    test ax, ax
    jz .default_paras

    mov [exe_src_env_seg], ax
    mov es, ax
    xor si, si
    cmp byte [es:0], 0
    jne .scan_env
    mov cx, 2
    jmp .got_len

.scan_env:
    mov cx, 4096
.scan_loop:
    mov al, [es:si]
    inc si
    test al, al
    jnz .scan_next
    cmp byte [es:si], 0
    jne .scan_next
    inc si
    jmp .scan_done
.scan_next:
    loop .scan_loop
.scan_done:
    mov cx, si

.got_len:
    mov [exe_src_env_len], cx
    mov bx, cx
    add bx, 2 + 128 + 15
    mov cl, 4
    shr bx, cl
    cmp bx, DOSMEM_ENV_PARAS
    jae .done
.default_paras:
    mov bx, DOSMEM_ENV_PARAS
.done:
    pop es
    pop si
    pop cx
    pop ax
    ret

; ==================================================================
; DOS_FRAME_IRET - leave INT 21h through a DOS register frame
; IN : SS:SP = AX, BX, CX, DX, SI, DI, BP, DS, ES, IP, CS, FLAGS
; ==================================================================
dos_frame_iret:
    pop ax
    pop bx
    pop cx
    pop dx
    pop si
    pop di
    pop bp
    pop ds
    pop es
    iret

; ==================================================================
; EXEC_RESTORE_DIR - return to the caller's directory once a child
;                    named by a path has been loaded
; IN : DS = KERNEL_DATA_SEG
; ==================================================================
exec_restore_dir:
    cmp byte [cs:exec_dir_split], 0
    je .done
    mov byte [cs:exec_dir_split], 0
    call path_restore
.done:
    ret

exec_dir_split   db 0

com_exec_blk_seg dw 0
com_exec_blk_off dw 0

com_exec_tail:
    pusha
    push es

    mov byte [com_exec_args], 0
    mov word [param_list], com_exec_args
    mov word [exe_tail_seg], 0

    mov ax, [cs:com_exec_blk_seg]
    test ax, ax
    jz .done

    mov es, ax
    mov bx, [cs:com_exec_blk_off]
    mov ax, [es:bx + 4]
    mov si, [es:bx + 2]
    test ax, ax
    jz .done

    mov [exe_tail_seg], ax
    mov [exe_tail_off], si

.done:
    pop es
    popa
    ret

; ==================================================================
; COM_EXEC_PATH - switch to the drive and directory the caller's path
;                 names and reduce it to a bare file name
; IN : com_path_buffer = the caller's path
;      DS = KERNEL_DATA_SEG
; OUT: SI = the bare name, the named directory is current until
;      exec_restore_dir
;      CF = 1 if the drive or a directory along the way is unknown
; ==================================================================
com_exec_path:
    call path_split
    jc .bad
    mov byte [cs:exec_dir_split], 1
    clc
    ret
.bad:
    stc
    ret

com_exec_args db 0
