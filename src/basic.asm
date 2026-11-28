;----------------------------------------------------------------------------;
; basic.asm - BIOS
; ROM BASIC — tokenising line-mode interpreter (INT 18h)
;
; Invoked by INT_18_PROC in boot.asm as: call bas_entry
;
; Architecture (mirrors IBM 5150 Cassette BASIC subset):
;   - Tokeniser: convert keyword names to 1-byte tokens at INPUT time
;   - Line store: singly-linked list in RAM at BAS_PROG_BASE (0x1000)
;     Each node: [next:16][lineno:16][token_stream...][0x00]
;   - Variables: 26 × 16-bit integers, A–Z, at BAS_VAR_BASE (0x2000)
;   - Immediate buffer: 80-char line at BAS_IBUF (0x3000)
;   - Expression evaluator: recursive descent, integer arithmetic
;   - I/O: bios_con_putchar / bios_con_getchar (CGA + UART)
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; BASIC memory layout (all absolute flat addresses)
;----------------------------------------------------------------------------;
BAS_PROG_BASE   equ     0x00001000      ; program line store start
BAS_PROG_END    equ     0x00002000      ; program line store limit (4 KB)
BAS_VAR_BASE    equ     0x00002000      ; 26 × 2-byte integer variables A–Z
BAS_IBUF        equ     0x00003000      ; input line buffer (128 bytes)
BAS_IBUF_LEN    equ     128
BAS_BOOT_SEL    equ     0x00003100      ; selected boot device (u8, 0-based)
BAS_STACK_BASE  equ     0x00003200      ; GOSUB/FOR return stack (512 bytes)
BAS_STACK_END   equ     0x00003400

;----------------------------------------------------------------------------;
; Token codes (0x80–0x8F to avoid conflict with printable ASCII)
;----------------------------------------------------------------------------;
TOK_PRINT       equ     0x80
TOK_INPUT       equ     0x81
TOK_LET         equ     0x82
TOK_GOTO        equ     0x83
TOK_GOSUB       equ     0x84
TOK_RETURN      equ     0x85
TOK_FOR         equ     0x86
TOK_NEXT        equ     0x87
TOK_IF          equ     0x88
TOK_THEN        equ     0x89
TOK_END         equ     0x8A
TOK_LIST        equ     0x8B
TOK_RUN         equ     0x8C
TOK_NEW         equ     0x8D
TOK_CLS         equ     0x8E
TOK_PEEK        equ     0x8F
TOK_POKE        equ     0x90
TOK_REM         equ     0x91
TOK_STEP        equ     0x92
TOK_TO          equ     0x93
TOK_BOOT        equ     0x94
TOK_IBMBOOT     equ     0x95

;----------------------------------------------------------------------------;
; Node layout in program store:
;   +0  next_ptr : u16  (absolute address of next node; 0x0000 = end of list)
;   +2  line_no  : u16  (1–9999)
;   +4  tokens   : bytes (token stream, null-terminated)
;----------------------------------------------------------------------------;
BAS_NODE_NEXT   equ     0
BAS_NODE_LINENO equ     2
BAS_NODE_TOKENS equ     4
BAS_NODE_HDR    equ     4               ; header size before token stream

;----------------------------------------------------------------------------;
; GOSUB/FOR stack frame:
;   GOSUB frame:  [type=0x01][return_line:16]  (3 bytes)
;   FOR   frame:  [type=0x02][var:8][limit:16][step:16][body_line:16] (8 bytes)
;----------------------------------------------------------------------------;
BAS_FRM_GOSUB   equ     0x01
BAS_FRM_FOR     equ     0x02

;----------------------------------------------------------------------------;
; Runtime registers (scratch; not preserved across calls):
;   r20 = current line node pointer
;   r21 = token stream pointer (within current node)
;   r22 = GOSUB/FOR stack pointer (grows up from BAS_STACK_BASE)
;   r23 = last expression result
;   r24 = scratch
;   r25 = scratch
;   r26 = scratch / inner loop
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; bas_entry — ROM BASIC main entry point
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
bas_entry:
        push    r1

        ; clear screen and reset cursor before BASIC takes over
        ldi     r7, #ATTR_BANNER
        call    bios_vid_cls

        ; announce
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_bas_banner
        call    bios_vid_puts

        call    bas_new_impl            ; clear program and variables

bas_immediate:
        ; print prompt on a new line
        ldi     r5, #0x0D
        ldi     r7, #ATTR_BANNER
        call    bios_con_putchar
        ldi     r5, #0x0A
        call    bios_con_putchar
        ldiu    r5, #str_bas_prompt
        ldi     r7, #ATTR_VAL1
        call    bios_vid_puts

        ; read one line into BAS_IBUF
        call    bas_readline
        cmp     r5, r0
        beq     bas_immediate  ; empty line → re-prompt

        ; tokenise the input line into BAS_IBUF
        call    bas_tokenise            ; r5 = ptr to tokenised buffer

        ; peek first token: if it is a number, this is a program line
        ldiu    r21, #BAS_IBUF
        ld.8    r24, [r21]
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_exec_immediate  ; below '0' → immediate command
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_exec_immediate  ; above '9' → immediate command
        ; starts with digit → line number present: store line
        call    bas_store_line
        bra     bas_immediate

bas_exec_immediate:
        ; execute tokenised buffer directly (no line number)
        ldiu    r20, #0                 ; no current node (immediate mode)
        ldiu    r21, #BAS_IBUF
        call    bas_exec_stmt
        bra     bas_immediate

;----------------------------------------------------------------------------;
; bas_readline — read a line from console into BAS_IBUF
;----------------------------------------------------------------------------;
; Output: r5 = number of characters read (0 if empty)
;----------------------------------------------------------------------------;
bas_readline:
        push    r1
        push    r28
        push    r29
        ldiu    r28, #BAS_IBUF
        ldi     r29, #0                 ; char count
bas_rl_loop:
        call    bios_con_getchar        ; r5 = char
        ldi     r24, #0x0D              ; CR
        cmp     r5, r24
        beq     bas_rl_done
        ldi     r24, #0x0A              ; LF
        cmp     r5, r24
        beq     bas_rl_done
        ldi     r24, #0x08              ; BS
        cmp     r5, r24
        beq     bas_rl_bs
        ldi     r24, #BAS_IBUF_LEN-1
        cmp     r29, r24
        bge     bas_rl_loop  ; buffer full: ignore
        ; echo and store
        call    bios_con_putchar
        st.8    [r28], r5
        add     r28, r28, #1
        add     r29, r29, #1
        bra     bas_rl_loop
bas_rl_bs:
        cmp     r29, r0
        beq     bas_rl_loop  ; nothing to delete
        sub     r28, r28, #1
        sub     r29, r29, #1
        ldi     r5, #0x08
        call    bios_con_putchar
        ldi     r5, #0x20
        call    bios_con_putchar
        ldi     r5, #0x08
        call    bios_con_putchar
        bra     bas_rl_loop
bas_rl_done:
        st.8    [r28], r0               ; null-terminate
        ldi     r5, #0x0D
        call    bios_con_putchar        ; echo CR
        ldi     r5, #0x0A
        call    bios_con_putchar        ; echo LF
        mov     r5, r29
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_tokenise — convert keyword text in BAS_IBUF to token bytes in-place
;----------------------------------------------------------------------------;
; Maintains separate read (r28) and write (r29) pointers.  Keywords (e.g.
; "PRINT", 5 bytes) compress to a single token byte; write always ≤ read.
; String literals (between '"' delimiters) are copied verbatim.
; Output: r5 = BAS_IBUF (write pointer already reset to start after done)
;----------------------------------------------------------------------------;
bas_tokenise:
        push    r1
        push    r28
        push    r29
        push    r30
        push    r31

        ldiu    r28, #BAS_IBUF          ; read pointer
        ldiu    r29, #BAS_IBUF          ; write pointer (starts co-located)
        ldi     r30, #0                 ; inside string literal flag

bas_tok_loop:
        ld.8    r24, [r28]
        cmp     r24, r0
        beq     bas_tok_done            ; null = end of input

        ; toggle string flag on '"' then passthrough the quote itself
        ldi     r25, #0x22
        cmp     r24, r25
        bne     bas_tok_not_str
        ldi     r25, #1
        xor     r30, r30, r25
bas_tok_not_str:
        cmp     r30, r0
        bne     bas_tok_passthrough     ; inside string literal: copy raw
        ; strip spaces outside string literals
        ldi     r25, #0x20
        cmp     r24, r25
        beq     bas_tok_skip_char

        ; try each keyword in bas_kw_table
        ldiu    r31, #bas_kw_table
bas_kw_scan:
        ld.8    r25, [r31]              ; token code (0 = end of table)
        cmp     r25, r0
        beq     bas_tok_passthrough     ; end of table → no keyword matched
        add     r31, r31, #1
        ld.8    r26, [r31]              ; keyword length
        add     r31, r31, #1            ; r31 now points to first char of keyword

        ; compare BAS_IBUF[r28..] with keyword text at r31, length r26
        ; r27 = scan pointer into input (r28 unchanged until match confirmed)
        mov     r27, r28
        mov     r23, r26                ; remaining chars to match

bas_kw_cmp:
        cmp     r23, r0
        beq     bas_kw_found            ; all chars matched
        ld.8    r21, [r27]              ; input char
        ld.8    r22, [r31]              ; keyword char (always uppercase)
        ; uppercase r21 if it is lowercase a-z
        ldi     r24, #0x61
        cmp     r21, r24
        blt     bas_kw_uc_done
        ldi     r24, #0x7B
        cmp     r21, r24
        bge     bas_kw_uc_done
        sub     r21, r21, #0x20
bas_kw_uc_done:
        cmp     r21, r22
        bne     bas_kw_no_match
        add     r27, r27, #1
        add     r31, r31, #1
        sub     r23, r23, #1
        bra     bas_kw_cmp

bas_kw_found:
        ; full match: write token byte to write ptr, advance read ptr past keyword
        st.8    [r29], r25              ; emit token byte
        add     r29, r29, #1
        add     r28, r27, r0            ; read ptr now past matched keyword
        ; r31 already points past this keyword's text in the table
        bra     bas_tok_loop

bas_kw_no_match:
        ; mismatch at position r23: advance r31 past remaining keyword chars
        add     r31, r31, r23
        bra     bas_kw_scan

bas_tok_skip_char:
        add     r28, r28, #1
        bra     bas_tok_loop

bas_tok_passthrough:
        ; re-read byte at r28 (may have been clobbered during kw scan); copy
        ld.8    r24, [r28]
        st.8    [r29], r24
        add     r28, r28, #1
        add     r29, r29, #1
        bra     bas_tok_loop

bas_tok_done:
        st.8    [r29], r0               ; null-terminate write buffer
        ldiu    r5, #BAS_IBUF
        pop     r31
        pop     r30
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Keyword table: [token][length][ASCII_uppercase...]  terminated by 0x00
;----------------------------------------------------------------------------;
bas_kw_table:
        db    TOK_PRINT,  5, "PRINT"
        db    TOK_INPUT,  5, "INPUT"
        db    TOK_LET,    3, "LET"
        db    TOK_GOTO,   4, "GOTO"
        db    TOK_GOSUB,  5, "GOSUB"
        db    TOK_RETURN, 6, "RETURN"
        db    TOK_FOR,    3, "FOR"
        db    TOK_NEXT,   4, "NEXT"
        db    TOK_IF,     2, "IF"
        db    TOK_THEN,   4, "THEN"
        db    TOK_END,    3, "END"
        db    TOK_LIST,   4, "LIST"
        db    TOK_RUN,    3, "RUN"
        db    TOK_NEW,    3, "NEW"
        db    TOK_CLS,    3, "CLS"
        db    TOK_PEEK,   4, "PEEK"
        db    TOK_POKE,   4, "POKE"
        db    TOK_REM,    3, "REM"
        db    TOK_STEP,   4, "STEP"
        db    TOK_TO,     2, "TO"
        db    TOK_BOOT,    4, "BOOT"
        db    TOK_IBMBOOT, 7, "IBMBOOT"
        db    0x00                    ; end of table

;----------------------------------------------------------------------------;
; bas_store_line — parse line number from BAS_IBUF, store/replace in program
;----------------------------------------------------------------------------;
; Input: BAS_IBUF starts with decimal digits followed by token stream
; If line number already exists, replace it. If line body is empty, delete it.
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
bas_store_line:
        push    r1
        push    r28
        push    r29

        ldiu    r28, #BAS_IBUF
        ldi     r29, #0                 ; line number accumulator

        ; parse line number
bas_sl_num:
        ld.8    r24, [r28]
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_sl_num_done
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_sl_num_done
        ldi     r25, #10
        mul     r29, r29, r25
        sub     r24, r24, #0x30
        add     r29, r29, r24
        add     r28, r28, #1
        bra     bas_sl_num
bas_sl_num_done:
        ; skip spaces after line number
bas_sl_skip_sp:
        ld.8    r24, [r28]
        ldi     r25, #0x20
        cmp     r24, r25
        bne     bas_sl_body
        add     r28, r28, #1
        bra     bas_sl_skip_sp
bas_sl_body:
        ; r28 now points to token stream body, r29 = line number
        ; find insertion point (keep list sorted by line number)
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r24, [r20]              ; next ptr of sentinel (first real node)
        ; scan to find node with lineno >= r29
        ; use r25 = previous node ptr
        mov     r25, r20
        ldi     r26, #0                 ; prev node
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r24, [r20]              ; first node
bas_sl_scan:
        cmp     r24, r0
        beq     bas_sl_insert  ; end of list
        ld.16   r26, [r24]              ; node.next
        add     r27, r24, #BAS_NODE_LINENO
        ld.16   r27, [r27]              ; node.lineno
        cmp     r27, r29
        blt     bas_sl_scan_next
        cmp     r27, r29
        beq     bas_sl_replace
        bra     bas_sl_insert           ; r27 > r29: insert before r24
bas_sl_scan_next:
        mov     r25, r24
        mov     r24, r26
        bra     bas_sl_scan

bas_sl_replace:
        ; replace existing node r24 with new body from r28
        ; (reuse same address if body fits; for simplicity, rewrite in-place)
        add     r27, r24, #BAS_NODE_TOKENS
        call    bas_copy_tokens         ; r27=dst, r28=src
        bra     bas_sl_done

bas_sl_insert:
        ; insert new node between r25 (prev) and r24 (next)
        ; find free space = end of last node
        call    bas_prog_end_ptr        ; r5 = first free byte in program store
        mov     r27, r5                 ; r27 = new node address
        ; write node header: next = r24, lineno = r29
        st.16   [r27], r24
        add     r10, r27, #BAS_NODE_LINENO
        st.16   [r10], r29
        ; copy token stream
        add     r10, r27, #BAS_NODE_TOKENS
        call    bas_copy_tokens         ; dst=r10, src=r28
        ; link: prev.next = r27
        st.16   [r25], r27

bas_sl_done:
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_copy_tokens — copy null-terminated token stream from r28 to r10
;----------------------------------------------------------------------------;
bas_copy_tokens:
        push    r1
bas_ct_loop:
        ld.8    r24, [r28]
        st.8    [r10], r24
        add     r28, r28, #1
        add     r10, r10, #1
        cmp     r24, r0
        bne     bas_ct_loop
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_prog_end_ptr — return pointer to first free byte in program store
;----------------------------------------------------------------------------;
; Output: r5 = address
;----------------------------------------------------------------------------;
bas_prog_end_ptr:
        push    r1
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r24, [r20]
bas_pep_loop:
        cmp     r24, r0
        beq     bas_pep_done_sentinel
        ; scan token stream to find end of this node
        add     r26, r24, #BAS_NODE_TOKENS
bas_pep_scan:
        ld.8    r25, [r26]
        add     r26, r26, #1
        cmp     r25, r0
        bne     bas_pep_scan
        ; r26 now points one past null — that's end of node
        ld.16   r24, [r24]              ; follow next ptr
        cmp     r24, r0
        bne     bas_pep_loop
        mov     r5, r26
        bra     bas_pep_done
bas_pep_done_sentinel:
        add     r5, r20, #2             ; just past sentinel next ptr
bas_pep_done:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_exec_stmt — execute one statement at r21 (token stream pointer)
;----------------------------------------------------------------------------;
; Input:  r20 = current line node (0 = immediate), r21 = token ptr
; Output: r20/r21 updated; r5 = 0 normally, 1 = END/STOP
;----------------------------------------------------------------------------;
bas_exec_stmt:
        push    r1
        push    r28
        push    r29

        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_es_done

        ldi     r25, #TOK_REM
        cmp     r24, r25
        beq     bas_es_done  ; REM: skip rest of line

        ldi     r25, #TOK_PRINT
        cmp     r24, r25
        beq     bas_cmd_print

        ldi     r25, #TOK_INPUT
        cmp     r24, r25
        beq     bas_cmd_input

        ldi     r25, #TOK_LET
        cmp     r24, r25
        beq     bas_cmd_let

        ldi     r25, #TOK_GOTO
        cmp     r24, r25
        beq     bas_cmd_goto

        ldi     r25, #TOK_GOSUB
        cmp     r24, r25
        beq     bas_cmd_gosub

        ldi     r25, #TOK_RETURN
        cmp     r24, r25
        beq     bas_cmd_return

        ldi     r25, #TOK_FOR
        cmp     r24, r25
        beq     bas_cmd_for

        ldi     r25, #TOK_NEXT
        cmp     r24, r25
        beq     bas_cmd_next

        ldi     r25, #TOK_IF
        cmp     r24, r25
        beq     bas_cmd_if

        ldi     r25, #TOK_END
        cmp     r24, r25
        beq     bas_cmd_end

        ldi     r25, #TOK_LIST
        cmp     r24, r25
        beq     bas_cmd_list

        ldi     r25, #TOK_RUN
        cmp     r24, r25
        beq     bas_cmd_run

        ldi     r25, #TOK_NEW
        cmp     r24, r25
        beq     bas_cmd_new

        ldi     r25, #TOK_CLS
        cmp     r24, r25
        beq     bas_cmd_cls

        ldi     r25, #TOK_PEEK
        cmp     r24, r25
        beq     bas_cmd_peek

        ldi     r25, #TOK_POKE
        cmp     r24, r25
        beq     bas_cmd_poke

        ldi     r25, #TOK_BOOT
        cmp     r24, r25
        beq     bas_cmd_boot

        ldi     r25, #TOK_IBMBOOT
        cmp     r24, r25
        beq     bas_cmd_ibmboot

        ; implicit LET: A=expr or variable assignment
        ldi     r25, #0x41
        cmp     r24, r25
        blt     bas_es_syntax_err
        ldi     r25, #0x5B
        cmp     r24, r25
        bge     bas_es_syntax_err
        ; it's an uppercase letter: implicit LET
        bra     bas_cmd_let_implicit

bas_es_syntax_err:
        ldiu    r5, #str_bas_syntax
        call    bas_error
bas_es_done:
        ldi     r5, #0
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; PRINT command
;----------------------------------------------------------------------------;
bas_cmd_print:
        add     r21, r21, #1            ; skip TOK_PRINT
bas_print_loop:
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_print_nl  ; end of stmt: newline
        ldi     r25, #0x3B              ; ';' separator: no newline, no space
        cmp     r24, r25
        beq     bas_print_semi
        ldi     r25, #0x2C              ; ',' separator: tab
        cmp     r24, r25
        beq     bas_print_comma
        ldi     r25, #0x22              ; '"' string literal
        cmp     r24, r25
        beq     bas_print_str_lit
        ; expression
        call    bas_eval_expr           ; r23 = result, r21 updated
        ; print integer
        mov     r9, r23
        ldi     r7, #ATTR_BANNER
        call    print_decimal
        bra     bas_print_loop
bas_print_semi:
        add     r21, r21, #1
        bra     bas_print_loop
bas_print_comma:
        ; tab to next 14-column stop
        ldi     r5, #0x20
        call    bios_con_putchar
        ldi     r5, #0x20
        call    bios_con_putchar
        add     r21, r21, #1
        bra     bas_print_loop
bas_print_str_lit:
        add     r21, r21, #1            ; skip opening '"'
bas_print_str_loop:
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_print_nl  ; unterminated: treat as done
        ldi     r25, #0x22
        cmp     r24, r25
        beq     bas_print_str_end
        mov     r5, r24
        call    bios_con_putchar
        add     r21, r21, #1
        bra     bas_print_str_loop
bas_print_str_end:
        add     r21, r21, #1
        bra     bas_print_loop
bas_print_nl:
        ldi     r5, #0x0D
        call    bios_con_putchar
        ldi     r5, #0x0A
        call    bios_con_putchar
        bra     bas_es_done

;----------------------------------------------------------------------------;
; INPUT command
;----------------------------------------------------------------------------;
bas_cmd_input:
        add     r21, r21, #1            ; skip TOK_INPUT
        ; optional prompt string
        ld.8    r24, [r21]
        ldi     r25, #0x22
        cmp     r24, r25
        bne     bas_input_no_prompt
        add     r21, r21, #1
bas_input_prompt_loop:
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_input_no_prompt
        ldi     r25, #0x22
        cmp     r24, r25
        beq     bas_input_prompt_end
        mov     r5, r24
        call    bios_con_putchar
        add     r21, r21, #1
        bra     bas_input_prompt_loop
bas_input_prompt_end:
        add     r21, r21, #1
        ldi     r24, #0x3B              ; skip optional ';' after prompt
        ld.8    r25, [r21]
        cmp     r25, r24
        bne     bas_input_no_prompt
        add     r21, r21, #1
bas_input_no_prompt:
        ; print '? '
        ldi     r5, #0x3F
        call    bios_con_putchar
        ldi     r5, #0x20
        call    bios_con_putchar
        ; read variable name (uppercase letter)
        ld.8    r24, [r21]
        ldi     r25, #0x41
        cmp     r24, r25
        blt     bas_es_syntax_err
        ldi     r25, #0x5B
        cmp     r24, r25
        bge     bas_es_syntax_err
        push    r24                     ; save var letter
        add     r21, r21, #1
        ; read a number from console
        call    bas_readline            ; result in BAS_IBUF
        ldiu    r28, #BAS_IBUF
        ldi     r23, #0                 ; accumulator
        ldi     r29, #1                 ; sign: 1 or -1
        ld.8    r24, [r28]
        ldi     r25, #0x2D
        cmp     r24, r25
        bne     bas_input_parse
        ldi     r29, #-1
        add     r28, r28, #1
bas_input_parse:
        ld.8    r24, [r28]
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_input_parse_done
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_input_parse_done
        ldi     r25, #10
        mul     r23, r23, r25
        sub     r24, r24, #0x30
        add     r23, r23, r24
        add     r28, r28, #1
        bra     bas_input_parse
bas_input_parse_done:
        mul     r23, r23, r29           ; apply sign
        pop     r24                     ; restore var letter
        call    bas_var_set             ; var=r24, value=r23
        bra     bas_es_done

;----------------------------------------------------------------------------;
; LET / implicit LET
;----------------------------------------------------------------------------;
bas_cmd_let:
        add     r21, r21, #1            ; skip TOK_LET
bas_cmd_let_implicit:
        ld.8    r24, [r21]              ; variable name
        add     r21, r21, #1
        push    r24                     ; save var name
        ; skip '='
        ld.8    r25, [r21]
        ldi     r26, #0x3D
        cmp     r25, r26
        bne     bas_es_syntax_err
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = value
        pop     r24                     ; restore var name
        call    bas_var_set
        bra     bas_es_done

;----------------------------------------------------------------------------;
; GOTO
;----------------------------------------------------------------------------;
bas_cmd_goto:
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = target line number
        call    bas_find_line           ; r5 = node ptr (0 if not found)
        cmp     r5, r0
        beq     bas_undef_line
        mov     r20, r5
        add     r21, r20, #BAS_NODE_TOKENS
        bra     bas_es_done
bas_undef_line:
        ldiu    r5, #str_bas_undef
        call    bas_error
        bra     bas_es_done

;----------------------------------------------------------------------------;
; GOSUB
;----------------------------------------------------------------------------;
bas_cmd_gosub:
        add     r21, r21, #1
        call    bas_eval_expr
        ; push return info onto GOSUB stack: [type][return_line:16]
        ldiu    r10, #BAS_STACK_BASE
        ; r22 = GOSUB stack ptr (global reg, init by bas_cmd_run)
        ldi     r25, #BAS_FRM_GOSUB
        st.8    [r22], r25
        add     r22, r22, #1
        ; return line = current line number (from r20 node)
        add     r10, r20, #BAS_NODE_LINENO
        ld.16   r26, [r10]
        st.16   [r22], r26
        add     r22, r22, #2
        ; jump to target
        call    bas_find_line
        cmp     r5, r0
        beq     bas_undef_line
        mov     r20, r5
        add     r21, r20, #BAS_NODE_TOKENS
        bra     bas_es_done

;----------------------------------------------------------------------------;
; RETURN
;----------------------------------------------------------------------------;
bas_cmd_return:
        ; pop GOSUB frame
        sub     r22, r22, #3            ; frame = type(1) + lineno(2)
        ld.8    r25, [r22]
        ldi     r26, #BAS_FRM_GOSUB
        cmp     r25, r26
        bne     bas_return_err
        add     r10, r22, #1
        ld.16   r26, [r10]              ; return line number
        mov     r23, r26
        call    bas_find_line
        cmp     r5, r0
        beq     bas_undef_line
        mov     r20, r5
        ; advance to statement AFTER the GOSUB call
        ; (stored as the line where GOSUB was; re-find next stmt is complex;
        ;  simplification: restart the return line from beginning)
        add     r21, r20, #BAS_NODE_TOKENS
        bra     bas_es_done
bas_return_err:
        ldiu    r5, #str_bas_nogsb
        call    bas_error
        bra     bas_es_done

;----------------------------------------------------------------------------;
; FOR variable = start TO limit [STEP step]
;----------------------------------------------------------------------------;
bas_cmd_for:
        add     r21, r21, #1
        ; variable name
        ld.8    r28, [r21]              ; var letter
        add     r21, r21, #1
        ; skip '='
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = start value
        mov     r24, r23
        push    r28
        push    r24                     ; save start
        mov     r23, r24
        call    bas_var_set             ; set var = start (r24=var letter, r23=val)
        ; (register conflict: r28 was var letter, bas_var_set uses r24 for var)
        ; Redo: pop and set properly
        pop     r24                     ; r24 = start value (var letter was in r28)
        pop     r28                     ; r28 = var letter
        push    r28
        mov     r24, r28
        mov     r23, r24
        call    bas_var_set

        ; skip TO token
        ld.8    r25, [r21]
        ldi     r26, #TOK_TO
        cmp     r25, r26
        beq     bas_for_got_to
        bra     bas_es_syntax_err
bas_for_got_to:
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = limit
        push    r23                     ; save limit
        ; STEP
        ldi     r29, #1                 ; default step
        ld.8    r25, [r21]
        ldi     r26, #TOK_STEP
        cmp     r25, r26
        bne     bas_for_no_step
        add     r21, r21, #1
        call    bas_eval_expr
        mov     r29, r23
bas_for_no_step:
        ; push FOR frame: [type][var][limit:16][step:16][body_line:16]
        ldi     r25, #BAS_FRM_FOR
        st.8    [r22], r25
        add     r22, r22, #1
        pop     r28                     ; pop var letter
        st.8    [r22], r28
        add     r22, r22, #1
        pop     r26                     ; pop limit
        st.16   [r22], r26
        add     r22, r22, #2
        st.16   [r22], r29              ; step
        add     r22, r22, #2
        ; current line number = body start line
        add     r10, r20, #BAS_NODE_LINENO
        ld.16   r26, [r10]
        st.16   [r22], r26
        add     r22, r22, #2
        bra     bas_es_done

;----------------------------------------------------------------------------;
; NEXT variable
;----------------------------------------------------------------------------;
bas_cmd_next:
        add     r21, r21, #1
        ld.8    r28, [r21]              ; var letter
        add     r21, r21, #1
        ; find FOR frame for this variable
        sub     r10, r22, #8            ; 8-byte FOR frame
        ld.8    r25, [r10]
        ldi     r26, #BAS_FRM_FOR
        cmp     r25, r26
        bne     bas_next_err
        add     r10, r10, #1
        ld.8    r26, [r10]              ; var letter in frame
        cmp     r26, r28
        bne     bas_next_err
        ; load limit and step
        add     r10, r10, #1
        ld.16   r27, [r10]              ; limit
        add     r10, r10, #2
        ld.16   r29, [r10]              ; step
        ; get current var value and add step
        mov     r24, r28
        call    bas_var_get             ; r23 = current value
        add     r23, r23, r29
        mov     r24, r28
        call    bas_var_set             ; store updated value
        ; check termination: if step > 0, done when var > limit
        ;                    if step < 0, done when var < limit
        cmp     r29, r0
        blt     bas_next_neg_step
        cmp     r27, r23
        blt     bas_next_done_loop
        bra     bas_next_loop_back
bas_next_neg_step:
        cmp     r23, r27
        blt     bas_next_done_loop
bas_next_loop_back:
        ; jump back to line after FOR
        add     r10, r22, #(-8+5)       ; offset to body_line in frame
        ld.16   r26, [r10]
        mov     r23, r26
        call    bas_find_line
        cmp     r5, r0
        beq     bas_undef_line
        mov     r20, r5
        add     r21, r20, #BAS_NODE_TOKENS
        bra     bas_es_done
bas_next_done_loop:
        ; loop exhausted: pop FOR frame
        sub     r22, r22, #8
        bra     bas_es_done
bas_next_err:
        ldiu    r5, #str_bas_nofor
        call    bas_error
        bra     bas_es_done

;----------------------------------------------------------------------------;
; IF expr THEN stmt
;----------------------------------------------------------------------------;
bas_cmd_if:
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = condition
        ; skip THEN token
        ld.8    r25, [r21]
        ldi     r26, #TOK_THEN
        cmp     r25, r26
        bne     bas_es_syntax_err
        add     r21, r21, #1
        cmp     r23, r0
        beq     bas_es_done  ; condition false: skip
        ; condition true: execute rest of line as statement
        bra     bas_exec_stmt

;----------------------------------------------------------------------------;
; END
;----------------------------------------------------------------------------;
bas_cmd_end:
        ldi     r5, #1                  ; signal END
        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; LIST
;----------------------------------------------------------------------------;
bas_cmd_list:
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r20, [r20]              ; first node
bas_list_loop:
        cmp     r20, r0
        beq     bas_es_done
        ; print line number
        add     r10, r20, #BAS_NODE_LINENO
        ld.16   r9, [r10]
        ldi     r7, #ATTR_BANNER
        call    print_decimal
        ldi     r5, #0x20
        call    bios_con_putchar
        ; print token stream (detokenise)
        add     r21, r20, #BAS_NODE_TOKENS
bas_list_tok:
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_list_eol
        ldi     r25, #0x80
        cmp     r24, r25
        blt     bas_list_raw  ; plain ASCII: print as-is
        ; token: look up keyword string
        call    bas_token_to_str        ; r5 = keyword string ptr
        call    bios_vid_puts
        add     r21, r21, #1
        bra     bas_list_tok
bas_list_raw:
        mov     r5, r24
        call    bios_con_putchar
        add     r21, r21, #1
        bra     bas_list_tok
bas_list_eol:
        ldi     r5, #0x0D
        call    bios_con_putchar
        ldi     r5, #0x0A
        call    bios_con_putchar
        ld.16   r20, [r20]              ; follow next ptr
        bra     bas_list_loop

;----------------------------------------------------------------------------;
; bas_token_to_str — return keyword string for token byte in r24
;----------------------------------------------------------------------------;
bas_token_to_str:
        push    r1
        push    r28
        ldiu    r28, #bas_kw_table
bas_tts_loop:
        ld.8    r25, [r28]
        cmp     r25, r0
        beq     bas_tts_not_found
        cmp     r25, r24
        beq     bas_tts_found
        ; skip: 1(token) + 1(len) + len(str)
        add     r28, r28, #1
        ld.8    r26, [r28]
        add     r26, r26, #2
        add     r28, r28, r26
        bra     bas_tts_loop
bas_tts_found:
        add     r28, r28, #1
        ld.8    r26, [r28]              ; length
        add     r5, r28, #1             ; ptr to string
        ; need a null-terminated version — just print char by char with known length
        push    r26
        mov     r29, r5
bas_tts_print:
        cmp     r26, r0
        beq     bas_tts_done
        ld.8    r5, [r29]
        call    bios_con_putchar
        add     r29, r29, #1
        sub     r26, r26, #1
        bra     bas_tts_print
bas_tts_done:
        pop     r26
        ldi     r5, #0x20
        call    bios_con_putchar        ; trailing space
        pop     r28
        pop     r1
        ret
bas_tts_not_found:
        ; unknown token: print as hex escape
        ldi     r5, #0x3F               ; '?'
        call    bios_con_putchar
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; RUN
;----------------------------------------------------------------------------;
bas_cmd_run:
        ; init GOSUB/FOR stack
        ldiu    r22, #BAS_STACK_BASE
        ; start from first line
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r20, [r20]
        cmp     r20, r0
        beq     bas_es_done  ; no program
bas_run_loop:
        cmp     r20, r0
        beq     bas_run_done
        add     r21, r20, #BAS_NODE_TOKENS
        call    bas_exec_stmt
        ldi     r25, #1
        cmp     r5, r25
        beq     bas_run_done  ; END statement
        ; advance to next line (if GOTO/GOSUB didn't change r20)
        ld.16   r24, [r20]              ; next node
        cmp     r24, r0
        beq     bas_run_done
        mov     r20, r24
        bra     bas_run_loop
bas_run_done:
        bra     bas_es_done

;----------------------------------------------------------------------------;
; NEW
;----------------------------------------------------------------------------;
bas_cmd_new:
        call    bas_new_impl
        bra     bas_es_done

bas_new_impl:
        push    r1
        ; zero program store
        ldiu    r15, #BAS_PROG_BASE
        dmastart r3, r0, r15, #(BAS_PROG_END - BAS_PROG_BASE)
        dmawait  r3
        ; zero variables
        ldiu    r15, #BAS_VAR_BASE
        dmastart r3, r0, r15, #(26*2)
        dmawait  r3
        ; init list sentinel: first node ptr = 0
        ldiu    r10, #BAS_PROG_BASE
        st.16   [r10], r0
        ; init GOSUB stack
        ldiu    r22, #BAS_STACK_BASE
        pop     r1
        ret

;----------------------------------------------------------------------------;
; CLS
;----------------------------------------------------------------------------;
bas_cmd_cls:
        push    r1
        ldi     r7, #ATTR_BANNER
        call    bios_vid_cls
        pop     r1
        bra     bas_es_done

;----------------------------------------------------------------------------;
; PEEK(addr)
;----------------------------------------------------------------------------;
bas_cmd_peek:
        add     r21, r21, #1            ; skip TOK_PEEK
        ldi     r25, #0x28              ; '('
        ld.8    r24, [r21]
        cmp     r24, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = address
        ldi     r25, #0x29              ; ')'
        ld.8    r24, [r21]
        cmp     r24, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        ld.8    r23, [r23]              ; peek memory
        ; result in r23 (caller uses as expression value in PRINT etc.)
        bra     bas_es_done

;----------------------------------------------------------------------------;
; POKE addr, value
;----------------------------------------------------------------------------;
bas_cmd_poke:
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = address
        push    r23
        ldi     r25, #0x2C              ; ','
        ld.8    r24, [r21]
        cmp     r24, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        call    bas_eval_expr           ; r23 = value
        pop     r24                     ; r24 = address
        st.8    [r24], r23
        bra     bas_es_done

;----------------------------------------------------------------------------;
; BOOT [N]  — boot from device N (1-based), or re-run INT 19h if no arg
;----------------------------------------------------------------------------;
; With no argument: calls INT_19_PROC to attempt booting all devices.
; With numeric argument N: calls INT_19_PROC starting from entry N-1.
; If INT_19_PROC returns (no bootable device), falls back to bas_es_done.
;----------------------------------------------------------------------------;
bas_cmd_boot:
        add     r21, r21, #1            ; skip TOK_BOOT
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_boot_all            ; no argument: boot all devices
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_boot_all
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_boot_all
        ; digit: parse device number
        call    bas_eval_expr           ; r23 = device number (1-based)
        sub     r23, r23, #1            ; convert to 0-based index
        cmp     r23, r0
        blt     bas_boot_all            ; underflow → boot all
        ; store selected entry index for INT_19_PROC
        ldiu    r10, #BAS_BOOT_SEL
        st.8    [r10], r23
bas_boot_all:
        ; print message
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_bas_booting
        call    bios_vid_puts
        ; call INT_19_PROC (defined in boot.asm)
        push    r1
        call    INT_19_PROC
        pop     r1
        ; if we return, no device booted
        ldiu    r5, #str_bas_noboot
        call    bas_error
        bra     bas_es_done

;----------------------------------------------------------------------------;
; IBMBOOT [drive]  — IBM/Intel x86 MBR boot via x86accel card
;----------------------------------------------------------------------------;
; Optional argument is the IDE drive number (0=master, 1=slave).
; Defaults to drive 0 if omitted.  Calls x86_ibm_boot_hdd; if it returns
; (fault or no bootable MBR) prints an error and falls to the BASIC prompt.
;----------------------------------------------------------------------------;
bas_cmd_ibmboot:
        add     r21, r21, #1            ; skip TOK_IBMBOOT
        ld.8    r24, [r21]
        cmp     r24, r0
        beq     bas_ibmboot_drv0        ; no argument → drive 0

        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_ibmboot_drv0        ; non-digit → drive 0
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_ibmboot_drv0

        ; parse single digit drive number
        call    bas_eval_expr           ; r23 = drive number

        ; clamp to 0–1 (IDE master/slave)
        ldi     r25, #1
        cmp     r25, r23
        blt     bas_ibmboot_drv0        ; > 1 → fall back to drive 0
        bra     bas_ibmboot_call

bas_ibmboot_drv0:
        ldi     r23, #0                 ; drive 0 (master)

bas_ibmboot_call:
        ; print launch message
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_ibm_boot
        call    bios_vid_puts

        mov     r5, r23                 ; drive index
        push    r1
        call    x86_ibm_boot_hdd       ; does not return on success
        pop     r1

        ; x86_ibm_boot_hdd returned — print failure reason
        ldi     r25, #0xFF
        cmp     r5, r25
        beq     bas_ibmboot_nomatch

        ; x86 accel fault
        ldiu    r5, #str_ibm_fault
        call    bas_error
        bra     bas_es_done

bas_ibmboot_nomatch:
        ldiu    r5, #str_ibm_no_mbr
        call    bas_error
        bra     bas_es_done

;----------------------------------------------------------------------------;
; bas_eval_expr — recursive-descent expression evaluator
;----------------------------------------------------------------------------;
; Input:  r21 = token stream ptr
; Output: r23 = integer result, r21 updated past expression
; Grammar: expr → add_expr
;          add_expr → mul_expr (('+' | '-') mul_expr)*
;          mul_expr → unary_expr (('*' | '/') unary_expr)*
;          unary_expr → '-' primary | primary
;          primary → number | var | '(' expr ')' | PEEK '(' expr ')'
;----------------------------------------------------------------------------;
bas_eval_expr:
        push    r1
        call    bas_eval_add
        pop     r1
        ret

bas_eval_add:
        push    r1
        push    r28
        call    bas_eval_mul            ; r23 = left
        mov     r28, r23
bas_eval_add_loop:
        ld.8    r24, [r21]
        ldi     r25, #0x2B
        cmp     r24, r25
        beq     bas_eval_add_op
        ldi     r25, #0x2D
        cmp     r24, r25
        beq     bas_eval_add_op
        bra     bas_eval_add_done
bas_eval_add_op:
        push    r24                     ; save operator
        add     r21, r21, #1
        call    bas_eval_mul            ; r23 = right
        pop     r24
        ldi     r25, #0x2B
        cmp     r24, r25
        beq     bas_eval_add_plus
        sub     r28, r28, r23
        bra     bas_eval_add_loop
bas_eval_add_plus:
        add     r28, r28, r23
        bra     bas_eval_add_loop
bas_eval_add_done:
        mov     r23, r28
        pop     r28
        pop     r1
        ret

bas_eval_mul:
        push    r1
        push    r28
        call    bas_eval_unary
        mov     r28, r23
bas_eval_mul_loop:
        ld.8    r24, [r21]
        ldi     r25, #0x2A              ; '*'
        cmp     r24, r25
        beq     bas_eval_mul_op
        ldi     r25, #0x2F              ; '/'
        cmp     r24, r25
        beq     bas_eval_mul_op
        bra     bas_eval_mul_done
bas_eval_mul_op:
        push    r24
        add     r21, r21, #1
        call    bas_eval_unary
        pop     r24
        ldi     r25, #0x2A
        cmp     r24, r25
        beq     bas_eval_mul_star
        ; division: Saffron has DIV
        div     r28, r28, r23
        bra     bas_eval_mul_loop
bas_eval_mul_star:
        mul     r28, r28, r23
        bra     bas_eval_mul_loop
bas_eval_mul_done:
        mov     r23, r28
        pop     r28
        pop     r1
        ret

bas_eval_unary:
        push    r1
        ld.8    r24, [r21]
        ldi     r25, #0x2D
        cmp     r24, r25
        bne     bas_eval_primary
        add     r21, r21, #1
        call    bas_eval_primary
        sub     r23, r0, r23            ; negate
        pop     r1
        ret

bas_eval_primary:
        push    r1
        ld.8    r24, [r21]
        ; digit → number
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_eval_check_var
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_eval_check_var
        ldi     r23, #0
bas_eval_num_loop:
        ld.8    r24, [r21]
        ldi     r25, #0x30
        cmp     r24, r25
        blt     bas_eval_num_done
        ldi     r25, #0x3A
        cmp     r24, r25
        bge     bas_eval_num_done
        ldi     r26, #10
        mul     r23, r23, r26
        sub     r24, r24, #0x30
        add     r23, r23, r24
        add     r21, r21, #1
        bra     bas_eval_num_loop
bas_eval_num_done:
        pop     r1
        ret
bas_eval_check_var:
        ; uppercase letter A–Z → variable
        ldi     r25, #0x41
        cmp     r24, r25
        blt     bas_eval_check_paren
        ldi     r25, #0x5B
        cmp     r24, r25
        bge     bas_eval_check_paren
        ; check it's not followed by '(' (function call — only PEEK supported)
        ldi     r27, #TOK_PEEK
        cmp     r24, r27
        beq     bas_eval_peek_fn
        mov     r24, r24                ; var letter
        add     r21, r21, #1
        call    bas_var_get             ; r23 = value
        pop     r1
        ret
bas_eval_peek_fn:
        ; PEEK(addr) used as expression
        add     r21, r21, #1            ; skip PEEK token
        ldi     r25, #0x28
        ld.8    r26, [r21]
        cmp     r26, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        call    bas_eval_expr
        ldi     r25, #0x29
        ld.8    r26, [r21]
        cmp     r26, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        ld.8    r23, [r23]
        pop     r1
        ret
bas_eval_check_paren:
        ldi     r25, #0x28              ; '('
        cmp     r24, r25
        bne     bas_eval_overflow
        add     r21, r21, #1
        call    bas_eval_expr
        ldi     r25, #0x29
        ld.8    r26, [r21]
        cmp     r26, r25
        bne     bas_es_syntax_err
        add     r21, r21, #1
        pop     r1
        ret
bas_eval_overflow:
        ldiu    r5, #str_bas_overflow
        call    bas_error
        ldi     r23, #0
        pop     r1
        ret

;----------------------------------------------------------------------------;
; Variable access: A=0x41..Z=0x5A → 0..25
; Storage: BAS_VAR_BASE + (letter-0x41)*2 (16-bit each)
;----------------------------------------------------------------------------;
bas_var_get:
        ; Input: r24 = uppercase letter, Output: r23 = value
        push    r1
        sub     r24, r24, #0x41
        ldi     r25, #2
        mul     r24, r24, r25
        ldiu    r10, #BAS_VAR_BASE
        add     r10, r10, r24
        ld.16   r23, [r10]
        pop     r1
        ret

bas_var_set:
        ; Input: r24 = uppercase letter, r23 = value
        push    r1
        sub     r24, r24, #0x41
        ldi     r25, #2
        mul     r24, r24, r25
        ldiu    r10, #BAS_VAR_BASE
        add     r10, r10, r24
        st.16   [r10], r23
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_find_line — find node with line number == r23
;----------------------------------------------------------------------------;
; Output: r5 = node ptr (0 if not found)
;----------------------------------------------------------------------------;
bas_find_line:
        push    r1
        ldiu    r20, #BAS_PROG_BASE
        ld.16   r20, [r20]
bas_fl_loop:
        cmp     r20, r0
        beq     bas_fl_not_found
        add     r10, r20, #BAS_NODE_LINENO
        ld.16   r24, [r10]
        cmp     r24, r23
        beq     bas_fl_found
        ld.16   r20, [r20]
        bra     bas_fl_loop
bas_fl_found:
        mov     r5, r20
        pop     r1
        ret
bas_fl_not_found:
        ldi     r5, #0
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bas_error — print error message and return to immediate mode
;----------------------------------------------------------------------------;
; Input: r5 = null-terminated error string
;----------------------------------------------------------------------------;
bas_error:
        push    r1
        push    r5
        ldi     r5, #0x0D
        call    bios_con_putchar
        ldi     r5, #0x0A
        call    bios_con_putchar
        ldiu    r5, #str_bas_err_prefix
        call    bios_vid_puts
        pop     r5
        call    bios_vid_puts
        ldi     r5, #0x0D
        call    bios_con_putchar
        ldi     r5, #0x0A
        call    bios_con_putchar
        ; unwind to immediate mode by jumping to bas_immediate
        ; (destructive return: blow away all nested call frames)
        pop     r1
        ; longjmp equivalent: restore r2 (sp) and jump
        ldi     r2, #STACK_TOP
        bra     bas_immediate
        ; never returns

;----------------------------------------------------------------------------;
; BASIC string constants
;----------------------------------------------------------------------------;
str_bas_banner:
        db    "BIOS BASIC v1.0  (C) 2026", 0x0D, 0x0A
        db    "BOOT [N]=Saffron boot  IBMBOOT [N]=IBM x86 boot  LIST/RUN=programs", 0x0D, 0x0A, 0x00
str_bas_prompt:
        asciiz  "Ok", 0x0D, 0x0A
str_bas_booting:
        asciiz  "Booting...", 0x0D, 0x0A
str_bas_noboot:
        asciiz  "NO BOOTABLE DEVICE", 0x0D, 0x0A
str_bas_err_prefix:
        asciiz  "?", 0x0D, 0x0A
str_bas_syntax:
        asciiz  "SYNTAX ERROR", 0x0D, 0x0A
str_bas_undef:
        asciiz  "UNDEF'D LINE", 0x0D, 0x0A
str_bas_overflow:
        asciiz  "OVERFLOW", 0x0D, 0x0A
str_bas_nogsb:
        asciiz  "RETURN WITHOUT GOSUB", 0x0D, 0x0A
str_bas_nofor:
        asciiz  "NEXT WITHOUT FOR", 0x0D, 0x0A
