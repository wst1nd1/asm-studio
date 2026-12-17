; Lab 4. Logical instructions. Variant 14
; Array of 6 bytes. Count the bytes that contain
; no more than three 1-bits.
data segment
    MAS  db 00h, 07h, 0Fh, 81h, 0FFh, 2Ah ; source array
    RES  db ?                             ; result
    MSG  db 'Result: $'                   ; output string
data ends

stk segment stack
    db 256 dup(?)
stk ends

code segment
    assume cs:code, ds:data, ss:stk
START:
    mov  ax, data
    mov  ds, ax          ; load data segment address
    lea  bx, MAS         ; bx - address of current element
    mov  cx, 6           ; cx - loop counter
    xor  dl, dl          ; dl - counter of matching bytes
BEG:
    mov  al, [bx]        ; read next byte of array
    xor  ah, ah          ; ah - number of 1-bits in byte
CNT:
    test al, al          ; any 1-bits left?
    jz   CHECK           ; no - counting finished
    shr  al, 1           ; lowest bit -> CF
    adc  ah, 0           ; ah = ah + CF
    jmp  CNT
CHECK:
    cmp  ah, 3           ; no more than three 1-bits?
    ja   SKIP            ; more - skip this byte
    inc  dl              ; else increment counter
SKIP:
    inc  bx              ; go to next byte
    loop BEG
    mov  RES, dl         ; save result

    mov  ah, 09h         ; print string
    lea  dx, MSG
    int  21h
    mov  dl, RES         ; print result (one digit)
    add  dl, '0'
    mov  ah, 02h
    int  21h

QUIT:
    mov  ax, 4C00h       ; exit code 0
    int  21h             ; return to DOS
code ends
end START
