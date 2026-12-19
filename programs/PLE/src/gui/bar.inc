%define CLK_COL       (80 - 20 - 1)
%define DATE_X        ((CLK_COL + 10) * 8)
%define TRAY_X_TITLE  168
%define TRAY_X_FULL   22
%define TRAY_RIGHT    466
%define TRAY_GAP      4
%define TRAY_PAD_W    24
%define TRAY_MINI_PX  13

draw_menubar:
    pusha
    mov cx, 0
    mov dx, 0
    mov si, 640
    mov di, MENUBAR_H
    mov al, 15
    call gfx_fill_rect
    mov al, 0
    mov cx, 0
    mov bx, 639
    mov dx, MENUBAR_H - 1
    call gfx_hline
    mov cx, TILE_X
    mov dx, TILE_Y
    mov si, TILE_W
    mov di, TILE_H
    mov al, 0x08
    call gfx_fill_rect
    call draw_star
    call draw_tray
    call draw_clock
    popa
    ret

draw_star:
    pusha
    mov si, star_bmp
    xor bp, bp
.row:
    cmp bp, STAR_H
    jae .done
    mov bx, [si]
    add si, 2
    xor di, di
.col:
    cmp di, STAR_W
    jae .nextrow
    mov ax, 0x0400
    mov cx, di
    shr ax, cl
    test bx, ax
    jz .skip
    mov cx, STAR_X
    add cx, di
    mov dx, STAR_Y
    add dx, bp
    mov al, 0xFF
    call gfx_pixel
.skip:
    inc di
    jmp .col
.nextrow:
    inc bp
    jmp .row
.done:
    popa
    ret
star_bmp dw 0x020, 0x020, 0x070, 0x0F8, 0x1FC, 0x7FF, 0x1FC, 0x0F8, 0x070, 0x020, 0x020

draw_clock:
    pusha
    mov ah, 0x0A
    int 0x21
    mov [.hr], ch
    mov [.min], cl
    mov [.sec], dh
    mov ah, 0x0B
    int 0x21
    mov [.cent], ch
    mov [.yr], cl
    mov [.mon], dh
    mov [.day], dl

    mov di, clk_buf
    mov al, [.hr]
    call bin2_to_buf
    mov byte [di], ':'
    inc di
    mov al, [.min]
    call bin2_to_buf
    mov byte [di], ':'
    inc di
    mov al, [.sec]
    call bin2_to_buf
    mov word [di], '  '
    add di, 2
    mov al, [.day]
    call bin2_to_buf
    mov byte [di], '.'
    inc di
    mov al, [.mon]
    call bin2_to_buf
    mov byte [di], '.'
    inc di
    mov al, [.cent]
    call bin2_to_buf
    mov al, [.yr]
    call bin2_to_buf
    mov byte [di], 0

    mov si, clk_buf
    mov cl, CLK_COL
    mov ch, 0
    mov bl, 0xF0
    call font_print_string

    mov al, [.sec]
    mov [clk_last_sec], al
    popa
    ret
.hr   db 0
.min  db 0
.sec  db 0
.cent db 0
.yr   db 0
.mon  db 0
.day  db 0

bin2_to_buf:
    push ax
    push bx
    xor ah, ah
    mov bl, 10
    div bl
    add al, '0'
    mov [di], al
    inc di
    add ah, '0'
    mov [di], ah
    inc di
    pop bx
    pop ax
    ret

; ========================================================================
; HIT_DATE - Tests the pointer against the date field of the clock
; IN : mx, my
; OUT : CF = 1 if the pointer is over the date
; ========================================================================
hit_date:
    push ax
    mov ax, [my]
    cmp ax, MENUBAR_H
    jae .no
    mov ax, [mx]
    cmp ax, DATE_X
    jb .no
    pop ax
    stc
    ret
.no:
    pop ax
    clc
    ret

tick_clock:
    cmp byte [dragging], 0
    jne .ret
    mov ah, 0x0A
    int 0x21
    cmp dh, [clk_last_sec]
    je .ret
    mov ah, 0x22
    int 0x23
    call draw_clock
    mov ah, 0x23
    int 0x23
.ret:
    ret

; ========================================================================
; TRAY_LAYOUT - compute tray pill slots, positions and widths (no drawing)
; IN : nothing
; OUT : [tray_n], [tray_show_title], [tray_slot], [tray_x], [tray_w]
; ========================================================================
tray_layout:
    pusha
    mov byte [tray_n], 0
    mov byte [tray_show_title], 1
    mov word [.total_w], 0

    xor bx, bx
.collect:
    cmp bx, MAX_WIN
    jae .layout
    cmp byte [w_open + bx], 0
    je .cnext
    cmp byte [w_min + bx], 0
    je .cnext

    mov al, [tray_n]
    xor ah, ah
    mov di, ax
    mov [tray_slot + di], bl

    mov al, [w_icon + bx]
    xor ah, ah
    shl ax, 4
    add ax, icon_names
    mov si, ax
    xor cx, cx
.mlen:
    mov al, [si]
    test al, al
    jz .mhave
    cmp al, '.'
    je .mhave
    inc si
    inc cx
    cmp cx, 8
    jb .mlen
.mhave:
    mov ax, cx
    shl ax, 3
    add ax, TRAY_PAD_W

    mov si, di
    shl si, 1
    mov [tray_w + si], ax
    test di, di
    jz .nogap
    add word [.total_w], TRAY_GAP
.nogap:
    add [.total_w], ax
    inc byte [tray_n]
.cnext:
    inc bx
    jmp .collect

.layout:
    cmp byte [tray_n], 0
    je .done

    mov word [.max_w], 128
    mov ax, [.total_w]
    cmp ax, TRAY_RIGHT - TRAY_X_TITLE
    ja .hide_title

    mov word [.cur_x], TRAY_X_TITLE
    jmp .place

.hide_title:
    mov byte [tray_show_title], 0
    mov word [.cur_x], TRAY_X_FULL
    mov ax, [.total_w]
    cmp ax, TRAY_RIGHT - TRAY_X_FULL
    jbe .place

    mov al, [tray_n]
    xor ah, ah
    mov bx, ax
    dec ax
    mov cx, TRAY_GAP
    mul cx
    mov dx, TRAY_RIGHT - TRAY_X_FULL
    sub dx, ax
    mov ax, dx
    xor dx, dx
    div bx
    mov [.max_w], ax

.place:
    xor bx, bx
.pitem:
    cmp bl, [tray_n]
    jae .done
    mov si, bx
    shl si, 1
    mov ax, [tray_w + si]
    cmp ax, [.max_w]
    jbe .wok
    mov ax, [.max_w]
    mov [tray_w + si], ax
.wok:
    mov dx, [.cur_x]
    mov [tray_x + si], dx
    add dx, ax
    add dx, TRAY_GAP
    mov [.cur_x], dx
    inc bx
    jmp .pitem

.done:
    popa
    ret
.total_w dw 0
.cur_x   dw 0
.max_w   dw 0

; ========================================================================
; TRAY_FIND_RECT - look up a minimized slot's pill position in the tray
; IN  : AL = window slot
; OUT : CF = 0, CX = x, DX = width (found)
;       CF = 1 (not found)
; ========================================================================
tray_find_rect:
    push ax
    push bx
    push si
    xor bx, bx
.scan:
    cmp bl, [tray_n]
    jae .miss
    cmp [tray_slot + bx], al
    je .hit
    inc bx
    jmp .scan
.hit:
    mov si, bx
    shl si, 1
    mov cx, [tray_x + si]
    mov dx, [tray_w + si]
    pop si
    pop bx
    pop ax
    clc
    ret
.miss:
    pop si
    pop bx
    pop ax
    stc
    ret

; ========================================================================
; DRAW_TRAY - draw minimized windows as pills in bar
; IN : nothing
; OUT : [tray_n], [tray_slot], [tray_x], [tray_w] populated
; ========================================================================
draw_tray:
    pusha
    call tray_layout
    cmp byte [tray_show_title], 0
    je .draw_loop
    mov si, menu_str
    mov cl, 3
    mov ch, 0
    mov bl, 0xF0
    call font_print_string

.draw_loop:
    mov byte [.i], 0
.ditem:
    mov al, [.i]
    cmp al, [tray_n]
    jae .done
    xor ah, ah
    mov si, ax
    shl si, 1

    mov ax, [tray_w + si]
    mov [.pw], ax
    mov ax, [tray_x + si]
    mov [.px], ax

    mov cx, [.px]
    mov dx, 1
    mov si, [.pw]
    mov di, 15
    mov al, 15
    call gfx_fill_rect

    mov cx, [.px]
    mov dx, 1
    mov si, [.pw]
    mov di, 15
    mov al, 0
    call gfx_rect

    mov cx, [.px]
    inc cx
    mov bx, [.px]
    add bx, [.pw]
    mov dx, 16
    mov al, 7
    call gfx_hline

    mov bl, [.i]
    xor bh, bh
    mov bl, [tray_slot + bx]
    mov al, [w_icon + bx]
    mov [.ico], al
    mov cx, [.px]
    add cx, 4
    mov dx, 2
    call draw_tray_icon

    mov ax, [.pw]
    sub ax, TRAY_PAD_W
    jle .next_item
    shr ax, 3
    mov bx, ax
    mov al, [.ico]
    xor ah, ah
    shl ax, 4
    add ax, icon_names
    mov si, ax
    mov cx, [.px]
    add cx, 20
    mov dx, 1
    call draw_tray_label

.next_item:
    inc byte [.i]
    jmp .ditem

.done:
    popa
    ret
.px      dw 0
.pw      dw 0
.i       db 0
.ico     db 0

; ========================================================================
; DRAW_TRAY_ICON - draw 13x13 mini icon from 32x32 cache
; IN : AL = icon index, CX = x0, DX = y0
; OUT : nothing (all registers preserved)
; ========================================================================
draw_tray_icon:
    pusha
    mov [.x0], cx
    mov [.y0], dx
    xor ah, ah
    mov bx, ax
    cmp byte [icon_has_logo + bx], 0
    jne .has_logo

    mov cx, [.x0]
    inc cx
    mov dx, [.y0]
    inc dx
    mov si, 11
    mov di, 11
    mov al, 0
    call gfx_rect
    popa
    ret

.has_logo:
    shl bx, 10
    add bx, LOGO_CACHE_OFF + 99
    mov si, bx
    xor bp, bp
.row:
    cmp bp, TRAY_MINI_PX
    jae .done
    xor di, di
.col:
    cmp di, TRAY_MINI_PX
    jae .next_row

    mov al, [si]
    mov ah, [si + 1]
    call .darker
    mov ah, [si + 32]
    call .darker
    mov ah, [si + 33]
    call .darker

    mov cx, [.x0]
    add cx, di
    mov dx, [.y0]
    add dx, bp
    call gfx_pixel

    add si, 2
    inc di
    jmp .col
.next_row:
    add si, 38
    inc bp
    jmp .row
.done:
    popa
    ret
.darker:
    cmp al, 0
    je .dk_ret
    cmp ah, 0
    je .dk_take
    cmp al, 8
    je .dk_ret
    cmp ah, 8
    je .dk_take
    cmp al, 15
    je .dk_take
    cmp ah, 15
    je .dk_ret
    cmp al, 7
    je .dk_take
.dk_ret:
    ret
.dk_take:
    mov al, ah
    ret
.x0 dw 0
.y0 dw 0

draw_tray_label:
    pusha
    mov [.sptr], si
    mov [.penx], cx
    mov [.peny], dx
    mov [.left], bx
.ch:
    cmp word [.left], 0
    jle .done
    mov si, [.sptr]
    mov al, [si]
    test al, al
    jz .done
    cmp al, '.'
    je .done
    inc si
    mov [.sptr], si
    xor ah, ah
    shl ax, 4
    add ax, [font_data_off]
    mov [.gptr], ax
    mov word [.r], 1
.row:
    cmp word [.r], 14
    jae .next_ch
    push es
    mov es, [font_data_seg]
    mov bx, [.gptr]
    add bx, [.r]
    mov al, [es:bx]
    pop es
    mov [.gbyte], al
    mov word [.c], 0
.col:
    cmp word [.c], 8
    jae .next_row
    mov cl, [.c]
    mov ah, 0x80
    shr ah, cl
    test [.gbyte], ah
    jz .next_col
    mov cx, [.penx]
    add cx, [.c]
    mov dx, [.peny]
    add dx, [.r]
    xor al, al
    call gfx_pixel
.next_col:
    inc word [.c]
    jmp .col
.next_row:
    inc word [.r]
    jmp .row
.next_ch:
    add word [.penx], 8
    dec word [.left]
    jmp .ch
.done:
    popa
    ret
.sptr  dw 0
.penx  dw 0
.peny  dw 0
.left  dw 0
.gptr  dw 0
.gbyte db 0
.r     dw 0
.c     dw 0

; ========================================================================
; TRAY_HANDLE_PRESS - restore minimized window when pill clicked
; IN : [mx], [my]
; OUT : CF = 1 if click was consumed by a tray pill, else CF = 0
; ========================================================================
tray_handle_press:
    pusha
    cmp word [my], MENUBAR_H
    jae .miss
    mov al, [tray_n]
    test al, al
    jz .miss
    xor bx, bx
.scan:
    cmp bl, [tray_n]
    jae .miss
    mov si, bx
    shl si, 1
    mov ax, [mx]
    cmp ax, [tray_x + si]
    jl .next
    mov dx, [tray_x + si]
    add dx, [tray_w + si]
    cmp ax, dx
    jge .next
    mov al, [tray_slot + bx]
    call restore_window
    popa
    stc
    ret
.next:
    inc bx
    jmp .scan
.miss:
    popa
    clc
    ret
