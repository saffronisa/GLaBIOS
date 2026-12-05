; GLaBIOS Saffron Edition — storage.asm
;----------------------------------------------------------------------------;
; INT 13h disk services for the IBM-compatible ATA/IDE storage controller.
;
; IDE primary channel at PLATFORM_BASE+0x1F0–0x1F7 / +0x3F6.
; Replaces old AtaMmioDevice (PLATFORM+0x5000, 64-bit DMA registers).
; All data transfers are byte-at-a-time PIO (512 ld.8/st.8 per sector).
;
; Floppy (FDC): FDC_ENABLE = 1, 8272A driver.  IRQ 6 driven via BDA_FDC_IRQ_FLAG.
; Cassette stubs:     CASSETTE  = 0, cassette calls return AH=0x86, CF=1.
;
; Register conventions (see glabios.asm / firmware/glabios.asm):
;   r0   = zero
;   r1   = ra (return address)
;   r2   = sp
;   r14  = PLATFORM_BASE (set at POST, never changed)
;   r5–r9  args / scratch
;   r10–r13 scratch
;   r15+ callee-saved where noted
;
; Calling convention for exported storage helpers:
;   bios_ata_read / bios_ata_write:
;       r5 = drive (0–3)
;       r6 = LBA bits [31:0]
;       r7 = LBA bits [47:32]
;       r8 = sector count
;       r9 = buffer address (RAM)
;     → r5 = 0 on success, error code on failure
;
;   bios_ata_ident:
;       r5 = drive (0–3)
;       r6 = 512-byte buffer address
;     → r5 = 0 on success, error code on failure
;
;   bios_ata_status:
;       r5 = drive (0–1)
;     → r5 = raw IDE status byte
;
;   boot_add_entry:
;       r5 = drive index (ATA) or seg byte (ROM)
;       r6 = BOOT_TYPE_*
;     → (no return value)
;
;   ata_probe_drive:
;       r5 = drive index (0–3)
;     → (no return value; updates BDA and BOOT table)
;
; INT 13h (INT_13_PROC):
;   AH = function, DL = drive (0x80..0x83 = HD 0..3, <0x80 = floppy stub)
;   See individual function comments for in/out parameters.
;----------------------------------------------------------------------------;

;============================================================================;
;
;                    * * *  I N T   1 3 h  D I S P A T C H  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; INT_13_PROC — INT 13h disk services, BIOS INT ABI (x86 register shadow)
;
; in:  r3 = EAX (AH = function, AL = count), r4 = EBX (BX = buffer offset),
;      r5 = ECX (CH, CL), r6 = EDX (DH = head, DL = drive), r9 = ES base
;      (flat buffer = r9 + BX)
; out: AH = status (0 = ok), CF = error; AL = sectors done (02h–04h);
;      AH=08h: BL = type, CX/DX = geometry; AH=15h: CX:DX = sector count.
;      Registers a function does not return are passed back unchanged.
; Preserves everything except r3–r6 and r10–r12.
;----------------------------------------------------------------------------;
INT_13_PROC:
        push    r1
        push    r7
        push    r8
        push    r9
        push    r20
        push    r21
        push    r22
        push    r23
        mov     r20, r3                 ; EAX
        mov     r21, r4                 ; EBX
        mov     r22, r5                 ; ECX
        mov     r23, r6                 ; EDX
        ; unpack into the core layout
        and     r10, r4, #0xFFFF
        add     r9, r9, r10             ; flat buffer = ES base + BX
        and     r8, r6, #0xFF           ; DL
        shr     r7, r6, #8
        and     r7, r7, #0xFF           ; DH
        and     r6, r22, #0xFF          ; CL
        shr     r5, r22, #8
        and     r5, r5, #0xFF           ; CH
        and     r4, r3, #0xFF           ; AL
        shr     r3, r3, #8
        and     r3, r3, #0xFF           ; AH
        call    int13_core              ; r3 = status, r4..r8 = results, r10 = CF
        mov     r9, r10                 ; keep CF (r9 is restored at exit)

        ; EAX = EAX[31:16] | status<<8 | AL
        ldi     r11, #-65536
        and     r12, r20, r11
        and     r3, r3, #0xFF
        shl     r3, r3, #8
        or      r3, r3, r12
        shr     r10, r20, #8
        and     r10, r10, #0xFF         ; function
        ldi     r11, #0x08
        cmp     r10, r11
        beq     i13o_params
        ldi     r11, #0x15
        cmp     r10, r11
        beq     i13o_type
        sub     r11, r10, #2
        ldi     r12, #3
        cmp     r11, r12
        bltu    i13o_count              ; AH = 02h..04h
        and     r12, r20, #0xFF         ; AL unchanged
        or      r3, r3, r12
        mov     r4, r21
        mov     r5, r22
        mov     r6, r23
        bra     i13o_flags
i13o_count:
        and     r12, r4, #0xFF          ; AL = sectors transferred
        or      r3, r3, r12
        mov     r4, r21
        mov     r5, r22
        mov     r6, r23
        bra     i13o_flags
i13o_params:                            ; AL = 0, BL = type, CX = cyl/sec, DX = head/drives
        ldi     r11, #-256
        and     r12, r4, #0xFF
        and     r4, r21, r11
        or      r4, r4, r12
        ldi     r11, #-65536
        and     r12, r22, r11
        and     r10, r5, #0xFF
        shl     r10, r10, #8
        or      r12, r12, r10
        and     r10, r6, #0xFF
        or      r5, r12, r10
        and     r12, r23, r11
        and     r10, r7, #0xFF
        shl     r10, r10, #8
        or      r12, r12, r10
        and     r10, r8, #0xFF
        or      r6, r12, r10
        bra     i13o_flags
i13o_type:                              ; AH = type, CX:DX = sector count
        and     r12, r20, #0xFF
        or      r3, r3, r12
        and     r10, r23, #0x80         ; DL < 80h: a floppy keeps CX:DX (only
        cmp     r10, r0                 ; disks return a sector count; IO.SYS
        bne     i13o_type_disk          ; keeps state in CX across the call)
        mov     r4, r21
        mov     r5, r22
        mov     r6, r23
        bra     i13o_flags
i13o_type_disk:
        shl     r10, r4, #16
        and     r12, r6, #0xFFFF
        or      r10, r10, r12           ; 32-bit sector count
        ldi     r11, #-65536
        and     r12, r22, r11
        shr     r5, r10, #16
        or      r5, r5, r12             ; CX = high word
        and     r12, r23, r11
        and     r6, r10, #0xFFFF
        or      r6, r6, r12             ; DX = low word
        mov     r4, r21
i13o_flags:
        ; CF = r9 — the final flag-setting instruction (pop/ret keep flags)
        rflags  r11
        ldi     r12, #-16385            ; ~(1 << 14)
        and     r11, r11, r12
        shl     r12, r9, #14
        or      r11, r11, r12
        wflags  r11
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r9
        pop     r8
        pop     r7
        pop     r1
        ret

;----------------------------------------------------------------------------;
; int13_core — internal INT 13h dispatcher
; in: r3 = AH, r4 = AL, r5 = CH, r6 = CL, r7 = DH, r8 = DL, r9 = flat buffer
; out: r3 = status, r4–r8 = results, r10 = CF indicator
;----------------------------------------------------------------------------;
int13_core:
        push    r1
        push    r20
        push    r21
        push    r22

        ; ── save incoming regs into callee-saved slots ────────────────────────
        ; r20 = AH (function), r21 = DL (drive), r22 = scratch
        ; The INT 13h ABI uses Saffron registers as follows:
        ;   r3  = AH (function number)
        ;   r4  = AL (sector count for read/write)
        ;   r5  = CH (cylinder high)
        ;   r6  = CL (sector/cylinder bits)
        ;   r7  = DH (head)
        ;   r8  = DL (drive)
        ;   r9  = ES:BX flattened buffer address
        ; Callers populate these before jumping here.

        ; r20 = function (AH)
        mov     r20, r3
        ; r21 = drive (DL)
        mov     r21, r8

        ; ── floppy (DL < 0x80) has its own dispatcher (incl. AH=01h) ────────
        ; Saffron has no FDC (FDC_ENABLE = 0).
        ; All floppy INT 13h calls return AH=0x01 (bad command), CF=1.
        ldi     r10, #0x80
        cmp     r21, r10
        blt     int_13_fdc_stub

        ; ── hard disk dispatch (DL >= 0x80) ────────────────────────────────
        ; Translate DL to drive index 0–3: drive = DL - 0x80
        ldi     r10, #0x80
        sub     r22, r21, r10           ; r22 = drive index (0–3)

        ; Bounds check: drive must exist (index < BDA_HD_COUNT, at most 2)
        ldi     r10, #BDA_HD_COUNT
        ld.8    r10, [r10]
        cmp     r22, r10
        bgeu    int_13_bad_cmd

        ; BIOS disk number -> IDE slot (POST's map: a CD-ROM or an empty
        ; master moves the hard disks).  From here on r21 = 80h + slot.
        ldiu    r10, #ATA_HD_MAP
        add     r10, r10, r22
        ld.8    r22, [r10]
        add     r21, r22, #0x80

        ; AH=01h reports the previous status, so test it before clearing it
        ldi     r10, #1
        cmp     r20, r10
        beq     int_13_status

        ; Clear last HD status
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0

        ; Dispatch on function number
        cmp     r20, r0
        beq     int_13_reset

        ldi     r10, #2
        cmp     r20, r10
        beq     int_13_read

        ldi     r10, #3
        cmp     r20, r10
        beq     int_13_write

        ldi     r10, #4
        cmp     r20, r10
        beq     int_13_verify

        ldi     r10, #5
        cmp     r20, r10
        beq     int_13_format_stub

        ldi     r10, #8
        cmp     r20, r10
        beq     int_13_get_params

        ldi     r10, #0x15
        cmp     r20, r10
        beq     int_13_get_type

        ; unknown function
        bra     int_13_bad_cmd

;----------------------------------------------------------------------------;
; int_13_bad_cmd — return AH=0x01 invalid command, CF=1
;----------------------------------------------------------------------------;
int_13_bad_cmd:
        ldi     r3, #0x01               ; AH = invalid command
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r3
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; INT 13, 0: Reset ATA/IDE controller (software reset via Device Control)
;----------------------------------------------------------------------------;
; Input:  AH=0, DL=drive (0x80–0x83)
; Output: AH=0 success, CF=0
;----------------------------------------------------------------------------;
int_13_reset:
        ; Assert SRST (bit2) in Device Control, then deassert
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        ldi     r11, #0x04              ; SRST bit
        st.8    [r10], r11
        ; hold reset briefly (a few polls is enough in simulation)
        ldi     r11, #IDE_STATUS
        add     r10, r14, r11
        ldiu    r12, #100000            ; bounded: a drive may never show BSY
int_13_reset_wait_bsy:
        ld.8    r11, [r10]
        and     r11, r11, #IDE_BSY
        cmp     r11, r0
        bne     int_13_reset_bsy_seen
        sub     r12, r12, #1
        bne     int_13_reset_wait_bsy
int_13_reset_bsy_seen:
        ; deassert SRST
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0
        ; wait for BSY to clear
        ldi     r11, #IDE_STATUS
        add     r10, r14, r11
        ldiu    r12, #1000000
int_13_reset_poll:
        ld.8    r11, [r10]
        and     r11, r11, #IDE_BSY
        cmp     r11, r0
        beq     int_13_reset_ready
        sub     r12, r12, #1
        bne     int_13_reset_poll
        ldi     r3, #0x80               ; timeout
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r3
        bra     int_13_exit_err
int_13_reset_ready:

        ldi     r3, #0                  ; AH = 0 (success)
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; INT 13, 1: Get last operation status
;----------------------------------------------------------------------------;
; Output: AH = last HD status, CF = AH != 0
;----------------------------------------------------------------------------;
int_13_status:
        ldi     r10, #BDA_HD_LAST_ST
        ld.8    r3, [r10]               ; AH = last status
        cmp     r3, r0
        beq     int_13_exit_ok
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; INT 13, 2: Read sectors
;----------------------------------------------------------------------------;
; Input:
;   AL (r4)  = sector count (1–128)
;   CH (r5)  = cylinder low byte
;   CL (r6)  = sector [5:0] | cylinder high [7:6]
;   DH (r7)  = head
;   DL (r8)  = drive (0x80–0x83)
;   ES:BX (r9) = flat buffer address
;
; Output: AL = sectors transferred, AH = status, CF
;----------------------------------------------------------------------------;
int_13_read:
        call    int13_chs_lba           ; r10 = LBA, ZF=0 → bad parameters
        bne     int_13_bad_param
        sub     r5, r21, #0x80          ; drive index
        mov     r6, r10                 ; LBA
        ldi     r7, #0
        mov     r8, r4                  ; count
        call    ata_read_sector         ; r9 = buffer
        bra     int_13_xfer_done

;----------------------------------------------------------------------------;
; INT 13, 3: Write sectors — same parameters as AH=02h
;----------------------------------------------------------------------------;
int_13_write:
        call    int13_chs_lba
        bne     int_13_bad_param
        sub     r5, r21, #0x80
        mov     r6, r10
        ldi     r7, #0
        mov     r8, r4
        call    ata_write_sector
        bra     int_13_xfer_done

;----------------------------------------------------------------------------;
; INT 13, 4: Verify sectors — one READ VERIFY SECTORS command for the whole
; range: nothing is transferred (the caller's buffer is not touched).
;----------------------------------------------------------------------------;
int_13_verify:
        call    int13_chs_lba
        bne     int_13_bad_param
        sub     r5, r21, #0x80
        mov     r6, r10                 ; LBA
        and     r8, r4, #0xFF           ; count
        call    ata_verify_sector
        ; fall through

; r5 = 0 / error code from the ATA routine; AL = r4 on success, 0 on error
int_13_xfer_done:
        mov     r3, r5
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r3
        cmp     r5, r0
        beq     int_13_exit_ok
        ldi     r4, #0
        bra     int_13_exit_err

; AH = 01h invalid parameter (count 0, sector 0/>63, head >15), AL = 0
int_13_bad_param:
        ldi     r3, #0x01
        ldi     r4, #0
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r3
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; int13_chs_lba — validate CHS + count and convert to LBA (16 heads, 63 spt)
; in:  r4 = AL count, r5 = CH, r6 = CL, r7 = DH
; out: r10 = LBA; ZF=1 valid, ZF=0 invalid
; Clobbers: r11, r12
;----------------------------------------------------------------------------;
int13_chs_lba:
        and     r11, r4, #0xFF
        cmp     r11, r0
        beq     icl_bad                 ; count 0
        and     r12, r6, #0x3F          ; sector (1-based)
        cmp     r12, r0
        beq     icl_bad                 ; sector 0
        ldi     r11, #16
        cmp     r7, r11
        bgeu    icl_bad                 ; head > 15
        shr     r10, r6, #6
        shl     r10, r10, #8
        or      r10, r10, r5            ; cylinder (10 bits)
        ldi     r11, #16
        mul     r10, r10, r11
        add     r10, r10, r7            ; * heads + head
        ldi     r11, #63
        mul     r10, r10, r11
        sub     r12, r12, #1
        add     r10, r10, r12           ; * spt + sector-1
        cmp     r0, r0                  ; ZF = 1
        ret
icl_bad:
        ldi     r11, #1
        cmp     r11, r0                 ; ZF = 0
        ret

;----------------------------------------------------------------------------;
int_13_format_stub:
        ldi     r3, #0x0C               ; write fault / unsupported
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r3
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; INT 13, 8: Get drive parameters
;----------------------------------------------------------------------------;
; Output:
;   AH = 0
;   AL = 0
;   BL = drive type (03 = fixed)
;   CH = max cylinder low byte
;   CL = max sector [5:0] | max cylinder high [7:6]
;   DH = max head
;   DL = number of drives
;   CF = 0
;
; Returns fixed geometry: 1023 cyls, 16 heads, 63 sectors (16 GB addressable)
;----------------------------------------------------------------------------;
int_13_get_params:
        ; DL = number of hard disks
        ldi     r10, #BDA_HD_COUNT
        ld.8    r8, [r10]               ; DL = drive count

        ; Return fixed CHS: cyl=1023, head=15 (0-based max), sec=63
        ; CH = cyl low = 1023 & 0xFF = 0xFF
        ldi     r5, #0xFF               ; CH
        ; CL = sec[5:0] | cyl_hi[7:6]: sec=63=0x3F, cyl_hi = (1023>>8)&0x3 = 0x3
        ;      = 0x3F | (0x3 << 6) = 0x3F | 0xC0 = 0xFF
        ldi     r6, #0xFF               ; CL
        ; DH = max head = 15 (0-based)
        ldi     r7, #15                 ; DH
        ; BL = drive type 3 = fixed disk
        ldi     r4, #3                  ; BL (AL slot)
        ldi     r3, #0                  ; AH = 0

        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; INT 13, 0x15: Get disk type
;----------------------------------------------------------------------------;
; Output:
;   AH = 3 (fixed disk)
;   BX:CX = number of 512-byte sectors (from ATA IDENTIFY, words 60–61)
;   CF = 0
;----------------------------------------------------------------------------;
int_13_get_type:
        push    r23

        ; Issue IDENTIFY to get sector count
        sub     r5, r21, #0x80          ; drive index
        ldi     r6, #ATA_SCRATCH        ; buffer
        call    bios_ata_ident

        cmp     r5, r0
        bne     int_13_get_type_err

        ; IDENTIFY word 60 (bytes 120–121) = LBA 28-bit sector count lo
        ; IDENTIFY word 61 (bytes 122–123) = LBA 28-bit sector count hi
        ldi     r10, #(ATA_SCRATCH + 120)
        ld.32   r23, [r10]              ; r23 = 32-bit sector count

        ; CX = low 16, BX = high 16
        and     r6, r23, #0xFFFF        ; CX
        shr     r4, r23, #16            ; BX (high 16 in AL slot)
        ldi     r3, #3                  ; AH = 3 (fixed disk)

        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        pop     r23
        bra     int_13_exit_ok

int_13_get_type_err:
        ldi     r3, #0                  ; AH = 0 (no disk)
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        pop     r23
        bra     int_13_exit_ok          ; CF=0, AH=0 signals no drive

;============================================================================;
;
;               * * *  F D C  I N T  1 3 h  D I S P A T C H  * * *
;
; FDC_ENABLE = 1: 8272A driver.  DL < 0x80 = floppy drive 0-3.
; All floppy reads/writes are IRQ 6 driven (irq_do_fdc sets BDA_FDC_IRQ_FLAG).
;
; Register conventions:
;   r20 = AH (function)
;   r21 = DL (drive number, 0 or 1)
;   r22 = scratch
;
;============================================================================;
int_13_fdc_stub:
        if      FDC_ENABLE

        ; ── floppy dispatch (DL < 0x80) ────────────────────────────────────
        ; Drive number = DL (already in r21).  Floppy drives 0–3 only.
        ldi     r10, #4
        cmp     r21, r10
        bge     fdc_13_bad_cmd          ; drive > 3 → error

        ; Dispatch on AH
        cmp     r20, r0
        beq     fdc_13_reset

        ldi     r10, #1
        cmp     r20, r10
        beq     fdc_13_get_status

        ldi     r10, #2
        cmp     r20, r10
        beq     fdc_13_read

        ldi     r10, #3
        cmp     r20, r10
        beq     fdc_13_write

        ldi     r10, #4
        cmp     r20, r10
        beq     fdc_13_verify

        ldi     r10, #8
        cmp     r20, r10
        beq     fdc_13_get_params

        ldi     r10, #0x15
        cmp     r20, r10
        beq     fdc_13_type

        ldi     r10, #0x16
        cmp     r20, r10
        beq     fdc_13_changeline

        ldi     r10, #0x17              ; set DASD type (FORMAT): nothing to set
        cmp     r20, r10
        beq     fdc_13_ok

        bra     fdc_13_bad_cmd

;----------------------------------------------------------------------------;
; fdc_13_bad_cmd — AH=0x01 (invalid command), CF=1
;----------------------------------------------------------------------------;
fdc_13_bad_cmd:
        ldi     r3, #0x01
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; AH=0: Reset FDC
;----------------------------------------------------------------------------;
fdc_13_reset:
        call    fdc_init
        ldi     r3, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=1: Get last FDC operation status
;----------------------------------------------------------------------------;
fdc_13_get_status:
        ldi     r10, #BDA_FD_LAST_OP
        ld.8    r3, [r10]               ; AH = last status
        cmp     r3, r0
        beq     int_13_exit_ok
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; AH=2: Read sectors
; Input:  AL(r4)=count, CH(r5)=track, CL(r6)=sector(1-based),
;         DH(r7)=head, DL(r21)=drive, r9=flat buf
;----------------------------------------------------------------------------;
fdc_13_read:
        push    r23
        push    r24
        push    r25
        push    r26
        push    r27
        push    r28

        mov     r23, r4                 ; r23 = count
        mov     r24, r5                 ; r24 = track (CH)
        mov     r25, r6                 ; r25 = first sector (CL, 1-based)
        mov     r26, r7                 ; r26 = head (DH)
        mov     r27, r9                 ; r27 = buffer
        ldi     r28, #0                 ; r28 = sectors done

fdc_13_rd_loop:
        cmp     r28, r23
        bge     fdc_13_rd_ok

        mov     r5, r21                 ; drive
        mov     r6, r24                 ; track
        mov     r7, r26                 ; head
        add     r8, r25, r28            ; sector = base + done (1-based)
        mov     r9, r27
        call    fdc_read_sector

        cmp     r5, r0
        bne     fdc_13_rd_err

        add     r27, r27, #512
        add     r28, r28, #1
        bra     fdc_13_rd_loop

fdc_13_rd_err:
        mov     r3, r5
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        mov     r4, r28
        pop     r28
        pop     r27
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_err

fdc_13_rd_ok:
        ldi     r3, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        mov     r4, r28
        pop     r28
        pop     r27
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=3: Write sectors (same parameter layout as read)
;----------------------------------------------------------------------------;
fdc_13_write:
        push    r23
        push    r24
        push    r25
        push    r26
        push    r27
        push    r28

        mov     r23, r4
        mov     r24, r5
        mov     r25, r6
        mov     r26, r7
        mov     r27, r9
        ldi     r28, #0

fdc_13_wr_loop:
        cmp     r28, r23
        bge     fdc_13_wr_ok

        mov     r5, r21
        mov     r6, r24
        mov     r7, r26
        add     r8, r25, r28
        mov     r9, r27
        call    fdc_write_sector

        cmp     r5, r0
        bne     fdc_13_wr_err

        add     r27, r27, #512
        add     r28, r28, #1
        bra     fdc_13_wr_loop

fdc_13_wr_err:
        mov     r3, r5
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        mov     r4, r28
        pop     r28
        pop     r27
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_err

fdc_13_wr_ok:
        ldi     r3, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        mov     r4, r28
        pop     r28
        pop     r27
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=4: Verify sectors (read and discard to a scratch buffer)
;----------------------------------------------------------------------------;
fdc_13_verify:
        push    r23
        push    r24
        push    r25
        push    r26
        push    r28

        mov     r23, r4
        mov     r24, r5
        mov     r25, r6
        mov     r26, r7
        ldi     r28, #0

fdc_13_vfy_loop:
        cmp     r28, r23
        bge     fdc_13_vfy_ok

        mov     r5, r21
        mov     r6, r24
        mov     r7, r26
        add     r8, r25, r28
        ldi     r9, #ATA_SCRATCH
        call    fdc_read_sector

        cmp     r5, r0
        bne     fdc_13_vfy_err

        add     r28, r28, #1
        bra     fdc_13_vfy_loop

fdc_13_vfy_err:
        mov     r3, r5
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        pop     r28
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_err

fdc_13_vfy_ok:
        ldi     r3, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        pop     r28
        pop     r26
        pop     r25
        pop     r24
        pop     r23
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=8: Get drive parameters, from the CMOS drive type (fdc_drive_type)
; Out: BL(r4) = type, CH(r5) = max cylinder, CL(r6) = sectors/track,
;      DH(r7) = max head, DL(r8) = drives installed.  No drive: all 0 but DL.
;----------------------------------------------------------------------------;
fdc_13_get_params:
        call    fdc_drive_count         ; r11
        mov     r8, r11                 ; DL = drives installed
        cmp     r21, r11
        bge     fgp_none
        call    fdc_drive_type          ; r11 = CMOS type
        mov     r4, r11                 ; BL
        ldi     r7, #1                  ; DH = max head
        ldi     r5, #79                 ; 3.5" 1.44 MB (type 4) by default
        ldi     r6, #18
        ldi     r10, #3                 ; 3.5" 720 KB
        cmp     r11, r10
        bne     fgp_t2
        ldi     r6, #9
        bra     fdc_13_ok
fgp_t2:
        ldi     r10, #2                 ; 5.25" 1.2 MB
        cmp     r11, r10
        bne     fgp_t1
        ldi     r6, #15
        bra     fdc_13_ok
fgp_t1:
        ldi     r10, #1                 ; 5.25" 360 KB
        cmp     r11, r10
        bne     fgp_t5
        ldi     r5, #39
        ldi     r6, #9
        bra     fdc_13_ok
fgp_t5:
        ldi     r10, #5                 ; 3.5" 2.88 MB
        cmp     r11, r10
        bne     fdc_13_ok
        ldi     r6, #36
        bra     fdc_13_ok
fgp_none:
        ldi     r4, #0
        ldi     r5, #0
        ldi     r6, #0
        ldi     r7, #0
fdc_13_ok:
        ldi     r3, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=15h: Get drive type.  AH = 02h (diskette drive with change line) for an
; installed drive, 00h for none.  CX:DX = 0.
;----------------------------------------------------------------------------;
fdc_13_type:
        call    fdc_drive_count
        ldi     r3, #0
        cmp     r21, r11
        bge     fdc_type_done
        ldi     r3, #2
fdc_type_done:
        ldi     r4, #0
        ldi     r6, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        bra     int_13_exit_ok

;----------------------------------------------------------------------------;
; AH=16h: Disk change status.  The drive's change line (DIR bit 7) is set
; when a disk is inserted or ejected; DOS asks here before trusting its
; cached FAT/directory.  Changed: AH = 06h, CF = 1, and the line is reset
; with a recalibrate (a step with a disk in the drive clears it; with no
; disk it stays set and the next read fails "not ready").  Not changed:
; AH = 0, CF = 0.  No such drive: AH = 80h, CF = 1.
;----------------------------------------------------------------------------;
fdc_13_changeline:
        call    fdc_drive_count
        cmp     r21, r11
        bge     fcl_timeout
        mov     r5, r21
        call    fdc_motor_on            ; selects the drive
        ldi     r10, #FDC_DIR
        add     r10, r14, r10
        ld.8    r11, [r10]
        and     r11, r11, #0x80
        cmp     r11, r0
        beq     fdc_13_ok               ; not changed
        mov     r5, r21
        call    fdc_recalibrate         ; reset the change line
        ldi     r3, #0x06
        bra     fcl_err
fcl_timeout:
        ldi     r3, #0x80
fcl_err:
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        bra     int_13_exit_err

        else

        ; FDC disabled: return unsupported
        ldi     r3, #0x01
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r3
        bra     int_13_exit_err

        endif

;============================================================================;
;
;           * * *  C A S S E T T E  S T U B S  (CASSETTE = 0)  * * *
;
; No cassette interface on Saffron.  Calls return AH=0x86 (not supported).
;
;============================================================================;
int_13_cassette_stub:
        ; CASSETTE = 0: not supported on Saffron.
        ldi     r3, #0x86               ; AH = function not supported
        bra     int_13_exit_err

;----------------------------------------------------------------------------;
; INT_13_PROC exit paths
;----------------------------------------------------------------------------;
int_13_exit_ok:
        ; AH = r3, CF = 0
        ; Clear carry: on Saffron there is no FLAGS carry-set instruction,
        ; so we encode success/failure in the return value register.
        ; The INT 13h ABI wrapper (in bios_services.asm or IVT) reads r3 (AH)
        ; and sets CF = (AH != 0) before iret.
        ldi     r10, #0                 ; CF indicator = 0 (success)
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

int_13_exit_err:
        ; AH = r3 (non-zero error), CF indicator = 1
        ldi     r10, #1                 ; CF indicator = 1 (error)
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;============================================================================;
;
;               * * *  A T A / I D E  C O R E  R O U T I N E S  * * *
;
; IBM-compatible PIO transfers. r14 = PLATFORM_BASE (invariant).
; Each sector requires 512 individual byte reads/writes from IDE_DATA (0x1F0).
;
;============================================================================;

;----------------------------------------------------------------------------;
; ide_select — set up Drive/Head and LBA registers for one sector
;
; In:  r20 = drive (0=master, 1=slave)
;      r21 = LBA[31:0]
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
ide_select:
        ; suppress IRQs during PIO
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        ldi     r11, #0x02              ; nIEN
        st.8    [r10], r11

        ; Drive/Head = 0xE0 | (slave<<4) | LBA[27:24]
        shr     r11, r21, #24
        and     r11, r11, #0x0F
        shl     r10, r20, #4
        and     r10, r10, #0x10
        or      r11, r11, r10
        or      r11, r11, #IDE_DRVHD_BASE
        ldi     r10, #IDE_DRVHD
        add     r10, r14, r10
        st.8    [r10], r11

        ; LBA bytes [7:0], [15:8], [23:16]
        and     r11, r21, #0xFF
        ldi     r10, #IDE_LBA0
        add     r10, r14, r10
        st.8    [r10], r11
        shr     r11, r21, #8
        and     r11, r11, #0xFF
        ldi     r10, #IDE_LBA1
        add     r10, r14, r10
        st.8    [r10], r11
        shr     r11, r21, #16
        and     r11, r11, #0xFF
        ldi     r10, #IDE_LBA2
        add     r10, r14, r10
        st.8    [r10], r11

        ; sector count = 1 (we loop one sector at a time)
        ldi     r10, #IDE_COUNT
        add     r10, r14, r10
        ldi     r11, #1
        st.8    [r10], r11
        ret

;----------------------------------------------------------------------------;
; ide_wait_bsy — poll IDE_STATUS until BSY clears; return status in r11
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
ide_wait_bsy:
        ldi     r10, #IDE_STATUS
        add     r10, r14, r10
ide_wait_bsy_loop:
        ld.8    r11, [r10]
        and     r11, r11, #IDE_BSY
        cmp     r11, r0
        bne     ide_wait_bsy_loop
        ; re-read full status
        ldi     r10, #IDE_STATUS
        add     r10, r14, r10
        ld.8    r11, [r10]
        ret

;----------------------------------------------------------------------------;
; ata_read_sector — read one or more sectors via IDE PIO
;
; One READ SECTORS command per 256 sectors; each sector is waited for (BSY
; clear, DRQ set) and moved 8 bytes at a time (the data register streams a
; 64-bit load as 8 consecutive bytes).
;
; Input:
;   r5 = drive index (0=master, 1=slave)
;   r6 = LBA [31:0]
;   r7 = LBA [47:32] (ignored — LBA28 only)
;   r8 = sector count
;   r9 = destination buffer address
;
; Output:
;   r5 = 0 on success, IDE error byte on failure
;
; Clobbers: r10, r11, r20–r24 (saved)
;----------------------------------------------------------------------------;
ata_read_sector:
        push    r1
        push    r20
        push    r21
        push    r22
        push    r23
        push    r24

        mov     r20, r5                 ; drive
        mov     r21, r6                 ; current LBA
        mov     r22, r8                 ; remaining count
        mov     r23, r9                 ; buffer pointer
        cmp     r22, r0                 ; count 0 would underflow the loop
        beq     ata_rs_bad_count

ata_rs_loop:
        call    ide_select              ; Drive/Head + LBA regs (r20, r21)
        call    ide_chunk               ; r24 = sectors in this command, count reg set

        ; issue READ SECTORS command
        ldi     r11, #IDE_CMD
        add     r10, r14, r11
        ldi     r11, #IDE_CMD_READ
        st.8    [r10], r11
        add     r21, r21, r24           ; LBA / count after this command
        sub     r22, r22, r24

ata_rs_sector:
        call    ide_wait_bsy            ; r11 = status after BSY clears

        ; check ERR bit
        and     r10, r11, #IDE_ERR_BIT
        cmp     r10, r0
        bne     ata_rs_error

        ; DRQ must be set to transfer data
        and     r10, r11, #IDE_DRQ
        cmp     r10, r0
        beq     ata_rs_error

        ; read 512 bytes from data register into buffer, 8 at a time
        ldi     r11, #IDE_DATA
        add     r10, r14, r11           ; r10 = IDE data reg address (constant in loop)
        ldi     r11, #64
ata_rs_data:
        ld.64   r5, [r10]               ; 8 bytes from the IDE data port
        st.64   [r23], r5               ; store to buffer
        add     r23, r23, #8
        sub     r11, r11, #1
        cmp     r11, r0
        bne     ata_rs_data

        sub     r24, r24, #1            ; next sector of this command
        cmp     r24, r0
        bne     ata_rs_sector
        cmp     r22, r0                 ; next command
        bne     ata_rs_loop

        ; re-enable IRQs
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0

        ldi     r5, #0
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

ata_rs_bad_count:
        ldi     r5, #0x01               ; invalid parameter
        bra     ata_rs_err_store
ata_rs_error:
        ldi     r11, #IDE_ERR
        add     r10, r14, r11
        ld.8    r5, [r10]
        cmp     r5, r0
        bne     ata_rs_err_store
        ldi     r5, #0x04               ; generic ABRT if error reg is zero
ata_rs_err_store:
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r5
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0              ; re-enable IRQs
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; ide_chunk — sectors for the next command: r24 = min(r22, 256), written to
; the sector count register (256 is written as 0).
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
ide_chunk:
        ldi     r24, #256
        cmp     r22, r24
        bgeu    ide_chunk_set
        mov     r24, r22
ide_chunk_set:
        and     r11, r24, #0xFF
        ldi     r10, #IDE_COUNT
        add     r10, r14, r10
        st.8    [r10], r11
        ret

;----------------------------------------------------------------------------;
; ata_write_sector — write one or more sectors via IDE PIO
;
; One WRITE SECTORS command per 256 sectors, 8 bytes per data-port store.
;
; Input:  r5=drive, r6=LBA_lo, r7=LBA_hi (ignored), r8=count, r9=source buf
; Output: r5=0 success / IDE error byte on failure
; Clobbers: r10, r11, r12, r20–r24 (saved)
;----------------------------------------------------------------------------;
ata_write_sector:
        push    r1
        push    r20
        push    r21
        push    r22
        push    r23
        push    r24

        mov     r20, r5
        mov     r21, r6
        mov     r22, r8
        mov     r23, r9
        cmp     r22, r0                 ; count 0 would underflow the loop
        beq     ata_ws_bad_count

ata_ws_loop:
        call    ide_select
        call    ide_chunk               ; r24 = sectors in this command

        ; issue WRITE SECTORS command
        ldi     r11, #IDE_CMD
        add     r10, r14, r11
        ldi     r11, #IDE_CMD_WRITE
        st.8    [r10], r11
        add     r21, r21, r24
        sub     r22, r22, r24

ata_ws_sector:
        ; wait for the drive to ask for this sector (BSY clear, DRQ set)
        call    ide_wait_bsy            ; r11 = status
        and     r12, r11, #IDE_ERR_BIT  ; drive refused (read-only / absent)
        cmp     r12, r0
        bne     ata_ws_error
        and     r11, r11, #IDE_DRQ
        cmp     r11, r0
        beq     ata_ws_error

        ; write 512 bytes to data register, 8 at a time
        ldi     r11, #IDE_DATA
        add     r10, r14, r11
        ldi     r11, #64
ata_ws_data:
        ld.64   r5, [r23]               ; 8 bytes from the source buffer
        st.64   [r10], r5               ; to the IDE data port
        add     r23, r23, #8
        sub     r11, r11, #1
        cmp     r11, r0
        bne     ata_ws_data

        sub     r24, r24, #1
        cmp     r24, r0
        bne     ata_ws_sector

        ; wait for BSY to clear after the command's last sector
        call    ide_wait_bsy            ; r11 = status

        and     r10, r11, #IDE_ERR_BIT
        cmp     r10, r0
        bne     ata_ws_error

        cmp     r22, r0
        bne     ata_ws_loop

        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0

        ldi     r5, #0
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r0
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

ata_ws_bad_count:
        ldi     r5, #0x01
        bra     ata_ws_err_store
ata_ws_error:
        ldi     r11, #IDE_ERR
        add     r10, r14, r11
        ld.8    r5, [r10]
        cmp     r5, r0
        bne     ata_ws_err_store
        ldi     r5, #0x04
ata_ws_err_store:
        ldi     r10, #BDA_HD_LAST_ST
        st.8    [r10], r5
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; ata_verify_sector — READ VERIFY SECTORS: the drive checks the range, no
; data moves (INT 13h AH=04h; FORMAT verifies every track this way).
;
; Input:  r5=drive, r6=LBA, r8=count (1–256)
; Output: r5=0 success / IDE error byte on failure
; Clobbers: r10, r11, r20–r22 (saved)
;----------------------------------------------------------------------------;
ata_verify_sector:
        push    r1
        push    r20
        push    r21
        push    r22
        push    r24

        mov     r20, r5
        mov     r21, r6
        mov     r22, r8
        call    ide_select
        call    ide_chunk               ; count register = r8
        ldi     r11, #IDE_CMD
        add     r10, r14, r11
        ldi     r11, #IDE_CMD_VERIFY
        st.8    [r10], r11
        call    ide_wait_bsy            ; r11 = status
        and     r10, r11, #IDE_ERR_BIT
        cmp     r10, r0
        bne     avs_error
        ldi     r5, #0
        bra     avs_done
avs_error:
        ldi     r11, #IDE_ERR
        add     r10, r14, r11
        ld.8    r5, [r10]
        cmp     r5, r0
        bne     avs_done
        ldi     r5, #0x04
avs_done:
        ldi     r11, #IDE_DEVCTL        ; re-enable IRQs
        add     r10, r14, r11
        st.8    [r10], r0
        pop     r24
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;============================================================================;
;
;               * * *  B I O S  S E R V I C E  W R A P P E R S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; bios_ata_read — BIOS service table wrapper for ATA read
;
; in:  r5=drv, r6=lba_lo, r7=lba_hi, r8=cnt, r9=buf
; out: r5=0 success / error code
;----------------------------------------------------------------------------;
bios_ata_read:
        push    r1
        call    ata_read_sector
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ata_write — BIOS service table wrapper for ATA write
;
; in:  r5=drv, r6=lba_lo, r7=lba_hi, r8=cnt, r9=buf
; out: r5=0 success / error code
;----------------------------------------------------------------------------;
bios_ata_write:
        push    r1
        call    ata_write_sector
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ata_ident — issue ATA IDENTIFY DEVICE, read 512-byte result via PIO
;
; in:  r5 = drive index (0=master, 1=slave)
;      r6 = 512-byte destination buffer address
; out: r5 = 0 success / IDE error byte on failure
;----------------------------------------------------------------------------;
bios_ata_ident:
        push    r1
        push    r20
        push    r21

        mov     r20, r5                 ; drive
        mov     r21, r6                 ; destination buffer

        ; suppress IRQs
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        ldi     r11, #0x02
        st.8    [r10], r11

        ; Drive/Head: select drive, LBA mode, LBA[27:24]=0
        shl     r11, r20, #4
        and     r11, r11, #IDE_SLAVE_BIT
        or      r11, r11, #IDE_DRVHD_BASE
        ldi     r10, #IDE_DRVHD
        add     r10, r14, r10
        st.8    [r10], r11

        ; Count=1, LBA=0
        ldi     r10, #IDE_COUNT
        add     r10, r14, r10
        ldi     r11, #1
        st.8    [r10], r11
        ldi     r10, #IDE_LBA0
        add     r10, r14, r10
        st.8    [r10], r0
        ldi     r10, #IDE_LBA1
        add     r10, r14, r10
        st.8    [r10], r0
        ldi     r10, #IDE_LBA2
        add     r10, r14, r10
        st.8    [r10], r0

        ; issue IDENTIFY DEVICE
        ldi     r10, #IDE_CMD
        add     r10, r14, r10
        ldi     r11, #IDE_CMD_IDENT
        st.8    [r10], r11

        call    ide_wait_bsy            ; r11 = status

        and     r10, r11, #IDE_ERR_BIT
        cmp     r10, r0
        bne     ata_ident_error

        ; read 512-byte identity block
        ldi     r11, #IDE_DATA
        add     r10, r14, r11
        ldi     r11, #512
ata_ident_data:
        ld.8    r5, [r10]
        st.8    [r21], r5
        add     r21, r21, #1
        sub     r11, r11, #1
        cmp     r11, r0
        bne     ata_ident_data

        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0

        ldi     r5, #0
        pop     r21
        pop     r20
        pop     r1
        ret

ata_ident_error:
        ldi     r11, #IDE_ERR
        add     r10, r14, r11
        ld.8    r5, [r10]
        cmp     r5, r0
        bne     ata_ident_err_done
        ldi     r5, #0x04
ata_ident_err_done:
        ldi     r11, #IDE_DEVCTL
        add     r10, r14, r11
        st.8    [r10], r0
        pop     r21
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; bios_ata_status — read current IDE status register for a drive
;
; in:  r5 = drive index (0=master, 1=slave)
; out: r5 = IDE status byte (bit7=BSY bit6=DRDY bit3=DRQ bit0=ERR)
;----------------------------------------------------------------------------;
bios_ata_status:
        ; Select drive via Drive/Head, then read Alternate Status
        shl     r11, r5, #4
        and     r11, r11, #IDE_SLAVE_BIT
        or      r11, r11, #IDE_DRVHD_BASE
        ldi     r10, #IDE_DRVHD
        add     r10, r14, r10
        st.8    [r10], r11
        ; use Alternate Status (0x3F6) — no IRQ side-effect
        ldi     r10, #IDE_DEVCTL
        add     r10, r14, r10
        ld.8    r5, [r10]
        ret

;============================================================================;
;
;               * * *  B O O T  D E T E C T I O N  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; boot_add_entry — append one entry to the BOOT_ENT_BASE table
;
; in:  r5 = drive index (ATA) or segment byte (ROM)
;      r6 = BOOT_TYPE_* (BOOT_TYPE_ROM=1, BOOT_TYPE_MBR=2, BOOT_TYPE_GPT=3)
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
boot_add_entry:
        ldi     r10, #BOOT_ENT_CNT
        ld.8    r11, [r10]              ; r11 = current count
        ldi     r12, #BOOT_ENT_MAX
        cmp     r11, r12
        bge     bae_full                ; table full — discard

        ; entry address = BOOT_ENT_BASE + (count * BOOT_ENT_SIZE)
        ldi     r12, #BOOT_ENT_SIZE
        mul     r12, r11, r12
        ldi     r10, #BOOT_ENT_BASE
        add     r10, r10, r12

        st.8    [r10], r6               ; type byte
        add     r10, r10, #1
        st.8    [r10], r5               ; drive / seg byte

        ; increment count
        ldi     r10, #BOOT_ENT_CNT
        ld.8    r11, [r10]
        add     r11, r11, #1
        st.8    [r10], r11

bae_full:
        ret

;----------------------------------------------------------------------------;
; ata_probe_drive -- detect the IDE devices in slot 0 (master) and 1 (slave)
;
; IDENTIFY DEVICE on each slot.  Success: a hard disk -- it gets the next
; BIOS disk number (ATA_HD_MAP, BDA_HD_COUNT), and a boot entry if its MBR
; ends in 55AA.  Aborted with the ATAPI signature (LBA mid/high = 14h/EBh):
; the CD-ROM drive (ATA_CD_SLOT).  Otherwise nothing is there.
; (Until 2026-11-28 a disk counted only if it had an MBR, and BIOS disk n was
; always slot n, so a CD-ROM or blank master hid the slave disk.)
;
; Clobbers: r5-r12, r20-r23
;----------------------------------------------------------------------------;
ata_probe_drive:
        push    r1
        push    r20
        push    r21

        ldiu    r10, #ATA_HD_MAP
        st.8    [r10], r0
        st.8    [r10 + 1], r0
        ldiu    r10, #ATA_CD_SLOT
        ldi     r11, #0xFF
        st.8    [r10], r11

        ldi     r20, #0                 ; slot 0 (master)

apd_next_drive:
        ldi     r11, #2
        cmp     r20, r11
        bge     apd_all_done

        mov     r5, r20
        ldi     r6, #ATA_SCRATCH
        call    bios_ata_ident          ; r5 = 0: an ATA hard disk
        cmp     r5, r0
        beq     apd_disk

        ; aborted: ATAPI signature?
        ldi     r10, #IDE_LBA1
        add     r10, r14, r10
        ld.8    r11, [r10]
        ldi     r12, #0x14
        cmp     r11, r12
        bne     apd_next
        ldi     r10, #IDE_LBA2
        add     r10, r14, r10
        ld.8    r11, [r10]
        ldi     r12, #0xEB
        cmp     r11, r12
        bne     apd_next
        ldiu    r10, #ATA_CD_SLOT
        st.8    [r10], r20
        if      POST_HD_COUNT
        call    post_hd_show
        endif
        bra     apd_next

apd_disk:
        ; BIOS disk number BDA_HD_COUNT -> this slot
        ldi     r10, #BDA_HD_COUNT
        ld.8    r11, [r10]
        ldiu    r12, #ATA_HD_MAP
        add     r12, r12, r11
        st.8    [r12], r20
        add     r11, r11, #1
        st.8    [r10], r11

        ; read MBR (LBA 0, 1 sector) into ATA_SCRATCH via IDE PIO
        mov     r5, r20
        ldi     r6, #0                  ; LBA = 0
        ldi     r7, #0
        ldi     r8, #1                  ; 1 sector
        ldi     r9, #ATA_SCRATCH
        call    ata_read_sector         ; r5 = 0 on success
        cmp     r5, r0
        bne     apd_post_show

        ; check MBR boot signature: bytes 510-511 must be 55 AA
        ldi     r10, #(ATA_SCRATCH + 510)
        ld.8    r11, [r10]
        ldi     r12, #0x55
        cmp     r11, r12
        bne     apd_post_show
        ldi     r10, #(ATA_SCRATCH + 511)
        ld.8    r11, [r10]
        ldi     r12, #0xAA
        cmp     r11, r12
        bne     apd_post_show

        ; detect GPT protective MBR: partition type 0xEE at offset 0x1C2
        ldi     r10, #(ATA_SCRATCH + 0x1C2)
        ld.8    r11, [r10]
        ldi     r12, #0xEE
        cmp     r11, r12
        beq     apd_gpt

        mov     r5, r20
        ldi     r6, #BOOT_TYPE_MBR
        call    boot_add_entry
        bra     apd_post_show

apd_gpt:
        mov     r5, r20
        ldi     r6, #BOOT_TYPE_GPT
        call    boot_add_entry

apd_post_show:
        if      POST_HD_COUNT
        call    post_hd_show
        endif

apd_next:
        add     r20, r20, #1            ; next slot
        bra     apd_next_drive

apd_all_done:
        pop     r21
        pop     r20
        pop     r1
        ret

;============================================================================;
;
;           * * *  P O S T  D I S P L A Y  H E L P E R S  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; post_hd_show — display hard drive count on POST screen
;
; Mirrors original HDD_POST_SHOW_LOOP / display_hd_params behaviour.
; Format: HD [ N Drive(s) ] on the ATA row of the POST capabilities panel
;
; Called after each successful drive probe and after all probes complete.
; Reads BDA_HD_COUNT and POST_ATA_CNT.
;
; Clobbers: r5, r6, r7, r9, r10, r11, r13
;----------------------------------------------------------------------------;
post_hd_show:
        push    r1
        push    r25

        ; POST row 3: ATA status (after header=0, RAM=1, HIRAM=2)
        ldiu    r13, #(VRAM_BASE + 3*160)
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_lbl_ata
        call    print_str
        ldiu    r5, #str_sep_l
        call    print_str
        ldi     r7, #ATTR_VAL1
        ldiu    r10, #BDA_HD_COUNT
        ld.8    r9, [r10]
        call    print_decimal
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_drives
        call    print_str
        ldiu    r10, #ATA_CD_SLOT       ; + CD-ROM
        ld.8    r11, [r10]
        ldi     r10, #0xFF
        cmp     r11, r10
        beq     phs_no_cd
        ldi     r7, #ATTR_VAL1
        ldiu    r5, #str_plus_cd
        call    print_str
phs_no_cd:
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_sep_r
        call    print_str

        pop     r25
        pop     r1
        ret

;============================================================================;
;
;                       * * *  S T R I N G S  * * *
;
;============================================================================;

;============================================================================;
;
;               * * *  F D C  C O R E  D R I V E R  * * *
;
; Requires FDC_ENABLE = 1.  r14 = PLATFORM_BASE (invariant).
; IRQ 6 driven: irq_do_fdc (bios_services.asm) sets BDA_FDC_IRQ_FLAG.
;
;============================================================================;

        if      FDC_ENABLE

;----------------------------------------------------------------------------;
; fdc_fifo_write — wait for RQM+DIO=0 then write one byte to FDC FIFO
;
; In:  r11 = byte to write
; Clobbers: r10, r12
;----------------------------------------------------------------------------;
fdc_fifo_write:
        ; Wait for MSR: RQM=1, DIO=0 (FDC ready for CPU write)
        ldi     r10, #FDC_MSR
        add     r10, r14, r10          ; r10 = address of MSR register
fdc_fw_poll:
        ld.8    r12, [r10]             ; r12 = MSR value (r10 preserved)
        and     r12, r12, #(FDC_MSR_RQM | FDC_MSR_DIO)
        cmp     r12, #FDC_MSR_RQM      ; RQM=1, DIO=0?
        bne     fdc_fw_poll
        ldi     r10, #FDC_DATA
        add     r10, r14, r10
        st.8    [r10], r11
        ret

;----------------------------------------------------------------------------;
; fdc_fifo_read — wait for RQM+DIO=1 then read one result byte
;
; Out: r11 = byte read
; Clobbers: r10, r12
;----------------------------------------------------------------------------;
fdc_fifo_read:
        ldi     r10, #FDC_MSR
        add     r10, r14, r10
fdc_fr_poll:
        ld.8    r12, [r10]
        and     r12, r12, #(FDC_MSR_RQM | FDC_MSR_DIO)
        cmp     r12, #(FDC_MSR_RQM | FDC_MSR_DIO)
        bne     fdc_fr_poll
        ldi     r10, #FDC_DATA
        add     r10, r14, r10
        ld.8    r11, [r10]
        ret

;----------------------------------------------------------------------------;
; fdc_wait_irq — wait for IRQ 6 (BDA_FDC_IRQ_FLAG = 1), then clear flag
;
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
fdc_wait_irq:
        ldiu    r10, #BDA_FDC_IRQ_FLAG
fdc_wi_poll:
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     fdc_wi_poll
        st.8    [r10], r0               ; clear flag
        ret

;----------------------------------------------------------------------------;
; fdc_sense_interrupt — issue SENSE INTERRUPT STATUS, discard 2 result bytes
;
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
fdc_sense_interrupt:
        push    r1
        ldi     r11, #FDC_CMD_SENSE_INT
        call    fdc_fifo_write
        call    fdc_fifo_read           ; ST0 — discard
        call    fdc_fifo_read           ; PCN — discard
        pop     r1
        ret

;----------------------------------------------------------------------------;
; fdc_init — reset FDC and wait for 4 sense-interrupt results
;
; Unmasks IRQ 6 in 8259A master PIC IMR before reset so IRQ fires correctly.
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
fdc_init:
        push    r1
        push    r12

        ; ── unmask IRQ 6 in 8259A master PIC IMR ─────────────────────────────
        add     r10, r14, #PIC_MASTER_DATA
        ld.8    r12, [r10]
        and     r12, r12, #0xBF         ; clear bit 6 (unmask IRQ6 = FDC)
        st.8    [r10], r12

        ; ── clear IRQ flag in BDA ─────────────────────────────────────────────
        ldiu    r10, #BDA_FDC_IRQ_FLAG
        st.8    [r10], r0

        ; ── DOR reset: assert then deassert ──────────────────────────────────
        ldi     r10, #FDC_DOR
        add     r10, r14, r10
        ldi     r11, #FDC_DOR_RESET     ; bit2=0 → reset
        st.8    [r10], r11
        ; hold reset a few cycles (no real delay needed in Yardland)
        ldi     r11, #FDC_DOR_NRESET    ; bit2=1 bit3=1 → release reset, DMA
        st.8    [r10], r11

        ; ── wait for reset-completion IRQ 6 ──────────────────────────────────
        call    fdc_wait_irq

        ; ── issue SENSE INTERRUPT STATUS × 4 (once per drive) ────────────────
        call    fdc_sense_interrupt
        call    fdc_sense_interrupt
        call    fdc_sense_interrupt
        call    fdc_sense_interrupt

        ; ── SPECIFY: timing parameters ────────────────────────────────────────
        ldi     r11, #FDC_CMD_SPECIFY
        call    fdc_fifo_write
        ldi     r11, #0xDF              ; SRT=13ms, HUT=240ms
        call    fdc_fifo_write
        ldi     r11, #0x02              ; HLT=4ms, ND=0 (DMA mode)
        call    fdc_fifo_write
        ; SPECIFY has no result phase

        pop     r12
        pop     r1
        ret

;----------------------------------------------------------------------------;
; fdc_motor_on — turn on motor for drive r5, wait for spin-up
;
; In:  r5 = drive number (0 or 1)
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
fdc_motor_on:
        ; DOR: not-reset, DMA-enable, motor bit = bit4 << drive, drive select
        ldi     r11, #FDC_DOR_NRESET
        or      r11, r11, r5            ; drive select bits [1:0]
        ldi     r10, #0x10
        shl     r10, r10, r5            ; motor bit: bit4 for drive 0, bit5 for 1
        or      r11, r11, r10
        ldi     r10, #FDC_DOR
        add     r10, r14, r10
        st.8    [r10], r11
        ; Motor spin-up delay: ~500 ms on real hardware.
        ; In Yardland this is instant; loop a few thousand iterations for compatibility.
        ldi     r10, #0x4000
fdc_motor_spin:
        sub     r10, r10, #1
        cmp     r10, r0
        bne     fdc_motor_spin
        ret

;----------------------------------------------------------------------------;
; fdc_recalibrate — seek drive to track 0
;
; In:  r5 = drive (0 or 1)
; Out: r5 = 0 on success, 1 on error
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
fdc_recalibrate:
        push    r1
        push    r20

        mov     r20, r5                 ; save drive

        ; clear IRQ flag
        ldiu    r10, #BDA_FDC_IRQ_FLAG
        st.8    [r10], r0

        ldi     r11, #FDC_CMD_RECAL
        call    fdc_fifo_write
        mov     r11, r20
        call    fdc_fifo_write

        call    fdc_wait_irq

        ; SENSE INTERRUPT STATUS — check ST0
        ldi     r11, #FDC_CMD_SENSE_INT
        call    fdc_fifo_write
        call    fdc_fifo_read           ; ST0 → r11
        mov     r20, r11                ; save ST0
        call    fdc_fifo_read           ; PCN — discard

        ; ST0 bits 7:6 = IC: 00=normal, 01=abnormal, 10=invalid, 11=not ready
        and     r11, r20, #0xC0
        cmp     r11, r0                 ; IC=00 → success
        beq     fdc_recal_ok
        ldi     r5, #1
        bra     fdc_recal_done
fdc_recal_ok:
        ldi     r5, #0
fdc_recal_done:
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; fdc_dma_setup — program 8237A DMA channel 2 for FDC transfer
;
; In:  r9  = target buffer address (20-bit physical)
;      r10 = mode byte (DMA2_MODE_READ or DMA2_MODE_WRITE)
; Clobbers: r10, r11, r12
;----------------------------------------------------------------------------;
fdc_dma_setup:
        push    r12
        mov     r12, r10                ; save mode byte

        ; ── clear flip-flop ───────────────────────────────────────────────────
        ldi     r10, #DMA_FLIP_FLOP
        add     r10, r14, r10
        st.8    [r10], r0

        ; ── address: low byte then high byte (16-bit) ────────────────────────
        ldi     r10, #DMA2_ADDR
        add     r10, r14, r10
        mov     r11, r9
        and     r11, r11, #0xFF
        st.8    [r10], r11              ; addr lo
        shr     r11, r9, #8
        and     r11, r11, #0xFF
        st.8    [r10], r11              ; addr hi

        ; ── page register (bits 23:16) ────────────────────────────────────────
        ldi     r10, #DMA2_PAGE
        add     r10, r14, r10
        shr     r11, r9, #16
        and     r11, r11, #0xFF
        st.8    [r10], r11

        ; ── count: 511 (0x1FF), low byte then high byte ───────────────────────
        ldi     r10, #DMA2_COUNT
        add     r10, r14, r10
        ldi     r11, #0xFF
        st.8    [r10], r11              ; count lo (511 & 0xFF)
        ldi     r11, #0x01
        st.8    [r10], r11              ; count hi (511 >> 8)

        ; ── mode register ─────────────────────────────────────────────────────
        ldi     r10, #0x0B
        add     r10, r14, r10
        st.8    [r10], r12

        ; ── unmask channel 2 ──────────────────────────────────────────────────
        ldi     r10, #DMA2_MASK_PORT
        add     r10, r14, r10
        ldi     r11, #DMA2_UNMASK
        st.8    [r10], r11

        pop     r12
        ret

;----------------------------------------------------------------------------;
; fdc_read_sector — read one 512-byte sector from floppy
;
; In:  r5 = drive (0 or 1)
;      r6 = track (0–79)
;      r7 = head  (0–1)
;      r8 = sector (1–18)
;      r9 = destination buffer address
;
; Out: r5 = 0 on success, FDC ST1 error byte on failure
;
; Clobbers: r10, r11, r20–r25
;----------------------------------------------------------------------------;
fdc_read_sector:
        push    r1
        push    r20
        push    r21
        push    r22
        push    r23
        push    r24

        mov     r20, r5                 ; drive
        mov     r21, r6                 ; track
        mov     r22, r7                 ; head
        mov     r23, r8                 ; sector
        mov     r24, r9                 ; buffer (kept until the copy below)

        ; ── motor on + recalibrate ────────────────────────────────────────────
        mov     r5, r20
        call    fdc_motor_on

        mov     r5, r20
        call    fdc_recalibrate
        cmp     r5, r0
        bne     fdc_rs_error

        ; ── DMA setup for READ (FDC→RAM) ─────────────────────────────────────
        ; DMA always goes to the physical bounce buffer: the caller's buffer may
        ; be a virtual address (x86 guest window), which the 8237 cannot follow.
        ldiu    r9, #FDC_BOUNCE
        ldi     r10, #DMA2_MODE_READ
        call    fdc_dma_setup

        ; ── clear IRQ flag ────────────────────────────────────────────────────
        ldiu    r10, #BDA_FDC_IRQ_FLAG
        st.8    [r10], r0

        ; ── issue READ DATA command (9 bytes) ─────────────────────────────────
        ; cmd[0]: FDC_CMD_READ = 0xE6 (MFM, skip, multi-track flag cleared)
        ldi     r11, #FDC_CMD_READ
        call    fdc_fifo_write
        ; cmd[1]: unit = (head<<2) | drive
        shl     r11, r22, #2
        or      r11, r11, r20
        call    fdc_fifo_write
        ; cmd[2]: C = track
        mov     r11, r21
        call    fdc_fifo_write
        ; cmd[3]: H = head
        mov     r11, r22
        call    fdc_fifo_write
        ; cmd[4]: R = sector (1-based)
        mov     r11, r23
        call    fdc_fifo_write
        ; cmd[5]: N = 2 (512 bytes/sector)
        ldi     r11, #FDC_GEOM_N
        call    fdc_fifo_write
        ; cmd[6]: EOT = sector (last sector = this sector for single reads)
        mov     r11, r23
        call    fdc_fifo_write
        ; cmd[7]: GPL = gap length
        ldi     r11, #FDC_GEOM_GPL
        call    fdc_fifo_write
        ; cmd[8]: DTL = 0xFF (ignored when N>0)
        ldi     r11, #FDC_GEOM_DTL
        call    fdc_fifo_write

        ; ── wait for command completion IRQ 6 ────────────────────────────────
        call    fdc_wait_irq

        ; ── bounce buffer → caller's buffer (CPU stores go through the MMU) ──
        ; Done now, while r24 still holds the buffer (it is reused for ST1
        ; below).  On an error the buffer contents are undefined anyway.
        ldiu    r10, #FDC_BOUNCE
        mov     r11, r24
        call    fdc_copy_sector

        ; ── read 7 result bytes (ST0, ST1, ST2, C, H, R, N) ─────────────────
        call    fdc_fifo_read           ; ST0
        mov     r23, r11                ; save ST0 (fdc_fifo_read clobbers r10)
        call    fdc_fifo_read           ; ST1 → r11 (error bits)
        mov     r24, r11                ; save ST1
        call    fdc_fifo_read           ; ST2 — discard
        call    fdc_fifo_read           ; C
        call    fdc_fifo_read           ; H
        call    fdc_fifo_read           ; R
        call    fdc_fifo_read           ; N

        ; check ST0 IC bits (7:6): 00=normal end.  (Until 2026-11-28 ST0
        ; was kept in r10, which fdc_fifo_read overwrites with the port
        ; address: every transfer took this error path and only returning
        ; ST1 (0) as the status made it look like success.)
        and     r11, r23, #0xC0
        cmp     r11, r0
        bne     fdc_rs_st1_error

        ldi     r5, #0                  ; success
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        bra     fdc_rs_done

fdc_rs_st1_error:
        call    fdc_st1_status          ; r5 = INT 13h status from ST1
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r5
        bra     fdc_rs_done

fdc_rs_error:
        ldi     r5, #0x20               ; generic seek/recal error
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r5

fdc_rs_done:
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; cmos_read -- read one CMOS/RTC register, interrupts masked (the RTC ISR
; also writes the index register)
; In: r11 = index     Out: r11 = value     Clobbers: r10, r12, r13
;----------------------------------------------------------------------------;
cmos_read:
        rflags  r12
        ldi     r13, #1
        shl     r13, r13, #30           ; SAFFRON_FLAG_IE
        or      r10, r12, r13
        xor     r10, r10, r13
        wflags  r10                     ; IE off
        add     r10, r14, #RTC_ADDR
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        ld.8    r11, [r10]
        wflags  r12                     ; IE as it was
        ret

;----------------------------------------------------------------------------;
; fdc_drive_count -- floppy drives installed, from the equipment word
; Out: r11 = 0..4     Clobbers: r10
;----------------------------------------------------------------------------;
fdc_drive_count:
        ldi     r10, #BDA_EQUIP_FLAGS
        ld.16   r11, [r10]
        and     r10, r11, #1
        cmp     r10, r0
        beq     fdcc_none
        shr     r11, r11, #6
        and     r11, r11, #3
        add     r11, r11, #1
        ret
fdcc_none:
        ldi     r11, #0
        ret

;----------------------------------------------------------------------------;
; fdc_drive_type -- CMOS drive type of drive r21 (0x10: A in bits 7:4, B in
; bits 3:0; C:/D: are taken as type 4, 1.44 MB)
; Out: r11 = type     Clobbers: r10, r12, r13
;----------------------------------------------------------------------------;
fdc_drive_type:
        push    r1
        ldi     r10, #2
        cmp     r21, r10
        bge     fdt_cd
        ldi     r11, #0x10
        call    cmos_read
        cmp     r21, r0
        bne     fdt_b
        shr     r11, r11, #4
fdt_b:
        and     r11, r11, #0x0F
        pop     r1
        ret
fdt_cd:
        ldi     r11, #4
        pop     r1
        ret

;----------------------------------------------------------------------------;
; fdc_st1_status -- 8272A ST1 error bits -> IBM INT 13h status code
;----------------------------------------------------------------------------;
; ST1 used to be returned as the status itself, so NW (not writable, 02h)
; came back as AH=02h "address mark not found": DOS ScanDisk reported a
; write-protected floppy as damaged sectors.
; In:  r24 = ST1      Out: r5 = status      Clobbers: r11
;   NW 02h -> 03h write protected     MA 01h -> 02h address mark not found
;   ND 04h -> 04h sector not found    DE 20h -> 10h CRC error
;   OR 10h -> 08h DMA overrun         EN 80h -> 04h sector not found
;   none   -> 20h controller failure (abnormal ST0, no ST1 cause)
;   ST0 NR (08h, r23 = ST0) -> 80h timeout: empty drive or no drive
;----------------------------------------------------------------------------;
fdc_st1_status:
        ldi     r5, #0x80               ; ST0 NR: no disk / no drive -> timeout
        and     r11, r23, #0x08
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x03
        and     r11, r24, #0x02
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x02
        and     r11, r24, #0x01
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x10
        and     r11, r24, #0x20
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x08
        and     r11, r24, #0x10
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x04
        and     r11, r24, #0x84
        cmp     r11, r0
        bne     fst_done
        ldi     r5, #0x20
fst_done:
        ret

;----------------------------------------------------------------------------;
; fdc_write_sector — write one 512-byte sector to floppy
;
; Same parameter layout as fdc_read_sector.
; Out: r5 = 0 on success, error byte on failure
;----------------------------------------------------------------------------;
fdc_write_sector:
        push    r1
        push    r20
        push    r21
        push    r22
        push    r23
        push    r24

        mov     r20, r5
        mov     r21, r6
        mov     r22, r7
        mov     r23, r8
        mov     r24, r9

        mov     r5, r20
        call    fdc_motor_on

        mov     r5, r20
        call    fdc_recalibrate
        cmp     r5, r0
        bne     fdc_ws_error

        ; DMA setup for WRITE (RAM→FDC), from the physical bounce buffer
        mov     r10, r24
        ldiu    r11, #FDC_BOUNCE
        call    fdc_copy_sector
        ldiu    r9, #FDC_BOUNCE
        ldi     r10, #DMA2_MODE_WRITE
        call    fdc_dma_setup

        ldiu    r10, #BDA_FDC_IRQ_FLAG
        st.8    [r10], r0

        ; WRITE DATA command (0xC5)
        ldi     r11, #FDC_CMD_WRITE
        call    fdc_fifo_write
        shl     r11, r22, #2
        or      r11, r11, r20
        call    fdc_fifo_write
        mov     r11, r21
        call    fdc_fifo_write
        mov     r11, r22
        call    fdc_fifo_write
        mov     r11, r23
        call    fdc_fifo_write
        ldi     r11, #FDC_GEOM_N
        call    fdc_fifo_write
        mov     r11, r23
        call    fdc_fifo_write
        ldi     r11, #FDC_GEOM_GPL
        call    fdc_fifo_write
        ldi     r11, #FDC_GEOM_DTL
        call    fdc_fifo_write

        call    fdc_wait_irq

        call    fdc_fifo_read           ; ST0
        mov     r23, r11                ; save ST0 (fdc_fifo_read clobbers r10)
        call    fdc_fifo_read           ; ST1
        mov     r24, r11
        call    fdc_fifo_read           ; ST2 — discard
        call    fdc_fifo_read           ; C
        call    fdc_fifo_read           ; H
        call    fdc_fifo_read           ; R
        call    fdc_fifo_read           ; N

        and     r11, r23, #0xC0
        cmp     r11, r0
        bne     fdc_ws_st1_error

        ldi     r5, #0
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r0
        bra     fdc_ws_done

fdc_ws_st1_error:
        call    fdc_st1_status          ; r5 = INT 13h status (NW -> 03h write protected)
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r5
        bra     fdc_ws_done

fdc_ws_error:
        ldi     r5, #0x20
        ldi     r10, #BDA_FD_LAST_OP
        st.8    [r10], r5

fdc_ws_done:
        pop     r24
        pop     r23
        pop     r22
        pop     r21
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; fdc_copy_sector — copy 512 bytes (r10 = source, r11 = destination)
;----------------------------------------------------------------------------;
; Either side may be unaligned or virtual.  Clobbers: r10–r12
;----------------------------------------------------------------------------;
fdc_copy_sector:
        push    r13
        ldi     r13, #512
        add     r13, r13, r10           ; source end
fcs_loop:
        ld.64   r12, [r10]
        st.64   [r11], r12
        add     r10, r10, #8
        add     r11, r11, #8
        cmp     r10, r13
        blt     fcs_loop
        pop     r13
        ret

;----------------------------------------------------------------------------;
; floppy_probe_drive — detect floppy drive 0 (A:); add boot entry if bootable
;
; Reads track 0, head 0, sector 1.  If 55AA at offset 510, registers a
; BOOT_TYPE_FDD entry.  Updates BDA_EQUIP_FLAGS floppy count.
;
; Clobbers: r5–r12
;----------------------------------------------------------------------------;
floppy_probe_drive:
        push    r1
        push    r20

        ; Installed drives come from CMOS 0x14 (bit 0 = drives present,
        ; bits 7:6 = count - 1), as on an AT; they go straight into the
        ; equipment word.  Drives exist whether or not a disk is in them
        ; (until 2026-11-28 this was "1 drive if A: has a readable disk",
        ; so DOS made B: a phantom of A:).
        ldi     r11, #0x14
        call    cmos_read
        and     r11, r11, #0xC1
        ldi     r10, #BDA_EQUIP_FLAGS
        ld.16   r12, [r10]
        or      r12, r12, #0xC1
        xor     r12, r12, #0xC1
        or      r12, r12, r11
        st.16   [r10], r12
        and     r11, r11, #1
        cmp     r11, r0
        beq     fpd_no_drive

        if      POST_FD_COUNT
        call    post_fd_show
        endif

        ; A bootable disk in A: gets a boot menu entry
        ; Try to read boot sector from drive 0, track 0, head 0, sector 1
        ldi     r5, #0                  ; drive A:
        ldi     r6, #0                  ; track 0
        ldi     r7, #0                  ; head 0
        ldi     r8, #1                  ; sector 1
        ldi     r9, #ATA_SCRATCH        ; scratch buffer
        call    fdc_read_sector

        cmp     r5, r0
        bne     fpd_no_drive

        ; check 55AA boot signature
        ldi     r10, #(ATA_SCRATCH + 510)
        ld.8    r11, [r10]
        ldi     r12, #0x55
        cmp     r11, r12
        bne     fpd_not_bootable
        ldi     r10, #(ATA_SCRATCH + 511)
        ld.8    r11, [r10]
        ldi     r12, #0xAA
        cmp     r11, r12
        bne     fpd_not_bootable

        ; bootable floppy — add BOOT_TYPE_FDD entry
        ldi     r5, #0                  ; drive index 0
        ldi     r6, #BOOT_TYPE_FDD
        call    boot_add_entry

fpd_not_bootable:
fpd_no_drive:
        pop     r20
        pop     r1
        ret

;----------------------------------------------------------------------------;
; post_fd_show — display floppy drive count on POST screen
;----------------------------------------------------------------------------;
post_fd_show:
        push    r1

        ; Position at FDC row (row 7 in the capabilities panel)
        ldi     r13, #(VRAM_BASE + 7*160 + 2)

        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_lbl_fdc
        call    print_str

        ldiu    r5, #str_sep_l
        call    print_str

        ldi     r7, #ATTR_VAL1
        call    fdc_drive_count
        mov     r9, r11                 ; drives installed
        call    print_decimal

        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_fd_drives
        call    print_str

        ldiu    r5, #str_sep_r
        call    print_str

        ldi     r7, #ATTR_VAL2
        ldiu    r5, #str_fd_parms
        call    print_str

        pop     r1
        ret

        endif   ; FDC_ENABLE

;============================================================================;
;                       * * *  S T R I N G S  * * *
;============================================================================;

str_lbl_ata:
        db    "ATA    ", 0            ; 7 chars padded — POST column label

str_drives:
        db    " Drive(s)", 0

str_plus_cd:
        db    " + CD-ROM", 0

str_hd_parms:
        db    " CHS 1023/16/63", 0

; str_sep_l and str_sep_r are defined in the main glabios.asm / post.asm.
; print_str, print_decimal are defined in firmware/glabios.asm.

str_lbl_fdc:
        db    "FDC    ", 0

str_fd_drives:
        db    " Drive(s)", 0

str_fd_parms:
        db    " 1.44MB", 0
