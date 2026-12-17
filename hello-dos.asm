data segment
    message db 'Hello from DOS!', 13, 10, '$'
data ends

stk segment stack
    db 128 dup (?)
stk ends

code segment
    assume cs:code, ds:data, ss:stk
start:
    mov ax, data
    mov ds, ax
    lea dx, message
    mov ah, 09h
    int 21h
    mov ax, 4C00h
    int 21h
code ends
end start
