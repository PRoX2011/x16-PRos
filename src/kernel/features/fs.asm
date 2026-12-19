; ==================================================================
; x16-PRos - FAT12/FAT16 file system functions for x16-PRos kernel
; Copyright (C) 2025 PRoX2011
; ==================================================================

; ==================================================================
; Some of the low-level FAT12 routines below are taken from MikeOS
;
; In its current form, most of the functions have been completely 
; or almost completely redesigned, but I still express my 
; enormous gratitude to MikeOS
;
; Copyright (C) 2006-2014 MikeOS Developers (https://github.com/mig-hub/mikeOS/blob/master/doc/LICENSE.TXT)
; ==================================================================

; =======================================================================
; FS_GET_FILE_LIST - Gets a list of files in the current directory
; IN : AX = pointer to the buffer for the list
; OUT : BX = total size of files (low word)
;       CX = total size of files (high word)
;       DX = number of files
;       CF = 0 if successful
;
; Buffer format: array of 18-byte entries:
;   Bytes 0-11:  Display name (12 bytes, "NAME     EXT" format)
;   Bytes 12-13: File size (low word)
;   Bytes 14-15: File size (high word)
;   Byte 16:     File attributes
;   Byte 17:     Reserved (0)
; End of list: first byte = 0
; =======================================================================
fs_get_file_list:
    push es
    pusha

    mov [.file_list_tmp], ax
    mov bx, ax
    add bx, 8188
    mov [.file_list_limit], bx
    mov word [.total_size], 0
    mov word [.total_size + 2], 0
    mov word [.file_count], 0

    mov ax, KERNEL_WORK_SEG
    mov es, ax
    mov di, [.file_list_tmp]

    call fs_dir_first_lba
    mov [.cur_lba_lo], ax
    mov [.cur_lba_hi], dx

.sec_loop:
    mov ax, [.cur_lba_lo]
    mov dx, [.cur_lba_hi]
    call fs_read_buf
    jc .done

    mov si, disk_buffer
    mov byte [.rem_ents], 16

.start_entry:
    cmp byte [.rem_ents], 0
    je .next_sector

    mov bx, [.file_list_limit]
    cmp di, bx
    jae .done

    mov al, [si + 11]
    cmp al, 0x0F
    je .skip
    test al, 0x08
    jnz .skip

    mov al, [si]
    test al, al
    jz .done
    cmp al, 0xE5
    je .skip
    cmp al, '.'
    je .skip

    inc word [.file_count]

    mov al, [si + 11]
    test al, 0x10
    jnz .is_directory

    mov bx, [si + 28]
    add [.total_size], bx
    mov bx, [si + 30]
    adc [.total_size + 2], bx

.is_directory:
    mov cx, 1
    mov dx, si
    mov word [.name_length], 0

.testdirentry:
    inc si
    mov al, [si]
    cmp al, ' '
    jb .nxtdirentry
    cmp al, '~'
    ja .nxtdirentry
    inc cx
    cmp cx, 11
    je .gotfilename
    jmp .testdirentry

.gotfilename:
    mov si, dx
    xor cx, cx

.loopy:
    mov al, [si]
    cmp al, ' '
    je .ignore_space
    mov [es:di], al
    inc word [.name_length]
    inc si
    inc di
    inc cx
    cmp cx, 8
    je .pad_name
    cmp cx, 11
    je .done_copy
    jmp .loopy

.ignore_space:
    inc si
    inc cx
    cmp cx, 8
    je .pad_name
    jmp .loopy

.pad_name:
    mov ax, 9
    sub ax, [.name_length]
    mov cx, ax
    jcxz .write_extension
.add_spaces:
    mov byte [es:di], ' '
    inc di
    loop .add_spaces

.write_extension:
    mov cx, 8
.extension_loop:
    mov al, [si]
    cmp al, ' '
    je .pad_ext
    mov [es:di], al
    inc si
    inc di
    inc cx
    cmp cx, 11
    je .done_copy
    jmp .extension_loop

.pad_ext:
    mov byte [es:di], ' '
    inc di
    inc cx
    cmp cx, 11
    je .done_copy
    jmp .pad_ext

.done_copy:
    mov si, dx
    mov ax, [si + 28]
    mov [es:di], ax
    mov ax, [si + 30]
    mov [es:di + 2], ax
    mov al, [si + 11]
    mov [es:di + 4], al
    mov byte [es:di + 5], 0
    add di, 6

.nxtdirentry:
    mov si, dx

.skip:
    add si, 32
    dec byte [.rem_ents]
    jmp .start_entry

.next_sector:
    mov ax, [.cur_lba_lo]
    mov dx, [.cur_lba_hi]
    call fs_dir_next_lba
    jc .done
    mov [.cur_lba_lo], ax
    mov [.cur_lba_hi], dx
    jmp .sec_loop

.done:
    mov ax, KERNEL_WORK_SEG
    mov es, ax
    mov byte [es:di], 0

    popa
    pop es
    mov bx, [.total_size]
    mov cx, [.total_size + 2]
    mov dx, [.file_count]
    clc
    ret

.file_list_tmp   dw 0
.file_list_limit dw 0
.total_size      dw 0, 0
.file_count      dw 0
.name_length     dw 0
.cur_lba_lo      dw 0
.cur_lba_hi      dw 0
.rem_ents        db 0

; ========================================================================
; FS_LOAD_FILE - Loads a file from the current directory
; IN : AX = file name, CX = load address
; OUT : BX = file size, CF = error flag
; ========================================================================
fs_load_file:
    push ax
    push cx
    push dx

    mov dx, ds
    call fs_load_huge_file
    jc .failed

    mov bx, ax
    pop dx
    pop cx
    pop ax
    clc
    ret

.failed:
    pop dx
    pop cx
    pop ax
    stc
    ret

; ========================================================================
; FS_LOAD_HUGE_FILE - Loads a large file across segment boundaries
; IN : AX = file name, CX = load offset address, DX = load segment address
; OUT : DX:AX = file size (DX=High, AX=Low), CF = error flag
; ========================================================================
fs_load_huge_file:
    push bx
    push cx
    push si
    push di
    push es
    push ds

    mov bx, [fs_huge_max_secs]
    mov [.huge_max], bx
    mov word [fs_huge_max_secs], 0

    mov [.huge_offset], cx
    mov [.huge_segment], dx

    call string_string_uppercase
    call int_filename_convert
    jc .error_exit

    mov si, ax
    call fs_dir_find_fcb
    jc .error_exit
    test byte [di + 11], 0x10
    jnz .error_exit

    mov ax, [di + 28]
    mov [.huge_size_lo], ax
    mov dx, [di + 30]
    mov [.huge_size_hi], dx
    mov cx, [di + 26]
    mov [.huge_cluster], cx

    or ax, dx
    jz .empty_ok

    mov ax, [.huge_size_lo]
    mov dx, [.huge_size_hi]
    add ax, 511
    adc dx, 0
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    test dx, dx
    jnz .error_exit

    mov [.secs_left], ax
    mov bx, [.huge_max]
    test bx, bx
    jz .clus_loop
    cmp bx, ax
    jae .clus_loop
    mov [.secs_left], bx

.clus_loop:
    mov ax, [.huge_cluster]
    cmp ax, 2
    jb .error_exit
    call fs_cluster_lba
    mov [.sec_lba_lo], ax
    mov [.sec_lba_hi], dx
    mov ax, [fs_spc]
    mov [.sec_in_clus], ax

.sec_loop:
    mov ax, [.huge_segment]
    shl ax, 4
    add ax, [.huge_offset]
    cmp ax, 0xFE00
    ja .via_stage

    mov es, [.huge_segment]
    mov bx, [.huge_offset]
    mov ax, [.sec_lba_lo]
    mov dx, [.sec_lba_hi]
    call fs_read_lba
    jc .error_exit
    jmp .after_sec

.via_stage:
    mov ax, FS_STAGE_SEG
    mov es, ax
    mov bx, FS_STAGE_OFF
    mov ax, [.sec_lba_lo]
    mov dx, [.sec_lba_hi]
    call fs_read_lba
    jc .error_exit

    push ds
    mov es, [.huge_segment]
    mov di, [.huge_offset]
    mov ax, FS_STAGE_SEG
    mov ds, ax
    mov si, FS_STAGE_OFF
    mov cx, 256
    cld
    rep movsw
    pop ds

.after_sec:
    add word [.huge_offset], 512
    jnc .no_wrap
    add word [.huge_segment], 0x1000
.no_wrap:
    dec word [.secs_left]
    jz .done_ok

    add word [.sec_lba_lo], 1
    adc word [.sec_lba_hi], 0
    dec word [.sec_in_clus]
    jnz .sec_loop

    mov ax, [.huge_cluster]
    call fs_fat_next_cluster
    jc .done_ok
    mov [.huge_cluster], ax
    jmp .clus_loop

.done_ok:
    mov ax, [.huge_size_lo]
    mov dx, [.huge_size_hi]
    pop ds
    pop es
    pop di
    pop si
    pop cx
    pop bx
    clc
    ret

.empty_ok:
    xor ax, ax
    xor dx, dx
    pop ds
    pop es
    pop di
    pop si
    pop cx
    pop bx
    clc
    ret

.error_exit:
    pop ds
    pop es
    pop di
    pop si
    pop cx
    pop bx
    stc
    ret

.huge_max       dw 0
.huge_segment   dw 0
.huge_offset    dw 0
.huge_size_lo   dw 0
.huge_size_hi   dw 0
.huge_cluster   dw 0
.secs_left      dw 0
.sec_lba_lo     dw 0
.sec_lba_hi     dw 0
.sec_in_clus    dw 0

; ========================================================================
; FS_WRITE_HUGE_FILE - Writes a large file from arbitrary segment:offset
; IN : AX = filename, CX = source offset, DX = source segment
;      BX = filesize low word, DI = filesize high word
; OUT : CF = error flag
; ========================================================================
fs_write_huge_file:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    push ds

    mov [.src_off], cx
    mov [.src_seg], dx
    mov [.size_lo], bx
    mov [.size_hi], di

    push ds
    pop es
    mov si, ax
    mov di, .orig_name
    mov cx, 15
    cld
.copy_in:
    lodsb
    stosb
    test al, al
    jz .copied_in
    loop .copy_in
    mov byte [es:di], 0
.copied_in:

    mov ax, .orig_name
    call string_string_uppercase
    call int_filename_convert
    jc .err

    mov si, ax
    mov di, .fcb_name
    mov cx, 11
    rep movsb

    ; Remove existing file if present
    mov si, .fcb_name
    call fs_dir_find_fcb
    jc .no_existing
    mov ax, .orig_name
    call fs_remove_file
    jc .err

.no_existing:
    mov ax, .orig_name
    call fs_create_file
    jc .err

    mov ax, [.size_lo]
    or ax, [.size_hi]
    jz .ok

    ; secs_left = (size + 511) >> 9
    mov ax, [.size_lo]
    mov dx, [.size_hi]
    add ax, 511
    adc dx, 0
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    test dx, dx
    jnz .cleanup_err
    mov [.secs_left], ax

    mov word [.first_clus], 0
    mov word [.prev_clus], 0

.alloc_clus:
    call fs_fat_find_free
    jc .cleanup_err
    mov [.cur_clus], ax

    mov bx, 0xFFFF
    call fs_fat_set
    jc .cleanup_err

    cmp word [.first_clus], 0
    jne .link_prev
    mov [.first_clus], ax
    jmp .write_clus

.link_prev:
    mov bx, ax
    mov ax, [.prev_clus]
    call fs_fat_set
    jc .cleanup_err

.write_clus:
    mov ax, [.cur_clus]
    mov [.prev_clus], ax
    call fs_cluster_lba
    mov [.lba_lo], ax
    mov [.lba_hi], dx
    mov ax, [fs_spc]
    mov [.sec_in_clus], ax

.write_sec:
    mov ax, [.src_seg]
    shl ax, 4
    add ax, [.src_off]
    cmp ax, 0xFE00
    ja .via_stage

    mov es, [.src_seg]
    mov bx, [.src_off]
    mov ax, [.lba_lo]
    mov dx, [.lba_hi]
    call fs_write_lba
    push ds
    pop es
    jc .cleanup_err
    jmp .next_sec

.via_stage:
    ; Stage 512 bytes from the source through the transfer buffer
    push ds
    mov si, [.src_off]
    mov ds, [.src_seg]
    mov ax, FS_STAGE_SEG
    mov es, ax
    mov di, FS_STAGE_OFF
    mov cx, 256
    cld
    rep movsw
    pop ds

    mov ax, FS_STAGE_SEG
    mov es, ax
    mov bx, FS_STAGE_OFF
    mov ax, [.lba_lo]
    mov dx, [.lba_hi]
    call fs_write_lba
    push ds
    pop es
    jc .cleanup_err

.next_sec:
    dec word [.secs_left]
    jz .flush_all

    add word [.src_off], 512
    jnc .no_wrap
    add word [.src_seg], 0x1000
.no_wrap:
    add word [.lba_lo], 1
    adc word [.lba_hi], 0
    dec word [.sec_in_clus]
    jnz .write_sec
    jmp .alloc_clus

.flush_all:
    call fs_fat_flush
    jc .cleanup_err

    mov ax, .orig_name
    mov bx, [.first_clus]
    mov cx, [.size_lo]
    mov dx, [.size_hi]
    call fs_set_file_info
    jc .cleanup_err

.ok:
    pop ds
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.cleanup_err:
    mov ax, [.first_clus]
    call fs_free_chain
    mov ax, .orig_name
    call fs_remove_file

.err:
    pop ds
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.src_seg     dw 0
.src_off     dw 0
.size_lo     dw 0
.size_hi     dw 0
.secs_left   dw 0
.first_clus  dw 0
.prev_clus   dw 0
.cur_clus    dw 0
.lba_lo      dw 0
.lba_hi      dw 0
.sec_in_clus dw 0
.orig_name   times 16 db 0
.fcb_name    times 12 db 0

; ========================================================================
; FS_EXTEND_CHAIN - hand a file one more cluster
;
; IN : AX = the file's last cluster, or 0 when it has none yet
; OUT : AX = the new cluster
;       CF = 1 when the volume is full or the FAT could not be written
; ========================================================================
fs_extend_chain:
    push bx
    push cx
    mov cx, ax
    call fs_fat_find_free
    jc .fail
    push ax
    mov bx, 0xFFFF
    call fs_fat_set
    jc .fail_pop
    test cx, cx
    jz .flush
    pop bx
    push bx
    mov ax, cx
    call fs_fat_set
    jc .fail_pop
.flush:
    call fs_fat_flush
    jc .fail_pop
    pop ax
    pop cx
    pop bx
    clc
    ret
.fail_pop:
    pop ax
.fail:
    pop cx
    pop bx
    stc
    ret

; ========================================================================
; FS_SET_FILE_INFO - write a file's first cluster and length into its
; directory entry
;
; IN : AX = file name, BX = first cluster, CX = length low,
;      DX = length high
; OUT : CF = 1 on error
; ========================================================================
fs_set_file_info:
    pusha
    push es
    push ds
    pop es

    mov [.first], bx
    mov [.size_lo], cx
    mov [.size_hi], dx

    call string_string_uppercase
    call int_filename_convert
    jc .fail

    mov si, ax
    call fs_dir_find_fcb
    jc .fail

    mov ax, [.first]
    mov [di + 26], ax
    mov ax, [.size_lo]
    mov [di + 28], ax
    mov ax, [.size_hi]
    mov [di + 30], ax
    call fs_dir_write_found
    jc .fail

    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

.first   dw 0
.size_lo dw 0
.size_hi dw 0

; ========================================================================
; FS_WRITE_FILE - Writes a file to the current directory
; IN : AX = file name, BX = data address, CX = size
; OUT : CF = error flag
; ========================================================================
fs_write_file:
    pusha

    mov dx, ds
    xchg bx, cx
    xor di, di
    call fs_write_huge_file
    jc .failed

    popa
    clc
    ret

.failed:
    popa
    stc
    ret

; =========================================================================
; FS_FILE_EXISTS - Checks if a file exists in the current directory
; IN : AX = file name
; OUT : CF = 0 if exists, CF = 1 if not
; =======================================================================
fs_file_exists:
    pusha
    call string_string_uppercase
    call int_filename_convert
    jc .not_found
    mov si, ax
    call fs_dir_find_fcb
    jc .not_found
    popa
    clc
    ret
.not_found:
    popa
    stc
    ret

; ========================================================================
; FS_CREATE_FILE - Creates a file in the current directory
; IN : AX = file name (8.3 format)
; OUT : CF = error flag
; ========================================================================
fs_create_file:
    pusha
    push es
    push ds
    pop es

    call string_string_uppercase
    call int_filename_convert
    jc .fail

    mov si, ax
    mov di, .fcb_name
    mov cx, 11
    cld
    rep movsb

    mov si, .fcb_name
    call fs_dir_find_fcb
    jnc .fail

    call fs_dir_find_free_slot
    jc .fail

    push di
    mov si, .fcb_name
    mov cx, 11
    rep movsb
    xor al, al
    mov cx, 21
    rep stosb
    pop di

    mov word [di + 14], 0x7EC6
    mov word [di + 22], 0x7EC6

    call fs_dir_write_found
    jc .fail

    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

.fcb_name times 12 db 0

; =========================================================================
; FS_REMOVE_FILE - Removes a file from the current directory
; IN : AX = file name
; OUT : CF = error flag
; =========================================================================
fs_remove_file:
    pusha
    push es
    push ds
    pop es

    call string_string_uppercase
    call int_filename_convert
    jc .fail

    mov si, ax
    call fs_dir_find_fcb
    jc .fail

    test byte [di + 11], 0x10
    jnz .fail

    mov bx, [di + 26]
    mov byte [di], 0xE5
    inc di
    mov cx, 31
    xor al, al
    cld
    rep stosb

    call fs_dir_write_found
    jc .fail

    mov ax, bx
    call fs_free_chain
    jc .fail

    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

fs_rename_file:
    pusha
    push es
    push ds
    pop es

    mov [.new_ptr], bx
    call string_string_uppercase
    call int_filename_convert
    jc .fail
    mov si, ax
    mov di, .old_fcb
    mov cx, 11
    cld
    rep movsb

    mov ax, [.new_ptr]
    call string_string_uppercase
    call int_filename_convert
    jc .fail
    mov si, ax
    mov di, .new_fcb
    mov cx, 11
    rep movsb

    mov si, .old_fcb
    call fs_dir_find_fcb
    jc .fail

    mov si, .new_fcb
    mov cx, 11
    rep movsb

    call fs_dir_write_found
    jc .fail

    pop es
    popa
    clc
    ret

.fail:
    pop es
    popa
    stc
    ret

.new_ptr dw 0
.old_fcb times 12 db 0
.new_fcb times 12 db 0

; ========================================================================
; FS_GET_FILE_SIZE - Gets the size of a file from the current directory
; IN : AX = file name
; OUT : BX = size low
;       DX = size high
;       CX = first cluster
;       CF = error flag
; =======================================================================
fs_get_file_size:
    push ax
    push si
    push di
    push es
    push ds
    pop es

    call string_string_uppercase
    call int_filename_convert
    jc .fail

    mov si, ax
    call fs_dir_find_fcb
    jc .fail

    mov ax, [di + 22]
    mov [fs_last_ftime], ax
    mov ax, [di + 24]
    mov [fs_last_fdate], ax

    mov cx, [di + 26]
    mov bx, [di + 28]
    mov dx, [di + 30]

    pop es
    pop di
    pop si
    pop ax
    clc
    ret

.fail:
    pop es
    pop di
    pop si
    pop ax
    stc
    ret

fs_last_ftime dw 0
fs_last_fdate dw 0

fs_fatal_error:
    pusha
    mov si, ax
    call print_string_red
    call print_newline
    popa
    jmp get_cmd

int_filename_convert:
    pusha
    push es
    push ds
    pop es

    mov si, ax
    call string_string_length
    cmp ax, 12
    ja .failure
    test ax, ax
    je .failure

    mov di, .dest_string
    xor cx, cx

.copy_base:
    lodsb
    test al, al
    je .base_done
    cmp al, '.'
    je .base_done
    cmp cx, 8
    jae .failure
    stosb
    inc cx
    jmp .copy_base

.base_done:
    cmp cx, 8
    jae .copy_ext
.pad_base:
    mov byte [di], ' '
    inc di
    inc cx
    cmp cx, 8
    jb .pad_base

.copy_ext:
    xor cx, cx
    test al, al
    jz .pad_ext
.ext_loop:
    lodsb
    test al, al
    je .pad_ext
    cmp cx, 3
    jae .failure
    stosb
    inc cx
    jmp .ext_loop

.pad_ext:
    cmp cx, 3
    jae .terminate
.pad_ext_loop:
    mov byte [di], ' '
    inc di
    inc cx
    cmp cx, 3
    jb .pad_ext_loop

.terminate:
    mov byte [di], 0
    pop es
    popa
    mov ax, .dest_string
    clc
    ret

.failure:
    pop es
    popa
    stc
    ret

.dest_string times 16 db 0

; ========================================================================
; FS_DIR_FIND_FCB - Searches the current directory for an 11-byte FCB name
; IN : SI = pointer to 11-byte uppercase FCB name
; OUT : DI = entry in disk_buffer, [fs_found_lba_lo/hi] = sector LBA
;       CF = 1 if not found
; ========================================================================
fs_dir_find_fcb:
    push ax
    push bx
    push cx
    push dx

    call fs_dir_first_lba

.sec_loop:
    mov [fs_found_lba_lo], ax
    mov [fs_found_lba_hi], dx
    call fs_read_buf
    jc .not_found

    mov di, disk_buffer
    mov cx, 16

.ent_loop:
    mov bl, [di]
    test bl, bl
    jz .not_found
    cmp bl, 0xE5
    je .next_ent

    mov bl, [di + 11]
    cmp bl, 0x0F
    je .next_ent
    test bl, 0x08
    jnz .next_ent

    push cx
    push si
    push di
    mov cx, 11
.cmp_char:
    mov al, [di]
    cmp al, 'a'
    jb .no_up
    cmp al, 'z'
    ja .no_up
    sub al, 32
.no_up:
    cmp al, [si]
    jne .cmp_miss
    inc si
    inc di
    loop .cmp_char
    pop di
    pop si
    pop cx
    jmp .found

.cmp_miss:
    pop di
    pop si
    pop cx

.next_ent:
    add di, 32
    loop .ent_loop

    mov ax, [fs_found_lba_lo]
    mov dx, [fs_found_lba_hi]
    call fs_dir_next_lba
    jnc .sec_loop

.not_found:
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.found:
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

; ========================================================================
; FS_DIR_FIND_FREE_SLOT - Finds a free directory slot, growing a subdir
; OUT : DI = slot in disk_buffer, [fs_found_lba_lo/hi] = sector LBA
;       CF = 1 if the directory or volume is full
; ========================================================================
fs_dir_find_free_slot:
    push ax
    push bx
    push cx
    push dx

    call fs_dir_first_lba

.sec_loop:
    mov [fs_found_lba_lo], ax
    mov [fs_found_lba_hi], dx
    call fs_read_buf
    jc .fail

    mov di, disk_buffer
    mov cx, 16
.ent_loop:
    mov bl, [di]
    test bl, bl
    jz .found
    cmp bl, 0xE5
    je .found
    add di, 32
    loop .ent_loop

    mov ax, [fs_found_lba_lo]
    mov dx, [fs_found_lba_hi]
    call fs_dir_next_or_grow_lba
    jnc .sec_loop

.fail:
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.found:
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

fs_dir_write_found:
    push ax
    push dx
    mov ax, [fs_found_lba_lo]
    mov dx, [fs_found_lba_hi]
    call fs_write_buf
    pop dx
    pop ax
    ret

fs_dir_last_clus dw 0
fs_found_lba_lo  dw 0
fs_found_lba_hi  dw 0

; ========================================================================
; FS_SECTOR_RUN - read a run of sectors from the mounted volume
;
; IN : DX:AX = first volume-relative LBA
;      CX    = sectors
;      ES:BX = buffer
; OUT : CF = 1 if the run could not be read
; ========================================================================
fs_sector_run:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    jcxz .done
.loop:
    push ax
    mov ax, es
    shl ax, 4
    add ax, bx
    cmp ax, 0xFE00
    pop ax
    ja .staged

    call fs_read_lba
    jc .fail
    jmp .next

.staged:
    push es
    push bx
    mov si, FS_STAGE_SEG
    mov es, si
    mov bx, FS_STAGE_OFF
    call fs_read_lba
    pop bx
    pop es
    jc .fail

    push ds
    push cx
    mov si, FS_STAGE_SEG
    mov ds, si
    mov si, FS_STAGE_OFF
    mov di, bx
    mov cx, 256
    cld
    rep movsw
    pop cx
    pop ds

.next:
    add bx, 512
    jnc .no_wrap
    push ax
    mov ax, es
    add ax, 0x1000
    mov es, ax
    pop ax
.no_wrap:
    add ax, 1
    adc dx, 0
    loop .loop

.done:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.fail:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

; ========================================================================
; FS_SECTOR_WRITE_RUN - Write a run of sectors to the mounted volume
;
; IN : DX:AX = first volume-relative LBA
;      CX = sectors, ES:BX = buffer
; OUT : CF = 1 if the run could not be written
; ========================================================================
fs_sector_write_run:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es

    jcxz .done
.loop:
    push ax
    mov ax, es
    shl ax, 4
    add ax, bx
    cmp ax, 0xFE00
    pop ax
    ja .staged

    call fs_write_lba
    jc .fail
    jmp .next

.staged:
    push ds
    push es
    push cx
    mov si, bx
    push es
    pop ds
    mov di, FS_STAGE_SEG
    mov es, di
    mov di, FS_STAGE_OFF
    mov cx, 256
    cld
    rep movsw
    pop cx
    pop es
    pop ds

    push es
    push bx
    mov si, FS_STAGE_SEG
    mov es, si
    mov bx, FS_STAGE_OFF
    call fs_write_lba
    pop bx
    pop es
    jc .fail

.next:
    add bx, 512
    jnc .no_wrap
    push ax
    mov ax, es
    add ax, 0x1000
    mov es, ax
    pop ax
.no_wrap:
    add ax, 1
    adc dx, 0
    loop .loop

.done:
    call fs_fat_invalidate
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.fail:
    call fs_fat_invalidate
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_reset_floppy:
    push ax
    push dx
    xor ax, ax
    mov dl, [cs:current_disk]
    stc
    int 0x13
    pop dx
    pop ax
    ret

; ========================================================================
; FS_READ_LBA / FS_WRITE_LBA - Read or write one volume-relative sector
; IN : DX:AX = volume-relative LBA
;      ES:BX = buffer
; OUT : CF = 1 only if every attempt failed
; ========================================================================
fs_read_lba:
    push ax
    push dx
    add ax, [cs:fs_part_lba_lo]
    adc dx, [cs:fs_part_lba_hi]
    mov byte [cs:fs_io_op], 0
    call fs_io_raw_lba
    pop dx
    pop ax
    ret

fs_write_lba:
    push ax
    push dx
    add ax, [cs:fs_part_lba_lo]
    adc dx, [cs:fs_part_lba_hi]
    mov byte [cs:fs_io_op], 1
    call fs_io_raw_lba
    pop dx
    pop ax
    ret

fs_read_raw_lba:
    mov byte [cs:fs_io_op], 0
    jmp fs_io_raw_lba

fs_read_buf:
    push es
    push bx
    push cs
    pop es
    mov bx, disk_buffer
    call fs_read_lba
    pop bx
    pop es
    ret

fs_write_buf:
    push es
    push bx
    push cs
    pop es
    mov bx, disk_buffer
    call fs_write_lba
    pop bx
    pop es
    ret

fs_io_raw_lba:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds

    push cs
    pop ds
    mov [.lba_lo], ax
    mov [.lba_hi], dx
    mov [.buf_off], bx
    mov byte [.tries], 5

.attempt:
    cmp byte [current_disk], 0x80
    jb .chs
    cmp byte [fs_lba_ok], 0
    je .chs

    mov word [fs_dap + 0], 0x0010
    mov word [fs_dap + 2], 1
    mov ax, [.buf_off]
    mov [fs_dap + 4], ax
    mov [fs_dap + 6], es
    mov ax, [.lba_lo]
    mov [fs_dap + 8], ax
    mov ax, [.lba_hi]
    mov [fs_dap + 10], ax
    mov word [fs_dap + 12], 0
    mov word [fs_dap + 14], 0

    mov si, fs_dap
    mov dl, [current_disk]
    mov ax, 0x4200
    cmp byte [fs_io_op], 0
    je .do_int13
    mov ax, 0x4300
    jmp .do_int13

.chs:
    mov bx, [SecsPerTrack]
    test bx, bx
    jz .fail
    mov cx, [.lba_lo]
    mov ax, [.lba_hi]
    xor dx, dx
    div bx
    xchg ax, cx
    div bx
    inc dl
    mov si, dx

    mov bx, [Sides]
    test bx, bx
    jz .fail
    cmp cx, bx
    jae .fail
    mov dx, cx
    div bx
    cmp ax, 1024
    jae .fail

    mov dh, dl
    mov cx, si
    mov ch, al
    shl ah, 6
    or cl, ah
    mov bx, [.buf_off]
    mov dl, [current_disk]
    mov ax, 0x0201
    cmp byte [fs_io_op], 0
    je .do_int13
    mov ax, 0x0301

.do_int13:
    stc
    int 0x13
    jnc .ok

    dec byte [.tries]
    jz .fail
    call fs_reset_floppy
    jmp .attempt

.ok:
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.fail:
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.lba_lo  dw 0
.lba_hi  dw 0
.buf_off dw 0
.tries   db 0
fs_io_op db 0
fs_dap   times 16 db 0

; ========================================================================
; FS_DIR_FIRST_LBA / FS_DIR_NEXT_LBA - Steps one sector along a directory
; IN : DX:AX = LBA of the current directory sector
; OUT : DX:AX = LBA of the next one
;       CF = 1 once the directory ends
; ========================================================================
fs_dir_first_lba:
    mov ax, [current_dir_cluster]
    test ax, ax
    jnz fs_cluster_lba
    mov ax, [fs_root_lba]
    xor dx, dx
    ret

fs_dir_next_lba:
    cmp word [current_dir_cluster], 0
    jne fs_subdir_next_lba

    push bx
    inc ax
    mov bx, [fs_root_lba]
    add bx, [fs_root_secs]
    cmp ax, bx
    jae .root_end
    xor dx, dx
    pop bx
    clc
    ret
.root_end:
    pop bx
    stc
    ret

fs_subdir_next_lba:
    push bx
    push si
    push di

    mov si, ax
    mov di, dx

    sub ax, [fs_data_lba]
    sbb dx, 0
    jb .end
    cmp dx, [fs_spc]
    jae .end
    div word [fs_spc]

    inc dx
    cmp dx, [fs_spc]
    jb .same_clus

    add ax, 2
    mov [fs_dir_last_clus], ax
    call fs_fat_next_cluster
    jc .end
    call fs_cluster_lba
    pop di
    pop si
    pop bx
    clc
    ret

.same_clus:
    mov ax, si
    mov dx, di
    add ax, 1
    adc dx, 0
    pop di
    pop si
    pop bx
    clc
    ret

.end:
    pop di
    pop si
    pop bx
    stc
    ret

; ========================================================================
; FS_DIR_NEXT_OR_GROW_LBA - Step along a directory, growing subdir on EOF
; IN : DX:AX = LBA of the current directory sector
; OUT : DX:AX = LBA of the next directory sector (freshly zeroed if new)
;       CF = 1 if the disk is full or an I/O error occurred
; ========================================================================
fs_dir_next_or_grow_lba:
    cmp word [current_dir_cluster], 0
    je fs_dir_next_lba

    call fs_subdir_next_lba
    jnc .ok

    push bx
    push cx
    push di
    push es

    mov ax, [fs_dir_last_clus]
    call fs_extend_chain
    jc .fail

    push ax
    push ds
    pop es
    mov di, disk_buffer
    mov cx, 256
    xor ax, ax
    cld
    rep stosw
    pop ax

    call fs_cluster_lba
    mov [.new_lo], ax
    mov [.new_hi], dx
    mov cx, [fs_spc]
.zero_loop:
    call fs_write_buf
    jc .fail
    add ax, 1
    adc dx, 0
    loop .zero_loop

    mov ax, [.new_lo]
    mov dx, [.new_hi]
    pop es
    pop di
    pop cx
    pop bx
.ok:
    clc
    ret

.fail:
    pop es
    pop di
    pop cx
    pop bx
    stc
    ret

.new_lo dw 0
.new_hi dw 0

; ========================================================================
; FS_CLUSTER_LBA - First sector of a cluster on the mounted volume
; IN : AX = cluster number
; OUT : DX:AX = volume-relative LBA
;
; NOTE: on a floppy this is the familiar cluster + 31, but a hard disk
; is formatted with several sectors to a cluster, so the multiply has
; to stay.
; ========================================================================
fs_cluster_lba:
    cmp ax, 2
    jae .ok
    mov ax, 2
.ok:
    sub ax, 2
    mul word [fs_spc]
    add ax, [fs_data_lba]
    adc dx, 0
    ret

; ========================================================================
; FS_FAT_NEXT_CLUSTER - Follows the FAT12/FAT16 chain one link along
; IN : AX = cluster
; OUT : AX = next cluster
;       CF = 1 at the end of the chain
; ========================================================================
fs_fat_next_cluster:
    push bx
    call fs_fat_get_raw
    jc .end
    cmp ax, 2
    jb .end
    cmp byte [fs_is_fat16], 0
    jne .chk16
    cmp ax, 0x0FF8
    jae .end
    jmp .valid
.chk16:
    cmp ax, 0xFFF8
    jae .end
.valid:
    mov bx, [fs_total_clus]
    inc bx
    cmp ax, bx
    ja .end
    pop bx
    clc
    ret
.end:
    pop bx
    stc
    ret

fat_cache_sec   dw 0xFFFF
fat_cache_disk  db 0xFF
fat_cache_dirty db 0
fat_cache_two   db 0
fs_alloc_hint   dw 2

fs_fat_invalidate:
    mov word [fat_cache_sec], 0xFFFF
    mov byte [fat_cache_disk], 0xFF
    mov byte [fat_cache_dirty], 0
    mov byte [fat_cache_two], 0
    mov word [fs_alloc_hint], 2
    ret

fs_fat_flush:
    cmp byte [fat_cache_dirty], 0
    jne .do_flush
    clc
    ret

.do_flush:
    push ax
    push bx
    push cx
    push dx
    push es

    push ds
    pop es
    xor cx, cx

.copy_loop:
    mov al, [fs_num_fats]
    xor ah, ah
    cmp cx, ax
    jae .flushed

    mov ax, cx
    mul word [fs_fat_secs]
    add ax, [fs_fat_lba]
    adc dx, 0
    add ax, [fat_cache_sec]
    adc dx, 0

    test byte [fat_cache_dirty], 0x01
    jz .check_sec1
    mov bx, FAT_CACHE_OFF
    call fs_write_lba
    jc .flush_fail

.check_sec1:
    test byte [fat_cache_dirty], 0x02
    jz .next_copy
    cmp byte [fat_cache_two], 0
    je .next_copy
    add ax, 1
    adc dx, 0
    mov bx, FAT_CACHE_OFF + 512
    call fs_write_lba
    jc .flush_fail

.next_copy:
    inc cx
    jmp .copy_loop

.flushed:
    mov byte [fat_cache_dirty], 0
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.flush_fail:
    call fs_fat_invalidate
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_fat_ensure:
    push ax
    push bx
    push dx
    push es

    cmp ax, [fat_cache_sec]
    jne .miss
    mov dl, [current_disk]
    cmp dl, [fat_cache_disk]
    je .hit

.miss:
    mov [.want_sec], ax
    call fs_fat_flush
    jc .err

    push ds
    pop es
    mov ax, [.want_sec]
    xor dx, dx
    add ax, [fs_fat_lba]
    adc dx, 0
    mov bx, FAT_CACHE_OFF
    call fs_read_lba
    jc .err

    mov ax, [.want_sec]
    mov [fat_cache_sec], ax
    mov dl, [current_disk]
    mov [fat_cache_disk], dl
    mov byte [fat_cache_dirty], 0
    mov byte [fat_cache_two], 0

    cmp byte [fs_is_fat16], 0
    jne .hit
    inc ax
    cmp ax, [fs_fat_secs]
    jae .hit
    xor dx, dx
    add ax, [fs_fat_lba]
    adc dx, 0
    mov bx, FAT_CACHE_OFF + 512
    call fs_read_lba
    jc .err
    mov byte [fat_cache_two], 1

.hit:
    pop es
    pop dx
    pop bx
    pop ax
    clc
    ret

.err:
    mov word [fat_cache_sec], 0xFFFF
    pop es
    pop dx
    pop bx
    pop ax
    stc
    ret

.want_sec dw 0

fs_fat_get_raw:
    push bx
    push cx
    push dx

    cmp byte [fs_is_fat16], 0
    jne .fat16

    mov dx, ax
    mov bx, ax
    shr bx, 1
    add bx, ax
    mov ax, bx
    mov cl, 9
    shr ax, cl
    and bx, 0x01FF
    call fs_fat_ensure
    jc .err

    mov ax, [FAT_CACHE_OFF + bx]
    test dl, 1
    jz .fat12_even
    mov cl, 4
    shr ax, cl
    jmp .ok
.fat12_even:
    and ax, 0x0FFF
    jmp .ok

.fat16:
    mov bx, ax
    mov al, ah
    xor ah, ah
    xor bh, bh
    shl bx, 1
    call fs_fat_ensure
    jc .err
    mov ax, [FAT_CACHE_OFF + bx]

.ok:
    pop dx
    pop cx
    pop bx
    clc
    ret

.err:
    pop dx
    pop cx
    pop bx
    stc
    ret

fs_fat_set:
    push ax
    push bx
    push cx
    push dx

    cmp byte [fs_is_fat16], 0
    jne .set16

    and bx, 0x0FFF
    mov dx, ax
    mov cx, ax
    shr cx, 1
    add cx, ax
    mov ax, cx
    push cx
    mov cl, 9
    shr ax, cl
    pop cx
    and cx, 0x01FF
    call fs_fat_ensure
    jc .err

    push bx
    mov bx, cx
    mov ax, [FAT_CACHE_OFF + bx]
    pop cx
    test dl, 1
    jz .set12_even
    and ax, 0x000F
    shl cx, 4
    or ax, cx
    jmp .store12
.set12_even:
    and ax, 0xF000
    or ax, cx
.store12:
    mov [FAT_CACHE_OFF + bx], ax
    or byte [fat_cache_dirty], 0x01
    cmp bx, 511
    jb .ok
    or byte [fat_cache_dirty], 0x02
    jmp .ok

.set16:
    mov cx, bx
    mov bx, ax
    mov al, ah
    xor ah, ah
    xor bh, bh
    shl bx, 1
    call fs_fat_ensure
    jc .err
    mov [FAT_CACHE_OFF + bx], cx
    or byte [fat_cache_dirty], 0x01

.ok:
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.err:
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

fs_fat_find_free:
    push bx
    push cx
    push dx

    mov bx, [fs_total_clus]
    add bx, 2
    mov cx, [fs_alloc_hint]
    cmp cx, 2
    jb .reset_hint
    cmp cx, bx
    jb .scan1
.reset_hint:
    mov cx, 2

.scan1:
    cmp cx, bx
    jae .wrap
    mov ax, cx
    call fs_fat_get_raw
    jc .fail
    test ax, ax
    jz .found
    inc cx
    jmp .scan1

.wrap:
    mov dx, [fs_alloc_hint]
    cmp dx, bx
    jbe .wrap_lim_ok
    mov dx, bx
.wrap_lim_ok:
    mov cx, 2
.scan2:
    cmp cx, dx
    jae .fail
    mov ax, cx
    call fs_fat_get_raw
    jc .fail
    test ax, ax
    jz .found
    inc cx
    jmp .scan2

.found:
    mov ax, cx
    inc cx
    mov [fs_alloc_hint], cx
    pop dx
    pop cx
    pop bx
    clc
    ret

.fail:
    pop dx
    pop cx
    pop bx
    stc
    ret

fs_free_chain:
    cmp ax, 2
    jae .start
    clc
    ret

.start:
    push ax
    push bx
    push cx
    push dx

    mov cx, [fs_total_clus]
    inc cx

.loop:
    cmp ax, 2
    jb .flush
    cmp ax, cx
    ja .flush

    cmp ax, [fs_alloc_hint]
    jae .keep_hint
    mov [fs_alloc_hint], ax
.keep_hint:
    mov dx, ax
    call fs_fat_get_raw
    jc .err
    push ax
    mov ax, dx
    xor bx, bx
    call fs_fat_set
    pop ax
    jc .err

    cmp byte [fs_is_fat16], 0
    jne .chk16
    cmp ax, 0x0FF8
    jb .loop
    jmp .flush
.chk16:
    cmp ax, 0xFFF8
    jb .loop

.flush:
    call fs_fat_flush
    jc .err
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.err:
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

; ========================================================================
; FS_CLUS_TO_KB - Converts a cluster count into kilobytes
; IN : AX = clusters
; OUT : DX:AX = kilobytes
; ========================================================================
fs_clus_to_kb:
    mul word [fs_spc]
    shr dx, 1
    rcr ax, 1
    ret

fs_free_space:
    push bx
    push cx
    push si

    xor si, si
    mov cx, 2
    mov bx, [fs_total_clus]
    add bx, 2

.loop:
    cmp cx, bx
    jae .done
    mov ax, cx
    call fs_fat_get_raw
    jc .done
    test ax, ax
    jnz .next
    inc si
.next:
    inc cx
    jmp .loop

.done:
    mov ax, si
    pop si
    pop cx
    pop bx
    ret

; =========================================================================
; FS_CREATE_DIRECTORY - Creates a new directory
; IN : AX = pointer to directory name
; OUT : CF = 0 if successful, CF = 1 if error
; ======================================================================
fs_create_directory:
    pusha
    push es
    push ds
    pop es

    mov si, ax
    mov di, .dir_name_buf
    call string_string_copy

    mov ax, .dir_name_buf
    call string_string_uppercase
    call int_dirname_convert
    jc .failure

    mov si, ax
    mov di, .name_fcb
    mov cx, 11
    cld
    rep movsb

    mov si, .name_fcb
    call fs_dir_find_fcb
    jnc .failure

    call fs_dir_find_free_slot
    jc .failure

    sub di, disk_buffer
    mov [.entry_off], di
    mov ax, [fs_found_lba_lo]
    mov [.parent_lo], ax
    mov ax, [fs_found_lba_hi]
    mov [.parent_hi], ax

    xor ax, ax
    call fs_extend_chain
    jc .failure
    mov [.cluster], ax

    mov di, disk_buffer
    mov cx, 256
    xor ax, ax
    rep stosw

    mov di, disk_buffer
    mov byte [di], '.'
    inc di
    mov cx, 10
    mov al, ' '
    rep stosb
    mov byte [di], 0x10
    mov ax, [.cluster]
    mov [disk_buffer + 26], ax

    mov di, disk_buffer + 32
    mov byte [di], '.'
    mov byte [di + 1], '.'
    add di, 2
    mov cx, 9
    mov al, ' '
    rep stosb
    mov byte [di], 0x10
    mov ax, [current_dir_cluster]
    mov [disk_buffer + 32 + 26], ax

    mov ax, [.cluster]
    call fs_cluster_lba
    mov [.dir_lo], ax
    mov [.dir_hi], dx
    call fs_write_buf
    jc .fail_free

    mov di, disk_buffer
    mov cx, 256
    xor ax, ax
    rep stosw

    mov cx, [fs_spc]
    dec cx
    jz .reload_parent
    mov ax, [.dir_lo]
    mov dx, [.dir_hi]
.blank_rest:
    add ax, 1
    adc dx, 0
    call fs_write_buf
    jc .fail_free
    loop .blank_rest

.reload_parent:
    mov ax, [.parent_lo]
    mov dx, [.parent_hi]
    call fs_read_buf
    jc .fail_free

    mov di, disk_buffer
    add di, [.entry_off]
    push di
    mov si, .name_fcb
    mov cx, 11
    rep movsb
    xor al, al
    mov cx, 21
    rep stosb
    pop di

    mov byte [di + 11], 0x10
    mov ax, [.cluster]
    mov [di + 26], ax

    mov ax, [.parent_lo]
    mov dx, [.parent_hi]
    call fs_write_buf
    jc .fail_free

    pop es
    popa
    clc
    ret

.fail_free:
    mov ax, [.cluster]
    call fs_free_chain

.failure:
    pop es
    popa
    stc
    ret

.name_fcb     times 12 db 0
.cluster      dw 0
.entry_off    dw 0
.parent_lo    dw 0
.parent_hi    dw 0
.dir_lo       dw 0
.dir_hi       dw 0
.dir_name_buf times 32 db 0

; ========================================================================
; FS_IS_DIRECTORY - Checks if an element is a directory
; IN : AX = pointer to name
; OUT : CF = 0 if directory, CF = 1 if file, or not found
; AL = file attributes
; =======================================================================
fs_is_directory:
    pusha
    push es
    push ds
    pop es

    call string_string_uppercase
    call int_filename_convert
    jc .not_dir

    mov si, ax
    call fs_dir_find_fcb
    jc .not_dir

    mov al, [di + 11]
    test al, 0x10
    jz .not_dir

    mov [.tmp_attr], al
    pop es
    popa
    mov al, [.tmp_attr]
    clc
    ret

.not_dir:
    pop es
    popa
    stc
    ret

.tmp_attr db 0

; ======================================================================
; INT_DIRNAME_CONVERT - Converts a directory name to FAT 8.3 format
; Automatically adds the .DIR extension if it does not exist
; IN : AX = pointer to the directory name
; OUT : AX = pointer to the converted name (8.3 format)
; CF = 0 on success, CF = 1 on error
; =======================================================================
int_dirname_convert:
    mov [.src_ptr], ax
    pusha
    push es
    push ds
    pop es

    mov si, ax
    call string_string_length
    test ax, ax
    je .failure

    mov dx, ax
    mov di, .dest_string
    xor cx, cx
    mov si, [.src_ptr]

    push si
    xor bx, bx
.check_dot:
    lodsb
    test al, al
    je .no_dot_in_name
    cmp al, '.'
    je .has_dot_in_name
    jmp .check_dot
.has_dot_in_name:
    mov bx, 1
.no_dot_in_name:
    pop si

    test bx, bx
    jne .has_extension

.copy_name_only:
    lodsb
    test al, al
    je .add_dir_extension
    cmp cx, 8
    jae .failure
    stosb
    inc cx
    jmp .copy_name_only

.add_dir_extension:
    cmp cx, 8
    jae .write_dir_ext
.pad_name:
    mov byte [di], ' '
    inc di
    inc cx
    cmp cx, 8
    jb .pad_name

.write_dir_ext:
    mov byte [di], 'D'
    mov byte [di + 1], 'I'
    mov byte [di + 2], 'R'
    mov byte [di + 3], 0
    pop es
    popa
    mov ax, .dest_string
    clc
    ret

.has_extension:
    mov si, [.src_ptr]
    xor cx, cx
.copy_loop:
    lodsb
    test al, al
    je .failure
    cmp al, '.'
    je .extension_found
    cmp cx, 8
    jae .failure
    stosb
    inc cx
    jmp .copy_loop

.extension_found:
    test cx, cx
    je .failure
    cmp cx, 8
    jae .do_extension
.add_spaces:
    mov byte [di], ' '
    inc di
    inc cx
    cmp cx, 8
    jb .add_spaces

.do_extension:
    xor cx, cx
.ext_char:
    lodsb
    test al, al
    je .pad_short_ext
    cmp cx, 3
    jae .failure
    stosb
    inc cx
    jmp .ext_char
.pad_short_ext:
    test cx, cx
    jz .failure
.pad_ext2:
    cmp cx, 3
    jae .ext_done
    mov byte [di], ' '
    inc di
    inc cx
    jmp .pad_ext2
.ext_done:
    mov byte [di], 0
    pop es
    popa
    mov ax, .dest_string
    clc
    ret

.failure:
    pop es
    popa
    stc
    ret

.src_ptr     dw 0
.dest_string times 13 db 0

; ========================================================================
; FS_REMOVE_DIRECTORY - Removes an empty directory
; IN : AX = pointer to the directory name
; OUT : CF = 0 if successful, CF = 1 if error
; ======================================================================
fs_remove_directory:
    pusha
    push es
    push ds
    pop es

    mov si, ax
    mov di, .orig_name
    call string_string_copy

    mov ax, .orig_name
    call string_string_uppercase
    call int_dirname_convert
    jc .failure

    mov si, ax
    mov di, .name_fcb
    mov cx, 11
    cld
    rep movsb

    mov si, .name_fcb
    call fs_dir_find_fcb
    jc .failure

    test byte [di + 11], 0x10
    jz .failure

    mov ax, [di + 26]
    cmp ax, 2
    jb .failure
    mov [.cluster], ax

    sub di, disk_buffer
    mov [.entry_off], di
    mov ax, [fs_found_lba_lo]
    mov [.parent_lo], ax
    mov ax, [fs_found_lba_hi]
    mov [.parent_hi], ax

    mov ax, [.cluster]
    call fs_cluster_lba
    mov byte [.first_sec], 1

.chk_sec:
    mov [.scan_lo], ax
    mov [.scan_hi], dx
    call fs_read_buf
    jc .failure

    mov si, disk_buffer
    mov cx, 16
    cmp byte [.first_sec], 0
    je .chk_ent
    mov byte [.first_sec], 0
    mov si, disk_buffer + 64
    mov cx, 14

.chk_ent:
    mov al, [si]
    test al, al
    jz .is_empty
    cmp al, 0xE5
    jne .failure
    add si, 32
    loop .chk_ent

    mov ax, [.scan_lo]
    mov dx, [.scan_hi]
    call fs_subdir_next_lba
    jnc .chk_sec

.is_empty:
    mov ax, [.parent_lo]
    mov dx, [.parent_hi]
    call fs_read_buf
    jc .failure

    mov di, disk_buffer
    add di, [.entry_off]
    mov byte [di], 0xE5
    inc di
    mov cx, 31
    xor al, al
    rep stosb

    mov ax, [.parent_lo]
    mov dx, [.parent_hi]
    call fs_write_buf
    jc .failure

    mov ax, [.cluster]
    call fs_free_chain
    jc .failure

    pop es
    popa
    clc
    ret

.failure:
    pop es
    popa
    stc
    ret

.name_fcb  times 12 db 0
.cluster   dw 0
.entry_off dw 0
.parent_lo dw 0
.parent_hi dw 0
.scan_lo   dw 0
.scan_hi   dw 0
.first_sec db 0
.orig_name times 32 db 0

; =========================================================================
; FS_CHANGE_DIRECTORY - Changes the current directory
; IN : AX = pointer to the directory name (single component, e.g. "BIN.DIR")
; OUT : CF = 0 if successful, CF = 1 if error
;       Updates current_dir_cluster and appends to current_directory path
; =======================================================================
fs_change_directory:
    pusha
    push es
    push ds
    pop es

    mov si, ax
    cmp word [si], '..'
    jne .not_parent
    cmp byte [si + 2], 0
    jne .not_parent
    call fs_parent_directory
    jc .failure
    pop es
    popa
    clc
    ret

.not_parent:
    ; Save uppercased name before 8.3 conversion
    mov di, .cd_orig_name
    call string_string_copy
    mov ax, .cd_orig_name
    call string_string_uppercase

    push ax
    call string_string_length
    cmp ax, 12
    pop ax
    ja .failure

    call int_filename_convert
    jc .failure

    mov si, ax
    call fs_dir_find_fcb
    jc .failure

    test byte [di + 11], 0x10
    jz .failure
    mov ax, [di + 26]
    cmp ax, 2
    jb .failure

    mov [current_dir_cluster], ax

    ; Append directory name to current_directory path
    mov di, current_directory
    cmp byte [di], 0
    je .append_name
.find_end:
    cmp byte [di], 0
    je .add_sep
    inc di
    jmp .find_end
.add_sep:
    mov byte [di], '/'
    inc di

.append_name:
    mov si, .cd_orig_name
.copy_name:
    lodsb
    stosb
    test al, al
    jnz .copy_name

    pop es
    popa
    clc
    ret

.failure:
    pop es
    popa
    stc
    ret

.cd_orig_name times 16 db 0

; =========================================================================
; FS_PARENT_DIRECTORY - Go to the parent directory
; OUT : CF = 0 if successful, CF = 1 if already in the root
; =========================================================================
fs_parent_directory:
    pusha
    push es
    push ds
    pop es

    mov ax, [current_dir_cluster]
    test ax, ax
    jz .already_root

    call fs_cluster_lba
    call fs_read_buf
    jc .reset_root

    mov di, disk_buffer + 32
    cmp word [di], '..'
    jne .reset_root

    mov ax, [di + 26]
    mov [current_dir_cluster], ax

    mov si, current_directory
    xor bx, bx
.pd_scan:
    cmp byte [si], 0
    je .pd_scan_done
    cmp byte [si], '/'
    jne .pd_not_sep
    mov bx, si
.pd_not_sep:
    inc si
    jmp .pd_scan

.pd_scan_done:
    test bx, bx
    jz .pd_clear_all
    mov byte [bx], 0
    jmp .pd_done
.pd_clear_all:
    mov byte [current_directory], 0

.pd_done:
    pop es
    popa
    clc
    ret

.reset_root:
    mov word [current_dir_cluster], 0
    mov byte [current_directory], 0
.already_root:
    pop es
    popa
    stc
    ret

save_current_dir:
    pusha
    push ds
    push es
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax
    cld
    mov al, [current_disk]
    mov [saved_disk], al
    mov al, [current_drive_char]
    mov [saved_drive_char], al
    mov ax, [current_dir_cluster]
    mov [saved_dir_cluster], ax

    mov si, current_directory
    mov di, save_dir_buffer
.copy_path:
    lodsb
    stosb
    test al, al
    jnz .copy_path

    pop es
    pop ds
    popa
    ret

restore_current_dir:
    pusha
    push ds
    push es
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax
    cld
    mov al, [saved_disk]
    mov [current_disk], al
    mov al, [saved_drive_char]
    mov [current_drive_char], al
    mov ax, [saved_dir_cluster]
    mov [current_dir_cluster], ax

    call fs_update_geometry

    mov si, save_dir_buffer
    mov di, current_directory
.copy_path:
    lodsb
    stosb
    test al, al
    jnz .copy_path

    pop es
    pop ds
    popa
    ret

enter_bin_dir:
    pusha
    mov ax, bin_dir_name
    call fs_change_directory
    popa
    ret

cd_internal:
    pusha
    mov ax, si
    call fs_change_directory
    popa
    ret

; ==================================================================
; FS_INIT_DRIVES - Detects every available drive
; OUT: Fills drives_table / drive_count
; ==================================================================
fs_init_drives:
    pusha
    push es
    mov byte [drive_count], 0
    mov byte [.next_hdd], 'C'
    mov di, drives_table

    ; --- Floppy slots 0x00 and 0x01 ---
    mov dl, 0x00
    call .probe_present
    jc .floppy_b
    mov dl, 0x00
    call .floppy_kind
    call .add_drive
.floppy_b:
    mov dl, 0x01
    call .probe_present
    jc .hdd_enum
    mov dl, 0x01
    call .floppy_kind
    call .add_drive
.hdd_enum:
    push es
    xor ax, ax
    mov es, ax
    xor di, di
    mov ah, 0x08
    mov dl, 0x80
    int 0x13
    pop es
    jc .hdd_count_bda
    xor ch, ch
    mov cl, dl
    jmp .hdd_count_ready
.hdd_count_bda:
    push ds
    xor ax, ax
    mov ds, ax
    mov al, [0x0475]
    pop ds
    xor ch, ch
    mov cl, al

.hdd_count_ready:
    xor ah, ah
    mov al, [drive_count]
    mov bx, 3
    mul bx
    mov di, drives_table
    add di, ax

    test cx, cx
    jz .done_init
    cmp cx, MAX_HDD
    jbe .hdd_loop_init
    mov cx, MAX_HDD
.hdd_loop_init:
    mov dl, 0x80
.hdd_loop:
    call .probe_present
    jc .hdd_skip
    mov dh, 2
    call .add_drive
.hdd_skip:
    inc dl
    cmp dl, 0x80 + MAX_HDD
    jae .done_init
    dec cx
    jnz .hdd_loop

.done_init:
    call fs_reset_floppy
    pop es
    popa
    ret

.floppy_kind:
    push ax
    push bx
    push cx
    push es
    push dx
    push ds
    pop es
    mov ax, 0x0201
    mov cx, 0x0001
    xor dh, dh
    mov bx, disk_buffer
    stc
    int 0x13
    pop dx
    mov dh, 1
    jc .fk_done
    cmp word [disk_buffer + 11], 512
    jne .fk_done
    cmp byte [disk_buffer + 21], 0xF8
    je .fk_hdd
    mov ax, [disk_buffer + 19]
    test ax, ax
    jnz .fk_size
    cmp word [disk_buffer + 34], 0
    jne .fk_hdd
    mov ax, [disk_buffer + 32]
.fk_size:
    cmp ax, 5760
    jbe .fk_done
.fk_hdd:
    mov dh, 2
.fk_done:
    pop es
    pop cx
    pop bx
    pop ax
    ret
.probe_present:
    push ax
    push bx
    push cx
    push dx
    push es
    push di
    xor ax, ax
    mov es, ax
    xor di, di
    mov ah, 0x08
    int 0x13
    jc .pp_absent
    test ah, ah
    jnz .pp_absent
    pop di
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret
.pp_absent:
    pop di
    pop es
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret
.add_drive:
    cmp byte [drive_count], MAX_DRIVES
    jae .ad_full
    mov al, dl
    add al, 'A'                   ; 0x00 -> A, 0x01 -> B
    cmp dh, 2
    jne .ad_store
    mov al, [.next_hdd]
    inc byte [.next_hdd]
.ad_store:
    mov [di], al
    mov [di + 1], dl
    mov [di + 2], dh
    add di, 3
    inc byte [drive_count]
.ad_full:
    ret
.next_hdd db 'C'

; ========================================================================
; FS_LIST_DRIVES - Prints available drives with filesystem details
; ========================================================================
fs_list_drives:
    pusha

    mov al, [current_disk]
    mov [.saved_disk], al

    call print_newline
    mov si, .header_msg
    call print_string_cyan
    call print_newline
    mov si, .separator
    call print_string
    call print_newline

    xor cx, cx
    mov cl, [drive_count]
    mov si, drives_table

.list_loop:
    test cx, cx
    jz .done_list

    push cx
    push si

    ; --- Print drive letter ---
    mov al, [si]
    mov ah, 0x0E
    int 0x10
    mov al, ':'
    mov ah, 0x0E
    int 0x10

    mov dl, [si + 1]
    mov [current_disk], dl
    mov al, [si + 2]
    mov [.drv_type], al

    mov si, .pad_drive
    call print_string

    ; --- Print drive type ---
    mov si, .type_floppy
    cmp byte [.drv_type], 1
    je .print_type
    mov si, .type_hdd
.print_type:
    call print_string

    call fs_mount_volume
    jc .unmounted

    ; --- Print filesystem ---
    mov si, .fs_fat12
    cmp byte [fs_is_fat16], 0
    je .print_fs
    mov si, .fs_fat16
.print_fs:
    call print_string

    call fs_free_space
    mov [.free_clus], ax

    ; --- Print Size column (MB for >= 32 MiB, else KB) ---
    cmp word [fs_total_secs_hi], 0
    jne .size_mb
    mov ax, [fs_total_secs_lo]
    shr ax, 1
    mov word [.unit_ptr], .kb_suffix
    jmp .emit_size
.size_mb:
    mov ax, [fs_total_secs_lo]
    mov dx, [fs_total_secs_hi]
    call .secs_to_mb
    mov word [.unit_ptr], .mb_suffix
.emit_size:
    call .print_val_col

    ; --- Print Used column ---
    mov ax, [fs_total_clus]
    sub ax, [.free_clus]
    jae .used_ok
    xor ax, ax
.used_ok:
    call fs_clus_to_kb
    test dx, dx
    jnz .used_mb
    cmp ax, 10240
    jae .used_mb
    call print_decimal
    mov si, .kb_suffix
    call print_string
    jmp .next_item

.used_mb:
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    shr dx, 1
    rcr ax, 1
    call print_decimal
    mov si, .mb_suffix
    call print_string
    jmp .next_item

.unmounted:
    mov si, .na_row
    call print_string

.next_item:
    pop si
    pop cx
    call print_newline
    add si, 3
    dec cx
    jmp .list_loop

.done_list:
    call print_newline
    mov al, [.saved_disk]
    mov [current_disk], al
    call fs_update_geometry
    popa
    ret

.secs_to_mb:
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    shr dx, 1
    rcr ax, 1
    shr dx, 1
    rcr ax, 1
    ret

.print_val_col:
    push bx
    push cx
    push si
    mov cx, 9
    mov bx, ax
    cmp bx, 10
    jb .pvc_num
    dec cx
    cmp bx, 100
    jb .pvc_num
    dec cx
    cmp bx, 1000
    jb .pvc_num
    dec cx
    cmp bx, 10000
    jb .pvc_num
    dec cx
.pvc_num:
    dec cx
    push cx
    call print_decimal
    mov si, [.unit_ptr]
    call print_string
    pop cx
    jcxz .pvc_done
.pvc_pad:
    mov ah, 0x0E
    mov al, ' '
    int 0x10
    loop .pvc_pad
.pvc_done:
    pop si
    pop cx
    pop bx
    ret

.header_msg     db 'Drive   Type          FS      Size       Used', 0
.separator      db '-----   ----          --      ----       ----', 0
.pad_drive      db '      ', 0
.type_floppy    db 'Floppy Disk   ', 0
.type_hdd       db 'Hard Disk     ', 0
.fs_fat12       db 'FAT12   ', 0
.fs_fat16       db 'FAT16   ', 0
.kb_suffix      db 'KB', 0
.mb_suffix      db 'MB', 0
.na_row         db 'N/A     N/A        N/A', 0
.saved_disk     db 0
.drv_type       db 0
.free_clus      dw 0
.unit_ptr       dw 0

; ==================================================================
; FS_DIR_SLOT - where a drive's remembered directory is kept
; IN : AL = drive letter
; OUT: DI = slot: a cluster word followed by 64 bytes of path
; ==================================================================
fs_dir_slot:
    push ax
    push bx
    sub al, 'A'
    cmp al, FS_DIR_SLOTS
    jb .in_range
    xor al, al
.in_range:
    xor ah, ah
    mov bx, 66
    mul bx
    mov di, drive_dirs
    add di, ax
    pop bx
    pop ax
    ret

FS_DIR_SLOTS equ 4
drive_dirs times FS_DIR_SLOTS * 66 db 0

; ========================================================================
; FS_CHANGE_DRIVE_LETTER - Switch drive by letter (AL = Char)
; IN: AL = Drive letter
; OUT: CF = 1 if error, 0 if success
; ========================================================================
fs_change_drive_letter:
    pusha
    push es

    cmp al, 'a'
    jb .find_drive
    cmp al, 'z'
    ja .find_drive
    sub al, 32

.find_drive:
    mov si, drives_table
    xor cx, cx
    mov cl, [drive_count]

.scan_loop:
    test cx, cx
    jz .not_found
    cmp al, [si]
    je .found
    add si, 3
    dec cx
    jmp .scan_loop

.found:
    mov bl, [si]
    cmp bl, [current_drive_char]
    je .same_drive

    push si
    mov al, [current_drive_char]
    call fs_dir_slot
    mov ax, [current_dir_cluster]
    mov [di], ax
    add di, 2
    push ds
    pop es
    mov si, current_directory
    mov cx, 64
    cld
    rep movsb
    pop si

    mov bl, [si + 1]
    mov [current_disk], bl
    mov bl, [si]
    mov [current_drive_char], bl

    mov al, bl
    call fs_dir_slot
    mov ax, [di]
    mov [current_dir_cluster], ax
    add di, 2
    push ds
    pop es
    push si
    mov si, di
    mov di, current_directory
    mov cx, 64
    cld
    rep movsb
    pop si

.same_drive:
    call fs_reset_floppy
    call fs_update_geometry

    pop es
    popa
    clc
    ret

.not_found:
    pop es
    popa
    stc
    ret

; ========================================================================
; FS_UPDATE_GEOMETRY - Reads Sector 0 (or MBR partition #1) to update layout
; ========================================================================
fs_update_geometry:
    pusha
    call fs_mount_volume
    jnc .ok
    call fs_set_floppy_layout
.ok:
    mov ax, [fs_total_clus]
    inc ax
    cmp [current_dir_cluster], ax
    jbe .dir_ok
    mov word [current_dir_cluster], 0
    mov byte [current_directory], 0
.dir_ok:
    popa
    ret

fs_mount_volume:
    pusha
    push es
    push ds
    pop es

    call fs_fat_invalidate
    call fs_set_floppy_layout

    xor ax, ax
    mov di, geo_bios
    mov cx, 4
    cld
    rep stosw

    call fs_reset_floppy

    cmp byte [current_disk], 0x80
    jb .query_chs
    mov ah, 0x41
    mov bx, 0x55AA
    mov dl, [current_disk]
    stc
    int 0x13
    jc .query_chs
    cmp bx, 0xAA55
    jne .query_chs
    test cl, 0x01
    jz .query_chs
    mov byte [fs_lba_ok], 1

.query_chs:
    push es
    xor ax, ax
    mov es, ax
    xor di, di
    mov ah, 0x08
    mov dl, [current_disk]
    int 0x13
    pop es
    jc .read_sec0
    test ah, ah
    jnz .read_sec0
    and cl, 0x3F
    jz .read_sec0
    xor ch, ch
    mov [geo_bios], cx
    xor ax, ax
    mov al, dh
    inc ax
    cmp ax, 255
    jbe .heads_ok
    mov ax, 255
.heads_ok:
    mov [geo_bios + 2], ax
    cmp byte [current_disk], 0x80
    jb .read_sec0
    mov [SecsPerTrack], cx
    mov [Sides], ax

.read_sec0:
    xor ax, ax
    xor dx, dx
    mov bx, disk_buffer
    call fs_read_raw_lba
    jc .fail

    call fs_layout_from_bpb
    jnc .mounted

    cmp word [disk_buffer + 0x1FE], 0xAA55
    jne .fail
    mov si, disk_buffer + 0x1BE
    mov cx, 4
.mbr_scan:
    mov al, [si + 4]
    cmp al, 0x01
    je .mbr_try
    cmp al, 0x04
    je .mbr_try
    cmp al, 0x06
    je .mbr_try
    cmp al, 0x0E
    je .mbr_try
    add si, 16
    loop .mbr_scan
    jmp .fail

.mbr_try:
    mov ax, [si + 8]
    mov dx, [si + 10]
    mov bx, ax
    or bx, dx
    jz .fail
    mov [fs_part_lba_lo], ax
    mov [fs_part_lba_hi], dx

    xor ax, ax
    xor dx, dx
    call fs_read_buf
    jc .fail
    call fs_layout_from_bpb
    jc .fail

.mounted:
    mov ax, [disk_buffer + 24]
    test ax, ax
    jz .finalize_geom
    cmp ax, 63
    ja .finalize_geom
    mov bx, [disk_buffer + 26]
    test bx, bx
    jz .finalize_geom
    cmp bx, 255
    ja .finalize_geom
    mov [geo_bpb], ax
    mov [geo_bpb + 2], bx

.finalize_geom:
    cmp byte [current_disk], 0x80
    jb .pick_chs
    cmp byte [fs_lba_ok], 0
    je .pick_chs

    mov ax, [geo_bios]
    test ax, ax
    jnz .set_lba_geom
    mov ax, [geo_bpb]
    test ax, ax
    jz .mounted_ok
    mov [SecsPerTrack], ax
    mov ax, [geo_bpb + 2]
    mov [Sides], ax
    jmp .mounted_ok
.set_lba_geom:
    mov [SecsPerTrack], ax
    mov ax, [geo_bios + 2]
    mov [Sides], ax
    jmp .mounted_ok

.pick_chs:
    call fs_pick_geometry

.mounted_ok:
    pop es
    popa
    clc
    ret

.fail:
    mov word [fs_part_lba_lo], 0
    mov word [fs_part_lba_hi], 0
    pop es
    popa
    stc
    ret

; ========================================================================
; FS_SET_FLOPPY_LAYOUT - Restores the fixed 1.44 MB FAT12 layout
; IN : nothing
; OUT : the fs_* layout variables describe a 1.44 MB floppy
; ========================================================================
fs_set_floppy_layout:
    mov byte [fs_is_fat16], 0
    mov byte [fs_lba_ok], 0
    mov byte [fs_num_fats], 2
    mov word [fs_part_lba_lo], 0
    mov word [fs_part_lba_hi], 0
    mov word [SecsPerTrack], 18
    mov word [Sides], 2
    mov word [fs_fat_lba], 1
    mov word [fs_fat_secs], 9
    mov word [fs_root_lba], 19
    mov word [fs_root_secs], 14
    mov word [fs_root_ents], 224
    mov word [fs_spc], 1
    mov word [fs_data_lba], 33
    mov word [fs_total_clus], 2847
    mov word [fs_total_secs_lo], 2880
    mov word [fs_total_secs_hi], 0
    ret

fs_pick_geometry:
    pusha
    mov si, geo_bios
    mov di, geo_bpb
    cmp byte [current_disk], 0x80
    jae .ordered
    xchg si, di
.ordered:
    mov ax, [si]
    mov [.cand], ax
    mov ax, [si + 2]
    mov [.cand + 2], ax
    mov ax, [di]
    mov [.cand + 4], ax
    mov ax, [di + 2]
    mov [.cand + 6], ax
    mov word [.first], 0

    mov ax, [.cand]
    cmp ax, [.cand + 4]
    jne .try_all
    mov ax, [.cand + 2]
    cmp ax, [.cand + 6]
    jne .try_all
    mov si, .cand
    jmp .take

.try_all:
    mov si, .cand
    mov cx, 3
.try:
    mov ax, [si]
    test ax, ax
    jz .next
    mov [SecsPerTrack], ax
    mov ax, [si + 2]
    mov [Sides], ax
    cmp word [.first], 0
    jne .check
    mov [.first], si
.check:
    call fs_geometry_check
    jnc .done
.next:
    add si, 4
    loop .try
    mov si, [.first]
    test si, si
    jz .floppy

.take:
    mov ax, [si]
    test ax, ax
    jz .floppy
    mov [SecsPerTrack], ax
    mov ax, [si + 2]
    mov [Sides], ax
.done:
    popa
    ret
.floppy:
    mov word [SecsPerTrack], 18
    mov word [Sides], 2
    popa
    ret

.cand  dw 0, 0, 0, 0, 63, 255
.first dw 0

; ========================================================================
; FS_GEOMETRY_CHECK - Does the current geometry read the volume right?
; ========================================================================
fs_geometry_check:
    pusha
    xor di, di
    mov cx, [fs_root_secs]
    mov ax, [fs_root_lba]

.root_sec:
    push ax
    push cx
    xor dx, dx
    call fs_read_buf
    pop cx
    pop ax
    jc .bad

    mov si, disk_buffer
    mov bx, 16
.scan:
    mov dl, [si]
    test dl, dl
    jz .scanned
    cmp dl, 0xE5
    je .next_ent
    cmp dl, '.'
    je .next_ent
    mov dl, [si + 11]
    cmp dl, 0x0F
    je .next_ent
    test dl, 0x10
    jz .next_ent
    test dl, 0x08
    jnz .next_ent
    mov dx, [si + 26]
    cmp dx, 2
    jb .next_ent
    push ax
    mov ax, [fs_total_clus]
    inc ax
    cmp dx, ax
    pop ax
    ja .next_ent
    cmp dx, di
    jbe .next_ent
    mov di, dx
.next_ent:
    add si, 32
    dec bx
    jnz .scan

    inc ax
    loop .root_sec

.scanned:
    test di, di
    jz .bad
    mov ax, di
    call fs_cluster_lba
    call fs_read_buf
    jc .bad
    cmp word [disk_buffer], '. '
    jne .bad
    test byte [disk_buffer + 11], 0x10
    jz .bad

    popa
    clc
    ret
.bad:
    popa
    stc
    ret

; ========================================================================
; FS_LAYOUT_FROM_BPB - Works out the FAT12/FAT16 layout of the mounted volume
; IN : disk_buffer holding the boot sector
; OUT : the fs_* layout variables describe the volume
;       CF = 1 if the BPB is unusable, layout left untouched
; ========================================================================
fs_layout_from_bpb:
    push ax
    push bx
    push cx
    push dx

    mov bx, disk_buffer

    cmp word [bx + 11], 512
    jne .bad

    mov al, [bx + 21]
    cmp al, 0xF0
    je .media_ok
    cmp al, 0xF8
    jb .bad
.media_ok:

    xor ah, ah
    mov al, [bx + 13]
    test al, al
    jz .bad
    cmp al, 64
    ja .bad
    mov dx, ax
    dec dx
    test ax, dx
    jnz .bad
    mov [.spc], ax

    mov ax, [bx + 14]
    test ax, ax
    jz .bad
    mov [.fat], ax

    xor ch, ch
    mov cl, [bx + 16]
    test cl, cl
    jz .bad
    cmp cl, 2
    ja .bad
    mov [.nfats], cl

    mov ax, [bx + 22]
    test ax, ax
    jz .bad
    cmp ax, 256
    ja .bad
    mov [.fatsecs], ax

    mul cx
    test dx, dx
    jnz .bad
    add ax, [.fat]
    jc .bad
    mov [.root], ax

    mov ax, [bx + 17]
    test ax, ax
    jz .bad
    cmp ax, 1024
    ja .bad
    mov [.ents], ax
    add ax, 15
    mov cl, 4
    shr ax, cl
    mov [.rootsecs], ax

    add ax, [.root]
    jc .bad
    mov [.data], ax

    mov ax, [bx + 19]
    xor dx, dx
    test ax, ax
    jnz .have_total
    mov ax, [bx + 32]
    mov dx, [bx + 34]
    mov cx, ax
    or cx, dx
    jz .bad
.have_total:
    mov [.tot_lo], ax
    mov [.tot_hi], dx

    sub ax, [.data]
    sbb dx, 0
    jb .bad
    mov cx, ax
    or cx, dx
    jz .bad

    mov cx, [.spc]
.div_spc:
    cmp cx, 1
    jbe .div_done
    shr dx, 1
    rcr ax, 1
    shr cx, 1
    jmp .div_spc
.div_done:
    test dx, dx
    jnz .bad
    test ax, ax
    jz .bad
    cmp ax, 65525
    jae .bad

    mov [fs_total_clus], ax
    mov byte [fs_is_fat16], 0
    cmp ax, 4085
    jb .commit
    mov byte [fs_is_fat16], 1

.commit:
    mov al, [.nfats]
    mov [fs_num_fats], al
    mov ax, [.fat]
    mov [fs_fat_lba], ax
    mov ax, [.fatsecs]
    mov [fs_fat_secs], ax
    mov ax, [.root]
    mov [fs_root_lba], ax
    mov ax, [.rootsecs]
    mov [fs_root_secs], ax
    mov ax, [.ents]
    mov [fs_root_ents], ax
    mov ax, [.spc]
    mov [fs_spc], ax
    mov ax, [.data]
    mov [fs_data_lba], ax
    mov ax, [.tot_lo]
    mov [fs_total_secs_lo], ax
    mov ax, [.tot_hi]
    mov [fs_total_secs_hi], ax

    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.bad:
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.spc      dw 0
.fat      dw 0
.nfats    db 0
.fatsecs  dw 0
.root     dw 0
.rootsecs dw 0
.ents     dw 0
.data     dw 0
.tot_lo   dw 0
.tot_hi   dw 0

MAX_HDD      equ 14
MAX_DRIVES   equ 16

drive_count db 0
fs_huge_max_secs dw 0
geo_bios dw 0, 0
geo_bpb  dw 0, 0
drives_table times (MAX_DRIVES * 3) db 0

; ========================================================================
; Streaming file read/write
; ========================================================================

FSS_SIZE   equ 0            ; file size in bytes
FSS_POS    equ 4            ; where the next read or write starts
FSS_FIRST  equ 8            ; first cluster of the chain
FSS_CCLUS  equ 10           ; last cluster walked to
FSS_CIDX   equ 12           ; its index in the chain
FSS_ENT    equ 14

FS_STREAMS equ 8            ; files that can be streamed at once

FST_NAME   equ 0            ; 13 bytes, to update the directory entry on close
FST_FLAGS  equ 13
FST_DESC   equ 14
FST_ENT    equ 28

FSTF_USED  equ 0x01
FSTF_DIRTY equ 0x02         ; the file was written and needs its entry updated

; ==================================================================
; fs_stream_sector_of - which sector of a file a byte offset falls in.
; IN : DX:AX = byte offset
; OUT: DX:AX = sector index
; ==================================================================
fs_stream_sector_of:
    mov al, ah
    mov ah, dl
    mov dl, dh
    xor dh, dh
    shr dx, 1
    rcr ax, 1
    ret

fs_stream_pos_to_clus:
    call fs_stream_sector_of
    cmp dx, [fs_spc]
    jae .overflow
    div word [fs_spc]
    clc
    ret
.overflow:
    stc
    ret

fs_stream_cluster_at:
    push bx
    push cx

    mov cx, ax
    mov ax, [si + FSS_CCLUS]
    mov bx, [si + FSS_CIDX]
    test ax, ax
    jz .from_start
    cmp cx, bx
    jae .walk
.from_start:
    mov ax, [si + FSS_FIRST]
    xor bx, bx

.walk:
    test ax, ax
    jz .bad
    cmp bx, cx
    je .found
    call fs_fat_next_cluster
    jc .bad
    inc bx
    jmp .walk

.found:
    mov [si + FSS_CCLUS], ax
    mov [si + FSS_CIDX], bx
    pop cx
    pop bx
    clc
    ret

.bad:
    pop cx
    pop bx
    stc
    ret

; ==================================================================
; fs_stream_last_cluster - the end of a file's chain
;
; IN : SI = stream descriptor
;      DS = KERNEL_DATA_SEG
; OUT: AX = last cluster, or 0 when the file has none yet
; ==================================================================
fs_stream_last_cluster:
    push bx
    mov ax, [si + FSS_FIRST]
    test ax, ax
    jz .none
.walk:
    mov bx, ax
    call fs_fat_next_cluster
    jc .done
    test ax, ax
    jz .done
    jmp .walk
.done:
    mov ax, bx
.none:
    pop bx
    ret

; ==================================================================
; fs_stream_extend_to - grow a stream to DX:AX bytes allocating
;                       clusters and zero-filling the gap.
; IN : SI = stream descriptor
;      DX:AX = target file length in bytes
;      DS = KERNEL_DATA_SEG
; OUT: CF = 1 on disk-full or I/O error
; ==================================================================
fs_stream_extend_to:
    push ax
    push bx
    push cx
    push dx
    push di
    push es

    cmp dx, [si + FSS_SIZE + 2]
    jb .ok
    ja .need
    cmp ax, [si + FSS_SIZE]
    jbe .ok

.need:
    mov [cs:.tgt_lo], ax
    mov [cs:.tgt_hi], dx

.loop:
    mov ax, [cs:.tgt_lo]
    mov dx, [cs:.tgt_hi]
    sub ax, [si + FSS_SIZE]
    sbb dx, [si + FSS_SIZE + 2]
    jb .ok
    mov bx, ax
    or bx, dx
    jz .ok

    mov cx, [si + FSS_SIZE]
    and cx, 0x01FF
    mov [cs:.secoff], cx
    mov bx, 512
    sub bx, cx
    test dx, dx
    jnz .use_bx
    cmp ax, bx
    jae .use_bx
    mov bx, ax
.use_bx:
    mov [cs:.chunk], bx

    mov ax, [si + FSS_SIZE]
    mov dx, [si + FSS_SIZE + 2]
    call fs_stream_pos_to_clus
    jc .fail
    mov [cs:.secinclus], dx
    mov [cs:.clusidx], ax

.ensure_clus:
    mov ax, [cs:.clusidx]
    call fs_stream_cluster_at
    jnc .have_clus
    call fs_stream_last_cluster
    push es
    call fs_extend_chain
    pop es
    jc .fail
    cmp word [si + FSS_FIRST], 0
    jne .not_first
    mov [si + FSS_FIRST], ax
.not_first:
    mov word [si + FSS_CCLUS], 0
    mov word [si + FSS_CIDX], 0
    jmp .ensure_clus

.have_clus:
    mov [cs:.cluster], ax

    push ds
    pop es
    cmp word [cs:.secoff], 0
    je .zero_full

    call fs_cluster_lba
    add ax, [cs:.secinclus]
    adc dx, 0
    mov bx, FS_STREAM_SECTOR
    call fs_read_lba
    jc .fail
    push ds
    pop es
    mov di, FS_STREAM_SECTOR
    add di, [cs:.secoff]
    mov cx, 512
    sub cx, [cs:.secoff]
    xor al, al
    cld
    rep stosb
    jmp .write_sec

.zero_full:
    mov di, FS_STREAM_SECTOR
    mov cx, 256
    xor ax, ax
    cld
    rep stosw

.write_sec:
    push ds
    pop es
    mov ax, [cs:.cluster]
    call fs_cluster_lba
    add ax, [cs:.secinclus]
    adc dx, 0
    mov bx, FS_STREAM_SECTOR
    call fs_write_lba
    jc .fail

    mov ax, [cs:.chunk]
    add [si + FSS_SIZE], ax
    adc word [si + FSS_SIZE + 2], 0
    jmp .loop

.ok:
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    clc
    ret

.fail:
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    stc
    ret

.tgt_lo    dw 0
.tgt_hi    dw 0
.secoff    dw 0
.chunk     dw 0
.secinclus dw 0
.clusidx   dw 0
.cluster   dw 0

; ==================================================================
; fs_stream_truncate_desc - resize a streamed file to FSS_POS
;                           zero-extending or freeing trailing clusters
; IN : SI = stream descriptor
;      DS = KERNEL_DATA_SEG
; OUT: CF = 1 on error
; ==================================================================
fs_stream_truncate_desc:
    push ax
    push bx
    push dx

    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    cmp dx, [si + FSS_SIZE + 2]
    ja .grow
    jb .shrink
    cmp ax, [si + FSS_SIZE]
    ja .grow
    je .ok

.shrink:
    mov bx, ax
    or bx, dx
    jnz .shrink_nonzero

    mov ax, [si + FSS_FIRST]
    test ax, ax
    jz .shrink_zero_done
    call fs_free_chain
    jc .fail
    mov word [si + FSS_FIRST], 0
.shrink_zero_done:
    mov word [si + FSS_CCLUS], 0
    mov word [si + FSS_CIDX], 0
    mov word [si + FSS_SIZE], 0
    mov word [si + FSS_SIZE + 2], 0
    jmp .ok

.shrink_nonzero:
    sub ax, 1
    sbb dx, 0
    call fs_stream_pos_to_clus
    jc .fail
    call fs_stream_cluster_at
    jc .shrink_set_size
    mov bx, ax
    call fs_fat_next_cluster
    jc .shrink_set_size
    push ax
    mov ax, bx
    mov bx, 0xFFFF
    call fs_fat_set
    pop ax
    jc .fail
    call fs_free_chain
    jc .fail

.shrink_set_size:
    mov word [si + FSS_CCLUS], 0
    mov word [si + FSS_CIDX], 0
    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    mov [si + FSS_SIZE], ax
    mov [si + FSS_SIZE + 2], dx
    jmp .ok

.grow:
    call fs_stream_extend_to
    jc .fail

.ok:
    pop dx
    pop bx
    pop ax
    clc
    ret

.fail:
    pop dx
    pop bx
    pop ax
    stc
    ret

; ==================================================================
; fs_stream_write_desc - write to a file straight on the volume
; IN : SI = stream descriptor
;      BX = bytes wanted
;      CX = source offset, DX = source segment
;      DS = KERNEL_DATA_SEG
; OUT: AX = bytes actually written
; ==================================================================
fs_stream_write_desc:
    push es
    push di
    mov [cs:.want], bx
    mov [cs:.src_off], cx
    mov [cs:.src_seg], dx
    mov word [cs:.done], 0

    test bx, bx
    jz .finish
    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    call fs_stream_extend_to
    jc .finish

.next:
    mov cx, [cs:.want]
    sub cx, [cs:.done]
    jz .finish

    mov ax, [si + FSS_POS]
    and ax, 0x01FF
    mov [cs:.secoff], ax
    mov bx, 512
    sub bx, ax
    cmp cx, bx
    jbe .chunk_ready
    mov cx, bx
.chunk_ready:
    mov [cs:.chunk], cx

    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    call fs_stream_pos_to_clus
    jc .finish
    mov [cs:.secinclus], dx
    mov [cs:.clusidx], ax

.ensure_clus:
    mov ax, [cs:.clusidx]
    call fs_stream_cluster_at
    jnc .have_cluster

    call fs_stream_last_cluster
    push es
    call fs_extend_chain
    pop es
    jc .finish
    cmp word [si + FSS_FIRST], 0
    jne .chain_grown
    mov [si + FSS_FIRST], ax
.chain_grown:
    mov word [si + FSS_CCLUS], 0
    mov word [si + FSS_CIDX], 0
    jmp .ensure_clus

.have_cluster:
    mov [cs:.cluster], ax

    cmp word [cs:.chunk], 512
    je .fill

    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    and ax, 0xFE00
    cmp dx, [si + FSS_SIZE + 2]
    ja .blank
    jb .read_first
    cmp ax, [si + FSS_SIZE]
    jb .read_first

.blank:
    push es
    push di
    push cx
    push ax
    push ds
    pop es
    mov di, FS_STREAM_SECTOR
    mov cx, 256
    xor ax, ax
    cld
    rep stosw
    pop ax
    pop cx
    pop di
    pop es
    jmp .fill

.read_first:
    mov ax, [cs:.cluster]
    call fs_cluster_lba
    add ax, [cs:.secinclus]
    adc dx, 0
    push es
    push ds
    pop es
    mov bx, FS_STREAM_SECTOR
    call fs_read_lba
    pop es

.fill:
    push ds
    push si
    push di
    mov ax, [cs:.src_seg]
    mov ds, ax
    mov si, [cs:.src_off]
    add si, [cs:.done]
    mov ax, KERNEL_DATA_SEG
    mov es, ax
    mov di, FS_STREAM_SECTOR
    add di, [cs:.secoff]
    mov cx, [cs:.chunk]
    cld
    rep movsb
    pop di
    pop si
    pop ds

    mov ax, [cs:.cluster]
    call fs_cluster_lba
    add ax, [cs:.secinclus]
    adc dx, 0
    push es
    push ds
    pop es
    mov bx, FS_STREAM_SECTOR
    call fs_write_lba
    pop es
    jc .finish

    mov ax, [cs:.chunk]
    add [si + FSS_POS], ax
    adc word [si + FSS_POS + 2], 0
    add [cs:.done], ax

    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    cmp dx, [si + FSS_SIZE + 2]
    ja .longer
    jb .next
    cmp ax, [si + FSS_SIZE]
    jbe .next
.longer:
    mov [si + FSS_SIZE], ax
    mov [si + FSS_SIZE + 2], dx
    jmp .next

.finish:
    mov ax, [cs:.done]
    pop di
    pop es
    ret

.want       dw 0
.done       dw 0
.chunk      dw 0
.secoff     dw 0
.secinclus  dw 0
.clusidx    dw 0
.cluster    dw 0
.src_off    dw 0
.src_seg    dw 0

; ==================================================================
; fs_stream_read_desc - read from a file straight off the volume
; IN : SI = stream descriptor
;      BX = bytes wanted
;      CX = destination offset, DX = destination segment
;      DS = KERNEL_DATA_SEG
; OUT: AX = bytes actually read, 0 at the end of the file
; ==================================================================
fs_stream_read_desc:
    push es
    push di
    mov [cs:.want], bx
    mov word [cs:.done], 0
    mov es, dx
    mov di, cx

    mov ax, [si + FSS_SIZE]
    mov dx, [si + FSS_SIZE + 2]
    sub ax, [si + FSS_POS]
    sbb dx, [si + FSS_POS + 2]
    jb .finish
    test dx, dx
    jnz .clamped
    cmp ax, [cs:.want]
    jae .clamped
    mov [cs:.want], ax
.clamped:
    cmp word [cs:.want], 0
    je .finish

.next:
    mov cx, [cs:.want]
    sub cx, [cs:.done]
    jz .finish

    mov ax, [si + FSS_POS]
    mov dx, [si + FSS_POS + 2]
    mov bx, ax
    and bx, 0x01FF
    mov [cs:.secoff], bx
    call fs_stream_pos_to_clus
    jc .finish
    mov [cs:.secinclus], dx

    call fs_stream_cluster_at
    jc .finish

    push cx
    call fs_cluster_lba
    add ax, [cs:.secinclus]
    adc dx, 0
    push es
    push ds
    pop es
    mov bx, FS_STREAM_SECTOR
    call fs_read_lba
    pop es
    pop cx
    jc .finish

    mov ax, 512
    sub ax, [cs:.secoff]
    cmp ax, cx
    jbe .have_chunk
    mov ax, cx
.have_chunk:
    mov [cs:.chunk], ax

    mov ax, di
    mov cl, 4
    shr ax, cl
    and di, 0x000F
    mov bx, es
    add bx, ax
    mov es, bx

    push si
    mov cx, [cs:.chunk]
    mov si, FS_STREAM_SECTOR
    add si, [cs:.secoff]
    cld
    rep movsb
    pop si

    mov cx, [cs:.chunk]
    add [si + FSS_POS], cx
    adc word [si + FSS_POS + 2], 0
    add [cs:.done], cx
    jmp .next

.finish:
    mov ax, [cs:.done]
    pop di
    pop es
    ret

.want       dw 0
.done       dw 0
.chunk      dw 0
.secoff     dw 0
.secinclus  dw 0

; ========================================================================
; fs_stream_open - open a file for streaming
; IN : AX = file name
; OUT: AX = handle
;      BX = size low
;      DX = size high
;      CF = 1 if the file is missing or every handle is taken
; ========================================================================
fs_stream_open:
    push cx
    push si
    push di
    push es

    mov [cs:.name], ax
    call fs_get_file_size
    jc .refuse
    mov [cs:.size_lo], bx
    mov [cs:.size_hi], dx
    mov [cs:.first], cx

    call fs_stream_free
    jc .refuse

    push ax
    push ds
    pop es
    mov di, si
    mov cx, 13
    xor al, al
    cld
    rep stosb

    mov di, si
    push si
    mov si, [cs:.name]
    mov cx, 12
.copy:
    lodsb
    test al, al
    jz .named
    stosb
    loop .copy
.named:
    pop si
    pop ax

    mov byte [si + FST_FLAGS], FSTF_USED
    mov bx, [cs:.size_lo]
    mov [si + FST_DESC + FSS_SIZE], bx
    mov dx, [cs:.size_hi]
    mov [si + FST_DESC + FSS_SIZE + 2], dx
    mov word [si + FST_DESC + FSS_POS], 0
    mov word [si + FST_DESC + FSS_POS + 2], 0
    mov cx, [cs:.first]
    mov [si + FST_DESC + FSS_FIRST], cx
    mov word [si + FST_DESC + FSS_CCLUS], 0
    mov word [si + FST_DESC + FSS_CIDX], 0

    pop es
    pop di
    pop si
    pop cx
    clc
    ret

.refuse:
    pop es
    pop di
    pop si
    pop cx
    xor ax, ax
    stc
    ret

.name    dw 0
.size_lo dw 0
.size_hi dw 0
.first   dw 0

; ========================================================================
; fs_stream_read - read the next bytes of an open stream
; IN : AX = handle
;      BX = bytes wanted
;      CX = destination offset
;      DX = destination segment
; OUT: AX = bytes actually read, 0 at the end of the file
;      CF = 1 if the handle is not open
; ========================================================================
fs_stream_read:
    push si
    call fs_stream_entry
    jc .bad
    add si, FST_DESC
    call fs_stream_read_desc
    pop si
    clc
    ret
.bad:
    pop si
    xor ax, ax
    stc
    ret

; ========================================================================
; fs_stream_write - write the next bytes of an open stream
; IN : AX = handle
;      BX = bytes wanted
;      CX = source offset
;      DX = source segment
; OUT: AX = bytes actually written
;      CF = 1 if the handle is not open
; ========================================================================
fs_stream_write:
    push si
    call fs_stream_entry
    jc .bad
    or byte [si + FST_FLAGS], FSTF_DIRTY
    add si, FST_DESC
    call fs_stream_write_desc
    pop si
    clc
    ret
.bad:
    pop si
    xor ax, ax
    stc
    ret

; ========================================================================
; fs_stream_seek - move the read/write position of an open stream
; IN : AX = handle
;      BX = position low
;      DX = position high
; OUT: CF = 1 if the handle is not open
; ========================================================================
fs_stream_seek:
    push si
    call fs_stream_entry
    jc .bad
    mov [si + FST_DESC + FSS_POS], bx
    mov [si + FST_DESC + FSS_POS + 2], dx
    mov word [si + FST_DESC + FSS_CCLUS], 0
    mov word [si + FST_DESC + FSS_CIDX], 0
    pop si
    clc
    ret
.bad:
    pop si
    stc
    ret

; ========================================================================
; fs_stream_close - release a handle, updating the directory entry when
; the file was written to
; IN : AX = handle
; OUT: CF = 1 if the handle is not open or the entry could not be written
; ========================================================================
fs_stream_close:
    push bx
    push cx
    push dx
    push si
    call fs_stream_entry
    jc .bad

    test byte [si + FST_FLAGS], FSTF_DIRTY
    jz .clean
    mov bx, [si + FST_DESC + FSS_FIRST]
    mov cx, [si + FST_DESC + FSS_SIZE]
    mov dx, [si + FST_DESC + FSS_SIZE + 2]
    mov ax, si
    call fs_set_file_info
    jmp .drop
.clean:
    clc
.drop:
    mov byte [si + FST_FLAGS], 0

.bad:
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ========================================================================
; fs_stream_free - find a table entry that is not in use
; OUT: SI = entry
;      AX = handle
;      CF = 1 when every handle is taken
; ========================================================================
fs_stream_free:
    push cx
    mov si, fs_stream_table
    mov ax, 1
    mov cx, FS_STREAMS
.scan:
    test byte [si + FST_FLAGS], FSTF_USED
    jz .hit
    add si, FST_ENT
    inc ax
    loop .scan
    pop cx
    xor ax, ax
    stc
    ret
.hit:
    pop cx
    clc
    ret

; ========================================================================
; fs_stream_entry - turn a handle into a table entry
; IN : AX = handle
; OUT: SI = entry
;      CF = 1 if the handle is not open
; ========================================================================
fs_stream_entry:
    push ax
    push dx
    test ax, ax
    jz .bad
    cmp ax, FS_STREAMS
    ja .bad
    dec ax
    mov si, FST_ENT
    mul si
    mov si, fs_stream_table
    add si, ax
    test byte [si + FST_FLAGS], FSTF_USED
    jz .bad
    pop dx
    pop ax
    clc
    ret
.bad:
    pop dx
    pop ax
    stc
    ret

fs_stream_table times FS_STREAMS * FST_ENT db 0
