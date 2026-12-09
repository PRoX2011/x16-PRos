init_system:
    xor ax, ax
    mov es, ax
    mov word [es:0x80], int20_handler
    mov word [es:0x82], cs

    mov word [es:0x2F*4], int2F_handler
    mov word [es:0x2F*4 + 2], cs

    sti
    cld

    call init_segments
    call init_disks
    call init_timer
    call init_memory
    call init_api
    call init_configs
    call init_display
    call init_security
    call init_modules
    call init_autoexec
    ret

init_segments:
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax

    ; Install the 1-byte retf thunk in PROGRAM_LOAD_SEG so that BIN
    ; programs can be entered via far jmp and exit via plain `ret`.
    call install_program_thunk

    mov si, segment_init_msg
    call log_okay

    ret

init_disks:
    call fs_init_drives

    mov al, 'A'
    mov ah, [boot_drive]
    mov si, drives_table
    xor cx, cx
    mov cl, [drive_count]
.find_boot:
    jcxz .boot_select
    cmp ah, [si + 1]
    je .boot_found
    add si, 3
    dec cx
    jmp .find_boot
.boot_found:
    mov al, [si]
.boot_select:
    mov [sys_drive_char], al
    call fs_change_drive_letter
    jnc .boot_ready
    mov al, 'A'
    mov [sys_drive_char], al
    call fs_change_drive_letter
.boot_ready:
    call log_clear_on_boot

    mov si, disk_init_msg
    call log_okay

    ret

init_timer:
    mov al, 0xB6
    out 0x43, al
    mov ax, 700
    out 0x42, al
    mov al, ah
    out 0x42, al

    mov si, timer_init_msg
    call log_okay

    ret

init_memory:
    call dosmem_probe_top
    call mem_init

    mov si, memory_init_msg
    call log_okay

    call sched_init

    mov si, sched_init_msg
    call log_okay
    ret

init_api:
    mov si, api_init_msg
    call log_okay

    call api_output_init

    mov si, api_output_init_msg
    call log_okay

    call api_fs_init

    mov si, api_fs_init_msg
    call log_okay

    call api_sys_init

    mov si, api_sys_init_msg
    call log_okay

    call dosvars_init
    call int33_init

    mov si, int33_init_msg
    call log_okay
    ret

init_configs:
    call load_system_cfg
    call load_timezone_cfg
    call load_env_cfg

    mov si, config_init_msg
    call log_okay

    ret

init_display:
    mov si, display_init_msg
    call log_okay

    call InitMouse

    mov si, mouse_init_msg
    call log_okay

    call load_logo_and_display
    call set_video_mode
    call font_load_from_cfg
    ret

init_security:
    call check_first_boot
    call handle_password_check

    mov si, security_init_msg
    call log_okay

    ret

init_modules:
    call load_xms_cfg
    jc .skip

    call save_current_dir
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0
    mov ax, ple_dir_name
    call fs_change_directory
    jc .fail
    mov ax, xms_ple_file
    call ple_load
    jc .fail
    call restore_current_dir

    mov word [ple_param_ptr], xms_load_arg
    xor bl, bl
    call ple_run_loaded
    mov word [ple_param_ptr], ple_no_params

    mov si, xms_load_msg
    call log_okay
    ret

.fail:
    call restore_current_dir
    mov si, xms_load_msg
    call log_error
.skip:
    ret

init_autoexec:
    mov si, shell_init_msg
    call log_okay

    call EnableMouse
    call string_clear_screen
    call print_interface
    call play_startup_sound
    call execute_autoexec_if_exists

    ret

check_first_boot:
    call load_first_boot_cfg
    push ds
    mov ax, CFG_SCRATCH_SEG
    mov ds, ax
    mov al, [CFG_SCRATCH_OFF]
    pop ds
    cmp al, '1'
    je .first_boot
    call load_user_from_config
    call load_prompt_from_config
    ret

.first_boot:
    mov si, first_boot_detected_msg
    call log_warn

    call run_setup_wizard
    call load_user_from_config
    call load_prompt_from_config
    ret

run_setup_wizard:
    mov si, setup_exec_load_msg

    call load_setup_bin
    jc .setup_failed

    call log_okay

    mov word si, [param_list]
    call launch_bin_program
    mov al, [current_drive_char]
    mov [sys_drive_char], al
    ret

.setup_failed:
    call log_error
    ret

load_user_from_config:
    mov si, user_cfg_load_msg

    call load_user_cfg
    jc .use_default

    push bx
    call log_okay
    pop bx

    mov cx, bx
    cmp cx, 31
    jbe .copy
    mov cx, 31
.copy:
    push ds
    mov ax, CFG_SCRATCH_SEG
    mov ds, ax
    mov si, CFG_SCRATCH_OFF
    mov di, user
    rep movsb
    pop ds
    mov byte [di], 0
    ret

.use_default:
    call log_warn
    ret

load_prompt_from_config:
    mov si, prompt_cfg_load_msg

    call load_prompt_cfg
    jc .use_default_prompt

    push bx
    call log_okay
    pop bx

    cmp bx, 63
    jbe .copy
    mov bx, 63
.copy:
    mov cx, bx
    push ds
    mov ax, CFG_SCRATCH_SEG
    mov ds, ax
    mov si, CFG_SCRATCH_OFF
    mov di, temp_prompt
    rep movsb
    pop ds
    mov byte [di], 0

    mov si, temp_prompt
    mov di, final_prompt
    call parse_prompt
    ret

.use_default_prompt:
    call log_warn
    call build_default_prompt
    ret

refresh_prompt:
    cmp byte [temp_prompt], 0
    jne .parse_from_template
    call build_default_prompt
    ret

.parse_from_template:
    mov si, temp_prompt
    mov di, final_prompt
    call parse_prompt
    ret

build_default_prompt:
    mov si, .template
    mov di, temp_prompt
    call string_string_copy

    mov si, temp_prompt
    mov di, final_prompt
    call parse_prompt
    ret
.template db '[$username@PRos] > ', 0

handle_password_check:
    mov si, password_cfg_load_msg

    call load_password_cfg
    jc .no_password

    push bx
    call log_okay
    pop bx
    call decrypt_and_verify_password
    ret

.no_password:
    call log_warn
    ret

decrypt_and_verify_password:
    cmp bx, 31
    jbe .len_ok
    mov bx, 31
.len_ok:
    mov cx, bx
    push ds
    push es
    mov ax, KERNEL_DATA_SEG
    mov es, ax
    mov ax, CFG_SCRATCH_SEG
    mov ds, ax
    mov si, CFG_SCRATCH_OFF
    mov di, encrypted_pass
    push cx
    rep movsb
    pop cx
    pop es
    pop ds
    mov si, encrypted_pass
    mov di, decrypted_pass
    call decrypt_string

    cmp byte [decrypted_pass], 0
    je .no_password_set
    test bx, bx
    je .no_password_set

    mov si, password_check_msg
    call log_okay

    call prompt_for_password
    ret

.no_password_set:
    ret

prompt_for_password:
    call string_clear_screen
.loop:
    call display_password_prompt
    call get_password_input
    call verify_password
    jc .loop

    call string_clear_screen

    mov si, password_correct_msg
    call log_okay
    ret

display_password_prompt:
    mov dh, 12
    mov dl, 0
    call string_move_cursor
    mov si, login_password_prompt
    call print_string

    mov dh, 14
    mov dl, 24
    call string_move_cursor
    ret

get_password_input:
    mov di, .password_buffer
    mov al, 0
    mov cx, 32
    rep stosb

    mov ax, .password_buffer
    call string_input_string
    ret
.password_buffer times 32 db 0

verify_password:
    mov si, get_password_input.password_buffer
    mov di, decrypted_pass
    call string_string_compare
    jc .correct

    call show_wrong_password
    stc
    ret

.correct:
    clc
    ret

show_wrong_password:
    mov dh, 28
    mov dl, 27
    call string_move_cursor
    mov si, .msg
    call print_string_red

    mov ah, 0
    int 16h

    mov dh, 28
    mov dl, 27
    call string_move_cursor
    mov si, .clear
    call print_string_red
    ret
.msg   db 'Wrong password! Try again.', 13, 10, 0
.clear db 80 dup(' '), 0

play_startup_sound:
    cmp byte [cfg_sound_enabled], 1
    jne .skip

    mov si, sound_play_msg
    call log_okay

    mov si, start_melody
    call play_melody
    ret

.skip:
    mov si, sound_disabled_msg
    call log_warn
    ret

execute_autoexec_if_exists:
    mov ax, autoexec_file
    call fs_file_exists
    jc .skip

    mov si, autoexec_found_msg
    call log_okay

    call print_newline

    mov ax, autoexec_file
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jc .skip

    mov word si, [param_list]
    call launch_bin_program
    ret

.skip:
    mov si, autoexec_not_found_msg
    call log_warn
    ret


; Load SYSTEM.CFG
load_system_cfg:
    pusha

    mov byte [cfg_sound_enabled], 1
    mov byte [cfg_logo_enabled], 1
    mov byte [cfg_logo_stretch], 0
    mov word [cfg_dos_version], 0x1E03

    mov si, default_logo_file
    mov di, current_logo_file
    call string_string_copy

    call save_current_dir
    mov al, [sys_drive_char]
    call fs_change_drive_letter
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, system_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    pushf
    push ax
    call restore_current_dir
    pop ax
    popf
    jc .done

    cmp ax, 4095
    jbe .len_ok
    mov ax, 4095
.len_ok:
    push es
    mov bx, CFG_SCRATCH_SEG
    mov es, bx
    mov di, CFG_SCRATCH_OFF
    add di, ax
    mov byte [es:di], 0
    pop es

    call parse_system_cfg_data

.done:
    popa
    ret

parse_system_cfg_data:
    mov word [.kv_handler], .apply_kv
.parse:
    pusha
    push ds
    push es

    mov ax, KERNEL_DATA_SEG
    mov es, ax
    mov ax, CFG_SCRATCH_SEG
    mov ds, ax
    mov si, CFG_SCRATCH_OFF
    cld

.next_line:
    lodsb
    test al, al
    jz .done
    cmp al, ' '
    je .next_line
    cmp al, 9
    je .next_line
    cmp al, 13
    je .next_line
    cmp al, 10
    je .next_line
    cmp al, '#'
    je .skip_eol

    dec si
    mov di, .key_buf
    mov cx, 23
.read_key:
    lodsb
    test al, al
    jz .done
    cmp al, '='
    je .key_eq
    cmp al, ' '
    je .key_ws
    cmp al, 9
    je .key_ws
    cmp al, 13
    je .next_line
    cmp al, 10
    je .next_line
    cmp al, '#'
    je .skip_eol
    cmp al, 'a'
    jb .key_store
    cmp al, 'z'
    ja .key_store
    sub al, 32
.key_store:
    test cx, cx
    jz .read_key
    stosb
    dec cx
    jmp .read_key

.key_ws:
    lodsb
    test al, al
    jz .done
    cmp al, ' '
    je .key_ws
    cmp al, 9
    je .key_ws
    cmp al, '='
    je .key_eq
    cmp al, 10
    je .next_line
    cmp al, 13
    je .next_line
    jmp .skip_eol

.key_eq:
    mov byte [es:di], 0

.val_ws:
    lodsb
    test al, al
    jz .val_empty
    cmp al, ' '
    je .val_ws
    cmp al, 9
    je .val_ws
    cmp al, 13
    je .val_empty
    cmp al, 10
    je .val_empty
    cmp al, '#'
    je .val_comment_empty
    dec si

    mov di, .val_buf
    mov cx, 63
.read_val:
    lodsb
    test al, al
    jz .val_eof
    cmp al, 10
    je .val_end
    cmp al, 13
    je .val_end
    cmp al, '#'
    je .val_comment
    test cx, cx
    jz .read_val
    stosb
    dec cx
    jmp .read_val

.val_comment_empty:
    mov di, .val_buf
.val_comment:
    mov byte [es:di], 0
.skip_after_val:
    lodsb
    test al, al
    jz .val_eof_apply
    cmp al, 10
    je .val_apply
    cmp al, 13
    je .val_apply
    jmp .skip_after_val

.val_empty:
    mov di, .val_buf
    test al, al
    jz .val_eof
.val_end:
    mov byte [es:di], 0
    jmp .val_apply

.val_eof:
    mov byte [es:di], 0
.val_eof_apply:
    dec si

.val_apply:
    push ds
    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov di, .val_buf
.trim_find:
    cmp byte [di], 0
    je .trim_back
    inc di
    jmp .trim_find
.trim_back:
    cmp di, .val_buf
    jbe .trim_done
    dec di
    cmp byte [di], ' '
    je .trim_cut
    cmp byte [di], 9
    je .trim_cut
    jmp .trim_done
.trim_cut:
    mov byte [di], 0
    jmp .trim_back
.trim_done:
    call word [.kv_handler]
    pop ds
    jmp .next_line

.skip_eol:
    lodsb
    test al, al
    jz .done
    cmp al, 10
    je .next_line
    cmp al, 13
    je .next_line
    jmp .skip_eol

.done:
    pop es
    pop ds
    popa
    ret

.apply_kv:
    push si
    push di

    mov si, .key_buf
    mov di, cfg_key_logo
    call string_string_compare
    jc .do_logo

    mov si, .key_buf
    mov di, cfg_key_logo_stretch
    call string_string_compare
    jc .do_stretch

    mov si, .key_buf
    mov di, cfg_key_sound
    call string_string_compare
    jc .do_sound

    mov si, .key_buf
    mov di, cfg_key_dos_ver
    call string_string_compare
    jc .do_dos_ver
    jmp .kv_done

.do_logo:
    cmp byte [.val_buf], 0
    je .kv_done
    mov si, .val_buf
    call .parse_bool
    jc .logo_path
    test al, al
    jnz .kv_done
    mov byte [cfg_logo_enabled], 0
    jmp .kv_done
.logo_path:
    mov si, .val_buf
    mov di, current_logo_file
    mov cx, 31
.copy_logo:
    lodsb
    stosb
    test al, al
    jz .logo_copied
    loop .copy_logo
    mov byte [di], 0
.logo_copied:
    mov byte [cfg_logo_enabled], 1
    jmp .kv_done

.do_stretch:
    mov si, .val_buf
    call .parse_bool
    jc .kv_done
    mov [cfg_logo_stretch], al
    jmp .kv_done

.do_sound:
    mov si, .val_buf
    call .parse_bool
    jc .kv_done
    mov [cfg_sound_enabled], al
    jmp .kv_done

.do_dos_ver:
    mov si, .val_buf
    call parse_dos_version_str
    jc .kv_done
    mov [cfg_dos_version], ax

.kv_done:
    pop di
    pop si
    ret

.parse_bool:
    push si
    lodsb
    cmp al, 'a'
    jb .pb_chk
    cmp al, 'z'
    ja .pb_chk
    sub al, 32
.pb_chk:
    cmp al, 'T'
    je .pb_is_true
    cmp al, '1'
    je .pb_is_true
    cmp al, 'Y'
    je .pb_is_true
    cmp al, 'F'
    je .pb_is_false
    cmp al, '0'
    je .pb_is_false
    cmp al, 'N'
    je .pb_is_false
    pop si
    stc
    ret
.pb_is_true:
    pop si
    mov al, 1
    clc
    ret
.pb_is_false:
    pop si
    xor al, al
    clc
    ret

.str_true   db 'TRUE', 0
.str_false  db 'FALSE', 0
.kv_handler dw 0
.key_buf    times 24 db 0
.val_buf    times 64 db 0

; ========================================================================
; LOAD_ENV_CFG - Load KEY=VALUE pairs from CONF.DIR/ENV.CFG into exe_env_strings
; ========================================================================
load_env_cfg:
    pusha
    push es

    call save_current_dir
    mov al, [sys_drive_char]
    call fs_change_drive_letter
    jc .restore
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, conf_dir_name
    call fs_change_directory
    jc .restore

    mov ax, env_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    pushf
    push ax
    call restore_current_dir
    pop ax
    popf
    jc .missed

    cmp ax, 4095
    jbe .len_ok
    mov ax, 4095
.len_ok:
    mov bx, CFG_SCRATCH_SEG
    mov es, bx
    mov di, CFG_SCRATCH_OFF
    add di, ax
    mov byte [es:di], 0

    mov word [exe_env_strings_len], 0
    mov byte [exe_env_from_cfg], 1
    mov word [parse_system_cfg_data.kv_handler], .append_env_kv
    call parse_system_cfg_data.parse

    mov bx, [exe_env_strings_len]
    mov byte [exe_env_strings + bx], 0
    inc bx
    cmp bx, 1
    jne .store_len
    mov byte [exe_env_strings + bx], 0
    inc bx
.store_len:
    mov [exe_env_strings_len], bx
    mov si, env_cfg_load_msg
    call log_okay
    jmp .done

.restore:
    call restore_current_dir
.missed:
    mov si, env_cfg_missed
    call log_warn
.done:
    pop es
    popa
    ret

.append_env_kv:
    push ax
    push bx
    push cx
    push si
    push di
    push es

    cmp byte [parse_system_cfg_data.key_buf], 0
    je .kv_skip
    cmp byte [parse_system_cfg_data.val_buf], 0
    je .kv_skip

    mov ax, parse_system_cfg_data.key_buf
    call string_string_length
    mov bx, ax
    mov ax, parse_system_cfg_data.val_buf
    call string_string_length
    add ax, bx
    add ax, 2
    mov cx, [exe_env_strings_len]
    add ax, cx
    cmp ax, EXE_ENV_MAX - 1
    ja .kv_skip

    push ds
    pop es
    mov di, exe_env_strings
    add di, cx
    cld

    mov si, parse_system_cfg_data.key_buf
    call .copy_str
    mov al, '='
    stosb
    mov si, parse_system_cfg_data.val_buf
    call .copy_str
    xor al, al
    stosb

    sub di, exe_env_strings
    mov [exe_env_strings_len], di

.kv_skip:
    pop es
    pop di
    pop si
    pop cx
    pop bx
    pop ax
    ret

.copy_str:
    lodsb
    test al, al
    jz .cs_done
    stosb
    jmp .copy_str
.cs_done:
    ret

; ========================================================================
; PARSE_DOS_VERSION_STR - Validate and convert MS-DOS version string
; IN : SI = NUL-terminated version string (DS = KERNEL_DATA_SEG)
; OUT: AX = packed DOS version (AL = major, AH = minor), CF = 0 on match
;      CF = 1 if version is not in the supported whitelist
; ========================================================================
parse_dos_version_str:
    push bx
    push di
    mov bx, dos_version_table
.scan:
    cmp byte [bx], 0
    je .not_found
    mov di, bx
    call string_string_compare
    jc .found
.skip_str:
    cmp byte [bx], 0
    je .next
    inc bx
    jmp .skip_str
.next:
    add bx, 3
    jmp .scan
.found:
    cmp byte [bx], 0
    je .load_ver
    inc bx
    jmp .found
.load_ver:
    mov ax, [bx + 1]
    pop di
    pop bx
    clc
    ret
.not_found:
    pop di
    pop bx
    stc
    ret

; ========================================================================
; DOS_VERSION_TO_STR - Map packed DOS version word to canonical string
; IN : AX = packed DOS version (AL = major, AH = minor)
; OUT: SI = pointer to canonical string (e.g. "3.30")
; ========================================================================
dos_version_to_str:
    push bx
    mov bx, dos_version_table
.scan:
    cmp byte [bx], 0
    je .fallback
    mov si, bx
.skip:
    cmp byte [bx], 0
    je .check
    inc bx
    jmp .skip
.check:
    cmp [bx + 1], ax
    je .done
    add bx, 3
    jmp .scan
.fallback:
    mov si, dos_version_table
.done:
    pop bx
    ret

dos_version_table:
    db '3.30', 0
    dw 0x1E03
    db '5.00', 0
    dw 0x0005
    db '6.00', 0
    dw 0x0006
    db '6.22', 0
    dw 0x1606
    db '3.3', 0
    dw 0x1E03
    db '5.0', 0
    dw 0x0005
    db '6.0', 0
    dw 0x0006
    db 0

; ========================================================================
; SAVE_SYSTEM_CFG_FILE - Rebuild and write SYSTEM.CFG
; OUT: CF = 1 on write error
; ========================================================================
save_system_cfg_file:
    pusha
    push es
    mov ax, CFG_SCRATCH_SEG
    mov es, ax
    mov di, CFG_SCRATCH_OFF
    cld

    mov si, .tpl_1
    call .append
    cmp byte [cfg_logo_enabled], 0
    je .logo_off
    mov si, current_logo_file
    cmp byte [si], 0
    jne .logo_put
    mov si, default_logo_file
    jmp .logo_put
.logo_off:
    mov si, parse_system_cfg_data.str_false
.logo_put:
    call .append
    mov al, 10
    stosb

    mov si, .tpl_2
    call .append
    mov si, parse_system_cfg_data.str_false
    cmp byte [cfg_logo_stretch], 0
    je .str_put
    mov si, parse_system_cfg_data.str_true
.str_put:
    call .append
    mov al, 10
    stosb

    mov si, .tpl_3
    call .append
    mov si, parse_system_cfg_data.str_false
    cmp byte [cfg_sound_enabled], 0
    je .snd_put
    mov si, parse_system_cfg_data.str_true
.snd_put:
    call .append
    mov al, 10
    stosb

    mov si, .tpl_4
    call .append
    mov ax, [cfg_dos_version]
    call dos_version_to_str
    call .append
    mov al, 10
    stosb

    mov bx, di
    sub bx, CFG_SCRATCH_OFF

    call save_current_dir
    mov al, [sys_drive_char]
    call fs_change_drive_letter
    mov byte [current_directory], 0
    mov word [current_dir_cluster], 0

    mov ax, system_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    xor di, di
    call fs_write_huge_file
    pushf
    call restore_current_dir
    popf

    pop es
    popa
    ret

.append:
    lodsb
    test al, al
    jz .ap_done
    stosb
    jmp .append
.ap_done:
    ret

.tpl_1 db '# x16-PRos System Configuration', 10, 'LOGO=', 0
.tpl_2 db 'LOGO_STRETCH=', 0
.tpl_3 db 'START_SOUND=', 0
.tpl_4 db 'DOS_VERSION=', 0

; Load and display Logo
load_logo_and_display:
%ifndef NO_LOGO_DISPLAY
    pusha
    cmp byte [cfg_logo_enabled], 0
    je .done

    mov si, current_logo_file
    mov di, si
    xor cx, cx

.find_slash:
    lodsb
    inc cx
    cmp al, 0
    je .no_path
    cmp al, '/'
    je .path_found
    jmp .find_slash

.path_found:
    mov si, current_logo_file
    mov di, .temp_dir_path
    dec cx

.copy_dir_loop:
    lodsb
    stosb
    dec cx
    jnz .copy_dir_loop

    mov al, '.'
    stosb
    mov al, 'D'
    stosb
    mov al, 'I'
    stosb
    mov al, 'R'
    stosb
    mov byte [di], 0

    inc si

    push si
    mov di, .temp_file_name
.copy_file_loop:
    lodsb
    stosb
    cmp al, 0
    jne .copy_file_loop

    mov ax, .temp_dir_path
    call fs_change_directory
    jc .error_loading

    pop ax
    xor cx, cx
    mov dx, BMP_LOAD_SEG
    call fs_load_huge_file

    pushf
    call fs_parent_directory
    popf

    jnc .display_logo
    jmp .error_loading

.no_path:
    mov ax, current_logo_file
    xor cx, cx
    mov dx, BMP_LOAD_SEG
    call fs_load_huge_file
    jnc .display_logo

.error_loading:
    mov si, logo_missed
    call log_error
    jmp .done

.display_logo:
    mov word [bmp_src_seg], BMP_LOAD_SEG
    mov word [bmp_src_off], 0

    ; Switch to VGA 0x13 (320x200, 256 colors)
    mov ax, 0x13
    int 0x10
    push bx
    cmp byte [cfg_logo_stretch], 1
    je .display_stretched
    call display_bmp
    jmp .wait_key

.display_stretched:
    call display_bmp_stretched

.wait_key:
    mov ah, 0
    int 16h
    mov byte [_palSet], 0
    pop bx

    mov ax, KERNEL_DATA_SEG
    mov ds, ax
    mov es, ax

.done:
    popa
%endif
    ret

.temp_dir_path  times 20 db 0
.temp_file_name times 13 db 0

; Load FIRST_B.CFG
load_first_boot_cfg:
    pusha

    mov ax, conf_dir_name
    call fs_change_directory
    jc .fresh_install

    mov ax, first_boot_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    jc .file_missing

    call fs_parent_directory
    popa
    ret

.file_missing:
    call fs_parent_directory

.fresh_install:
    push es
    mov ax, CFG_SCRATCH_SEG
    mov es, ax
    mov byte [es:CFG_SCRATCH_OFF], '1'
    mov byte [es:CFG_SCRATCH_OFF + 1], 0
    pop es
    popa
    ret

; Load SETUP.BIN
load_setup_bin:
    pusha
    mov ax, setup_bin_file
    mov cx, PROGRAM_LOAD_OFF
    mov dx, PROGRAM_LOAD_SEG
    call fs_load_huge_file
    jnc .done
    mov si, error_message
    call print_string_red
    mov si, setup_failed_msg
    call print_string
    call print_newline
    ; Wait for key press
    mov ah, 0
    int 16h
    stc

.done:
    popa
    ret

; Load USER.CFG
load_user_cfg:
    pusha

    mov ax, conf_dir_name
    call fs_change_directory
    jc .fail_load

    mov ax, user_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    jc .load_failed
    mov [user_cfg_size], ax
    clc
    jmp .after_load
.load_failed:
    stc
.after_load:

    pushf

    call fs_parent_directory

    popf

    jnc .done

.fail_load:
    mov si, user_cfg_missed
    call log_error
    stc

.done:
    popa
    mov bx, [user_cfg_size]
    ret

; Load PROMPT.CFG
load_prompt_cfg:
    pusha
    mov ax, conf_dir_name
    call fs_change_directory
    jc .fail

    mov ax, prompt_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    jc .load_failed
    mov [prompt_cfg_size], ax
    clc
    jmp .after_load
.load_failed:
    stc
.after_load:

    pushf
    call fs_parent_directory
    popf
    jc .fail
    popa
    mov bx, [prompt_cfg_size]
    clc
    ret
.fail:
    mov si, prompt_cfg_missed
    call log_error
    popa
    stc
    ret

load_xms_cfg:
    pusha
    mov ax, conf_dir_name
    call fs_change_directory
    jc .fail

    mov ax, xms_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    pushf
    push ax
    call fs_parent_directory
    pop ax
    popf
    jc .fail
    cmp ax, 2
    jb .fail

    push ds
    mov bx, CFG_SCRATCH_SEG
    mov ds, bx
    cmp word [CFG_SCRATCH_OFF], 'ON'
    pop ds
    jne .fail
    popa
    clc
    ret

.fail:
    popa
    stc
    ret

; Load PASSWORD.CFG
load_password_cfg:
    pusha
    mov ax, conf_dir_name
    call fs_change_directory
    jc .fail

    mov ax, password_cfg_file
    mov cx, CFG_SCRATCH_OFF
    mov dx, CFG_SCRATCH_SEG
    call fs_load_huge_file
    jc .load_failed
    mov [password_cfg_size], ax
    clc
    jmp .after_load
.load_failed:
    stc
.after_load:

    pushf
    call fs_parent_directory
    popf
    jc .fail
    popa
    mov bx, [password_cfg_size]
    clc
    ret
.fail:
    mov si, pass_cfg_missed
    call log_error
    popa
    stc
    ret

; Initialization messages
segment_init_msg         db 'Segment initialization', 0
disk_init_msg            db 'Disks initialisation', 0
timer_init_msg           db 'Timer initialization', 0
memory_init_msg          db 'Memory allocator', 0
sched_init_msg           db 'Task scheduler', 0
api_init_msg             db 'API initialization', 0
api_output_init_msg      db 'Output API (INT 0x21)', 0
api_fs_init_msg          db 'File System API (INT 0x22)', 0
api_sys_init_msg         db 'System API (INT 0x23)', 0
int33_init_msg           db 'Mouse API (INT 0x33)', 0
config_init_msg          db 'Configuration loading', 0
display_init_msg         db 'Display initialization', 0
mouse_init_msg           db 'Mouse driver loaded', 0
security_init_msg        db 'Security check', 0
shell_init_msg           db 'Shell initialization', 0
xms_load_msg             db 'XMS driver (PLE.DIR/XMS.PLE)', 0

; Boot process messages
first_boot_detected_msg  db 'First boot detected', 0
setup_exec_load_msg      db 'Loading SETUP.BIN', 0
user_cfg_load_msg        db 'Loading USER.CFG', 0
password_cfg_load_msg    db 'Loading PASSWORD.CFG', 0
prompt_cfg_load_msg      db 'Loading PROMPT.CFG', 0
env_cfg_load_msg         db 'Loading ENV.CFG', 0
password_check_msg       db 'Password protection enabled', 0
password_correct_msg     db 'Password verified', 0
sound_play_msg           db 'Playing startup sound', 0
sound_disabled_msg       db 'Startup sound disabled', 0
autoexec_found_msg       db 'Executing AUTOEXEC.BIN', 0
autoexec_not_found_msg   db 'AUTOEXEC.BIN not found', 0

; Error messages 
setup_failed_msg         db 'Failed to load SETUP.BIN', 0
user_cfg_missed          db 'USER.CFG not found', 0
pass_cfg_missed          db 'PASSWORD.CFG not found', 0
prompt_cfg_missed        db 'PROMPT.CFG not found', 0
env_cfg_missed           db 'ENV.CFG not found', 0
logo_missed              db 'LOGO.BMP not found', 0
user_cfg_size            dw 0
prompt_cfg_size          dw 0
password_cfg_size        dw 0

xms_cfg_file             db 'XMS.CFG', 0
env_cfg_file             db 'ENV.CFG', 0
xms_ple_file             db 'XMS.PLE', 0
xms_load_arg             db 'LOAD', 0