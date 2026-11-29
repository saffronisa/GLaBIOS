;----------------------------------------------------------------------------;
; basic.asm - BIOS
; ROM BASIC — line-numbered integer BASIC (INT 18h, Esc at the boot menu)
;
; Invoked by INT_18_PROC in boot.asm as: call bas_entry (never returns: BOOT
; leaves through the bootstrap, everything else comes back to the prompt).
;
; Language (keywords and variables are case-insensitive; ':' separates
; statements; numbers are 64-bit signed integers):
;   10 PRINT "HI"     a line with a number is stored (replaces that line);
;   10                a number alone deletes the line
;   PRINT / ?         strings, expressions; ';' joins, ',' tabs (14 cols),
;                     a trailing ';' or ',' keeps the cursor on the line
;   INPUT ["text";] v       LET v = e  /  v = e      (variables A-Z)
;   GOTO n  GOSUB n  RETURN  IF e THEN n | statement  FOR v = a TO b [STEP s]
;   NEXT [v]  END  STOP  REM / '   POKE a, v   CLS
;   LIST [n | n- | -m | n-m]   RUN [n]   NEW   HELP
;   BOOT              the boot menu (Esc comes back here); BOOT n boots
;                     menu entry n directly
;   expressions:  + - * / MOD, unary -, ( ), = <> < > <= >= (true = -1),
;                 PEEK(a)  ABS(e)  RND(n) (1..n)
;   Break:  Ctrl-C or Ctrl-Break (Ctrl+Scroll Lock) stops RUN and LIST.
;
; Program store: one contiguous, sorted list of records
;   [line number : u16][text ...][0]      ended by a line number of 0
; kept as typed, so LIST shows it back; statements are parsed when run.
;
; Errors, Break and END return to the prompt by restoring the stack pointer
; saved at entry (BAS_SAVED_SP), whatever depth they happen at.
;
; Registers while interpreting (the console helpers leave r20-r24 and
; r27-r31 alone; they clobber r5-r13, r25, r26):
;   r20 = current line record (0 = direct mode)
;   r21 = text pointer
;   r22 = control stack pointer (GOSUB / FOR frames, grows up)
;   r23 = expression result
;   r27 = 1 while a program runs
;   r31 = 1: r21 points at the start of a statement to run next (GOTO, IF..THEN)
;   r24, r28-r30 = scratch inside routines
;----------------------------------------------------------------------------;

BAS_PROG_BASE   equ     0x00001000      ; program records
BAS_PROG_END    equ     0x00002000      ; limit (4 KiB)
BAS_VAR_BASE    equ     0x00002000      ; 26 x 64-bit variables A-Z
BAS_IBUF        equ     0x00003000      ; direct-mode line (128 bytes)
BAS_IBUF2       equ     0x00003080      ; INPUT answers (64 bytes)
BAS_IBUF_LEN    equ     128
BAS_IBUF2_LEN   equ     64
BAS_NUMBUF      equ     0x000030C0      ; decimal conversion (24 bytes)
BAS_SAVED_SP    equ     0x000030E0      ; u64: r2 at the prompt
BAS_RND_SEED    equ     0x000030E8      ; u64
BAS_STACK_BASE  equ     0x00003200      ; control stack
BAS_STACK_END   equ     0x00003400

; Control stack frames, all 48 bytes, type first:
;   GOSUB  [1][return record][return text]
;   FOR    [2][variable][limit][step][loop record][loop text]
BAS_FRM_GOSUB   equ     1
BAS_FRM_FOR     equ     2
BAS_FRAME_SZ    equ     48

        align   5
;----------------------------------------------------------------------------;
; bas_entry — ROM BASIC main entry
;----------------------------------------------------------------------------;
bas_entry:
        ldiu    r10, #BAS_SAVED_SP
        st.64   [r10], r2               ; the prompt's stack depth
        call    bas_banner
        call    bas_new_impl
        ldiu    r10, #BAS_RND_SEED
        ldiu    r11, #0x2545F4
        st.64   [r10], r11

; Back to the prompt: errors, Break, END and finished programs land here.
bas_ready:
        ldiu    r10, #BAS_SAVED_SP
        ld.64   r2, [r10]
        ldiu    r14, #PLATFORM_BASE
        ldi     r20, #0
        ldi     r27, #0
        ldi     r31, #0
        ldiu    r9, #str_bas_ok
        call    bas_puts
bas_prompt:
        ldiu    r9, #BAS_IBUF
        ldi     r8, #BAS_IBUF_LEN
        call    bas_readline            ; r5 = length
        cmp     r5, r0
        beq     bas_prompt
        ldiu    r21, #BAS_IBUF
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x30
        cmp     r24, r10
        blt     bas_direct
        ldi     r10, #0x3A
        cmp     r24, r10
        bge     bas_direct
        call    bas_store_line          ; a numbered line: store it, no "Ok"
        bra     bas_prompt
bas_direct:
        ldi     r20, #0                 ; direct mode
        ldiu    r22, #BAS_STACK_BASE
        call    bas_execute
        bra     bas_ready

;----------------------------------------------------------------------------;
; bas_execute — run statements from r20/r21 until the text (direct mode) or
; the program ends.  END/STOP/errors leave through bas_ready instead.
;----------------------------------------------------------------------------;
bas_execute:
        push    r1
bas_ex_stmt:
        call    bas_check_break
        ldi     r31, #0
        call    bas_exec_stmt
        cmp     r31, r0
        bne     bas_ex_stmt             ; GOTO / THEN: a statement starts at r21
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x3A              ; ':'
        cmp     r24, r10
        bne     bas_ex_eol
        add     r21, r21, #1
        bra     bas_ex_stmt
bas_ex_eol:
        cmp     r24, r0
        bne     bas_err_syntax
        cmp     r20, r0
        beq     bas_ex_done             ; direct mode: done
        add     r20, r21, #1            ; next record follows the 0
        ld.16   r10, [r20]
        cmp     r10, r0
        beq     bas_ex_done             ; end of program
        add     r21, r20, #2
        bra     bas_ex_stmt
bas_ex_done:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_exec_stmt — one statement at r21
;----------------------------------------------------------------------------;
bas_exec_stmt:
        push    r1
        push    r28
        push    r29
        call    bas_skip_sp
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_es_ret              ; empty statement
        ldi     r10, #0x3A
        cmp     r24, r10
        beq     bas_es_ret              ; empty statement before ':'
        ldi     r10, #0x27              ; ' = REM
        cmp     r24, r10
        beq     bas_st_rem_go
        ldiu    r28, #bas_stmt_tab
bas_es_scan:
        ld.32   r29, [r28]
        cmp     r29, r0
        beq     bas_es_let              ; no keyword: v = e
        add     r9, r28, #4
        call    bas_kw
        cmp     r5, r0
        bne     bas_es_call
        add     r28, r28, #12
        bra     bas_es_scan
bas_es_call:
        call    r29
        bra     bas_es_ret
bas_es_let:
        call    bas_st_let
        bra     bas_es_ret
bas_st_rem_go:
        call    bas_st_rem
bas_es_ret:
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Statements.  In: r21 just past the keyword.  Out: r21 after the statement.
;----------------------------------------------------------------------------;
bas_st_rem:                             ; REM: rest of the line
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_st_rem_done
        add     r21, r21, #1
        bra     bas_st_rem
bas_st_rem_done:
        ret

bas_st_let:
        push    r1
        call    bas_var_name            ; r24 = variable index
        push    r24
        ldi     r9, #0x3D               ; '='
        call    bas_expect
        call    bas_eval
        pop     r24
        call    bas_var_set
        pop     r1
        ret

bas_st_print:
        push    r1
        ldi     r28, #1                 ; newline at the end unless ; or ,
bas_pr_item:
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_stmt_end
        cmp     r5, r0
        bne     bas_pr_end
        ldi     r28, #1
        ldi     r10, #0x3B              ; ';'
        cmp     r24, r10
        beq     bas_pr_semi
        ldi     r10, #0x2C              ; ','
        cmp     r24, r10
        beq     bas_pr_comma
        ldi     r10, #0x22              ; '"'
        cmp     r24, r10
        beq     bas_pr_str
        call    bas_eval
        mov     r9, r23
        call    bas_print_num
        bra     bas_pr_item
bas_pr_semi:
        add     r21, r21, #1
        ldi     r28, #0
        bra     bas_pr_item
bas_pr_comma:
        add     r21, r21, #1
        ldi     r28, #0
bas_pr_tab:                             ; to the next 14-column zone
        ldi     r5, #0x20
        call    bas_putc
        ldiu    r10, #BDA_VID_COL
        ld.8    r10, [r10]
        ldi     r11, #14
        mod     r10, r10, r11
        cmp     r10, r0
        bne     bas_pr_tab
        bra     bas_pr_item
bas_pr_str:
        add     r21, r21, #1
bas_pr_str_ch:
        ld.8    r5, [r21]
        cmp     r5, r0
        beq     bas_pr_item             ; unterminated string: line end
        add     r21, r21, #1
        ldi     r10, #0x22
        cmp     r5, r10
        beq     bas_pr_item
        call    bas_putc
        bra     bas_pr_str_ch
bas_pr_end:
        cmp     r28, r0
        beq     bas_pr_done
        call    bas_newline
bas_pr_done:
        pop     r1
        ret

bas_st_input:
        push    r1
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x22
        cmp     r24, r10
        bne     bas_in_var
        add     r21, r21, #1            ; prompt text
bas_in_prompt:
        ld.8    r5, [r21]
        cmp     r5, r0
        beq     bas_err_syntax
        add     r21, r21, #1
        ldi     r10, #0x22
        cmp     r5, r10
        beq     bas_in_sep
        call    bas_putc
        bra     bas_in_prompt
bas_in_sep:
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x3B
        cmp     r24, r10
        beq     bas_in_sep_skip
        ldi     r10, #0x2C
        cmp     r24, r10
        bne     bas_err_syntax
bas_in_sep_skip:
        add     r21, r21, #1
bas_in_var:
        call    bas_var_name            ; r24 = index
        push    r24
bas_in_ask:
        ldi     r5, #0x3F               ; '? '
        call    bas_putc
        ldi     r5, #0x20
        call    bas_putc
        ldiu    r9, #BAS_IBUF2
        ldi     r8, #BAS_IBUF2_LEN
        call    bas_readline
        push    r21
        ldiu    r21, #BAS_IBUF2
        call    bas_skip_sp
        ldi     r29, #1                 ; sign
        ld.8    r24, [r21]
        ldi     r10, #0x2D
        cmp     r24, r10
        bne     bas_in_digits
        ldi     r29, #-1
        add     r21, r21, #1
bas_in_digits:
        ld.8    r24, [r21]
        ldi     r10, #0x30
        cmp     r24, r10
        blt     bas_in_redo
        ldi     r10, #0x3A
        cmp     r24, r10
        bge     bas_in_redo
        call    bas_number              ; r23
        call    bas_skip_sp
        ld.8    r24, [r21]
        cmp     r24, r0
        bne     bas_in_redo
        pop     r21
        mul     r23, r23, r29
        pop     r24
        call    bas_var_set
        pop     r1
        ret
bas_in_redo:
        pop     r21
        ldiu    r9, #str_bas_redo
        call    bas_puts
        bra     bas_in_ask

bas_st_goto:
        push    r1
        call    bas_eval
        call    bas_goto_line
        pop     r1
        ret

; r23 = line number: continue there (any mode; direct GOTO starts the program)
bas_goto_line:
        push    r1
        call    bas_find_line           ; r5 = record or 0
        cmp     r5, r0
        beq     bas_err_undef
        mov     r20, r5
        add     r21, r20, #2
        ldi     r27, #1
        ldi     r31, #1
        pop     r1
        ret

bas_st_gosub:
        push    r1
        call    bas_eval                ; r23 = target, r21 = return text
        ldiu    r10, #(BAS_STACK_END - BAS_FRAME_SZ)
        cmp     r22, r10
        bgeu    bas_err_nesting
        ldi     r10, #BAS_FRM_GOSUB
        st.64   [r22], r10
        st.64   [r22 + 8], r20
        st.64   [r22 + 16], r21
        add     r22, r22, #BAS_FRAME_SZ
        call    bas_goto_line
        pop     r1
        ret

bas_st_return:
        push    r1
bas_ret_pop:                            ; drop FOR frames above the GOSUB
        ldiu    r10, #BAS_STACK_BASE
        cmp     r22, r10
        beq     bas_err_return
        sub     r10, r22, #BAS_FRAME_SZ
        ld.64   r11, [r10]
        ldi     r12, #BAS_FRM_GOSUB
        cmp     r11, r12
        beq     bas_ret_found
        mov     r22, r10                ; a FOR frame: drop it
        bra     bas_ret_pop
bas_ret_found:
        ld.64   r20, [r10 + 8]
        ld.64   r21, [r10 + 16]
        mov     r22, r10
        pop     r1
        ret

; FOR v = a TO b [STEP s]
bas_st_for:
        push    r1
        call    bas_var_name
        mov     r29, r24                ; variable
        ldi     r9, #0x3D
        call    bas_expect
        call    bas_eval
        mov     r24, r29
        call    bas_var_set             ; v = a
        ldiu    r9, #kw_to
        call    bas_kw
        cmp     r5, r0
        beq     bas_err_syntax
        call    bas_eval
        push    r23                     ; limit
        ldi     r23, #1                 ; default step
        ldiu    r9, #kw_step
        call    bas_kw
        cmp     r5, r0
        beq     bas_for_frame
        call    bas_eval
bas_for_frame:
        pop     r28                     ; r28 = limit, r23 = step
        ; a FOR frame for the same variable is reused (and everything above it dropped)
        ldiu    r10, #BAS_STACK_BASE
bas_for_find:
        cmp     r10, r22
        bgeu    bas_for_push
        ld.64   r11, [r10]
        ldi     r12, #BAS_FRM_FOR
        cmp     r11, r12
        bne     bas_for_skip
        ld.64   r11, [r10 + 8]
        cmp     r11, r29
        bne     bas_for_skip
        mov     r22, r10                ; same variable: replace from here
        bra     bas_for_push
bas_for_skip:
        add     r10, r10, #BAS_FRAME_SZ
        bra     bas_for_find
bas_for_push:
        ldiu    r10, #(BAS_STACK_END - BAS_FRAME_SZ)
        cmp     r22, r10
        bgeu    bas_err_nesting
        ldi     r10, #BAS_FRM_FOR
        st.64   [r22], r10
        st.64   [r22 + 8], r29
        st.64   [r22 + 16], r28
        st.64   [r22 + 24], r23
        st.64   [r22 + 32], r20
        st.64   [r22 + 40], r21
        add     r22, r22, #BAS_FRAME_SZ
        pop     r1
        ret

; NEXT [v]
bas_st_next:
        push    r1
        ldi     r29, #-1                ; any variable
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_stmt_end
        cmp     r5, r0
        bne     bas_next_find
        call    bas_var_name
        mov     r29, r24
bas_next_find:
        ldiu    r10, #BAS_STACK_BASE
        cmp     r22, r10
        beq     bas_err_next
        sub     r10, r22, #BAS_FRAME_SZ ; the top frame must be a FOR frame
        ld.64   r11, [r10]
        ldi     r12, #BAS_FRM_FOR
        cmp     r11, r12
        bne     bas_err_next
        ld.64   r24, [r10 + 8]
        cmp     r29, r0
        blt     bas_next_step
        cmp     r24, r29
        beq     bas_next_step
        mov     r22, r10                ; inner loop of another variable: drop it
        bra     bas_next_find
bas_next_step:
        mov     r28, r10                ; frame
        call    bas_var_get             ; r23 = v
        ld.64   r11, [r28 + 24]         ; step
        add     r23, r23, r11
        call    bas_var_set             ; (clobbers r10, r11)
        ld.64   r11, [r28 + 24]
        ld.64   r10, [r28 + 16]         ; limit
        cmp     r11, r0
        blt     bas_next_down
        cmp     r10, r23
        blt     bas_next_done           ; limit < v: finished
        bra     bas_next_loop
bas_next_down:
        cmp     r23, r10
        blt     bas_next_done           ; v < limit: finished
bas_next_loop:
        ld.64   r20, [r28 + 32]
        ld.64   r21, [r28 + 40]         ; continue after the FOR statement
        pop     r1
        ret
bas_next_done:
        mov     r22, r28                ; pop the frame, carry on after NEXT
        pop     r1
        ret

; IF e THEN n | statement      (IF e GOTO n works too)
bas_st_if:
        push    r1
        call    bas_eval
        mov     r29, r23
        ldiu    r9, #kw_then
        call    bas_kw
        cmp     r5, r0
        bne     bas_if_have
        ldiu    r9, #kw_goto
        call    bas_kw
        cmp     r5, r0
        beq     bas_err_syntax
bas_if_have:
        cmp     r29, r0
        beq     bas_if_false
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x30
        cmp     r24, r10
        blt     bas_if_stmt
        ldi     r10, #0x3A
        cmp     r24, r10
        bge     bas_if_stmt
        call    bas_number
        call    bas_goto_line
        pop     r1
        ret
bas_if_stmt:
        ldi     r31, #1                 ; run the statement after THEN
        pop     r1
        ret
bas_if_false:                           ; skip the rest of the line
        call    bas_st_rem
        pop     r1
        ret

bas_st_end:
        bra     bas_ready

bas_st_stop:
        ldiu    r9, #str_bas_break
        call    bas_puts
        call    bas_in_line
        bra     bas_ready

bas_st_cls:
        push    r1
        ldi     r7, #0
        call    bios_vid_cls
        pop     r1
        ret

bas_st_poke:
        push    r1
        call    bas_eval
        push    r23
        ldi     r9, #0x2C
        call    bas_expect
        call    bas_eval
        pop     r10
        st.8    [r10], r23
        pop     r1
        ret

bas_st_new:
        call    bas_new_impl
        bra     bas_ready

bas_st_run:
        push    r1
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_clear_vars
        ldiu    r22, #BAS_STACK_BASE
        call    bas_is_stmt_end
        cmp     r5, r0
        bne     bas_run_first
        call    bas_eval                ; RUN n
        call    bas_goto_line
        pop     r1
        ret
bas_run_first:
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r10, [r20]
        cmp     r10, r0
        beq     bas_run_empty
        add     r21, r20, #2
        ldi     r27, #1
        ldi     r31, #1
bas_run_empty:
        pop     r1
        ret

; LIST [n | n- | -m | n-m]
bas_st_list:
        push    r1
        ldi     r28, #0                 ; from
        ldiu    r29, #0xFFFF            ; to
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_digit
        cmp     r5, r0
        beq     bas_list_dash
        call    bas_number
        mov     r28, r23
        mov     r29, r23
        call    bas_skip_sp
        ld.8    r24, [r21]
bas_list_dash:
        ldi     r10, #0x2D
        cmp     r24, r10
        bne     bas_list_go
        add     r21, r21, #1
        ldiu    r29, #0xFFFF
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_digit
        cmp     r5, r0
        beq     bas_list_go
        call    bas_number
        mov     r29, r23
bas_list_go:
        push    r21
        ldiu    r30, #BAS_PROG_BASE
bas_list_rec:
        ld.16   r9, [r30]
        cmp     r9, r0
        beq     bas_list_end
        cmp     r9, r28
        blt     bas_list_skip
        cmp     r29, r9
        blt     bas_list_end
        call    bas_check_break
        call    bas_print_uint          ; line number
        ldi     r5, #0x20
        call    bas_putc
        add     r30, r30, #2
bas_list_ch:
        ld.8    r5, [r30]
        add     r30, r30, #1
        cmp     r5, r0
        beq     bas_list_eol
        call    bas_putc
        bra     bas_list_ch
bas_list_eol:
        call    bas_newline
        bra     bas_list_rec
bas_list_skip:
        add     r30, r30, #2
bas_list_skip_ch:
        ld.8    r10, [r30]
        add     r30, r30, #1
        cmp     r10, r0
        bne     bas_list_skip_ch
        bra     bas_list_rec
bas_list_end:
        pop     r21
        pop     r1
        ret

bas_st_help:
        push    r1
        ldiu    r9, #str_bas_help
        call    bas_puts
        pop     r1
        ret

; BOOT       the boot menu (Esc there comes back to BASIC)
; BOOT n     boot menu entry n
bas_st_boot:
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_stmt_end
        cmp     r5, r0
        bne     bas_boot_menu
        call    bas_eval
        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r10, [r10]
        cmp     r23, r0
        beq     bas_err_noentry
        blt     bas_err_noentry
        cmp     r10, r23
        blt     bas_err_noentry
        ldiu    r9, #str_bas_booting
        call    bas_puts
        sub     r5, r23, #1
        call    boot_from_entry         ; returns only if nothing booted
        bra     bas_boot_failed
bas_boot_menu:
        call    draw_split_menu         ; r5 = entry, FFh = Esc, FEh = Setup
        ldi     r10, #0xFE
        cmp     r5, r10
        bne     bas_boot_not_setup
        call    setup_main              ; r5 = 2: settings saved
        ldi     r10, #2
        cmp     r5, r10
        bne     bas_boot_back
        jmp     bios_warm_reboot
bas_boot_not_setup:
        ldi     r10, #0xFF
        cmp     r5, r10
        beq     bas_boot_back
        call    boot_from_entry
bas_boot_failed:
        call    bas_banner
        ldiu    r9, #str_bas_noboot
        call    bas_puts
        bra     bas_ready
bas_boot_back:
        call    bas_banner
        bra     bas_ready

;----------------------------------------------------------------------------;
; Expressions: r21 = text, out r23 = value
;   rel := add [(= <> < > <= >=) add]      true = -1, false = 0
;   add := mul {(+ | -) mul}
;   mul := unary {(* | / | MOD) unary}
;   unary := - unary | primary
;   primary := number | variable | ( rel ) | PEEK( ) | ABS( ) | RND( )
;----------------------------------------------------------------------------;
bas_eval:
        push    r1
        push    r28
        push    r29
        call    bas_eval_add
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r29, #0                 ; relation bits: 1 <, 2 =, 4 >
bas_rel_op:                             ; < = > in any combination: <= >= <> =< =>
        ld.8    r24, [r21]
        ldi     r11, #1
        ldi     r10, #0x3C              ; '<'
        cmp     r24, r10
        beq     bas_rel_bit
        ldi     r11, #2
        ldi     r10, #0x3D              ; '='
        cmp     r24, r10
        beq     bas_rel_bit
        ldi     r11, #4
        ldi     r10, #0x3E              ; '>'
        cmp     r24, r10
        bne     bas_rel_have
bas_rel_bit:
        or      r29, r29, r11
        add     r21, r21, #1
        bra     bas_rel_op
bas_rel_have:
        cmp     r29, r0
        beq     bas_eval_ret
        mov     r28, r23                ; left
        push    r29
        call    bas_eval_add            ; right
        pop     r29
        ldi     r10, #0                 ; result bits of the comparison
        cmp     r28, r23
        bge     bas_rel_ge
        ldi     r10, #1                 ; left < right
        bra     bas_rel_test
bas_rel_ge:
        beq     bas_rel_isq
        ldi     r10, #4                 ; left > right
        bra     bas_rel_test
bas_rel_isq:
        ldi     r10, #2                 ; equal
bas_rel_test:
        and     r10, r10, r29
        ldi     r23, #0
        cmp     r10, r0
        beq     bas_eval_ret
        ldi     r23, #-1
bas_eval_ret:
        pop     r29
        pop     r28
        pop     r1
        ret

bas_eval_add:
        push    r1
        push    r28
        call    bas_eval_mul
        mov     r28, r23
bas_add_loop:
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x2B              ; '+'
        cmp     r24, r10
        beq     bas_add_plus
        ldi     r10, #0x2D              ; '-'
        cmp     r24, r10
        beq     bas_add_minus
        mov     r23, r28
        pop     r28
        pop     r1
        ret
bas_add_plus:
        add     r21, r21, #1
        call    bas_eval_mul
        add     r28, r28, r23
        bra     bas_add_loop
bas_add_minus:
        add     r21, r21, #1
        call    bas_eval_mul
        sub     r28, r28, r23
        bra     bas_add_loop

bas_eval_mul:
        push    r1
        push    r28
        call    bas_eval_unary
        mov     r28, r23
bas_mul_loop:
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x2A              ; '*'
        cmp     r24, r10
        beq     bas_mul_star
        ldi     r10, #0x2F              ; '/'
        cmp     r24, r10
        beq     bas_mul_div
        ldiu    r9, #kw_mod
        call    bas_kw
        cmp     r5, r0
        bne     bas_mul_mod
        mov     r23, r28
        pop     r28
        pop     r1
        ret
bas_mul_star:
        add     r21, r21, #1
        call    bas_eval_unary
        mul     r28, r28, r23
        bra     bas_mul_loop
bas_mul_div:
        add     r21, r21, #1
        call    bas_eval_unary
        cmp     r23, r0
        beq     bas_err_div0
        div     r28, r28, r23
        bra     bas_mul_loop
bas_mul_mod:
        call    bas_eval_unary
        cmp     r23, r0
        beq     bas_err_div0
        mod     r28, r28, r23
        bra     bas_mul_loop

bas_eval_unary:
        push    r1
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x2D
        cmp     r24, r10
        bne     bas_un_plain
        add     r21, r21, #1
        call    bas_eval_unary
        sub     r23, r0, r23
        pop     r1
        ret
bas_un_plain:
        call    bas_eval_primary
        pop     r1
        ret

bas_eval_primary:
        push    r1
        call    bas_skip_sp
        ld.8    r24, [r21]
        call    bas_is_digit
        cmp     r5, r0
        beq     bas_prim_paren
        call    bas_number
        pop     r1
        ret
bas_prim_paren:
        ldi     r10, #0x28              ; '('
        cmp     r24, r10
        bne     bas_prim_fn
        add     r21, r21, #1
        call    bas_eval
        ldi     r9, #0x29
        call    bas_expect
        pop     r1
        ret
bas_prim_fn:
        ldiu    r9, #kw_peek
        call    bas_kw
        cmp     r5, r0
        bne     bas_fn_peek
        ldiu    r9, #kw_abs
        call    bas_kw
        cmp     r5, r0
        bne     bas_fn_abs
        ldiu    r9, #kw_rnd
        call    bas_kw
        cmp     r5, r0
        bne     bas_fn_rnd
        call    bas_var_name            ; a variable
        call    bas_var_get
        pop     r1
        ret
bas_fn_peek:
        call    bas_fn_arg
        ld.8    r23, [r23]
        pop     r1
        ret
bas_fn_abs:
        call    bas_fn_arg
        cmp     r23, r0
        bge     bas_fn_abs_done
        sub     r23, r0, r23
bas_fn_abs_done:
        pop     r1
        ret
bas_fn_rnd:                             ; RND(n): 1..n (xorshift)
        call    bas_fn_arg
        ldiu    r10, #BAS_RND_SEED
        ld.64   r11, [r10]
        shl     r12, r11, #13
        xor     r11, r11, r12
        shr     r12, r11, #7
        xor     r11, r11, r12
        shl     r12, r11, #17
        xor     r11, r11, r12
        st.64   [r10], r11
        cmp     r23, r0
        beq     bas_err_func
        blt     bas_err_func
        shr     r11, r11, #1            ; non-negative
        mod     r11, r11, r23
        add     r23, r11, #1
        pop     r1
        ret

; ( expr ) after a function name
bas_fn_arg:
        push    r1
        ldi     r9, #0x28
        call    bas_expect
        call    bas_eval
        ldi     r9, #0x29
        call    bas_expect
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Lexical helpers
;----------------------------------------------------------------------------;
bas_skip_sp:                            ; r21 past spaces
        ld.8    r10, [r21]
        ldi     r11, #0x20
        cmp     r10, r11
        bne     bas_skip_done
        add     r21, r21, #1
        bra     bas_skip_sp
bas_skip_done:
        ret

; r24 = char: r5 = 1 if it ends a statement (0 or ':'), else 0
bas_is_stmt_end:
        ldi     r5, #1
        cmp     r24, r0
        beq     bas_ise_done
        ldi     r10, #0x3A
        cmp     r24, r10
        beq     bas_ise_done
        ldi     r5, #0
bas_ise_done:
        ret

; r24 = char: r5 = 1 for '0'-'9'
bas_is_digit:
        ldi     r5, #0
        ldi     r10, #0x30
        cmp     r24, r10
        blt     bas_isd_done
        ldi     r10, #0x3A
        cmp     r24, r10
        bge     bas_isd_done
        ldi     r5, #1
bas_isd_done:
        ret

; decimal digits at r21 -> r23 (r21 past them)
bas_number:
        ldi     r23, #0
bas_num_loop:
        ld.8    r10, [r21]
        ldi     r11, #0x30
        cmp     r10, r11
        blt     bas_num_done
        ldi     r11, #0x3A
        cmp     r10, r11
        bge     bas_num_done
        ldi     r11, #10
        mul     r23, r23, r11
        sub     r10, r10, #0x30
        add     r23, r23, r10
        add     r21, r21, #1
        bra     bas_num_loop
bas_num_done:
        ret

; keyword r9 (upper case, 0-terminated) at r21 after spaces, any case:
; r5 = 1 and r21 past it, or r5 = 0 and r21 unchanged
bas_kw:
        push    r1
        call    bas_skip_sp
        mov     r11, r21
bas_kw_loop:
        ld.8    r12, [r9]
        cmp     r12, r0
        beq     bas_kw_yes
        ld.8    r10, [r11]
        ldi     r5, #0x61
        cmp     r10, r5
        blt     bas_kw_cmp
        ldi     r5, #0x7B
        cmp     r10, r5
        bge     bas_kw_cmp
        sub     r10, r10, #0x20
bas_kw_cmp:
        cmp     r10, r12
        bne     bas_kw_no
        add     r9, r9, #1
        add     r11, r11, #1
        bra     bas_kw_loop
bas_kw_yes:
        mov     r21, r11
        ldi     r5, #1
        pop     r1
        ret
bas_kw_no:
        ldi     r5, #0
        pop     r1
        ret

; expect character r9 (after spaces), else syntax error
bas_expect:
        push    r1
        call    bas_skip_sp
        ld.8    r10, [r21]
        cmp     r10, r9
        bne     bas_err_syntax
        add     r21, r21, #1
        pop     r1
        ret

; variable name A-Z (any case) -> r24 = index 0-25
bas_var_name:
        push    r1
        call    bas_skip_sp
        ld.8    r24, [r21]
        ldi     r10, #0x61
        cmp     r24, r10
        blt     bas_vn_upper
        sub     r24, r24, #0x20
bas_vn_upper:
        ldi     r10, #0x41
        cmp     r24, r10
        blt     bas_err_syntax
        ldi     r10, #0x5B
        cmp     r24, r10
        bge     bas_err_syntax
        sub     r24, r24, #0x41
        add     r21, r21, #1
        pop     r1
        ret

bas_var_get:                            ; r23 = var[r24]
        shl     r10, r24, #3
        ldiu    r11, #BAS_VAR_BASE
        add     r10, r10, r11
        ld.64   r23, [r10]
        ret

bas_var_set:                            ; var[r24] = r23
        shl     r10, r24, #3
        ldiu    r11, #BAS_VAR_BASE
        add     r10, r10, r11
        st.64   [r10], r23
        ret

;----------------------------------------------------------------------------;
; Program store
;----------------------------------------------------------------------------;
; r23 = line number -> r5 = its record or 0
bas_find_line:
        ldiu    r10, #BAS_PROG_BASE
bas_fl_rec:
        ld.16   r11, [r10]
        cmp     r11, r0
        beq     bas_fl_none
        cmp     r11, r23
        beq     bas_fl_found
        add     r10, r10, #2
bas_fl_skip:
        ld.8    r11, [r10]
        add     r10, r10, #1
        cmp     r11, r0
        bne     bas_fl_skip
        bra     bas_fl_rec
bas_fl_found:
        mov     r5, r10
        ret
bas_fl_none:
        ldi     r5, #0
        ret

; r5 = the end marker (line number 0)
bas_prog_end:
        ldiu    r5, #BAS_PROG_BASE
bas_pe_rec:
        ld.16   r10, [r5]
        cmp     r10, r0
        beq     bas_pe_done
        add     r5, r5, #2
bas_pe_skip:
        ld.8    r10, [r5]
        add     r5, r5, #1
        cmp     r10, r0
        bne     bas_pe_skip
        bra     bas_pe_rec
bas_pe_done:
        ret

; BAS_IBUF = "n text": store, replace or (empty text) delete line n
bas_store_line:
        push    r1
        call    bas_number              ; r23 = n, r21 past it
        cmp     r23, r0
        beq     bas_err_syntax
        ldiu    r10, #65529
        cmp     r10, r23
        blt     bas_err_syntax
        mov     r28, r23                ; line number
        call    bas_skip_sp
        mov     r29, r21                ; text
        ; delete line n if present
        call    bas_find_line
        cmp     r5, r0
        beq     bas_sl_insert
        mov     r30, r5                 ; record
        add     r10, r30, #2
bas_sl_del_len:
        ld.8    r11, [r10]
        add     r10, r10, #1
        cmp     r11, r0
        bne     bas_sl_del_len          ; r10 = next record
        mov     r24, r10
        call    bas_prog_end            ; (clobbers r10)
        add     r11, r5, #2             ; end of store (past the marker)
bas_sl_del_copy:                        ; [r24, r11) -> r30
        cmp     r24, r11
        bgeu    bas_sl_insert
        ld.8    r12, [r24]
        st.8    [r30], r12
        add     r24, r24, #1
        add     r30, r30, #1
        bra     bas_sl_del_copy
bas_sl_insert:
        ld.8    r10, [r29]
        cmp     r10, r0
        beq     bas_sl_done             ; number alone: deleted (or nothing)
        mov     r10, r29                ; text length + 3 = record size
bas_sl_len:
        ld.8    r11, [r10]
        add     r10, r10, #1
        cmp     r11, r0
        bne     bas_sl_len
        sub     r30, r10, r29
        add     r30, r30, #2            ; r30 = record size (2 + text + 0)
        call    bas_prog_end
        add     r11, r5, #2             ; end of store
        add     r12, r11, r30
        ldiu    r10, #BAS_PROG_END
        cmp     r10, r12
        blt     bas_err_memory
        ; insertion point: the first record with a larger number (or the end)
        ldiu    r10, #BAS_PROG_BASE
bas_sl_pos:
        ld.16   r12, [r10]
        cmp     r12, r0
        beq     bas_sl_open
        cmp     r28, r12
        blt     bas_sl_open
        add     r10, r10, #2
bas_sl_pos_skip:
        ld.8    r12, [r10]
        add     r10, r10, #1
        cmp     r12, r0
        bne     bas_sl_pos_skip
        bra     bas_sl_pos
bas_sl_open:                            ; move [r10, r11) up by r30, from the top
        cmp     r11, r10
        beq     bas_sl_write
        sub     r11, r11, #1
        ld.8    r12, [r11]
        add     r24, r11, r30
        st.8    [r24], r12
        bra     bas_sl_open
bas_sl_write:
        st.16   [r10], r28
        add     r10, r10, #2
bas_sl_copy:
        ld.8    r12, [r29]
        st.8    [r10], r12
        add     r29, r29, #1
        add     r10, r10, #1
        cmp     r12, r0
        bne     bas_sl_copy
bas_sl_done:
        pop     r1
        ret

bas_new_impl:
        push    r1
        ldiu    r10, #BAS_PROG_BASE
        st.16   [r10], r0               ; empty program
        call    bas_clear_vars
        ldiu    r22, #BAS_STACK_BASE
        pop     r1
        ret

bas_clear_vars:
        ldiu    r10, #BAS_VAR_BASE
        ldi     r11, #26
bas_cv_loop:
        st.64   [r10], r0
        add     r10, r10, #8
        sub     r11, r11, #1
        cmp     r11, r0
        bne     bas_cv_loop
        ret

;----------------------------------------------------------------------------;
; Console
;----------------------------------------------------------------------------;
bas_putc:                               ; r5 = char
        push    r1
        ldi     r7, #0
        call    bios_con_putchar
        pop     r1
        ret

bas_newline:
        push    r1
        ldi     r5, #0x0D
        call    bas_putc
        ldi     r5, #0x0A
        call    bas_putc
        pop     r1
        ret

bas_puts:                               ; r9 = 0-terminated string
        push    r1
        push    r28
        mov     r28, r9
bas_puts_loop:
        ld.8    r5, [r28]
        cmp     r5, r0
        beq     bas_puts_done
        call    bas_putc
        add     r28, r28, #1
        bra     bas_puts_loop
bas_puts_done:
        pop     r28
        pop     r1
        ret

; r9 = value, unsigned decimal
bas_print_uint:
        push    r1
        push    r28
        ldiu    r28, #(BAS_NUMBUF + 23)
        st.8    [r28], r0
        ldi     r11, #10
bas_pu_digit:
        modu    r10, r9, r11
        divu    r9, r9, r11
        add     r10, r10, #0x30
        sub     r28, r28, #1
        st.8    [r28], r10
        cmp     r9, r0
        bne     bas_pu_digit
        mov     r9, r28
        call    bas_puts
        pop     r28
        pop     r1
        ret

; r9 = signed value, PRINT style: sign or space before, space after
bas_print_num:
        push    r1
        push    r28
        mov     r28, r9
        ldi     r5, #0x20
        cmp     r28, r0
        bge     bas_pn_sign
        ldi     r5, #0x2D
        sub     r28, r0, r28
bas_pn_sign:
        call    bas_putc
        mov     r9, r28
        call    bas_print_uint
        ldi     r5, #0x20
        call    bas_putc
        pop     r28
        pop     r1
        ret

; Read a line into buffer r9 (size r8): Backspace edits, Esc clears the
; line, Ctrl-C abandons it.  Out: r5 = length (0 for an empty or abandoned line).
bas_readline:
        push    r1
        push    r28
        push    r29
        push    r30
        mov     r28, r9                 ; write pointer
        mov     r30, r9                 ; start
        sub     r8, r8, #1
        push    r8
bas_rl_key:
        call    bios_con_getchar        ; r5 = ASCII
        ldi     r10, #0x0D
        cmp     r5, r10
        beq     bas_rl_enter
        ldi     r10, #0x08
        cmp     r5, r10
        beq     bas_rl_bs
        ldi     r10, #0x1B
        cmp     r5, r10
        beq     bas_rl_esc
        ldi     r10, #0x03
        cmp     r5, r10
        beq     bas_rl_ctrlc
        ldi     r10, #0x20
        cmp     r5, r10
        blt     bas_rl_key              ; other control keys: ignored
        sub     r10, r28, r30
        ld.64   r11, [r2]               ; capacity
        cmp     r10, r11
        bge     bas_rl_key              ; full
        st.8    [r28], r5
        add     r28, r28, #1
        call    bas_putc
        bra     bas_rl_key
bas_rl_bs:
        cmp     r28, r30
        beq     bas_rl_key
        sub     r28, r28, #1
        call    bas_rubout
        bra     bas_rl_key
bas_rl_esc:
        cmp     r28, r30
        beq     bas_rl_key
        sub     r28, r28, #1
        call    bas_rubout
        bra     bas_rl_esc
bas_rl_ctrlc:
        ldi     r5, #0x5E               ; ^C
        call    bas_putc
        ldi     r5, #0x43
        call    bas_putc
        mov     r28, r30
bas_rl_enter:
        st.8    [r28], r0
        call    bas_newline
        sub     r5, r28, r30
        pop     r8
        pop     r30
        pop     r29
        pop     r28
        pop     r1
        ret

bas_rubout:                             ; back, space, back
        push    r1
        ldi     r5, #0x08
        call    bas_putc
        ldi     r5, #0x20
        call    bas_putc
        ldi     r5, #0x08
        call    bas_putc
        pop     r1
        ret

; Ctrl-Break (BIOS break flag) or Ctrl-C in the key buffer: stop.
bas_check_break:
        push    r1
        ldiu    r10, #BDA_BIOS_BREAK
        ld.8    r11, [r10]
        and     r12, r11, #KBBRK
        cmp     r12, r0
        bne     bas_brk_flag
        call    kb_buf_peek             ; r5 = scan:ascii, ZF = empty
        beq     bas_brk_none
        and     r5, r5, #0xFF
        ldi     r10, #0x03
        cmp     r5, r10
        bne     bas_brk_none
        call    kb_buf_get              ; take the Ctrl-C
        bra     bas_break
bas_brk_flag:
        and     r11, r11, #0x7F
        st.8    [r10], r11
bas_break:
        call    bas_newline
        ldiu    r9, #str_bas_break
        call    bas_puts
        call    bas_in_line
        bra     bas_ready
bas_brk_none:
        pop     r1
        ret

; " IN n" when a program line is current, then a newline
bas_in_line:
        push    r1
        cmp     r20, r0
        beq     bas_il_nl
        ldiu    r9, #str_bas_in
        call    bas_puts
        ld.16   r9, [r20]
        call    bas_print_uint
bas_il_nl:
        call    bas_newline
        pop     r1
        ret

bas_banner:
        push    r1
        ldi     r7, #ATTR_BANNER
        call    bios_vid_cls
        ldiu    r9, #str_bas_banner
        call    bas_puts
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Errors: message, " IN n", back to the prompt (stack restored there)
;----------------------------------------------------------------------------;
bas_err_syntax:   ldiu    r9, #str_err_syntax
                  bra     bas_error
bas_err_undef:    ldiu    r9, #str_err_undef
                  bra     bas_error
bas_err_return:   ldiu    r9, #str_err_return
                  bra     bas_error
bas_err_next:     ldiu    r9, #str_err_next
                  bra     bas_error
bas_err_nesting:  ldiu    r9, #str_err_nesting
                  bra     bas_error
bas_err_memory:   ldiu    r9, #str_err_memory
                  bra     bas_error
bas_err_div0:     ldiu    r9, #str_err_div0
                  bra     bas_error
bas_err_func:     ldiu    r9, #str_err_func
                  bra     bas_error
bas_err_direct:   ldiu    r9, #str_err_direct
                  bra     bas_error
bas_err_noentry:  ldiu    r9, #str_err_noentry
bas_error:
        push    r9
        call    bas_newline
        ldi     r5, #0x3F               ; '?'
        call    bas_putc
        pop     r9
        call    bas_puts
        call    bas_in_line
        bra     bas_ready

;----------------------------------------------------------------------------;
; Statement table: [handler : u32][name : 8 bytes, 0-padded]
;----------------------------------------------------------------------------;
        align   3
bas_stmt_tab:
        dl      bas_st_print
        db      "PRINT", 0, 0, 0
        dl      bas_st_print
        db      "?", 0, 0, 0, 0, 0, 0, 0
        dl      bas_st_input
        db      "INPUT", 0, 0, 0
        dl      bas_st_let
        db      "LET", 0, 0, 0, 0, 0
        dl      bas_st_goto
        db      "GOTO", 0, 0, 0, 0
        dl      bas_st_gosub
        db      "GOSUB", 0, 0, 0
        dl      bas_st_return
        db      "RETURN", 0, 0
        dl      bas_st_for
        db      "FOR", 0, 0, 0, 0, 0
        dl      bas_st_next
        db      "NEXT", 0, 0, 0, 0
        dl      bas_st_if
        db      "IF", 0, 0, 0, 0, 0, 0
        dl      bas_st_end
        db      "END", 0, 0, 0, 0, 0
        dl      bas_st_stop
        db      "STOP", 0, 0, 0, 0
        dl      bas_st_rem
        db      "REM", 0, 0, 0, 0, 0
        dl      bas_st_list
        db      "LIST", 0, 0, 0, 0
        dl      bas_st_run
        db      "RUN", 0, 0, 0, 0, 0
        dl      bas_st_new
        db      "NEW", 0, 0, 0, 0, 0
        dl      bas_st_cls
        db      "CLS", 0, 0, 0, 0, 0
        dl      bas_st_poke
        db      "POKE", 0, 0, 0, 0
        dl      bas_st_boot
        db      "BOOT", 0, 0, 0, 0
        dl      bas_st_help
        db      "HELP", 0, 0, 0, 0
        dl      0

kw_to:          asciiz  "TO"
kw_step:        asciiz  "STEP"
kw_then:        asciiz  "THEN"
kw_goto:        asciiz  "GOTO"
kw_mod:         asciiz  "MOD"
kw_peek:        asciiz  "PEEK"
kw_abs:         asciiz  "ABS"
kw_rnd:         asciiz  "RND"

str_bas_banner:
        db      "Saffron ROM BASIC", 0x0D, 0x0A
        db      "BOOT = boot menu   BOOT n = boot entry n   HELP = commands", 0x0D, 0x0A
        db      "Ctrl-C or Ctrl-Break stops a program", 0x0D, 0x0A, 0
str_bas_ok:     db      "Ok", 0x0D, 0x0A, 0
str_bas_break:  asciiz  "Break"
str_bas_in:     asciiz  " in "
str_bas_redo:   db      "?Redo from start", 0x0D, 0x0A, 0
str_bas_booting: db     "Booting...", 0x0D, 0x0A, 0
str_bas_noboot: db      "Nothing booted.", 0x0D, 0x0A, 0
str_bas_help:
        db      "10 PRINT ", 0x22, "HI", 0x22, "  stores a line (10 alone deletes it)   LIST [a-b]  RUN [n]  NEW", 0x0D, 0x0A
        db      "PRINT (?) INPUT LET GOTO GOSUB RETURN IF..THEN FOR..TO..STEP NEXT", 0x0D, 0x0A
        db      "END STOP REM (') POKE a,v CLS   functions PEEK(a) ABS(x) RND(n)", 0x0D, 0x0A
        db      "operators + - * / MOD = <> < > <= >=   variables A-Z   ':' between statements", 0x0D, 0x0A
        db      "BOOT  boot menu (Esc returns)   BOOT n  boot entry n", 0x0D, 0x0A, 0
str_err_syntax: asciiz  "Syntax error"
str_err_undef:  asciiz  "Undefined line number"
str_err_return: asciiz  "RETURN without GOSUB"
str_err_next:   asciiz  "NEXT without FOR"
str_err_nesting: asciiz "Too many nested GOSUB/FOR"
str_err_memory: asciiz  "Out of memory"
str_err_div0:   asciiz  "Division by zero"
str_err_func:   asciiz  "Illegal function call"
str_err_direct: asciiz  "Not allowed in direct mode"
str_err_noentry: asciiz "No such boot entry"

        align   5               ; bundle boundary (code after data)
