; ЛР 4, вариант 14. Считаем байты, в которых не больше трёх единичных битов.
data segment
    MAS  db 00h, 07h, 0Fh, 81h, 0FFh, 2Ah
    RES  db ?
    MSG  db 'Result: $'
data ends

stk segment stack
    db 256 dup(?)
stk ends

code segment
    assume cs:code, ds:data, ss:stk
START:
    ; DS указывает на сегмент данных. Через него читаем массив и записываем результат.
    mov  ax, data
    mov  ds, ax
    ; BX хранит адрес текущего байта, CX отсчитывает 6 элементов.
    ; В DL накапливаем количество подходящих байтов.
    lea  bx, MAS
    mov  cx, 6
    xor  dl, dl
BEG:
    ; В AL берём копию байта. Для каждого нового байта обнуляем счётчик единиц AH.
    mov  al, [bx]
    xor  ah, ah
CNT:
    ; Когда AL равен нулю, единиц больше нет. Сам байт 00h тоже подходит.
    test al, al
    jz   CHECK
    ; SHR сдвигает AL вправо и переносит младший бит в флаг CF.
    ; ADC прибавляет к AH ноль и значение CF, то есть 0 или 1.
    shr  al, 1
    adc  ah, 0
    jmp  CNT
CHECK:
    ; JA пропускает байт только при AH > 3. Например, 07h подходит, а 0Fh уже нет.
    cmp  ah, 3
    ja   SKIP
    inc  dl
SKIP:
    ; Переходим к следующему байту. LOOP уменьшает CX и повторяет цикл, пока CX не равен 0.
    inc  bx
    loop BEG
    mov  RES, dl

    ; Функция DOS 09h выводит строку до знака $. Результат заранее сохранён в RES,
    ; потому что загрузка адреса MSG в DX изменит и младшую часть DL.
    mov  ah, 09h
    lea  dx, MSG
    int  21h
    ; Результат от 0 до 6 помещается в одну цифру. Прибавляем код символа 0
    ; и выводим полученный символ из DL функцией 02h.
    mov  dl, RES
    add  dl, '0'
    mov  ah, 02h
    int  21h

QUIT:
    ; Функция 4Ch завершает программу и возвращает DOS код 0.
    mov  ax, 4C00h
    int  21h
code ends
end START
