;----------------------------------------------------------------------------;
; setup.asm -- GLaBIOS Saffron Edition: Firmware Setup
;
; A graphical setup screen in the spirit of a UEFI firmware: 640x480 in
; 65536 colours (the VGA card's Saffron VESA mode 40h), the 8x16 VGA font
; read from plane 2, the PS/2 mouse (ps2.asm) and the keyboard.
;
; Tabs: Main (system information), x86 Card, Boot, Exit.  Settings are
; edited in CFG_EDIT; "Save" copies them to CFG_RAM, writes CMOS
; (cmos.asm) and programs the x86 card, then the caller resets the machine.
;
;   setup_main   run Setup.  Out: r5 = 0/1 left without saving, 2 saved
;                (the caller warm-boots so every setting takes effect)
;
; Keys: Up/Down item, Left/Right/Tab tab, Enter/Space/+/PgDn next value,
; -/PgUp previous value, F9 defaults, F10 save, Esc leave without saving.
; Mouse: left click selects, and on a value box (or an Exit item) changes or
; runs it; right click steps a value backwards.  The pointer works once the
; host captures the mouse (Yardland: the host key, Right Ctrl by default).
;----------------------------------------------------------------------------;

; ---- colours (RGB565) -------------------------------------------------------
C_BG            equ     0x0884      ; #0B1220
C_HEADER        equ     0x10C5      ; #111A2E
C_PANEL         equ     0x1107      ; #17223A
C_ROW           equ     0x21A9      ; #25344F
C_ACCENT        equ     0xF500      ; #F4A300 saffron
C_TEXT          equ     0xE75E      ; #E6EAF2
C_DIM           equ     0x8CB6      ; #8A97B0
C_BOX           equ     0x08A4      ; #0D1526
C_DARK          equ     0x0884      ; #0B1220
C_WHITE         equ     0xFFFF

; ---- layout -------------------------------------------------------------------
TAB_X0          equ     16
TAB_STEP        equ     120
TAB_W           equ     112
TAB_Y           equ     46
TAB_H           equ     28
ITEM_Y0         equ     96          ; text baseline of item 0 (row = y-4 .. y+19)
ITEM_H          equ     24
LIST_X          equ     16
LIST_W          equ     408
VAL_X           equ     252
VAL_W           equ     164
HELP_X          equ     432
HELP_W          equ     192
PANEL_Y         equ     82
PANEL_H         equ     340
FOOT_Y          equ     432
BTN_Y           equ     442
BTN_H           equ     26
B1_X            equ     16
B1_W            equ     144
B2_X            equ     172
B2_W            equ     160
B3_X            equ     344
B3_W            equ     104

; ---- Setup state (SU_BASE + ...) ----------------------------------------------
SU_TAB          equ     0           ; u8
SU_SEL          equ     1           ; u8
SU_CNT          equ     2           ; u8 items in the tab
SU_CUR_ON       equ     3           ; u8 pointer drawn
SU_PBTN         equ     4           ; u8 buttons at the last packet
SU_CX           equ     8           ; u32 pointer drawn at
SU_CY           equ     12          ; u32
SU_ITEMS        equ     16          ; u32 item table of the tab
SU_TMP          equ     24          ; 8 B digits
SU_NUM          equ     32          ; 32 B text buffer

; ---- item records (16 bytes) ----------------------------------------------------
IT_TYPE         equ     0           ; IT_INFO / IT_OPTION / IT_ACTION
IT_OFF          equ     1           ; option: byte in CFG_EDIT
IT_MASK         equ     2           ; option: 0 = byte holds a choice value; else a flag bit
IT_COUNT        equ     3           ; option: number of choices
IT_LABEL        equ     4           ; dl label
IT_ARG          equ     8           ; dl choices (8 B each: dl text, dl value) / info id / action id
IT_HELP         equ     12          ; dl help text
IT_INFO         equ     0
IT_OPTION       equ     1
IT_ACTION       equ     2

SU_R_EXIT       equ     1
SU_R_SAVE       equ     2

;============================================================================;
; setup_main
;============================================================================;
        align   5
setup_main:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        push    r21
        push    r22
        push    r23
        ; the working copy
        ldiu    r10, #CFG_RAM
        ldiu    r12, #CFG_EDIT
        ld.64   r11, [r10]
        st.64   [r12], r11
        ld.64   r11, [r10 + 8]
        st.64   [r12 + 8], r11
        ; mode 3 first (the card reloads the 8x16 font into plane 2), then
        ; 640x480x16 bpp
        add     r10, r14, #VGA_MODE_SEL
        ldi     r11, #VGA_MODE_CGA
        st.8    [r10], r11
        ldi     r11, #VGA_MODE_VESA
        st.8    [r10], r11
        ldiu    r10, #SU_BASE
        st.8    [r10 + SU_CUR_ON], r0
        st.8    [r10 + SU_PBTN], r0
        call    mouse_enable
        call    su_draw_frame
        ldi     r5, #0
        call    su_set_tab
        call    cur_show

su_loop:
        call    bios_ps2_poll           ; r5 = make code, 0 = none
        cmp     r5, r0
        beq     su_poll_mouse
        mov     r16, r5
        call    cur_hide
        mov     r5, r16
        call    su_key                  ; r5 = 0 stay, else leave
        mov     r16, r5
        call    cur_show
        cmp     r16, r0
        bne     su_leave
su_poll_mouse:
        ldiu    r10, #MS_EVT
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     su_loop
        st.8    [r10], r0
        ldiu    r10, #MS_X
        ld.32   r11, [r10]
        ldiu    r10, #(SU_BASE + SU_CX)
        ld.32   r12, [r10]
        cmp     r11, r12
        bne     su_moved
        ldiu    r10, #MS_Y
        ld.32   r11, [r10]
        ldiu    r10, #(SU_BASE + SU_CY)
        ld.32   r12, [r10]
        cmp     r11, r12
        beq     su_buttons
su_moved:
        call    cur_hide
        call    cur_show
su_buttons:
        ldiu    r10, #MS_BTN
        ld.8    r11, [r10]
        ldiu    r10, #(SU_BASE + SU_PBTN)
        ld.8    r12, [r10]
        st.8    [r10], r11
        or      r13, r11, r12
        xor     r13, r13, r12           ; r13 = buttons just pressed
        and     r10, r13, #1
        cmp     r10, r0
        beq     su_btn_right
        ldi     r17, #1
        bra     su_do_click
su_btn_right:
        and     r10, r13, #2
        cmp     r10, r0
        beq     su_loop
        ldi     r17, #-1
su_do_click:
        call    cur_hide
        ldiu    r10, #MS_X
        ld.32   r5, [r10]
        ldiu    r10, #MS_Y
        ld.32   r6, [r10]
        mov     r7, r17
        call    su_click                ; r5 = 0 stay, else leave
        mov     r16, r5
        call    cur_show
        cmp     r16, r0
        bne     su_leave
        bra     su_loop

su_leave:
        call    cur_hide
        call    mouse_disable
        ldi     r10, #SU_R_SAVE
        cmp     r16, r10
        bne     su_nosave
        ldiu    r10, #CFG_EDIT
        ldiu    r12, #CFG_RAM
        ld.64   r11, [r10]
        st.64   [r12], r11
        ld.64   r11, [r10 + 8]
        st.64   [r12 + 8], r11
        call    cfg_save
        call    cfg_apply_card
su_nosave:
        call    bios_vid_init           ; back to 80x25 text
        ldi     r7, #0x07
        call    bios_vid_cls
        mov     r5, r16
        pop     r23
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
; su_key -- r5 = make code.  Out: r5 = 0 stay, SU_R_EXIT, SU_R_SAVE
;----------------------------------------------------------------------------;
su_key:
        push    r1
        push    r16
        mov     r16, r5
        ldi     r10, #0x48              ; Up
        cmp     r16, r10
        beq     suk_up
        ldi     r10, #0x50              ; Down
        cmp     r16, r10
        beq     suk_down
        ldi     r10, #0x4B              ; Left
        cmp     r16, r10
        beq     suk_left
        ldi     r10, #0x4D              ; Right
        cmp     r16, r10
        beq     suk_right
        ldi     r10, #0x0F              ; Tab
        cmp     r16, r10
        beq     suk_right
        ldi     r10, #0x1C              ; Enter
        cmp     r16, r10
        beq     suk_inc
        ldi     r10, #0x39              ; Space
        cmp     r16, r10
        beq     suk_inc
        ldi     r10, #0x4E              ; keypad +
        cmp     r16, r10
        beq     suk_inc
        ldi     r10, #0x0D              ; = / +
        cmp     r16, r10
        beq     suk_inc
        ldi     r10, #0x51              ; PgDn
        cmp     r16, r10
        beq     suk_inc
        ldi     r10, #0x4A              ; keypad -
        cmp     r16, r10
        beq     suk_dec
        ldi     r10, #0x0C              ; -
        cmp     r16, r10
        beq     suk_dec
        ldi     r10, #0x49              ; PgUp
        cmp     r16, r10
        beq     suk_dec
        ldi     r10, #0x43              ; F9
        cmp     r16, r10
        beq     suk_defaults
        ldi     r10, #0x44              ; F10
        cmp     r16, r10
        beq     suk_save
        ldi     r10, #0x01              ; Esc
        cmp     r16, r10
        beq     suk_exit
        ldi     r10, #0x47              ; Home
        cmp     r16, r10
        beq     suk_home
        ldi     r10, #0x4F              ; End
        cmp     r16, r10
        beq     suk_end
        bra     suk_none
suk_up:
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r5, [r10]
        cmp     r5, r0
        beq     suk_none
        sub     r5, r5, #1
        call    su_select
        bra     suk_none
suk_down:
        ldiu    r10, #SU_BASE
        ld.8    r5, [r10 + SU_SEL]
        ld.8    r11, [r10 + SU_CNT]
        add     r5, r5, #1
        cmp     r5, r11
        bge     suk_none
        call    su_select
        bra     suk_none
suk_home:
        ldi     r5, #0
        call    su_select
        bra     suk_none
suk_end:
        ldiu    r10, #(SU_BASE + SU_CNT)
        ld.8    r5, [r10]
        sub     r5, r5, #1
        call    su_select
        bra     suk_none
suk_left:
        ldiu    r10, #(SU_BASE + SU_TAB)
        ld.8    r5, [r10]
        add     r5, r5, #3
        call    su_set_tab
        bra     suk_none
suk_right:
        ldiu    r10, #(SU_BASE + SU_TAB)
        ld.8    r5, [r10]
        add     r5, r5, #1
        call    su_set_tab
        bra     suk_none
suk_inc:
        ldi     r7, #1
        call    su_activate
        bra     suk_ret
suk_dec:
        ldi     r7, #-1
        call    su_activate
        bra     suk_ret
suk_defaults:
        call    su_defaults
        bra     suk_none
suk_save:
        ldi     r5, #SU_R_SAVE
        bra     suk_ret
suk_exit:
        ldi     r5, #SU_R_EXIT
        bra     suk_ret
suk_none:
        ldi     r5, #0
suk_ret:
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_click -- r5 = x, r6 = y, r7 = +1 left / -1 right button.
; Out: r5 = 0 stay, SU_R_EXIT, SU_R_SAVE
;----------------------------------------------------------------------------;
su_click:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        mov     r16, r5
        mov     r17, r6
        mov     r18, r7
        ; tab bar
        ldi     r10, #TAB_Y
        cmp     r17, r10
        blt     suc_items
        ldi     r10, #(TAB_Y + TAB_H)
        cmp     r17, r10
        bge     suc_items
        sub     r10, r16, #TAB_X0
        cmp     r10, r0
        blt     suc_none
        ldi     r11, #TAB_STEP
        divu    r12, r10, r11
        modu    r13, r10, r11
        ldi     r11, #4
        cmp     r12, r11
        bge     suc_none
        ldi     r11, #TAB_W
        cmp     r13, r11
        bge     suc_none
        mov     r5, r12
        call    su_set_tab
        bra     suc_none
suc_items:
        ldi     r10, #(ITEM_Y0 - 4)
        cmp     r17, r10
        blt     suc_footer
        sub     r10, r17, #(ITEM_Y0 - 4)
        ldi     r11, #ITEM_H
        divu    r19, r10, r11
        ldiu    r10, #(SU_BASE + SU_CNT)
        ld.8    r11, [r10]
        cmp     r19, r11
        bge     suc_footer
        ldi     r10, #LIST_X
        cmp     r16, r10
        blt     suc_none
        ldi     r10, #(LIST_X + LIST_W)
        cmp     r16, r10
        bge     suc_none
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r11, [r10]
        cmp     r11, r19
        beq     suc_same
        mov     r5, r19
        call    su_select
suc_same:
        call    su_cur_item
        ld.8    r11, [r5 + IT_TYPE]
        ldi     r10, #IT_ACTION
        cmp     r11, r10
        beq     suc_act
        ldi     r10, #IT_OPTION
        cmp     r11, r10
        bne     suc_none
        ldi     r10, #VAL_X
        cmp     r16, r10
        blt     suc_none
suc_act:
        mov     r7, r18
        call    su_activate
        bra     suc_ret
suc_footer:
        ldi     r10, #BTN_Y
        cmp     r17, r10
        blt     suc_none
        ldi     r10, #(BTN_Y + BTN_H)
        cmp     r17, r10
        bge     suc_none
        ldi     r10, #B1_X
        cmp     r16, r10
        blt     suc_none
        ldi     r10, #(B1_X + B1_W)
        cmp     r16, r10
        bge     suc_b2
        ldi     r5, #SU_R_SAVE
        bra     suc_ret
suc_b2:
        ldi     r10, #B2_X
        cmp     r16, r10
        blt     suc_none
        ldi     r10, #(B2_X + B2_W)
        cmp     r16, r10
        bge     suc_b3
        ldi     r5, #SU_R_EXIT
        bra     suc_ret
suc_b3:
        ldi     r10, #B3_X
        cmp     r16, r10
        blt     suc_none
        ldi     r10, #(B3_X + B3_W)
        cmp     r16, r10
        bge     suc_none
        call    su_defaults
suc_none:
        ldi     r5, #0
suc_ret:
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_activate -- the selected item: an option steps by r7 (+1/-1), an action
; runs.  Out: r5 = 0 stay, SU_R_EXIT, SU_R_SAVE
;----------------------------------------------------------------------------;
su_activate:
        push    r1
        push    r16
        mov     r16, r7
        call    su_cur_item
        ld.8    r11, [r5 + IT_TYPE]
        ldi     r10, #IT_OPTION
        cmp     r11, r10
        beq     sua_option
        ldi     r10, #IT_ACTION
        cmp     r11, r10
        bne     sua_none
        ld.32   r11, [r5 + IT_ARG]      ; action id
        cmp     r11, r0
        beq     sua_save
        ldi     r10, #1
        cmp     r11, r10
        beq     sua_exit
        call    su_defaults
        bra     sua_none
sua_save:
        ldi     r5, #SU_R_SAVE
        bra     sua_ret
sua_exit:
        ldi     r5, #SU_R_EXIT
        bra     sua_ret
sua_option:
        mov     r7, r16
        call    su_opt_change
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r5, [r10]
        call    su_draw_item
sua_none:
        ldi     r5, #0
sua_ret:
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_defaults -- factory settings into the working copy, redrawn
;----------------------------------------------------------------------------;
su_defaults:
        push    r1
        ldiu    r10, #CFG_EDIT
        call    cfg_defaults_at
        call    su_draw_content
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_cur_item -- r5 = record of the selected item.  Clobbers: r10, r11
;----------------------------------------------------------------------------;
su_cur_item:
        ldiu    r10, #SU_BASE
        ld.32   r5, [r10 + SU_ITEMS]
        ld.8    r11, [r10 + SU_SEL]
        shl     r11, r11, #4
        add     r5, r5, r11
        ret

;----------------------------------------------------------------------------;
; su_opt_index -- r5 = option record -> r5 = index of its current choice
; (0 when the stored value is in no choice).  Clobbers: r6, r10-r13
;----------------------------------------------------------------------------;
su_opt_index:
        ld.8    r10, [r5 + IT_OFF]
        ldiu    r11, #CFG_EDIT
        add     r10, r10, r11
        ld.8    r11, [r10]              ; the setting byte
        ld.8    r12, [r5 + IT_MASK]
        cmp     r12, r0
        beq     soi_value
        and     r11, r11, r12
        cmp     r11, r0
        beq     soi_zero
        ldi     r5, #1
        ret
soi_zero:
        ldi     r5, #0
        ret
soi_value:
        ld.32   r10, [r5 + IT_ARG]
        ld.8    r12, [r5 + IT_COUNT]
        ldi     r13, #0
soi_loop:
        cmp     r13, r12
        bge     soi_zero
        ld.32   r6, [r10 + 4]
        cmp     r6, r11
        beq     soi_found
        add     r10, r10, #8
        add     r13, r13, #1
        bra     soi_loop
soi_found:
        mov     r5, r13
        ret

;----------------------------------------------------------------------------;
; su_opt_change -- r5 = option record, r7 = +1/-1: next/previous choice
; (wrapping).  Clobbers: r5, r6, r10-r13
;----------------------------------------------------------------------------;
su_opt_change:
        push    r1
        push    r16
        push    r17
        mov     r16, r5
        mov     r17, r7
        call    su_opt_index
        add     r5, r5, r17
        ld.8    r12, [r16 + IT_COUNT]
        cmp     r5, r0
        bge     soc_nonneg
        sub     r5, r12, #1
soc_nonneg:
        cmp     r5, r12
        blt     soc_ok
        ldi     r5, #0
soc_ok:
        ld.8    r10, [r16 + IT_OFF]
        ldiu    r11, #CFG_EDIT
        add     r10, r10, r11
        ld.8    r12, [r16 + IT_MASK]
        cmp     r12, r0
        beq     soc_value
        ld.8    r11, [r10]
        or      r11, r11, r12
        xor     r11, r11, r12           ; flag clear
        cmp     r5, r0
        beq     soc_store
        or      r11, r11, r12           ; flag set
soc_store:
        st.8    [r10], r11
        bra     soc_done
soc_value:
        ld.32   r11, [r16 + IT_ARG]
        shl     r5, r5, #3
        add     r11, r11, r5
        ld.32   r11, [r11 + 4]
        st.8    [r10], r11
soc_done:
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_select -- r5 = item to select: old and new rows and the help redrawn
;----------------------------------------------------------------------------;
su_select:
        push    r1
        push    r16
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r16, [r10]
        st.8    [r10], r5
        mov     r5, r16
        call    su_draw_item
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r5, [r10]
        call    su_draw_item
        call    su_draw_help
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_set_tab -- r5 = tab (mod 4): its items, first one selected, drawn
;----------------------------------------------------------------------------;
su_set_tab:
        push    r1
        and     r5, r5, #3
        ldiu    r10, #SU_BASE
        st.8    [r10 + SU_TAB], r5
        st.8    [r10 + SU_SEL], r0
        ldiu    r11, #su_tabs
        ldi     r12, #12
        mul     r12, r5, r12
        add     r11, r11, r12
        ld.32   r12, [r11 + 4]
        st.32   [r10 + SU_ITEMS], r12
        ld.32   r12, [r11 + 8]
        st.8    [r10 + SU_CNT], r12
        call    su_draw_tabs
        call    su_draw_content
        pop     r1
        ret

;============================================================================;
; Drawing
;============================================================================;

;----------------------------------------------------------------------------;
; su_draw_frame -- background, title bar, footer with buttons
;----------------------------------------------------------------------------;
su_draw_frame:
        push    r1
        ldiu    r7, #s_su_title
        call    gfx_frame
        ldi     r5, #B1_X
        ldi     r7, #B1_W
        ldiu    r6, #s_btn_save
        call    su_button
        ldi     r5, #B2_X
        ldi     r7, #B2_W
        ldiu    r6, #s_btn_exit
        call    su_button
        ldi     r5, #B3_X
        ldi     r7, #B3_W
        ldiu    r6, #s_btn_defaults
        call    su_button
        ldi     r5, #464
        ldi     r6, #(BTN_Y + 5)
        ldiu    r7, #s_su_hint
        ldi     r8, #C_DIM
        ldi     r9, #C_HEADER
        call    gfx_text
        pop     r1
        ret

;----------------------------------------------------------------------------;
; gfx_frame -- the screen shared with the boot menu (bootmenu.asm):
; background, title bar ("SAFFRON" + title r7 + version), empty footer.
; Clobbers: r5-r13
;----------------------------------------------------------------------------;
gfx_frame:
        push    r1
        push    r16
        mov     r16, r7
        ldi     r5, #0
        ldi     r6, #0
        ldi     r7, #640
        ldi     r8, #480
        ldi     r9, #C_BG
        call    gfx_fill
        ; title bar
        ldi     r5, #0
        ldi     r6, #0
        ldi     r7, #640
        ldi     r8, #40
        ldi     r9, #C_HEADER
        call    gfx_fill
        ldi     r5, #0
        ldi     r6, #40
        ldi     r7, #640
        ldi     r8, #2
        ldi     r9, #C_ACCENT
        call    gfx_fill
        ldi     r5, #16
        ldi     r6, #12
        ldiu    r7, #s_su_brand
        ldi     r8, #C_ACCENT
        ldi     r9, #C_HEADER
        call    gfx_text
        mov     r7, r16
        ldi     r8, #C_TEXT
        call    gfx_text
        ldi     r5, #496
        ldiu    r7, #s_su_version
        ldi     r8, #C_DIM
        call    gfx_text
        ; footer
        ldi     r5, #0
        ldi     r6, #FOOT_Y
        ldi     r7, #640
        ldi     r8, #(480 - FOOT_Y)
        ldi     r9, #C_HEADER
        call    gfx_fill
        ldi     r5, #0
        ldi     r6, #FOOT_Y
        ldi     r7, #640
        ldi     r8, #1
        ldi     r9, #C_ROW
        call    gfx_fill
        pop     r16
        pop     r1
        ret

; su_button -- r5 = x, r7 = width, r6 = label
su_button:
        push    r1
        push    r16
        push    r17
        mov     r16, r5
        mov     r17, r6
        ldi     r6, #BTN_Y
        ldi     r8, #BTN_H
        ldi     r9, #C_ACCENT
        call    gfx_fill
        add     r5, r16, #8
        ldi     r6, #(BTN_Y + 5)
        mov     r7, r17
        ldi     r8, #C_DARK
        ldi     r9, #C_ACCENT
        call    gfx_text
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_draw_tabs -- the tab bar, the current tab highlighted
;----------------------------------------------------------------------------;
su_draw_tabs:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        ldi     r5, #0
        ldi     r6, #(TAB_Y - 4)
        ldi     r7, #640
        ldi     r8, #(TAB_H + 6)
        ldi     r9, #C_BG
        call    gfx_fill
        ldi     r16, #0
sdt_loop:
        ldi     r10, #TAB_STEP
        mul     r17, r16, r10
        add     r17, r17, #TAB_X0       ; x
        ldi     r18, #C_DIM             ; text colour
        ldi     r19, #C_BG              ; text background
        ldiu    r10, #(SU_BASE + SU_TAB)
        ld.8    r11, [r10]
        cmp     r11, r16
        bne     sdt_text
        mov     r5, r17
        ldi     r6, #TAB_Y
        ldi     r7, #TAB_W
        ldi     r8, #TAB_H
        ldi     r9, #C_PANEL
        call    gfx_fill
        mov     r5, r17
        ldi     r6, #(TAB_Y + TAB_H - 3)
        ldi     r7, #TAB_W
        ldi     r8, #3
        ldi     r9, #C_ACCENT
        call    gfx_fill
        ldi     r18, #C_WHITE
        ldi     r19, #C_PANEL
sdt_text:
        ldiu    r10, #su_tabs
        ldi     r11, #12
        mul     r11, r16, r11
        add     r10, r10, r11
        ld.32   r7, [r10]
        call    str_len                 ; r10 = length
        shl     r10, r10, #3
        ldi     r11, #TAB_W
        sub     r11, r11, r10
        shr     r11, r11, #1
        add     r5, r17, r11
        ldi     r6, #(TAB_Y + 6)
        mov     r8, r18
        mov     r9, r19
        call    gfx_text
        add     r16, r16, #1
        ldi     r10, #4
        cmp     r16, r10
        blt     sdt_loop
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_draw_content -- the item list and the help panel
;----------------------------------------------------------------------------;
su_draw_content:
        push    r1
        push    r16
        ldi     r5, #LIST_X
        ldi     r6, #PANEL_Y
        ldi     r7, #LIST_W
        ldi     r8, #PANEL_H
        ldi     r9, #C_PANEL
        call    gfx_fill
        ldi     r16, #0
sdc_loop:
        ldiu    r10, #(SU_BASE + SU_CNT)
        ld.8    r11, [r10]
        cmp     r16, r11
        bge     sdc_help
        mov     r5, r16
        call    su_draw_item
        add     r16, r16, #1
        bra     sdc_loop
sdc_help:
        call    su_draw_help
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_draw_help -- help text of the selected item
;----------------------------------------------------------------------------;
su_draw_help:
        push    r1
        ldi     r5, #HELP_X
        ldi     r6, #PANEL_Y
        ldi     r7, #HELP_W
        ldi     r8, #PANEL_H
        ldi     r9, #C_PANEL
        call    gfx_fill
        ldi     r5, #(HELP_X + 12)
        ldi     r6, #(PANEL_Y + 10)
        ldiu    r7, #s_help_title
        ldi     r8, #C_ACCENT
        ldi     r9, #C_PANEL
        call    gfx_text
        ldi     r5, #(HELP_X + 12)
        ldi     r6, #(PANEL_Y + 32)
        ldi     r7, #(HELP_W - 24)
        ldi     r8, #1
        ldi     r9, #C_ROW
        call    gfx_fill
        call    su_cur_item
        ld.32   r7, [r5 + IT_HELP]
        ldi     r5, #(HELP_X + 12)
        ldi     r6, #(PANEL_Y + 42)
        ldi     r8, #C_TEXT
        ldi     r9, #C_PANEL
        call    gfx_text
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_draw_item -- r5 = item index: its row (selected: highlighted)
;----------------------------------------------------------------------------;
su_draw_item:
        push    r1
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        mov     r16, r5
        ldiu    r10, #(SU_BASE + SU_ITEMS)
        ld.32   r17, [r10]
        shl     r11, r16, #4
        add     r17, r17, r11           ; r17 = record
        ldi     r11, #ITEM_H
        mul     r18, r16, r11
        add     r18, r18, #ITEM_Y0      ; r18 = text y
        ldiu    r10, #(SU_BASE + SU_SEL)
        ld.8    r19, [r10]
        ldi     r20, #C_PANEL           ; r20 = row colour
        cmp     r19, r16
        bne     sdi_bg
        ldi     r20, #C_ROW
sdi_bg:
        ldi     r5, #LIST_X
        sub     r6, r18, #4
        ldi     r7, #LIST_W
        ldi     r8, #ITEM_H
        mov     r9, r20
        call    gfx_fill
        cmp     r19, r16
        bne     sdi_label
        ldi     r5, #LIST_X
        sub     r6, r18, #4
        ldi     r7, #3
        ldi     r8, #ITEM_H
        ldi     r9, #C_ACCENT
        call    gfx_fill
sdi_label:
        ld.8    r11, [r17 + IT_TYPE]
        ldi     r8, #C_TEXT
        ldi     r10, #IT_ACTION
        cmp     r11, r10
        bne     sdi_lbl_col
        ldi     r8, #C_ACCENT
sdi_lbl_col:
        ldi     r5, #(LIST_X + 14)
        mov     r6, r18
        ld.32   r7, [r17 + IT_LABEL]
        mov     r9, r20
        call    gfx_text
        ld.8    r11, [r17 + IT_TYPE]
        ldi     r10, #IT_OPTION
        cmp     r11, r10
        beq     sdi_option
        ldi     r10, #IT_INFO
        cmp     r11, r10
        bne     sdi_done
        ; information: text from su_info
        ld.32   r6, [r17 + IT_ARG]
        call    su_info                 ; r7 = text
        ldi     r5, #VAL_X
        mov     r6, r18
        ldi     r8, #C_DIM
        mov     r9, r20
        call    gfx_text
        bra     sdi_done
sdi_option:
        ldi     r5, #VAL_X
        sub     r6, r18, #2
        ldi     r7, #VAL_W
        ldi     r8, #20
        ldi     r9, #C_BOX
        call    gfx_fill
        ldi     r5, #(VAL_X + 6)
        mov     r6, r18
        ldi     r7, #'<'
        ldi     r8, #C_ACCENT
        ldi     r9, #C_BOX
        call    gfx_char
        ldi     r5, #(VAL_X + VAL_W - 14)
        ldi     r7, #'>'
        call    gfx_char
        mov     r5, r17
        call    su_opt_index
        ld.8    r10, [r17 + IT_MASK]
        cmp     r10, r0
        beq     sdi_choice
        ldiu    r10, #ch_flag           ; flags: Disabled / Enabled
        bra     sdi_choice_tbl
sdi_choice:
        ld.32   r10, [r17 + IT_ARG]
sdi_choice_tbl:
        shl     r5, r5, #3
        add     r10, r10, r5
        ld.32   r7, [r10]
        ldi     r5, #(VAL_X + 22)
        mov     r6, r18
        ldi     r8, #C_TEXT
        ldi     r9, #C_BOX
        call    gfx_text
sdi_done:
        pop     r20
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r1
        ret

;----------------------------------------------------------------------------;
; su_info -- r6 = information id -> r7 = text (static, or built in SU_NUM)
;   0 firmware   1 date/time   2 Saffron RAM   3 x86 card   4 video
; Clobbers: r5, r6, r10-r13
;----------------------------------------------------------------------------;
su_info:
        push    r1
        ldiu    r13, #(SU_BASE + SU_NUM)
        cmp     r6, r0
        bne     sui_1
        ldiu    r7, #s_su_version
        bra     sui_ret
sui_1:
        ldi     r10, #1
        cmp     r6, r10
        bne     sui_2
        ldi     r5, #0x32               ; century
        call    cmos_rd
        call    su_bcd2
        ldi     r5, #0x09               ; year
        call    cmos_rd
        call    su_bcd2
        ldi     r11, #'-'
        st.8    [r13], r11
        add     r13, r13, #1
        ldi     r5, #0x08               ; month
        call    cmos_rd
        call    su_bcd2
        ldi     r11, #'-'
        st.8    [r13], r11
        add     r13, r13, #1
        ldi     r5, #0x07               ; day
        call    cmos_rd
        call    su_bcd2
        ldi     r11, #' '
        st.8    [r13], r11
        st.8    [r13 + 1], r11
        add     r13, r13, #2
        ldi     r5, #0x04               ; hours
        call    cmos_rd
        call    su_bcd2
        ldi     r11, #':'
        st.8    [r13], r11
        add     r13, r13, #1
        ldi     r5, #0x02               ; minutes
        call    cmos_rd
        call    su_bcd2
        st.8    [r13], r0
        bra     sui_buf
sui_2:
        ldi     r10, #2
        cmp     r6, r10
        bne     sui_3
        ldiu    r10, #POST_HIRAM_MB
        ld.16   r5, [r10]
        add     r5, r5, #1              ; + the first MiB
        call    su_fmt_dec
        ldiu    r7, #s_mib
        call    su_strcpy
        bra     sui_buf
sui_3:
        ldi     r10, #3
        cmp     r6, r10
        bne     sui_4
        ldiu    r10, #CARD_INFO
        ld.32   r11, [r10]
        ldiu    r7, #s_card_none
        cmp     r11, r0
        beq     sui_ret
        ldiu    r7, #s_card_nokvm
        and     r11, r11, #1
        cmp     r11, r0
        beq     sui_ret
        ldiu    r7, #s_card_kvm
        bra     sui_ret
sui_4:
        ldiu    r7, #s_video_norom
        add     r10, r14, #VGA_EXT_CTL
        ld.8    r11, [r10]
        and     r11, r11, #1
        cmp     r11, r0
        beq     sui_ret
        ldiu    r7, #s_video_rom
        bra     sui_ret
sui_buf:
        ldiu    r7, #(SU_BASE + SU_NUM)
sui_ret:
        pop     r1
        ret

; su_bcd2 -- two digits of BCD byte r5 at [r13]; r13 += 2.  Clobbers: r11
su_bcd2:
        shr     r11, r5, #4
        and     r11, r11, #0x0F
        add     r11, r11, #'0'
        st.8    [r13], r11
        and     r11, r5, #0x0F
        add     r11, r11, #'0'
        st.8    [r13 + 1], r11
        add     r13, r13, #2
        ret

; su_fmt_dec -- decimal r5 at [r13], NUL-terminated; r13 -> the NUL.
; Clobbers: r5, r6, r10-r12
su_fmt_dec:
        ldiu    r12, #(SU_BASE + SU_TMP)
        mov     r10, r12
sfd_digit:
        ldi     r11, #10
        modu    r6, r5, r11
        divu    r5, r5, r11
        add     r6, r6, #'0'
        st.8    [r12], r6
        add     r12, r12, #1
        cmp     r5, r0
        bne     sfd_digit
sfd_copy:
        sub     r12, r12, #1
        ld.8    r6, [r12]
        st.8    [r13], r6
        add     r13, r13, #1
        cmp     r12, r10
        bne     sfd_copy
        st.8    [r13], r0
        ret

; su_strcpy -- string r7 to [r13]; r13 -> the NUL.  Clobbers: r7, r11
su_strcpy:
        ld.8    r11, [r7]
        st.8    [r13], r11
        cmp     r11, r0
        beq     ssc_done
        add     r7, r7, #1
        add     r13, r13, #1
        bra     su_strcpy
ssc_done:
        ret

; str_len -- r7 = string -> r10 = length.  Clobbers: r11, r12
str_len:
        mov     r12, r7
        ldi     r10, #0
sln_loop:
        ld.8    r11, [r12]
        cmp     r11, r0
        beq     sln_done
        add     r10, r10, #1
        add     r12, r12, #1
        bra     sln_loop
sln_done:
        ret

;============================================================================;
; Graphics primitives: 640x480x16 bpp at VESA_FB (stride 1280)
;============================================================================;

;----------------------------------------------------------------------------;
; gfx_fill -- rectangle r5 = x, r6 = y, r7 = w, r8 = h, colour r9, with the
; card's blitter.  Clobbers: r10, r11
;----------------------------------------------------------------------------;
gfx_fill:
        ldi     r10, #VESA_STRIDE
        mul     r10, r6, r10
        shl     r11, r5, #1
        add     r10, r10, r11
        add     r11, r14, #BLIT_DST
        st.64   [r11], r10
        add     r11, r14, #BLIT_W
        st.64   [r11], r7
        add     r11, r14, #BLIT_H
        st.64   [r11], r8
        add     r11, r14, #BLIT_FILL
        st.64   [r11], r9
        add     r11, r14, #BLIT_CMD
        ldi     r10, #1
        st.64   [r11], r10
        fence
        ret

;----------------------------------------------------------------------------;
; gfx_char -- glyph r7 at r5 = x, r6 = y; colour r8 on r9.
; Clobbers: r10-r13
;----------------------------------------------------------------------------;
gfx_char:
        push    r15
        push    r16
        push    r17
        ldi     r10, #VESA_STRIDE
        mul     r10, r6, r10
        shl     r11, r5, #1
        add     r10, r10, r11
        ldiu    r11, #0
        ldiuh   r11, #(VESA_FB >> 24)
        add     r10, r10, r11           ; r10 = first pixel
        and     r11, r7, #0xFF
        shl     r11, r11, #5
        ldiu    r12, #VGA_FONT16
        add     r11, r11, r12           ; r11 = glyph rows
        ldi     r12, #16
gch_row:
        ld.8    r13, [r11]
        mov     r16, r10
        ldi     r15, #8
gch_px:
        and     r17, r13, #0x80
        cmp     r17, r0
        beq     gch_bg
        st.16   [r16], r8
        bra     gch_next
gch_bg:
        st.16   [r16], r9
gch_next:
        add     r16, r16, #2
        shl     r13, r13, #1
        sub     r15, r15, #1
        cmp     r15, r0
        bne     gch_px
        add     r10, r10, #VESA_STRIDE
        add     r11, r11, #1
        sub     r12, r12, #1
        cmp     r12, r0
        bne     gch_row
        pop     r17
        pop     r16
        pop     r15
        ret

;----------------------------------------------------------------------------;
; gfx_text -- string r7 at r5 = x, r6 = y, colour r8 on r9; a LF (0Ah)
; starts a new line 18 px down.  Out: r5 = x after the last character.
; Clobbers: r7, r10-r13
;----------------------------------------------------------------------------;
gfx_text:
        push    r1
        push    r18
        push    r19
        mov     r18, r7
        mov     r19, r5
gtx_loop:
        ld.8    r7, [r18]
        cmp     r7, r0
        beq     gtx_done
        ldi     r10, #0x0A
        cmp     r7, r10
        bne     gtx_char
        mov     r5, r19
        add     r6, r6, #18
        bra     gtx_next
gtx_char:
        call    gfx_char
        add     r5, r5, #8
gtx_next:
        add     r18, r18, #1
        bra     gtx_loop
gtx_done:
        pop     r19
        pop     r18
        pop     r1
        ret

;----------------------------------------------------------------------------;
; cur_show -- draw the pointer at MS_X/MS_Y, saving the pixels under it
; cur_hide -- put them back
; Clobbers: r10-r13
;----------------------------------------------------------------------------;
cur_show:
        push    r15
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        ldiu    r10, #MS_X
        ld.32   r15, [r10]
        ldiu    r10, #MS_Y
        ld.32   r16, [r10]
        ldiu    r10, #SU_BASE
        st.32   [r10 + SU_CX], r15
        st.32   [r10 + SU_CY], r16
        ldi     r17, #0                 ; row
csh_row:
        add     r18, r16, r17
        ldi     r10, #480
        cmp     r18, r10
        bge     csh_done
        ldi     r10, #VESA_STRIDE
        mul     r19, r18, r10
        shl     r10, r15, #1
        add     r19, r19, r10
        ldiu    r10, #0
        ldiuh   r10, #(VESA_FB >> 24)
        add     r19, r19, r10           ; r19 = pixel (x, y + row)
        shl     r11, r17, #1
        ldiu    r10, #cur_black
        add     r10, r10, r11
        ld.8    r12, [r10]
        shl     r12, r12, #8
        ld.8    r13, [r10 + 1]
        or      r12, r12, r13           ; r12 = outline mask (bit 15 = left)
        ldiu    r10, #cur_white
        add     r10, r10, r11
        ld.8    r13, [r10]
        shl     r13, r13, #8
        ld.8    r11, [r10 + 1]
        or      r13, r13, r11           ; r13 = fill mask
        ldiu    r20, #SU_SAVE
        shl     r11, r17, #5
        add     r20, r20, r11           ; save slot of this row
        ldi     r18, #0                 ; column
csh_col:
        add     r10, r15, r18
        ldi     r11, #640
        cmp     r10, r11
        bge     csh_next_row
        ld.16   r11, [r19]
        st.16   [r20], r11
        ldiu    r11, #0x8000
        and     r10, r12, r11
        cmp     r10, r0
        beq     csh_fill
        st.16   [r19], r0               ; outline: black
        bra     csh_adv
csh_fill:
        and     r10, r13, r11
        cmp     r10, r0
        beq     csh_adv
        ldiu    r10, #C_WHITE
        st.16   [r19], r10
csh_adv:
        shl     r12, r12, #1
        shl     r13, r13, #1
        add     r19, r19, #2
        add     r20, r20, #2
        add     r18, r18, #1
        ldi     r10, #16
        cmp     r18, r10
        blt     csh_col
csh_next_row:
        add     r17, r17, #1
        ldi     r10, #16
        cmp     r17, r10
        blt     csh_row
csh_done:
        ldiu    r10, #SU_BASE
        ldi     r11, #1
        st.8    [r10 + SU_CUR_ON], r11
        pop     r20
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r15
        ret

cur_hide:
        ldiu    r10, #SU_BASE
        ld.8    r11, [r10 + SU_CUR_ON]
        cmp     r11, r0
        beq     chd_ret
        st.8    [r10 + SU_CUR_ON], r0
        push    r15
        push    r16
        push    r17
        push    r18
        push    r19
        push    r20
        ld.32   r15, [r10 + SU_CX]
        ld.32   r16, [r10 + SU_CY]
        ldi     r17, #0
chd_row:
        add     r18, r16, r17
        ldi     r10, #480
        cmp     r18, r10
        bge     chd_done
        ldi     r10, #VESA_STRIDE
        mul     r19, r18, r10
        shl     r10, r15, #1
        add     r19, r19, r10
        ldiu    r10, #0
        ldiuh   r10, #(VESA_FB >> 24)
        add     r19, r19, r10
        ldiu    r20, #SU_SAVE
        shl     r11, r17, #5
        add     r20, r20, r11
        ldi     r18, #0
chd_col:
        add     r10, r15, r18
        ldi     r11, #640
        cmp     r10, r11
        bge     chd_next_row
        ld.16   r11, [r20]
        st.16   [r19], r11
        add     r19, r19, #2
        add     r20, r20, #2
        add     r18, r18, #1
        ldi     r10, #16
        cmp     r18, r10
        blt     chd_col
chd_next_row:
        add     r17, r17, #1
        ldi     r10, #16
        cmp     r17, r10
        blt     chd_row
chd_done:
        pop     r20
        pop     r19
        pop     r18
        pop     r17
        pop     r16
        pop     r15
chd_ret:
        ret

;============================================================================;
; Data
;============================================================================;
cur_black:
        db      0x80,0x00, 0xC0,0x00, 0xA0,0x00, 0x90,0x00
        db      0x88,0x00, 0x84,0x00, 0x82,0x00, 0x81,0x00
        db      0x80,0x80, 0x80,0x40, 0x83,0xE0, 0x92,0x00
        db      0xA9,0x00, 0xC9,0x00, 0x84,0x80, 0x07,0x00
cur_white:
        db      0x00,0x00, 0x00,0x00, 0x40,0x00, 0x60,0x00
        db      0x70,0x00, 0x78,0x00, 0x7C,0x00, 0x7E,0x00
        db      0x7F,0x00, 0x7F,0x80, 0x7C,0x00, 0x6C,0x00
        db      0x46,0x00, 0x06,0x00, 0x03,0x00, 0x00,0x00

; tabs: dl name, dl items, dl count
su_tabs:
        dl      s_tab_main, it_main, 5
        dl      s_tab_x86, it_x86, 9
        dl      s_tab_boot, it_boot, 2
        dl      s_tab_exit, it_exit, 3

; items: db type, cfg offset, flag mask, choices / dl label, arg, help
it_main:
        db      IT_INFO, 0, 0, 0
        dl      s_i_firmware, 0, h_firmware
        db      IT_INFO, 0, 0, 0
        dl      s_i_datetime, 1, h_datetime
        db      IT_INFO, 0, 0, 0
        dl      s_i_memory, 2, h_memory
        db      IT_INFO, 0, 0, 0
        dl      s_i_card, 3, h_card
        db      IT_INFO, 0, 0, 0
        dl      s_i_video, 4, h_video
it_x86:
        db      IT_OPTION, CFG_CPU, 0, 4
        dl      s_o_cpu, ch_cpu, h_cpu
        db      IT_OPTION, CFG_SPEED, 0, 5
        dl      s_o_speed, ch_speed, h_speed
        db      IT_OPTION, CFG_CPUID_LIM, 0, 4
        dl      s_o_cpuid, ch_cpuid, h_cpuid
        db      IT_OPTION, CFG_MEM_MB, 0, 7
        dl      s_o_mem, ch_mem, h_mem
        db      IT_OPTION, CFG_FEAT, 0x01, 2
        dl      s_o_mouse, 0, h_mouse
        db      IT_OPTION, CFG_FEAT, 0x02, 2
        dl      s_o_cmos, 0, h_cmos
        db      IT_OPTION, CFG_FEAT, 0x04, 2
        dl      s_o_ide, 0, h_ide
        db      IT_OPTION, CFG_FEAT, 0x08, 2
        dl      s_o_pit, 0, h_pit
        db      IT_OPTION, CFG_FLAGS, CFG_FLAG_VGABIOS, 2
        dl      s_o_vgabios, 0, h_vgabios
it_boot:
        db      IT_OPTION, CFG_BOOT_PREF, 0, 4
        dl      s_o_bootdev, ch_bootdev, h_bootdev
        db      IT_OPTION, CFG_BOOT_WAIT, 0, 5
        dl      s_o_bootwait, ch_bootwait, h_bootwait
it_exit:
        db      IT_ACTION, 0, 0, 0
        dl      s_a_save, 0, h_a_save
        db      IT_ACTION, 0, 0, 0
        dl      s_a_exit, 1, h_a_exit
        db      IT_ACTION, 0, 0, 0
        dl      s_a_defaults, 2, h_a_defaults

; choices: dl text, dl stored value
ch_flag:
        dl      s_c_disabled, 0, s_c_enabled, 1
ch_cpu:
        dl      s_c_host, 0, s_c_p2, 1, s_c_pmmx, 2, s_c_486, 3
ch_speed:
        dl      s_c_full, 0, s_c_p50, 50, s_c_p25, 25, s_c_p10, 10, s_c_p5, 5
ch_cpuid:
        dl      s_c_disabled, 0, s_c_leaf1, 1, s_c_leaf2, 2, s_c_leaf3, 3
ch_mem:
        dl      s_c_memall, 0, s_c_mem1, 1, s_c_mem2, 2, s_c_mem4, 4
        dl      s_c_mem8, 8, s_c_mem12, 12, s_c_mem14, 14
ch_bootdev:
        dl      s_c_first, 0, s_c_floppy, 1, s_c_hdd, 2, s_c_basic, 3
ch_bootwait:
        dl      s_c_waitkey, 0, s_c_w1, 1, s_c_w3, 3, s_c_w5, 5, s_c_w10, 10

s_su_brand:     asciiz  "SAFFRON"
s_su_title:     asciiz  "  Firmware Setup"
s_su_version:   asciiz  "GLaBIOS 2026.12.0"
s_su_hint:      asciiz  "Arrows Enter +/-"
s_btn_save:     asciiz  "F10 Save & Reset"
s_btn_exit:     asciiz  "Esc Discard & Exit"
s_btn_defaults: asciiz  "F9 Defaults"
s_help_title:   asciiz  "Item Help"
s_tab_main:     asciiz  "Main"
s_tab_x86:      asciiz  "x86 Card"
s_tab_boot:     asciiz  "Boot"
s_tab_exit:     asciiz  "Exit"
s_mib:          asciiz  " MiB"
s_card_none:    asciiz  "Not installed"
s_card_kvm:     asciiz  "Installed (KVM)"
s_card_nokvm:   asciiz  "Installed, no KVM"
s_video_rom:    asciiz  "VGA, option ROM"
s_video_norom:  asciiz  "VGA, no option ROM"

s_i_firmware:   asciiz  "Firmware"
s_i_datetime:   asciiz  "Date and time"
s_i_memory:     asciiz  "Saffron memory"
s_i_card:       asciiz  "x86 card"
s_i_video:      asciiz  "Video"
s_o_cpu:        asciiz  "CPU profile"
s_o_speed:      asciiz  "CPU speed"
s_o_cpuid:      asciiz  "Limit CPUID MaxVal"
s_o_mem:        asciiz  "Guest memory"
s_o_mouse:      asciiz  "Serial mouse (COM1)"
s_o_cmos:       asciiz  "CMOS clock access"
s_o_ide:        asciiz  "Direct IDE access"
s_o_pit:        asciiz  "Guest PIT timer"
s_o_vgabios:    asciiz  "VGA BIOS"
s_o_bootdev:    asciiz  "Default boot device"
s_o_bootwait:   asciiz  "Boot menu timeout"
s_a_save:       asciiz  "Save changes and reset"
s_a_exit:       asciiz  "Discard changes and exit"
s_a_defaults:   asciiz  "Load setup defaults"

s_c_disabled:   asciiz  "Disabled"
s_c_enabled:    asciiz  "Enabled"
s_c_host:       asciiz  "Host CPU"
s_c_p2:         asciiz  "Pentium II"
s_c_pmmx:       asciiz  "Pentium MMX"
s_c_486:        asciiz  "486DX4"
s_c_full:       asciiz  "Full"
s_c_p50:        asciiz  "50%"
s_c_p25:        asciiz  "25%"
s_c_p10:        asciiz  "10%"
s_c_p5:         asciiz  "5%"
s_c_leaf1:      asciiz  "Leaf 1"
s_c_leaf2:      asciiz  "Leaf 2"
s_c_leaf3:      asciiz  "Leaf 3"
s_c_memall:     asciiz  "All available"
s_c_mem1:       asciiz  "1 MiB"
s_c_mem2:       asciiz  "2 MiB"
s_c_mem4:       asciiz  "4 MiB"
s_c_mem8:       asciiz  "8 MiB"
s_c_mem12:      asciiz  "12 MiB"
s_c_mem14:      asciiz  "14 MiB"
s_c_first:      asciiz  "First found"
s_c_floppy:     asciiz  "Floppy"
s_c_hdd:        asciiz  "Hard disk"
s_c_basic:      asciiz  "ROM BASIC"
s_c_waitkey:    asciiz  "Wait for key"
s_c_w1:         asciiz  "1 second"
s_c_w3:         asciiz  "3 seconds"
s_c_w5:         asciiz  "5 seconds"
s_c_w10:        asciiz  "10 seconds"

; help texts: at most 21 characters a line
h_firmware:     db      "The system firmware:", 10, "GLaBIOS, Saffron", 10, "Edition.", 0
h_datetime:     db      "From the real-time", 10, "clock (the host's", 10, "local time).", 0
h_memory:       db      "RAM of the Saffron", 10, "machine.  x86 guests", 10, "get their memory from", 10, "it.", 0
h_card:         db      "The x86 acceleration", 10, "card runs PC software", 10, "on the host CPU", 10, "through KVM.", 0
h_video:        db      "IBM VGA compatible", 10, "card.  Its BIOS ROM", 10, "serves x86 guests.", 0
h_cpu:          db      "What CPUID tells the", 10, "guest it runs on.", 10, 10, "Host CPU: the host's", 10, "features (no APIC).", 10, "The others describe", 10, "period processors.", 0
h_speed:        db      "Share of host CPU", 10, "time the guest may", 10, "spend running, for", 10, "programs that are", 10, "too fast on a modern", 10, "CPU.  Full: no cap.", 0
h_cpuid:        db      "Caps the highest", 10, "standard CPUID leaf.", 10, 10, "Windows NT 4.0 needs", 10, "Leaf 2 or 3 on", 10, "modern CPUs.", 0
h_mem:          db      "Memory for x86", 10, "guests (first MiB", 10, "included).  INT 15h", 10, "reports the rest as", 10, "extended memory.", 10, 10, "NT 4.0 needs 12 MiB.", 0
h_mouse:        db      "Microsoft serial", 10, "mouse on COM1 (3F8h,", 10, "IRQ 4) for the guest.", 0
h_cmos:         db      "Lets the guest read", 10, "and set the RTC and", 10, "CMOS (ports 70h/71h).", 0
h_ide:          db      "Lets guest drivers", 10, "program the IDE disk", 10, "and CD-ROM directly", 10, "(ports 1F0h-1F7h).", 10, "Windows 95 and NT", 10, "32-bit disk access", 10, "need it.", 0
h_pit:          db      "IRQ 0 follows the", 10, "guest's PIT channel", 10, "0 once it programs", 10, "it, instead of the", 10, "18.2 Hz BIOS tick.", 0
h_vgabios:      db      "Runs the VGA card's", 10, "BIOS for x86 guests", 10, "(all VGA modes).", 10, "Off: the firmware's", 10, "text-only INT 10h.", 0
h_bootdev:      db      "The entry the boot", 10, "menu selects first.", 0
h_bootwait:     db      "How long the boot", 10, "menu waits before it", 10, "boots the selected", 10, "entry.  Any key stops", 10, "the countdown.", 0
h_a_save:       db      "Store the settings", 10, "in CMOS and restart", 10, "the machine.", 0
h_a_exit:       db      "Back to the boot", 10, "menu; changes are", 10, "dropped.", 0
h_a_defaults:   db      "Factory settings for", 10, "every item (not", 10, "stored until saved).", 0
