default rel
build_version macos,11,0
global _main
extern _puts

section .text
_main:
    push rbp
    mov rbp, rsp
    lea rdi, [message]
    call _puts
    xor eax, eax
    pop rbp
    ret

section .data
message: db "Hello from x86-64 assembly!", 0
