; BIOS - serial.asm
;
; INT 14h COM/serial services and UART routines for the SaffronUART.
; Console abstraction (bios_con_putchar / bios_con_getchar).
; POST COM detection and timeout initialisation.
;
; UART at PLATFORM_BASE + 0x3F8 (IBM 8250/16550 COM1 layout):
;   UART_DATA (0x3F8) — RBR (read) / THR (write) data register
;   UART_STAT (0x3FD) — LSR: bit0=DR (data ready), bit5=THRE (TX empty)
;
; Calling convention (Saffron ABI):
;   r5  = arg0 / return value
;   r6  = arg1
;   r7  = arg2 (text attribute for video calls)
;   r14 = PLATFORM_BASE (0x00F00000) — set at POST entry, never changed
;   r1  = return address (written by call, read by ret)
;   Callee-saved: r15–r31.  Scratch: r3–r13.
;
; Copyright (c) 2022-2026, 640KB and contributors. GPLv3.
;----------------------------------------------------------------------------;

;============================================================================;
;
;               * * *  S E R I A L   S E R V I C E S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; post_detect_com — POST step [37]: detect SaffronUART, store BDA entry,
;                   update EQUIP_FLAGS COM count, init COM timeouts.
;
; On Saffron there is exactly one UART, fixed at PLATFORM_BASE+0x00.  We
; verify presence by confirming TDR_EMPTY is set — an idle transmitter holds
; the bit high.  If confirmed, the MMIO base address equivalent (UART_DATA
; absolute) is stored in BDA_COM1 and the COM count in BDA_EQUIP_FLAGS is
; incremented by 1 (field at bits [11:9]).
;
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
post_detect_com:
        ; --- [37] write COM default timeouts (COM1–COM4) -------------------
        ldiu    r10, #BDA_COM_TIME
        ldi     r11, #COM_TO
        st.8    [r10], r11              ; COM1 timeout
        add     r10, r10, #1
        st.8    [r10], r11              ; COM2 timeout (unused)
        add     r10, r10, #1
        st.8    [r10], r11              ; COM3 timeout (unused)
        add     r10, r10, #1
        st.8    [r10], r11              ; COM4 timeout (unused)

        ; --- probe UART: THRE must be set on an idle transmitter ------------
        ldi     r10, #UART_STAT
        add     r10, r14, r10
        ld.8    r11, [r10]
        and     r11, r11, #UART_TDR_EMPTY   ; check THRE (bit 5)
        cmp     r11, r0
        beq     pdc_no_uart             ; UART absent or not responding

        ; --- store UART_DATA absolute address in BDA_COM1 -------------------
        ldi     r10, #UART_DATA
        add     r11, r14, r10           ; absolute MMIO address of data reg
        ldiu    r10, #BDA_COM1
        st.64   [r10], r11              ; BDA stores full 64-bit address

        ; --- increment COM port count field in BDA_EQUIP_FLAGS (bits [11:9]) --
        ldiu    r10, #BDA_EQUIP_FLAGS
        ld.64   r11, [r10]
        ldi     r12, #(1 << EQUIP_COM_BIT)
        add     r11, r11, r12
        st.64   [r10], r11

pdc_no_uart:
        ret

;----------------------------------------------------------------------------;
; INT_14_PROC — INT 14h COM services
;
; Dispatcher for the four standard IBM PC COM service functions.
; On Saffron only COM port 0 (DX=0) maps to the physical SaffronUART.
; Requests for ports 1–3 fall through to a status return with DR=0.
;
; Input (IBM INT 14h convention, mapped to Saffron registers):
;   r4  = AH (function: 0=init, 1=write, 2=read, 3=status)
;   r5  = AL (char for write; port params for init)
;   r6  = DX (port index: 0=COM1, 1=COM2, ...)
;
; Output:
;   r5  = AL (char read, or preserved for write/status)
;   r6  = AH (line status byte)
;
; r14 = PLATFORM_BASE must be valid on entry.
;----------------------------------------------------------------------------;
INT_14_PROC:
        ; BIOS INT ABI: r3 = EAX (AH = function, AL = char/params), r6 = EDX
        ; (DX = port).  Out: AH = line status, AL = char / modem status.
        ; Preserves everything except r3 and r10–r12.
        push    r1
        push    r4
        push    r5
        push    r6
        push    r13
        push    r20
        mov     r20, r3
        shr     r4, r3, #8
        and     r4, r4, #0xFF           ; AH
        and     r5, r3, #0xFF           ; AL
        and     r6, r6, #0xFFFF         ; DX
        call    int14_core              ; r6 = AH (line status), r5 = AL
        ldi     r11, #-65536
        and     r3, r20, r11
        and     r12, r6, #0xFF
        shl     r12, r12, #8
        or      r3, r3, r12
        and     r12, r5, #0xFF
        or      r3, r3, r12
        pop     r20
        pop     r13
        pop     r6
        pop     r5
        pop     r4
        pop     r1
        ret

; int14_core — in: r4 = AH, r5 = AL, r6 = DX;  out: r6 = AH, r5 = AL
int14_core:
        push    r1
        push    r15
        push    r16
        push    r17

        mov     r15, r4                 ; r15 = function (AH)
        mov     r16, r5                 ; r16 = AL (char / params)
        mov     r17, r6                 ; r17 = port index (DX)

        ; only COM1 (index 0) has hardware on Saffron; other ports are absent:
        ; status/init report 0, read/write report a timeout (AH bit 7).
        cmp     r17, r0
        bne     int14_no_port

        ; confirm BDA_COM1 was populated (port detected during POST)
        ldiu    r10, #BDA_COM1
        ld.64   r11, [r10]
        cmp     r11, r0
        beq     int14_status            ; no hardware entry — return status only

        ; dispatch on function number
        ldi     r10, #3
        cmp     r15, r10
        beq     int14_status
        ldi     r10, #2
        cmp     r15, r10
        beq     int14_read
        ldi     r10, #1
        cmp     r15, r10
        beq     int14_write
                                        ; AH=0: init — fall through

;----------------------------------------------------------------------------;
; AH=0  INT 14,0 — init COM port
;
; SaffronUART has no divisor/LCR/MCR.  Baud, parity, and word length are
; fixed by hardware.  We accept the call, ignore AL parameters, then fall
; through to return current status so callers receive a valid AH.
;----------------------------------------------------------------------------;
int14_init:
        ; nothing to programme on SaffronUART — fall through to status

;----------------------------------------------------------------------------;
; AH=3  INT 14,3 — get serial port status
;
; Builds AH (line status) from UART_STAT:
;   bit6 (THRE) ← TDR_EMPTY
;   bit0 (DR)   ← RDR_FULL
; AL (modem status) is always 0 on Saffron (no MSR).
;----------------------------------------------------------------------------;
int14_status:
        call    int14_build_status      ; r6 = line status byte
        ldi     r5, #0                  ; modem status always 0
        bra     int14_done

;----------------------------------------------------------------------------;
; AH=1  INT 14,1 — write character in AL
;
; Polls TDR_EMPTY until ready (bounded by BDA_COM_TIME timeout * 65536
; iterations, matching the original's nested loop heuristic).  On success
; AH bit7=0; on timeout AH bit7=1.
;----------------------------------------------------------------------------;
int14_write:
        ; build timeout counter from BDA_COM_TIME[0]
        ldiu    r10, #BDA_COM_TIME
        ld.8    r12, [r10]              ; r12 = timeout value (1..127)

        ldi     r10, #UART_STAT
        add     r10, r14, r10

int14_write_outer:
        cmp     r12, r0
        beq     int14_write_timeout

        ldi     r11, #0                 ; inner loop: 65536 polls per tick
int14_write_inner:
        ld.8    r13, [r10]
        and     r13, r13, #UART_TDR_EMPTY
        cmp     r13, r0
        bne     int14_write_ready
        add     r11, r11, #1
        ldi     r13, #0x10000
        cmp     r11, r13
        blt     int14_write_inner

        sub     r12, r12, #1
        bra     int14_write_outer

int14_write_ready:
        ldi     r10, #UART_DATA
        add     r10, r14, r10
        st.8    [r10], r16              ; transmit AL
        call    int14_build_status
        ; bit7=0 already (success, no timeout)
        mov     r5, r16                 ; preserve AL
        bra     int14_done

int14_write_timeout:
        call    int14_build_status
        or      r6, r6, #0x80           ; set COM_ERR_T (bit7) on timeout
        mov     r5, r16
        bra     int14_done

;----------------------------------------------------------------------------;
; AH=2  INT 14,2 — read character
;
; Polls RDR_FULL until data arrives (same timeout scheme as write).
; On success AL=char, AH=line status with error bits only; on timeout
; AH bit7=1.
;----------------------------------------------------------------------------;
int14_read:
        ldiu    r10, #BDA_COM_TIME
        ld.8    r12, [r10]

        ldi     r10, #UART_STAT
        add     r10, r14, r10

int14_read_outer:
        cmp     r12, r0
        beq     int14_read_timeout

        ldi     r11, #0
int14_read_inner:
        ld.8    r13, [r10]
        and     r13, r13, #UART_RDR_FULL
        cmp     r13, r0
        bne     int14_read_ready
        add     r11, r11, #1
        ldi     r13, #0x10000
        cmp     r11, r13
        blt     int14_read_inner

        sub     r12, r12, #1
        bra     int14_read_outer

int14_read_ready:
        ldi     r10, #UART_DATA
        add     r10, r14, r10
        ld.8    r5, [r10]               ; AL = received char
        call    int14_build_status
        and     r6, r6, #0x1E           ; preserve only error bits in AH
        bra     int14_done

int14_read_timeout:
        call    int14_build_status
        or      r6, r6, #0x80           ; COM_ERR_T
        ldi     r5, #0
        bra     int14_done

int14_no_port:
        ldi     r5, #0
        ldi     r6, #0
        sub     r10, r15, #1
        ldi     r11, #2
        cmp     r10, r11
        bgeu    int14_done              ; AH=0 init / AH=3 status → 0
        ldi     r6, #0x80               ; AH=1/2 → timeout
int14_done:
int14_exit:
        pop     r17
        pop     r16
        pop     r15
        pop     r1
        ret

;----------------------------------------------------------------------------;
; int14_build_status — build INT 14h AH line status byte from IBM LSR
;
; IBM 8250/16550 LSR (UART_STAT = PLATFORM+0x3FD):
;   Maps LSR bit5 (THRE = Transmit Holding Reg Empty) → AH bit6 (TSR empty)
;   Maps LSR bit0 (DR   = Data Ready)                 → AH bit0 (DR)
;
; out: r6 = line status byte
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
int14_build_status:
        ldi     r10, #UART_STAT
        add     r10, r14, r10
        ld.8    r11, [r10]
        ldi     r6, #0                  ; start with clean status

        ; THRE (LSR bit5 = UART_TDR_EMPTY) → AH bit6
        and     r10, r11, #UART_TDR_EMPTY
        cmp     r10, r0
        beq     ibs_no_thre
        or      r6, r6, #0x40
ibs_no_thre:

        ; DR (LSR bit0 = UART_RDR_FULL) → AH bit0
        and     r10, r11, #UART_RDR_FULL
        cmp     r10, r0
        beq     ibs_no_dr
        or      r6, r6, #0x01
ibs_no_dr:
        ret

;============================================================================;
;
;             * * *  U A R T   P R I M I T I V E S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; bios_ser_putchar — blocking TX: send byte r5 via SaffronUART
;
; Spins on TDR_EMPTY before writing to UART_DATA.
; in:  r5 = byte to transmit
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_ser_putchar:
        ; No UART detected at POST (BDA_COM1 == 0): drop the byte.  Spinning on
        ; THRE would hang forever, since an absent UART's LSR reads 0.
        ldiu    r10, #BDA_COM1
        ld.64   r11, [r10]
        cmp     r11, r0
        beq     bspc_absent
        ldi     r10, #UART_STAT
        add     r10, r14, r10
bspc_wait:
        ld.8    r11, [r10]
        and     r11, r11, #UART_TDR_EMPTY
        cmp     r11, r0
        beq     bspc_wait
        ldi     r10, #UART_DATA
        add     r10, r14, r10
        st.8    [r10], r5
bspc_absent:
        ret

;----------------------------------------------------------------------------;
; bios_ser_puts — send null-terminated string from addr r5 via UART
;
; in:  r5 = pointer to null-terminated string
; Clobbers: r5, r10, r11, r25
;----------------------------------------------------------------------------;
bios_ser_puts:
        push    r1
        push    r25
        mov     r25, r5
bsps_loop:
        ld.8    r5, [r25]
        cmp     r5, r0
        beq     bsps_done
        call    bios_ser_putchar
        add     r25, r25, #1
        bra     bsps_loop
bsps_done:
        pop     r25
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ser_getchar — blocking RX: receive one byte from SaffronUART
;
; Spins until RDR_FULL before reading UART_DATA.
; out: r5 = received byte
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_ser_getchar:
        ; No UART: return 0 instead of blocking forever.
        ldiu    r10, #BDA_COM1
        ld.64   r11, [r10]
        cmp     r11, r0
        beq     bsgc_absent
        ldi     r10, #UART_STAT
        add     r10, r14, r10
bsgc_wait:
        ld.8    r11, [r10]
        and     r11, r11, #UART_RDR_FULL
        cmp     r11, r0
        beq     bsgc_wait
        ldi     r10, #UART_DATA
        add     r10, r14, r10
        ld.8    r5, [r10]
        ret
bsgc_absent:
        ldi     r5, #0
        ret

;----------------------------------------------------------------------------;
; bios_ser_poll — non-blocking RX: return byte if available, else 0
;
; out: r5 = received byte, or 0 if UART RX FIFO empty
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
bios_ser_poll:
        ldi     r10, #UART_STAT
        add     r10, r14, r10
        ld.8    r11, [r10]
        and     r11, r11, #UART_RDR_FULL
        cmp     r11, r0
        beq     bsp_empty
        ldi     r10, #UART_DATA
        add     r10, r14, r10
        ld.8    r5, [r10]
        ret
bsp_empty:
        ldi     r5, #0
        ret

;============================================================================;
;
;           * * *  C O N S O L E   A B S T R A C T I O N  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; bios_con_putchar — write one char to both CGA video and UART
;
; Multiplexes output so every character appears on screen and on the serial
; line simultaneously.  r7 is forwarded to bios_vid_putchar as the CGA
; attribute; it is not relevant to the UART path.
;
; in:  r5 = ASCII char   r7 = CGA attribute (0 → BDA default)
; Clobbers: r5, r6, r10, r11, r25, r26
;----------------------------------------------------------------------------;
bios_con_putchar:
        push    r1
        push    r25
        push    r26
        mov     r25, r5                 ; preserve char across subcalls
        mov     r26, r7                 ; preserve attr
        call    bios_vid_putchar
        mov     r5, r25
        mov     r7, r26
        call    bios_ser_putchar
        pop     r26
        pop     r25
        pop     r1
        ret

