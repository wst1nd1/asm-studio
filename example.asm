.text
.p2align 2
.globl _main
_main:
    stp x29, x30, [sp, #-16]!
    mov x29, sp

    adrp x0, Lmessage@PAGE
    add x0, x0, Lmessage@PAGEOFF
    bl _puts

    mov w0, #0
    ldp x29, x30, [sp], #16
    ret

.section __TEXT,__cstring,cstring_literals
Lmessage:
    .asciz "Hello from ARM64 assembly!"
