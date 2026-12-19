; ЛР 6, вариант 14. Ищем первое вхождение подстроки с учётом регистра.
MAX_LEN EQU 80

data segment
    TEXT_PROMPT   db 'Text (empty to quit): $'
    SEARCH_PROMPT db 13,10,'Substring (empty to quit): $'
    FOUND_MSG     db 13,10,'First position: $'
    NOT_FOUND_MSG db 13,10,'Not found.$'
    NEWLINE       db 13,10,'$'
    ; Для каждой строки выделен буфер DOS. По смещению +1 лежит длина,
    ; а с +2 начинаются введённые символы.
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
    ; Читаем текст, затем подстроку. Пустой ввод на любом шаге завершает программу.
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

    ; Передаём в подпрограмму адреса первых символов в SI и DI,
    ; длину текста в CX, длину подстроки в DX.
    lea si, TEXT_BUFFER+2
    lea di, SEARCH_BUFFER+2
    xor cx, cx
    mov cl, TEXT_BUFFER+1
    xor dx, dx
    mov dl, SEARCH_BUFFER+1
    call FIND_SUBSTRING
    ; OR проверяет AX на ноль, сохраняя его значение. Ноль означает, что совпадений нет.
    or ax, ax
    jz SHOW_NOT_FOUND

    ; Сохраняем найденную позицию в стеке, так как функция вывода меняет AH.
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
    ; После вывода результата переходим на новую строку и запрашиваем следующую пару.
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

; READ_LINE получает адрес приглашения в DX и адрес буфера в BX.
; Функция 09h выводит приглашение, затем 0Ah читает строку по адресу DS:DX.
READ_LINE proc near
    push bx
    mov ah, 09h
    int 21h
    pop bx
    ; Сбрасываем длину предыдущего ввода перед повторным использованием буфера.
    mov byte ptr [bx+1], 0
    mov dx, bx
    mov ah, 0Ah
    int 21h
    ret
READ_LINE endp

; FIND_SUBSTRING возвращает в AX позицию с единицы или 0 при неудаче.
; Сохраняем регистры, которые изменим при поиске.
FIND_SUBSTRING proc near
    push bx
    push cx
    push si
    push di

    ; Заранее задаём результат 0. Если подстрока пуста или длиннее текста, поиск закончен.
    xor ax, ax
    or dx, dx
    jz FIND_DONE
    cmp cx, dx
    jb FIND_DONE

    ; Число возможных начал равно длине текста минус длина подстроки плюс 1.
    ; Например, для banana и ana проверяем позиции с 1 по 4.
    mov bx, cx
    sub bx, dx
    inc bx
    mov ax, 1
    cld

COMPARE_AT_POSITION:
    ; Сохраняем оба адреса, потому что CMPSB сдвигает SI и DI.
    ; REPE сравнивает до первого различия или пока не проверит все DX байтов.
    ; POP восстанавливает адреса и сохраняет флаг равенства для JE.
    push si
    push di
    mov cx, dx
    repe cmpsb
    pop di
    pop si
    je FIND_DONE

    ; При несовпадении сдвигаемся на один символ, чтобы не пропустить перекрытия.
    ; AX хранит номер позиции, BX отсчитывает оставшиеся попытки.
    inc si
    inc ax
    dec bx
    jnz COMPARE_AT_POSITION
    xor ax, ax

FIND_DONE:
    ; Извлекаем регистры в обратном порядке. RET возвращает управление после CALL.
    pop di
    pop si
    pop cx
    pop bx
    ret
FIND_SUBSTRING endp

; PRINT_UNSIGNED выводит число из AX в десятичной записи.
PRINT_UNSIGNED proc near
    push ax
    push bx
    push cx
    push dx

    mov bx, 10
    xor cx, cx
NEXT_DIGIT:
    ; Делим DX:AX на 10. Частное остаётся в AX, остаток в DX даёт очередную
    ; цифру справа. Кладём цифры в стек и считаем их в CX.
    xor dx, dx
    div bx
    push dx
    inc cx
    or ax, ax
    jnz NEXT_DIGIT

PRINT_DIGIT:
    ; Из стека первой выходит старшая цифра. Прибавляем код символа 0
    ; и печатаем каждую цифру функцией DOS 02h.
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
