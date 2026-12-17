; Lab 6, variant 14. Find the first occurrence of a substring.
MAX_LEN EQU 80

data segment
    TEXT_PROMPT   db 'Text (empty to quit): $'
    SEARCH_PROMPT db 13,10,'Substring (empty to quit): $'
    FOUND_MSG     db 13,10,'First position: $'
    NOT_FOUND_MSG db 13,10,'Not found.$'
    NEWLINE       db 13,10,'$'
    TEXT_BUFFER   db MAX_LEN+1, 0, (MAX_LEN+1) dup (?)
    SEARCH_BUFFER db MAX_LEN+1, 0, (MAX_LEN+1) dup (?)
data ends

stk segment stack
    db 256 dup (?)
stk ends

code segment
    assume cs:code, ds:data, es:data, ss:stk
START:
    mov ax, data
    mov ds, ax
    mov es, ax

NEXT_PAIR:
    lea dx, TEXT_PROMPT
    lea bx, TEXT_BUFFER
    call READ_LINE
    cmp byte ptr TEXT_BUFFER+1, 0
    je QUIT

    lea dx, SEARCH_PROMPT
    lea bx, SEARCH_BUFFER
    call READ_LINE
    cmp byte ptr SEARCH_BUFFER+1, 0
    je QUIT

    lea si, TEXT_BUFFER+2
    lea di, SEARCH_BUFFER+2
    xor cx, cx
    mov cl, TEXT_BUFFER+1
    xor dx, dx
    mov dl, SEARCH_BUFFER+1
    call FIND_SUBSTRING
    or ax, ax
    jz SHOW_NOT_FOUND

    push ax
    lea dx, FOUND_MSG
    mov ah, 09h
    int 21h
    pop ax
    call PRINT_UNSIGNED
    jmp SHOW_NEWLINE

SHOW_NOT_FOUND:
    lea dx, NOT_FOUND_MSG
    mov ah, 09h
    int 21h

SHOW_NEWLINE:
    lea dx, NEWLINE
    mov ah, 09h
    int 21h
    jmp NEXT_PAIR

QUIT:
    lea dx, NEWLINE
    mov ah, 09h
    int 21h
    mov ax, 4C00h
    int 21h

; DS:DX = prompt. DS:BX = DOS buffered-input record.
READ_LINE proc near
    push bx
    mov ah, 09h
    int 21h
    pop bx
    mov byte ptr [bx+1], 0
    mov dx, bx
    mov ah, 0Ah
    int 21h
    ret
READ_LINE endp

; DS:SI / CX = text address and length.
; ES:DI / DX = substring address and length.
; Returns one-based position in AX, or zero if there is no match.
; Preserves BX, CX, DX, SI and DI.
FIND_SUBSTRING proc near
    push bx
    push cx
    push si
    push di

    xor ax, ax
    or dx, dx
    jz FIND_DONE
    cmp cx, dx
    jb FIND_DONE

    mov bx, cx
    sub bx, dx
    inc bx                ; Number of possible starting positions.
    mov ax, 1
    cld

COMPARE_AT_POSITION:
    push si
    push di
    mov cx, dx
    repe cmpsb
    pop di
    pop si
    je FIND_DONE

    inc si
    inc ax
    dec bx
    jnz COMPARE_AT_POSITION
    xor ax, ax

FIND_DONE:
    pop di
    pop si
    pop cx
    pop bx
    ret
FIND_SUBSTRING endp

; AX = unsigned number. Print its decimal digits.
PRINT_UNSIGNED proc near
    push ax
    push bx
    push cx
    push dx

    mov bx, 10
    xor cx, cx
NEXT_DIGIT:
    xor dx, dx
    div bx
    push dx
    inc cx
    or ax, ax
    jnz NEXT_DIGIT

PRINT_DIGIT:
    pop dx
    add dl, '0'
    mov ah, 02h
    int 21h
    loop PRINT_DIGIT

    pop dx
    pop cx
    pop bx
    pop ax
    ret
PRINT_UNSIGNED endp
code ends
end START
