; ЛР 5, вариант 14. Заменяем каждую букву следующей, сохраняя регистр.
MAX_LEN EQU 80

data segment
    PROMPT    db 'Enter a line: $'
    RESULT    db 13,10,'Result: $'
    NEWLINE   db 13,10,'$'
    ; В буфере DOS первый байт задаёт ёмкость с учётом Enter, второй хранит
    ; длину без Enter. С третьего байта начинается сам текст.
    INPUT_BUF db MAX_LEN+1, 0, (MAX_LEN+1) dup (?)

    ; Повтор первой буквы в конце даёт переход Z -> A и z -> a.
    ALPHABETS db 'ABCDEFGHIJKLMNOPQRSTUVWXYZA'
              db 'abcdefghijklmnopqrstuvwxyza'
    ; Русские буквы записаны кодами CP866 в алфавитном порядке, включая Ё и ё.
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
    ; LODSB читает текст через DS:SI, а SCASB ищет букву через ES:DI.
    ; Обе области находятся в одном сегменте данных.
    mov ax, data
    mov ds, ax
    mov es, ax

    ; Функция DOS 09h печатает приглашение, а 0Ah читает строку в INPUT_BUF.
    lea dx, PROMPT
    mov ah, 09h
    int 21h

    lea dx, INPUT_BUF
    mov ah, 0Ah
    int 21h

    ; CLD задаёт движение вперёд. SI пропускает два служебных байта.
    ; В CX загружаем длину строки. При пустом вводе сразу переходим к выводу.
    cld
    lea si, INPUT_BUF+2
    xor cx, cx
    mov cl, INPUT_BUF+1
    jcxz SHOW_RESULT

NEXT_CHAR:
    ; LODSB читает символ в AL и увеличивает SI. Сохраняем счётчик внешнего
    ; цикла в стеке, потому что для поиска по алфавиту тоже нужен CX.
    lodsb
    push cx
    lea di, ALPHABETS
    mov cx, ALPHABETS_LEN
    ; REPNE SCASB сравнивает AL с байтами таблицы до совпадения или конца.
    ; Если символа нет, оставляем AL как есть. При совпадении DI уже указывает
    ; на следующую букву, поэтому её можно сразу прочитать.
    repne scasb
    jne SAVE_CHAR
    mov al, [di]
SAVE_CHAR:
    ; Записываем символ на прежнее место SI-1 и восстанавливаем счётчик строки.
    mov [si-1], al
    pop cx
    loop NEXT_CHAR

SHOW_RESULT:
    lea dx, RESULT
    mov ah, 09h
    int 21h

    ; Функция 40h выводит ровно CX байтов. Так даже знак $ внутри текста
    ; печатается как обычный символ. BX = 1 означает стандартный вывод.
    lea dx, INPUT_BUF+2
    xor cx, cx
    mov cl, INPUT_BUF+1
    jcxz FINISH
    mov bx, 1
    mov ah, 40h
    int 21h

FINISH:
    ; Печатаем перевод строки и возвращаем DOS код завершения 0.
    lea dx, NEWLINE
    mov ah, 09h
    int 21h
    mov ax, 4C00h
    int 21h
code ends
end START
