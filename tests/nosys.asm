; Code of the boot sector DIM writes when it rebuilds one (starts at 7C3Eh)
bits 16
org 7C3Eh
start:  cli
        xor  ax,ax
        mov  ss,ax
        mov  sp,7C00h
        mov  ds,ax
        sti
        mov  si,msg
next:   lodsb
        or   al,al
        jz   waitk
        mov  ah,0Eh
        mov  bx,7
        int  10h
        jmp  next
waitk:   xor  ax,ax
        int  16h
        int  19h
msg:    db 13,10,'Disc sense sistema.',13,10
        db 'Poseu-hi un disc de sistema i premeu una tecla.',13,10,0
