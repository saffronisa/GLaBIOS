;----------------------------------------------------------------------------;
; x86accel.asm — GLaBIOS Saffron Edition
; x86 Acceleration Card driver + IBM-style MBR boot helpers.
;
; Hardware: 256-byte MMIO bank at X86ACCEL_BASE (0x00FF_0000).
; The card provides a KVM-backed real-mode x86 vCPU.
;
; Exported routines:
;   x86accel_reset        — hard-reset card, clear STATUS
;   x86accel_invoke       — run guest from X86GuestCtx, poll until done
;   x86accel_invoke_bios  — same, but handles INT_PENDING mid-run by
;                           dispatching to Saffron INT_*_PROC handlers
;   x86_ibm_boot_hdd      — load HDD MBR, boot IBM-style (uses invoke_bios)
;   x86_ibm_boot_fdd      — load floppy boot sector, boot IBM-style
;
; All constants (X86ACCEL_*, CTX_*, MBR_PHYS) are defined in glabios.asm.
;----------------------------------------------------------------------------;

;============================================================================;
;               x86accel_reset — hard-reset the x86 acceleration card
;============================================================================;
; In:  r1 = return address
; Out: nothing
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
x86accel_reset:
        ldiu    r10, #X86ACCEL_BASE
        ldi     r11, #X86ACCEL_CTL_RESET
        st.32   [r10], r11
        fence
        ; poll STATUS until not RUNNING
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_STATUS)
xar_poll:
        ld.32   r11, [r10]
        and     r11, r11, #X86ACCEL_ST_RUNNING
        cmp     r11, r0
        bne     xar_poll
        ret

;============================================================================;
;       x86accel_ctx_write — copy 16 guest regs from ctx struct to MMIO
;============================================================================;
; In:  r5  = ctx pointer (64 bytes, mirrors MMIO offsets 0x10–0x4C)
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
x86accel_ctx_write:
        ldiu    r10, #(X86ACCEL_BASE + 0x010)
        mov     r11, r5
        ldi     r12, #16
xacw_loop:
        ld.32   r5, [r11]
        st.32   [r10], r5
        add     r11, r11, #4
        add     r10, r10, #4
        sub     r12, r12, #1
        cmp     r12, r0
        bne     xacw_loop
        ret

;============================================================================;
;       x86accel_ctx_read — copy 16 guest regs from MMIO back to ctx struct
;============================================================================;
; In:  r5  = ctx pointer
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
x86accel_ctx_read:
        ldiu    r10, #(X86ACCEL_BASE + 0x010)
        mov     r11, r5
        ldi     r12, #16
xacr_loop:
        ld.32   r5, [r10]
        st.32   [r11], r5
        add     r10, r10, #4
        add     r11, r11, #4
        sub     r12, r12, #1
        cmp     r12, r0
        bne     xacr_loop
        ret

;============================================================================;
;       x86accel_invoke — simple poll-until-done invoke
;============================================================================;
; In:  r5  = pointer to X86GuestCtx
;      r1  = return address
; Out: r5  = 0 if clean HALT, else raw STATUS bits
; Clobbers: r10, r11, r12
;
; Does NOT handle INT_PENDING.  Use x86accel_invoke_bios for MBR/OS boot
; where guest INTs must be serviced by the Saffron BIOS handlers.
;----------------------------------------------------------------------------;
x86accel_invoke:
        push    r1
        push    r5

        call    x86accel_ctx_write

        fence

        ; issue RUN
        ldiu    r10, #X86ACCEL_BASE
        ldi     r11, #X86ACCEL_CTL_RUN
        st.32   [r10], r11

        ; poll STATUS until HALTED or any FAULT (bits 1–5)
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_STATUS)
xai_poll:
        ld.32   r11, [r10]
        and     r11, r11, #X86ACCEL_ST_DONE
        cmp     r11, r0
        beq     xai_poll

        ld.32   r12, [r10]              ; save STATUS
        fence

        pop     r5
        push    r12
        call    x86accel_ctx_read

        pop     r12
        and     r5, r12, #X86ACCEL_ST_FAULT
        cmp     r5, r0
        bne     xai_fault
        ldi     r5, #0
        pop     r1
        ret
xai_fault:
        mov     r5, r12
        pop     r1
        ret

;============================================================================;
;       x86accel_invoke_bios — invoke with IBM BIOS INT service dispatch
;============================================================================;
; Identical to x86accel_invoke but handles X86ACCEL_ST_INT (INT_PENDING):
;   1. Reads the intercepted INT vector from FAULT_VECTOR MMIO register.
;   2. Translates guest registers (MMIO) to the Saffron INT ABI.
;   3. Calls the appropriate INT_*_PROC handler.
;   4. Writes result registers back to MMIO.
;   5. Writes X86ACCEL_CTL_CONTINUE to resume the guest.
;   6. Loops back to polling.
;
; In:  r5  = pointer to X86GuestCtx (used for initial register setup)
;      r1  = return address
; Out: r5  = 0 if clean HALT, else raw STATUS bits
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
x86accel_invoke_bios:
        push    r1
        push    r5

        ; while the guest runs, the keyboard ring is the guest's BDA buffer
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xaib_kb_own
        ldiu    r11, #0
        ldiuh   r11, #X86_WINDOW_HI
        ldiu    r10, #KB_BDA_BASE
        st.64   [r10], r11
xaib_kb_own:

        call    x86accel_ctx_write

        fence

        ldiu    r10, #X86ACCEL_BASE
        ldi     r11, #X86ACCEL_CTL_RUN
        st.32   [r10], r11

        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_STATUS)

xaib_poll:
        ld.32   r11, [r10]

        ; ── check INT_PENDING ────────────────────────────────────────────────
        ldi     r12, #X86ACCEL_ST_INT
        and     r12, r11, r12
        cmp     r12, r0
        bne     xaib_handle_int

        ; -- guest asked for a machine reset (port 64h FEh, port 92h, triple fault)
        ldi     r12, #X86ACCEL_ST_RESET
        and     r12, r11, r12
        cmp     r12, r0
        bne     xaib_reset

        ; ── check HALTED or FAULT ────────────────────────────────────────────
        ldi     r12, #X86ACCEL_ST_DONE
        and     r12, r11, r12
        cmp     r12, r0
        beq     xaib_poll

        ; done: keyboard ring back to the BIOS's own BDA
        ldiu    r12, #KB_BDA_BASE
        st.64   [r12], r0
        ; done — save STATUS, read back regs
        ld.32   r12, [r10]
        fence

        pop     r5
        push    r12
        call    x86accel_ctx_read

        pop     r12
        and     r5, r12, #X86ACCEL_ST_FAULT
        cmp     r5, r0
        bne     xaib_fault
        ldi     r5, #0
        pop     r1
        ret
xaib_fault:
        mov     r5, r12
        pop     r1
        ret

xaib_reset:
        jmp     bios_warm_reboot        ; no return

xaib_handle_int:
        ; Guest is paused.  Read intercepted INT vector from FAULT_VECTOR.
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_FVEC)
        ld.32   r11, [r10]
        and     r11, r11, #0xFF         ; vector is low byte

        ; Dispatch the IBM BIOS service.
        call    x86accel_bios_dispatch

        ; Write CTL_CONTINUE to resume the guest.
        ldiu    r10, #X86ACCEL_BASE
        ldi     r11, #X86ACCEL_CTL_CONTINUE
        st.32   [r10], r11
        fence

        ; Reload STATUS address and continue polling.
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_STATUS)
        bra     xaib_poll

;============================================================================;
;       x86accel_bios_dispatch — service one x86 INT from the MMIO register file
;============================================================================;
; Called with r11 = INT vector number (0x00–0xFF).
; Copies the guest registers 1:1 into the BIOS INT ABI
;   r3 = EAX  r4 = EBX  r5 = ECX  r6 = EDX  r7 = ESI  r8 = EDI  r9 = ES base
; calls INT_xx_PROC, then writes EAX–EDI back and patches guest EFLAGS.CF/ZF
; from the Saffron FLAGS the handler returned.
;
; Supported vectors: 10h video, 11h equipment, 12h memory size, 13h disk,
; 14h serial, 16h keyboard, 1Ah time.
; Others: AH = 86h (function not supported), CF = 1.
;
; Clobbers: r3–r12
;----------------------------------------------------------------------------;
x86accel_bios_dispatch:
        push    r1
        push    r20
        push    r21

        mov     r20, r11                ; vector
        ldiu    r21, #X86ACCEL_BASE
        ; MMIO: +0x10 EAX +0x14 ECX +0x18 EDX +0x1C EBX +0x28 ESI +0x2C EDI
        ;       +0x34 EFLAGS +0x40 ES_BASE
        ld.32   r3, [r21 + 0x10]
        ld.32   r4, [r21 + 0x1C]
        ld.32   r5, [r21 + 0x14]
        ld.32   r6, [r21 + 0x18]
        ld.32   r7, [r21 + 0x28]
        ld.32   r8, [r21 + 0x2C]
        ld.32   r9, [r21 + 0x40]
        ; page-list mode: guest memory is at X86_WINDOW in our address space
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xbd_es_ok
        ldiu    r10, #0
        ldiuh   r10, #X86_WINDOW_HI
        add     r9, r9, r10             ; r9 = X86_WINDOW + ES base
xbd_es_ok:

        ldi     r12, #0x10
        cmp     r20, r12
        beq     xbd_int10
        ldi     r12, #0x13
        cmp     r20, r12
        beq     xbd_int13
        ldi     r12, #0x14
        cmp     r20, r12
        beq     xbd_int14
        ldi     r12, #0x16
        cmp     r20, r12
        beq     xbd_int16
        ldi     r12, #0x1A
        cmp     r20, r12
        beq     xbd_int1a
        ldi     r12, #0x09
        cmp     r20, r12
        beq     xbd_int09
        ldi     r12, #0x11
        cmp     r20, r12
        beq     xbd_int11
        ldi     r12, #0x12
        cmp     r20, r12
        beq     xbd_int12
        ldi     r12, #0x15
        cmp     r20, r12
        beq     xbd_int15

        ; unsupported vector: AH = 86h, CF = 1
xbd_unsupported:
        ldi     r12, #-65281            ; ~0xFF00
        and     r3, r3, r12
        ldi     r12, #0x8600
        or      r3, r3, r12
        rflags  r10
        ldiu    r12, #0x4000            ; Saffron CF
        or      r10, r10, r12
        wflags  r10
        bra     xbd_write_back

;----------------------------------------------------------------------------
; INT 15h — the AT services DOS extenders (HIMEM, Windows) use for extended
; memory, which is guest pages 11h+ (x86_guest_setup, X86_NPAGES):
;   AH=88h   AX = KB above 1 MiB (HMA excluded: it is page 10h)
;   AH=87h   block move: CX words, ES:SI -> GDT, source descriptor +10h,
;            destination +18h (24-bit base at +2, bits 31:24 at +7); guest
;            physical addresses, X86_WINDOW + address in our space
;   AX=2400h/2401h/2403h  A20 off/on/supported: A20 is always on, AH=0 CF=0;
;   AX=2402h AL=1 (on)
;   AX=E801h AX=CX = KB 1-16 MiB, BX=DX=0
; Anything else: the AH=86h/CF=1 fallback (keyboard intercept, waits, ...).
;----------------------------------------------------------------------------
xbd_int15:
        shr     r10, r3, #8
        and     r10, r10, #0xFF         ; AH
        ldi     r12, #0x88
        cmp     r10, r12
        beq     xbd_15_88
        ldi     r12, #0x87
        cmp     r10, r12
        beq     xbd_15_87
        ldi     r12, #0x24
        cmp     r10, r12
        beq     xbd_15_24
        ldi     r12, #0xC0
        cmp     r10, r12
        beq     xbd_15_c0
        ldi     r12, #0x90
        cmp     r10, r12
        beq     xbd_15_busy
        ldi     r12, #0x91
        cmp     r10, r12
        beq     xbd_15_busy
        and     r11, r3, #0xFFFF
        ldiu    r12, #0xE801
        cmp     r11, r12
        beq     xbd_15_e801
        bra     xbd_unsupported

;   AH=C0h   ES:BX = system configuration table (F000:E6F5, written by
;            x86_guest_setup in the guest ROM page), AH = 0
;   AH=90h/91h  device busy / interrupt complete (OS hooks): AH = 0, CF = 0
xbd_15_c0:
        ldiu    r10, #X86_GUEST_READY
        ld.8    r10, [r10]
        cmp     r10, r0
        beq     xbd_unsupported
        ldiu    r10, #0xF0000
        st.32   [r21 + 0x40], r10       ; ES = F000h (the card loads the segment from its base)
        ldi     r12, #-65536
        and     r4, r4, r12
        ldiu    r12, #0xE6F5
        or      r4, r4, r12             ; BX = E6F5h
        ldi     r12, #-65281
        and     r3, r3, r12             ; AH = 0
        bra     xbd_15_ok
xbd_15_busy:
        ldi     r12, #-65281
        and     r3, r3, r12             ; AH = 0
        bra     xbd_15_ok

xbd_15_88:
        call    xbd_ext_kb              ; r11 = KB
        ldi     r12, #-65536
        and     r3, r3, r12
        or      r3, r3, r11
        bra     xbd_15_ok

xbd_15_e801:
        call    xbd_ext_kb
        ldi     r12, #-65536
        and     r3, r3, r12
        or      r3, r3, r11             ; AX = KB 1-16 MiB
        and     r5, r5, r12
        or      r5, r5, r11             ; CX = same
        and     r4, r4, r12             ; BX = 0 (nothing above 16 MiB)
        and     r6, r6, r12             ; DX = 0
        bra     xbd_15_ok

xbd_15_24:
        and     r11, r3, #0xFF          ; AL
        ldi     r12, #-65536
        and     r3, r3, r12             ; AH = 0, AL = 0
        ldi     r12, #2
        cmp     r11, r12
        bne     xbd_15_24_ok
        or      r3, r3, #1              ; 2402h: A20 enabled
xbd_15_24_ok:
        bra     xbd_15_ok

xbd_15_87:
        push    r22
        push    r23
        push    r24
        push    r25
        ldiu    r10, #X86_GUEST_READY
        ld.8    r10, [r10]
        cmp     r10, r0
        beq     xbd_15_87_bad           ; legacy copy mode: no extended memory
        and     r10, r7, #0xFFFF
        add     r10, r10, r9            ; GDT (r9 = X86_WINDOW + ES base)
        ld.8    r22, [r10 + 0x12]       ; source base
        ld.8    r11, [r10 + 0x13]
        shl     r11, r11, #8
        or      r22, r22, r11
        ld.8    r11, [r10 + 0x14]
        shl     r11, r11, #16
        or      r22, r22, r11
        ld.8    r11, [r10 + 0x17]
        shl     r11, r11, #24
        or      r22, r22, r11
        ld.8    r23, [r10 + 0x1A]       ; destination base
        ld.8    r11, [r10 + 0x1B]
        shl     r11, r11, #8
        or      r23, r23, r11
        ld.8    r11, [r10 + 0x1C]
        shl     r11, r11, #16
        or      r23, r23, r11
        ld.8    r11, [r10 + 0x1F]
        shl     r11, r11, #24
        or      r23, r23, r11
        and     r24, r5, #0xFFFF
        shl     r24, r24, #1            ; bytes
        ldiu    r10, #X86_NPAGES        ; limit = pages * 64 KiB
        ld.16   r25, [r10]
        shl     r25, r25, #16
        add     r10, r22, r24
        cmp     r25, r10
        blt     xbd_15_87_bad
        add     r10, r23, r24
        cmp     r25, r10
        blt     xbd_15_87_bad
        ldiu    r10, #0
        ldiuh   r10, #X86_WINDOW_HI
        add     r22, r22, r10
        add     r23, r23, r10
xbd_15_87_copy:
        cmp     r24, r0
        beq     xbd_15_87_done
        ld.8    r11, [r22]
        st.8    [r23], r11
        add     r22, r22, #1
        add     r23, r23, #1
        sub     r24, r24, #1
        bra     xbd_15_87_copy
xbd_15_87_done:
        pop     r25
        pop     r24
        pop     r23
        pop     r22
        ldi     r12, #-65281            ; AH = 0
        and     r3, r3, r12
        bra     xbd_15_ok
xbd_15_87_bad:
        pop     r25
        pop     r24
        pop     r23
        pop     r22
        ldi     r12, #-65281
        and     r3, r3, r12
        ldi     r12, #0x0200            ; AH = 02h (exception during the move)
        or      r3, r3, r12
        rflags  r10
        ldiu    r12, #0x4000            ; CF = 1
        or      r10, r10, r12
        wflags  r10
        bra     xbd_write_back

xbd_15_ok:
        rflags  r10
        ldi     r12, #-16385            ; ~0x4000: CF = 0
        and     r10, r10, r12
        wflags  r10
        bra     xbd_write_back

; r11 = extended memory in KB: (X86_NPAGES - 17) * 64, 0 in legacy mode
xbd_ext_kb:
        ldi     r11, #0
        ldiu    r10, #X86_GUEST_READY
        ld.8    r10, [r10]
        cmp     r10, r0
        beq     xbd_ext_kb_done
        ldiu    r10, #X86_NPAGES
        ld.16   r11, [r10]
        ldi     r10, #X86_GUEST_PAGES
        cmp     r11, r10
        bge     xbd_ext_kb_some
        ldi     r11, #0
        bra     xbd_ext_kb_done
xbd_ext_kb_some:
        sub     r11, r11, r10
        shl     r11, r11, #6
xbd_ext_kb_done:
        ret

; INT 11h (equipment list) / INT 12h (memory size): AX = BDA word.  They have
; no error return, so the AH=86h fallback would hand DOS a garbage AX (IO.SYS
; sizes memory with INT 12h and relocates itself to the top).
xbd_int11:
        ldiu    r10, #BDA_EQUIP_FLAGS
        bra     xbd_ld_ax
xbd_int12:
        ldiu    r10, #BDA_MEM_SZ_KB
xbd_ld_ax:
        ldiu    r11, #X86_GUEST_READY   ; page-list mode: the guest's own BDA
        ld.8    r11, [r11]
        cmp     r11, r0
        beq     xbd_ld_ax_go
        ldiuh   r10, #X86_WINDOW_HI
xbd_ld_ax_go:
        ld.16   r11, [r10]
        ldi     r12, #-65536            ; keep EAX[31:16]
        and     r3, r3, r12
        or      r3, r3, r11             ; AX = word (and/or clear CF)
        bra     xbd_write_back

; INT 10h has no error return: the caller's FLAGS come back untouched
; (patching them from the Saffron FLAGS left a stray CF=1 behind).
; INT 09h, the guest's BIOS keyboard handler (its IVT default; a program's
; handler may chain here or replace it): translate the byte the guest's IRQ1
; latched for port 60h into its BDA -- flags in, kbd_process, flags out.
; Guest registers are left alone.  Legacy copy mode: the keyboard ISR did it.
xbd_int09:
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xbd_done
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_KBD_DATA)
        ld.32   r4, [r10]               ; the latched byte
        and     r4, r4, #0xFF
        ldiu    r10, #(BDA_BASE + 0x17)
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        ldiu    r10, #(BDA_BASE + 0x17)
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x18)
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        ldiu    r10, #(BDA_BASE + 0x18)
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x19)
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        ldiu    r10, #(BDA_BASE + 0x19)
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x96)
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        ldiu    r10, #(BDA_BASE + 0x96)
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x97)
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        ldiu    r10, #(BDA_BASE + 0x97)
        st.8    [r10], r11
        call    kbd_process
        ldiu    r10, #(BDA_BASE + 0x17)
        ld.8    r11, [r10]
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x18)
        ld.8    r11, [r10]
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x19)
        ld.8    r11, [r10]
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x96)
        ld.8    r11, [r10]
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        ldiu    r10, #(BDA_BASE + 0x97)
        ld.8    r11, [r10]
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        bra     xbd_done

xbd_int10:
        call    INT_10_PROC
        ; page-list mode: mirror the IBM video fields (0040:0049-0066) into
        ; the guest's BDA -- programs read the mode there, not via AH=0Fh
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xbd_write_regs
        ldiu    r10, #BDA_VID_MODE
        ldiu    r12, #(BDA_VID_COLOR + 1)
xbd_vid_sync:
        ld.8    r11, [r10]
        push    r10
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r11
        pop     r10
        add     r10, r10, #1
        cmp     r10, r12
        blt     xbd_vid_sync
        bra     xbd_write_regs
xbd_int13:
        call    INT_13_PROC
        bra     xbd_write_back
xbd_int14:
        call    INT_14_PROC
        bra     xbd_write_back
; INT 16h for a guest in page-list mode: AH=00h/10h with an empty ring does
; not wait here -- the guest's keyboard IRQ can't be delivered while it is
; paused in a BIOS call.  The card is asked to repeat the INT instead
; (IRQ_EOI bit 9): the guest resumes at the INT 16h stub's trap with
; interrupts on, taking pending IRQs in between, like a PC's INT 16h
; waiting with STI.  When the caller reached us with INT 16h itself (CD 16
; just before its return IP) the return IP is moved back over it instead,
; so the INT runs again through any hooks (MS-DOS 6.22 Setup serves keys in
; its own INT 16h hook).  A hook that chains here with PUSHF + CALL FAR has
; no CD 16 there: moving its return IP jumped into the middle of its
; instruction (Win95 Setup under a Win98 boot disk ran into empty memory).
xbd_int16:
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xbd_int16_bios
        shr     r11, r3, #8
        and     r11, r11, #0xEE         ; AH: 00h/01h/10h/11h -> 00h
        cmp     r11, r0
        bne     xbd_int16_bios          ; not a read / peek
        push    r5                      ; r5 = guest ECX; kb_buf_peek returns the key in r5
        call    kb_buf_peek             ; ZF=1: empty
        pop     r5
        bne     xbd_int16_bios          ; a key is there
        ; empty: the guest waits for a key -- tell the card (the next byte
        ; may nest into a running IRQ1 handler; QBasic waits inside its own)
        ldiu    r12, #(X86ACCEL_BASE + X86ACCEL_IRQ_EOI)
        ldiu    r11, #0x100
        st.32   [r12], r11
        shr     r11, r3, #8
        and     r11, r11, #0xEF
        cmp     r11, r0
        bne     xbd_int16_bios          ; AH=01h/11h: ZF=1 via INT_16_PROC
        push    r13                     ; AH=00h/10h: wait
        ld.32   r10, [r21 + 0x44]       ; SS base
        ld.32   r11, [r21 + 0x20]       ; ESP
        and     r11, r11, #0xFFFF
        add     r10, r10, r11           ; guest SS:SP = the INT's return IP
        ldiuh   r10, #X86_WINDOW_HI
        ld.16   r11, [r10]              ; IP
        ld.16   r13, [r10 + 2]          ; CS
        shl     r13, r13, #4
        sub     r11, r11, #2
        and     r11, r11, #0xFFFF
        add     r13, r13, r11           ; CS:IP-2
        ldiu    r11, #0xFFFFF
        and     r13, r13, r11
        ldiuh   r13, #X86_WINDOW_HI
        ld.16   r13, [r13]
        ldiu    r11, #0x16CD            ; CD 16 = INT 16h
        cmp     r13, r11
        pop     r13
        beq     xbd_int16_again
        ldiu    r11, #0x200             ; reached by CALL FAR: repeat at the
        st.32   [r12], r11              ; stub (IF on meanwhile: callers often
        bra     xbd_done                ; poll with CLI -- no IRQ, no key, ever)
xbd_int16_again:
        ld.16   r11, [r10]              ; INT 16h: run it again
        sub     r11, r11, #2
        st.16   [r10], r11
        ld.16   r11, [r10 + 4]          ; FLAGS: IF on, as a PC's INT 16h does
        or      r11, r11, #0x200        ; STI while it waits
        st.16   [r10 + 4], r11
        bra     xbd_done                ; registers untouched
xbd_int16_bios:
        call    INT_16_PROC
        bra     xbd_write_back
; INT 1Ah AH=00h/01h in page-list mode: the guest's own tick count (guest
; BDA 0040:006C), which its IRQ0 handler advances.  Everything else (RTC
; time/date) goes to INT_1A_PROC.
xbd_int1a:
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xbd_1a_bios
        shr     r11, r3, #8
        and     r11, r11, #0xFF         ; AH
        cmp     r11, r0
        beq     xbd_1a_read
        ldi     r12, #1
        cmp     r11, r12
        beq     xbd_1a_set
xbd_1a_bios:
        call    INT_1A_PROC
        bra     xbd_write_back
xbd_1a_read:                            ; CX:DX = ticks, AL = midnight flag (cleared)
        ldiu    r10, #BDA_TIMER
        ldiuh   r10, #X86_WINDOW_HI
        ld.16   r11, [r10]
        ldi     r12, #-65536
        and     r6, r6, r12
        or      r6, r6, r11             ; DX = low word
        ld.16   r11, [r10 + 2]
        and     r5, r5, r12
        or      r5, r5, r11             ; CX = high word
        ldiu    r10, #BDA_MIDNIGHT
        ldiuh   r10, #X86_WINDOW_HI
        ld.8    r11, [r10]
        st.8    [r10], r0
        ldi     r12, #-256
        and     r3, r3, r12
        or      r3, r3, r11             ; AL = midnight flag
        bra     xbd_1a_ok
xbd_1a_set:                             ; ticks = CX:DX, midnight flag cleared
        ldiu    r10, #BDA_TIMER
        ldiuh   r10, #X86_WINDOW_HI
        st.16   [r10], r6
        st.16   [r10 + 2], r5
        ldiu    r10, #BDA_MIDNIGHT
        ldiuh   r10, #X86_WINDOW_HI
        st.8    [r10], r0
xbd_1a_ok:
        rflags  r10
        ldi     r12, #-16385            ; ~0x4000: CF = 0
        and     r10, r10, r12
        wflags  r10
        bra     xbd_write_back

xbd_write_back:
        rflags  r10                     ; capture CF/ZF before anything else
        call    xbd_store_regs
        ; guest EFLAGS: CF (bit 0) ← Saffron CF (bit 14), ZF (bit 6) ← ZF (bit 12)
        ld.32   r12, [r21 + 0x34]
        ldi     r11, #-66               ; ~0x41
        and     r12, r12, r11
        shr     r11, r10, #14
        and     r11, r11, #1
        or      r12, r12, r11
        shr     r11, r10, #12
        and     r11, r11, #1
        shl     r11, r11, #6
        or      r12, r12, r11
        st.32   [r21 + 0x34], r12
        bra     xbd_done
xbd_write_regs:
        call    xbd_store_regs
xbd_done:
        pop     r21
        pop     r20
        pop     r1
        ret

; EAX-EDI back into the register file (r21 = X86ACCEL_BASE)
xbd_store_regs:
        st.32   [r21 + 0x10], r3       ; EAX
        st.32   [r21 + 0x1C], r4       ; EBX
        st.32   [r21 + 0x14], r5       ; ECX
        st.32   [r21 + 0x18], r6       ; EDX
        st.32   [r21 + 0x28], r7       ; ESI
        st.32   [r21 + 0x2C], r8       ; EDI
        ret

;============================================================================;
;       x86_ibm_ctx_init — zero X86GuestCtx and set common MBR entry state
;============================================================================;
; In:  r20 = DL value (drive number: 0x00–0x03 for floppy, 0x80+ for HDD)
; Out: nothing (ctx at X86CTX_ADDR populated)
; Clobbers: r5, r10, r11, r12
;----------------------------------------------------------------------------;
x86_ibm_ctx_init:
        ldiu    r5, #X86CTX_ADDR

        ; zero the 64-byte struct
        ldi     r11, #0
        ldi     r12, #16
xici_zero:
        st.32   [r5], r11
        add     r5, r5, #4
        sub     r12, r12, #1
        cmp     r12, r0
        bne     xici_zero
        ldiu    r5, #X86CTX_ADDR

        ; EIP = 0x7C00
        ldi     r11, #MBR_PHYS
        st.32   [r5 + CTX_EIP], r11

        ; EFLAGS = 0x0202 (IF=1, reserved bit 1)
        ldi     r11, #0x0202
        st.32   [r5 + CTX_EFLAGS], r11

        ; ESP = 0x7C00
        ldi     r11, #MBR_PHYS
        st.32   [r5 + CTX_ESP], r11

        ; EDX: DL = drive number (r20), DH = 0
        st.32   [r5 + CTX_EDX], r20

        ; All segment bases already zeroed (CS=DS=ES=SS=FS=GS=0)

        ; VGA card with an option ROM (page-list mode, guest C0000h): start
        ; the guest at a stub that does what a PC BIOS does with it during
        ; POST — call the ROM's init, then set video mode 3 through the INT 10h
        ; the ROM just hooked (SeaVGABIOS's init leaves the mode unset; its
        ; INT 10h only works after a mode set) — then jumps to the boot sector:
        ;   9F50:0000  push dx / call far C000:0003 / mov ax,3 / int 10h /
        ;              pop dx / jmp far 0000:7C00
        ; The ROM shadow is reloaded first (its init marks itself as done).
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xici_done
        add     r10, r14, #VGA_EXT_CTL
        ld.8    r11, [r10]
        and     r11, r11, #1
        cmp     r11, r0
        beq     xici_done
        ldiu    r10, #CFG_RAM           ; Setup: VGA BIOS disabled
        ld.8    r11, [r10 + CFG_FLAGS]
        and     r11, r11, #CFG_FLAG_VGABIOS
        cmp     r11, r0
        beq     xici_done
        add     r10, r14, #VGA_EXT_CTL
        ldi     r11, #1
        st.8    [r10], r11              ; reload the pristine ROM image
        ldiu    r10, #VGA_BOOT_STUB
        ldiuh   r10, #X86_WINDOW_HI
        ldi     r11, #0x52
        st.8    [r10], r11              ; push dx
        ldi     r11, #0x9A
        st.8    [r10 + 1], r11          ; call far
        ldi     r11, #0x03
        st.8    [r10 + 2], r11
        st.8    [r10 + 3], r0           ;   offset 0003h
        st.8    [r10 + 4], r0
        ldi     r11, #0xC0
        st.8    [r10 + 5], r11          ;   segment C000h
        ldi     r11, #0xB8
        st.8    [r10 + 6], r11          ; mov ax, 0003h
        ldi     r11, #0x03
        st.8    [r10 + 7], r11
        st.8    [r10 + 8], r0
        ldi     r11, #0xCD
        st.8    [r10 + 9], r11          ; int 10h
        ldi     r11, #0x10
        st.8    [r10 + 10], r11
        ldi     r11, #0x5A
        st.8    [r10 + 11], r11         ; pop dx
        ldi     r11, #0xEA
        st.8    [r10 + 12], r11         ; jmp far
        st.8    [r10 + 13], r0
        ldi     r11, #0x7C
        st.8    [r10 + 14], r11         ;   offset 7C00h
        st.8    [r10 + 15], r0
        st.8    [r10 + 16], r0          ;   segment 0000h
        ldiu    r11, #VGA_BOOT_STUB
        st.32   [r5 + CTX_CS_BASE], r11
        st.32   [r5 + CTX_EIP], r0
xici_done:
        ret

;============================================================================;
;       x86_ibm_boot_hdd — load HDD MBR, boot IBM-style
;============================================================================;
; In:  r5 = IDE drive index (0=master, 1=slave)
;      r1 = return address
; Out: r5 = 0 on clean guest HALT, STATUS fault bits, or 0xFF if no MBR
; Clobbers: r5–r12, r20, r21
;----------------------------------------------------------------------------;
x86_ibm_boot_hdd:
        push    r1
        push    r20
        push    r21

        mov     r20, r5                 ; save drive index

        ; load MBR (LBA 0) into MBR_PHYS via IDE PIO
        mov     r5, r20
        ldi     r6, #0
        ldi     r7, #0
        ldi     r8, #1
        ldi     r9, #MBR_PHYS
        call    ata_read_sector

        cmp     r5, r0
        bne     xib_no_mbr

        ; verify 55AA boot signature
        ldi     r10, #(MBR_PHYS + 510)
        ld.8    r11, [r10]
        ldi     r12, #0x55
        cmp     r11, r12
        bne     xib_no_mbr
        ldi     r10, #(MBR_PHYS + 511)
        ld.8    r11, [r10]
        ldi     r12, #0xAA
        cmp     r11, r12
        bne     xib_no_mbr

        ; clean screen for the guest: blank, attribute 07h, cursor at (0, 0)
        ldi     r7, #0x07
        call    bios_vid_cls

        ; own guest pages (page-list mode) + boot sector into guest 0x7C00
        call    x86_guest_setup         ; r5 != 0 → legacy copy mode
        call    x86_guest_load_boot

        ; build IBM hard-disk MBR context: DL = 80h + BIOS disk number of
        ; this IDE slot (ATA_HD_MAP: 80h is slot 1 if the master is a CD-ROM)
        ldiu    r10, #ATA_HD_MAP
        ld.8    r11, [r10]
        cmp     r11, r20
        bne     xib_dl81
        ldi     r20, #0x80
        bra     xib_dl
xib_dl81:
        ldi     r20, #0x81
xib_dl:
        call    x86_ibm_ctx_init        ; uses r20 as DL

        ldiu    r5, #X86CTX_ADDR
        call    x86accel_invoke_bios    ; r5 = 0 on HALT, else STATUS

        pop     r21
        pop     r20
        pop     r1
        ret

xib_no_mbr:
        ldi     r5, #0xFF
        pop     r21
        pop     r20
        pop     r1
        ret

;============================================================================;
;       x86_ibm_boot_fdd — load floppy boot sector, boot IBM-style
;============================================================================;
; In:  r5 = floppy drive index (0=A:, 1=B:)
;      r1 = return address
; Out: r5 = 0 on clean guest HALT, STATUS fault bits, or 0xFF if no boot sector
; Clobbers: r5–r12, r20, r21
;----------------------------------------------------------------------------;
x86_ibm_boot_fdd:
        if      FDC_ENABLE

        push    r1
        push    r20
        push    r21

        mov     r20, r5                 ; save drive index

        ; load boot sector: track 0, head 0, sector 1
        mov     r5, r20                 ; drive
        ldi     r6, #0                  ; track 0
        ldi     r7, #0                  ; head 0
        ldi     r8, #1                  ; sector 1
        ldi     r9, #MBR_PHYS           ; load to standard boot address
        call    fdc_read_sector         ; r5 = 0 on success

        cmp     r5, r0
        bne     xifdd_no_boot

        ; verify 55AA boot signature
        ldi     r10, #(MBR_PHYS + 510)
        ld.8    r11, [r10]
        ldi     r12, #0x55
        cmp     r11, r12
        bne     xifdd_no_boot
        ldi     r10, #(MBR_PHYS + 511)
        ld.8    r11, [r10]
        ldi     r12, #0xAA
        cmp     r11, r12
        bne     xifdd_no_boot

        ; clean screen for the guest: blank, attribute 07h, cursor at (0, 0)
        ldi     r7, #0x07
        call    bios_vid_cls

        ; own guest pages (page-list mode) + boot sector into guest 0x7C00
        call    x86_guest_setup         ; r5 != 0 → legacy copy mode
        call    x86_guest_load_boot

        ; build IBM floppy MBR context: DL = drive (0x00 or 0x01)
        ; (IBM convention: DL=0 for drive A:, DL=1 for drive B:)
        mov     r20, r20                ; DL stays as drive index (already 0/1)
        call    x86_ibm_ctx_init

        ldiu    r5, #X86CTX_ADDR
        call    x86accel_invoke_bios

        pop     r21
        pop     r20
        pop     r1
        ret

xifdd_no_boot:
        ldi     r5, #0xFF
        pop     r21
        pop     r20
        pop     r1
        ret

        else
        ; FDC disabled: return 0xFF (no boot sector)
        ldi     r5, #0xFF
        ret
        endif

;============================================================================;
;               x86 boot string constants
;============================================================================;
str_ibm_boot:
        asciiz  "IBM boot..."
str_ibm_no_mbr:
        asciiz  "No bootable MBR (IBM mode)."
str_ibm_fault:
        asciiz  "x86 accel fault."
str_ibm_fdd_boot:
        asciiz  "Floppy boot..."
str_ibm_fdd_no_boot:
        asciiz  "No bootable floppy."
