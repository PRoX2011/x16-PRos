; ==================================================================
; x16-PRos -- XMS. Extended memory driver
; Copyright (C) 2026 PRoX2011
;
; Usage: xms < ON | OFF >
;
; Made by PRoX-dev
; ==================================================================

%include "ple.inc"

PLE_HEADER start, "XMS extended memory driver", "PRoX-dev", PLE_FLAG_NO_WAIT ;, PLE_FLAG_NO_SPLASH
PLE_LOGO   "logo/xms.raw"

XMS_MAX_ADDR_END equ 0xFFF00000
XMS_HMA_KB       equ 64
XMS_EMB_BASE_KB  equ 1024 + XMS_HMA_KB
XMS_COPY_CHUNK   equ 4096
PROBE_MAX_REGS   equ 8

XMSD_HANDLES     equ 64
XMSD_ENT         equ 16
XE_FLAGS         equ 0
XE_LOCKS         equ 1
XE_BASE          equ 4
XE_SIZE          equ 8
XE_UNUSED        equ 0
XE_FREE          equ 1
XE_USED          equ 2

XF_EDI           equ 0
XF_ESI           equ 4
XF_EBX           equ 16
XF_EDX           equ 20
XF_ECX           equ 24
XF_EAX           equ 28
XF_DS            equ 34

start:
    push cs
    pop ds
    cld
    mov [args], si
    mov [args + 2], es
    push cs
    pop es

    call xms_find

    mov di, word_load
    mov cx, 4
    call arg_is
    jc .load
    mov di, word_on
    mov cx, 2
    call arg_is
    jc .on
    mov di, word_off
    mov cx, 3
    call arg_is
    jc .off

    mov si, msg_usage
    mov ah, 0x01
    int 0x21
    retf

.load:
    cmp word [drv_seg], 0
    jne .quit
    call xms_install
    jnc .quit
    call show_error
.quit:
    retf

.on:
    cmp word [drv_seg], 0
    jne .on_saved
    call xms_install
    jc .error
.on_saved:
    mov si, cfg_on
    mov cx, cfg_on_len
    call save_cfg
    jc .cfg_error
    mov si, msg_enabled
    mov ah, 0x02
    int 0x21
    mov ah, 0x05
    int 0x21
    call show_memory
    retf

.off:
    cmp word [drv_seg], 0
    je .off_saved
    call xms_remove
    jc .error
.off_saved:
    mov si, cfg_off
    mov cx, cfg_off_len
    call save_cfg
    jc .cfg_error
    mov si, msg_disabled

.done:
    mov ah, 0x02
    int 0x21
    mov ah, 0x05
    int 0x21
    retf

.cfg_error:
    mov ax, msg_cfg_fail
    xor bx, bx
.error:
    call show_error
    retf

arg_is:
    pusha
    push es
    les si, [args]
    test si, si
    jz .no
.skip:
    cmp byte [es:si], ' '
    jne .cmp
    inc si
    jmp .skip
.cmp:
    mov al, [es:si]
    and al, 0xDF
    cmp al, [di]
    jne .no
    inc si
    inc di
    loop .cmp
    mov al, [es:si]
    test al, al
    jz .yes
    cmp al, ' '
    je .yes
.no:
    pop es
    popa
    clc
    ret
.yes:
    pop es
    popa
    stc
    ret

; ========================================================================
; xms_find -- Look for this driver among the installed XMS drivers
; OUT: [drv_seg] = its segment, 0 when it is not installed
; ========================================================================
xms_find:
    pusha
    push es
    mov word [drv_seg], 0
    mov ax, 0x4300
    int 0x2F
    cmp al, 0x80
    jne .done
    mov ax, 0x4310
    int 0x2F
    test bx, bx
    jnz .done
    mov si, sig_text
    mov di, xmsd_sig
    mov cx, sig_text_len
    repe cmpsb
    jne .done
    mov [drv_seg], es
    mov [xms_entry + 2], es
.done:
    pop es
    popa
    ret

; ========================================================================
; probe_add_region -- Record a usable EMB region
; IN:  EAX = base_kb
;      EDX = size_kb (> 0 of course)
; ========================================================================
probe_add_region:
    push eax
    push ebx
    push ecx
    push edx
    push si

    mov ebx, eax
    add ebx, edx
    shl ebx, 10
    dec ebx
    cmp ebx, [probe_max_addr]
    jbe .max_ok
    mov [probe_max_addr], ebx
.max_ok:
    add [probe_ext_kb], edx

    mov cx, [probe_count]
    test cx, cx
    jz .append
    mov si, probe_regs
.scan:
    mov ebx, [si]
    add ebx, [si + 4]
    cmp ebx, eax
    je .merge_right
    mov ebx, eax
    add ebx, edx
    cmp ebx, [si]
    je .merge_left
    add si, 8
    loop .scan

.append:
    mov cx, [probe_count]
    cmp cx, PROBE_MAX_REGS
    jae .done
    mov si, cx
    shl si, 3
    add si, probe_regs
    mov [si], eax
    mov [si + 4], edx
    inc word [probe_count]
    jmp .done

.merge_right:
    add [si + 4], edx
    jmp .done

.merge_left:
    mov [si], eax
    add [si + 4], edx

.done:
    pop si
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

; ========================================================================
; probe_ext_mem -- Detect usable extended memory via 0xE820, 0xE801, or 0x88
; OUT: CF = 0 on success (probe_regs / probe_ext_kb / probe_max_addr set)
;      CF = 1 if fewer than 64 KiB of extended memory were found
; ========================================================================
probe_ext_mem:
    pushad
    push es
    push ds
    pop es

    mov word [probe_count], 0
    mov dword [probe_ext_kb], 0
    mov dword [probe_max_addr], 0
    mov byte [probe_has_hma], 0

    ; --- Try INT 15h AX = 0xE820 ---
    xor ebx, ebx
.e820_loop:
    mov eax, 0x0000E820
    mov edx, 0x534D4150
    mov ecx, 24
    mov di, e820_buf
    mov dword [e820_buf + 20], 1
    int 0x15
    jc .e820_done
    cmp eax, 0x534D4150
    jne .e820_done
    cmp cl, 20
    jb .e820_next
    cmp cl, 24
    jb .e820_type
    test byte [e820_buf + 20], 1
    jz .e820_next
.e820_type:
    cmp dword [e820_buf + 16], 1
    jne .e820_next
    cmp dword [e820_buf + 4], 0
    jne .e820_next

    mov eax, [e820_buf]
    mov ecx, [e820_buf + 8]
    mov edx, [e820_buf + 12]
    test edx, edx
    jnz .e820_cap_end
    test ecx, ecx
    jz .e820_next
    add ecx, eax
    jc .e820_cap_end
    cmp ecx, XMS_MAX_ADDR_END
    jbe .e820_have_end
.e820_cap_end:
    mov ecx, XMS_MAX_ADDR_END
.e820_have_end:
    cmp eax, 0x00100000
    ja .e820_chk_emb
    cmp ecx, 0x00110000
    jb .e820_chk_emb
    mov byte [probe_has_hma], 1
.e820_chk_emb:
    cmp ecx, 0x00110000
    jbe .e820_next
    cmp eax, 0x00110000
    jae .e820_base_ok
    mov eax, 0x00110000
.e820_base_ok:
    add eax, 1023
    shr eax, 10
    shr ecx, 10
    cmp ecx, eax
    jbe .e820_next
    mov edx, ecx
    sub edx, eax
    call probe_add_region
.e820_next:
    test ebx, ebx
    jnz .e820_loop

.e820_done:
    cmp byte [probe_has_hma], 0
    je .try_e801
    add dword [probe_ext_kb], XMS_HMA_KB
    cmp dword [probe_max_addr], 0
    jne .ok
    mov dword [probe_max_addr], 0x0010FFFF
    jmp .ok

    ; --- Fallback (INT 15h AX = 0xE801) ---
.try_e801:
    mov word [probe_count], 0
    mov dword [probe_ext_kb], 0
    mov dword [probe_max_addr], 0
    mov byte [probe_has_hma], 0

    xor bx, bx
    xor cx, cx
    xor dx, dx
    mov ax, 0xE801
    int 0x15
    jc .try_88
    test ax, ax
    jnz .e801_have
    test bx, bx
    jnz .e801_have
    mov ax, cx
    mov bx, dx
.e801_have:
    cmp ax, 15360
    jbe .e801_ax_ok
    mov ax, 15360
.e801_ax_ok:
    cmp ax, XMS_HMA_KB
    jb .try_88
    mov byte [probe_has_hma], 1
    mov dword [probe_ext_kb], XMS_HMA_KB
    mov dword [probe_max_addr], 0x0010FFFF

    movzx edx, ax
    sub edx, XMS_HMA_KB
    jz .e801_hi
    mov eax, XMS_EMB_BASE_KB
    call probe_add_region
.e801_hi:
    movzx edx, bx
    test edx, edx
    jz .ok
    shl edx, 6
    mov eax, (XMS_MAX_ADDR_END >> 10) - 16384
    cmp edx, eax
    jbe .e801_hi_ok
    mov edx, eax
.e801_hi_ok:
    mov eax, 16384
    call probe_add_region
    jmp .ok

    ; --- Fallback 2 (INT 15h AH = 0x88) ---
.try_88:
    mov word [probe_count], 0
    mov dword [probe_ext_kb], 0
    mov dword [probe_max_addr], 0
    mov byte [probe_has_hma], 0

    mov ah, 0x88
    int 0x15
    jc .fail
    cmp ax, XMS_HMA_KB
    jb .fail
    mov byte [probe_has_hma], 1
    mov dword [probe_ext_kb], XMS_HMA_KB
    mov dword [probe_max_addr], 0x0010FFFF
    movzx edx, ax
    sub edx, XMS_HMA_KB
    jz .ok
    mov eax, XMS_EMB_BASE_KB
    call probe_add_region

.ok:
    pop es
    popad
    clc
    ret

.fail:
    pop es
    popad
    stc
    ret

; ========================================================================
; xms_install -- Put the resident driver at the top of memory and hook
;                INT 0x2F and INT 0x15
; OUT: CF = 0 on success, [drv_seg] set
;      CF = 1, AX/BX = message lines for the user
; ========================================================================
xms_install:
    push cx
    push dx
    push si
    push di
    push es

    call probe_ext_mem
    jc .no_ext

    mov bx, xmsd_end
    add bx, 15
    shr bx, 4
    mov ah, 0x04
    int 0x23
    jc .no_mem
    mov es, ax

    push ds
    PLE_LOAD_SEG ds, driver
    xor si, si
    xor di, di
    mov cx, xmsd_end
    rep movsb
    pop ds

    mov eax, [probe_ext_kb]
    mov [es:xmsd_ext_kb], eax
    mov eax, [probe_max_addr]
    mov [es:xmsd_max_addr], eax
    mov al, [probe_has_hma]
    mov [es:xmsd_hma], al

    xor eax, eax
    mov ax, es
    shl eax, 4
    add eax, xmsd_gdt
    mov [es:xmsd_gdtr + 2], eax

    mov cx, [probe_count]
    test cx, cx
    jz .no_emb
    mov si, probe_regs
    mov di, xmsd_table
.fill_regs:
    mov byte [es:di + XE_FLAGS], XE_FREE
    mov byte [es:di + XE_LOCKS], 0
    mov eax, [si]
    mov [es:di + XE_BASE], eax
    mov eax, [si + 4]
    mov [es:di + XE_SIZE], eax
    add si, 8
    add di, XMSD_ENT
    loop .fill_regs
.no_emb:

    push ds
    xor ax, ax
    mov ds, ax
    cli
    mov ax, [0x2F * 4]
    mov [es:xmsd_old2f], ax
    mov ax, [0x2F * 4 + 2]
    mov [es:xmsd_old2f + 2], ax
    mov ax, [0x15 * 4]
    mov [es:xmsd_old15], ax
    mov ax, [0x15 * 4 + 2]
    mov [es:xmsd_old15 + 2], ax
    mov word [0x2F * 4], xmsd_int2f
    mov [0x2F * 4 + 2], es
    mov word [0x15 * 4], xmsd_int15
    mov [0x15 * 4 + 2], es
    sti
    pop ds

    mov [drv_seg], es
    mov [xms_entry + 2], es

    pop es
    pop di
    pop si
    pop dx
    pop cx
    clc
    ret

.no_ext:
    mov ax, msg_no_ext1
    mov bx, msg_no_ext2
    jmp .fail
.no_mem:
    mov ax, msg_no_mem1
    mov bx, msg_no_mem2
.fail:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    stc
    ret

; ========================================================================
; xms_remove -- Unhook the driver and give its memory back
; OUT: CF = 0 on success, [drv_seg] = 0
;      CF = 1, AX/BX = message lines for the user
; ========================================================================
xms_remove:
    push cx
    push dx
    push si
    push es

    mov es, [drv_seg]
    call used_handles
    test ax, ax
    jnz .busy
    cmp byte [es:xmsd_hma], 2
    je .busy

    mov dx, es
    push ds
    xor ax, ax
    mov ds, ax
    cmp word [0x2F * 4], xmsd_int2f
    jne .hooked
    cmp [0x2F * 4 + 2], dx
    jne .hooked
    cmp word [0x15 * 4], xmsd_int15
    jne .hooked
    cmp [0x15 * 4 + 2], dx
    jne .hooked

    cli
    mov bx, dx
    mov ah, 0x05
    int 0x23
    jc .not_top
    mov ax, [es:xmsd_old2f]
    mov [0x2F * 4], ax
    mov ax, [es:xmsd_old2f + 2]
    mov [0x2F * 4 + 2], ax
    mov ax, [es:xmsd_old15]
    mov [0x15 * 4], ax
    mov ax, [es:xmsd_old15 + 2]
    mov [0x15 * 4 + 2], ax
    sti
    pop ds

    mov word [drv_seg], 0
    pop es
    pop si
    pop dx
    pop cx
    clc
    ret

.not_top:
    sti
    pop ds
    mov ax, msg_not_top1
    mov bx, msg_not_top2
    jmp .fail
.hooked:
    pop ds
    mov ax, msg_hooked1
    mov bx, msg_hooked2
    jmp .fail
.busy:
    mov ax, msg_busy1
    mov bx, msg_busy2
.fail:
    pop es
    pop si
    pop dx
    pop cx
    stc
    ret

; ========================================================================
; used_handles -- Count the allocated extended memory blocks
; IN:  ES = driver segment
; OUT: AX = handles in use
; ========================================================================
used_handles:
    push cx
    push si
    xor ax, ax
    mov si, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [es:si + XE_FLAGS], XE_USED
    jne .next
    inc ax
.next:
    add si, XMSD_ENT
    loop .scan
    pop si
    pop cx
    ret

; ========================================================================
; save_cfg -- Write the switch position to CONF.DIR/XMS.CFG on the system drive
; IN:  SI = text to store, CX = its length
; OUT: CF = 1 if the file could not be written
; ========================================================================
save_cfg:
    pusha
    mov [.data], si
    mov [.len], cx

    mov ah, 0x0E
    int 0x22
    mov ah, 0x16
    int 0x22
    mov [sys_drive], al
    mov ah, 0x12
    mov si, sys_drive
    int 0x22
    jc .fail
.up:
    mov ah, 0x0A
    int 0x22
    jnc .up

    mov ah, 0x09
    mov si, conf_dir_name
    int 0x22
    jc .fail

    mov ah, 0x03
    mov si, cfg_file_name
    mov bx, [.data]
    mov cx, [.len]
    int 0x22
    jc .fail

    mov ah, 0x0F
    int 0x22
    popa
    clc
    ret

.fail:
    mov ah, 0x0F
    int 0x22
    popa
    stc
    ret

.data dw 0
.len  dw 0

; ========================================================================
; show_memory -- Print the amount of extended memory the driver manages
; ========================================================================
show_memory:
    pushad
    push es
    cmp word [drv_seg], 0
    je .bios
    mov es, [drv_seg]
    mov eax, [es:xmsd_ext_kb]
    jmp .print
.bios:
    call probe_ext_mem
    mov eax, [probe_ext_kb]
    jnc .print
    xor eax, eax
.print:
    mov di, num_buf + 11
    mov byte [di], 0
    mov ebx, 10
.digit:
    xor edx, edx
    div ebx
    add dl, '0'
    dec di
    mov [di], dl
    test eax, eax
    jnz .digit
    mov si, msg_memory
    mov ah, 0x01
    int 0x21
    mov si, di
    mov ah, 0x03
    int 0x21
    mov si, msg_kb
    int 0x21
    pop es
    popad
    ret

; ========================================================================
; show_error -- Print up to two message lines in red
; IN:  AX = first line, BX = second line or 0
; ========================================================================
show_error:
    pusha
    mov si, ax
    mov ah, 0x04
    int 0x21
    mov ah, 0x05
    int 0x21
    test bx, bx
    jz .done
    mov si, bx
    mov ah, 0x04
    int 0x21
    mov ah, 0x05
    int 0x21
.done:
    popa
    ret

args             dw 0, 0
drv_seg          dw 0
xms_entry        dw 0, 0
probe_count      dw 0
probe_has_hma    db 0
probe_ext_kb     dd 0
probe_max_addr   dd 0
probe_regs       times PROBE_MAX_REGS * 8 db 0
e820_buf         times 24 db 0
num_buf          times 12 db 0

word_load        db 'LOAD'
word_on          db 'ON'
word_off         db 'OFF'
sig_text         db 'PRXMS', 0
sig_text_len     equ $ - sig_text
sys_drive        db 'A', 0
conf_dir_name    db 'CONF.DIR', 0
cfg_file_name    db 'XMS.CFG', 0
cfg_on           db 'ON'
cfg_on_len       equ $ - cfg_on
cfg_off          db 'OFF'
cfg_off_len      equ $ - cfg_off

msg_usage        db 'Usage: XMS.PLE ON | OFF', 10, 13, 0
msg_memory       db 'Extended memory: ', 0
msg_kb           db ' KB', 10, 13, 0
msg_enabled      db 'Successfully enabled', 0
msg_disabled     db 'Successfully disabled', 0

msg_no_ext1      db 'No extended memory was found.', 0
msg_no_ext2      db 'BIOS reports under 64 KB of extended memory.', 0
msg_no_mem1      db 'The top of memory is taken.', 0
msg_no_mem2      db 'Stop background tasks or another XMS driver and retry.', 0
msg_busy1        db 'Programs still hold XMS memory.', 0
msg_busy2        db 'Reboot to release it.', 0
msg_hooked1      db 'INT 0x2F/0x15 was hooked after', 0
msg_hooked2      db 'the driver. Remove that first.', 0
msg_not_top1     db 'Another module sits below', 0
msg_not_top2     db 'the driver. Remove it first.', 0
msg_cfg_fail     db 'Could not write CONF.DIR/XMS.CFG.', 0

; ==================================================================
; Resident part. Every offset below is relative to the block it is
; copied to, which is also its CS and DS while it runs.
; ==================================================================
PLE_SEGMENT driver

xmsd_entry:
    jmp short xmsd_dispatch
    nop
    nop
    nop
xmsd_sig         db 'PRXMS', 0

xmsd_old2f       dd 0
xmsd_old15       dd 0
xmsd_ext_kb      dd 0
xmsd_max_addr    dd 0
xmsd_hma         db 0
xmsd_a20_global  db 0
xmsd_a20_local   dw 0
xmsd_copy_a20    db 0
xmsd_copy_dir    db 0
xmsd_r_entry     dw 0
xmsd_r_slot      dw 0
xmsd_r_old       dd 0

; ========================================================================
; xmsd_int2f -- XMS installation check and entry point query
; ========================================================================
xmsd_int2f:
    cmp ax, 0x4300
    je .present
    cmp ax, 0x4310
    je .entry
    jmp far [cs:xmsd_old2f]
.present:
    mov al, 0x80
    iret
.entry:
    push cs
    pop es
    mov bx, xmsd_entry
    iret

; ========================================================================
; xmsd_int15 -- Report no raw extended memory, it all belongs to XMS
; ========================================================================
xmsd_int15:
    cmp ah, 0x88
    je .none88
    cmp ax, 0xE801
    je .none_e801
    jmp far [cs:xmsd_old15]
.none_e801:
    xor bx, bx
    xor cx, cx
    xor dx, dx
.none88:
    xor ax, ax
    push bp
    mov bp, sp
    and byte [bp + 6], 0xFE
    pop bp
    iret

; ========================================================================
; xmsd_dispatch -- XMS entry point, reached with a far call
; IN:  AH = XMS function, other registers as the function wants
; OUT: AX = 1 on success, AX = 0 and BL = error code on failure
; ========================================================================
xmsd_dispatch:
    push ds
    push es
    pushad
    mov bp, sp
    push cs
    pop ds
    cld

    cmp ah, 0x12
    jbe .table
    cmp ah, 0x88
    je xmsd_f88
    cmp ah, 0x89
    je xmsd_f89
    cmp ah, 0x8E
    je xmsd_f8e
    cmp ah, 0x8F
    je xmsd_f8f
    mov al, 0x80
    jmp xmsd_fail
.table:
    movzx bx, ah
    shl bx, 1
    jmp [cs:xmsd_funcs + bx]

xmsd_ok:
    mov word [bp + XF_EAX], 1
    jmp xmsd_return

xmsd_fail:
    mov word [bp + XF_EAX], 0
    mov [bp + XF_EBX], al

xmsd_return:
    popad
    pop es
    pop ds
    retf

xmsd_funcs:
    dw xmsd_f00, xmsd_f01, xmsd_f02, xmsd_f03, xmsd_f04, xmsd_f05
    dw xmsd_f06, xmsd_f07, xmsd_f08, xmsd_f09, xmsd_f0a, xmsd_f0b
    dw xmsd_f0c, xmsd_f0d, xmsd_f0e, xmsd_f0f, xmsd_f10, xmsd_f11
    dw xmsd_f12

xmsd_f00:
    mov word [bp + XF_EAX], 0x0300
    mov word [bp + XF_EBX], 0x035F
    xor ax, ax
    cmp byte [xmsd_hma], 0
    je .no_hma
    inc ax
.no_hma:
    mov [bp + XF_EDX], ax
    jmp xmsd_return

xmsd_f01:
    mov al, 0x90
    cmp byte [xmsd_hma], 0
    je xmsd_fail
    mov al, 0x91
    cmp byte [xmsd_hma], 2
    je xmsd_fail
    mov byte [xmsd_hma], 2
    jmp xmsd_ok

xmsd_f02:
    mov al, 0x90
    cmp byte [xmsd_hma], 0
    je xmsd_fail
    mov al, 0x93
    cmp byte [xmsd_hma], 2
    jne xmsd_fail
    mov byte [xmsd_hma], 1
    jmp xmsd_ok

xmsd_f03:
    call xmsd_a20_on
    mov al, 0x82
    jc xmsd_fail
    mov byte [xmsd_a20_global], 1
    jmp xmsd_ok

xmsd_f04:
    mov byte [xmsd_a20_global], 0
    cmp word [xmsd_a20_local], 0
    jne xmsd_ok
    call xmsd_a20_off
    mov al, 0x82
    jc xmsd_fail
    jmp xmsd_ok

xmsd_f05:
    call xmsd_a20_on
    mov al, 0x82
    jc xmsd_fail
    inc word [xmsd_a20_local]
    jmp xmsd_ok

xmsd_f06:
    mov al, 0x82
    cmp word [xmsd_a20_local], 0
    je xmsd_fail
    dec word [xmsd_a20_local]
    jnz xmsd_ok
    cmp byte [xmsd_a20_global], 0
    jne xmsd_ok
    call xmsd_a20_off
    mov al, 0x82
    jc xmsd_fail
    jmp xmsd_ok

xmsd_f07:
    call xmsd_a20_test
    mov [bp + XF_EAX], ax
    mov byte [bp + XF_EBX], 0
    jmp xmsd_return

xmsd_f08:
    call xmsd_free_info
    cmp eax, 0xFFFF
    jbe .ax_ok
    mov eax, 0xFFFF
.ax_ok:
    cmp edx, 0xFFFF
    jbe .dx_ok
    mov edx, 0xFFFF
.dx_ok:
    mov [bp + XF_EAX], ax
    mov [bp + XF_EDX], dx
    mov byte [bp + XF_EBX], 0
    test ax, ax
    jnz xmsd_return
    mov byte [bp + XF_EBX], 0xA0
    jmp xmsd_return

xmsd_f09:
    movzx edx, word [bp + XF_EDX]
    call xmsd_alloc
    jc xmsd_fail
    mov [bp + XF_EDX], si
    jmp xmsd_ok

xmsd_f0a:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    mov al, 0xAB
    cmp byte [si + XE_LOCKS], 0
    jne xmsd_fail
    call xmsd_release
    jmp xmsd_ok

xmsd_f0b:
    push ds
    mov ds, [bp + XF_DS]
    mov si, [bp + XF_ESI]
    mov ecx, [si]
    mov dx, [si + 4]
    mov eax, [si + 6]
    mov bx, [si + 0x0A]
    mov edi, [si + 0x0C]
    pop ds
    test cl, 1
    jz .even
    mov al, 0xA7
    jmp xmsd_fail
.even:
    push bx
    mov bl, 0xA3
    call xmsd_linear
    pop bx
    jc xmsd_fail
    mov esi, eax
    mov eax, edi
    mov dx, bx
    mov bl, 0xA5
    call xmsd_linear
    jc xmsd_fail
    mov edi, eax
    call xmsd_copy
    mov al, 0x8E
    jc xmsd_fail
    jmp xmsd_ok

xmsd_f0c:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    mov al, 0xAC
    cmp byte [si + XE_LOCKS], 0xFF
    je xmsd_fail
    inc byte [si + XE_LOCKS]
    mov eax, [si + XE_BASE]
    shl eax, 10
    mov [bp + XF_EBX], ax
    shr eax, 16
    mov [bp + XF_EDX], ax
    jmp xmsd_ok

xmsd_f0d:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    mov al, 0xAA
    cmp byte [si + XE_LOCKS], 0
    je xmsd_fail
    dec byte [si + XE_LOCKS]
    jmp xmsd_ok

xmsd_f0e:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    call xmsd_count_unused
    mov ah, [si + XE_LOCKS]
    mov [bp + XF_EBX], ax
    mov eax, [si + XE_SIZE]
    cmp eax, 0xFFFF
    jbe .sz_ok
    mov eax, 0xFFFF
.sz_ok:
    mov [bp + XF_EDX], ax
    jmp xmsd_ok

xmsd_f0f:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    movzx ebx, word [bp + XF_EBX]
    call xmsd_resize
    jc xmsd_fail
    jmp xmsd_ok

xmsd_f10:
    mov word [bp + XF_EDX], 0
    mov al, 0xB1
    jmp xmsd_fail

xmsd_f11:
xmsd_f12:
    mov al, 0xB2
    jmp xmsd_fail

xmsd_f88:
    call xmsd_free_info
    mov [bp + XF_EAX], eax
    mov [bp + XF_EDX], edx
    mov ecx, [xmsd_max_addr]
    mov [bp + XF_ECX], ecx
    mov byte [bp + XF_EBX], 0
    test eax, eax
    jnz xmsd_return
    mov byte [bp + XF_EBX], 0xA0
    jmp xmsd_return

xmsd_f89:
    mov edx, [bp + XF_EDX]
    call xmsd_alloc
    jc xmsd_fail
    mov [bp + XF_EDX], si
    jmp xmsd_ok

xmsd_f8e:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    mov al, [si + XE_LOCKS]
    mov [bp + XF_EBX + 1], al
    call xmsd_count_unused
    xor ah, ah
    mov [bp + XF_ECX], ax
    mov eax, [si + XE_SIZE]
    mov [bp + XF_EDX], eax
    jmp xmsd_ok

xmsd_f8f:
    mov dx, [bp + XF_EDX]
    call xmsd_handle
    jc xmsd_fail
    mov ebx, [bp + XF_EBX]
    call xmsd_resize
    jc xmsd_fail
    jmp xmsd_ok

; ========================================================================
; xmsd_handle -- Validate an EMB handle
; IN:  DX = handle
; OUT: SI = its table entry, CF = 1 and AL = A2h if it is not allocated
; ========================================================================
xmsd_handle:
    mov si, dx
    sub si, xmsd_table
    jb .bad
    cmp si, XMSD_HANDLES * XMSD_ENT
    jae .bad
    test si, XMSD_ENT - 1
    jnz .bad
    mov si, dx
    cmp byte [si + XE_FLAGS], XE_USED
    jne .bad
    clc
    ret
.bad:
    mov al, 0xA2
    stc
    ret

; ========================================================================
; xmsd_unused_slot -- Find a table entry that describes nothing
; OUT: DI = entry, CF = 1 if the table is full
; ========================================================================
xmsd_unused_slot:
    push cx
    mov di, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [di + XE_FLAGS], XE_UNUSED
    je .hit
    add di, XMSD_ENT
    loop .scan
    pop cx
    stc
    ret
.hit:
    pop cx
    clc
    ret

; ========================================================================
; xmsd_count_unused -- Count the entries that describe nothing
; OUT: AL = count
; ========================================================================
xmsd_count_unused:
    push cx
    push di
    xor al, al
    mov di, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [di + XE_FLAGS], XE_UNUSED
    jne .next
    inc al
.next:
    add di, XMSD_ENT
    loop .scan
    pop di
    pop cx
    ret

; ========================================================================
; xmsd_first_fit -- Find a free block of at least EDX KiB
; OUT: DI = entry, CF = 1 if there is none
; ========================================================================
xmsd_first_fit:
    push cx
    mov di, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [di + XE_FLAGS], XE_FREE
    jne .next
    cmp [di + XE_SIZE], edx
    jae .hit
.next:
    add di, XMSD_ENT
    loop .scan
    pop cx
    stc
    ret
.hit:
    pop cx
    clc
    ret

; ========================================================================
; xmsd_free_at -- Find the free block that starts at EDX KiB
; OUT: DI = entry, CF = 1 if there is none
; ========================================================================
xmsd_free_at:
    push cx
    mov di, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [di + XE_FLAGS], XE_FREE
    jne .next
    cmp [di + XE_BASE], edx
    je .hit
.next:
    add di, XMSD_ENT
    loop .scan
    pop cx
    stc
    ret
.hit:
    pop cx
    clc
    ret

; ========================================================================
; xmsd_free_info -- Sum up the free extended memory
; OUT: EAX = largest free block in KiB, EDX = total free KiB
; ========================================================================
xmsd_free_info:
    push ebx
    push cx
    push si
    xor eax, eax
    xor edx, edx
    mov si, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp byte [si + XE_FLAGS], XE_FREE
    jne .next
    mov ebx, [si + XE_SIZE]
    add edx, ebx
    cmp ebx, eax
    jbe .next
    mov eax, ebx
.next:
    add si, XMSD_ENT
    loop .scan
    pop si
    pop cx
    pop ebx
    ret

; ========================================================================
; xmsd_alloc -- Allocate an extended memory block
; IN:  EDX = size in KiB
; OUT: SI = handle, CF = 1 and AL = error code on failure
; ========================================================================
xmsd_alloc:
    test edx, edx
    jz .zero
    call xmsd_first_fit
    mov al, 0xA0
    jc .fail
    mov si, di
    cmp [si + XE_SIZE], edx
    je .take
    call xmsd_unused_slot
    jc .take
    mov eax, [si + XE_BASE]
    add eax, edx
    mov [di + XE_BASE], eax
    mov eax, [si + XE_SIZE]
    sub eax, edx
    mov [di + XE_SIZE], eax
    mov byte [di + XE_FLAGS], XE_FREE
    mov byte [di + XE_LOCKS], 0
    mov [si + XE_SIZE], edx
.take:
    mov byte [si + XE_FLAGS], XE_USED
    mov byte [si + XE_LOCKS], 0
    clc
    ret
.zero:
    call xmsd_unused_slot
    mov al, 0xA1
    jc .fail
    mov si, di
    mov dword [si + XE_BASE], XMS_EMB_BASE_KB
    mov dword [si + XE_SIZE], 0
    jmp .take
.fail:
    stc
    ret

; ========================================================================
; xmsd_release -- Turn an allocated block back into free memory
; IN:  SI = table entry
; ========================================================================
xmsd_release:
    mov byte [si + XE_LOCKS], 0
    cmp dword [si + XE_SIZE], 0
    jne .free
    mov byte [si + XE_FLAGS], XE_UNUSED
    ret
.free:
    mov byte [si + XE_FLAGS], XE_FREE
    call xmsd_coalesce
    ret

; ========================================================================
; xmsd_coalesce -- Merge a free block with the free blocks around it
; IN:  SI = free table entry
; ========================================================================
xmsd_coalesce:
    push eax
    push ebx
    push cx
    push edx
    push di
.again:
    mov eax, [si + XE_BASE]
    mov ebx, eax
    add ebx, [si + XE_SIZE]
    mov di, xmsd_table
    mov cx, XMSD_HANDLES
.scan:
    cmp di, si
    je .next
    cmp byte [di + XE_FLAGS], XE_FREE
    jne .next
    cmp [di + XE_BASE], ebx
    je .right
    mov edx, [di + XE_BASE]
    add edx, [di + XE_SIZE]
    cmp edx, eax
    je .left
.next:
    add di, XMSD_ENT
    loop .scan
    pop di
    pop edx
    pop cx
    pop ebx
    pop eax
    ret
.right:
    mov edx, [di + XE_SIZE]
    add [si + XE_SIZE], edx
    mov byte [di + XE_FLAGS], XE_UNUSED
    jmp .again
.left:
    mov edx, [si + XE_SIZE]
    add [di + XE_SIZE], edx
    mov byte [si + XE_FLAGS], XE_UNUSED
    mov si, di
    jmp .again

; ========================================================================
; xmsd_resize -- Change the size of an allocated block, moving it when
;                it cannot grow in place
; IN:  SI = table entry, EBX = new size in KiB
; OUT: CF = 1 and AL = error code on failure
; ========================================================================
xmsd_resize:
    mov al, 0xAB
    cmp byte [si + XE_LOCKS], 0
    jne .fail
    mov eax, [si + XE_SIZE]
    cmp ebx, eax
    je .ok
    jb .shrink

    test eax, eax
    jz .move
    mov edx, [si + XE_BASE]
    add edx, eax
    call xmsd_free_at
    jc .move
    mov ecx, ebx
    sub ecx, eax
    cmp [di + XE_SIZE], ecx
    jb .move
    add [di + XE_BASE], ecx
    sub [di + XE_SIZE], ecx
    jnz .grown
    mov byte [di + XE_FLAGS], XE_UNUSED
.grown:
    mov [si + XE_SIZE], ebx
.ok:
    clc
    ret

.shrink:
    call xmsd_unused_slot
    jc .ok
    mov edx, [si + XE_BASE]
    add edx, ebx
    mov [di + XE_BASE], edx
    mov edx, eax
    sub edx, ebx
    mov [di + XE_SIZE], edx
    mov byte [di + XE_FLAGS], XE_FREE
    mov byte [di + XE_LOCKS], 0
    mov [si + XE_SIZE], ebx
    push si
    mov si, di
    call xmsd_coalesce
    pop si
    clc
    ret

.move:
    mov [xmsd_r_entry], si
    mov [xmsd_r_old], eax
    mov word [xmsd_r_slot], 0
    test eax, eax
    jz .find
    call xmsd_unused_slot
    mov al, 0xA1
    jc .fail
    mov [xmsd_r_slot], di
.find:
    mov edx, ebx
    call xmsd_first_fit
    mov al, 0xA0
    jc .fail

    cmp dword [xmsd_r_old], 0
    je .relink
    push ebx
    push di
    mov si, [xmsd_r_entry]
    mov esi, [si + XE_BASE]
    shl esi, 10
    mov edi, [di + XE_BASE]
    shl edi, 10
    mov ecx, [xmsd_r_old]
    shl ecx, 10
    call xmsd_copy
    pop di
    pop ebx
    mov al, 0x8E
    jc .fail

.relink:
    mov si, [xmsd_r_entry]
    mov eax, [si + XE_BASE]
    mov ecx, [xmsd_r_old]
    mov edx, [di + XE_BASE]
    mov [si + XE_BASE], edx
    mov [si + XE_SIZE], ebx
    add [di + XE_BASE], ebx
    sub [di + XE_SIZE], ebx
    jnz .old_space
    mov byte [di + XE_FLAGS], XE_UNUSED
.old_space:
    test ecx, ecx
    jz .ok
    mov di, [xmsd_r_slot]
    mov [di + XE_BASE], eax
    mov [di + XE_SIZE], ecx
    mov byte [di + XE_FLAGS], XE_FREE
    mov byte [di + XE_LOCKS], 0
    push si
    mov si, di
    call xmsd_coalesce
    pop si
    clc
    ret
.fail:
    stc
    ret

; ========================================================================
; xmsd_linear -- Turn a handle and an offset into a linear address
; IN:  DX = handle (0 = EAX holds a real-mode segment:offset)
;      EAX = offset, ECX = length, BL = error code for a bad handle
; OUT: EAX = linear address, CF = 1 and AL = error code on failure
; ========================================================================
xmsd_linear:
    test dx, dx
    jnz .block
    mov edx, eax
    shr edx, 16
    shl edx, 4
    and eax, 0xFFFF
    add eax, edx
    clc
    ret
.block:
    push si
    push edx
    push eax
    call xmsd_handle
    pop eax
    jc .bad_handle
    mov edx, [si + XE_SIZE]
    shl edx, 10
    cmp eax, edx
    ja .bad_offset
    sub edx, eax
    cmp ecx, edx
    ja .bad_length
    mov edx, [si + XE_BASE]
    shl edx, 10
    add eax, edx
    pop edx
    pop si
    clc
    ret
.bad_handle:
    mov al, bl
    jmp .fail
.bad_offset:
    mov al, bl
    inc al
    jmp .fail
.bad_length:
    mov al, 0xA7
.fail:
    pop edx
    pop si
    stc
    ret

; ========================================================================
; xmsd_copy -- Copy memory across 32-bit physical addresses
; IN:  ESI = source, EDI = destination, ECX = even byte count
; OUT: CF = 1 on error (A20 could not be enabled)
; ========================================================================
xmsd_copy:
    test ecx, ecx
    jz .ok
    cmp esi, edi
    je .ok

    call xmsd_a20_test
    mov [xmsd_copy_a20], al
    test al, al
    jnz .a20_ready
    call xmsd_a20_on
    jc .fail
.a20_ready:

    mov byte [xmsd_copy_dir], 0
    cmp esi, edi
    jae .chunk
    mov eax, edi
    sub eax, esi
    cmp eax, ecx
    jae .chunk
    mov byte [xmsd_copy_dir], 1
    add esi, ecx
    add edi, ecx

.chunk:
    test ecx, ecx
    jz .restore_a20
    mov edx, XMS_COPY_CHUNK
    cmp ecx, edx
    jae .sized
    mov edx, ecx
.sized:
    sub ecx, edx
    push ecx
    pushf
    cli

    o32 sgdt [cs:xmsd_old_gdtr]
    o32 lgdt [cs:xmsd_gdtr]
    mov eax, cr0
    or al, 1
    mov cr0, eax
    jmp short .pm_flush
.pm_flush:
    mov bx, 0x08
    mov ds, bx
    mov es, bx
    and al, 0xFE
    mov cr0, eax
    jmp short .rm_flush
.rm_flush:
    xor bx, bx
    mov ds, bx
    mov es, bx

    mov ecx, edx
    cmp byte [cs:xmsd_copy_dir], 0
    jne .backward

    shr ecx, 2
    cld
    a32 rep movsd
    test dl, 2
    jz .chunk_end
    a32 movsw
    jmp short .chunk_end

.backward:
    sub esi, 2
    sub edi, 2
    shr ecx, 1
    std
    a32 rep movsw
    cld
    add esi, 2
    add edi, 2

.chunk_end:
    o32 lgdt [cs:xmsd_old_gdtr]
    push cs
    pop ds
    push cs
    pop es
    popf
    pop ecx
    jmp .chunk

.restore_a20:
    cmp byte [xmsd_copy_a20], 0
    jne .ok
    cmp byte [xmsd_a20_global], 0
    jne .ok
    cmp word [xmsd_a20_local], 0
    jne .ok
    call xmsd_a20_off
.ok:
    clc
    ret
.fail:
    stc
    ret

; ========================================================================
; xmsd_a20_test -- Check whether the A20 line is on
; OUT: AX = 1 if it is on, 0 if addresses wrap at 1 MiB
; ========================================================================
xmsd_a20_test:
    push ds
    push es
    push si
    push di
    pushf
    cli
    xor ax, ax
    mov ds, ax
    not ax
    mov es, ax
    mov si, 0x0500
    mov di, 0x0510
    mov al, [si]
    mov ah, [es:di]
    push ax
    mov byte [si], 0x00
    mov byte [es:di], 0xFF
    cmp byte [si], 0xFF
    pop ax
    mov [es:di], ah
    mov [si], al
    mov ax, 0
    je .off
    inc ax
.off:
    popf
    pop di
    pop si
    pop es
    pop ds
    ret

; ========================================================================
; xmsd_a20_settle -- Wait a little for the A20 line to reach a state
; IN:  DL = wanted state (1 = on, 0 = off)
; OUT: ZF = 1 once it is there
; ========================================================================
xmsd_a20_settle:
    push cx
    mov cx, 0x1000
.poll:
    call xmsd_a20_test
    cmp al, dl
    je .done
    loop .poll
    cmp al, dl
.done:
    pop cx
    ret

; ========================================================================
; xmsd_kbc_wait -- Wait until the keyboard controller takes a byte
; ========================================================================
xmsd_kbc_wait:
    push cx
    xor cx, cx
.poll:
    in al, 0x64
    test al, 0x02
    loopnz .poll
    pop cx
    ret

; ========================================================================
; xmsd_a20_on -- Turn the A20 line on: BIOS, then port 92h, then the KBC
; OUT: CF = 1 if nothing worked
; ========================================================================
xmsd_a20_on:
    push ax
    push dx
    mov dl, 1
    call xmsd_a20_test
    test ax, ax
    jnz .ok

    mov ax, 0x2401
    pushf
    call far [xmsd_old15]
    call xmsd_a20_settle
    je .ok

    in al, 0x92
    or al, 0x02
    and al, 0xFE
    out 0x92, al
    call xmsd_a20_settle
    je .ok

    call xmsd_kbc_wait
    mov al, 0xD1
    out 0x64, al
    call xmsd_kbc_wait
    mov al, 0xDF
    out 0x60, al
    call xmsd_kbc_wait
    call xmsd_a20_settle
    je .ok

    pop dx
    pop ax
    stc
    ret
.ok:
    pop dx
    pop ax
    clc
    ret

; ========================================================================
; xmsd_a20_off -- Turn the A20 line off the same three ways
; OUT: CF = 1 if nothing worked
; ========================================================================
xmsd_a20_off:
    push ax
    push dx
    mov dl, 0
    call xmsd_a20_test
    test ax, ax
    jz .ok

    mov ax, 0x2400
    pushf
    call far [xmsd_old15]
    call xmsd_a20_settle
    je .ok

    in al, 0x92
    and al, 0xFC
    out 0x92, al
    call xmsd_a20_settle
    je .ok

    call xmsd_kbc_wait
    mov al, 0xD1
    out 0x64, al
    call xmsd_kbc_wait
    mov al, 0xDD
    out 0x60, al
    call xmsd_kbc_wait
    call xmsd_a20_settle
    je .ok

    pop dx
    pop ax
    stc
    ret
.ok:
    pop dx
    pop ax
    clc
    ret

xmsd_old_gdtr    times 6 db 0
xmsd_gdtr:
    dw 15
    dd 0

xmsd_gdt:
    dd 0, 0
    dw 0xFFFF, 0x0000
    db 0x00, 0x92, 0xCF, 0x00

xmsd_table       times XMSD_HANDLES * XMSD_ENT db 0
xmsd_end:

PLE_END
