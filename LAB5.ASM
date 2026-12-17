; Lab 5, variant 14. Replace each letter with the next one.
MAX_LEN EQU 80

data segment
    PROMPT    db 'Enter a line: $'
    RESULT    db 13,10,'Result: $'
    NEWLINE   db 13,10,'$'
    INPUT_BUF db MAX_LEN+1, 0, (MAX_LEN+1) dup (?)

    ; The first letter is repeated at the end of each alphabet.
    ALPHABETS db 'ABCDEFGHIJKLMNOPQRSTUVWXYZA'
              db 'abcdefghijklmnopqrstuvwxyza'
    ; Russian uppercase and lowercase in CP866, including Yo.
              db 80h,81h,82h,83h,84h,85h,0F0h,86h,87h,88h,89h
              db 8Ah,8Bh,8Ch,8Dh,8Eh,8Fh,90h,91h,92h,93h,94h
              db 95h,96h,97h,98h,99h,9Ah,9Bh,9Ch,9Dh,9Eh,9Fh,80h
              db 0A0h,0A1h,0A2h,0A3h,0A4h,0A5h,0F1h,0A6h,0A7h,0A8h,0A9h
              db 0AAh,0ABh,0ACh,0ADh,0AEh,0AFh,0E0h,0E1h,0E2h,0E3h,0E4h
              db 0E5h,0E6h,0E7h,0E8h,0E9h,0EAh,0EBh,0ECh,0EDh,0EEh,0EFh,0A0h
    ALPHABETS_LEN EQU $ - ALPHABETS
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

    lea dx, PROMPT
    mov ah, 09h
    int 21h

    lea dx, INPUT_BUF
    mov ah, 0Ah
    int 21h

    cld
    lea si, INPUT_BUF+2
    xor cx, cx
    mov cl, INPUT_BUF+1
    jcxz SHOW_RESULT

NEXT_CHAR:
    lodsb
    push cx
    lea di, ALPHABETS
    mov cx, ALPHABETS_LEN
    repne scasb
    jne SAVE_CHAR
    mov al, [di]          ; DI points to the next letter after a match.
SAVE_CHAR:
    mov [si-1], al
    pop cx
    loop NEXT_CHAR

SHOW_RESULT:
    lea dx, RESULT
    mov ah, 09h
    int 21h

    lea dx, INPUT_BUF+2
    xor cx, cx
    mov cl, INPUT_BUF+1
    jcxz FINISH
    mov bx, 1             ; Standard output handle.
    mov ah, 40h
    int 21h

FINISH:
    lea dx, NEWLINE
    mov ah, 09h
    int 21h
    mov ax, 4C00h
    int 21h
code ends
end START
