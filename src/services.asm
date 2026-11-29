;----------------------------------------------------------------------------;
; bios_services.asm — GLaBIOS Saffron Edition
; BIOS service dispatch table, IVT initialisation, IRQ handlers,
; timer tick, fatal exception handler.
;
; This module is included last in the chain. It references labels defined
; in all other modules.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; bios_svctbl_init — populate 23 × 8-byte service table at BIOS_SVCTBL
;----------------------------------------------------------------------------;
; Each slot is an absolute 64-bit function pointer.  Callers load the pointer
; from the table and use an indirect CALL.
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
bios_svctbl_init:
        push    r1
        ldiu    r10, #BIOS_SVCTBL

        ; slot 0 — BIOS_SVC_VID_PUTCHAR
        ldiu    r11, #bios_vid_putchar
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 1 — BIOS_SVC_VID_PUTS
        ldiu    r11, #bios_vid_puts
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 2 — BIOS_SVC_VID_CLS
        ldiu    r11, #bios_vid_cls
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 3 — BIOS_SVC_VID_SETPOS
        ldiu    r11, #bios_vid_setpos
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 4 — BIOS_SVC_VID_GETPOS
        ldiu    r11, #bios_vid_getpos
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 5 — BIOS_SVC_VID_SCROLL
        ldiu    r11, #bios_vid_scroll
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 6 — BIOS_SVC_SER_PUTCHAR
        ldiu    r11, #bios_ser_putchar
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 7 — BIOS_SVC_SER_PUTS
        ldiu    r11, #bios_ser_puts
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 8 — BIOS_SVC_SER_GETCHAR
        ldiu    r11, #bios_ser_getchar
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 9 — BIOS_SVC_SER_POLL
        ldiu    r11, #bios_ser_poll
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 10 — BIOS_SVC_CON_PUTCHAR
        ldiu    r11, #bios_con_putchar
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 11 — BIOS_SVC_CON_GETCHAR
        ldiu    r11, #bios_con_getchar
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 12 — BIOS_SVC_PS2_GETKEY
        ldiu    r11, #bios_ps2_getkey
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 13 — BIOS_SVC_PS2_POLL
        ldiu    r11, #bios_ps2_poll
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 14 — BIOS_SVC_VID_SETMODE
        ldiu    r11, #bios_vid_setmode
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 15 — BIOS_SVC_VID_GETMODE
        ldiu    r11, #bios_vid_getmode
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 16 — BIOS_SVC_BLIT_FILL
        ldiu    r11, #bios_blit_fill
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 17 — BIOS_SVC_BLIT_COPY
        ldiu    r11, #bios_blit_copy
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 18 — BIOS_SVC_DAC_SET
        ldiu    r11, #bios_dac_set
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 19 — BIOS_SVC_ATA_READ
        ldiu    r11, #bios_ata_read
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 20 — BIOS_SVC_ATA_WRITE
        ldiu    r11, #bios_ata_write
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 21 — BIOS_SVC_ATA_IDENT
        ldiu    r11, #bios_ata_ident
        st.64   [r10], r11
        add     r10, r10, #8

        ; slot 22 — BIOS_SVC_ATA_STATUS
        ldiu    r11, #bios_ata_status
        st.64   [r10], r11

        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ivt_init — install real BIOS handlers into Saffron vector table
;----------------------------------------------------------------------------;
; Called from post.asm step [25].
; Sets specific vectors; others remain at fatal_exception (set in post.asm).
;----------------------------------------------------------------------------;
bios_ivt_init:
        push    r1

        ; 8259A master PIC vectors (base 0x20): each device gets its own vector
        ; 0x20 = IRQ0 timer
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x20 * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_timer_handler
        st.64   [r10], r11
        ; 0x21 = IRQ1 keyboard
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x21 * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_kbd_handler
        st.64   [r10], r11
        ; 0x26 = IRQ6 FDC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x26 * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_fdc_handler
        st.64   [r10], r11
        ; 8259A slave PIC vectors (base 0x28)
        ; 0x28 = IRQ8 RTC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x28 * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_rtc_handler
        st.64   [r10], r11
        ; 0x2C = IRQ12 PS/2 mouse
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x2C * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_mouse_handler
        st.64   [r10], r11
        ; 0x2E = IRQ14 ATA primary
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x2E * 8)
        add     r10, r10, r11
        ldiu    r11, #irq_ide_handler
        st.64   [r10], r11

        ; VEC_SYSCALL (0x80) → syscall_dispatch
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(VEC_SYSCALL * 8)
        add     r10, r10, r11
        ldiu    r11, #syscall_dispatch
        st.64   [r10], r11

        ; INT 05h (print screen) → INT_05_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(5 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_05_PROC
        st.64   [r10], r11

        ; INT 10h (video) → INT_10_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x10 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_10_PROC
        st.64   [r10], r11

        ; INT 13h (storage) → INT_13_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x13 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_13_PROC
        st.64   [r10], r11

        ; INT 14h (serial) → INT_14_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x14 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_14_PROC
        st.64   [r10], r11

        ; INT 16h (keyboard) → INT_16_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x16 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_16_PROC
        st.64   [r10], r11

        ; INT 18h (ROM BASIC) → INT_18_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x18 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_18_PROC
        st.64   [r10], r11

        ; INT 19h (bootstrap) → INT_19_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x19 * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_19_PROC
        st.64   [r10], r11

        ; INT 1Ah (RTC / timer) → INT_1A_PROC
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x1A * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_1A_PROC
        st.64   [r10], r11

        ; 0x1B = Ctrl-Break user hook (called, not trapped, by the keyboard
        ; ISR): default is a plain return so Ctrl-Break is harmless.
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x1B * 8)
        add     r10, r10, r11
        ldiu    r11, #int_1b_default
        st.64   [r10], r11

        ; INT 1Ch (timer user chain) → INT_1C_PROC (default = iret stub)
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x1C * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_1C_PROC
        st.64   [r10], r11

        ; INT 1Fh (CGA font) → INT_1F_FONT
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x1F * 8)
        add     r10, r10, r11
        ldiu    r11, #INT_1F_FONT
        st.64   [r10], r11

        pop     r1
        ret

;----------------------------------------------------------------------------;
; Per-device hardware interrupt service routines (8259A PIC delivery)
;----------------------------------------------------------------------------;
; Each ISR corresponds to a specific 8259A IRQ vector.  The 8259A delivers
; one vector per device; no shared dispatch is needed.
;
; EOI: non-specific EOI to master PIC for IRQ 0-7.
;      EOI to both slave and master for IRQ 8-15.
;
; Register convention (saves/restores what the ISR clobbers):
;   r14 = PLATFORM_BASE (reload — may be clobbered by interrupted code)
;----------------------------------------------------------------------------;

; ── IRQ0 (vector 0x20): PIT channel 0 / system timer ────────────────────────
irq_timer_handler:
        push    r10
        push    r11
        push    r14
        ldiu    r14, #PLATFORM_BASE
        call    INT_08_PROC
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r14
        pop     r11
        pop     r10
        iret

; ── IRQ6 (vector 0x26): FDC 8272A ────────────────────────────────────────────
irq_fdc_handler:
        push    r10
        push    r11
        push    r14
        ldiu    r14, #PLATFORM_BASE
        ldiu    r10, #BDA_FDC_IRQ_FLAG
        ldi     r11, #1
        st.8    [r10], r11              ; signal fdc_wait_irq
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r14
        pop     r11
        pop     r10
        iret

; ── IRQ8 (vector 0x28): RTC periodic ─────────────────────────────────────────
irq_rtc_handler:
        push    r10
        push    r11
        push    r14
        ldiu    r14, #PLATFORM_BASE
        call    INT_08_PROC             ; share timer tick logic
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_SLAVE_CMD
        st.8    [r10], r11              ; slave EOI first
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11             ; then master (cascade IRQ2)
        pop     r14
        pop     r11
        pop     r10
        iret

; ── IRQ12 (vector 0x2C): PS/2 mouse ─────────────────────────────────────────
irq_mouse_handler:
        push    r10
        push    r11
        push    r14
        ldiu    r14, #PLATFORM_BASE
        ; Mouse bytes at the head of the 8042 buffer (MOBF): to the BIOS
        ; pointer (ps2.asm mouse_byte).  A keyboard byte ahead of them is left
        ; for the IRQ1 handler, which passes mouse bytes on as well.
        push    r1
        push    r4
        push    r5
        push    r6
        push    r12
imouse_loop:
        add     r10, r14, #PS2_STAT
        ld.8    r11, [r10]
        and     r11, r11, #0x21         ; OBF + MOBF
        ldi     r10, #0x21
        cmp     r11, r10
        bne     imouse_done
        add     r10, r14, #PS2_DATA
        ld.8    r4, [r10]
        call    mouse_byte
        bra     imouse_loop
imouse_done:
        pop     r12
        pop     r6
        pop     r5
        pop     r4
        pop     r1
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_SLAVE_CMD
        st.8    [r10], r11
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r14
        pop     r11
        pop     r10
        iret

; ── IRQ14 (vector 0x2E): ATA primary ─────────────────────────────────────────
irq_ide_handler:
        push    r10
        push    r11
        push    r14
        ldiu    r14, #PLATFORM_BASE
        ; An x86 guest may be driving the IDE channel itself (a CD-ROM
        ; driver through the port passthrough): give it IRQ14 too.
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     iide_no_guest
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_IRQ_RAISE)
        ldiu    r11, #0x4000            ; IRQ14
        st.32   [r10], r11
iide_no_guest:
        ; PIO transfers suppress IRQ via nIEN; EOI is sufficient.
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_SLAVE_CMD
        st.8    [r10], r11
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r14
        pop     r11
        pop     r10
        iret

;----------------------------------------------------------------------------;
; INT_08_PROC — IRQ 0 Timer Tick Handler (~18.2 Hz)
;----------------------------------------------------------------------------;
; Mirrors original GLABIOS.ASM INT_08_PROC exactly:
;   1. Increment BDA timer counter (dword at BDA_TIMER / BDA_TIMER_TICKS)
;   2. Decrement floppy motor shutoff counter; turn off if expired
;   3. Forward the tick to a running x86 guest as its IRQ0
;   4. Call INT 1Ch user timer chain
; EOI is handled by the caller (irq_timer_handler or irq_rtc_handler) via 8259A.
;----------------------------------------------------------------------------;
INT_08_PROC:
        push    r1
        push    r10
        push    r11
        push    r12

        ; [1] Increment 32-bit tick counter
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r11, [r10]
        add     r11, r11, #1
        st.32   [r10], r11
        ; also mirror to BDA_TIMER (BDA_BASE+0x6C)
        ldiu    r10, #BDA_TIMER
        st.32   [r10], r11

        ; [2] Floppy motor shutoff counter (BDA_FD_MOTOR_CT)
        ldiu    r10, #BDA_FD_MOTOR_CT
        ld.8    r12, [r10]
        cmp     r12, r0
        beq     int08_no_motor  ; already 0
        sub     r12, r12, #1
        st.8    [r10], r12
        cmp     r12, r0
        bne     int08_no_motor
        ; counter hit 0: turn off motor (no FDC on Saffron — no-op)
int08_no_motor:

        ; [3] x86 guest: forward the tick as its IRQ0 (docs/x86accel.md �14).
        ;     The card drops it when no guest is running.
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     int08_no_guest
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_IRQ_RAISE)
        ldi     r11, #1
        st.32   [r10], r11
int08_no_guest:

        ; [4] Call INT 1Ch user timer chain via vector table
        ldiu    r10, #VECTOR_TABLE
        ldi     r11, #(0x1C * 8)
        add     r10, r10, r11
        ld.64   r10, [r10]
        call    r10

        pop     r12
        pop     r11
        pop     r10
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_warm_reboot -- Ctrl-Alt-Del / a guest's reset request: start over
;
; As a PC does on a warm reset: warm-boot flag 1234h at 0040:0072, then back
; through POST to the boot menu.  The x86 card is hard-reset (a guest that is
; mid-run is stopped) and the MMU switched off, so POST starts from the state
; it expects.  (Ctrl-Alt-Del used to call INT 19h from inside the keyboard
; ISR with the guest still on the card; the boot attempt failed and the
; machine fell into ROM BASIC.)  Does not return.
;----------------------------------------------------------------------------;
bios_warm_reboot:
        rflags  r12
        ldi     r13, #1
        shl     r13, r13, #30           ; SAFFRON_FLAG_IE
        or      r12, r12, r13
        xor     r12, r12, r13
        wflags  r12                     ; interrupts off
        ldi     r10, #BDA_WARM_FLAG
        ldi     r11, #WARM_BOOT
        st.16   [r10], r11
        ldiu    r10, #KB_BDA_BASE
        st.64   [r10], r0               ; keyboard ring: the BIOS's own BDA
        ldiu    r10, #X86ACCEL_BASE
        ldi     r11, #X86ACCEL_CTL_RESET
        st.32   [r10], r11              ; stop the x86 guest, card to power-on state
        ldiu    r10, #(MMU_BASE + MMU_CTRL_OFF)
        st.64   [r10], r0               ; translation off (identity map: PC unaffected)
        tlbi    r0
        jmp     POWER_ON

;----------------------------------------------------------------------------;
; rtc_init_ticks -- BDA tick count = the RTC's time of day, as a PC BIOS sets
; it at POST: DOS takes its time of day from the tick count (it showed
; 12:01 am after every boot while POST left the count at 0).
; ticks = seconds since midnight * 1193180 / 65536
; Clobbers: r10-r13
;----------------------------------------------------------------------------;
rtc_init_ticks:
        push    r1
        push    r20
        ldi     r11, #0x04              ; hours (BCD, 24-hour: POST step 13B)
        call    cmos_read
        call    rit_bcd
        ldi     r12, #3600
        mul     r20, r11, r12
        ldi     r11, #0x02              ; minutes
        call    cmos_read
        call    rit_bcd
        ldi     r12, #60
        mul     r11, r11, r12
        add     r20, r20, r11
        ldi     r11, #0x00              ; seconds
        call    cmos_read
        call    rit_bcd
        add     r20, r20, r11
        ldiu    r12, #1193180
        mul     r20, r20, r12
        shr     r20, r20, #16           ; ticks
        ldiu    r10, #BDA_TIMER_TICKS
        st.32   [r10], r20
        ldiu    r10, #BDA_TIMER
        st.32   [r10], r20
        ldiu    r10, #BDA_MIDNIGHT
        st.8    [r10], r0
        pop     r20
        pop     r1
        ret
rit_bcd:                                ; r11 = BCD byte -> binary (clobbers r12, r13)
        shr     r13, r11, #4
        and     r11, r11, #0x0F
        ldi     r12, #10
        mul     r13, r13, r12
        add     r11, r11, r13
        ret

;----------------------------------------------------------------------------;
; INT_1C_PROC — user timer chain stub (INT 1Ch default: do nothing)
;----------------------------------------------------------------------------;
INT_1C_PROC:
        ret

;============================================================================;
;
;   INT_1A_PROC — INT 1Ah: Real-Time Clock / Timer Services
;
; AH=0  Read system timer counter
;          CX = high word of tick count, DX = low word
;          AL = midnight flag (times clock has rolled past midnight); cleared
; AH=1  Set system timer counter
;          CX:DX = new 32-bit tick count; AL midnight flag cleared
; AH=2  Read RTC time  (waits for UIP=0 to avoid torn reads)
;          CH=hours BCD, CL=minutes BCD, DH=seconds BCD, DL=daylight flag
;          CF=0 on success
; AH=3  Set RTC time
;          CH=hours BCD, CL=minutes BCD, DH=seconds BCD, DL=daylight flag
; AH=4  Read RTC date
;          CH=century BCD, CL=year BCD, DH=month BCD, DL=day BCD
;          CF=0 on success
; AH=5  Set RTC date
;          CH=century BCD, CL=year BCD, DH=month BCD, DL=day BCD
;
; Register conventions (Saffron calling convention):
;   r3  = AH (function code, from x86accel register shadow AX hi byte)
;   r5  = CH,  r6 = CL
;   r7  = DH,  r8 = DL
;   r14 = PLATFORM_BASE (invariant)
;   Scratch: r10, r11, r12
;============================================================================;
INT_1A_PROC:
        ; BIOS INT ABI: r3 = EAX (AH = function), r5 = ECX, r6 = EDX.
        ; Out: AH=00h: AL = midnight flag, CX:DX = ticks; AH=02h/04h: CX, DX =
        ; BCD time/date; CF = 1 (AH = 86h) for unsupported functions.
        ; Preserves everything except r3, r5, r6 and r10–r12.
        push    r1
        push    r4
        push    r7
        push    r8
        push    r9
        push    r20
        push    r21
        push    r22
        mov     r20, r3
        mov     r21, r5
        mov     r22, r6
        shr     r3, r20, #8
        and     r3, r3, #0xFF           ; AH
        shr     r5, r21, #8
        and     r5, r5, #0xFF           ; CH
        and     r6, r21, #0xFF          ; CL
        shr     r7, r22, #8
        and     r7, r7, #0xFF           ; DH
        and     r8, r22, #0xFF          ; DL
        shr     r4, r20, #8
        and     r4, r4, #0xFF           ; keep AH for the output step
        call    int1a_core              ; r3 = AL/AH result, r5–r8, r10 = CF
        mov     r9, r10
        ldi     r11, #-65536
        cmp     r9, r0
        bne     i1ao_err
        cmp     r4, r0
        beq     i1ao_ticks
        ldi     r10, #2
        cmp     r4, r10
        beq     i1ao_cxdx
        ldi     r10, #4
        cmp     r4, r10
        beq     i1ao_cxdx
        mov     r3, r20                 ; set functions: EAX/ECX/EDX unchanged
        mov     r5, r21
        mov     r6, r22
        bra     i1ao_flags
i1ao_err:
        and     r3, r20, r11
        ldi     r12, #0x8600            ; AH = 86h unsupported, AL = 0
        or      r3, r3, r12
        mov     r5, r21
        mov     r6, r22
        bra     i1ao_flags
i1ao_ticks:
        ldi     r12, #-256
        and     r10, r20, r12
        and     r12, r3, #0xFF
        or      r3, r10, r12            ; AL = midnight flag
        bra     i1ao_pack
i1ao_cxdx:
        mov     r3, r20
i1ao_pack:
        and     r12, r21, r11
        shl     r10, r5, #8
        or      r10, r10, r6
        and     r10, r10, #0xFFFF
        or      r5, r12, r10            ; ECX
        and     r12, r22, r11
        shl     r10, r7, #8
        or      r10, r10, r8
        and     r10, r10, #0xFFFF
        or      r6, r12, r10            ; EDX
i1ao_flags:
        rflags  r11
        ldi     r12, #-16385            ; ~(1 << 14)
        and     r11, r11, r12
        shl     r12, r9, #14
        or      r11, r11, r12
        wflags  r11                     ; CF — last flag-setting instruction
        pop     r22
        pop     r21
        pop     r20
        pop     r9
        pop     r8
        pop     r7
        pop     r4
        pop     r1
        ret

; int1a_core — in: r3 = AH, r5 = CH, r6 = CL, r7 = DH, r8 = DL
;              out: r3 = result byte, r5–r8, r10 = CF indicator
int1a_core:
        push    r1
        push    r11
        push    r12

        ; dispatch on AH (r3)
        cmp     r3, r0
        beq     int1a_ah0

        ldi     r10, #1
        cmp     r3, r10
        beq     int1a_ah1

        ldi     r10, #2
        cmp     r3, r10
        beq     int1a_ah2

        ldi     r10, #3
        cmp     r3, r10
        beq     int1a_ah3

        ldi     r10, #4
        cmp     r3, r10
        beq     int1a_ah4

        ldi     r10, #5
        cmp     r3, r10
        beq     int1a_ah5

        ; unsupported AH — return CF=1
        bra     int1a_exit_err

;----------------------------------------------------------------------------;
; AH=0: Read tick counter
;----------------------------------------------------------------------------;
int1a_ah0:
        ldiu    r10, #BDA_TIMER_TICKS
        ld.32   r11, [r10]
        ; CX = high word (r5), DX = low word (r8 treated as DX lo)
        shr     r5, r11, #16            ; CH:CL = hi word
        and     r5, r5, #0xFFFF
        and     r6, r11, #0xFFFF        ; DH:DL = lo word (packed as r6 here)
        ; r7 = DH (high byte of lo word), r8 = DL (low byte)
        shr     r7, r6, #8
        and     r7, r7, #0xFF
        and     r8, r6, #0xFF
        ; split r5 into CH (r5 hi) and CL (r6)
        mov     r12, r5
        shr     r5, r12, #8             ; CH = high byte of hi word
        and     r5, r5, #0xFF
        and     r6, r12, #0xFF          ; CL = low byte of hi word

        ; AL = midnight flag at BDA_BASE+0x70, then clear it
        ldi     r10, #BDA_MIDNIGHT
        ld.8    r3, [r10]               ; AL = midnight count
        st.8    [r10], r0               ; clear midnight flag

        bra     int1a_exit_ok

;----------------------------------------------------------------------------;
; AH=1: Set tick counter
;----------------------------------------------------------------------------;
int1a_ah1:
        ; rebuild 32-bit value from CX (r5:r6) and DX (r7:r8)
        shl     r11, r5, #8
        or      r11, r11, r6            ; hi word = (CH<<8)|CL
        shl     r11, r11, #16
        shl     r12, r7, #8
        or      r12, r12, r8            ; lo word = (DH<<8)|DL
        or      r11, r11, r12
        ldiu    r10, #BDA_TIMER_TICKS
        st.32   [r10], r11
        ldiu    r10, #BDA_TIMER
        st.32   [r10], r11
        ; clear midnight flag
        ldi     r10, #BDA_MIDNIGHT
        st.8    [r10], r0
        ldi     r3, #0                  ; AH=0
        bra     int1a_exit_ok

;----------------------------------------------------------------------------;
; AH=2: Read RTC time (wait for UIP=0 then read seconds/minutes/hours)
;----------------------------------------------------------------------------;
int1a_ah2:
        ; wait for UIP (register A bit7) to clear
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0A              ; register A
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
int1a_uip_wait:
        ld.8    r12, [r10]
        and     r12, r12, #0x80         ; UIP bit
        cmp     r12, r0
        bne     int1a_uip_wait

        ; read seconds → DH
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x00
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r7, [r10]               ; DH = seconds BCD

        ; read minutes → CL
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x02
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r6, [r10]               ; CL = minutes BCD

        ; read hours → CH
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x04
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r5, [r10]               ; CH = hours BCD

        ldi     r8, #0                  ; DL = daylight savings = 0
        ldi     r3, #0                  ; AH = 0
        bra     int1a_exit_ok

;----------------------------------------------------------------------------;
; AH=3: Set RTC time (set SET bit, write registers, clear SET bit)
;----------------------------------------------------------------------------;
int1a_ah3:
        ; set SET bit in register B to freeze clock
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0B
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r12, [r10]
        or      r12, r12, #0x80
        add     r11, r14, #RTC_ADDR
        ldi     r10, #0x0B
        st.8    [r11], r10
        add     r11, r14, #RTC_DATA
        st.8    [r11], r12

        ; write seconds (DH = r7)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x00
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r7

        ; write minutes (CL = r6)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x02
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r6

        ; write hours (CH = r5)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x04
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r5

        ; clear SET bit
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0B
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r12, [r10]
        and     r12, r12, #0x7F
        add     r11, r14, #RTC_ADDR
        ldi     r10, #0x0B
        st.8    [r11], r10
        add     r11, r14, #RTC_DATA
        st.8    [r11], r12

        ldi     r3, #0
        bra     int1a_exit_ok

;----------------------------------------------------------------------------;
; AH=4: Read RTC date
;----------------------------------------------------------------------------;
int1a_ah4:
        ; wait for UIP
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0A
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
int1a_uip_wait2:
        ld.8    r12, [r10]
        and     r12, r12, #0x80
        cmp     r12, r0
        bne     int1a_uip_wait2

        ; read day → DL
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x07
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r8, [r10]               ; DL = day BCD

        ; read month → DH
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x08
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r7, [r10]               ; DH = month BCD

        ; read year → CL
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x09
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r6, [r10]               ; CL = year BCD

        ; read century → CH (register 0x32)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x32
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r5, [r10]               ; CH = century BCD

        ldi     r3, #0
        bra     int1a_exit_ok

;----------------------------------------------------------------------------;
; AH=5: Set RTC date
;----------------------------------------------------------------------------;
int1a_ah5:
        ; set SET bit
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0B
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r12, [r10]
        or      r12, r12, #0x80
        add     r11, r14, #RTC_ADDR
        ldi     r10, #0x0B
        st.8    [r11], r10
        add     r11, r14, #RTC_DATA
        st.8    [r11], r12

        ; write day (DL = r8)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x07
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r8

        ; write month (DH = r7)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x08
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r7

        ; write year (CL = r6)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x09
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r6

        ; write century (CH = r5)
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x32
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r5

        ; clear SET bit
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x0B
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r12, [r10]
        and     r12, r12, #0x7F
        add     r11, r14, #RTC_ADDR
        ldi     r10, #0x0B
        st.8    [r11], r10
        add     r11, r14, #RTC_DATA
        st.8    [r11], r12

        ldi     r3, #0
        bra     int1a_exit_ok

int1a_exit_ok:
        pop     r12
        pop     r11
        pop     r1
        ldi     r10, #0                 ; CF = 0
        ret

int1a_exit_err:
        pop     r12
        pop     r11
        pop     r1
        ldi     r3, #0x86               ; AH = unsupported
        ldi     r10, #1                 ; CF = 1
        ret

;----------------------------------------------------------------------------;
; INT_05_PROC — INT 05h: Print Screen
;----------------------------------------------------------------------------;
; Dumps CGA text VRAM to UART (one ASCII line per screen row).
; Mirrors original INT_05_PROC behaviour.
;----------------------------------------------------------------------------;
INT_05_PROC:
        push    r1
        push    r5
        push    r10
        push    r11
        push    r12
        push    r13

        ldiu    r13, #VRAM_BASE         ; VRAM read pointer
        ldi     r12, #25                ; 25 rows

int05_row:
        cmp     r12, r0
        beq     int05_done
        ldi     r11, #80               ; 80 columns
int05_col:
        cmp     r11, r0
        beq     int05_eol
        ld.8    r5, [r13]              ; character byte
        call    bios_ser_putchar
        add     r13, r13, #2           ; skip attribute byte
        sub     r11, r11, #1
        bra     int05_col
int05_eol:
        ldi     r5, #0x0D
        call    bios_ser_putchar
        ldi     r5, #0x0A
        call    bios_ser_putchar
        sub     r12, r12, #1
        bra     int05_row
int05_done:
        pop     r13
        pop     r12
        pop     r11
        pop     r10
        pop     r5
        pop     r1
        ret

;----------------------------------------------------------------------------;
; syscall_dispatch — VEC_SYSCALL (0x80) handler
;----------------------------------------------------------------------------;
; Calling convention: r4 = service number (0–22)
; Dispatches to the BIOS service table at BIOS_SVCTBL.
; All argument registers (r5–r9) are passed through unchanged.
;----------------------------------------------------------------------------;
syscall_dispatch:
        push    r10
        push    r11

        ; Support both TRAP #0x80 (svc# in r4) and SYSCALL #num (svc# in r1).
        ; SYSCALL stores the imm24 syscall number in r1 before vectoring; the
        ; trap frame at +0x10 holds this value.  If r4 is out of range, try r1.
        ldi     r10, #BIOS_SVC_COUNT
        cmp     r4, r10
        blt     syscall_have_svc  ; r4 is a valid svc# — use it
        ; r4 out of range: load saved r1 from trap frame as syscall number
        ldiu    r10, #TRAP_FRAME
        add     r10, r10, #0x10
        ld.64   r4, [r10]
syscall_have_svc:

        ; bounds check: r4 must be < BIOS_SVC_COUNT
        ldi     r10, #BIOS_SVC_COUNT
        cmp     r4, r10
        bge     syscall_invalid

        ldi     r10, #8
        mul     r10, r4, r10            ; offset = svc_num × 8
        ldiu    r11, #BIOS_SVCTBL
        add     r10, r11, r10
        ld.64   r10, [r10]              ; load function pointer
        pop     r11
        push    r11                     ; keep r11 saved
        call    r10                     ; dispatch (return value in r5)
        bra     syscall_done

syscall_invalid:
        ldi     r5, #-1                 ; error return

syscall_done:
        pop     r11
        pop     r10
        iret

;----------------------------------------------------------------------------;
; int_1b_default — default Ctrl-Break hook (INT 1Bh): do nothing.
;----------------------------------------------------------------------------;
        align   5
int_1b_default:
        ret

;----------------------------------------------------------------------------;
; fatal_exception — default handler for all unconfigured vectors
;----------------------------------------------------------------------------;
; Reads trap frame, prints register dump to CGA and UART, halts.
;----------------------------------------------------------------------------;
fatal_exception:
        ; do not push — trap frame is already saved at TRAP_FRAME
        ldiu    r14, #PLATFORM_BASE     ; restore PLATFORM_BASE

        ; print exception header to UART (safe before CGA re-init)
        ldiu    r5, #str_exc_prefix
        call    bios_ser_puts

        ; print vector number from trap frame
        ldiu    r10, #TRAP_FRAME
        ldi     r11, #0x30
        add     r10, r10, r11
        ld.64   r9, [r10]
        call    print_hex8

        ; print saved PC
        ldiu    r5, #str_exc_pc
        call    bios_ser_puts
        ldiu    r10, #TRAP_FRAME
        ld.64   r9, [r10]              ; saved PC at +0
        ldi     r11, #7
exc_pc_print:
        ; print 8 bytes of PC as hex
        ldi     r12, #56
        ; extract byte r11 of r9 (bit shift not available; use byte-extract trick)
        sub     r2, r2, #8
        st.64   [r2], r9
        add     r12, r2, r11
        ld.8    r9, [r12]
        call    print_hex8
        add     r2, r2, #8
        sub     r11, r11, #1
        cmp     r11, r0
        bge     exc_pc_print

        ; print to CGA if possible
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW * 24)
        add     r13, r13, r10
        ldi     r7, #ATTR_ERR
        ldiu    r5, #str_exc_prefix
        call    print_str

        ; halt forever
exc_halt:
        bra     exc_halt

;----------------------------------------------------------------------------;
; INT_IRQ_PROC — placeholder ISR for unhandled hardware IRQs
;----------------------------------------------------------------------------;
; Records the IRQ line in BDA_INT_LAST and issues EOI.
;----------------------------------------------------------------------------;
INT_IRQ_PROC:
        push    r10
        push    r11
        push    r14
        ; record
        ldiu    r10, #BDA_INT_LAST
        ld.8    r11, [r10]
        add     r11, r11, #1
        st.8    [r10], r11
        ; EOI to 8259A master PIC
        ldiu    r14, #PLATFORM_BASE
        ldi     r11, #PIC_EOI
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11
        pop     r14
        pop     r11
        pop     r10
        iret

;----------------------------------------------------------------------------;
; INT_RET_PROC — generic IRET stub (software interrupt placeholder)
;----------------------------------------------------------------------------;
INT_RET_PROC:
        iret

;----------------------------------------------------------------------------;
; Exception / error strings
;----------------------------------------------------------------------------;
str_exc_prefix:
        db      0x0D, 0x0A, "*** EXCEPTION vec=0x", 0   ; (this assembler has no \r\n escapes)
str_exc_pc:
        asciiz  "  PC=0x"
