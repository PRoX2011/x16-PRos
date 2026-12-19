open_window:
    pusha
    xor bx, bx
.fw:
    cmp bx, MAX_WIN
    jae .full
    cmp byte [w_open + bx], 0
    je .got
    inc bx
    jmp .fw
.full:
    popa
    ret
.got:
    mov [.slot], bl
    mov si, bx
    add si, si
    mov ax, [wtile_x + si]
    mov [w_x + si], ax
    mov ax, [wtile_y + si]
    mov [w_y + si], ax
    mov ax, [launch_idx]
    mov [w_icon + bx], al
    mov word [w_w + si], WW
    mov word [w_h + si], WH
    mov byte [w_max + bx], 0
    mov byte [w_min + bx], 0

    mov ah, 0x0E
    int 0x22
    call wp_to_root
    mov ah, 0x09
    mov si, pledir_name
    int 0x22
    jc .ow_fail
    mov ah, 0x09
    mov si, guidir_name
    int 0x22
    jc .ow_fail

    mov ax, [launch_idx]
    shl ax, 4
    mov si, icon_names
    add si, ax
    mov ah, 0x11
    int 0x23
    jc .ow_mem_fail
    xor bh, bh
    mov bl, [.slot]
    mov [w_task + bx], al
    mov byte [w_open + bx], 1
    mov [kbd_slot], bl

    mov ah, 0x0F
    int 0x22

    mov al, [.slot]
    call publish_window
    call full_repaint
    popa
    ret
.ow_mem_fail:
    mov ah, 0x0F
    int 0x22
    mov si, err_oom_msg
    call surf_okay_dialog
    call full_repaint
    popa
    ret
.ow_fail:
    mov ah, 0x0F
    int 0x22
    popa
    ret
.slot       db 0
err_oom_msg db 'Not enough memory', 0

close_window:
    pusha
    xor ah, ah
    mov bx, ax
    mov bl, [w_task + bx]
    call wm_ask_close
    xor bh, bh
    mov bl, [close_slot]
    cmp bl, MAX_WIN
    jae .skip
    mov byte [w_open + bx], 0
    mov byte [w_min + bx], 0
.skip:
    call full_repaint
    popa
    ret

; ========================================================================
; CLOSE_ALL_WINDOWS - shut every hosted program down before quitting
; IN : nothing
; OUT : nothing
; ========================================================================
close_all_windows:
    pusha
    xor bx, bx
.ask:
    cmp bx, MAX_WIN
    jae .wait
    cmp byte [w_open + bx], 0
    je .ask_next
    push bx
    mov bl, [w_task + bx]
    call wm_ask_close
    pop bx
.ask_next:
    inc bx
    jmp .ask

.wait:
    mov cx, QUIT_WAIT_TICKS
.spin:
    call windows_alive
    jnc .done
    push cx
    mov ah, 0x14
    mov cx, 1
    int 0x23
    pop cx
    loop .spin

    xor bx, bx
.kill:
    cmp bx, MAX_WIN
    jae .done
    cmp byte [w_open + bx], 0
    je .kill_next
    push bx
    mov bl, [w_task + bx]
    xor bh, bh
    mov ah, 0x18
    int 0x23
    pop bx
.kill_next:
    inc bx
    jmp .kill
.done:
    popa
    ret

; ========================================================================
; WINDOWS_ALIVE - is any hosted program still running?
; IN : nothing
; OUT : CF = 1 while at least one of them still holds a task slot
; ========================================================================
windows_alive:
    pusha
    xor bx, bx
.slot:
    cmp bx, MAX_WIN
    jae .none
    cmp byte [w_open + bx], 0
    je .next
    push bx
    mov bl, [w_task + bx]
    xor bh, bh
    mov ah, 0x17
    int 0x23
    pop bx
    jc .next
    test al, al
    jnz .alive
.next:
    inc bx
    jmp .slot
.alive:
    popa
    stc
    ret
.none:
    popa
    clc
    ret

reap_dead_windows:
    pusha
    mov byte [.changed], 0
    mov word [.i], 0
.rl:
    mov bx, [.i]
    cmp bx, MAX_WIN
    jae .fin
    cmp byte [w_open + bx], 0
    je .next
    mov bl, [w_task + bx]
    xor bh, bh
    mov ah, 0x17
    int 0x23
    jc .dead
    test al, al
    jnz .next
.dead:
    mov bx, [.i]
    mov byte [w_open + bx], 0
    mov byte [w_min + bx], 0
    mov byte [.changed], 1
.next:
    inc word [.i]
    jmp .rl
.fin:
    call wm_sweep
    cmp byte [.changed], 0
    je .ret
    call full_repaint
.ret:
    popa
    ret
.changed db 0
.i       dw 0

toggle_maximize:
    pusha
    xor ah, ah
    mov bx, ax
    mov si, ax
    add si, si
    cmp byte [w_max + bx], 0
    jne .restore
    mov ax, [w_x + si]
    mov [w_rx + si], ax
    mov ax, [w_y + si]
    mov [w_ry + si], ax
    mov ax, [w_w + si]
    mov [w_rw + si], ax
    mov ax, [w_h + si]
    mov [w_rh + si], ax
    mov word [w_x + si], 0
    mov word [w_y + si], MENUBAR_H
    mov word [w_w + si], 640
    mov word [w_h + si], 480 - MENUBAR_H
    mov byte [w_max + bx], 1
    jmp .apply
.restore:
    mov ax, [w_rx + si]
    mov [w_x + si], ax
    mov ax, [w_ry + si]
    mov [w_y + si], ax
    mov ax, [w_rw + si]
    mov [w_w + si], ax
    mov ax, [w_rh + si]
    mov [w_h + si], ax
    mov byte [w_max + bx], 0
.apply:
    mov al, bl
    call publish_window
    call full_repaint
    popa
    ret

; ========================================================================
; ZOOM_WIN_TRAY - animate slot BL between window rect and tray pill rect
; IN  : BL = window slot, AL = 0 (win -> tray) or 1 (tray -> win)
;       CX = pill x, DX = pill width
; OUT : nothing (all registers preserved)
; ========================================================================
zoom_win_tray:
    pusha
    mov si, zoom_src
    mov di, zoom_dst
    test al, al
    jz .dirs
    xchg si, di
.dirs:
    mov [di + 0], cx
    mov word [di + 2], 1
    mov [di + 4], dx
    mov word [di + 6], 15

    xor bh, bh
    add bx, bx
    mov ax, [w_x + bx]
    mov [si + 0], ax
    mov ax, [w_y + bx]
    mov [si + 2], ax
    mov ax, [w_w + bx]
    mov [si + 4], ax
    mov ax, [w_h + bx]
    mov [si + 6], ax

    mov ah, 0x22
    int 0x23
    call zoom_rect
    popa
    ret

; ========================================================================
; MINIMIZE_WINDOW - collapse a window into the top menubar tray
; IN  : AL = window slot
; OUT : nothing (all registers preserved)
; ========================================================================
minimize_window:
    pusha
    xor ah, ah
    mov bx, ax
    cmp bx, MAX_WIN
    jae .done
    cmp byte [w_open + bx], 0
    je .done
    cmp byte [w_min + bx], 0
    jne .done
    mov byte [w_min + bx], 1
    cmp [kbd_slot], bl
    jne .anim
    mov byte [kbd_slot], 0xFF
.anim:
    call tray_layout
    mov al, bl
    call tray_find_rect
    jc .pub
    xor al, al
    call zoom_win_tray
.pub:
    mov al, bl
    call publish_window
    call publish_all_clips
    call full_repaint
.done:
    popa
    ret

; ========================================================================
; RESTORE_WINDOW - bring a minimized window back from the menubar tray
; IN  : AL = window slot
; OUT : nothing (all registers preserved)
; ========================================================================
restore_window:
    pusha
    xor ah, ah
    mov bx, ax
    cmp bx, MAX_WIN
    jae .done
    cmp byte [w_open + bx], 0
    je .done
    cmp byte [w_min + bx], 0
    je .done
    mov al, bl
    call tray_find_rect
    jc .apply
    mov al, 1
    call zoom_win_tray
.apply:
    mov byte [w_min + bx], 0
    mov [kbd_slot], bl
    mov al, bl
    call publish_window
    call publish_all_clips
    call full_repaint
.done:
    popa
    ret

adopt_tasks:
    pusha
    mov ah, 0x15
    int 0x23
    mov [.self], al
    mov byte [.id], 1
.scan:
    cmp byte [.id], MAX_TASKS
    jae .done
    mov al, [.id]
    cmp al, [.self]
    je .next

    mov bl, [.id]
    mov ah, 0x17
    int 0x23
    jc .next
    test al, al
    jz .next
    test ah, 0x80
    jnz .next

    call adopt_one
.next:
    inc byte [.id]
    jmp .scan
.done:
    popa
    ret
.self db 0
.id   db 0

adopt_one:
    pusha
    xor bx, bx
.fw:
    cmp bx, MAX_WIN
    jae .full
    cmp byte [w_open + bx], 0
    je .got
    inc bx
    jmp .fw
.full:
    popa
    ret
.got:
    mov [.slot], bl
    mov si, bx
    add si, si
    mov ax, [wtile_x + si]
    mov [w_x + si], ax
    mov ax, [wtile_y + si]
    mov [w_y + si], ax
    mov word [w_w + si], WW
    mov word [w_h + si], WH
    mov byte [w_max + bx], 0
    mov byte [w_min + bx], 0

    xor bh, bh
    mov bl, [.slot]
    mov al, [adopt_tasks.id]
    mov [w_task + bx], al
    mov byte [w_open + bx], 1
    mov [kbd_slot], bl

    mov bl, [adopt_tasks.id]
    mov di, adopt_name
    mov ah, 0x19
    int 0x23
    jc .titled
    call adopt_match_icon
.titled:
    mov al, [.slot]
    call publish_window
    popa
    ret
.slot db 0

adopt_match_icon:
    pusha
    xor bh, bh
    mov bl, [adopt_one.slot]
    mov byte [w_icon + bx], 0

    mov word [.i], 0
.probe:
    mov ax, [.i]
    cmp ax, [icon_count]
    jae .done
    shl ax, 4
    mov si, icon_names
    add si, ax
    mov di, adopt_name
.cmp:
    mov al, [si]
    cmp al, [di]
    jne .nomatch
    test al, al
    jz .hit
    inc si
    inc di
    jmp .cmp
.nomatch:
    inc word [.i]
    jmp .probe
.hit:
    xor bh, bh
    mov bl, [adopt_one.slot]
    mov ax, [.i]
    mov [w_icon + bx], al
.done:
    popa
    ret
.i dw 0

adopt_name times 16 db 0
