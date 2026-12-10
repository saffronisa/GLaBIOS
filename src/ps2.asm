;----------------------------------------------------------------------------;
; GLaBIOS (General Libraries and Basic Input Output System)
; Saffron Edition — PS/2 Keyboard Module
;
; INT 09h (keyboard IRQ handler) and INT 16h (keyboard BIOS services)
; for the PS/2 keyboard at PLATFORM_BASE (r14) + 0x60 / 0x64.
;
; Translated from the original x86 INT_09 PROC / INT_16 PROC in GLABIOS.ASM.
;
; Copyright (c) 2022-2026, 640KB and contributors
; GPLv3 — see GLABIOS.ASM for full license text.
;----------------------------------------------------------------------------;
;
; Equates inherited from glabios.asm (the shared header included first):
;   PS2_DATA, PS2_STAT, PIC_MASTER_CMD, PIC_EOI
;   BDA_KB_FLAGS1, BDA_KB_FLAGS2, BDA_KB_ALT
;   BDA_KB_BUF_HD, BDA_KB_BUF_TL, BDA_KB_BUF, BDA_KB_BUF_END
;   BDA_KB_BUF_ST, BDA_KB_BUF_EN
;   BDA_BIOS_BREAK
;   BDA_EKB_FLAGS1 (KBF3_KEEN)
;   KBF1_*, KBF2_*, KBF3_*, KBF4_*
;   PFLAGS_PKI
;   KB_HLT_WAIT
;
;----------------------------------------------------------------------------;
; PS/2 Set 1 make codes used internally
;----------------------------------------------------------------------------;
SC_ESC          equ     0x01
SC_TAB          equ     0x0F
SC_ENTER        equ     0x1C
SC_CTRL         equ     0x1D
SC_LSHIFT       equ     0x2A
SC_RSHIFT       equ     0x36
SC_ALT          equ     0x38
SC_SPACE        equ     0x39
SC_CAPS         equ     0x3A
SC_F1           equ     0x3B
SC_F10          equ     0x44
SC_NUMLOCK      equ     0x45
SC_SCROLLLOCK   equ     0x46
SC_HOME7        equ     0x47
SC_UP8          equ     0x48
SC_PGUP9        equ     0x49
SC_LEFT4        equ     0x4B
SC_CENTER5      equ     0x4C
SC_RIGHT6       equ     0x4D
SC_END1         equ     0x4F
SC_DOWN2        equ     0x50
SC_PGDN3        equ     0x51
SC_INS0         equ     0x52
SC_DEL          equ     0x53
SC_SYSREQ       equ     0x54

SC_KPAD_MINUS   equ     0x4A
SC_KPAD_PLUS    equ     0x4E
SC_KPAD_STAR    equ     0x37
SC_KPAD_SLASH   equ     0x35

SC_BREAK        equ     0x46        ; Scroll Lock doubles as Break when Ctrl held
SC_BS           equ     0x0E

; KB reset BAT completion code
PS2_RESET_CMD   equ     0xFF
PS2_BAT_OK      equ     0xAA

; BIOS break flag bit 7
KBBRK_BIT       equ     7
KBBRK           equ     (1<<KBBRK_BIT)

; KB buffer default offsets (relative to BDA_BASE = 0x400)
KB_BUF_OFF_ST   equ     0x1E        ; BDA offset of BDA_KB_BUF
KB_BUF_OFF_EN   equ     0x3E        ; BDA offset of BDA_KB_BUF_END

; Error/overrun sentinel from PS/2
PS2_OVERRUN     equ     0xFF

;----------------------------------------------------------------------------;
; POST_KB_RESET — keyboard reset sequence, POST step [31]
;----------------------------------------------------------------------------;
; Sends 0xFF reset command to PS/2 data port, skips the ACK (0xFA) and waits
; for the BAT completion code 0xAA.  Sets KBF3_KEEN in BDA_EKB_FLAGS1 if a 101-key enhanced keyboard
; is detected (0xAB ID byte follows BAT on enhanced keyboards).
;
; On BAT failure: sets PFLAGS_PKI in r28 (POST flags register).
; On success with 101-key keyboard: sets KB_HLT_WAIT flag in BDA.
;
; in:  r14 = PLATFORM_BASE   r28 = POST flags
; Clobbers: r3, r5, r10, r11, r12
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
POST_KB_RESET:
        push    r1

        ; send reset command
        add     r10, r14, #PS2_DATA
        ldi     r11, #PS2_RESET_CMD
        st.8    [r10], r11

        ; wait for OBF then read response (up to a reasonable spin count)
        ldi     r12, #0x40000       ; generous timeout
pkr_wait:
        sub     r12, r12, #1
        beq     pkr_fail            ; zero without a response → fail
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]
        and     r11, r11, #0x01
        cmp     r11, r0
        beq     pkr_wait

        add     r10, r14, #PS2_DATA
        ld.8    r11, [r10]

        ldi     r10, #0xFA          ; the keyboard ACKs FFh before the BAT
        cmp     r11, r10            ; result: keep waiting for it
        beq     pkr_wait

        ldi     r10, #PS2_BAT_OK
        cmp     r11, r10
        bne     pkr_fail

        ; BAT OK — check for enhanced keyboard ID byte (0xAB)
        ldi     r12, #0x20000
pkr_id_wait:
        sub     r12, r12, #1
        beq     pkr_done            ; timeout: basic keyboard, still OK
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]
        and     r11, r11, #0x01
        cmp     r11, r0
        beq     pkr_id_wait

        add     r10, r14, #PS2_DATA
        ld.8    r11, [r10]          ; consume the ID byte whether or not 0xAB

        ldi     r10, #0xAB
        cmp     r11, r10
        bne     pkr_done            ; not enhanced — fine

        ; 101-key enhanced keyboard detected
        ldi     r10, #BDA_EKB_FLAGS1
        ld.8    r11, [r10]
        or      r11, r11, #KBF3_KEEN
        st.8    [r10], r11

pkr_done:
        pop     r1
        ret

pkr_fail:
        ; signal POST keyboard failure
        or      r28, r28, #PFLAGS_PKI
        pop     r1
        ret

;----------------------------------------------------------------------------;
; kb_buf_clear — reset KB ring buffer to empty
;----------------------------------------------------------------------------;
; Sets head = tail = BDA_KB_BUF_ST (or default KB_BUF_OFF_ST if BDA ptr zero).
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
kb_buf_clear:
        ; prefer the dynamic BDA start pointer if it is non-zero
        ldi     r10, #BDA_KB_BUF_ST
        ld.16   r11, [r10]
        cmp     r11, r0
        bne     kbc_have_start
        ldi     r11, #KB_BUF_OFF_ST
kbc_have_start:
        ldi     r10, #BDA_KB_BUF_HD
        st.16   [r10], r11
        add     r10, r10, #2        ; BDA_KB_BUF_TL
        st.16   [r10], r11
        ret

;----------------------------------------------------------------------------;
; kb_buf_put — add a word (scan:ascii) to the KB ring buffer
;----------------------------------------------------------------------------;
; in:  r5 = word to add (high byte = scan code, low byte = ASCII)
; ZF cleared on success; ZF set if buffer full (and entry discarded).
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
kb_buf_put:
        ; The ring lives in the BDA at KB_BDA_BASE: the BIOS's own (0), or the
        ; x86 guest's while one runs (X86_WINDOW), so programs that read
        ; 0040:001A-003D directly (QBasic/EDIT on an AT) see the same keys as
        ; INT 16h.
        push    r13
        ldiu    r13, #KB_BDA_BASE
        ld.64   r13, [r13]
        ; tail -> r12, compute next (tail+2 with wrap)
        ldi     r10, #BDA_KB_BUF_TL
        add     r10, r10, r13
        ld.16   r12, [r10]          ; r12 = current tail offset
        add     r11, r12, #2        ; candidate next
        ldi     r10, #BDA_KB_BUF_EN
        add     r10, r10, r13
        ld.16   r10, [r10]
        cmp     r10, r0
        bne     kbp_have_end
        ldi     r10, #KB_BUF_OFF_EN
kbp_have_end:
        cmp     r11, r10
        blt     kbp_no_wrap
        ldi     r10, #BDA_KB_BUF_ST ; wrap to start
        add     r10, r10, r13
        ld.16   r11, [r10]
        cmp     r11, r0
        bne     kbp_no_wrap
        ldi     r11, #KB_BUF_OFF_ST
kbp_no_wrap:
        ; full: next == head -> discard (ZF=1)
        ldi     r10, #BDA_KB_BUF_HD
        add     r10, r10, r13
        ld.16   r10, [r10]
        cmp     r11, r10
        beq     kbp_full
        ldi     r10, #BDA_BASE      ; store at tail
        add     r10, r10, r12
        add     r10, r10, r13
        st.16   [r10], r5
        ldi     r10, #BDA_KB_BUF_TL ; advance tail
        add     r10, r10, r13
        st.16   [r10], r11
        pop     r13
        ldi     r10, #1
        cmp     r10, r0             ; ZF=0: stored
        ret
kbp_full:
        pop     r13
        cmp     r0, r0              ; ZF=1: discarded
        ret

;----------------------------------------------------------------------------;
; kb_buf_peek -- read top entry without removing; ZF set if empty
;----------------------------------------------------------------------------;
; out: r5 = word (scan:ascii), ZF=1 if empty
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
kb_buf_peek:
        push    r13
        ldiu    r13, #KB_BDA_BASE
        ld.64   r13, [r13]
        ldi     r10, #BDA_KB_BUF_HD
        add     r10, r10, r13
        ld.16   r10, [r10]          ; r10 = head offset
        ldi     r11, #BDA_KB_BUF_TL
        add     r11, r11, r13
        ld.16   r11, [r11]          ; r11 = tail offset
        cmp     r10, r11
        beq     kbpk_empty
        ldi     r5, #BDA_BASE
        add     r5, r5, r10
        add     r5, r5, r13
        ld.16   r5, [r5]            ; r5 = buffer[head]
        pop     r13
        ldi     r10, #1
        cmp     r10, r0             ; ZF=0
        ret
kbpk_empty:
        pop     r13
        cmp     r0, r0              ; ZF=1
        ret

;----------------------------------------------------------------------------;
; kb_buf_get -- remove and return top entry; ZF set if empty
;----------------------------------------------------------------------------;
; out: r5 = word (scan:ascii), ZF=1 if empty
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
kb_buf_get:
        push    r13
        ldiu    r13, #KB_BDA_BASE
        ld.64   r13, [r13]
        ldi     r10, #BDA_KB_BUF_HD
        add     r10, r10, r13
        ld.16   r11, [r10]          ; r11 = head offset
        ldi     r12, #BDA_KB_BUF_TL
        add     r12, r12, r13
        ld.16   r12, [r12]          ; r12 = tail offset
        cmp     r11, r12
        beq     kbg_empty
        ldi     r5, #BDA_BASE       ; fetch from head
        add     r5, r5, r11
        add     r5, r5, r13
        ld.16   r5, [r5]
        add     r11, r11, #2        ; advance head with wrap
        ldi     r12, #BDA_KB_BUF_EN
        add     r12, r12, r13
        ld.16   r12, [r12]
        cmp     r12, r0
        bne     kbg_have_end
        ldi     r12, #KB_BUF_OFF_EN
kbg_have_end:
        cmp     r11, r12
        blt     kbg_no_wrap
        ldi     r12, #BDA_KB_BUF_ST
        add     r12, r12, r13
        ld.16   r12, [r12]
        cmp     r12, r0
        bne     kbg_set_head
        ldi     r12, #KB_BUF_OFF_ST
        bra     kbg_set_head
kbg_no_wrap:
        mov     r12, r11
kbg_set_head:
        ldi     r10, #BDA_KB_BUF_HD
        add     r10, r10, r13
        st.16   [r10], r12
        pop     r13
        ldi     r10, #1
        cmp     r10, r0             ; ZF=0
        ret
kbg_empty:
        pop     r13
        cmp     r0, r0              ; ZF=1
        ret

;============================================================================;
;
;                  * * *  I R Q _ K B D _ H A N D L E R  * * *
;
;============================================================================;
;
; irq_kbd_handler — IRQ line 1 keyboard interrupt handler
;
; Installed as the ISR for vector 0x21 (IRQ1 = keyboard, 8259A master PIC).
; Translates the incoming PS/2 Set 1 scan code into a (scan<<8|ascii) word and
; deposits it into the BDA ring buffer, handling all modifier state, toggles,
; Ctrl-Break, pause, and Alt+000 numeric entry exactly as the original INT_09.
;
; Register usage (not ABI-preserved; iret restores CPU state):
;   r3  = flags1/flags2 pair (flags1 in low byte, flags2 in high byte)
;   r4  = scan code (raw, before break mask)
;   r5  = ascii scratch / buffer word
;   r6  = scratch
;   r10 = MMIO/BDA address scratch
;   r11 = data scratch
;   r12 = loop / table pointer
;
; Callee-saved registers (r15-r31) not used; all scratch is on stack.
;----------------------------------------------------------------------------;
irq_kbd_handler:
        push    r3
        push    r4
        push    r5
        push    r6
        push    r10
        push    r11
        push    r12
        push    r1

ikbd_read_byte:
        ; ── check OBF; exit drain loop when hardware buffer is empty ─────────
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]
        and     r11, r11, #1
        beq     ikbd_drain_done

        ; ── read scan code ───────────────────────────────────────────────────
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]          ; status again: MOBF tells whose byte it is
        add     r10, r14, #PS2_DATA
        ld.8    r4, [r10]           ; r4 = raw scan code (may have bit 7 set)

        ; -- a mouse byte ahead of the key (MOBF, status bit 5): the 8042 has
        ;    one output buffer for both devices, so it is the mouse's
        and     r11, r11, #0x20
        cmp     r11, r0
        beq     ikbd_not_mouse
        call    mouse_byte
        bra     ikbd_read_byte
ikbd_not_mouse:

        ; ── 0xFF overrun / detection error ───────────────────────────────────
        ldi     r10, #PS2_OVERRUN
        cmp     r4, r10
        beq     ikbd_meep_done

        ; -- an x86 guest is running (keyboard ring in its BDA): the byte is
        ;    the guest's -- its IRQ1 + port 60h (x86accel.md s.14).  Its INT
        ;    09h chain does the rest: a program's own handler, or the BIOS one
        ;    (the firmware's INT 09h service runs kbd_process), as on a PC.
        ;    Translating here as well put every key in the ring twice.
        ldiu    r10, #KB_BDA_BASE
        ld.64   r10, [r10]
        cmp     r10, r0
        beq     ikbd_own
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_KBD_DATA)
        st.32   [r10], r4
        bra     ikbd_read_byte
ikbd_own:
        call    kbd_process
        bra     ikbd_read_byte

;----------------------------------------------------------------------------;
; kbd_process -- translate one raw PS/2 Set 1 byte (r4) like INT 09h: shift
; flags, ring entry (at KB_BDA_BASE), Ctrl-Break, Pause, Ctrl-Alt-Del.
; Used by the keyboard ISR and by the x86 guest's BIOS INT 09h service.
; Clobbers: r3-r6, r10-r12
;----------------------------------------------------------------------------;
kbd_process:
        push    r1

        ; ── load flags into r3: low=FLAGS1, high=FLAGS2 ──────────────────────
        ldi     r10, #BDA_KB_FLAGS1
        ld.8    r3, [r10]           ; low byte = FLAGS1
        add     r10, r10, #1
        ld.8    r11, [r10]          ; r11 = FLAGS2
        shl     r11, r11, #8
        or      r3, r3, r11         ; r3 = FLAGS2:FLAGS1

        ;----------------------------------------------------------------------------;
        ; 1. Is a function key?  F1–F10 (SC 0x3B–0x44) differ by modifier state.
        ;----------------------------------------------------------------------------;
        and     r6, r4, #0x7F       ; strip break bit for comparisons
        ldi     r10, #SC_F1
        cmp     r6, r10
        blt     ikbd_fn_done
        ldi     r10, #SC_F10
        cmp     r10, r6
        blt     ikbd_fn_done

        ; releasing a function key is not a keystroke
        and     r10, r4, #0x80
        cmp     r10, r0
        bne     ikbd_done

        ; function key — ASCII is always 0
        ldi     r5, #0              ; ascii = 0
        mov     r11, r4             ; scan copy

        ; check if any modifier: Alt, Ctrl, Shift
        and     r10, r3, #(KBF1_K1AL|KBF1_K1CT|KBF1_K1LS|KBF1_K1RS)
        cmp     r10, r0
        beq     ikbd_fn_put         ; unmodified: scan code as-is

        ; Alt-Fn: scan += 0x2D
        add     r11, r6, #0x2D
        and     r10, r3, #KBF1_K1AL
        cmp     r10, r0
        bne     ikbd_fn_put

        ; Ctrl-Fn: scan += 0x23
        add     r11, r6, #0x23
        and     r10, r3, #KBF1_K1CT
        cmp     r10, r0
        bne     ikbd_fn_put

        ; Shift-Fn: scan += 0x19
        add     r11, r6, #0x19

ikbd_fn_put:
        ; pack word: (scan<<8)|ascii and put in buffer
        shl     r5, r11, #8         ; r5 = scan<<8
        ; ascii stays 0
        call    kb_buf_put
        bra     ikbd_done

ikbd_fn_done:

        ;----------------------------------------------------------------------------;
        ; 2. Handle Ctrl-Break and Ctrl-NumLock (Pause) — "early" Ctrl handling
        ;----------------------------------------------------------------------------;
        and     r10, r3, #KBF1_K1CT
        cmp     r10, r0
        beq     ikbd_is_num         ; Ctrl not held → skip

        ; Ctrl-Alt-Del (make): warm reset.  Checked here, before the Alt path:
        ; Del is a keypad key, and the Alt branch below used to queue it as
        ; Alt-Del, so the reboot check further down was never reached.
        and     r10, r3, #KBF1_K1AL
        cmp     r10, r0
        beq     ikbd_no_cad
        ldi     r10, #SC_DEL
        cmp     r4, r10             ; raw make code (a break has bit 7 set)
        bne     ikbd_no_cad
        jmp     bios_warm_reboot    ; no return
ikbd_no_cad:

        ; Ctrl-Break: scan=0x46 (Scroll Lock doubles as Break)
        ldi     r10, #SC_BREAK
        cmp     r6, r10
        bne     ikbd_check_pause

        call    kb_buf_clear

        ldi     r10, #BDA_BIOS_BREAK
        ld.8    r11, [r10]
        or      r11, r11, #KBBRK
        st.8    [r10], r11

        ; call INT 1Bh via vector table
        ldiu    r10, #VECTOR_TABLE
        add     r10, r10, #(0x1B * 8)
        ld.64   r10, [r10]
        cmp     r10, r0
        beq     ikbd_done
        call    r10

        bra     ikbd_done

ikbd_check_pause:
        ; Ctrl-NumLock (Pause): scan=0x45
        ldi     r10, #SC_NUMLOCK
        cmp     r6, r10
        bne     ikbd_is_num

        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r11, [r10]
        or      r11, r11, #KBF2_K2PA
        st.8    [r10], r11

ikbd_pause_loop:
        hlt
        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r11, [r10]
        and     r11, r11, #KBF2_K2PA
        cmp     r11, r0
        bne     ikbd_pause_loop

        bra     ikbd_done

        ;----------------------------------------------------------------------------;
        ; 3. Numeric keypad + NumLock: invert shift behavior
        ;----------------------------------------------------------------------------;
ikbd_is_num:
        and     r10, r3, #KBF1_K1NL
        cmp     r10, r0
        beq     ikbd_is_num_done

        ldi     r10, #SC_HOME7
        cmp     r6, r10
        blt     ikbd_is_num_done
        ldi     r10, #SC_DEL
        cmp     r10, r6
        blt     ikbd_is_num_done

        ; NumLock on and keypad key: invert shift — use shifted table entry
        shl     r11, r6, #1         ; table index = scan*2 (shifted = even slot)
        and     r10, r3, #(KBF1_K1LS|KBF1_K1RS)
        cmp     r10, r0
        beq     ikbd_num_uc         ; no shift held → already at even (uppercase)
        ; shift held → use odd (lowercase) slot
        add     r11, r11, #1
        bra     ikbd_ascii_lookup_idx

ikbd_num_uc:
        bra     ikbd_ascii_lookup_idx

ikbd_is_num_done:

        ;----------------------------------------------------------------------------;
        ; 4. Scan code → ASCII translation (standard path)
        ;----------------------------------------------------------------------------;
ikbd_char:
        ; break codes (bit 7 set in raw scan) are flag-key events only; discard here
        and     r10, r4, #0x80
        cmp     r10, r0
        bne     ikbd_is_flag        ; break code → may be a flag key release

        shl     r11, r6, #1         ; base index = scan*2

        ; if either shift key or ALT held → use even (uppercase) slot
        and     r10, r3, #(KBF1_K1LS|KBF1_K1RS|KBF1_K1AL)
        cmp     r10, r0
        bne     ikbd_ascii_uc       ; go to uppercase (even) slot

        ; no shift → odd (lowercase) slot
        add     r11, r11, #1

ikbd_ascii_uc:
ikbd_ascii_lookup_idx:
        ldi     r10, #SCANCODE_TABLE
        add     r10, r10, r11
        ld.8    r5, [r10]           ; r5 = ASCII from table

        ; flag key? (high bit of ASCII = flag code marker)
        and     r10, r5, #0x80
        cmp     r10, r0
        bne     ikbd_is_flag_make   ; ASCII has high bit set → flag key make

        ; unhandled break code remaining?
        and     r10, r4, #0x80
        cmp     r10, r0
        bne     ikbd_done           ; discard

        ;----------------------------------------------------------------------------;
        ; Caps Lock shift toggle for alpha keys
        ;----------------------------------------------------------------------------;
        and     r10, r3, #KBF1_K1CL
        cmp     r10, r0
        beq     ikbd_is_alt         ; caps lock off → skip

        ; is r5 alpha [A-Z] or [a-z]?
        push    r5
        or      r5, r5, #0x20       ; force lowercase for range check
        ldi     r10, #'a'
        cmp     r5, r10
        blt     ikbd_caps_not_alpha
        ldi     r10, #'z'
        cmp     r10, r5
        blt     ikbd_caps_not_alpha
        pop     r5
        xor     r5, r5, #0x20       ; toggle case
        bra     ikbd_is_alt
ikbd_caps_not_alpha:
        pop     r5

        ;----------------------------------------------------------------------------;
        ; 5. ALT-held handling
        ;----------------------------------------------------------------------------;
ikbd_is_alt:
        and     r10, r3, #KBF1_K1AL
        cmp     r10, r0
        beq     ikbd_is_ctrl_chk    ; ALT not held → skip

        ; space bar passes through unchanged under ALT
        ldi     r10, #SC_SPACE
        cmp     r6, r10
        beq     ikbd_put_buffer

        ldi     r11, #0             ; ALT key: ASCII → 0 for most
        mov     r5, r11

        ; top-row number keys (scan 0x02–0x0D): adjust scan code
        ldi     r10, #0x02
        cmp     r6, r10
        blt     ikbd_check_alt_000
        ldi     r10, #0x0D
        cmp     r10, r6
        blt     ikbd_check_alt_000
        add     r6, r6, #0x76       ; Alt top-row adjusted scan
        bra     ikbd_put_buffer

ikbd_check_alt_000:
        ; Alt+000 numeric keypad entry: accumulate digit in BDA_KB_ALT
        ; digit range: ASCII digit from original non-alt lookup
        ldi     r10, #SCANCODE_TABLE
        shl     r11, r6, #1
        add     r11, r11, #1        ; lowercase (non-shifted) slot
        add     r10, r10, r11
        ld.8    r10, [r10]          ; raw ascii for this key
        sub     r10, r10, #0x30     ; '0'-subtract
        blt     ikbd_alt_skip_chk   ; below 0 → not a digit
        ldi     r11, #9
        cmp     r11, r10
        blt     ikbd_alt_skip_chk   ; above 9 → not a digit

        ; is a digit: accumulate KB_ALT = KB_ALT * 10 + digit
        ldi     r11, #BDA_KB_ALT
        ld.8    r12, [r11]
        ldi     r6, #10
        mul     r12, r12, r6
        add     r12, r12, r10
        and     r12, r12, #0xFF     ; keep byte
        st.8    [r11], r12
        bra     ikbd_done           ; do not put in buffer during accumulation

ikbd_alt_skip_chk:
        ; check against skip table (keys that generate nothing under ALT)
        ldi     r12, #INT_KB_ALT_SKIP
ikbd_alt_skip_loop:
        ld.8    r10, [r12]
        cmp     r10, r0
        beq     ikbd_put_buffer     ; end of table → not in skip list
        cmp     r10, r6
        beq     ikbd_done           ; found in skip list → discard
        add     r12, r12, #1
        bra     ikbd_alt_skip_loop

        ;----------------------------------------------------------------------------;
        ; 6. Special non-ALT cases: Shift-PrtSc (0x3700), Num5 unshifted (0x4C00)
        ;----------------------------------------------------------------------------;
ikbd_is_ctrl_chk:
        ; Shift-PrtSc: AX=0x3700 → call INT 05h
        ldi     r10, #SC_KPAD_STAR
        cmp     r6, r10
        bne     ikbd_num5_chk
        and     r11, r3, #(KBF1_K1LS|KBF1_K1RS)
        cmp     r11, r0
        beq     ikbd_num5_chk
        ; call print screen via vector
        ldiu    r10, #VECTOR_TABLE
        add     r10, r10, #(0x05 * 8)
        ld.64   r10, [r10]
        cmp     r10, r0
        beq     ikbd_done
        call    r10
        bra     ikbd_done

ikbd_num5_chk:
        ; unshifted numeric 5: discard (0x4C00)
        ldi     r10, #SC_CENTER5
        cmp     r6, r10
        bne     ikbd_is_ctrl

        and     r11, r3, #(KBF1_K1LS|KBF1_K1RS)
        cmp     r11, r0
        bne     ikbd_is_ctrl        ; shifted 5 is OK
        and     r11, r3, #KBF1_K1NL
        cmp     r11, r0
        beq     ikbd_done           ; unshifted and no NumLock → discard

        ;----------------------------------------------------------------------------;
        ; 7. CTRL handling
        ;----------------------------------------------------------------------------;
ikbd_is_ctrl:
        and     r10, r3, #KBF1_K1CT
        cmp     r10, r0
        beq     ikbd_is_pause_chk   ; no CTRL → skip

        ; CTRL+ALT?
        and     r11, r3, #KBF1_K1AL
        cmp     r11, r0
        bne     ikbd_ctrl_alt

        ; CTRL only — lookup exception tables then fallback
        call    kb_ctrl_translate   ; r5=ascii, r6=scan may both be modified
        bra     ikbd_put_buffer

ikbd_ctrl_alt:
        ; Ctrl-Alt-Del: scan 0x53 → warm reboot
        ldi     r10, #SC_DEL
        cmp     r6, r10
        bne     ikbd_done           ; other Ctrl-Alt → discard

        jmp     bios_warm_reboot    ; warm reset: back through POST (no return)

        ;----------------------------------------------------------------------------;
        ; 7b. Check if currently in pause state — any non-modifier key clears it
        ;----------------------------------------------------------------------------;
ikbd_is_pause_chk:
        and     r10, r3, #(KBF2_K2PA<<8)
        cmp     r10, r0
        beq     ikbd_put_buffer

        ; clear pause flag and discard this key
        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r11, [r10]
        and     r11, r11, #(~KBF2_K2PA & 0xFF)
        st.8    [r10], r11
        bra     ikbd_done

        ;----------------------------------------------------------------------------;
        ; Store (scan<<8)|ascii in KB ring buffer
        ;----------------------------------------------------------------------------;
ikbd_put_buffer:
        shl     r11, r6, #8         ; scan in high byte
        and     r5, r5, #0xFF       ; ascii in low byte
        or      r5, r5, r11
        call    kb_buf_put
        ; full-buffer case: kb_buf_put already handled (discards silently)
        bra     ikbd_done

        ;----------------------------------------------------------------------------;
        ; Flag key (make) — ASCII table entry had bit 7 set
        ;----------------------------------------------------------------------------;
ikbd_is_flag_make:
        ; strip the marker to get the raw bit mask (same layout as KB_FLAGS1 bits)
        and     r5, r5, #0x7F
        bra     ikbd_flag_common

ikbd_is_flag:
        ; break code of a flag key: need to look up what flag this is
        ; Re-look-up the uppercase (even) table entry to get the flag byte
        shl     r11, r6, #1
        ldi     r10, #SCANCODE_TABLE
        add     r10, r10, r11
        ld.8    r5, [r10]
        and     r10, r5, #0x80
        cmp     r10, r0
        beq     ikbd_done           ; not a flag key after all
        and     r5, r5, #0x7F       ; strip marker

ikbd_flag_common:
        ; r5 = bit mask (e.g. KBF1_K1RS = 0x01, KBF1_K1LS = 0x02, etc.)
        ; r4 has original raw scan; bit 7 set → break code, clear → make code

        ; Toggle keys (Ins, Caps, NumLock, ScrollLock) tracked in FLAGS2 for
        ; key-down state, and toggled in FLAGS1 on make only.
        and     r10, r5, #(KBF1_K1IN|KBF1_K1CL|KBF1_K1NL|KBF1_K1SL)
        cmp     r10, r0
        beq     ikbd_not_icns

        ; break code for toggle key → clear FLAGS2 key-down bit
        and     r10, r4, #0x80
        cmp     r10, r0
        bne     ikbd_icns_break

        ; make code: set FLAGS2 key-down bit and toggle FLAGS1 state
        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r11, [r10]
        or      r11, r11, r5
        st.8    [r10], r11

        ; toggle FLAGS1 bit
        ldi     r10, #BDA_KB_FLAGS1
        ld.8    r11, [r10]
        xor     r11, r11, r5
        st.8    [r10], r11

        ; Insert key passes through as a key word (0x5200)
        and     r10, r5, #KBF1_K1IN
        cmp     r10, r0
        beq     ikbd_done
        ldi     r5, #0              ; ascii = 0
        ldi     r6, #SC_INS0
        bra     ikbd_put_buffer

ikbd_icns_break:
        ; clear FLAGS2 key-down bit
        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r11, [r10]
        or      r11, r11, r5
        xor     r11, r11, r5        ; clear: r11 & ~r5 (set, then flip off)
        st.8    [r10], r11
        bra     ikbd_done

ikbd_not_icns:
        ; Ctrl or Alt: also update FLAGS2 (shifted bit positions)
        and     r10, r5, #(KBF1_K1AL|KBF1_K1CT)
        cmp     r10, r0
        beq     ikbd_not_icns_1

        shr     r11, r5, #2         ; FLAGS2 bit = FLAGS1 bit >> 2
        ldi     r10, #BDA_KB_FLAGS2
        ld.8    r12, [r10]
        and     r10, r4, #0x80
        cmp     r10, r0
        bne     ikbd_ca_break
        or      r12, r12, r11       ; make: set
        bra     ikbd_ca_write
ikbd_ca_break:
        or      r12, r12, r11
        xor     r12, r12, r11       ; break: clear (r12 & ~r11)
ikbd_ca_write:
        ldi     r10, #BDA_KB_FLAGS2
        st.8    [r10], r12

ikbd_not_icns_1:
        ; update FLAGS1 based on make/break
        ldi     r10, #BDA_KB_FLAGS1
        ld.8    r11, [r10]
        and     r12, r4, #0x80
        cmp     r12, r0
        bne     ikbd_flag_clear
        or      r11, r11, r5        ; make: set bit
        bra     ikbd_flag_write
ikbd_flag_clear:
        or      r11, r11, r5
        xor     r11, r11, r5        ; break: clear bit (r11 & ~r5)
        ; ALT release: flush KB_ALT accumulator if non-zero
        and     r10, r5, #KBF1_K1AL
        cmp     r10, r0
        beq     ikbd_flag_write

        ldi     r10, #BDA_KB_ALT
        ld.8    r12, [r10]
        cmp     r12, r0
        beq     ikbd_flag_write
        ; emit accumulated value with scan=0
        mov     r5, r12             ; ascii = accumulated byte
        ldi     r6, #0              ; scan = 0
        ldi     r10, #BDA_KB_ALT
        st.8    [r10], r0           ; clear working sum
        ; save updated flags1 before the call
        ldi     r10, #BDA_KB_FLAGS1
        st.8    [r10], r11
        bra     ikbd_put_buffer

ikbd_flag_write:
        ldi     r10, #BDA_KB_FLAGS1
        st.8    [r10], r11

ikbd_done:
        pop     r1                  ; end of kbd_process
        ret

ikbd_drain_done:
        pop     r1
        pop     r12
        pop     r11
        pop     r10
        pop     r6
        pop     r5
        pop     r4
        pop     r3
        ; EOI to 8259A master PIC (IRQ1 = master line 1)
        push    r10
        push    r11
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r11
        pop     r10
        iret

ikbd_meep_done:
        call    meep
        bra     ikbd_read_byte      ; drain: check for more bytes after beep

;----------------------------------------------------------------------------;
; kb_ctrl_translate — apply CTRL modifications to ascii/scan pair
;----------------------------------------------------------------------------;
; in:  r5 = ascii, r6 = scan code (make)
; out: r5 = modified ascii, r6 = modified scan (scan may become 0)
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
kb_ctrl_translate:
        push    r1

        ; --- CTRL ASCII exceptions table (scan→new_ascii pairs) ---
        ldi     r12, #INT_KB_CTRL_ASC_TBL
kct_asc_loop:
        ld.8    r10, [r12]          ; entry scan code (0 = end sentinel)
        cmp     r10, r0
        beq     kct_asc_done
        add     r12, r12, #1
        ld.8    r11, [r12]          ; new ascii
        add     r12, r12, #1
        cmp     r10, r6             ; match?
        bne     kct_asc_loop
        ; match found — if within scan-table range, use as new scan (ascii=0)
        ; otherwise use as new ascii value
        ldi     r10, #0x07          ; entries 0-4 are ascii replacements
        cmp     r10, r12
        blt     kct_scan_replace
        mov     r5, r11
        pop     r1
        ret
kct_scan_replace:
        ldi     r5, #0
        mov     r6, r11
        pop     r1
        ret

kct_asc_done:
        ; --- CTRL scan-code exceptions table ---
        ldi     r12, #INT_KB_CTRL_SCAN_TBL
kct_scan_loop:
        ld.8    r10, [r12]
        cmp     r10, r0
        beq     kct_scan_done
        add     r12, r12, #1
        ld.8    r11, [r12]          ; original scan that maps to this ctrl code
        add     r12, r12, #1
        cmp     r11, r6
        bne     kct_scan_loop
        ; match: r10 = new scan, ascii=0
        mov     r6, r10
        ldi     r5, #0
        pop     r1
        ret

kct_scan_done:
        ; skip ; ' ` (scan 0x27–0x29)
        ldi     r10, #0x27
        cmp     r6, r10
        blt     kct_ctrl_alpha
        ldi     r10, #0x29
        cmp     r10, r6
        bge     kct_discard

        ; for scan 0x10–0x32: keep only low 5 bits of ascii
kct_ctrl_alpha:
        ldi     r10, #0x10
        cmp     r6, r10
        blt     kct_range_02
        ldi     r10, #0x32
        cmp     r10, r6
        blt     kct_range_02
        and     r5, r5, #0x1F
        pop     r1
        ret

kct_range_02:
        ; scan 0x02–0x35 not yet handled → discard
        ldi     r10, #0x02
        cmp     r6, r10
        blt     kct_done
        ldi     r10, #0x35
        cmp     r10, r6
        blt     kct_done

kct_discard:
        ; caller should not put in buffer; signal by zeroing both
        ldi     r5, #0
        ldi     r6, #0xFF           ; sentinel: discard
kct_done:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; meep — short single beep (error tone), used for buffer full / overrun
;----------------------------------------------------------------------------;
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
meep:
        push    r20
        ldi     r11, #PIT_CH2_SQW
        add     r10, r14, #PIT_CTL
        st.8    [r10], r11
        ldi     r11, #(BEEP_ERR_HIGH & 0xFF)
        add     r10, r14, #PIT_CH2
        st.8    [r10], r11
        ldi     r11, #(BEEP_ERR_HIGH >> 8)
        st.8    [r10], r11
        ldi     r11, #0x03
        add     r10, r14, #SPK_PORT_B
        st.8    [r10], r11
        ldi     r20, #0x8000
meep_delay:
        sub     r20, r20, #1
        bne     meep_delay
        ldi     r11, #0x00
        add     r10, r14, #SPK_PORT_B
        st.8    [r10], r11
        pop     r20
        ret

;============================================================================;
;
;                     * * *  I N T _ 1 6 _ P R O C  * * *
;
;============================================================================;
;
; INT 16h — keyboard BIOS services dispatcher
;
; AH = 0: blocking wait for keystroke (remove from buffer)
;         Returns: AH = scan code, AL = ASCII
; AH = 1: non-blocking poll (do NOT remove from buffer)
;         Returns: ZF=1 if empty; ZF=0 with AH=scan, AL=ascii if key pending
; AH = 2: get shift state
;         Returns: AL = BDA_KB_FLAGS1
;
; AH > 2: return immediately (not valid in basic keyboard services).
;----------------------------------------------------------------------------;
INT_16_PROC:
        ; BIOS INT ABI: r3 = EAX (AH = function).  Out: AX per function,
        ; ZF for AH=01h.  Preserves everything except r3 and r10–r12.
        ;   AH=00h/10h  wait for key, AX = scan:ascii (removed from buffer)
        ;   AH=01h/11h  ZF=1 if no key; else ZF=0, AX = scan:ascii (not removed)
        ;   AH=02h/12h  AL = shift flags (BDA_KB_FLAGS1)
        push    r1
        push    r5
        shr     r10, r3, #8
        and     r10, r10, #0xEF         ; AH, enhanced 1xh aliases folded onto 0xh
        cmp     r10, r0
        beq     int_16_get_key
        ldi     r11, #1
        cmp     r10, r11
        beq     int_16_poll
        ldi     r11, #2
        cmp     r10, r11
        beq     int_16_get_flags
        bra     int_16_done             ; unsupported: registers unchanged

int_16_get_key:
ikbg_wait:
        call    kb_buf_get              ; r5 = word, ZF=1 if empty
        bne     ikbg_got
        if      KB_HLT_WAIT == 1
        hlt                             ; idle until the keyboard IRQ (IE must be 1)
        endif
        bra     ikbg_wait
ikbg_got:
        call    int_16_set_ax
        bra     int_16_done

int_16_poll:
        call    kb_buf_peek             ; r5 = word, ZF=1 if empty
        beq     i16_poll_empty
        call    int_16_set_ax
        ldi     r12, #1                 ; key available
        bra     i16_poll_ret
i16_poll_empty:
        ldi     r12, #0
i16_poll_ret:
        pop     r5
        pop     r1
        cmp     r12, r0                 ; ZF = (no key) — last flag-setting op
        ret

int_16_get_flags:
        ldiu    r10, #KB_BDA_BASE       ; the flags of whoever owns the keyboard
        ld.64   r10, [r10]
        ldi     r11, #BDA_KB_FLAGS1
        add     r10, r10, r11
        ld.8    r11, [r10]
        ldi     r12, #-256              ; ~0xFF
        and     r3, r3, r12
        or      r3, r3, r11             ; AL = FLAGS1

int_16_done:
        pop     r5
        pop     r1
        ret

; r3 = (r3 & ~0xFFFF) | (r5 & 0xFFFF)
int_16_set_ax:
        ldi     r12, #-65536
        and     r3, r3, r12
        and     r11, r5, #0xFFFF
        or      r3, r3, r11
        ret

;============================================================================;
;
;                  * * *  P S 2  S E R V I C E S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; bios_ps2_getkey — blocking read one PS/2 Set 1 make code
;----------------------------------------------------------------------------;
; Discards break codes (bit 7 set) and 0xE0 extended-key prefixes.
; Works with interrupts on or off (see bios_ps2_poll).
; out: r5 = make code (0x01–0x53 for standard US keys)
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_ps2_getkey:
        push    r1
bps2gk_wait:
        call    bios_ps2_poll
        cmp     r5, r0
        beq     bps2gk_wait
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ps2_poll — non-blocking PS/2 read
;----------------------------------------------------------------------------;
; When IE=1 the IRQ1 handler owns the PS/2 port and queues keys in the BDA
; ring buffer, so read from there (polling the port would race the ISR and
; lose keys).  When IE=0 (early POST) poll the port directly.
; out: r5 = make code (0 if nothing pending, break code, or extended prefix)
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_ps2_poll:
        rflags  r10
        shr     r10, r10, #30           ; SAFFRON_FLAG_IE = bit 30
        and     r10, r10, #1
        cmp     r10, r0
        beq     bps2p_raw

        ; IRQ-driven: take the next ring-buffer entry (scan:ascii)
        push    r1
        push    r12
        call    kb_buf_get              ; r5 = word, ZF=1 if empty
        beq     bps2p_buf_empty
        shr     r5, r5, #8              ; AH = scan code
        and     r5, r5, #0xFF
        pop     r12
        pop     r1
        ret
bps2p_buf_empty:
        ldi     r5, #0
        pop     r12
        pop     r1
        ret

bps2p_raw:
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]
        and     r11, r11, #1
        cmp     r11, r0
        beq     bps2p_none
        add     r10, r14, #PS2_DATA
        ld.8    r11, [r10]
        and     r10, r11, #0x80
        cmp     r10, r0
        bne     bps2p_none
        ldi     r10, #0xE0
        cmp     r11, r10
        beq     bps2p_none
        mov     r5, r11
        ret
bps2p_none:
        ldi     r5, #0
        ret

;----------------------------------------------------------------------------;
; wait_key_yn — block until Y/Enter (→ r5=1) or N/Esc (→ r5=0) on PS/2
;----------------------------------------------------------------------------;
; Ignores break codes and 0xE0 prefixes.  Works with interrupts on or off.
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
wait_key_yn:
        push    r1
wky_poll:
        call    bios_ps2_getkey         ; r5 = make code
        mov     r11, r5

        ldi     r10, #PS2_KEY_Y
        cmp     r11, r10
        beq     wky_yes
        ldi     r10, #SC_ENTER
        cmp     r11, r10
        beq     wky_yes

        ldi     r10, #PS2_KEY_N
        cmp     r11, r10
        beq     wky_no
        ldi     r10, #SC_ESC
        cmp     r11, r10
        beq     wky_no
        bra     wky_poll

wky_yes:
        ldi     r5, #1
        pop     r1
        ret

wky_no:
        ldi     r5, #0
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_con_getchar — blocking console input (PS/2 make code → ASCII)
;----------------------------------------------------------------------------;
; Tries PS/2 first, then UART.  PS/2 make codes are translated to ASCII
; via SCANCODE_TABLE (lowercase/non-shifted slot).  Make codes that have no
; printable ASCII mapping (modifiers, function keys) are discarded and the
; function keeps waiting.
;
; out: r5 = ASCII character
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
bios_con_getchar:
        push    r1

        ; Check UART first (UART bytes are not in the KB ring buffer).
        add     r10, r14, #UART_STAT
        ld.8    r11, [r10]
        and     r11, r11, #UART_RDR_FULL
        bne     bcgc_uart

        ; Try the KB ring buffer (filled by irq_kbd_handler via IRQ 1).
        ; This avoids racing with the IRQ handler that also reads PS2_DATA.
        call    kb_buf_get          ; r5 = scan:ascii word, ZF=1 if empty
        beq     bcgc_retry          ; nothing yet → spin

        ; Low byte is the ASCII value; discard entries with no printable mapping.
        and     r5, r5, #0xFF
        cmp     r5, r0
        beq     bcgc_retry          ; null ASCII → modifier/function key, discard
        pop     r1
        ret

bcgc_retry:
        pop     r1
        bra     bios_con_getchar

bcgc_uart:
        add     r10, r14, #UART_DATA
        ld.8    r5, [r10]
        pop     r1
        ret

;============================================================================;
;
;            * * *  K E Y B O A R D  D A T A  T A B L E S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; INT_KB_CTRL_ASC_TBL — Ctrl ASCII override exceptions
; Pairs of (scan_code, new_ascii). Scan must match r6 (make code).
; Terminated by 0x00.
;----------------------------------------------------------------------------;
INT_KB_CTRL_ASC_TBL:
        db    0x00, 0x03          ; Ctrl-2     → ASCII 0
        db    0x1E, 0x07          ; Ctrl-6     → ASCII 1Eh (actually 0x1E)
        db    0x1F, 0x0C          ; Ctrl-'-'   → ASCII 1Fh
        db    0x7F, 0x0E          ; Ctrl-BS    → ASCII 7Fh
        db    0x0A, 0x1C          ; Ctrl-Enter → ASCII 0Ah
        ; scan-code replacement entries (index >= 5):
        db    0x77, 0x47          ; Ctrl-Home
        db    0x84, 0x49          ; Ctrl-PgUp
        db    0x73, 0x4B          ; Ctrl-Left Arrow
        db    0x74, 0x4D          ; Ctrl-Right Arrow
        db    0x75, 0x4F          ; Ctrl-End
        db    0x76, 0x51          ; Ctrl-PgDn
        db    0x72, 0x37          ; Keypad * / PrtSc
        db    0x00                ; end sentinel

;----------------------------------------------------------------------------;
; INT_KB_CTRL_SCAN_TBL — additional Ctrl scan-code replacements
; Pairs of (new_scan, original_scan). Terminated by 0x00.
;----------------------------------------------------------------------------;
INT_KB_CTRL_SCAN_TBL:
        db    0x77, 0x47          ; Ctrl-Home
        db    0x84, 0x49          ; Ctrl-PgUp
        db    0x73, 0x4B          ; Ctrl-Left
        db    0x74, 0x4D          ; Ctrl-Right
        db    0x75, 0x4F          ; Ctrl-End
        db    0x76, 0x51          ; Ctrl-PgDn
        db    0x00                ; end sentinel

;----------------------------------------------------------------------------;
; INT_KB_ALT_SKIP — scan codes that generate nothing under ALT
; Null-terminated list of make-code scan bytes.
;----------------------------------------------------------------------------;
INT_KB_ALT_SKIP:
        db    0x0F                ; Tab
        db    0x1C                ; Enter
        db    0x27                ; ;
        db    0x28                ; '
        db    0x29                ; `
        db    0x2B                ; backslash
        db    0x33                ; ,
        db    0x34                ; .
        db    0x35                ; /
        db    0x37                ; * / PrtSc
        db    0x00                ; end sentinel

;----------------------------------------------------------------------------;
; SCANCODE_TABLE — PC XT Set 1, 128 make-code entries
;
; For each scan code: entry[scan*2]   = shifted / uppercase ASCII
;                     entry[scan*2+1] = non-shifted / lowercase ASCII
;
; Special values (bit 7 set) are flag keys; the value is (bit_mask | 0x80).
; These match the original KEY_SCAN_TBL / KEY_SCAN_TBL_HIGH in GLABIOS.ASM.
;----------------------------------------------------------------------------;
SCANCODE_TABLE:
        ; 00H — no key
        db    0x00, 0x00
        ; 01H — Escape
        db    0x1B, 0x1B
        ; 02H–0DH — top row: !1 @2 #3 $4 %5 ^6 &7 *8 (9 )0 _- +=
        db    '!',  '1'
        db    '@',  '2'
        db    '#',  '3'
        db    '$',  '4'
        db    '%',  '5'
        db    '^',  '6'
        db    '&',  '7'
        db    '*',  '8'
        db    '(',  '9'
        db    ')',  '0'
        db    '_',  '-'
        db    '+',  '='
        ; 0EH — Backspace
        db    BS,   BS
        ; 0FH — Tab
        db    0x00, TAB
        ; 10H–1BH — second row: Qq Ww Ee Rr Tt Yy Uu Ii Oo Pp {[ }]
        db    'Q',  'q'
        db    'W',  'w'
        db    'E',  'e'
        db    'R',  'r'
        db    'T',  't'
        db    'Y',  'y'
        db    'U',  'u'
        db    'I',  'i'
        db    'O',  'o'
        db    'P',  'p'
        db    '{',  '['
        db    '}',  ']'
        ; 1CH — Enter
        db    CR,   CR
        ; 1DH — *Ctrl (flag key: bit mask = KBF1_K1CT = 0x04, marker = 0x84)
        db    (KBF1_K1CT|0x80), (KBF1_K1CT|0x80)
        ; 1EH–29H — third row: Aa Ss Dd Ff Gg Hh Jj Kk Ll :; "' ~`
        db    'A',  'a'
        db    'S',  's'
        db    'D',  'd'
        db    'F',  'f'
        db    'G',  'g'
        db    'H',  'h'
        db    'J',  'j'
        db    'K',  'k'
        db    'L',  'l'
        db    ':',  ';'
        db    '"',  "'"
        db    '~',  '`'
        ; 2AH — *Left Shift (flag key: KBF1_K1LS = 0x02)
        db    (KBF1_K1LS|0x80), (KBF1_K1LS|0x80)
        ; 2BH–35H — fourth row: |\ Zz Xx Cc Vv Bb Nn Mm <, >. ?/
        db    '|',  '\'
        db    'Z',  'z'
        db    'X',  'x'
        db    'C',  'c'
        db    'V',  'v'
        db    'B',  'b'
        db    'N',  'n'
        db    'M',  'm'
        db    '<',  ','
        db    '>',  '.'
        db    '?',  '/'
        ; 36H — *Right Shift (flag key: KBF1_K1RS = 0x01)
        db    (KBF1_K1RS|0x80), (KBF1_K1RS|0x80)
        ; 37H — PrtSc / Keypad *
        db    0x00, '*'
        ; 38H — *Alt (flag key: KBF1_K1AL = 0x08)
        db    (KBF1_K1AL|0x80), (KBF1_K1AL|0x80)
        ; 39H — Space
        db    ' ',  ' '
        ; 3AH — *Caps Lock (flag key: KBF1_K1CL = 0x40)
        db    (KBF1_K1CL|0x80), (KBF1_K1CL|0x80)
        ; 3BH–44H — F1–F10 (handled separately; placeholders for table alignment)
        ; These 20 bytes are occupied by KEY_FLAG_ON_TBL and INT_KB_ALT_SKIP
        ; in the original; here we use the same space for alignment only.
        ; The irq_kbd_handler fast-paths F-keys before reaching the table.
        db    0x00, 0x00          ; 3B F1
        db    0x00, 0x00          ; 3C F2
        db    0x00, 0x00          ; 3D F3
        db    0x00, 0x00          ; 3E F4
        db    0x00, 0x00          ; 3F F5
        db    0x00, 0x00          ; 40 F6
        db    0x00, 0x00          ; 41 F7
        db    0x00, 0x00          ; 42 F8
        db    0x00, 0x00          ; 43 F9
        db    0x00, 0x00          ; 44 F10
        ; 45H — *Num Lock (flag key: KBF1_K1NL = 0x20)
        db    (KBF1_K1NL|0x80), (KBF1_K1NL|0x80)
        ; 46H — *Scroll Lock / Break (flag key: KBF1_K1SL = 0x10)
        db    (KBF1_K1SL|0x80), (KBF1_K1SL|0x80)
        ; 47H — Home / 7
        db    '7',  0x00
        ; 48H — Up / 8
        db    '8',  0x00
        ; 49H — PgUp / 9
        db    '9',  0x00
        ; 4AH — Keypad -
        db    '-',  '-'
        ; 4BH — Left / 4
        db    '4',  0x00
        ; 4CH — Center / 5
        db    '5',  0x00
        ; 4DH — Right / 6
        db    '6',  0x00
        ; 4EH — Keypad +
        db    '+',  '+'
        ; 4FH — End / 1
        db    '1',  0x00
        ; 50H — Down / 2
        db    '2',  0x00
        ; 51H — PgDn / 3
        db    '3',  0x00
        ; 52H — *Ins / 0  (Insert is a flag key for KBF1_K1IN = 0x80)
        db    '0',  (KBF1_K1IN|0x80)
        ; 53H — Del / .
        db    '.', 0x00
        ; 54H — SysReq (unused)
        db    0x00, 0x00

;============================================================================;
;
;                   * * *  P S / 2   M O U S E  * * *
;
;============================================================================;
; The BIOS's own pointer (Setup).  The 8042 delivers mouse bytes on IRQ12
; with MOBF (status bit 5) set; irq_mouse_handler and the keyboard ISR both
; hand them to mouse_byte, which assembles 3-byte packets into MS_X/MS_Y
; (clamped to the 640x480 screen) and MS_BTN, and sets MS_EVT.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; mouse_enable -- pointer centred, aux port on, reporting on, IRQ12 unmasked.
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
        align   5
mouse_enable:
        ldiu    r10, #MS_IDX
        st.8    [r10], r0
        ldiu    r10, #MS_BTN
        st.8    [r10], r0
        ldiu    r10, #MS_EVT
        st.8    [r10], r0
        ldiu    r10, #MS_X
        ldi     r11, #320
        st.32   [r10], r11
        ldiu    r10, #MS_Y
        ldi     r11, #240
        st.32   [r10], r11
        ldiu    r10, #MS_ON
        ldi     r11, #1
        st.8    [r10], r11
        add     r10, r14, #PS2_STAT
        ldi     r11, #0xA8              ; enable the aux (mouse) port
        st.8    [r10], r11
        ldi     r11, #0xD4              ; next data byte goes to the mouse
        st.8    [r10], r11
        add     r10, r14, #PS2_DATA
        ldi     r11, #0xF4              ; enable data reporting (ACK FAh is dropped)
        st.8    [r10], r11
        add     r10, r14, #PIC_SLAVE_DATA
        ld.8    r11, [r10]
        and     r11, r11, #0xEF         ; unmask IRQ12
        st.8    [r10], r11
        add     r10, r14, #PIC_MASTER_DATA
        ld.8    r11, [r10]
        and     r11, r11, #0xFB         ; and the cascade (IRQ2)
        st.8    [r10], r11
        ret

;----------------------------------------------------------------------------;
; mouse_disable -- reporting off, IRQ12 masked.  Clobbers: r10, r11
;----------------------------------------------------------------------------;
mouse_disable:
        ldiu    r10, #MS_ON
        st.8    [r10], r0
        add     r10, r14, #PS2_STAT
        ldi     r11, #0xD4
        st.8    [r10], r11
        add     r10, r14, #PS2_DATA
        ldi     r11, #0xF5              ; disable data reporting
        st.8    [r10], r11
        add     r10, r14, #PIC_SLAVE_DATA
        ld.8    r11, [r10]
        or      r11, r11, #0x10         ; mask IRQ12
        st.8    [r10], r11
        ret

;----------------------------------------------------------------------------;
; mouse_byte -- one byte from the mouse (r4).  Byte 0 of a packet must have
; bit 3 set and no overflow bits, which also drops ACK (FAh) and reset
; (AAh 00h) replies and resynchronises after a lost byte.
; Clobbers: r5, r6, r10-r12
;----------------------------------------------------------------------------;
mouse_byte:
        ldiu    r10, #MS_IDX
        ld.8    r11, [r10]
        cmp     r11, r0
        bne     msb_1
        and     r12, r4, #0x08
        cmp     r12, r0
        beq     msb_drop
        and     r12, r4, #0xC0
        cmp     r12, r0
        bne     msb_drop
        ldiu    r12, #MS_PKT
        st.8    [r12], r4
        ldi     r11, #1
        st.8    [r10], r11
        ret
msb_1:
        ldi     r12, #1
        cmp     r11, r12
        bne     msb_2
        ldiu    r12, #MS_PKT
        st.8    [r12 + 1], r4
        ldi     r11, #2
        st.8    [r10], r11
        ret
msb_2:
        st.8    [r10], r0               ; the next byte starts a packet
        ldiu    r12, #MS_ON
        ld.8    r11, [r12]
        cmp     r11, r0
        beq     msb_drop
        ldiu    r12, #MS_PKT
        ld.8    r5, [r12]               ; flags
        ld.8    r6, [r12 + 1]           ; dx (9-bit two's complement with flags bit 4)
        and     r11, r5, #0x10
        cmp     r11, r0
        beq     msb_dx_pos
        ldi     r11, #256
        sub     r6, r6, r11
msb_dx_pos:
        mov     r12, r4                 ; dy (sign in flags bit 5), up = positive
        and     r11, r5, #0x20
        cmp     r11, r0
        beq     msb_dy_pos
        ldi     r11, #256
        sub     r12, r12, r11
msb_dy_pos:
        ldiu    r10, #MS_X
        lds.32  r11, [r10]
        add     r11, r11, r6
        cmp     r11, r0
        bge     msb_x_lo
        ldi     r11, #0
msb_x_lo:
        ldi     r6, #MS_XMAX
        cmp     r11, r6
        blt     msb_x_hi
        mov     r11, r6
msb_x_hi:
        st.32   [r10], r11
        ldiu    r10, #MS_Y
        lds.32  r11, [r10]
        sub     r11, r11, r12
        cmp     r11, r0
        bge     msb_y_lo
        ldi     r11, #0
msb_y_lo:
        ldi     r6, #MS_YMAX
        cmp     r11, r6
        blt     msb_y_hi
        mov     r11, r6
msb_y_hi:
        st.32   [r10], r11
        and     r11, r5, #7
        ldiu    r10, #MS_BTN
        st.8    [r10], r11
        ldiu    r10, #MS_EVT
        ldi     r11, #1
        st.8    [r10], r11
msb_drop:
        ret
