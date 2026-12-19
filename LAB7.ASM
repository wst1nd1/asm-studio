; ЛР 7, вариант 14. Обработчик INT 05h переключает вывод строк и столбцов.
; В ASM Studio вводим P и нажимаем Enter. Для выхода вводим 0.
.model small
.stack 256
.data
; Три строки по 8 байтов хранятся подряд. Разность $-rows даёт размер текста в байтах.
rows    db 'ASSEMBLY'
        db 'KEYBOARD'
        db 'COMPUTER'
WIDTH_  equ 8
HEIGHT_ equ ($-rows)/WIDTH_
hint    db 'Print Screen or P = rotate, 0 = exit',13,10,13,10,'$'
crlf    db 13,10,'$'

.code
; В old05 храним прежний адрес обработчика. Флаг vertical задаёт направление,
; а dirty = 1 означает, что пора обновить экран. Эти данные лежат в сегменте CS.
old05   dd ?
vertical db 0
dirty    db 1

; Обработчик только меняет флаги. XOR с единицей переключает режим 0 <-> 1.
; IRET возвращает управление прерванной программе. Рисует основной цикл.
screen_int proc far
    xor byte ptr cs:[vertical],1
    mov byte ptr cs:[dirty],1
    iret
screen_int endp

draw proc near
    ; Видеорежим 03h очищает экран и задаёт 80 столбцов и 25 строк.
    ; Затем выводим подсказку через DOS.
    mov ax,0003h
    int 10h
    mov dx,offset hint
    mov ah,09h
    int 21h

    ; BP задаёт число строк вывода, BX задаёт длину строки, DI задаёт шаг по памяти.
    ; При обычном выводе читаем соседние символы с шагом 1.
    mov bp,HEIGHT_
    mov bx,WIDTH_
    mov di,1
    cmp byte ptr cs:[vertical],0
    je first_line
    ; Для вертикального вывода меняем размеры местами и берём шаг 8.
    ; Так байты со смещениями 0, 8 и 16 образуют первую строку AKC.
    xchg bp,bx
    mov di,WIDTH_
first_line:
    mov si,offset rows
next_line:
    ; Запоминаем начало строки в стеке. Внутренний цикл печатает CX символов.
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
    ; От сохранённого начала переходим на 8 байтов к новой строке
    ; или на 1 байт к следующему столбцу.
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
    ; Функция DOS 35h возвращает адрес обработчика INT 05h в ES:BX.
    ; Сохраняем сначала смещение BX, затем сегмент ES.
    mov ax,3505h
    int 21h
    mov word ptr cs:[old05],bx
    mov word ptr cs:[old05+2],es
    ; Функция 25h ожидает адрес обработчика в DS:DX. Временно помещаем CS
    ; в DS, устанавливаем screen_int и восстанавливаем сегмент данных.
    push ds
    push cs
    pop ds
    mov dx,offset screen_int
    mov ax,2505h
    int 21h
    pop ds

main_loop:
    ; XCHG забирает старое значение dirty в AL и одновременно сбрасывает флаг.
    ; Если обновление не требуется, сразу проверяем клавиатуру.
    xor al,al
    xchg al,cs:[dirty]
    or al,al
    jz check_key
    call draw
check_key:
    ; Функция BIOS 01h проверяет наличие клавиши без чтения. Если очередь пуста,
    ; HLT ждёт следующего прерывания, например от таймера или клавиатуры.
    mov ah,01h
    int 16h
    jnz read_key
    hlt
    jmp main_loop
read_key:
    ; Функция 00h читает клавишу. Сначала проверяем условие выхода.
    xor ah,ah
    int 16h
    cmp al,'0'
    je quit
    ; OR с 20h переводит латинскую P в p. Для обоих вариантов вызываем INT 05h,
    ; то же прерывание, которое используется для Print Screen.
    or al,20h
    cmp al,'p'
    jne main_loop
    int 05h
    jmp main_loop
quit:
    ; LDS загружает прежний адрес из old05 в DS:DX. Возвращаем старый вектор
    ; до выхода, чтобы он не указывал на код завершённой программы.
    lds dx,cs:[old05]
    mov ax,2505h
    int 21h
    mov ax,4C00h
    int 21h
end start
