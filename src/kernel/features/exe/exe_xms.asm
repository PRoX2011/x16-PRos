; ==================================================================
; x16-PRos - XMS swap loader for large MZ EXE programs
; Copyright (C) 2025 PRoX2011
; ==================================================================

; When MZ EXE exceeds conventional memory above EXE_LOAD_SEG (< 541KiB)
; and XMS.PLE is active the kernel swaps its own low-RAM
; region (0x00A00..0x17FFF) into XMS block while the EXE is running.

XSWAP_STUB_SEG         equ 0x0060                                ; resident swap trampoline segment (1 KiB)
XSWAP_STUB_SP          equ 0x0400                                ; top of trampoline stack
XSWAP_LOW_SEG          equ 0x00A0                                ; start of swapped low-RAM region
XSWAP_HIGH_SEG         equ 0x1800                                ; first unswapped segment
XSWAP_LOW_BYTES_LO     equ 0x7600                                ; swapped region size low (93.5 KiB)
XSWAP_LOW_BYTES_HI     equ 0x0001                                ; swapped region size high
XSWAP_EMB_KB           equ 192                                   ; EMB size: 96 KiB kernel + 96 KiB prog low
XSWAP_EMB_PROG_LO      equ 0x8000                                ; PROG_LOW offset low inside EMB
XSWAP_EMB_PROG_HI      equ 0x0001                                ; PROG_LOW offset high inside EMB

XSWAP_ENV_SEG          equ XSWAP_LOW_SEG + 1                     ; 0x00A1 (env block)
XSWAP_PSP_SEG          equ XSWAP_ENV_SEG + DOSMEM_ENV_PARAS + 1  ; 0x00E2 (PSP)
XSWAP_LOAD_SEG         equ XSWAP_PSP_SEG + 0x10                  ; 0x00F2 (EXE image base)

XSWAP_LOW_IMG_PARAS    equ XSWAP_HIGH_SEG - XSWAP_LOAD_SEG
XSWAP_LOW_IMG_BYTES_LO equ 0x70E0                                ; = 94 KiB
XSWAP_LOW_IMG_BYTES_HI equ 0x0001

XSWAP_STAGE_BASE       equ XSWAP_HIGH_SEG
XSWAP_STAGE_ENV        equ XSWAP_STAGE_BASE + (XSWAP_ENV_SEG - XSWAP_LOW_SEG)
XSWAP_STAGE_PSP        equ XSWAP_STAGE_BASE + (XSWAP_PSP_SEG - XSWAP_LOW_SEG)
XSWAP_STAGE_LOAD       equ XSWAP_STAGE_BASE + (XSWAP_LOAD_SEG - XSWAP_LOW_SEG)

XSWAP_REL_CHUNK        equ 16

%define XSTUB(lbl) ((lbl) - xswap_stub_start)

; =======================================================================
; EXE_XMS_EXECUTE - Load and run a large top-level MZ EXE by swapping the
;                   kernel low-memory region into XMS while it executes.
; IN : DX:BX = file size, CX = first cluster (from fs_get_file_size)
;      [exe_name_ptr] = filename pointer, stack top holds saved AX
;      DS = ES = KERNEL_DATA_SEG
; OUT: Does not return on success (exits via dos_terminate.com_teardown)
;      CF = 1 on error (prints message)
; =======================================================================
exe_xms_execute:
    pop ax

    mov [xswap_stream + FSS_SIZE], bx
    mov [xswap_stream + FSS_SIZE + 2], dx
    mov word [xswap_stream + FSS_POS], 0
    mov word [xswap_stream + FSS_POS + 2], 0
    mov [xswap_stream + FSS_FIRST], cx
    mov word [xswap_stream + FSS_CCLUS], 0
    mov word [xswap_stream + FSS_CIDX], 0
    mov word [xswap_handle], 0

    ; is XMS installed?
    mov ax, 0x4300
    int 0x2F
    cmp al, 0x80
    jne .no_mem
    push es
    mov ax, 0x4310
    int 0x2F
    mov [xswap_xms_off], bx
    mov [xswap_xms_seg], es
    pop es

    mov si, xswap_stream
    mov bx, 32
    mov cx, xswap_mz_hdr
    mov dx, ds
    call fs_stream_read_desc
    cmp ax, 28
    jb .bad_sig

    mov ax, [xswap_mz_hdr + MZ_SIGNATURE]
    cmp ax, 0x5A4D
    je .sig_ok
    cmp ax, 0x4D5A
    jne .bad_sig
.sig_ok:
    cmp word [xswap_mz_hdr + MZ_OVERLAY_NUM], 0
    jne .bad_sig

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
    jz .mz_sized
    cmp ax, 0x0800
    jae .mz_sized
    mov bx, 512
    mul bx
    mov bx, [xswap_mz_hdr + MZ_LAST_PAGE_BYTES]
    and bx, 0x01FF
    jz .whole_pages
    sub ax, 512
    sbb dx, 0
    add ax, bx
    adc dx, 0
.whole_pages:
    cmp dx, [xswap_hdr_hi]
    jb .mz_sized
    ja .chk_upper
    cmp ax, [xswap_hdr_lo]
    jbe .mz_sized
.chk_upper:
    cmp dx, [xswap_mz_hi]
    ja .mz_sized
    jb .use_mz
    cmp ax, [xswap_mz_lo]
    jae .mz_sized
.use_mz:
    mov [xswap_mz_lo], ax
    mov [xswap_mz_hi], dx

.mz_sized:
    mov ax, [xswap_mz_lo]
    mov dx, [xswap_mz_hi]
    sub ax, [xswap_hdr_lo]
    sbb dx, [xswap_hdr_hi]
    jb .bad_sig
    mov [xswap_img_lo], ax
    mov [xswap_img_hi], dx
    or ax, dx
    jz .bad_sig

    mov ax, [xswap_img_lo]
    mov dx, [xswap_img_hi]
    add ax, 15
    adc dx, 0
    cmp dx, 0x0010
    jae .no_mem
    mov cl, 4
    shr ax, cl
    mov cl, 12
    shl dx, cl
    or ax, dx
    add ax, [xswap_mz_hdr + MZ_MIN_ALLOC]
    jc .no_mem
    mov bx, [dosmem_top_seg]
    sub bx, XSWAP_LOAD_SEG
    jbe .no_mem
    cmp ax, bx
    ja .no_mem

    mov ah, 0x09
    mov dx, XSWAP_EMB_KB
    call far [xswap_xms_off]
    test ax, ax
    jz .no_mem
    mov [xswap_handle], dx

    push es
    mov ax, XSWAP_STAGE_BASE
    mov es, ax
    xor di, di
    mov cx, (XSWAP_LOAD_SEG - XSWAP_LOW_SEG) * 8
    xor ax, ax
    cld
    rep stosw
    pop es

    mov ax, [dosmem_top_seg]
    mov [exe_mem_top], ax
    mov word [exe_parent_psp], 0
    mov word [dosmem_env_seg], XSWAP_STAGE_ENV
    mov ax, XSWAP_STAGE_PSP
    mov si, [param_list]
    call exe_build_psp
    mov word [dosmem_env_seg], DOSMEM_ENV_SEG

    push es
    mov ax, XSWAP_STAGE_PSP
    mov es, ax
    mov word [es:0x2C], XSWAP_ENV_SEG
    mov word [es:0x36], XSWAP_PSP_SEG
    pop es

    mov ax, [xswap_img_lo]
    mov dx, [xswap_img_hi]
    cmp dx, XSWAP_LOW_IMG_BYTES_HI
    ja .clamp_low
    jb .have_low
    cmp ax, XSWAP_LOW_IMG_BYTES_LO
    jbe .have_low
.clamp_low:
    mov ax, XSWAP_LOW_IMG_BYTES_LO
    mov dx, XSWAP_LOW_IMG_BYTES_HI
.have_low:
    mov [xswap_low_lo], ax
    mov [xswap_low_hi], dx

    mov ax, [xswap_img_lo]
    mov dx, [xswap_img_hi]
    sub ax, [xswap_low_lo]
    sbb dx, [xswap_low_hi]
    mov [xswap_high_lo], ax
    mov [xswap_high_hi], dx

    mov ax, [xswap_hdr_lo]
    mov dx, [xswap_hdr_hi]
    call xswap_stream_seek
    mov ax, [xswap_low_lo]
    mov dx, [xswap_low_hi]
    mov bx, XSWAP_STAGE_LOAD
    call xswap_stream_read_far
    jc .read_fail

    mov byte [xswap_rel_pass], 0
    call xswap_apply_relocs
    jc .read_fail

    mov word [xswap_emm + 0], XSWAP_LOW_BYTES_LO
    mov word [xswap_emm + 2], XSWAP_LOW_BYTES_HI
    mov word [xswap_emm + 4], 0
    mov word [xswap_emm + 6], 0
    mov word [xswap_emm + 8], XSWAP_STAGE_BASE
    mov ax, [xswap_handle]
    mov [xswap_emm + 10], ax
    mov word [xswap_emm + 12], XSWAP_EMB_PROG_LO
    mov word [xswap_emm + 14], XSWAP_EMB_PROG_HI
    mov si, xswap_emm
    mov ah, 0x0B
    call far [xswap_xms_off]
    test ax, ax
    jz .free_no_mem

    mov ax, [xswap_high_lo]
    or ax, [xswap_high_hi]
    jz .high_done

    mov ax, [xswap_hdr_lo]
    mov dx, [xswap_hdr_hi]
    add ax, [xswap_low_lo]
    adc dx, [xswap_low_hi]
    call xswap_stream_seek

    mov ax, [xswap_high_lo]
    mov dx, [xswap_high_hi]
    mov bx, XSWAP_HIGH_SEG
    call xswap_stream_read_far
    jc .read_fail

    mov byte [xswap_rel_pass], 1
    call xswap_apply_relocs
    jc .read_fail

.high_done:
    call exec_restore_dir

    mov word [dosmem_prog_paras], 0
    mov word [dosmem_prog_base], EXE_PSP_SEG
    mov [com_stack_save], sp
    mov [com_ss_save], ss
    mov byte [com_active], 1

    call api_dos_init
    call mouse_dos_begin

    mov word [dos_current_psp], XSWAP_PSP_SEG
    mov word [dta_segment], XSWAP_PSP_SEG
    mov word [dta_offset], 0x0080

    mov ax, 0x0003
    int 0x10

    push es
    mov ax, XSWAP_STUB_SEG
    mov es, ax
    mov si, xswap_stub_start
    xor di, di
    mov cx, xswap_stub_end - xswap_stub_start
    cld
    rep movsb

    mov ax, [xswap_xms_off]
    mov [es:XSTUB(stub_xms_off)], ax
    mov ax, [xswap_xms_seg]
    mov [es:XSTUB(stub_xms_seg)], ax
    mov ax, [xswap_handle]
    mov [es:XSTUB(stub_handle)], ax

    mov ax, [xswap_mz_hdr + MZ_INIT_SS]
    add ax, XSWAP_LOAD_SEG
    mov [es:XSTUB(stub_init_ss)], ax
    mov ax, [xswap_mz_hdr + MZ_INIT_SP]
    mov [es:XSTUB(stub_init_sp)], ax
    mov ax, [xswap_mz_hdr + MZ_INIT_IP]
    mov [es:XSTUB(stub_init_ip)], ax
    mov ax, [xswap_mz_hdr + MZ_INIT_CS]
    add ax, XSWAP_LOAD_SEG
    mov [es:XSTUB(stub_init_cs)], ax
    mov word [es:XSTUB(stub_psp)], XSWAP_PSP_SEG

    mov word [es:XSTUB(stub_teardown_off)], dos_terminate.com_teardown
    mov word [es:XSTUB(stub_teardown_seg)], KERNEL_DATA_SEG

    push ds
    xor ax, ax
    mov ds, ax
    cli
    mov ax, [0x21 * 4]
    mov [es:XSTUB(stub_orig_int21)], ax
    mov ax, [0x21 * 4 + 2]
    mov [es:XSTUB(stub_orig_int21) + 2], ax
    mov ax, [0x33 * 4]
    mov [es:XSTUB(stub_orig_int33)], ax
    mov ax, [0x33 * 4 + 2]
    mov [es:XSTUB(stub_orig_int33) + 2], ax

    mov word [0x20 * 4], XSTUB(stub_int20)
    mov word [0x20 * 4 + 2], XSWAP_STUB_SEG
    mov word [0x21 * 4], XSTUB(stub_int21)
    mov word [0x21 * 4 + 2], XSWAP_STUB_SEG
    mov word [0x33 * 4], XSTUB(stub_int33)
    mov word [0x33 * 4 + 2], XSWAP_STUB_SEG
    pop ds
    pop es

    jmp XSWAP_STUB_SEG:0x0000

.free_no_mem:
    call xswap_free_emb
.no_mem:
    jmp exe_execute.too_big

.bad_sig:
    call xswap_free_emb
    jmp exe_execute.bad_sig

.read_fail:
    call xswap_free_emb
    mov si, exe_load_failed_msg
    call print_string_red
    call print_newline
    stc
    ret

xswap_free_emb:
    mov dx, [xswap_handle]
    test dx, dx
    jz .done
    mov word [xswap_handle], 0
    mov ah, 0x0A
    call far [xswap_xms_off]
.done:
    ret

xswap_stream_seek:
    mov [xswap_stream + FSS_POS], ax
    mov [xswap_stream + FSS_POS + 2], dx
    mov word [xswap_stream + FSS_CCLUS], 0
    mov word [xswap_stream + FSS_CIDX], 0
    ret

; =======================================================================
; XSWAP_STREAM_READ_FAR - Read DX:AX bytes from xswap_stream into BX:0000
; IN : DX:AX = byte count
;      BX = destination segment
; OUT: CF = 1 on short read / disk error
; =======================================================================
xswap_stream_read_far:
    push si
    mov [xswap_rem_lo], ax
    mov [xswap_rem_hi], dx
    mov [xswap_dst_seg], bx

.chunk:
    mov ax, [xswap_rem_lo]
    mov dx, [xswap_rem_hi]
    mov bx, ax
    or bx, dx
    jz .ok

    mov bx, 0x8000
    test dx, dx
    jnz .do_read
    cmp ax, bx
    jae .do_read
    mov bx, ax
.do_read:
    push bx
    mov si, xswap_stream
    xor cx, cx
    mov dx, [xswap_dst_seg]
    call fs_stream_read_desc
    pop bx
    cmp ax, bx
    jne .fail

    sub [xswap_rem_lo], bx
    sbb word [xswap_rem_hi], 0
    add word [xswap_dst_seg], 0x0800
    jmp .chunk

.ok:
    pop si
    clc
    ret

.fail:
    pop si
    stc
    ret

; =======================================================================
; XSWAP_APPLY_RELOCS - Stream MZ relocation table and patch one region
; IN : [xswap_rel_pass] = 0 for LOW (staged at XSWAP_STAGE_LOAD),
;                         1 for HIGH (at XSWAP_LOAD_SEG)
; OUT: CF = 1 on read error
; =======================================================================
xswap_apply_relocs:
    push es
    push si
    push di

    mov ax, [xswap_mz_hdr + MZ_RELOC_COUNT]
    test ax, ax
    jz .ok
    mov [xswap_rel_left], ax

    mov ax, [xswap_mz_hdr + MZ_RELOC_TABLE_OFF]
    xor dx, dx
    call xswap_stream_seek

.batch:
    mov cx, [xswap_rel_left]
    test cx, cx
    jz .ok
    cmp cx, XSWAP_REL_CHUNK
    jbe .batch_sized
    mov cx, XSWAP_REL_CHUNK
.batch_sized:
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
.entry:
    mov bx, [si]
    mov dx, [si + 2]
    add si, 4

    mov ax, bx
    mov cl, 4
    shr ax, cl
    add ax, dx
    and bx, 0x000F

    cmp byte [xswap_rel_pass], 0
    jne .pass_high
    cmp ax, XSWAP_LOW_IMG_PARAS
    jae .next_entry
    add ax, XSWAP_STAGE_LOAD
    jmp .patch
.pass_high:
    cmp ax, XSWAP_LOW_IMG_PARAS
    jb .next_entry
    add ax, XSWAP_LOAD_SEG
.patch:
    mov es, ax
    add word [es:bx], XSWAP_LOAD_SEG

.next_entry:
    dec di
    jnz .entry

    mov ax, [xswap_rel_cnt]
    sub [xswap_rel_left], ax
    jmp .batch

.ok:
    pop di
    pop si
    pop es
    clc
    ret

.fail:
    pop di
    pop si
    pop es
    stc
    ret

; =======================================================================
; XMS Swap Trampoline
; =======================================================================
xswap_stub_start:

stub_launch:
    cli
    mov ax, cs
    mov ss, ax
    mov sp, XSWAP_STUB_SP
    mov ds, ax

    call stub_swap_kernel_out
    call stub_swap_prog_in

    mov ss, [XSTUB(stub_init_ss)]
    mov sp, [XSTUB(stub_init_sp)]
    mov ax, [XSTUB(stub_psp)]
    mov ds, ax
    mov es, ax
    xor ax, ax
    xor bx, bx
    xor cx, cx
    xor dx, dx
    xor si, si
    xor di, di
    xor bp, bp
    sti
    jmp far [cs:XSTUB(stub_init_ip)]

stub_int20:
    cli
    mov ax, cs
    mov ss, ax
    mov sp, XSWAP_STUB_SP
    mov ds, ax
    cld

    call stub_swap_kernel_in
    mov ah, 0x0A
    mov dx, [XSTUB(stub_handle)]
    call far [XSTUB(stub_xms_off)]
    cli
    jmp far [XSTUB(stub_teardown_off)]

stub_int21:
    cmp ah, 0x00
    je stub_int20
    cmp ah, 0x4C
    je stub_int20
    push ax
    mov ax, [cs:XSTUB(stub_orig_int21)]
    mov [cs:XSTUB(stub_target_off)], ax
    mov ax, [cs:XSTUB(stub_orig_int21) + 2]
    mov [cs:XSTUB(stub_target_seg)], ax
    pop ax
    jmp short stub_call_kernel

stub_int33:
    push ax
    mov ax, [cs:XSTUB(stub_orig_int33)]
    mov [cs:XSTUB(stub_target_off)], ax
    mov ax, [cs:XSTUB(stub_orig_int33) + 2]
    mov [cs:XSTUB(stub_target_seg)], ax
    pop ax

stub_call_kernel:
    cli
    mov [cs:XSTUB(stub_ax)], ax
    mov [cs:XSTUB(stub_bx)], bx
    mov [cs:XSTUB(stub_cx)], cx
    mov [cs:XSTUB(stub_dx)], dx
    mov [cs:XSTUB(stub_si)], si
    mov [cs:XSTUB(stub_di)], di
    mov [cs:XSTUB(stub_bp)], bp
    mov [cs:XSTUB(stub_ds)], ds
    mov [cs:XSTUB(stub_es)], es
    mov [cs:XSTUB(stub_caller_ss)], ss
    mov [cs:XSTUB(stub_caller_sp)], sp

    mov ax, cs
    mov ss, ax
    mov sp, XSWAP_STUB_SP
    mov ds, ax
    cld

    call stub_swap_prog_out
    call stub_swap_kernel_in

    mov ax, [cs:XSTUB(stub_ax)]
    mov bx, [cs:XSTUB(stub_bx)]
    mov cx, [cs:XSTUB(stub_cx)]
    mov dx, [cs:XSTUB(stub_dx)]
    mov si, [cs:XSTUB(stub_si)]
    mov di, [cs:XSTUB(stub_di)]
    mov bp, [cs:XSTUB(stub_bp)]
    mov es, [cs:XSTUB(stub_es)]
    mov ds, [cs:XSTUB(stub_ds)]
    pushf
    call far [cs:XSTUB(stub_target_off)]

    pushf
    pop word [cs:XSTUB(stub_ret_flags)]
    cli
    mov [cs:XSTUB(stub_ax)], ax
    mov [cs:XSTUB(stub_bx)], bx
    mov [cs:XSTUB(stub_cx)], cx
    mov [cs:XSTUB(stub_dx)], dx
    mov [cs:XSTUB(stub_si)], si
    mov [cs:XSTUB(stub_di)], di
    mov [cs:XSTUB(stub_bp)], bp
    mov [cs:XSTUB(stub_ds)], ds
    mov [cs:XSTUB(stub_es)], es

    mov ax, cs
    mov ds, ax
    cld

    call stub_swap_kernel_out
    call stub_swap_prog_in

    mov ss, [cs:XSTUB(stub_caller_ss)]
    mov sp, [cs:XSTUB(stub_caller_sp)]
    mov bp, sp
    mov ax, [cs:XSTUB(stub_ret_flags)]
    and ax, 0x08D5
    and word [ss:bp + 4], 0xF72A
    or [ss:bp + 4], ax

    mov ax, [cs:XSTUB(stub_ax)]
    mov bx, [cs:XSTUB(stub_bx)]
    mov cx, [cs:XSTUB(stub_cx)]
    mov dx, [cs:XSTUB(stub_dx)]
    mov si, [cs:XSTUB(stub_si)]
    mov di, [cs:XSTUB(stub_di)]
    mov bp, [cs:XSTUB(stub_bp)]
    mov es, [cs:XSTUB(stub_es)]
    mov ds, [cs:XSTUB(stub_ds)]
    iret

stub_swap_kernel_out:
    xor ax, ax
    xor bx, bx
    mov cx, XSWAP_LOW_SEG
    mov dx, [XSTUB(stub_handle)]
    xor si, si
    xor di, di
    jmp short stub_move_xms

stub_swap_kernel_in:
    mov ax, [XSTUB(stub_handle)]
    xor bx, bx
    xor cx, cx
    xor dx, dx
    xor si, si
    mov di, XSWAP_LOW_SEG
    jmp short stub_move_xms

stub_swap_prog_out:
    xor ax, ax
    xor bx, bx
    mov cx, XSWAP_LOW_SEG
    mov dx, [XSTUB(stub_handle)]
    mov si, XSWAP_EMB_PROG_LO
    mov di, XSWAP_EMB_PROG_HI
    jmp short stub_move_xms

stub_swap_prog_in:
    mov ax, [XSTUB(stub_handle)]
    mov bx, XSWAP_EMB_PROG_LO
    mov cx, XSWAP_EMB_PROG_HI
    xor dx, dx
    xor si, si
    mov di, XSWAP_LOW_SEG

stub_move_xms:
    mov word [XSTUB(stub_emm) + 0], XSWAP_LOW_BYTES_LO
    mov word [XSTUB(stub_emm) + 2], XSWAP_LOW_BYTES_HI
    mov [XSTUB(stub_emm) + 4], ax
    mov [XSTUB(stub_emm) + 6], bx
    mov [XSTUB(stub_emm) + 8], cx
    mov [XSTUB(stub_emm) + 10], dx
    mov [XSTUB(stub_emm) + 12], si
    mov [XSTUB(stub_emm) + 14], di
    mov si, XSTUB(stub_emm)
    mov ah, 0x0B
    call far [XSTUB(stub_xms_off)]
    cli
    ret

stub_xms_off      dw 0
stub_xms_seg      dw 0
stub_handle       dw 0
stub_init_ip      dw 0
stub_init_cs      dw 0
stub_init_ss      dw 0
stub_init_sp      dw 0
stub_psp          dw 0
stub_teardown_off dw 0
stub_teardown_seg dw 0
stub_orig_int21   dd 0
stub_orig_int33   dd 0
stub_target_off   dw 0
stub_target_seg   dw 0
stub_caller_ss    dw 0
stub_caller_sp    dw 0
stub_ret_flags    dw 0
stub_ax           dw 0
stub_bx           dw 0
stub_cx           dw 0
stub_dx           dw 0
stub_si           dw 0
stub_di           dw 0
stub_bp           dw 0
stub_ds           dw 0
stub_es           dw 0
stub_emm          times 16 db 0

xswap_stub_end:

xswap_xms_off     dw 0
xswap_xms_seg     dw 0
xswap_handle      dw 0
xswap_stream      times FSS_ENT db 0
xswap_mz_hdr      times 32 db 0
xswap_hdr_lo      dw 0
xswap_hdr_hi      dw 0
xswap_mz_lo       dw 0
xswap_mz_hi       dw 0
xswap_img_lo      dw 0
xswap_img_hi      dw 0
xswap_low_lo      dw 0
xswap_low_hi      dw 0
xswap_high_lo     dw 0
xswap_high_hi     dw 0
xswap_rem_lo      dw 0
xswap_rem_hi      dw 0
xswap_dst_seg     dw 0
xswap_rel_left    dw 0
xswap_rel_cnt     dw 0
xswap_rel_pass    db 0
xswap_relbuf      times (XSWAP_REL_CHUNK * 4) db 0
xswap_emm         times 16 db 0
