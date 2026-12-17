; Lab 7, variant 14. Print Screen (INT 05h) transposes the text.
; P invokes the same interrupt on keyboards without Print Screen.
.model small
.stack 256
.data
rows    db 'ASSEMBLY'
        db 'KEYBOARD'
        db 'COMPUTER'
WIDTH_  equ 8
HEIGHT_ equ ($-rows)/WIDTH_
hint    db 'Print Screen or P = rotate, 0 = exit',13,10,13,10,'$'
crlf    db 13,10,'$'

.code
old05   dd ?
vertical db 0
dirty    db 1

; Only update flags here. DOS and BIOS calls belong in the main loop.
screen_int proc far
    xor byte ptr cs:[vertical],1
    mov byte ptr cs:[dirty],1
    iret
screen_int endp

draw proc near
    mov ax,0003h             ; clear screen, 80x25 text mode
    int 10h
    mov dx,offset hint
    mov ah,09h
    int 21h

    mov bp,HEIGHT_           ; number of output lines
    mov bx,WIDTH_            ; characters per line
    mov di,1                 ; distance between characters
    cmp byte ptr cs:[vertical],0
    je first_line
    xchg bp,bx
    mov di,WIDTH_
first_line:
    mov si,offset rows
next_line:
    push si
    mov cx,bx
next_char:
    mov dl,[si]
    mov ah,02h
    int 21h
    add si,di
    loop next_char
    mov dx,offset crlf
    mov ah,09h
    int 21h
    pop si
    cmp di,1
    jne next_column
    add si,WIDTH_
    jmp short advance
next_column:
    inc si
advance:
    dec bp
    jnz next_line
    ret
draw endp

start:
    mov ax,@data
    mov ds,ax
    mov ax,3505h             ; save previous ES:BX
    int 21h
    mov word ptr cs:[old05],bx
    mov word ptr cs:[old05+2],es
    push ds
    push cs
    pop ds
    mov dx,offset screen_int
    mov ax,2505h
    int 21h
    pop ds

main_loop:
    xor al,al
    xchg al,cs:[dirty]
    or al,al
    jz check_key
    call draw
check_key:
    mov ah,01h
    int 16h
    jnz read_key
    hlt                      ; wake on timer or keyboard interrupt
    jmp main_loop
read_key:
    xor ah,ah
    int 16h
    cmp al,'0'
    je quit
    or al,20h
    cmp al,'p'
    jne main_loop
    int 05h
    jmp main_loop
quit:
    lds dx,cs:[old05]        ; restore original interrupt vector
    mov ax,2505h
    int 21h
    mov ax,4C00h
    int 21h
end start
