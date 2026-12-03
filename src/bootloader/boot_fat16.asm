; ==================================================================
; x16-PRos -- The x16-PRos FAT16 bootloader
; Copyright (C) 2025 PRoX2011
;
; Loads the kernel (KERNEL.BIN) for execution.
; Uses FAT16 file system.
; ==================================================================

[BITS 16]
[ORG 0x0000]
[CPU 8086]

start: jmp short main
       nop

; ========================= DISK PARAMETERS ========================

; bpbOEM               - 8-byte OEM identifier
; bpbBytesPerSector    - Bytes per sector (512)
; bpbSectorsPerCluster - Sectors per allocation unit (4)
; bpbReservedSectors   - Reserved sectors including boot sector (1)
; bpbNumberOfFATs      - Number of FAT copies (2)
; bpbRootEntries       - Max root directory entries (512)
; bpbTotalSectors      - Total sectors on disk (0 -> use big)
; bpbMedia             - Media descriptor (0xF8 = fixed disk)
; bpbSectorsPerFAT     - Sectors per FAT table (128)
; bpbSectorsPerTrack   - Sectors per track (63)
; bpbHeadsPerCylinder  - Number of heads (16)
; bpbHiddenSectors     - Hidden sectors before partition (0)
; bpbTotalSectorsBig   - Large sector count (131072)
; bsDriveNumber        - Drive number (taken at boot)
; bsUnused             - Reserved (0)
; bsExtBootSignature   - Extended boot sig (0x29)
; bsSerialNumber       - Volume serial number
; bsVolumeLabel        - 11-byte volume label
; bsFileSystem         - 8-byte filesystem type

bpbOEM               DB "x16-PROS"
bpbBytesPerSector    DW 512
bpbSectorsPerCluster DB 4
bpbReservedSectors   DW 1
bpbNumberOfFATs      DB 2
bpbRootEntries       DW 512
bpbTotalSectors      DW 0
bpbMedia             DB 0xf8
bpbSectorsPerFAT     DW 128
bpbSectorsPerTrack   DW 63
bpbHeadsPerCylinder  DW 16
bpbHiddenSectors     DD 0
bpbTotalSectorsBig   DD 131072
bsDriveNumber        DB 0x80
bsUnused             DB 0
bsExtBootSignature   DB 0x29
bsSerialNumber       DD 0x00000000
bsVolumeLabel        DB "x16-PROS   "
bsFileSystem         DB "FAT16   "

; ===================================================================

main:
    cli
    mov ax, 0x07C0
    mov ds, ax
    mov es, ax
    mov ss, ax
    xor sp, sp
    sti
    cld

    mov BYTE [bsDriveNumber], dl
    mov si, msgLoading
    call Print

    mov ah, 0x41
    mov bx, 0x55AA
    int 0x13
    jc LOAD_ROOT
    cmp bx, 0xAA55
    jne LOAD_ROOT
    and cl, 0x01
    mov BYTE [use_lba], cl

LOAD_ROOT:
    mov ax, WORD [bpbReservedSectors]
    add WORD [bpbHiddenSectors], ax
    adc WORD [bpbHiddenSectors + 2], 0

    mov al, BYTE [bpbNumberOfFATs]
    cbw
    mul WORD [bpbSectorsPerFAT]
    add ax, WORD [bpbHiddenSectors]
    adc dx, WORD [bpbHiddenSectors + 2]

    mov cx, WORD [bpbRootEntries]
    shr cx, 1
    shr cx, 1
    shr cx, 1
    shr cx, 1

    add ax, cx
    adc dx, 0
    mov WORD [datasector], ax
    mov WORD [datasector + 2], dx
    sub ax, cx
    sbb dx, 0

.SCAN_SECTOR:
    push cx
    mov bx, 0x0200
    call ReadSector
    mov di, bx
    mov cx, 0x0010
.LOOP:
    push cx
    mov cx, 0x000B
    mov si, ImageName
    push di
    rep cmpsb
    pop di
    je LOAD_FAT
    pop cx
    add di, 0x0020
    loop .LOOP
    pop cx
    inc ax
    jnz .NEXT_ROOT
    inc dx
.NEXT_ROOT:
    loop .SCAN_SECTOR
    jmp short FAILURE

LOAD_FAT:
    pop cx
    pop cx
    mov si, WORD [di + 0x001A]
    mov ax, 0x2000
    mov es, ax

LOAD_IMAGE:
    mov ax, 0x0E2E
    int 0x10

    mov ax, si
    dec ax
    dec ax
    xor ch, ch
    mov cl, BYTE [bpbSectorsPerCluster]
    mul cx
    add ax, WORD [datasector]
    adc dx, WORD [datasector + 2]

.READ_CLUSTER:
    xor bx, bx
    call ReadSector
    mov bx, es
    add bx, 0x0020
    mov es, bx
    inc ax
    jnz .NEXT_SEC
    inc dx
.NEXT_SEC:
    loop .READ_CLUSTER

    mov bx, si
    mov al, bh
    xor ah, ah
    cmp ax, WORD [fatsector]
    je .FAT_READY
    mov WORD [fatsector], ax
    cwd
    add ax, WORD [bpbHiddenSectors]
    adc dx, WORD [bpbHiddenSectors + 2]
    push es
    push ds
    pop es
    mov bx, 0x0200
    call ReadSector
    pop es
    mov bx, si

.FAT_READY:
    xor bh, bh
    shl bx, 1
    mov si, WORD [0x0200 + bx]
    cmp si, 0xFFF8
    jb LOAD_IMAGE

DONE:
    mov dl, BYTE [bsDriveNumber]
    jmp 0x2000:0x0000

FAILURE:
    mov si, msgFailure
    call Print
REBOOT:
    cbw
    int 0x16
    int 0x19

Print:
    lodsb
    or al, al
    jz PrintDone
    mov ah, 0eh
    int 10h
    jmp Print
PrintDone:
    ret

ReadSector:
    push cx
    push si
    push di
    mov di, 0x0005
.SECTORLOOP:
    push ax
    push bx
    push dx
    cmp BYTE [use_lba], 0
    je .CHS
    xor cx, cx
    push cx
    push cx
    push dx
    push ax
    push es
    push bx
    inc cx
    push cx
    mov cl, 0x10
    push cx
    mov si, sp
    mov dl, BYTE [bsDriveNumber]
    mov ah, 0x42
    int 0x13
    add sp, 0x0010
    jmp short .CHECK
.CHS:
    push bx
    mov bx, WORD [bpbSectorsPerTrack]
    mov cx, ax
    mov ax, dx
    xor dx, dx
    div bx
    xchg ax, cx
    div bx
    inc dl
    mov si, dx
    mov dx, cx
    div WORD [bpbHeadsPerCylinder]
    mov dh, dl
    mov cx, si
    mov ch, al
    ror ah, 1
    ror ah, 1
    or cl, ah
    pop bx
    mov dl, BYTE [bsDriveNumber]
    mov ax, 0x0201
    int 0x13
.CHECK:
    jnc .SUCCESS
    xor ax, ax
    int 0x13
    dec di
    pop dx
    pop bx
    pop ax
    jnz .SECTORLOOP
    int 0x18
.SUCCESS:
    pop dx
    pop bx
    pop ax
    pop di
    pop si
    pop cx
    ret

datasector  dd 0x00000000
fatsector   dw 0xFFFF
use_lba     db 0x00
ImageName   db "KERNEL  BIN"
msgLoading  db 0x0D, 0x0A, "Loading kernel", 0x00
msgFailure  db 0x0D, 0x0A, "No KERNEL.BIN", 0x00

TIMES 510-($-$$) DB 0
DW 0xAA55
