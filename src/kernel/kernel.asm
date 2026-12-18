; ==================================================================
; x16-PRos -- The x16-PRos Operating System kernel
; Copyright (C) 2025 PRoX2011
;
; This is loaded from disk by BOOT.BIN as KERNEL.BIN
; ==================================================================

[BITS 16]
[ORG 0x0000]

%macro pusha 0
    push ax
    push cx
    push dx
    push bx
    push sp
    push bp
    push si
    push di
%endmacro

%macro popa 0
    pop di
    pop si
    pop bp
    pop bx           ; discard saved SP
    pop bx
    pop dx
    pop cx
    pop ax
%endmacro

COLOR_WHITE          equ 0x0F
COLOR_GREEN          equ 0x0A
COLOR_CYAN           equ 0x0B
COLOR_RED            equ 0x0C
COLOR_YELLOW         equ 0x0E

CHAR_LF              equ 0x0A
CHAR_CR              equ 0x0D

DOS_INT20_VECTOR     equ 0x20

COM_EXIT_OPCODE      equ 0xCD
COM_STACK_TOP        equ 0xFFFE
COM_ENTRY_OFFSET     equ 0x0100

KERNEL_DATA_SEG      equ 0x0500
KERNEL_STACK_SEG     equ 0x0000
KERNEL_STACK_TOP     equ 0x5000

PROGRAM_LOAD_SEG     equ 0x2000
PROGRAM_LOAD_OFF     equ 0x8000
PROGRAM_THUNK_OFF    equ 0x7FF0
PROGRAM_PARAMS_OFF   equ 0x7F00

CFG_SCRATCH_SEG      equ PROGRAM_LOAD_SEG
CFG_SCRATCH_OFF      equ 0x1000

KERNEL_WORK_SEG      equ 0x0060
DIRLIST_OFF          equ 0x0000
COMMAND_HISTORY_OFF  equ 0x2800
DISK_BUFFER_OFF      equ 0xF400
FAT_CACHE_OFF        equ 0xF600
FS_STREAM_SECTOR     equ 0xFA00
DISK_BUFFER_SIZE     equ 0x0200
KERNEL_WORK_END_OFF  equ 0xFC00

FS_STAGE_SEG         equ KERNEL_WORK_SEG
FS_STAGE_OFF         equ 0x3800

FONT_SEG             equ KERNEL_DATA_SEG + (KERNEL_WORK_END_OFF >> 4)
DOSDATA_SEG          equ FONT_SEG + 0x0100      ; IVT copy + DOS structures
DOSDATA_PARAS        equ 0x0180
DOSVARS_SEG          equ DOSDATA_SEG + 0x0040

disk_buffer          equ DISK_BUFFER_OFF
dirlist              equ DIRLIST_OFF
command_history      equ COMMAND_HISTORY_OFF
program_seg          equ DOSDATA_SEG + DOSDATA_PARAS + 1


section .text

start:
    cli

    ; ------ Stack installation ------
    mov ax, KERNEL_STACK_SEG
    mov ss, ax
    mov sp, KERNEL_STACK_TOP
    ; --------------------------------

    mov ax, cs
    cmp ax, KERNEL_DATA_SEG
    je .relocated
    mov ds, ax
    mov ax, KERNEL_DATA_SEG
    mov es, ax
    xor si, si
    xor di, di
    mov cx, section..bss.start
    cld
    rep movsb
    mov cx, kernel_end
    sub cx, di
    xor al, al
    rep stosb
    jmp KERNEL_DATA_SEG:.relocated

.relocated:
    mov ax, cs
    mov ds, ax
    mov es, ax
    mov [boot_drive], dl

    call set_video_mode        ; Set video mode
    call init_system           ; Init system (segments, timer, api, configs, display, security, start autoexec)
    call fs_list_drives        ; List drives
    call load_timezone_cfg     ; It is necessary after completion of SETUP.BIN so that the time zone is updated to the user one
    call load_and_apply_theme  ; Load and aply theme from THEME.CFG file
    call shell                 ; Start PRos terminal

    jmp $


set_video_mode:
    mov ax, 0x12
    int 0x10
    call font_reinstall
    ret

; ===================== String Output Functions =====================

; -----------------------------
; Output a string to the screen
; IN  : SI = string location
; OUT : Nothing
print_string:
    mov bl, COLOR_WHITE
.print_char:
    lodsb
    cmp al, 0
    je .done
    call print_char
    jmp .print_char
.done:
    ret

; -----------------------------
; Prints empty line
; IN  : Nothing
; OUT : Nothing
print_newline:
    mov bl, COLOR_WHITE
    mov al, CHAR_LF
    call print_char
    ret

; ===================== Colored print functions =====================

; ------ Shared color printer ------
print_string_color:
.print_char:
    lodsb
    cmp al, 0
    je .done
    call print_char
    jmp .print_char
.done:
    ret

; -----------------------------
; Output a single character with color
; IN  : AL = character code
;       BL = color
; OUT : Nothing
print_char:
    cmp al, CHAR_LF
    je .newline
    cmp al, CHAR_CR
    je .carriage_return
    mov ah, 0x0E
    xor bh, bh
    int 0x10
    ret
.carriage_return:
    mov ah, 0x0E
    xor bh, bh
    int 0x10
    ret
.newline:
    push ax
    mov ah, 0x0E
    xor bh, bh
    mov al, CHAR_CR
    int 0x10
    pop ax
    mov ah, 0x0E
    xor bh, bh
    mov al, CHAR_LF
    int 0x10
    ret

; ------ Green ------
print_string_green:
    mov bl, COLOR_GREEN
    jmp print_string_color

; ------ Cyan ------
print_string_cyan:
    mov bl, COLOR_CYAN
    jmp print_string_color

; ------ Red ------
print_string_red:
    mov bl, COLOR_RED
    jmp print_string_color

; ------ Yellow ------
print_string_yellow:
    mov bl, COLOR_YELLOW
    jmp print_string_color

; -----------------------------
; Print decimal number
; IN  : AX = num location
print_decimal:
    xor cx, cx
    xor dx, dx
.setup:
    test ax, ax
    je .check_0
    mov bx, 10
    div bx
    push dx
    inc cx
    xor dx, dx
    jmp .setup
.check_0:
    test cx, cx
    jne .print_number
    push dx
    inc cx
.print_number:
    mov bl, COLOR_WHITE
.print_char:
    test cx, cx
    je .return
    pop dx
    add dx, 48
    mov al, dl
    call print_char
    dec cx
    jmp .print_char
.return:
    ret

print_drive_prefix:
    mov bl, COLOR_WHITE
    mov al, [current_drive_char]
    call print_char
    mov al, ':'
    call print_char
    mov al, '/'
    call print_char
    ret

print_interface:
    mov si, header
    call print_string

    call print_newline
    call print_newline

    mov si, .pros
    call print_string

    call print_newline

    mov si, .copyright
    call print_string

    mov si, .shell
    call print_string

    mov si, version_msg
    call print_string

    call print_newline

    mov si, .tip
    call print_string_cyan

    call print_newline

    mov cx, 15
    mov bl, 0
.color_blocks:
    push cx

    mov ah, 0x0E
    mov al, 0xDB
    int 0x10

    inc bl
    cmp bl, 15
    jbe .next_block
    mov bl, 0

.next_block:
    pop cx
    loop .color_blocks

    call print_newline
    call print_newline

    ret

.pros       db '  _____  _____   ____   _____ ', 10, 13
            db ' |  __ \|  __ \ / __ \ / ____|', 10, 13
            db ' | |__) | |__) | |  | | (___  ', 10, 13
            db ' |  ___/|  _  /| |  | |\___ \ ', 10, 13
            db ' | |    | | \ \| |__| |____) |', 10, 13
            db ' |_|    |_|  \_\\____/|_____/ ', 10, 13, 0
.copyright  db '* Copyright (C) 2024-2026 PRoX2011', 10, 13, 0
.shell      db '* Shell: ', 0
.tip        db 'Type HELP to get list of the comands', 10, 13, 0

print_help:
    pusha

    call save_current_dir
    mov di, temp_saved_dir
    mov si, current_directory
    call string_string_copy
    mov ax, [current_dir_cluster]
    mov [temp_saved_cluster], ax
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, bin_dir_name
    call fs_change_directory
    jc .use_builtin_help

    mov ax, .help_bin_file
    call fs_file_exists
    jc .restore_and_builtin

    mov ax, .help_bin_file
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jc .restore_and_builtin

    call restore_current_dir

    mov word si, [param_list]
    call launch_bin_program

    popa
    jmp get_cmd

.restore_and_builtin:
    mov di, current_directory
    mov si, temp_saved_dir
    call string_string_copy
    mov ax, [temp_saved_cluster]
    mov [current_dir_cluster], ax

.use_builtin_help:
    popa
    call print_newline

    mov si, kshell_comands
    call print_string

    call print_newline

    jmp get_cmd

.help_bin_file db 'HELP.BIN', 0

print_info:
    mov si, info
    call print_string_green
    call print_newline
    jmp get_cmd

; ===================== Command Line Interpreter =====================

shell:
get_cmd:
    call refresh_prompt
    mov si, final_prompt
    call print_string

    mov di, input
    mov al, 0
    mov cx, 256
    rep stosb

    mov di, command
    mov al, 0
    mov cx, 32
    rep stosb

    mov ax, dirlist
    call fs_get_file_list
    mov byte [autocomplete_enabled], 1

    mov ax, input
    call string_input_string

    mov byte [autocomplete_enabled], 0
    call print_newline
    cmp byte [input], 0
    je .save_input_to_history_skip

    ; append input to command history (16 entries x 256 bytes)
    pusha
    mov ax, KERNEL_WORK_SEG
    mov es, ax
    cmp byte [command_history_top], 16
    jbe .history_top_ok
    mov byte [command_history_top], 16
.history_top_ok:
    xor cx, cx
    mov cl, [command_history_top]
    test cx, cx
    je .save_input_to_history_store_new
    cmp cx, 16
    jb .history_shift_start_ok
    mov cx, 15
.history_shift_start_ok:
    dec cx
.shift_history_element_loop:
    mov bx, cx
    shl bx, 8
    lea si, [command_history + bx]
    add bx, 256
    lea di, [command_history + bx]
.shift_history_shift_char:
    mov al, [es:si]
    mov [es:di], al
    inc si
    inc di
    cmp al, 0
    jne .shift_history_shift_char
    test cx, cx
    je .save_input_to_history_store_new
    dec cx
    jmp .shift_history_element_loop

.save_input_to_history_store_new:
    mov di, command_history
    mov si, input
.save_input_loop:
    mov al, [si]
    mov [es:di], al
    cmp al, 0
    je .save_input_to_history_end
    inc si
    inc di
    jmp .save_input_loop
.save_input_to_history_end:
    cmp byte [command_history_top], 16
    jae .save_input_to_history_done
    inc byte [command_history_top]
.save_input_to_history_done:
    push ds
    pop es
    popa

.save_input_to_history_skip:
    mov ax, input
    call string_string_chomp

    mov si, input
    cmp byte [si], 0
    je get_cmd

    mov si, input
    mov al, ' '
    call string_string_tokenize
    mov word [param_list], di

    mov si, input
    mov di, command
    call string_string_copy

    mov ax, command
    call string_string_uppercase

    mov byte [ple_fallthrough], 0

    ; ============ Drive Change Check (A:, B:, C:) ============
    mov si, command
    
    call string_string_length
    cmp ax, 2
    jne .not_drive_change

    cmp byte [si+1], ':'
    jne .not_drive_change

    mov al, [si]
    call fs_change_drive_letter
    jc .bad_drive_letter

    call print_newline
    mov si, .success_disk_change_msg
    call print_string_green
    call print_newline
    call print_newline
    jmp get_cmd

.bad_drive_letter:
    mov si, bad_drive_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.not_drive_change:
    ; ============ kernel shell comands ============
    mov si, command

    mov di, exit_string
    call string_string_compare
    jc near exit

    mov di, help_string
    call string_string_compare
    jc near print_help

    mov di, info_string
    call string_string_compare
    jc near print_info

    mov di, cls_string
    call string_string_compare
    jc near clear_screen

    mov di, dir_string
    call string_string_compare
    jc near list_directory

    mov di, ver_string
    call string_string_compare
    jc near print_ver

    mov di, time_string
    call string_string_compare
    jc near print_time

    mov di, date_string
    call string_string_compare
    jc near print_date

    mov di, cat_string
    call string_string_compare
    jc near cat_file

    mov di, del_string
    call string_string_compare
    jc near del_file

    mov di, copy_string
    call string_string_compare
    jc near copy_file

    mov di, ren_string
    call string_string_compare
    jc near ren_file

    mov di, size_string
    call string_string_compare
    jc near size_file

    mov di, shut_string
    call string_string_compare
    jc near do_shutdown

    mov di, reboot_string
    call string_string_compare
    jc near do_reboot

    mov di, touch_string
    call string_string_compare
    jc near touch_file

    mov di, write_string
    call string_string_compare
    jc near write_file

    mov di, view_string
    call string_string_compare
    jc near view_bmp

    mov di, mkdir_string
    call string_string_compare
    jc near mkdir_command

    mov di, deldir_string
    call string_string_compare
    jc near deldir_command

    mov di, cd_string
    call string_string_compare
    jc near cd_command

    mov di, bg_string
    call string_string_compare
    jc near bg_command

    mov di, dosver_string
    call string_string_compare
    jc near dosver_command

    mov di, terry_string
    call string_string_compare
    jc near rip_terry

    mov si, command
    mov di, kernel_file
    call string_string_compare
    jc no_kernel_allowed

    ; ============ Check File Extension ============

    ; Check if command ends with .COM
    mov ax, command
    call string_string_length
    cmp ax, 4
    jl .check_bin_extension

    mov si, command
    add si, ax
    sub si, 4
    mov di, com_extension
    call string_string_compare
    jc .load_com_program

.check_bin_extension:
    ; Check if command ends with .BIN
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov di, bin_extension
    call string_string_compare
    jc .load_bin_program

.check_exe_extension:
    ; Check if command ends with .EXE
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov di, exe_extension
    call string_string_compare
    jc .load_exe_program

.check_ple_extension:
    ; Check if command ends with .PLE
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov di, ple_extension
    call string_string_compare
    jc .load_ple_program

    ; ============ Auto-append Extensions ============

    ; No extension found, try .COM first
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    mov byte [si], '.'
    mov byte [si+1], 'C'
    mov byte [si+2], 'O'
    mov byte [si+3], 'M'
    mov byte [si+4], 0

    ; Check if .COM file exists
    mov ax, command
    call fs_file_exists
    jnc .load_com_program

    ; .COM not found, try .EXE
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov byte [si], '.'
    mov byte [si+1], 'E'
    mov byte [si+2], 'X'
    mov byte [si+3], 'E'
    mov byte [si+4], 0

    ; Check if .EXE file exists
    mov ax, command
    call fs_file_exists
    jnc .load_exe_program

    ; .EXE not found, try .PLE
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov byte [si], '.'
    mov byte [si+1], 'P'
    mov byte [si+2], 'L'
    mov byte [si+3], 'E'
    mov byte [si+4], 0

    mov byte [ple_fallthrough], 1
    jmp .load_ple_program

.try_bin_extension:
    ; .PLE not found, try .BIN
    mov ax, command
    call string_string_length
    mov si, command
    add si, ax
    sub si, 4
    mov byte [si], '.'
    mov byte [si+1], 'B'
    mov byte [si+2], 'I'
    mov byte [si+3], 'N'
    mov byte [si+4], 0

.load_bin_program:
    mov si, command
    mov di, kernel_file
    call string_string_compare
    jc no_kernel_allowed

    ; Try to load from current directory
    mov ax, command
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jnc execute_bin

    ; If not found, try /BIN.DIR on current drive first
    call save_current_dir
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_try_a_bin

    mov ax, command
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jc .restore_and_try_a_bin

    call restore_current_dir
    jmp execute_bin

.restore_and_try_a_bin:
    call restore_current_dir
    cmp byte [current_drive_char], 'A'
    je total_fail

    ; Then try A:/BIN.DIR (legacy fallback)
    call save_current_dir
    mov al, 'A'
    call fs_change_drive_letter
    jc .restore_and_fail_a_bin

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_fail_a_bin

    mov ax, command
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jc .restore_and_fail_a_bin

    call restore_current_dir
    jmp execute_bin

.restore_and_fail_a_bin:
    call restore_current_dir
    jmp total_fail

.load_com_program:
    mov ax, command
    mov cx, 0x0100
    mov dx, [program_seg_runtime]
    call fs_load_huge_file
    jc .try_bin_dir_com

    jmp execute_com

.try_bin_dir_com:
    call save_current_dir
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_try_a_com

    mov ax, command
    mov cx, 0x0100
    mov dx, [program_seg_runtime]
    call fs_load_huge_file
    jc .restore_and_try_a_com

    call restore_current_dir
    jmp execute_com

.restore_and_try_a_com:
    call restore_current_dir
    cmp byte [current_drive_char], 'A'
    je total_fail

    call save_current_dir
    mov al, 'A'
    call fs_change_drive_letter
    jc .restore_and_fail_a_com

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_fail_a_com

    mov ax, command
    mov cx, 0x0100
    mov dx, [program_seg_runtime]
    call fs_load_huge_file
    jc .restore_and_fail_a_com

    call restore_current_dir
    jmp execute_com

.restore_and_fail_a_com:
    call restore_current_dir
    jmp total_fail

.load_exe_program:
    ; Try to load EXE from current directory
    mov ax, command
    call exe_execute
    jnc get_cmd

    ; If not found, try /BIN.DIR on current drive
    call save_current_dir
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_try_a_exe

    mov ax, command
    call exe_execute
    jnc .restore_and_done_exe

.restore_and_try_a_exe:
    call restore_current_dir
    cmp byte [current_drive_char], 'A'
    je total_fail

    ; Try A:/BIN.DIR
    call save_current_dir
    mov al, 'A'
    call fs_change_drive_letter
    jc .restore_and_fail_a_exe

    mov ax, bin_dir_name
    call fs_change_directory
    jc .restore_and_fail_a_exe

    mov ax, command
    call exe_execute
    jnc .restore_and_done_exe

.restore_and_fail_a_exe:
    call restore_current_dir
    jmp total_fail

.restore_and_done_exe:
    call restore_current_dir
    jmp get_cmd

.load_ple_program:
    ; Try to load PLE from current directory (only if file exists here)
    mov si, [param_list]
    mov [ple_param_ptr], si

    mov ax, command
    call fs_file_exists
    jc .try_ple_dir

    mov ax, command
    mov bl, 0x01                  ; show splash
    call ple_execute
    jnc get_cmd
    jmp total_fail

.try_ple_dir:
    ; If not found, try /PLE.DIR on current drive
    call save_current_dir
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, ple_dir_name
    call fs_change_directory
    jc .restore_and_try_a_ple

    mov ax, command
    call fs_file_exists
    jc .restore_and_try_a_ple

    ; Load while still in PLE.DIR, then restore working dir before running
    mov ax, command
    call ple_load
    jc .restore_and_try_a_ple
    call restore_current_dir
    mov bl, 0x01                  ; show splash
    call ple_run_loaded
    jmp get_cmd

.restore_and_try_a_ple:
    call restore_current_dir
    cmp byte [current_drive_char], 'A'
    je .ple_not_found

    ; Try A:/PLE.DIR
    call save_current_dir
    mov al, 'A'
    call fs_change_drive_letter
    jc .restore_and_fail_a_ple

    mov ax, ple_dir_name
    call fs_change_directory
    jc .restore_and_fail_a_ple

    mov ax, command
    call fs_file_exists
    jc .restore_and_fail_a_ple

    ; Load while in A:/PLE.DIR, then restore working dir before running
    mov ax, command
    call ple_load
    jc .restore_and_fail_a_ple
    call restore_current_dir
    mov bl, 0x01                  ; show splash
    call ple_run_loaded
    jmp get_cmd

.restore_and_fail_a_ple:
    call restore_current_dir
.ple_not_found:
    cmp byte [ple_fallthrough], 0
    je total_fail
    jmp .try_bin_extension

.success_disk_change_msg db 'Disk changed', 0

; ============ Execute BIN Program ============

execute_bin:
    xor ax, ax
    xor bx, bx
    xor cx, cx
    xor dx, dx

    mov ax, [param_list]
    mov si, ax

    call launch_bin_program

    jmp get_cmd

; ==================================================================
; install_program_thunk -- writes the 1-byte "retf" stub to
;                          PROGRAM_LOAD_SEG:PROGRAM_THUNK_OFF.
; The thunk turns a program's terminal `ret` (near) into a far return
; to the kernel. See launch_bin_program for the exact mechanism.
; Called once during init.
; ==================================================================
install_program_thunk:
    push ax
    push es
    push di
    mov ax, PROGRAM_LOAD_SEG
    mov es, ax
    mov di, PROGRAM_THUNK_OFF
    mov al, 0xCB                  ; opcode: retf
    stosb
    pop di
    pop es
    pop ax
    ret

; ==================================================================
; launch_bin_program -- runs a BIN program already loaded at
;                       PROGRAM_LOAD_SEG:PROGRAM_LOAD_OFF.
;
; IN:  SI = pointer to NUL-terminated param string in kernel DS,
;           or 0 for no params. Other regs preserved into program.
;
; OUT: DS = ES = KERNEL_DATA_SEG, SS:SP restored, mouse/floppy/font
;      and theme reinstalled. Caller resumes with kernel state intact.
;
; The program runs with SS = DS = ES = CS = PROGRAM_LOAD_SEG (its own stack
; at the top of the segment), so SS == DS as C tiny/small model requires.
; The exit trampoline lives on the program's stack:
;   [SP+0] = PROGRAM_THUNK_OFF   ; what the program's near ret pops
;   [SP+2] = .program_done       ; IP for thunk's retf
;   [SP+4] = kernel CS           ; CS for thunk's retf
; ==================================================================
launch_bin_program:
    ; ---- Copy param string from kernel DS:SI to program seg ----
    push ax
    push si
    push di
    push es

    test si, si
    jz .no_params_copy

    mov ax, PROGRAM_LOAD_SEG
    mov es, ax
    mov di, PROGRAM_PARAMS_OFF
.copy_param:
    lodsb
    stosb
    test al, al
    jnz .copy_param

.no_params_copy:
    pop es
    pop di
    pop si
    pop ax

    mov [bin_stack_save], sp
    mov [bin_ss_save], ss

    call install_program_thunk
    call DisableMouse

    test si, si
    jz .si_zero
    mov si, PROGRAM_PARAMS_OFF
.si_zero:

    mov ax, PROGRAM_LOAD_SEG
    cli
    mov ss, ax
    mov sp, COM_STACK_TOP         ; 0xFFFE, top of the program segment
    push cs                       ; [SP+4] kernel CS for the thunk's retf
    push word .program_done       ; [SP+2] IP for the thunk's retf
    push word PROGRAM_THUNK_OFF   ; [SP+0] target of the program's near ret
    sti

    mov ds, ax                    ; SS == DS == ES == CS == PROGRAM_LOAD_SEG
    mov es, ax

    jmp PROGRAM_LOAD_SEG:PROGRAM_LOAD_OFF

.program_done:
    cli
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax
    mov ss, [bin_ss_save]
    mov sp, [bin_stack_save]
    sti

    mov byte [sched_cur_task], 0
    mov byte [sched_tasks + TASK_STATE], TASK_S_RUNNING

    call fs_reset_floppy
    call EnableMouse
    call font_reinstall
    call load_and_apply_theme

    ret

; ============ Execute COM Program ============

execute_com:
    ; Save current stack
    mov [com_stack_save], sp
    mov [com_ss_save], ss
    mov byte [com_active], 1
    mov ax, [program_seg_runtime]
    mov [dos_current_psp], ax
    mov [dta_segment], ax
    mov word [dta_offset], 0x0080
    mov [dosmem_prog_base], ax
    mov word [dosmem_prog_paras], 0x1000
    add ax, 0x1000 + 1
    mov [dosmem_env_seg], ax

    mov ax, [dosmem_top_seg]
    mov [exe_mem_top], ax

    mov word [exe_name_ptr], command
    mov word [exe_parent_psp], 0
    mov word [exe_tail_seg], 0
    mov ax, [program_seg_runtime]
    mov si, [param_list]
    call exe_build_psp

    call api_dos_init

    ; Setup COM program environment
    mov ax, [program_seg_runtime]
    mov ds, ax
    mov es, ax

    ; Setup COM program stack
    cli
    mov ss, ax
    mov sp, COM_STACK_TOP
    sti

    call mouse_dos_begin

    mov ah, 0x00
    mov al, 0x03
    int 0x10

    push word 0x0000

    ; Jump to COM program entry point (COM_ENTRY_OFFSET).
    ; DS already points to COM segment, so use DS directly as CS.
    push ds                    ; CS
    push word COM_ENTRY_OFFSET ; IP
    retf                       ; Jump

.com_return:
    jmp int20_handler


total_fail:
    mov si, invalid_msg
    call print_string_red
    call print_newline
    jmp get_cmd

no_kernel_allowed:
    mov si, kern_warn_msg
    call print_string_red
    call print_newline
    jmp get_cmd


; ------------------------------------------------------------------

clear_screen:
    call string_clear_screen
    jmp get_cmd

print_ver:
    call print_newline
    mov si, version_msg
    call print_string
    call print_newline
    jmp get_cmd

exit:
    jmp reboot_system

; ===================== Date and Time Functions =====================

; -----------------------------
; Prints date (DD/MM/YY)
; IN  : Nothing
print_date:
    mov si, date_msg
    call print_string

    mov bx, tmp_string
    call string_get_date_string
    mov si, bx
    call print_string_cyan
    call print_newline
    jmp get_cmd

; -----------------------------
; Prints time (HH:MM:SS)
; IN  : Nothing
print_time:
    mov si, time_msg
    call print_string

    mov bx, tmp_string
    call string_get_time_string
    mov si, bx
    call print_string_cyan
    call print_newline
    jmp get_cmd

; -----------------------------
; One second delay
; IN  : Nothing
delay_ms:
    pusha
    mov ax, dx
    mov cx, 1000
    mul cx
    mov cx, dx
    mov dx, ax
    mov ah, 0x86
    int 0x15
    popa
    ret

do_shutdown:
    mov si, shut_melody
    call play_melody

    pusha

    mov ax, 5300h
    xor bx, bx
    int 15h
    jc APM_error

    mov ax, 5301h
    xor bx, bx
    int 15h

    mov ax, 530Eh
    mov cx, 0102h
    xor bx, bx
    int 15h

    mov ax, 5307h
    mov bx, 0001h
    mov cx, 0003h
    int 15h

    hlt

APM_error:
    mov si, APM_error_msg
    call print_string_red

    call print_newline

    popa

    jmp get_cmd

do_reboot:
    jmp reboot_system

reboot_system:
    cli
    mov ax, 0x0040
    mov ds, ax
    ; Force cold boot path so BIOS reinitializes hardware state.
    mov word [0x0072], 0x0000
    jmp 0FFFFh:0000h

; ===================== File Operation Functions =====================

list_directory:
    call print_newline

    cmp byte [current_directory], 0
    je .show_root

    call print_drive_prefix
    mov si, current_directory
    call print_string
    jmp .show_path_done

.show_root:
    call print_drive_prefix

.show_path_done:
    call print_newline
    call print_newline

    mov ax, dirlist
    call fs_get_file_list
    mov word [file_count], dx

    mov ax, KERNEL_WORK_SEG
    mov es, ax
    mov si, dirlist
    mov word [.files_in_row], 0

.print_entry:
    cmp byte [es:si], 0
    je .done_entries

    push si
    mov cx, 12
    mov ah, 0x0E
    mov bl, COLOR_WHITE
.print_name_char:
    es lodsb
    int 0x10
    loop .print_name_char
    pop si

    mov ah, 0x0E
    mov al, ' '
    mov bl, 0x0F
    int 0x10
    int 0x10

    test byte [es:si+16], 0x10
    jnz .print_dir_marker

    mov ax, [es:si+12]
    mov dx, [es:si+14]
    mov bl, COLOR_WHITE
    call .print_size_decimal
    jmp .after_size

.print_dir_marker:
    push si
    mov si, .dir_marker_str
    call print_string
    pop si
    mov word [.size_digits], 5

.after_size:
    inc word [.files_in_row]
    cmp word [.files_in_row], 3
    je .add_newline

    mov ax, 12
    sub ax, [.size_digits]
    mov cx, ax
    jcxz .next_entry
    mov ah, 0x0E
    mov al, ' '
    mov bl, COLOR_WHITE
.pad_column:
    int 0x10
    loop .pad_column
    jmp .next_entry

.add_newline:
    mov word [.files_in_row], 0
    call print_newline

.next_entry:
    add si, 18
    jmp .print_entry

.done_entries:
    push ds
    pop es

    cmp word [.files_in_row], 0
    je .no_final_newline
    call print_newline
.no_final_newline:
    call print_newline

    mov ax, [file_count]
    call string_int_to_string
    mov si, ax
    call print_string_cyan
    mov si, files_msg
    call print_string

    mov si, .sep
    call print_string

    call fs_free_space
    call fs_clus_to_kb
    mov [.freespace_lo], ax
    mov [.freespace_hi], dx
    mov ax, [fs_total_clus]
    call fs_clus_to_kb
    sub ax, [.freespace_lo]
    sbb dx, [.freespace_hi]
    mov bl, COLOR_GREEN
    call .print_size_decimal
    mov si, .kb_msg
    call print_string

    call print_newline
    call print_newline

    mov ax, [.freespace_lo]
    mov dx, [.freespace_hi]
    mov bl, COLOR_GREEN
    call .print_size_decimal
    mov si, .free_msg
    call print_string

    call print_newline
    call print_newline

    jmp get_cmd

.print_size_decimal:
    mov [.sd_color], bl
    mov word [.size_digits], 0
    push bx
    push cx
    push dx
    xor cx, cx
.sd_push_digits:
    mov bx, ax
    or bx, dx
    je .sd_check_zero
    mov bx, 10
    push ax
    mov ax, dx
    xor dx, dx
    div bx
    mov [.sd_qhi], ax
    pop ax
    div bx
    push dx
    mov dx, [.sd_qhi]
    inc cx
    inc word [.size_digits]
    jmp .sd_push_digits
.sd_check_zero:
    test cx, cx
    jne .sd_pop_digits
    mov ah, 0x0E
    mov al, '0'
    mov bl, [.sd_color]
    int 0x10
    mov word [.size_digits], 1
    jmp .sd_done
.sd_pop_digits:
    mov ah, 0x0E
    mov bl, [.sd_color]
.sd_pop_loop:
    pop dx
    add dl, '0'
    mov al, dl
    int 0x10
    dec cx
    jnz .sd_pop_loop
.sd_done:
    pop dx
    pop cx
    pop bx
    ret

.files_in_row    dw 0
.size_digits     dw 0
.sd_qhi          dw 0
.sd_color        db COLOR_WHITE
.dir_marker_str  db '<DIR>', 0
.free_msg        db ' KB free', 0
.kb_msg          db ' KB', 0
.sep             db '   ', 0
.freespace_lo    dw 0
.freespace_hi    dw 0

cat_file:
    call print_newline
    pusha
    push es

    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .filename_provided

    mov si, nofilename_msg
    call print_string
    call print_newline
    jmp .exit_cat

.filename_provided:
    push ax
    call fs_file_exists
    pop ax
    jc .not_found

    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG

    call fs_load_huge_file
    jc .load_fail

    mov word [.rem_size], ax
    mov word [.rem_size+2], dx

    mov cx, ax
    or cx, dx
    jz .empty_file

    mov word [.curr_seg], PROGRAM_LOAD_SEG
    mov word [.curr_off], PROGRAM_LOAD_OFF
    mov word [.line_count], 0

.print_loop:
    cmp dword [.rem_size], 0
    je .end_cat

    mov es, [.curr_seg]
    mov si, [.curr_off]
    mov al, [es:si]

    inc word [.curr_off]
    jnz .no_wrap

    add word [.curr_seg], 0x1000
.no_wrap:
    sub dword [.rem_size], 1

    cmp al, 0
    je .end_cat

    cmp al, CHAR_LF
    je .handle_newline

    mov ah, 0x0E
    mov bl, COLOR_WHITE
    int 0x10
    jmp .print_loop

.handle_newline:
    mov al, CHAR_CR
    int 0x10
    mov al, CHAR_LF
    int 0x10

    inc word [.line_count]
    cmp word [.line_count], 23
    jne .print_loop

    push si
    push es
    mov si, .continue_msg
    call print_string_cyan

    mov ah, 0
    int 16h

    mov si, .clear_msg
    call print_string

    mov word [.line_count], 0
    pop es
    pop si
    jmp .print_loop

.end_cat:
    call print_newline
    call print_newline
    jmp .exit_cat

.empty_file:
    mov si, .empty_msg
    call print_string_red
    call print_newline
    jmp .exit_cat

.not_found:
    mov si, notfound_msg
    call print_string_red
    call print_newline
    jmp .exit_cat

.load_fail:
    mov si, .load_err_msg
    call print_string_red
    call print_newline

.exit_cat:
    pop es
    popa
    call print_newline
    jmp get_cmd

.line_count   dw 0
.curr_seg     dw 0
.curr_off     dw 0
.rem_size     dd 0

.continue_msg db 13, ' -- Press key -- ', 0
.clear_msg    db 13, '                 ', 13, 0
.empty_msg    db 'File is empty', 0
.load_err_msg db 'Error loading file', 0

del_file:
    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    mov si, ax
    mov di, kernel_file
    call string_string_compare
    jc .kernel_protected
    mov si, ax
    mov di, .kernel_file_lowc
    call string_string_compare
    jc .kernel_protected
    call fs_remove_file
    jc .failure
    mov si, .success_msg
    call print_string_green
    call print_newline
    jmp get_cmd

.kernel_protected:
    mov si, kern_warn2_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.success_msg      db 'Deleted file.', 0
.kernel_file_lowc db 'kernel.bin', 0
.failure_msg      db 'Could not delete file - does not exist or write protected', 0

size_file:
    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    call fs_get_file_size
    jc .failure
    push dx
    push bx
    mov si, .size_msg
    call print_string
    pop ax
    pop dx
    call string_int32_to_string
    mov si, ax
    call print_string_cyan
    mov si, .bytes_msg
    call print_string
    call print_newline
    jmp get_cmd

.failure:
    mov si, notfound_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.size_msg  db 'Size: ', 0
.bytes_msg db ' bytes', 0

copy_file:
    mov word si, [param_list]
    call string_string_parse
    mov word [.tmp], bx
    test bx, bx
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    mov dx, ax
    mov ax, bx
    call fs_file_exists
    jnc .already_exists
    mov ax, dx
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jc .load_fail
    ; DX:AX = file size
    mov bx, ax                  ; size_low
    mov di, dx                  ; size_high
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    mov word ax, [.tmp]
    call fs_write_huge_file
    jc .write_fail
    mov si, .success_msg
    call print_string_green
    call print_newline
    jmp get_cmd

.load_fail:
    mov si, notfound_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.write_fail:
    mov si, writefail_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.already_exists:
    mov si, exists_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.tmp dw 0
.success_msg db 'File copied successfully', 0

ren_file:
    mov word si, [param_list]
    call string_string_parse
    test bx, bx
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    mov cx, ax
    mov ax, bx
    call fs_file_exists
    jnc .already_exists
    mov ax, cx
    call fs_rename_file
    jc .failure
    mov si, .success_msg
    call print_string_green
    call print_newline
    jmp get_cmd

.already_exists:
    mov si, exists_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.success_msg db 'File renamed successfully', 0
.failure_msg db 'Operation failed - file not found or invalid filename', 0

touch_file:
    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    call fs_file_exists
    jnc .already_exists
    call fs_create_file
    jc .failure
    mov si, .success_msg
    call print_string_green
    call print_newline
    jmp get_cmd

.already_exists:
    mov si, exists_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.success_msg db 'File created successfully', 0
.failure_msg db 'Could not create file - invalid filename or disk error', 0

write_file:
    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .filename_provided
    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename_provided:
    test bx, bx
    jne .text_provided
    mov si, notext_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.text_provided:
    mov word [.filename], ax
    mov ax, bx
    call string_string_length
    mov cx, ax
    mov word ax, [.filename]
    call fs_write_file
    jc .failure
    mov si, .success_msg
    call print_string_green
    call print_newline
    jmp get_cmd

.failure:
    mov si, writefail_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.filename dw 0
.success_msg db 'File written successfully', 0
.notext_msg db 'No text provided for writing', 0

; -----------------------------
; Set VGA background color
; IN  : AL = color number (0-15)
set_background_color:
    pusha
    mov ah, 0x0B
    mov bh, 0
    mov bl, al
    int 0x10

    popa
    ret

wait_for_key:
    pusha
    xor ax, ax
    mov ah, 10h
    int 16h
    mov [.tmp_buf], ax
    popa
    mov ax, [.tmp_buf]
    ret

.tmp_buf    dw 0


mkdir_command:
    call print_newline
    pusha

    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    je .no_dirname

    mov si, ax
    push ax
    call string_string_length
    cmp ax, 8
    jg .name_too_long
    pop ax

    mov [.dirname], ax

    mov ax, [.dirname]
    call fs_file_exists
    jnc .already_exists

    mov ax, [.dirname]
    call fs_create_directory
    jc .failure

    mov si, .success_msg
    call print_string_green
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.no_dirname:
    mov si, .no_dirname_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.name_too_long:
    pop ax
    mov si, .name_too_long_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.already_exists:
    mov si, .already_exists_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.dirname            dw 0
.success_msg        db 'Directory created successfully', 0
.no_dirname_msg     db 'No directory name provided', 0
.name_too_long_msg  db 'Directory name too long (max 8 characters)', 0
.already_exists_msg db 'File or directory already exists', 0
.failure_msg        db 'Could not create directory - disk error', 0

deldir_command:
    call print_newline
    pusha

    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    je .no_dirname

    mov si, ax
    mov di, .dirname_buffer
    call string_string_copy

    mov ax, .dirname_buffer
    call string_string_length
    cmp ax, 8
    jg .name_too_long

    mov si, .dirname_buffer
    xor cx, cx
.check_dot:
    lodsb
    cmp al, 0
    je .no_extension
    cmp al, '.'
    je .has_extension
    inc cx
    jmp .check_dot

.no_extension:
    mov si, .dirname_buffer
    add si, cx
    mov byte [si], '.'
    inc si
    mov byte [si], 'D'
    inc si
    mov byte [si], 'I'
    inc si
    mov byte [si], 'R'
    inc si
    mov byte [si], 0

.has_extension:
    mov ax, .dirname_buffer
    mov [.dirname], ax

    mov ax, [.dirname]
    call fs_file_exists
    jc .not_found

    mov ax, [.dirname]
    call fs_is_directory
    jc .not_directory

    mov ax, [.dirname]
    call fs_remove_directory
    jc .failure

    mov si, .success_msg
    call print_string_green
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.no_dirname:
    mov si, .no_dirname_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.name_too_long:
    mov si, .name_too_long_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.not_found:
    mov si, notfound_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.not_directory:
    mov si, .not_directory_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.dirname            dw 0
.dirname_buffer     times 16 db 0
.success_msg        db 'Directory deleted successfully', 0
.no_dirname_msg     db 'No directory name provided', 0
.name_too_long_msg  db 'Directory name too long (max 8 characters)', 0
.not_directory_msg  db 'Not a directory', 0
.failure_msg        db 'Could not delete directory - not empty or disk error', 0

cd_command:
    call print_newline
    pusha

    mov word si, [param_list]
    call string_string_parse

    test ax, ax
    je .show_current

    ; Check for ".."
    mov si, ax
    mov di, .dotdot_str
    call string_string_compare
    jc .go_parent

    ; Check for "/" or "\" (go to root)
    mov si, ax
    cmp byte [si], '/'
    je .go_root
    cmp byte [si], '\'
    je .go_root

    ; Copy full path to work buffer
    mov si, ax
    mov di, .path_buffer
    call string_string_copy

    ; Save state for rollback on failure
    mov ax, [current_dir_cluster]
    mov [.saved_cluster], ax
    mov si, current_directory
    mov di, .saved_dir
    call string_string_copy

    ; Process path components separated by '/'
    mov si, .path_buffer

.next_path_component:
    cmp byte [si], 0
    je .cd_path_done

    ; Extract next component up to '/' or end
    mov di, .comp_buffer
    xor cx, cx

.copy_comp:
    lodsb
    cmp al, '/'
    je .comp_sep
    cmp al, '\'
    je .comp_sep
    cmp al, 0
    je .comp_end
    stosb
    inc cx
    jmp .copy_comp

.comp_sep:
    mov byte [di], 0
    jmp .process_comp

.comp_end:
    mov byte [di], 0
    dec si                  ; point back at null for loop exit

.process_comp:
    push si                 ; save remaining path position

    ; Skip empty components (e.g., "//")
    test cx, cx
    je .skip_empty_comp

    ; Check for ".." component
    cmp word [.comp_buffer], '..'
    jne .not_dotdot_comp
    cmp byte [.comp_buffer + 2], 0
    jne .not_dotdot_comp
    call fs_parent_directory
    jc .cd_rollback
    jmp .skip_empty_comp

.not_dotdot_comp:
    mov ax, .comp_buffer
    call fs_change_directory
    jnc .skip_empty_comp

    mov si, .comp_buffer
.check_comp_dot:
    lodsb
    cmp al, 0
    je .comp_no_ext
    cmp al, '.'
    je .cd_rollback
    jmp .check_comp_dot

.comp_no_ext:
    mov si, .comp_buffer
    mov ax, si
    call string_string_length
    mov si, .comp_buffer
    add si, ax
    mov byte [si], '.'
    mov byte [si+1], 'D'
    mov byte [si+2], 'I'
    mov byte [si+3], 'R'
    mov byte [si+4], 0

    mov ax, .comp_buffer
    call fs_change_directory
    jc .cd_rollback

.skip_empty_comp:
    pop si
    jmp .next_path_component

.cd_path_done:
    mov si, .success_msg
    call print_string_green
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.cd_rollback:
    pop si                  ; clean remaining path from stack
    ; Restore original state
    mov ax, [.saved_cluster]
    mov [current_dir_cluster], ax
    mov si, .saved_dir
    mov di, current_directory
    call string_string_copy
    jmp .failure

.show_current:
    mov si, .current_msg
    call print_string

    cmp byte [current_directory], 0
    jne .show_path

    call print_drive_prefix
    jmp .show_done

.show_path:
    call print_drive_prefix
    mov si, current_directory
    call print_string_cyan

.show_done:
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.go_parent:
    call fs_parent_directory
    jc .already_root

    mov si, .success_msg
    call print_string_green
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.already_root:
    mov si, .already_root_msg
    call print_string_yellow
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.go_root:
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov si, .success_msg
    call print_string_green
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.failure:
    mov si, .failure_msg
    call print_string_red
    call print_newline
    popa
    call print_newline
    jmp get_cmd

.dotdot_str         db '..', 0
.comp_buffer        times 16 db 0
.path_buffer        times 256 db 0
.saved_dir          times 256 db 0
.saved_cluster      dw 0
.current_msg        db 'Current directory: ', 0
.success_msg        db 'Directory changed', 0
.already_root_msg   db 'Already in root directory', 0
.failure_msg        db 'Directory not found or invalid', 0

rip_terry:
    mov si, .rip_terry
    call print_string

    mov si, risen
    call play_melody
    
    call print_newline

    jmp get_cmd

.rip_terry db "Rest in peace Terry A. Devis (1969 - 2018)", 0

bg_command:
    call print_newline

    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jne .have_arg

    mov si, nofilename_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.have_arg:
    mov [.fname_ptr], ax
    call fs_file_exists
    jc .not_found

    mov ax, [.fname_ptr]
    mov word [ple_param_ptr], ple_no_params
    call ple_execute_bg
    jc .launch_failed

    push ax
    mov si, .bg_started_msg
    call print_string
    pop ax
    add al, '0'
    mov ah, 0x0E
    xor bh, bh
    int 0x10
    call print_newline
    jmp get_cmd

.not_found:
    mov si, notfound_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.launch_failed:
    mov si, .launch_fail_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.fname_ptr        dw 0
.bg_started_msg   db 'Background task started: id = ', 0
.launch_fail_msg  db 'Failed to launch background task', 0

dosver_command:
    mov word si, [param_list]
    call string_string_parse
    test ax, ax
    jz .show_status

    mov si, ax
    call parse_dos_version_str
    jc .bad_version

    mov [cfg_dos_version], ax
    call save_system_cfg_file
    jc .save_err

    mov si, .set_ok_msg
    call print_string_green
    mov ax, [cfg_dos_version]
    call dos_version_to_str
    call print_string_green
    call print_newline
    jmp get_cmd

.show_status:
    mov ax, [cfg_dos_version]
    call dos_version_to_str
    call print_string_green
    call print_newline
    mov si, .usage_msg
    call print_string
    call print_newline
    jmp get_cmd

.bad_version:
    mov si, .bad_ver_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.save_err:
    mov si, .save_err_msg
    call print_string_red
    call print_newline
    jmp get_cmd

.usage_msg      db 'Usage: dosver <3.30|5.00|6.00|6.22>', 0
.set_ok_msg     db 'MS-DOS version set to ', 0
.bad_ver_msg    db 'Invalid MS-DOS version. Supported: 3.30, 5.00, 6.00, 6.22', 0
.save_err_msg   db 'Updated in memory, but failed to write SYSTEM.CFG', 0

%INCLUDE "src/kernel/init.asm"                      ; x16-PRos initialisation
%INCLUDE "src/kernel/log.asm"                       ; Log functions
%INCLUDE "src/kernel/features/fs.asm"               ; FAT12 filesystem functions
%INCLUDE "src/kernel/features/string.asm"           ; String functions
%INCLUDE "src/kernel/features/timezone.asm"         ; Timezone config/time helpers
%INCLUDE "src/kernel/features/speaker.asm"          ; PC speaker functions
%INCLUDE "src/kernel/features/bmp_rendering.asm"    ; BMP rendering functions
%INCLUDE "src/kernel/features/themes.asm"           ; Themes
%INCLUDE "src/kernel/features/encrypt.asm"          ; Encryption
%INCLUDE "src/kernel/features/memory.asm"           ; Kernel heap allocator
%INCLUDE "src/kernel/features/sched.asm"            ; Cooperative scheduler
%INCLUDE "src/kernel/features/com/com.asm"          ; COM
%INCLUDE "src/kernel/features/exe/exe.asm"          ; MZ EXE
%INCLUDE "src/kernel/features/ple/ple.asm"          ; PLE
%INCLUDE "src/kernel/features/cp866.asm"            ; .FNT font loading

; ====== DRIVERS ======
%INCLUDE "src/drivers/ps2_mouse.asm"                ; Mouse driver
; =====================

; ====== API ======
%INCLUDE "src/kernel/features/api/api_output.asm"
%INCLUDE "src/kernel/features/api/api_fs.asm"
%INCLUDE "src/kernel/features/api/api_sys.asm"
; =================

; ===================== Data Section =====================
section .data
; ------ Header ------
header db 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB2, 0xB2, 0xB2, 0xB2, 0xB2, 0xB2, 0xDB, 0xDB, ' ', 'x16 PRos v1.2', ' ', 0xDB, 0xDB, 0xB2, 0xB2, 0xB2, 0xB2, 0xB2, 0xB2, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB1, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0xB0, 0

; ------ Help ------
kshell_comands db 'HELP               - get list of commands', 10, 13
               db 'INFO               - system information', 10, 13
               db 'VER                - terminal version', 10, 13
               db 'CLS                - clear screen', 10, 13
               db 'SHUT               - shutdown', 10, 13
               db 'REBOOT             - restart', 10, 13
               db 'DATE               - current date (DD/MM/YY)', 10, 13
               db 'TIME               - current time (HH:MM:SS)', 10, 13
               db 'DIR                - list files', 10, 13
               db 'SIZE   <f>         - file size', 10, 13
               db 'CAT    <f>         - show file', 10, 13
               db 'DEL    <f>         - delete file', 10, 13
               db 'COPY   <f1> <f2>   - copy file (root only)', 10, 13
               db 'REN    <f1> <f2>   - rename file (root only)', 10, 13
               db 'TOUCH  <f>         - create empty file', 10, 13
               db 'WRITE  <f> <text>  - write to file', 10, 13
               db 'VIEW   <f> <flags> - view BMP image', 10, 13
               db 'CD     <dir>       - change directory', 10, 13
               db 'MKDIR  <dir>       - create directory', 10, 13
               db 'DELDIR <dir>       - delete directory', 10, 13
               db 'BG     <f>         - run *.PLE program in the background', 10, 13
               db 'DOSVER <ver>       - change MS-DOS version in comp. layer', 10 , 13 
               db 'EXIT               - exit to bootloader', 10, 13, 0

; ------ About OS ------
info db 10, 13
     db 20 dup(0xC4), ' INFO ', 21 dup(0xC4), 10, 13
     db '  x16 PRos is the simple 16 bit operating', 10, 13
     db '  system written in NASM for x86 PC`s ', 10, 13
     db 47 dup(0xC4), 10, 13
     db '  Author:           PRoX   (https://github.com/PRoX2011)', 10, 13
     db '  Support project:  DALink (https://dalink.to/PRoXdev)', 10, 13
     db '  Source code:      GitHub (https://github.com/PRoX2011/x16-PRos)', 10, 13
     db '  License:          MIT', 10, 13
     db '  OS version:       1.2', 10, 13
     db 0

version_msg db 'PRos Terminal v0.3', 10, 13, 0

; ------ Commands ------
exit_string    db 'EXIT', 0
help_string    db 'HELP', 0
info_string    db 'INFO', 0
cls_string     db 'CLS', 0
dir_string     db 'DIR', 0
ver_string     db 'VER', 0
time_string    db 'TIME', 0
date_string    db 'DATE', 0
cat_string     db 'CAT', 0
del_string     db 'DEL', 0
copy_string    db 'COPY', 0
ren_string     db 'REN', 0
size_string    db 'SIZE', 0
shut_string    db 'SHUT', 0
reboot_string  db 'REBOOT', 0
touch_string   db 'TOUCH', 0
write_string   db 'WRITE', 0
view_string    db 'VIEW', 0
mkdir_string   db 'MKDIR', 0
deldir_string  db 'DELDIR', 0
cd_string      db 'CD', 0
terry_string   db 'TERRY', 0
bg_string      db 'BG', 0
dosver_string  db 'DOSVER', 0

autocomplete_cmd_table:
    dw exit_string, help_string, info_string, cls_string
    dw dir_string, cd_string, ver_string, time_string, date_string
    dw cat_string, del_string, copy_string, ren_string
    dw size_string, shut_string, reboot_string
    dw touch_string, write_string, view_string, mkdir_string
    dw deldir_string, dosver_string
    dw bg_string
    dw 0

; ------ Errors ------
invalid_msg       db 'No such command or program', 0
nofilename_msg    db 'No filename or not enough filenames', 0
notfound_msg      db 'File not found', 0
writefail_msg     db 'Could not write file. Write protected or invalid filename?', 0
exists_msg        db 'Target file already exists!', 0
kern_warn_msg     db 'Cannot execute kernel file!', 0
kern_warn2_msg    db 'Cannot delete kernel file!', 0
notext_msg        db 'No text provided for writing', 0
APM_error_msg     db "APM error or APM not available",0
bad_drive_msg     db 'Drive not ready or does not exist!', 0

time_msg  db 'Current time: ', 0
date_msg  db 'Current date: ', 0

files_msg db ' files', 0

; ------ Sounds ------
start_melody:
    dw 4186, 150
    dw 3136, 150
    dw 2637, 150
    dw 2093, 300
    dw 0, 0


shut_melody:
    dw 2093, 150
    dw 2637, 150
    dw 3136, 150
    dw 4186, 300
    dw 0, 0

risen:
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0E1C, 250
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0E1C, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x0F8B, 500
    dw 1, 5
    dw 0x11A1, 250
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0E1C, 250
    dw 1, 5
    dw 0x11A1, 165
    dw 1, 5
    dw 0x0BEF, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0E1C, 250
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0E1C, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x0F8B, 500
    dw 1, 5
    dw 0x11A1, 250
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x0E1C, 250
    dw 1, 5
    dw 0x11A1, 165
    dw 1, 5
    dw 0x0BEF, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x1537, 250
    dw 1, 5
    dw 0x1537, 250
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0E1C, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0F8B, 170
    dw 1, 5
    dw 0x0BEF, 165
    dw 1, 5
    dw 0x12E9, 165
    dw 1, 5
    dw 0x0F8B, 170
    dw 1, 5
    dw 0x11A1, 165
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0x0F8B, 250
    dw 1, 5
    dw 0x11A1, 250
    dw 1, 5
    dw 0x0F8B, 500
    dw 1, 5
    dw 0x0E1C, 500
    dw 1, 5
    dw 0x1537, 250
    dw 1, 5
    dw 0x1537, 250
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0E1C, 170
    dw 1, 5
    dw 0x0D59, 165
    dw 1, 5
    dw 0x0E1C, 165
    dw 1, 5
    dw 0x0F8B, 170
    dw 1, 5
    dw 0x0BEF, 165
    dw 1, 5
    dw 0x12E9, 165
    dw 1, 5
    dw 0x0F8B, 170
    dw 1, 5
    dw 0x11A1, 165
    dw 1, 5
    dw 0x0D59, 500
    dw 1, 5
    dw 0, 0

file_size            dw 0
param_list           dw 0

x_offset             dw 0
y_offset             dw 0

bin_extension        db '.BIN', 0
com_extension        db '.COM', 0
ple_fallthrough      db 0

total_file_size      dd 0
file_count           dw 0

timezone_offset      dw 0

com_stack_save       dw 0
com_ss_save          dw 0
com_active           db 0
bin_stack_save       dw 0
bin_ss_save          dw 0
program_seg_runtime  dw program_seg

first_boot_value     db '1', 0

kernel_file          db 'KERNEL.BIN', 0
setup_bin_file       db 'SETUP.BIN', 0
user_cfg_file        db 'USER.CFG', 0
password_cfg_file    db 'PASSWORD.CFG', 0
timezone_cfg_file    db 'TIMEZONE.CFG', 0
theme_cfg_file       db 'THEME.CFG', 0
first_boot_file      db 'FIRST_B.CFG', 0
prompt_cfg_file      db 'PROMPT.CFG', 0
autoexec_file        db 'AUTOEXEC.BIN', 0

system_cfg_file      db 'SYSTEM.CFG', 0
cfg_key_logo         db 'LOGO', 0
cfg_key_logo_stretch db 'LOGO_STRETCH', 0
cfg_key_sound        db 'START_SOUND', 0
cfg_key_dos_ver      db 'DOS_VERSION', 0
default_logo_file    db 'LOGO.BMP', 0
cfg_sound_enabled    db 1  ; 1 = True, 0 = False
cfg_logo_enabled     db 1  ; 1 = True, 0 = False
cfg_logo_stretch     db 0  ; 1 = Stretch, 0 = Centered
cfg_dos_version      dw 0x1E03 ; AL=major(3), AH=minor(30)

bin_dir_name         db 'BIN.DIR', 0
conf_dir_name        db 'CONF.DIR', 0
ple_dir_name         db 'PLE.DIR', 0

current_drive_char   db 'A'

login_password_prompt  db 19 dup(' '), 0xC9, 39 dup(0xCD), 0xBB, 10, 13
                       db 19 dup(' '), 0xBA, '        Enter your password:           ', 0xBA, 10, 13
                       db 19 dup(' '), 0xBA, '    _______________________________    ', 0xBA, 10, 13
                       db 19 dup(' '), 0xC0, 39 dup(0xCD), 0xBC, 10, 13, 0

mt                   db '', 10, 13, 0
Sides                dw 2
SecsPerTrack         dw 18

fs_is_fat16          db 0
fs_lba_ok            db 0
fs_num_fats          db 2
fs_part_lba_lo       dw 0
fs_part_lba_hi       dw 0
fs_fat_lba           dw 1
fs_fat_secs          dw 9
fs_root_lba          dw 19
fs_root_secs         dw 14
fs_root_ents         dw 224
fs_spc               dw 1
fs_data_lba          dw 33
fs_total_clus        dw 2847
fs_total_secs_lo     dw 2880
fs_total_secs_hi     dw 0
bootdev              db 0
current_disk         db 0 
fmt_date             dw 1
command_history_top  db 0

saved_disk           db 0
saved_drive_char     db 0
autocomplete_enabled db 0
boot_drive           db 0
sys_drive_char       db 'A'
current_dir_cluster  dw 0
saved_dir_cluster    dw 0

KERNEL_DATA_SIZE equ ($ - $$)

section .text
KERNEL_TEXT_SIZE equ ($ - $$)

section .bss
; ------ Buffers ------
current_logo_file  resb 32
tmp_string         resb 15
command            resb 32
user               resb 32
password           resb 32
encrypted_pass     resb 32
decrypted_pass     resb 32
timezone           resb 32
saved_directory    resb 32
final_prompt       resb 64
temp_prompt        resb 64
save_dir_buffer    resb 256
input              resb 256
current_directory  resb 256
temp_saved_dir     resb 256
temp_saved_cluster resw 1
first_boot_buf     resb 8

kernel_end:
KERNEL_TOTAL_END equ ((((KERNEL_TEXT_SIZE + 3) & ~3) + KERNEL_DATA_SIZE + 3) & ~3) + ($ - $$)
%if KERNEL_TOTAL_END > DISK_BUFFER_OFF
%error "kernel_end exceeds DISK_BUFFER_OFF"
%endif
