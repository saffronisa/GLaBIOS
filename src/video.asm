;----------------------------------------------------------------------------;
; GLaBIOS Saffron — VIDEO SERVICES (video.asm)
;
; INT 10h CGA video services, BIOS video primitives, POST display helpers,
; VGA/blitter services, boot menu, and INT 1Fh 8×8 font data.
;
; Calling convention (INT_10_PROC dispatch):
;   r5  = sub-function (AH equivalent, 0x00–0x0F)
;   r6  = AL argument  (mode, char, count, colour)
;   r7  = BH:BL        (high=page, low=attribute)
;   r8  = CH:CL        (high=cursor start scan, low=cursor end scan)
;   r9  = DH:DL        (high=row, low=col) for cursor ops
;   r14 = PLATFORM_BASE (must be valid on entry)
;
; Return values placed in r6 (AL) / r7 (BH:BL) / r9 (DH:DL) per service.
;
; CGA VRAM layout: 0xB8000 .. 0xBFFFF
;   Each cell = 2 bytes: [char_byte] [attr_byte]
;   80 columns × 25 rows = 2000 cells, 4000 bytes per page
;   Stride = 160 bytes/row
;
; CRTC address (r14 + 0x3D4), data (r14 + 0x3D5)
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; INT_10_PROC — INT 10h video services, BIOS INT ABI (x86 register shadow)
;----------------------------------------------------------------------------;
; in:  r3 = EAX (AH = function, AL = arg), r4 = EBX, r5 = ECX, r6 = EDX
; out: r3–r6 per IBM INT 10h (AH=03h → CX/DX, 08h → AX, 0Fh → AX/BH);
;      registers a function does not return are passed back unchanged.
; Preserves everything except r3–r6 and the scratch registers r10–r12.
; r14 = PLATFORM_BASE on entry.
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
INT_10_PROC:
        push    r1
        push    r7
        push    r8
        push    r9
        push    r13
        push    r20
        push    r21
        push    r22
        push    r23
        push    r24
        push    r25
        push    r26
        push    r27
        mov     r20, r3                     ; EAX
        mov     r21, r4                     ; EBX
        mov     r22, r5                     ; ECX
        mov     r23, r6                     ; EDX
        ; unpack into the core layout: r5=AH r6=AL r7=BX r8=CX r9=DX
        shr     r5, r3, #8
        and     r5, r5, #0xFF
        and     r6, r3, #0xFF
        and     r7, r4, #0xFFFF
        and     r8, r22, #0xFFFF
        and     r9, r23, #0xFFFF
        call    int10_core
        ; pack outputs (default: inputs unchanged)
        shr     r10, r20, #8
        and     r10, r10, #0xFF             ; AH
        ldi     r11, #0x03
        cmp     r10, r11
        beq     i10o_03
        ldi     r11, #0x08
        cmp     r10, r11
        beq     i10o_08
        ldi     r11, #0x0F
        cmp     r10, r11
        beq     i10o_0f
        mov     r3, r20
        mov     r4, r21
        mov     r5, r22
        mov     r6, r23
        bra     i10o_done
i10o_03:                                    ; CX = cursor type, DX = row:col
        mov     r3, r20
        mov     r4, r21
        and     r5, r8, #0xFFFF
        and     r6, r9, #0xFFFF
        bra     i10o_done
i10o_08:                                    ; AX = attr:char
        ldi     r11, #-65536                ; ~0xFFFF
        and     r3, r20, r11
        and     r12, r6, #0xFFFF
        or      r3, r3, r12
        mov     r4, r21
        mov     r5, r22
        mov     r6, r23
        bra     i10o_done
i10o_0f:                                    ; AL = mode, AH = cols, BH = page
        ldi     r11, #-65536
        and     r3, r20, r11
        and     r12, r7, #0xFF
        shl     r12, r12, #8
        or      r3, r3, r12
        and     r12, r6, #0xFF
        or      r3, r3, r12
        ldi     r11, #-65281                ; ~0xFF00
        and     r4, r21, r11
        and     r12, r8, #0xFF
        shl     r12, r12, #8
        or      r4, r4, r12
        mov     r5, r22
        mov     r6, r23
i10o_done:
        pop     r27
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r13
        pop     r9
        pop     r8
        pop     r7
        pop     r1
        ret

;----------------------------------------------------------------------------;
; int10_core — internal INT 10h dispatcher
; in: r5 = AH, r6 = AL, r7 = BX, r8 = CX, r9 = DX (see INT_10_PROC)
;----------------------------------------------------------------------------;
int10_core:
        push    r1
        push    r28
        mov     r28, r5                     ; save sub-function

        ldi     r10, #0x0F
        cmp     r10, r5
        blt     int10_iret                  ; invalid function — ignore

        ; dispatch table (branch chain)
        cmp     r28, r0
        beq     int10_0_setmode
        ldi     r10, #1
        cmp     r28, r10
        beq     int10_1_cursor_type
        ldi     r10, #2
        cmp     r28, r10
        beq     int10_2_setpos
        ldi     r10, #3
        cmp     r28, r10
        beq     int10_3_getpos
        ldi     r10, #5
        cmp     r28, r10
        beq     int10_5_setpage
        ldi     r10, #6
        cmp     r28, r10
        beq     int10_6_scrollup
        ldi     r10, #7
        cmp     r28, r10
        beq     int10_7_scrolldn
        ldi     r10, #8
        cmp     r28, r10
        beq     int10_8_rdchar
        ldi     r10, #9
        cmp     r28, r10
        beq     int10_9_wrchar_attr
        ldi     r10, #0xA
        cmp     r28, r10
        beq     int10_a_wrchar
        ldi     r10, #0xB
        cmp     r28, r10
        beq     int10_b_palette
        ldi     r10, #0xE
        cmp     r28, r10
        beq     int10_e_tty
        ldi     r10, #0xF
        cmp     r28, r10
        beq     int10_f_getmode

int10_iret:
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; AH = 00h — Set Video Mode
; r6 = mode (0=40x25 BW, 1=40x25 col, 2=80x25 BW, 3=80x25 col,
;            4/5=320x200 gfx, 6=640x200 BW, 7=MDA)
; On Saffron: only modes 3 (CGA 80x25 col) and 0x40 (VESA) are meaningful.
;----------------------------------------------------------------------------;
int10_0_setmode:
        ; Only used when the VGA card has no option ROM (its own INT 10h
        ; normally serves x86 guests).  Text modes become VGA mode 3, modes
        ; 4/5/6 are the CGA graphics modes; VESA modes 40h–43h pass through.
        and     r10, r6, #0xFC
        ldi     r11, #0x40
        cmp     r10, r11
        beq     i0_vesa
        and     r5, r6, #7                  ; clamp to 0–7
        ldi     r10, #4
        cmp     r5, r10
        blt     i0_text
        ldi     r10, #7
        cmp     r5, r10
        bge     i0_text
        call    bios_vid_init_gfx           ; 4 = 320×200 colour, 5 = grey, 6 = 640×200
        bra     int10_iret
i0_text:
        call    bios_vid_init               ; VGA mode 3 + BDA
        ldi     r7, #0
        call    bios_vid_cls
        bra     int10_iret
i0_vesa:
        mov     r5, r6
        call    bios_vid_setmode            ; Saffron VESA framebuffer on display
        ldi     r10, #BDA_VID_MODE
        st.8    [r10], r6
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 01h — Set Cursor Type
; r8 = CH:CL (start scan line : end scan line)
;----------------------------------------------------------------------------;
int10_1_cursor_type:
        ; store cursor type in BDA
        ldi     r10, #BDA_VID_CURS_TYPE
        st.16   [r10], r8

        ; CRTC 0Ah/0Bh.  Cursor emulation as on a VGA BIOS: CGA-style scan
        ; lines (0–7, for 8-line cells) are doubled for the 16-line font, so
        ; 06h/07h (underline) becomes 0Dh/0Eh.  Disable bits pass through.
        shr     r11, r8, #8                 ; CH = start scan
        and     r11, r11, #0xFF
        and     r12, r8, #0xFF              ; CL = end scan
        and     r3, r11, #0x60
        cmp     r3, r0
        bne     i1_program
        ldi     r3, #8
        cmp     r11, r3
        bge     i1_program
        cmp     r12, r3
        bge     i1_program
        shl     r11, r11, #1
        add     r11, r11, #1
        shl     r12, r12, #1
i1_program:
        add     r10, r14, #CGA_IDX
        ldi     r3, #10
        st.8    [r10], r3
        add     r10, r14, #CGA_DATA
        st.8    [r10], r11
        add     r10, r14, #CGA_IDX
        ldi     r3, #11
        st.8    [r10], r3
        add     r10, r14, #CGA_DATA
        st.8    [r10], r12
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 02h — Set Cursor Position
; r7 high = page (ignored on Saffron single-page)
; r9 high = row (DH), r9 low = col (DL)
;----------------------------------------------------------------------------;
int10_2_setpos:
        shr     r5, r9, #8
        and     r5, r5, #0xFF               ; row
        and     r6, r9, #0xFF               ; col
        call    bios_vid_setpos
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 03h — Get Cursor Position and Size
; Returns: r8 = cursor type (CH:CL), r9 = position (DH=row : DL=col)
;----------------------------------------------------------------------------;
int10_3_getpos:
        call    bios_vid_getpos             ; r5=row, r6=col
        shl     r9, r5, #8
        or      r9, r9, r6                  ; DH:DL = row:col
        ldi     r10, #BDA_VID_CURS_TYPE
        ld.16   r8, [r10]
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 05h — Select Active Display Page
; r6 = page number (0 only on Saffron)
;----------------------------------------------------------------------------;
int10_5_setpage:
        ldi     r10, #BDA_VID_PAGE
        st.8    [r10], r6
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 06h — Scroll Up
; r6  = lines to scroll (0 = blank entire window)
; r7  = attribute for blank lines (BH)
; r8  = upper-left  (CH=top row, CL=left col)
; r9  = lower-right (DH=bot row, DL=right col)
;----------------------------------------------------------------------------;
int10_6_scrollup:
        push    r20
        push    r21
        push    r22
        push    r23

        shr     r20, r8, #8                 ; r20 = top row
        and     r21, r8, #0xFF              ; r21 = left col
        shr     r22, r9, #8                 ; r22 = bot row
        and     r23, r9, #0xFF              ; r23 = right col
        shr     r7, r7, #8                  ; r7  = fill attr (BH)
        call    int10_clamp_window
        bne     int10_6_done                ; ZF=0 → empty window

        cmp     r6, r0
        beq     int10_6_blank               ; 0 lines = blank entire window

        ; scroll window: move rows up by r6 lines
        ; src = top+lines, dst = top; count = (bot-top-lines+1) rows
        push    r6
        push    r24
        push    r25
        push    r26

        mov     r24, r6                     ; lines
i6_row_loop:
        ; check if we have rows left to copy
        add     r25, r20, r24               ; src row
        cmp     r22, r25
        blt     i6_fill_blanks
        ; copy one row (right - left + 1 cells)
        ldi     r10, #160
        mul     r11, r20, r10
        shl     r12, r21, #1
        add     r11, r11, r12
        ldi     r10, #VRAM_BASE
        add     r11, r11, r10               ; dst = VRAM + top*160 + left*2

        ldi     r10, #160
        mul     r26, r25, r10
        shl     r12, r21, #1
        add     r26, r26, r12
        ldi     r10, #VRAM_BASE
        add     r26, r26, r10               ; src = VRAM + src_row*160 + left*2

        ; copy (right-left+1) cells
        sub     r12, r23, r21
        add     r12, r12, #1                ; cell count
i6_cell_copy:
        ld.16   r10, [r26]
        st.16   [r11], r10
        add     r11, r11, #2
        add     r26, r26, #2
        sub     r12, r12, #1
        bne     i6_cell_copy

        add     r20, r20, #1                ; advance dst row
        bra     i6_row_loop

i6_fill_blanks:
        ; fill remaining rows (bot down to current top) with blank+attr
        shl     r11, r7, #8
        or      r11, r11, #0x20             ; blank cell word
        ; top now points to first blank row; fill to bot
i6_blank_row:
        cmp     r22, r20
        blt     i6_scroll_done

        ldi     r10, #160
        mul     r13, r20, r10
        shl     r12, r21, #1
        add     r13, r13, r12
        ldi     r10, #VRAM_BASE
        add     r13, r13, r10

        sub     r12, r23, r21
        add     r12, r12, #1
i6_bfill:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     i6_bfill

        add     r20, r20, #1
        bra     i6_blank_row

i6_scroll_done:
        pop     r26
        pop     r25
        pop     r24
        pop     r6
        bra     int10_6_done

int10_6_blank:
        ; blank entire window
        shl     r11, r7, #8
        or      r11, r11, #0x20

        mov     r24, r20
i6_wb_row:
        cmp     r22, r24
        blt     int10_6_done
        ldi     r10, #160
        mul     r13, r24, r10
        shl     r12, r21, #1
        add     r13, r13, r12
        ldi     r10, #VRAM_BASE
        add     r13, r13, r10
        sub     r12, r23, r21
        add     r12, r12, #1
i6_wb_cell:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     i6_wb_cell
        add     r24, r24, #1
        bra     i6_wb_row

int10_6_done:
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 07h — Scroll Down  (mirror of AH=06h with reversed row direction)
;----------------------------------------------------------------------------;
int10_7_scrolldn:
        push    r20
        push    r21
        push    r22
        push    r23

        shr     r20, r8, #8
        and     r21, r8, #0xFF
        shr     r22, r9, #8
        and     r23, r9, #0xFF
        shr     r7, r7, #8                  ; fill attr
        call    int10_clamp_window
        bne     int10_7_done                ; ZF=0 → empty window

        cmp     r6, r0
        beq     int10_7_blank

        push    r6
        push    r24
        push    r25
        push    r26

        mov     r24, r6
        mov     r25, r22                    ; start at bot, move toward top

i7_row_loop:
        sub     r26, r25, r24               ; src row
        cmp     r26, r20
        blt     i7_fill_blanks

        ldi     r10, #160
        mul     r11, r25, r10
        shl     r12, r21, #1
        add     r11, r11, r12
        ldi     r10, #VRAM_BASE
        add     r11, r11, r10               ; dst

        ldi     r10, #160
        mul     r13, r26, r10
        shl     r12, r21, #1
        add     r13, r13, r12
        ldi     r10, #VRAM_BASE
        add     r13, r13, r10               ; src

        sub     r12, r23, r21
        add     r12, r12, #1
i7_cell_copy:
        ld.16   r10, [r13]
        st.16   [r11], r10
        add     r11, r11, #2
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     i7_cell_copy

        sub     r25, r25, #1
        bra     i7_row_loop

i7_fill_blanks:
        shl     r11, r7, #8
        or      r11, r11, #0x20
i7_blank_row:
        cmp     r25, r20
        blt     i7_scroll_done
        ldi     r10, #160
        mul     r13, r25, r10
        shl     r12, r21, #1
        add     r13, r13, r12
        ldi     r10, #VRAM_BASE
        add     r13, r13, r10
        sub     r12, r23, r21
        add     r12, r12, #1
i7_bfill:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     i7_bfill
        sub     r25, r25, #1
        bra     i7_blank_row

i7_scroll_done:
        pop     r26
        pop     r25
        pop     r24
        pop     r6
        bra     int10_7_done

int10_7_blank:
        shl     r11, r7, #8
        or      r11, r11, #0x20
        mov     r24, r20
i7_wb_row:
        cmp     r22, r24
        blt     int10_7_done
        ldi     r10, #160
        mul     r13, r24, r10
        shl     r12, r21, #1
        add     r13, r13, r12
        ldi     r10, #VRAM_BASE
        add     r13, r13, r10
        sub     r12, r23, r21
        add     r12, r12, #1
i7_wb_cell:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     i7_wb_cell
        add     r24, r24, #1
        bra     i7_wb_row

int10_7_done:
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 08h — Read Character and Attribute at Cursor
; Returns: r6 high = attr (AH), r6 low = char (AL)
;----------------------------------------------------------------------------;
int10_8_rdchar:
        call    bios_vid_getpos             ; r5=row, r6=col
        ldi     r3, #160
        mul     r11, r5, r3
        shl     r6, r6, #1
        add     r11, r11, r6
        ldi     r10, #VRAM_BASE
        add     r11, r11, r10
        ld.16   r6, [r11]                   ; r6 = attr:char
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 09h — Write Character and Attribute at Cursor
; r6 = char (AL), r7 low = attr (BL), r7 high = page (BH), r8 = count (CX)
;----------------------------------------------------------------------------;
int10_9_wrchar_attr:                        ; r6 = AL char, r7 = BL attr, r8 = CX count
        push    r20
        push    r21
        mov     r20, r6                     ; char (saved before getpos clobbers r6)
        and     r21, r7, #0xFF              ; attr
        call    int10_cursor_cell           ; r11 = VRAM cell, r3 = count clamped to screen
i9_loop:
        cmp     r3, r0
        beq     i9_done
        st.8    [r11], r20
        add     r11, r11, #1
        st.8    [r11], r21
        add     r11, r11, #1
        sub     r3, r3, #1
        bra     i9_loop
i9_done:
        pop     r21
        pop     r20
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 0Ah — Write Character at Cursor (no attr change)
; r6 = char, r8 = count
;----------------------------------------------------------------------------;
int10_a_wrchar:                             ; r6 = AL char, r8 = CX count
        push    r20
        mov     r20, r6
        call    int10_cursor_cell
ia_loop:
        cmp     r3, r0
        beq     ia_done
        st.8    [r11], r20
        add     r11, r11, #2                ; skip attr byte — leave as-is
        sub     r3, r3, #1
        bra     ia_loop
ia_done:
        pop     r20
        bra     int10_iret

;----------------------------------------------------------------------------;
; int10_cursor_cell — VRAM address of the cursor cell, count clamped to screen
; in:  r8 = CX (count)        out: r11 = cell address, r3 = min(count, cells left)
; Clobbers: r5, r6, r10, r12
;----------------------------------------------------------------------------;
int10_cursor_cell:
        push    r1
        call    bios_vid_getpos             ; r5 = row, r6 = col
        ldi     r10, #80
        mul     r12, r5, r10
        add     r12, r12, r6                ; cell index
        shl     r11, r12, #1
        ldiu    r10, #VRAM_BASE
        add     r11, r11, r10
        ldi     r10, #2000
        sub     r10, r10, r12               ; cells left on screen
        and     r3, r8, #0xFFFF
        cmp     r3, r10
        bltu    icc_ok
        mov     r3, r10
icc_ok:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; int10_clamp_window — clamp a scroll window to the 80×25 screen
; in/out: r20 top, r21 left, r22 bottom, r23 right
; out: ZF=1 → window non-empty; ZF=0 → empty (bottom<top or right<left)
; Clobbers: r10
;----------------------------------------------------------------------------;
int10_clamp_window:
        ldi     r10, #24
        cmp     r10, r22
        bgeu    icw_bot_ok
        mov     r22, r10
icw_bot_ok:
        ldi     r10, #79
        cmp     r10, r23
        bgeu    icw_right_ok
        mov     r23, r10
icw_right_ok:
        cmp     r22, r20
        bltu    icw_empty
        cmp     r23, r21
        bltu    icw_empty
        cmp     r0, r0                      ; ZF = 1
        ret
icw_empty:
        ldi     r10, #1
        cmp     r10, r0                     ; ZF = 0
        ret

;----------------------------------------------------------------------------;
; AH = 0Bh — Set Color Palette
; r7 high = BH (0=set background/border, 1=set palette)
; r6 = BL (color index)
;----------------------------------------------------------------------------;
int10_b_palette:
        ; On the VGA these are attribute-controller palette registers; the
        ; BDA colour byte (0466h) keeps the CGA-style value.
        push    r20
        ldi     r20, #BDA_VID_COLOR
        shr     r10, r7, #8
        cmp     r10, r0
        bne     int10_b_pal1
        ; BH=0: background/border colour BL (IRGB) → overscan, and colour 0
        ; in the 320×200 modes.  ATC value: RGB in bits 0–2, intensity bit 4.
        ld.8    r11, [r20]
        and     r11, r11, #0xF0
        and     r12, r7, #0x0F
        or      r11, r11, r12
        st.8    [r20], r11
        and     r12, r7, #0x07
        and     r3, r7, #0x08
        shl     r3, r3, #1
        or      r12, r12, r3
        ldi     r11, #0x11
        call    vga_atc_write               ; overscan
        ldi     r10, #BDA_VID_MODE
        ld.8    r10, [r10]
        ldi     r3, #4
        cmp     r10, r3
        blt     int10_b_done
        ldi     r3, #6
        cmp     r10, r3
        bge     int10_b_done
        ldi     r11, #0
        call    vga_atc_write               ; colour 0 (r12 still the value)
        bra     int10_b_done
int10_b_pal1:
        ; BH=1: palette BL&1 for colours 1–3: 0 = green/red/brown (2,4,6),
        ; 1 = cyan/magenta/white (3,5,7); intensity from BDA colour bit 4.
        ld.8    r11, [r20]
        and     r11, r11, #0xDF
        and     r12, r7, #0x01
        shl     r3, r12, #5
        or      r11, r11, r3
        st.8    [r20], r11
        and     r3, r11, #0x10              ; intensity
        add     r12, r12, #2                ; first colour: 2 or 3
        or      r12, r12, r3
        ldi     r11, #1
int10_b_pal_loop:
        call    vga_atc_write
        add     r12, r12, #2
        add     r11, r11, #1
        ldi     r3, #4
        cmp     r11, r3
        blt     int10_b_pal_loop
int10_b_done:
        pop     r20
        bra     int10_iret

;----------------------------------------------------------------------------;
; vga_atc_write — attribute controller register r11 = r12, display kept on
; Clobbers: r3, r10 (r11, r12 preserved)
;----------------------------------------------------------------------------;
vga_atc_write:
        add     r10, r14, #VGA_STAT1
        ld.8    r3, [r10]                   ; flip-flop → index
        add     r10, r14, #VGA_ATC
        st.8    [r10], r11
        st.8    [r10], r12
        ldi     r3, #0x20                   ; PAS: palette back to the display
        st.8    [r10], r3
        ret

;----------------------------------------------------------------------------;
; AH = 0Eh — Teletype Write (auto-advance cursor)
; r6 = char (AL), r7 low = attr (BL)
;----------------------------------------------------------------------------;
int10_e_tty:
        mov     r5, r6                      ; char → r5
        and     r7, r7, #0xFF              ; attr → r7
        call    bios_vid_putchar
        bra     int10_iret

;----------------------------------------------------------------------------;
; AH = 0Fh — Get Current Video State
; Returns: r6 low = columns (AH), r6 high = video mode (AL), r7 high = page
;----------------------------------------------------------------------------;
int10_f_getmode:                            ; out: r6 = mode, r7 = cols, r8 = page
        ldi     r10, #BDA_VID_MODE
        ld.8    r6, [r10]
        ldi     r10, #BDA_VID_COLS
        ld.8    r7, [r10]
        ldi     r10, #BDA_VID_PAGE
        ld.8    r8, [r10]
        bra     int10_iret

;----------------------------------------------------------------------------;
; bios_vid_init — VGA 80×25 text mode (mode 3)
;
; VGA_MODE_SEL = 03h: the card loads the mode-3 registers, the 8×16 font
; into plane 2 and the default palette, and clears the text page (Saffron
; extension, docs/devices.md §4).  Then the BDA video fields.
; Called from POST and from INT_10_0 on mode set.
; Clobbers: r3, r10, r11, r12
;----------------------------------------------------------------------------;
bios_vid_init:
        add     r10, r14, #VGA_MODE_SEL
        ldi     r11, #VGA_MODE_CGA
        st.8    [r10], r11

        ; update BDA video fields
        ldi     r10, #BDA_VID_MODE
        ldi     r11, #VID_MODE_TEXT80
        st.8    [r10], r11

        ldi     r10, #BDA_VID_COLS
        ldi     r11, #80
        st.8    [r10], r11

        ldi     r10, #BDA_VID_PORT
        ldi     r11, #CGA_IDX
        st.16   [r10], r11

        ldi     r10, #BDA_VID_MEM_SEG
        ldi     r11, #0xB800
        st.16   [r10], r11

        ldi     r10, #BDA_VID_CURS_TYPE
        ldi     r11, #0x0607               ; CGA-style 6/7 (= VGA 0Dh/0Eh, INT 10h AH=01h)
        st.16   [r10], r11
        ret


;----------------------------------------------------------------------------;
; bios_vid_init_gfx -- CGA graphics mode r5 (4, 5 or 6) on the VGA
;
; VGA_MODE_SEL = r5: the card loads the IBM VGA registers for the mode with
; the CGA palette and clears its memory; then the CGA-compatible BDA fields
; (mode control 0Ah / 0Eh / 1Eh and colour select 30h / 3Fh, as a VGA BIOS
; keeps them), so INT 10h AH=0Fh reports the mode (Windows 3.0's CGA driver
; sets mode 6 and checks; with every mode answered as 3 it retried and crashed).
; Clobbers: r3, r10-r12
;----------------------------------------------------------------------------;
bios_vid_init_gfx:
        add     r10, r14, #VGA_MODE_SEL
        st.8    [r10], r5
        ; mode control / colour select / columns per mode
        ldi     r11, #0x0A                  ; 4: graphics, colour, video on
        ldi     r12, #0x30
        ldi     r3, #40
        ldi     r10, #5
        cmp     r5, r10
        bne     bvig_not5
        ldi     r11, #0x0E                  ; 5: + colour burst off (grey)
bvig_not5:
        ldi     r10, #6
        cmp     r5, r10
        bne     bvig_regs
        ldi     r11, #0x1E                  ; 6: 640-wide, mono, video on
        ldi     r12, #0x3F
        ldi     r3, #80
bvig_regs:
        ldi     r10, #BDA_VID_MODE_REG
        st.8    [r10], r11
        ldi     r10, #BDA_VID_COLOR
        st.8    [r10], r12
        ldi     r10, #BDA_VID_MODE
        st.8    [r10], r5
        ldi     r10, #BDA_VID_COLS
        st.16   [r10], r3
        ldi     r10, #BDA_VID_BUF_SZ
        ldiu    r11, #0x4000
        st.16   [r10], r11
        ldi     r10, #BDA_VID_SEG
        st.16   [r10], r0
        ldi     r10, #BDA_VID_PAGE
        st.8    [r10], r0
        ldi     r10, #BDA_VID_ROW           ; cursor home
        st.8    [r10], r0
        st.8    [r10 + 1], r0
        ret

        align   5               ; bundle boundary (code after data)
;----------------------------------------------------------------------------;
; bios_vid_scroll — scroll CGA text screen up by one row (full screen)
;
; Copies rows 1–24 → rows 0–23, fills row 24 with space + BDA attr.
; Clobbers: r6, r10, r11, r12
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
bios_vid_scroll:
        ldi     r10, #VRAM_BASE
        ldi     r11, #(VRAM_BASE + 160)     ; src = row 1
        ldi     r12, #(VRAM_CELLS - 80)     ; 1920 cells = rows 1–24
bvs_copy:
        ld.16   r6, [r11]
        st.16   [r10], r6
        add     r10, r10, #2
        add     r11, r11, #2
        sub     r12, r12, #1
        bne     bvs_copy

        ldi     r10, #(VRAM_BASE + 24*160)
        ldi     r11, #BDA_VID_ATTR
        ld.8    r11, [r11]
        shl     r11, r11, #8
        or      r11, r11, #0x20
        ldi     r12, #80
bvs_fill:
        st.16   [r10], r11
        add     r10, r10, #2
        sub     r12, r12, #1
        bne     bvs_fill
        ret

;----------------------------------------------------------------------------;
; bios_vid_setpos — set CGA text cursor to (row, col)
;
; Stores row/col in BDA and updates CRTC cursor registers 14/15.
; in:  r5 = row (0–24)   r6 = col (0–79)
; Clobbers: r3, r10, r11
;----------------------------------------------------------------------------;
bios_vid_setpos:
        ; clamp to the 80×25 screen (row ≤ 24, col ≤ 79)
        ldi     r10, #25
        cmp     r5, r10
        bltu    bvsp_row_ok
        ldi     r5, #24
bvsp_row_ok:
        ldi     r10, #80
        cmp     r6, r10
        bltu    bvsp_col_ok
        ldi     r6, #79
bvsp_col_ok:
        ldi     r10, #BDA_VID_ROW
        st.8    [r10], r5
        add     r10, r10, #1
        st.8    [r10], r6

        ldi     r3, #80
        mul     r11, r5, r3
        add     r11, r11, r6

        add     r10, r14, #CGA_IDX
        ldi     r3, #14
        st.8    [r10], r3
        shr     r3, r11, #8
        and     r3, r3, #0xFF
        add     r10, r14, #CGA_DATA
        st.8    [r10], r3

        add     r10, r14, #CGA_IDX
        ldi     r3, #15
        st.8    [r10], r3
        and     r3, r11, #0xFF
        add     r10, r14, #CGA_DATA
        st.8    [r10], r3
        ret

;----------------------------------------------------------------------------;
; bios_vid_getpos — read cursor position from BDA
;
; out: r5 = row   r6 = col
; Clobbers: r10
;----------------------------------------------------------------------------;
bios_vid_getpos:
        ldi     r10, #BDA_VID_ROW
        ld.8    r5, [r10]
        add     r10, r10, #1
        ld.8    r6, [r10]
        ret

;----------------------------------------------------------------------------;
; bios_vid_cls — clear CGA VRAM and reset cursor to (0, 0)
;
; in:  r7 = fill attribute (0 → use BDA default)
; Clobbers: r3, r5, r6, r10, r11, r12, r13
;----------------------------------------------------------------------------;
bios_vid_cls:
        push    r1

        cmp     r7, r0
        bne     bvcls_have_attr
        ldi     r10, #BDA_VID_ATTR
        ld.8    r7, [r10]
bvcls_have_attr:
        ldi     r10, #BDA_VID_ATTR
        st.8    [r10], r7

        shl     r11, r7, #8
        or      r11, r11, #0x20
        ldi     r13, #VRAM_BASE
        ldi     r12, #VRAM_CELLS
bvcls_loop:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     bvcls_loop

        ldi     r5, #0
        mov     r6, r0
        call    bios_vid_setpos

        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_vid_putchar — write one ASCII character to CGA at BDA cursor
;
; Handles: printable chars (advance col, wrap → scroll), \n, \r, BS, BEL.
; Updates CRTC hardware cursor after every call.
;
; in:  r5 = ASCII char    r7 = attribute (0 → use BDA default)
; Clobbers: r3, r6, r10, r11
;----------------------------------------------------------------------------;
bios_vid_putchar:
        push    r1

        cmp     r7, r0
        bne     bvpc_have_attr
        ldi     r10, #BDA_VID_ATTR
        ld.8    r7, [r10]
bvpc_have_attr:

        ldi     r10, #LF
        cmp     r5, r10
        beq     bvpc_newline
        ldi     r10, #CR
        cmp     r5, r10
        beq     bvpc_cr
        ldi     r10, #BS
        cmp     r5, r10
        beq     bvpc_backspace
        ldi     r10, #BELL
        cmp     r5, r10
        beq     bvpc_bell

        ; ── normal printable character ────────────────────────────────────────
        ldi     r10, #BDA_VID_ROW
        ld.8    r11, [r10]                  ; r11 = row
        add     r10, r10, #1
        ld.8    r6, [r10]                   ; r6  = col

        ldi     r3, #160
        mul     r11, r11, r3
        shl     r6, r6, #1
        add     r11, r11, r6
        ldi     r10, #VRAM_BASE
        add     r11, r11, r10

        st.8    [r11], r5
        add     r11, r11, #1
        st.8    [r11], r7

        ; advance col
        ldi     r10, #BDA_VID_COL
        ld.8    r11, [r10]
        add     r11, r11, #1
        ldi     r3, #80
        cmp     r11, r3
        blt     bvpc_col_ok
        st.8    [r10], r0
        bra     bvpc_adv_row
bvpc_col_ok:
        st.8    [r10], r11
        bra     bvpc_crtc_upd

bvpc_newline:
        ldi     r10, #BDA_VID_COL
        st.8    [r10], r0
        bra     bvpc_adv_row

bvpc_cr:
        ldi     r10, #BDA_VID_COL
        st.8    [r10], r0
        bra     bvpc_crtc_upd

bvpc_backspace:
        ldi     r10, #BDA_VID_COL
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     bvpc_crtc_upd
        sub     r11, r11, #1
        st.8    [r10], r11
        ; erase cell at new position
        ldi     r10, #BDA_VID_ROW
        ld.8    r11, [r10]
        add     r10, r10, #1
        ld.8    r6, [r10]
        ldi     r3, #160
        mul     r11, r11, r3
        shl     r6, r6, #1
        add     r11, r11, r6
        ldi     r10, #VRAM_BASE
        add     r11, r11, r10
        ldi     r6, #0x20
        st.8    [r11], r6
        add     r11, r11, #1
        st.8    [r11], r7
        bra     bvpc_crtc_upd

bvpc_bell:
        ; BEL: ignored (no speaker in simple path; ps2.asm meep handles it)
        bra     bvpc_crtc_upd

bvpc_adv_row:
        ldi     r10, #BDA_VID_ROW
        ld.8    r11, [r10]
        add     r11, r11, #1
        ldi     r3, #25
        cmp     r11, r3
        blt     bvpc_row_ok
        call    bios_vid_scroll
        ldi     r10, #BDA_VID_ROW
        ldi     r11, #24
bvpc_row_ok:
        st.8    [r10], r11

bvpc_crtc_upd:
        ldi     r10, #BDA_VID_ROW
        ld.8    r11, [r10]
        add     r10, r10, #1
        ld.8    r6, [r10]
        ldi     r3, #80
        mul     r11, r11, r3
        add     r11, r11, r6

        add     r10, r14, #CGA_IDX
        ldi     r3, #14
        st.8    [r10], r3
        shr     r3, r11, #8
        and     r3, r3, #0xFF
        add     r10, r14, #CGA_DATA
        st.8    [r10], r3

        add     r10, r14, #CGA_IDX
        ldi     r3, #15
        st.8    [r10], r3
        and     r3, r11, #0xFF
        add     r10, r14, #CGA_DATA
        st.8    [r10], r3

        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_vid_puts — write null-terminated string to CGA at BDA cursor
;
; in:  r5 = string pointer   r7 = attribute (0 → BDA default)
; Clobbers: r5, r6, r10, r11, r25
;----------------------------------------------------------------------------;
bios_vid_puts:
        push    r1
        push    r25
        mov     r25, r5
bvps_loop:
        ld.8    r5, [r25]
        cmp     r5, r0
        beq     bvps_done
        call    bios_vid_putchar
        add     r25, r25, #1
        bra     bvps_loop
bvps_done:
        pop     r25
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_vid_setmode — write mode byte to VGA_MODE_SEL MMIO
;
; in:  r5 = mode (VGA_MODE_CGA=0x03, VGA_MODE_VESA=0x40)
; Clobbers: r10
;----------------------------------------------------------------------------;
bios_vid_setmode:
        add     r10, r14, #VGA_MODE_SEL
        st.8    [r10], r5
        ret

;----------------------------------------------------------------------------;
; bios_vid_getmode — read current video mode
;
; out: r5 = mode byte
; Clobbers: r10
;----------------------------------------------------------------------------;
bios_vid_getmode:
        add     r10, r14, #VGA_MODE_SEL
        ld.8    r5, [r10]
        ret

;----------------------------------------------------------------------------;
; bios_blit_fill — fill rectangle in VESA framebuffer via blitter MMIO
;
; in:  r5 = dst byte offset  r6 = width  r7 = height  r8 = fill colour
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_blit_fill:
        add     r10, r14, #BLIT_DST
        st.64   [r10], r5
        add     r10, r14, #BLIT_W
        st.64   [r10], r6
        add     r10, r14, #BLIT_H
        st.64   [r10], r7
        add     r10, r14, #BLIT_FILL
        st.64   [r10], r8
        add     r10, r14, #BLIT_CMD
        ldi     r11, #1
        st.64   [r10], r11
        ret

;----------------------------------------------------------------------------;
; bios_blit_copy — copy rectangle within VESA framebuffer via blitter MMIO
;
; in:  r5 = src offset  r6 = dst offset  r7 = width  r8 = height
; Clobbers: r10
;----------------------------------------------------------------------------;
bios_blit_copy:
        add     r10, r14, #BLIT_SRC
        st.64   [r10], r5
        add     r10, r14, #BLIT_DST
        st.64   [r10], r6
        add     r10, r14, #BLIT_W
        st.64   [r10], r7
        add     r10, r14, #BLIT_H
        st.64   [r10], r8
        add     r10, r14, #BLIT_CMD
        st.64   [r10], r0
        ret

;----------------------------------------------------------------------------;
; bios_dac_set — program one VGA DAC palette entry
;
; in:  r5 = index (0–255)  r6 = R  r7 = G  r8 = B  (6-bit each, 0–63)
; Clobbers: r10
;----------------------------------------------------------------------------;
bios_dac_set:
        add     r10, r14, #VGA_DAC_WIDX
        st.8    [r10], r5
        add     r10, r14, #VGA_DAC_DATA
        st.8    [r10], r6
        st.8    [r10], r7
        st.8    [r10], r8
        ret

;----------------------------------------------------------------------------;
; print_str — write null-terminated ASCII string to CGA VRAM
;
; Bypasses BDA cursor; used by POST screen builder.
; in:  r5  = source address   r13 = VRAM write pointer   r7 = attribute
; out: r13 advanced past last char written
; Clobbers: r6
;----------------------------------------------------------------------------;
print_str:
pstr_loop:
        ld.8    r6, [r5]
        cmp     r6, r0
        beq     pstr_done
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        add     r5, r5, #1
        bra     pstr_loop
pstr_done:
        ret

;----------------------------------------------------------------------------;
; print_col — write one GLaBIOS-style POST column entry:
;   CYAN label (7 chars) CYAN " [ " GREEN value CYAN " ]"
;
; in:  r5 = label string   r4 = value string   r13 = VRAM ptr (updated)
; Clobbers: r3, r5, r6, r7
;----------------------------------------------------------------------------;
print_col:
        mov     r3, r1
        ldi     r7, #ATTR_TXT
        call    print_str
        ldi     r5, #str_sep_l
        call    print_str
        ldi     r7, #ATTR_VAL1
        mov     r5, r4
        call    print_str
        ldi     r7, #ATTR_TXT
        ldi     r5, #str_sep_r
        call    print_str
        mov     r1, r3
        ret

;----------------------------------------------------------------------------;
; print_hex8 — write low byte of r9 as two uppercase hex digits to VRAM
;
; in:  r9  = byte value   r13 = VRAM ptr   r7 = attribute
; Clobbers: r6, r10
;----------------------------------------------------------------------------;
print_hex8:
        shr     r6, r9, #4
        and     r6, r6, #0xF
        ldi     r10, #10
        cmp     r6, r10
        bge     ph8_alpha_hi
        add     r6, r6, #0x30
        bra     ph8_write_hi
ph8_alpha_hi:
        sub     r6, r6, #10
        add     r6, r6, #0x41
ph8_write_hi:
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1

        and     r6, r9, #0xF
        ldi     r10, #10
        cmp     r6, r10
        bge     ph8_alpha_lo
        add     r6, r6, #0x30
        bra     ph8_write_lo
ph8_alpha_lo:
        sub     r6, r6, #10
        add     r6, r6, #0x41
ph8_write_lo:
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ret

;----------------------------------------------------------------------------;
; print_decimal — write unsigned integer (0–999) as decimal, no leading zeros
;
; in:  r9 = value   r13 = VRAM ptr   r7 = attribute
; Uses: r6, r10 (r20–r23 are saved and restored)
;----------------------------------------------------------------------------;
print_decimal:
        ; r20-r23 are saved: callers keep loop state there (ata_probe_drive's
        ; slot counter was reset to count/100 = 0 and the probe ran ~100x)
        push    r20
        push    r21
        push    r22
        push    r23
        ldi     r10, #100
        divu    r20, r9, r10
        modu    r21, r9, r10
        ldi     r10, #10
        divu    r22, r21, r10
        modu    r23, r21, r10

        cmp     r20, r0
        beq     pd_skip_h
        add     r6, r20, #0x30
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
pd_skip_h:

        cmp     r20, r0
        bne     pd_print_t
        cmp     r22, r0
        beq     pd_skip_t
pd_print_t:
        add     r6, r22, #0x30
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
pd_skip_t:

        add     r6, r23, #0x30
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        ret

;----------------------------------------------------------------------------;
; print_decimal3 — write exactly 3 chars (space-padded left) to VRAM
;
; in:  r9 = value   r13 = VRAM ptr   r7 = attribute
; Uses: r6, r10, r20–r23
;----------------------------------------------------------------------------;
print_decimal3:
        ldi     r10, #100
        divu    r20, r9, r10
        modu    r21, r9, r10
        ldi     r10, #10
        divu    r22, r21, r10
        modu    r23, r21, r10

        cmp     r20, r0
        beq     pd3_sp_h
        add     r6, r20, #0x30
        bra     pd3_wh
pd3_sp_h:
        ldi     r6, #0x20
pd3_wh:
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1

        cmp     r20, r0
        bne     pd3_wt_d
        cmp     r22, r0
        beq     pd3_sp_t
pd3_wt_d:
        add     r6, r22, #0x30
        bra     pd3_wt
pd3_sp_t:
        ldi     r6, #0x20
pd3_wt:
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1

        add     r6, r23, #0x30
        st.8    [r13], r6
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ret

;----------------------------------------------------------------------------;
; vga_splash — brief VESA colour-band splash, then restore CGA text mode
;
; Switches to VESA 640×480×16bpp, blits three bands (cyan/navy/cyan),
; holds ~0.5 s, then restores mode 0x03.
; Clobbers: r10, r11, r20
;----------------------------------------------------------------------------;
vga_splash:
        push    r20

        add     r10, r14, #VGA_MODE_SEL
        ldi     r11, #VGA_MODE_VESA
        st.8    [r10], r11

        ; fill entire screen: deep navy 0x0010
        add     r10, r14, #BLIT_DST
        st.64   [r10], r0
        add     r10, r14, #BLIT_W
        ldi     r11, #640
        st.64   [r10], r11
        add     r10, r14, #BLIT_H
        ldi     r11, #480
        st.64   [r10], r11
        add     r10, r14, #BLIT_FILL
        ldi     r11, #0x0010
        st.64   [r10], r11
        add     r10, r14, #BLIT_CMD
        ldi     r11, #1
        st.64   [r10], r11

        ; top bar: cyan, rows 0–59
        add     r10, r14, #BLIT_DST
        st.64   [r10], r0
        add     r10, r14, #BLIT_W
        ldi     r11, #640
        st.64   [r10], r11
        add     r10, r14, #BLIT_H
        ldi     r11, #60
        st.64   [r10], r11
        add     r10, r14, #BLIT_FILL
        ldi     r11, #0x07FF
        st.64   [r10], r11
        add     r10, r14, #BLIT_CMD
        ldi     r11, #1
        st.64   [r10], r11

        ; bottom bar: cyan, rows 420–479 (byte offset 420 × 640 × 2 = 537600)
        add     r10, r14, #BLIT_DST
        ldi     r11, #537600
        st.64   [r10], r11
        add     r10, r14, #BLIT_W
        ldi     r11, #640
        st.64   [r10], r11
        add     r10, r14, #BLIT_H
        ldi     r11, #60
        st.64   [r10], r11
        add     r10, r14, #BLIT_FILL
        ldi     r11, #0x07FF
        st.64   [r10], r11
        add     r10, r14, #BLIT_CMD
        ldi     r11, #1
        st.64   [r10], r11

        ldi     r20, #0x80000
vs_delay:
        sub     r20, r20, #1
        cmp     r20, r0
        bne     vs_delay

        add     r10, r14, #VGA_MODE_SEL
        ldi     r11, #VGA_MODE_CGA
        st.8    [r10], r11

        pop     r20
        ret

;----------------------------------------------------------------------------;
; draw_split_menu — Windows 9x-style numbered boot menu
;
; Rows  0     "Saffron BIOS Boot Menu"
; Row   1     blank
; Rows  2..N  boot entries (auto-detected) + ROM BASIC as last item
; Row  23     help bar
; Row  24     help bar continued
;
; Rows  2..N  boot entries (auto-detected), ROM BASIC, Firmware Setup
; Row  21     auto-boot countdown (CMOS boot menu timeout, cmos.asm)
; The CMOS default boot device picks the entry selected first.
; Returns: r5 = selected boot entry index (0..N-1), 0xFF (BASIC / Esc) or
;          0xFE (Firmware Setup: the entry, F2 or Del)
; Clobbers: r5–r7, r9–r13, r24, r25
;----------------------------------------------------------------------------;
draw_split_menu:
        push    r1
        push    r21
        push    r22

        ; clear screen: space + 0x07
        ldiu    r13, #VRAM_BASE
        ldi     r12, #VRAM_CELLS
        ldi     r11, #0x0720
dsm_cls:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        bne     dsm_cls

        ; row 0: header
        ldiu    r13, #VRAM_BASE
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_menu_title
        call    print_str

        ; fetch boot entry count
        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r25, [r10]              ; r25 = #boot entries (not counting BASIC)

        ; total selectable = boot entries + 1 (ROM BASIC)
        ldi     r24, #0                 ; r24 = current selection

        ; draw all entries
        ldi     r23, #0                 ; r23 = loop index
dsm_draw_all:
        ; draw boot entries
        ldi     r11, #2
        add     r11, r25, r11           ; total = entries + BASIC + Setup
        cmp     r23, r11
        bge     dsm_draw_all_done
        mov     r5, r23
        ldi     r6, #0
        call    draw_menu_entry
        add     r23, r23, #1
        bra     dsm_draw_all
dsm_draw_all_done:

        ; first selection: the CMOS default boot device (first entry of
        ; that type; ROM BASIC is the BASIC slot), else entry 0
        ldi     r24, #0
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_BOOT_PREF]
        ldi     r12, #3
        cmp     r11, r12
        bne     dsm_pref_fdd
        mov     r24, r25
        bra     dsm_pref_done
dsm_pref_fdd:
        ldi     r12, #1
        cmp     r11, r12
        bne     dsm_pref_hdd
        ldi     r13, #BOOT_TYPE_FDD
        bra     dsm_pref_scan
dsm_pref_hdd:
        ldi     r12, #2
        cmp     r11, r12
        bne     dsm_pref_done
        ldi     r13, #BOOT_TYPE_ATA
dsm_pref_scan:
        ldi     r12, #0
dsm_pref_loop:
        cmp     r12, r25
        bge     dsm_pref_done
        ldi     r10, #BOOT_ENT_SIZE
        mul     r10, r10, r12
        ldiu    r11, #BOOT_ENT_BASE
        add     r10, r10, r11
        ld.8    r11, [r10]
        cmp     r11, r13
        beq     dsm_pref_found
        add     r12, r12, #1
        bra     dsm_pref_loop
dsm_pref_found:
        mov     r24, r12
dsm_pref_done:
        mov     r5, r24
        ldi     r6, #1
        call    draw_menu_entry

        ; help row at row 23
        ldiu    r13, #(VRAM_BASE + 23*160)
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_menu_help
        call    print_str

        ; auto-boot countdown: r22 = deadline tick (0 = none), r21 = seconds shown
        ldi     r22, #0
        ldi     r21, #-1
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_BOOT_WAIT]
        cmp     r11, r0
        beq     dsm_input
        ldi     r12, #182
        mul     r11, r11, r12
        ldi     r12, #10
        divu    r11, r11, r12           ; seconds x 18.2
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r22, [r10]
        add     r22, r22, r11
        cmp     r22, r0
        bne     dsm_input
        ldi     r22, #1

        ; input loop
dsm_input:
        call    bios_ps2_poll
        cmp     r5, r0
        bne     dsm_key
        cmp     r22, r0
        beq     dsm_input               ; no countdown: wait for a key
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r11, [r10]
        sub     r11, r22, r11           ; ticks left
        cmp     r11, r0
        blt     dsm_select
        beq     dsm_select
        ldi     r12, #10
        mul     r11, r11, r12
        ldi     r12, #182
        divu    r11, r11, r12
        add     r11, r11, #1            ; seconds left (rounded up)
        cmp     r11, r21
        beq     dsm_input
        mov     r21, r11
        ldiu    r13, #(VRAM_BASE + 21*160)
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_menu_auto1
        call    print_str
        mov     r9, r21
        call    print_decimal
        ldiu    r5, #str_menu_auto2
        call    print_str
        bra     dsm_input
dsm_key:
        cmp     r22, r0
        beq     dsm_key_go
        ldi     r22, #0                 ; any key stops the countdown
        push    r5
        ldiu    r13, #(VRAM_BASE + 21*160)
        ldi     r12, #80
        ldi     r11, #0x0720
dsm_clr_auto:
        st.16   [r13], r11
        add     r13, r13, #2
        sub     r12, r12, #1
        cmp     r12, r0
        bne     dsm_clr_auto
        pop     r5
dsm_key_go:
        ldi     r11, #0x3C              ; F2
        cmp     r5, r11
        beq     dsm_setup
        ldi     r11, #0x53              ; Del
        cmp     r5, r11
        beq     dsm_setup

        ldi     r11, #PS2_KEY_UP
        cmp     r5, r11
        beq     dsm_up

        ldi     r11, #PS2_KEY_DOWN
        cmp     r5, r11
        beq     dsm_down

        ldi     r11, #PS2_KEY_ENTER
        cmp     r5, r11
        beq     dsm_select

        ldi     r11, #PS2_KEY_ESC
        cmp     r5, r11
        beq     dsm_esc

        bra     dsm_input

dsm_up:
        cmp     r24, r0
        beq     dsm_input
        mov     r5, r24
        ldi     r6, #0
        call    draw_menu_entry
        sub     r24, r24, #1
        mov     r5, r24
        ldi     r6, #1
        call    draw_menu_entry
        bra     dsm_input

dsm_down:
        ; max index = r25 + 1 (Setup slot)
        add     r11, r25, #1
        cmp     r24, r11
        bge     dsm_input
        mov     r5, r24
        ldi     r6, #0
        call    draw_menu_entry
        add     r24, r24, #1
        mov     r5, r24
        ldi     r6, #1
        call    draw_menu_entry
        bra     dsm_input

dsm_select:
        ; BASIC slot: 0xFF; Setup slot: 0xFE
        add     r11, r25, #1
        cmp     r24, r11
        beq     dsm_setup
        cmp     r24, r25
        bne     dsm_select_boot
        ldi     r5, #0xFF
        bra     dsm_ret
dsm_select_boot:
        mov     r5, r24
        bra     dsm_ret
dsm_setup:
        ldi     r5, #0xFE
        bra     dsm_ret
dsm_esc:
        ldi     r5, #0xFF
dsm_ret:
        pop     r22
        pop     r21
        pop     r1
        ret

;----------------------------------------------------------------------------;
; draw_menu_entry — render one boot menu row (Win 9x style)
;
; in:  r5 = entry index (0 = first boot device; r25 = BASIC slot)
;      r6 = 0 normal / 1 selected
; Entry rows start at row 2 (row 0 = header, row 1 = blank gap).
; Each row is filled with spaces first to clear, then text is overwritten.
;----------------------------------------------------------------------------;
draw_menu_entry:
        push    r1
        push    r25
        push    r26
        push    r27
        push    r28
        push    r29
        mov     r25, r5                 ; entry index
        mov     r26, r6                 ; selected flag

        ; VRAM row = 2 + index
        ldi     r11, #2
        add     r11, r11, r25
        ldi     r12, #160
        mul     r13, r11, r12
        ldiu    r11, #VRAM_BASE
        add     r13, r13, r11           ; r13 = start of row in VRAM

        ; attribute
        cmp     r26, r0
        beq     dme_normal_attr
        ldi     r7, #ATTR_SEL           ; 0x70: black on white
        bra     dme_attr_done
dme_normal_attr:
        ldi     r7, #ATTR_TXT           ; 0x07: white on black
dme_attr_done:

        ; fill row with spaces + attr
        push    r13
        ldi     r12, #80
dme_fill:
        ldi     r5, #' '
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        sub     r12, r12, #1
        bne     dme_fill
        pop     r13                     ; back to row start

        ; print "  N) "
        ldi     r5, #' '
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        add     r5, r25, #'1'           ; '1'-indexed digit
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ldi     r5, #')'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ldi     r5, #' '
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1

        ; is this the BASIC slot?
        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r29, [r10]              ; r29 = boot entry count
        cmp     r25, r29
        beq     dme_basic_slot
        add     r10, r29, #1
        cmp     r25, r10
        beq     dme_setup_slot

        ; load boot entry
        ldi     r11, #BOOT_ENT_SIZE
        mul     r11, r11, r25
        ldiu    r10, #BOOT_ENT_BASE
        add     r27, r10, r11
        ld.8    r28, [r27]              ; type byte
        add     r10, r27, #1
        ld.8    r12, [r10]              ; drive index

        ; print label by type
        ldi     r5, #BOOT_TYPE_ROM
        cmp     r28, r5
        beq     dme_rom
        ldi     r5, #BOOT_TYPE_FDD
        cmp     r28, r5
        beq     dme_fdd
        ldi     r5, #BOOT_TYPE_GPT
        cmp     r28, r5
        beq     dme_gpt
        ; MBR/HDD
        ldiu    r5, #str_boot_mbr
        call    print_str
        ldiu    r5, #str_boot_drive
        call    print_str
        add     r5, r12, #'0'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        bra     dme_done
dme_gpt:
        ldiu    r5, #str_boot_gpt
        call    print_str
        ldiu    r5, #str_boot_drive
        call    print_str
        add     r5, r12, #'0'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        bra     dme_done
dme_fdd:
        ldiu    r5, #str_boot_fdd
        call    print_str
        add     r5, r12, #'A'           ; A: B: C: D:
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ldi     r5, #':'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        bra     dme_done
dme_rom:
        ldiu    r5, #str_boot_rom
        call    print_str
        ldi     r5, #' '
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ldi     r5, #'0'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        ldi     r5, #'x'
        st.8    [r13], r5
        add     r13, r13, #1
        st.8    [r13], r7
        add     r13, r13, #1
        mov     r9, r12
        call    print_hex8
        bra     dme_done
dme_basic_slot:
        ldiu    r5, #str_boot_basic
        call    print_str
        bra     dme_done
dme_setup_slot:
        ldiu    r5, #str_boot_setup
        call    print_str
dme_done:
        pop     r29
        pop     r28
        pop     r27
        pop     r26
        pop     r25
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Boot menu string constants
;----------------------------------------------------------------------------;
str_menu_title:
        asciiz  "  Saffron GLaBIOS 2026.6.2 -- Select boot device"

str_menu_help:
        asciiz  "  Up/Down: navigate   Enter: boot   F2/Del: Setup   Esc: ROM BASIC"
str_menu_auto1:
        asciiz  "  Booting the selected entry in "
str_menu_auto2:
        asciiz  " s -- press any key to stop  "

str_boot_mbr:   asciiz  "HDD - MBR "
str_boot_gpt:   asciiz  "HDD - GPT "
str_boot_fdd:   asciiz  "Floppy "
str_boot_rom:   asciiz  "Option ROM"
str_boot_drive: asciiz  " drive "
str_boot_basic: asciiz  "ROM BASIC"
str_boot_setup: asciiz  "Firmware Setup"

; Bracket separators used by print_col and storage.asm
str_sep_l:      asciiz  " [ "
str_sep_r:      asciiz  " ]"

; Fatal exception / halt

;----------------------------------------------------------------------------;
; INT 1Fh — 8×8 CGA Font (characters 0x00–0xFF, 8 rows per char)
;
; The IBM PC CGA chargen ROM provides the 8×8 bitmaps for all 256 code page
; 437 characters.  This table provides the standard PC bitmap data so that
; software can read it via INT 1Fh (and the pointer at IVT 0x7C = INT 1Fh).
;
; Layout: INT_1F_FONT + char * 8 → 8 bytes, each byte = one pixel row,
;   bit 7 = leftmost pixel.
;----------------------------------------------------------------------------;
INT_1F_FONT:
; char 0x00 (NUL / blank glyph)
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00
; char 0x01 ☺
        db    0x7E,0x81,0xA5,0x81,0xBD,0x99,0x81,0x7E
; char 0x02 ☻
        db    0x7E,0xFF,0xDB,0xFF,0xC3,0xE7,0xFF,0x7E
; char 0x03 ♥
        db    0x6C,0xFE,0xFE,0xFE,0x7C,0x38,0x10,0x00
; char 0x04 ♦
        db    0x10,0x38,0x7C,0xFE,0x7C,0x38,0x10,0x00
; char 0x05 ♣
        db    0x38,0x7C,0x38,0xFE,0xFE,0x10,0x28,0x00
; char 0x06 ♠
        db    0x10,0x10,0x38,0x7C,0xFE,0x10,0x28,0x00
; char 0x07 •
        db    0x00,0x00,0x18,0x3C,0x3C,0x18,0x00,0x00
; chars 0x08–0x1F (control codes, mostly standard glyphs)
        db    0xFF,0xFF,0xE7,0xC3,0xC3,0xE7,0xFF,0xFF  ; 08
        db    0x00,0x3C,0x66,0x42,0x42,0x66,0x3C,0x00  ; 09
        db    0xFF,0xC3,0x99,0xBD,0xBD,0x99,0xC3,0xFF  ; 0A
        db    0x0F,0x07,0x0F,0x7D,0xCC,0xCC,0xCC,0x78  ; 0B
        db    0x3C,0x66,0x66,0x66,0x3C,0x18,0x7E,0x18  ; 0C
        db    0x3F,0x33,0x3F,0x30,0x30,0x70,0xF0,0xE0  ; 0D
        db    0x7F,0x63,0x7F,0x63,0x63,0x67,0xE6,0xC0  ; 0E
        db    0x18,0xDB,0x3C,0xE7,0xE7,0x3C,0xDB,0x18  ; 0F
        db    0x80,0xE0,0xF8,0xFE,0xF8,0xE0,0x80,0x00  ; 10 ►
        db    0x02,0x0E,0x3E,0xFE,0x3E,0x0E,0x02,0x00  ; 11 ◄
        db    0x18,0x3C,0x7E,0x18,0x18,0x7E,0x3C,0x18  ; 12 ↕
        db    0x66,0x66,0x66,0x66,0x66,0x00,0x66,0x00  ; 13 ‼
        db    0x7F,0xDB,0xDB,0x7B,0x1B,0x1B,0x1B,0x00  ; 14 ¶
        db    0x3E,0x63,0x38,0x6C,0x6C,0x38,0xCC,0x78  ; 15 §
        db    0x00,0x00,0x00,0x00,0xFE,0xFE,0xFE,0x00  ; 16 ▬
        db    0x18,0x3C,0x7E,0x18,0x7E,0x3C,0x18,0xFF  ; 17 ↨
        db    0x18,0x3C,0x7E,0x18,0x18,0x18,0x18,0x00  ; 18 ↑
        db    0x18,0x18,0x18,0x18,0x7E,0x3C,0x18,0x00  ; 19 ↓
        db    0x00,0x18,0x0C,0xFE,0x0C,0x18,0x00,0x00  ; 1A →
        db    0x00,0x30,0x60,0xFE,0x60,0x30,0x00,0x00  ; 1B ←
        db    0x00,0x00,0xC0,0xC0,0xC0,0xFE,0x00,0x00  ; 1C ∟
        db    0x00,0x24,0x66,0xFF,0x66,0x24,0x00,0x00  ; 1D ↔
        db    0x00,0x18,0x3C,0x7E,0xFF,0xFF,0x00,0x00  ; 1E ▲
        db    0x00,0xFF,0xFF,0x7E,0x3C,0x18,0x00,0x00  ; 1F ▼
; char 0x20 SPACE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00
; char 0x21 !
        db    0x18,0x3C,0x3C,0x18,0x18,0x00,0x18,0x00
; char 0x22 "
        db    0x6C,0x6C,0x28,0x00,0x00,0x00,0x00,0x00
; char 0x23 #
        db    0x6C,0x6C,0xFE,0x6C,0xFE,0x6C,0x6C,0x00
; char 0x24 $
        db    0x18,0x7E,0xC0,0x7C,0x06,0xFC,0x18,0x00
; char 0x25 %
        db    0x00,0xC6,0xCC,0x18,0x30,0x66,0xC6,0x00
; char 0x26 &
        db    0x38,0x6C,0x38,0x76,0xDC,0xCC,0x76,0x00
; char 0x27 '
        db    0x30,0x30,0x60,0x00,0x00,0x00,0x00,0x00
; char 0x28 (
        db    0x18,0x30,0x60,0x60,0x60,0x30,0x18,0x00
; char 0x29 )
        db    0x60,0x30,0x18,0x18,0x18,0x30,0x60,0x00
; char 0x2A *
        db    0x00,0x66,0x3C,0xFF,0x3C,0x66,0x00,0x00
; char 0x2B +
        db    0x00,0x18,0x18,0x7E,0x18,0x18,0x00,0x00
; char 0x2C ,
        db    0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x30
; char 0x2D -
        db    0x00,0x00,0x00,0x7E,0x00,0x00,0x00,0x00
; char 0x2E .
        db    0x00,0x00,0x00,0x00,0x00,0x18,0x18,0x00
; char 0x2F /
        db    0x06,0x0C,0x18,0x30,0x60,0xC0,0x80,0x00
; chars 0x30–0x39 (digits 0–9)
        db    0x7C,0xC6,0xCE,0xD6,0xE6,0xC6,0x7C,0x00  ; 0
        db    0x18,0x38,0x18,0x18,0x18,0x18,0x7E,0x00  ; 1
        db    0x7C,0xC6,0x06,0x1C,0x30,0x66,0xFE,0x00  ; 2
        db    0x7C,0xC6,0x06,0x3C,0x06,0xC6,0x7C,0x00  ; 3
        db    0x1C,0x3C,0x6C,0xCC,0xFE,0x0C,0x1E,0x00  ; 4
        db    0xFE,0xC0,0xFC,0x06,0x06,0xC6,0x7C,0x00  ; 5
        db    0x38,0x60,0xC0,0xFC,0xC6,0xC6,0x7C,0x00  ; 6
        db    0xFE,0xC6,0x0C,0x18,0x30,0x30,0x30,0x00  ; 7
        db    0x7C,0xC6,0xC6,0x7C,0xC6,0xC6,0x7C,0x00  ; 8
        db    0x7C,0xC6,0xC6,0x7E,0x06,0x0C,0x78,0x00  ; 9
; chars 0x3A–0x3F
        db    0x00,0x18,0x18,0x00,0x00,0x18,0x18,0x00  ; :
        db    0x00,0x18,0x18,0x00,0x00,0x18,0x18,0x30  ; ;
        db    0x06,0x0C,0x18,0x30,0x18,0x0C,0x06,0x00  ; <
        db    0x00,0x00,0x7E,0x00,0x00,0x7E,0x00,0x00  ; =
        db    0x60,0x30,0x18,0x0C,0x18,0x30,0x60,0x00  ; >
        db    0x7C,0xC6,0x0C,0x18,0x18,0x00,0x18,0x00  ; ?
; char 0x40 @
        db    0x7C,0xC6,0xDE,0xDE,0xDE,0xC0,0x78,0x00
; chars 0x41–0x5A (A–Z)
        db    0x10,0x38,0x6C,0xC6,0xFE,0xC6,0xC6,0x00  ; A
        db    0xFC,0x66,0x66,0x7C,0x66,0x66,0xFC,0x00  ; B
        db    0x3C,0x66,0xC0,0xC0,0xC0,0x66,0x3C,0x00  ; C
        db    0xF8,0x6C,0x66,0x66,0x66,0x6C,0xF8,0x00  ; D
        db    0xFE,0x62,0x68,0x78,0x68,0x62,0xFE,0x00  ; E
        db    0xFE,0x62,0x68,0x78,0x68,0x60,0xF0,0x00  ; F
        db    0x3C,0x66,0xC0,0xC0,0xCE,0x66,0x3A,0x00  ; G
        db    0xC6,0xC6,0xC6,0xFE,0xC6,0xC6,0xC6,0x00  ; H
        db    0x3C,0x18,0x18,0x18,0x18,0x18,0x3C,0x00  ; I
        db    0x1E,0x0C,0x0C,0x0C,0xCC,0xCC,0x78,0x00  ; J
        db    0xE6,0x66,0x6C,0x78,0x6C,0x66,0xE6,0x00  ; K
        db    0xF0,0x60,0x60,0x60,0x62,0x66,0xFE,0x00  ; L
        db    0xC6,0xEE,0xFE,0xFE,0xD6,0xC6,0xC6,0x00  ; M
        db    0xC6,0xE6,0xF6,0xDE,0xCE,0xC6,0xC6,0x00  ; N
        db    0x7C,0xC6,0xC6,0xC6,0xC6,0xC6,0x7C,0x00  ; O
        db    0xFC,0x66,0x66,0x7C,0x60,0x60,0xF0,0x00  ; P
        db    0x7C,0xC6,0xC6,0xC6,0xC6,0xCE,0x7C,0x0E  ; Q
        db    0xFC,0x66,0x66,0x7C,0x6C,0x66,0xE6,0x00  ; R
        db    0x78,0xCC,0xE0,0x70,0x1C,0xCC,0x78,0x00  ; S
        db    0x7E,0x7E,0x5A,0x18,0x18,0x18,0x3C,0x00  ; T
        db    0xC6,0xC6,0xC6,0xC6,0xC6,0xC6,0x7C,0x00  ; U
        db    0xC6,0xC6,0xC6,0xC6,0xC6,0x6C,0x38,0x00  ; V
        db    0xC6,0xC6,0xC6,0xD6,0xD6,0xFE,0x6C,0x00  ; W
        db    0xC6,0xC6,0x6C,0x38,0x6C,0xC6,0xC6,0x00  ; X
        db    0x66,0x66,0x66,0x3C,0x18,0x18,0x3C,0x00  ; Y
        db    0xFE,0xC6,0x8C,0x18,0x32,0x66,0xFE,0x00  ; Z
; chars 0x5B–0x60
        db    0x3C,0x30,0x30,0x30,0x30,0x30,0x3C,0x00  ; [
        db    0xC0,0x60,0x30,0x18,0x0C,0x06,0x02,0x00  ; backslash
        db    0x3C,0x0C,0x0C,0x0C,0x0C,0x0C,0x3C,0x00  ; ]
        db    0x10,0x38,0x6C,0xC6,0x00,0x00,0x00,0x00  ; ^
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xFF  ; _
        db    0x30,0x30,0x18,0x00,0x00,0x00,0x00,0x00  ; `
; chars 0x61–0x7A (a–z)
        db    0x00,0x00,0x78,0x0C,0x7C,0xCC,0x76,0x00  ; a
        db    0xE0,0x60,0x60,0x7C,0x66,0x66,0xDC,0x00  ; b
        db    0x00,0x00,0x78,0xCC,0xC0,0xCC,0x78,0x00  ; c
        db    0x1C,0x0C,0x0C,0x7C,0xCC,0xCC,0x76,0x00  ; d
        db    0x00,0x00,0x78,0xCC,0xFC,0xC0,0x78,0x00  ; e
        db    0x38,0x6C,0x60,0xF0,0x60,0x60,0xF0,0x00  ; f
        db    0x00,0x00,0x76,0xCC,0xCC,0x7C,0x0C,0xF8  ; g
        db    0xE0,0x60,0x6C,0x76,0x66,0x66,0xE6,0x00  ; h
        db    0x18,0x00,0x38,0x18,0x18,0x18,0x3C,0x00  ; i
        db    0x06,0x00,0x06,0x06,0x06,0x66,0x66,0x3C  ; j
        db    0xE0,0x60,0x66,0x6C,0x78,0x6C,0xE6,0x00  ; k
        db    0x38,0x18,0x18,0x18,0x18,0x18,0x3C,0x00  ; l
        db    0x00,0x00,0xCC,0xFE,0xD6,0xD6,0xC6,0x00  ; m
        db    0x00,0x00,0xF8,0xCC,0xCC,0xCC,0xCC,0x00  ; n
        db    0x00,0x00,0x78,0xCC,0xCC,0xCC,0x78,0x00  ; o
        db    0x00,0x00,0xDC,0x66,0x66,0x7C,0x60,0xF0  ; p
        db    0x00,0x00,0x76,0xCC,0xCC,0x7C,0x0C,0x1E  ; q
        db    0x00,0x00,0xDC,0x76,0x66,0x60,0xF0,0x00  ; r
        db    0x00,0x00,0x7C,0xC0,0x78,0x0C,0xF8,0x00  ; s
        db    0x10,0x30,0x7C,0x30,0x30,0x34,0x18,0x00  ; t
        db    0x00,0x00,0xCC,0xCC,0xCC,0xCC,0x76,0x00  ; u
        db    0x00,0x00,0xCC,0xCC,0xCC,0x78,0x30,0x00  ; v
        db    0x00,0x00,0xC6,0xD6,0xD6,0xFE,0x6C,0x00  ; w
        db    0x00,0x00,0xC6,0x6C,0x38,0x6C,0xC6,0x00  ; x
        db    0x00,0x00,0xCC,0xCC,0xCC,0x7C,0x0C,0xF8  ; y
        db    0x00,0x00,0xFC,0x98,0x30,0x64,0xFC,0x00  ; z
; chars 0x7B–0x7F
        db    0x1C,0x30,0x30,0xE0,0x30,0x30,0x1C,0x00  ; {
        db    0x18,0x18,0x18,0x00,0x18,0x18,0x18,0x00  ; |
        db    0xE0,0x30,0x30,0x1C,0x30,0x30,0xE0,0x00  ; }
        db    0x76,0xDC,0x00,0x00,0x00,0x00,0x00,0x00  ; ~
        db    0x00,0x10,0x38,0x6C,0xC6,0xC6,0xFE,0x00  ; DEL
; chars 0x80–0xFF (extended CP437) — standard IBM PC extended char bitmaps
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 80 Ç (placeholder)
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 81 ü
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 82 é
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 83 â
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 84 ä
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 85 à
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 86 å
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 87 ç
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 88 ê
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 89 ë
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8A è
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8B ï
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8C î
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8D ì
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8E Ä
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 8F Å
; 0x90–0xFF: placeholder zeros (emulator uses built-in font for rendering)
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 90
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 91
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 92
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 93
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 94
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 95
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 96
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 97
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 98
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 99
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9A
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9B
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9C
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9D
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9E
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; 9F
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; A9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AD
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; AF
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; B9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BD
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; BF
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; C9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CD
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; CF
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; D9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DD
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; DF
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; E9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; EA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; EB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; EC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; ED
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; EE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; EF
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F0
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F1
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F2
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F3
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F4
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F5
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F6
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F7
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F8
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; F9
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FA
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FB
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FC
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FD
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FE
        db    0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00  ; FF
