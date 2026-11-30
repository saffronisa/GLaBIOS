;----------------------------------------------------------------------------;
; bootmenu.asm -- GLaBIOS Saffron Edition: graphical boot menu
;
; The boot menu in the Firmware Setup's style (setup.asm): 640x480 in 65536
; colours, the title bar, a panel listing the boot entries, footer buttons,
; the PS/2 mouse pointer.  Drawing primitives, the pointer and the frame come
; from setup.asm.
;
;   draw_split_menu   run the menu.  Out: r5 = boot entry (0..N-1), FFh ROM
;                     BASIC (the entry, Esc), FEh Firmware Setup (the entry,
;                     F2, Del).  The screen is back in 80x25 text on return.
;
; Entries: the boot devices boot.asm found (BOOT_ENT_*), ROM BASIC, Firmware
; Setup.  The CMOS default boot device picks the entry selected first and the
; CMOS timeout starts a countdown that any key or mouse action stops.
; Keys: Up/Down/Home/End select, Enter boots, F2/Del Setup, Esc ROM BASIC.
; Mouse: the pointer selects the entry under it, a left click boots it; the
; footer buttons do what their keys do.
;
; Text sits at x = multiples of 8 so the tests can read the screen back.
;----------------------------------------------------------------------------;

BM_Y0           equ     100         ; text y of entry 0 (row = y-4 .. y+19)
BM_H            equ     24
BM_X            equ     16          ; list rows
BM_W            equ     608
BM_TAG_X        equ     32          ; kind badge
BM_TAG_W        equ     40
BM_LBL_X        equ     88
BM_DET_X        equ     352
BM_AUTO_Y       equ     398         ; countdown line
BMB1_X          equ     16          ; footer buttons
BMB1_W          equ     104
BMB2_X          equ     136
BMB2_W          equ     120
BMB3_X          equ     272
BMB3_W          equ     128

BM_R_BASIC      equ     0xFF
BM_R_SETUP      equ     0xFE

;============================================================================;
; draw_split_menu
; Clobbers: r5-r13
;============================================================================;
        align   5
draw_split_menu:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        push    r21
        push    r22
        ; mode 3 first (the card reloads the font into plane 2), then VESA
        add     r10, r14, #VGA_MODE_SEL
        ldi     r11, #VGA_MODE_CGA
        st.8    [r10], r11
        ldi     r11, #VGA_MODE_VESA
        st.8    [r10], r11
        ldiu    r10, #SU_BASE
        st.8    [r10 + SU_CUR_ON], r0
        st.8    [r10 + SU_PBTN], r0
        ldiu    r11, #BOOT_ENT_CNT
        ld.8    r11, [r11]
        add     r11, r11, #2            ; + ROM BASIC + Firmware Setup
        st.8    [r10 + SU_CNT], r11
        call    bm_first
        ldiu    r10, #(SU_BASE + SU_SEL)
        st.8    [r10], r5
        call    mouse_enable
        call    bm_draw

        ; countdown: r22 = deadline tick (0 = none), r21 = seconds shown
        ldi     r22, #0
        ldi     r21, #-1
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_BOOT_WAIT]
        cmp     r11, r0
        beq     bm_go
        ldi     r12, #182
        mul     r11, r11, r12
        ldi     r12, #10
        divu    r11, r11, r12           ; seconds x 18.2
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r22, [r10]
        add     r22, r22, r11
        cmp     r22, r0
        bne     bm_go
        ldi     r22, #1
        ldiu    r10, #CFG_RAM
        ld.8    r21, [r10 + CFG_BOOT_WAIT]
        mov     r5, r21
        call    bm_draw_auto
bm_go:
        ; the heading last: once it shows, the whole menu is on screen
        ldi     r5, #BM_X
        ldi     r6, #54
        ldiu    r7, #s_bm_heading
        ldi     r8, #C_WHITE
        ldi     r9, #C_BG
        call    gfx_text
        call    cur_show

bm_loop:
        call    bios_ps2_poll           ; r5 = make code, 0 = none
        cmp     r5, r0
        beq     bm_mouse
        mov     r16, r5
        call    cur_hide
        call    bm_stop_auto
        mov     r5, r16
        call    bm_key                  ; r5 = result, or -1 to stay
        mov     r16, r5
        call    cur_show
        cmp     r16, r0
        bge     bm_leave
        bra     bm_loop

bm_mouse:
        ldiu    r10, #MS_EVT
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     bm_tick
        st.8    [r10], r0
        call    cur_hide
        call    bm_stop_auto
        call    bm_pointer              ; r5 = result, or -1 to stay
        mov     r16, r5
        call    cur_show
        cmp     r16, r0
        bge     bm_leave
        bra     bm_loop

bm_tick:
        cmp     r22, r0
        beq     bm_loop                 ; no countdown
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r11, [r10]
        sub     r11, r22, r11           ; ticks left
        ldi     r12, #1
        cmp     r11, r12
        bge     bm_tick_left
        call    cur_hide
        call    bm_result               ; time is up: the selected entry
        mov     r16, r5
        bra     bm_leave
bm_tick_left:
        ldi     r12, #10
        mul     r11, r11, r12
        ldi     r12, #182
        divu    r11, r11, r12
        add     r11, r11, #1            ; seconds left (rounded up)
        cmp     r11, r21
        beq     bm_loop
        mov     r21, r11
        call    cur_hide
        mov     r5, r21
        call    bm_draw_auto
        call    cur_show
        bra     bm_loop

bm_leave:
        call    mouse_disable
        call    bios_vid_init           ; back to 80x25 text
        ldi     r7, #0x07
        call    bios_vid_cls
        mov     r5, r16
        pop     r22
        pop     r21
        pop     r20
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bm_stop_auto -- end the countdown (r22) and erase its line.  Clobbers: r10-r13
;----------------------------------------------------------------------------;
bm_stop_auto:
        cmp     r22, r0
        beq     bsa_ret
        push    r1
        ldi     r22, #0
        call    bm_clear_auto
        pop     r1
bsa_ret:
        ret

;----------------------------------------------------------------------------;
; bm_key -- r5 = make code.  Out: r5 = result (0..N-1, FEh, FFh) or -1
;----------------------------------------------------------------------------;
bm_key:
        push    r1
        ldi     r10, #0x3C              ; F2
        cmp     r5, r10
        beq     bmk_setup
        ldi     r10, #0x53              ; Del
        cmp     r5, r10
        beq     bmk_setup
        ldi     r10, #PS2_KEY_ESC
        cmp     r5, r10
        beq     bmk_basic
        ldi     r10, #PS2_KEY_ENTER
        cmp     r5, r10
        beq     bmk_enter
        ldiu    r10, #SU_BASE
        ld.8    r11, [r10 + SU_SEL]
        ld.8    r12, [r10 + SU_CNT]
        ldi     r10, #PS2_KEY_UP
        cmp     r5, r10
        beq     bmk_up
        ldi     r10, #PS2_KEY_DOWN
        cmp     r5, r10
        beq     bmk_down
        ldi     r10, #0x47              ; Home
        cmp     r5, r10
        beq     bmk_home
        ldi     r10, #0x4F              ; End
        cmp     r5, r10
        beq     bmk_end
        bra     bmk_stay
bmk_up:
        cmp     r11, r0
        beq     bmk_stay
        sub     r5, r11, #1
        bra     bmk_sel
bmk_down:
        add     r5, r11, #1
        cmp     r5, r12
        bge     bmk_stay
        bra     bmk_sel
bmk_home:
        ldi     r5, #0
        bra     bmk_sel
bmk_end:
        sub     r5, r12, #1
bmk_sel:
        call    bm_select
bmk_stay:
        ldi     r5, #-1
        bra     bmk_ret
bmk_enter:
        call    bm_result
        bra     bmk_ret
bmk_setup:
        ldi     r5, #BM_R_SETUP
        bra     bmk_ret
bmk_basic:
        ldi     r5, #BM_R_BASIC
bmk_ret:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bm_pointer -- a mouse packet arrived: the entry under the pointer is
; selected; a left click boots it or presses a footer button.
; Out: r5 = result or -1
;----------------------------------------------------------------------------;
bm_pointer:
        push    r1
        push    r16
        push    r17
        push    r18
        ldiu    r10, #MS_X
        ld.32   r16, [r10]
        ldiu    r10, #MS_Y
        ld.32   r17, [r10]
        mov     r5, r16
        mov     r6, r17
        call    bm_hit                  ; r5 = entry or -1
        mov     r18, r5
        cmp     r18, r0
        blt     bmp_buttons
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r11, [r10]
        cmp     r11, r18
        beq     bmp_buttons
        mov     r5, r18
        call    bm_select
bmp_buttons:
        ldiu    r10, #MS_BTN
        ld.8    r11, [r10]
        ldiu    r10, #(SU_BASE + SU_PBTN)
        ld.8    r12, [r10]
        st.8    [r10], r11
        or      r13, r11, r12
        xor     r13, r13, r12           ; buttons just pressed
        and     r13, r13, #1
        cmp     r13, r0
        beq     bmp_stay
        cmp     r18, r0
        bge     bmp_boot                ; on an entry (now selected)
        ldi     r10, #BTN_Y
        cmp     r17, r10
        blt     bmp_stay
        ldi     r10, #(BTN_Y + BTN_H)
        cmp     r17, r10
        bge     bmp_stay
        ldi     r10, #BMB1_X
        cmp     r16, r10
        blt     bmp_stay
        ldi     r10, #(BMB1_X + BMB1_W)
        cmp     r16, r10
        blt     bmp_boot
        ldi     r10, #BMB2_X
        cmp     r16, r10
        blt     bmp_stay
        ldi     r10, #(BMB2_X + BMB2_W)
        cmp     r16, r10
        blt     bmp_setup
        ldi     r10, #BMB3_X
        cmp     r16, r10
        blt     bmp_stay
        ldi     r10, #(BMB3_X + BMB3_W)
        cmp     r16, r10
        bge     bmp_stay
        ldi     r5, #BM_R_BASIC
        bra     bmp_ret
bmp_setup:
        ldi     r5, #BM_R_SETUP
        bra     bmp_ret
bmp_boot:
        call    bm_result
        bra     bmp_ret
bmp_stay:
        ldi     r5, #-1
bmp_ret:
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bm_hit -- r5 = x, r6 = y -> r5 = entry under it, or -1.  Clobbers: r10-r12
;----------------------------------------------------------------------------;
bm_hit:
        ldi     r10, #BM_X
        cmp     r5, r10
        blt     bmh_none
        ldi     r10, #(BM_X + BM_W)
        cmp     r5, r10
        bge     bmh_none
        ldi     r10, #(BM_Y0 - 4)
        cmp     r6, r10
        blt     bmh_none
        sub     r10, r6, #(BM_Y0 - 4)
        ldi     r11, #BM_H
        divu    r5, r10, r11
        ldiu    r10, #(SU_BASE + SU_CNT)
        ld.8    r12, [r10]
        cmp     r5, r12
        blt     bmh_ret
bmh_none:
        ldi     r5, #-1
bmh_ret:
        ret

;----------------------------------------------------------------------------;
; bm_result -- r5 = what the selected entry means: its index, FFh (ROM BASIC)
; or FEh (Firmware Setup).  Clobbers: r10, r11
;----------------------------------------------------------------------------;
bm_result:
        ldiu    r10, #SU_BASE
        ld.8    r5, [r10 + SU_SEL]
        ld.8    r11, [r10 + SU_CNT]
        sub     r11, r11, #1
        cmp     r5, r11
        beq     bmr_setup
        sub     r11, r11, #1
        cmp     r5, r11
        bne     bmr_ret
        ldi     r5, #BM_R_BASIC
        ret
bmr_setup:
        ldi     r5, #BM_R_SETUP
bmr_ret:
        ret

;----------------------------------------------------------------------------;
; bm_first -- r5 = the entry selected first: the first one of the CMOS
; default boot device's type (ROM BASIC for BASIC), else entry 0.
; Clobbers: r10-r13
;----------------------------------------------------------------------------;
bm_first:
        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r12, [r10]              ; boot entries
        ldi     r5, #0
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_BOOT_PREF]
        ldi     r10, #3
        cmp     r11, r10
        bne     bmf_fdd
        mov     r5, r12                 ; the ROM BASIC entry
        ret
bmf_fdd:
        ldi     r13, #BOOT_TYPE_FDD
        ldi     r10, #1
        cmp     r11, r10
        beq     bmf_scan
        ldi     r13, #BOOT_TYPE_ATA
        ldi     r10, #2
        cmp     r11, r10
        bne     bmf_ret
bmf_scan:
        cmp     r5, r12
        bge     bmf_none
        ldi     r10, #BOOT_ENT_SIZE
        mul     r10, r10, r5
        ldiu    r11, #BOOT_ENT_BASE
        add     r10, r10, r11
        ld.8    r11, [r10]
        cmp     r11, r13
        beq     bmf_ret
        add     r5, r5, #1
        bra     bmf_scan
bmf_none:
        ldi     r5, #0
bmf_ret:
        ret

;----------------------------------------------------------------------------;
; bm_select -- r5 = entry to select: the old and new rows redrawn
;----------------------------------------------------------------------------;
bm_select:
        push    r1
        push    r16
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r16, [r10]
        st.8    [r10], r5
        mov     r5, r16
        call    bm_draw_row
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r5, [r10]
        call    bm_draw_row
        pop     r16
        pop     r1
        ret

;============================================================================;
; Drawing
;============================================================================;

;----------------------------------------------------------------------------;
; bm_draw -- the whole screen
;----------------------------------------------------------------------------;
bm_draw:
        push    r1
        push    r16
        ldiu    r7, #s_bm_title
        call    gfx_frame
        ldi     r5, #BM_X
        ldi     r6, #PANEL_Y
        ldi     r7, #BM_W
        ldi     r8, #PANEL_H
        ldi     r9, #C_PANEL
        call    gfx_fill
        ldi     r16, #0
bmd_rows:
        ldiu    r10, #(SU_BASE + SU_CNT)
        ld.8    r11, [r10]
        cmp     r16, r11
        bge     bmd_footer
        mov     r5, r16
        call    bm_draw_row
        add     r16, r16, #1
        bra     bmd_rows
bmd_footer:
        ldi     r5, #BMB1_X
        ldi     r7, #BMB1_W
        ldiu    r6, #s_bm_btn_boot
        call    su_button
        ldi     r5, #BMB2_X
        ldi     r7, #BMB2_W
        ldiu    r6, #s_bm_btn_setup
        call    su_button
        ldi     r5, #BMB3_X
        ldi     r7, #BMB3_W
        ldiu    r6, #s_bm_btn_basic
        call    su_button
        ldi     r5, #416
        ldi     r6, #(BTN_Y + 5)
        ldiu    r7, #s_bm_hint
        ldi     r8, #C_DIM
        ldi     r9, #C_HEADER
        call    gfx_text
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bm_draw_row -- r5 = entry: badge, name and description (selected:
; highlighted)
;----------------------------------------------------------------------------;
bm_draw_row:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        mov     r16, r5
        ldi     r11, #BM_H
        mul     r17, r16, r11
        add     r17, r17, #BM_Y0        ; r17 = text y
        ldi     r18, #C_PANEL           ; r18 = row colour
        ldi     r19, #C_TEXT            ; r19 = name colour
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r11, [r10]
        cmp     r11, r16
        bne     bdr_bg
        ldi     r18, #C_ROW
        ldi     r19, #C_WHITE
bdr_bg:
        ldi     r5, #BM_X
        sub     r6, r17, #4
        ldi     r7, #BM_W
        ldi     r8, #BM_H
        mov     r9, r18
        call    gfx_fill
        ldi     r10, #C_ROW
        cmp     r18, r10
        bne     bdr_badge
        ldi     r5, #BM_X
        sub     r6, r17, #4
        ldi     r7, #3
        ldi     r8, #BM_H
        ldi     r9, #C_ACCENT
        call    gfx_fill
bdr_badge:
        ldi     r5, #BM_TAG_X
        sub     r6, r17, #2
        ldi     r7, #BM_TAG_W
        ldi     r8, #20
        ldi     r9, #C_BOX
        call    gfx_fill
        mov     r5, r16
        call    bm_entry                ; r5 = badge, r6 = description, r7 = name
        mov     r20, r6
        push    r7
        mov     r7, r5
        ldi     r5, #(BM_TAG_X + 8)
        mov     r6, r17
        ldi     r8, #C_ACCENT
        ldi     r9, #C_BOX
        call    gfx_text
        pop     r7
        ldi     r5, #BM_LBL_X
        mov     r6, r17
        mov     r8, r19
        mov     r9, r18
        call    gfx_text
        ldi     r5, #BM_DET_X
        mov     r6, r17
        mov     r7, r20
        ldi     r8, #C_DIM
        mov     r9, r18
        call    gfx_text
        pop     r20
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bm_entry -- r5 = entry -> r5 = badge, r6 = description, r7 = name (built
; in SU_NUM).  Clobbers: r10-r13
;----------------------------------------------------------------------------;
bm_entry:
        push    r1
        push    r16
        push    r17
        push    r18
        ldiu    r13, #(SU_BASE + SU_NUM)
        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r10, [r10]
        cmp     r5, r10
        beq     bme_basic
        add     r10, r10, #1
        cmp     r5, r10
        beq     bme_setup
        ldi     r11, #BOOT_ENT_SIZE
        mul     r11, r11, r5
        ldiu    r10, #BOOT_ENT_BASE
        add     r10, r10, r11
        ld.8    r16, [r10]              ; type
        ld.8    r17, [r10 + 1]          ; drive / ROM number
        ldi     r10, #BOOT_TYPE_FDD
        cmp     r16, r10
        beq     bme_fdd
        ldi     r10, #BOOT_TYPE_ROM
        cmp     r16, r10
        beq     bme_rom
        ; hard disk, MBR or GPT
        ldiu    r7, #s_bm_hdd
        call    su_strcpy
        mov     r5, r17
        call    su_fmt_dec
        ldiu    r5, #s_bm_tag_hdd
        ldiu    r6, #s_bm_d_mbr
        ldi     r10, #BOOT_TYPE_GPT
        cmp     r16, r10
        bne     bme_buf
        ldiu    r6, #s_bm_d_gpt
        bra     bme_buf
bme_fdd:
        ldiu    r7, #s_bm_fdd
        call    su_strcpy
        add     r11, r17, #'A'
        st.8    [r13], r11
        ldi     r11, #':'
        st.8    [r13 + 1], r11
        st.8    [r13 + 2], r0
        ldiu    r5, #s_bm_tag_fdd
        ldiu    r6, #s_bm_d_fdd
        bra     bme_buf
bme_rom:
        ldiu    r7, #s_bm_rom
        call    su_strcpy
        shr     r11, r17, #4
        call    bm_hexdig
        and     r11, r17, #0x0F
        call    bm_hexdig
        ldi     r11, #'h'
        st.8    [r13], r11
        st.8    [r13 + 1], r0
        ldiu    r5, #s_bm_tag_rom
        ldiu    r6, #s_bm_d_rom
        bra     bme_buf
bme_basic:
        ldiu    r5, #s_bm_tag_basic
        ldiu    r6, #s_bm_d_basic
        ldiu    r7, #s_bm_basic
        bra     bme_ret
bme_setup:
        ldiu    r5, #s_bm_tag_setup
        ldiu    r6, #s_bm_d_setup
        ldiu    r7, #s_bm_setup
        bra     bme_ret
bme_buf:
        ldiu    r7, #(SU_BASE + SU_NUM)
bme_ret:
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

; bm_hexdig -- hex digit r11 (0..15) at [r13]; r13 += 1
bm_hexdig:
        and     r11, r11, #0x0F
        ldi     r10, #10
        cmp     r11, r10
        blt     bhd_num
        add     r11, r11, #('A' - '0' - 10)
bhd_num:
        add     r11, r11, #'0'
        st.8    [r13], r11
        add     r13, r13, #1
        ret

;----------------------------------------------------------------------------;
; bm_draw_auto -- the countdown line for r5 seconds
; bm_clear_auto -- erase it
; Clobbers: r5-r13
;----------------------------------------------------------------------------;
bm_draw_auto:
        push    r1
        push    r16
        mov     r16, r5
        call    bm_clear_auto
        ldiu    r13, #(SU_BASE + SU_NUM)
        ldiu    r7, #s_bm_auto1
        call    su_strcpy
        mov     r5, r16
        call    su_fmt_dec
        ldiu    r7, #s_bm_auto2
        call    su_strcpy
        ldi     r5, #(BM_X + 16)
        ldi     r6, #BM_AUTO_Y
        ldiu    r7, #(SU_BASE + SU_NUM)
        ldi     r8, #C_ACCENT
        ldi     r9, #C_PANEL
        call    gfx_text
        pop     r16
        pop     r1
        ret

bm_clear_auto:
        push    r1
        ldi     r5, #BM_X
        ldi     r6, #(BM_AUTO_Y - 2)
        ldi     r7, #BM_W
        ldi     r8, #20
        ldi     r9, #C_PANEL
        call    gfx_fill
        pop     r1
        ret

;============================================================================;
; Strings
;============================================================================;
s_bm_title:     asciiz  "  Boot Menu"
s_bm_heading:   asciiz  "Select boot device"
s_bm_btn_boot:  asciiz  "Enter Boot"
s_bm_btn_setup: asciiz  "F2/Del Setup"
s_bm_btn_basic: asciiz  "Esc ROM BASIC"
s_bm_hint:      asciiz  "Click an entry to boot"
s_bm_auto1:     asciiz  "Booting the selected entry in "
s_bm_auto2:     asciiz  " s -- press any key to stop"

s_bm_tag_fdd:   asciiz  "FDD"
s_bm_tag_hdd:   asciiz  "HDD"
s_bm_tag_rom:   asciiz  "ROM"
s_bm_tag_basic: asciiz  "BAS"
s_bm_tag_setup: asciiz  "CFG"

s_bm_fdd:       asciiz  "Floppy drive "
s_bm_hdd:       asciiz  "Hard disk "
s_bm_rom:       asciiz  "Option ROM "
s_bm_basic:     asciiz  "ROM BASIC"
s_bm_setup:     asciiz  "Firmware Setup"

s_bm_d_fdd:     asciiz  "Boot sector"
s_bm_d_mbr:     asciiz  "MBR partition table"
s_bm_d_gpt:     asciiz  "GPT partition table"
s_bm_d_rom:     asciiz  "Boot entry of a ROM"
s_bm_d_basic:   asciiz  "Built-in interpreter"
s_bm_d_setup:   asciiz  "Change firmware settings"
