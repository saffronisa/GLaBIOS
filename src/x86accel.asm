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

        ; ── check HALTED or FAULT ────────────────────────────────────────────
        ldi     r12, #X86ACCEL_ST_DONE
        and     r12, r11, r12
        cmp     r12, r0
        beq     xaib_poll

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
; Reads guest registers from MMIO, translates to Saffron INT_*_PROC ABI,
; calls the handler, writes results back.
;
; Supported vectors: 0x10 (video), 0x13 (storage), 0x16 (keyboard).
; Unknown vectors: read EAX AH bits, set AH=0x86 (function not supported),
;   CF=1, write back, return.
;
; Clobbers: r3–r12, r20–r22
;----------------------------------------------------------------------------;
x86accel_bios_dispatch:
        push    r1
        push    r20
        push    r21
        push    r22

        mov     r20, r11                ; save vector

        ; ── read all guest registers from MMIO ────────────────────────────────
        ; MMIO layout (offsets from X86ACCEL_BASE):
        ;   +0x10 EAX  +0x14 ECX  +0x18 EDX  +0x1C EBX
        ;   +0x20 ESP  +0x24 EBP  +0x28 ESI  +0x2C EDI
        ;   +0x30 EIP  +0x34 EFLAGS
        ;   +0x38 CS_BASE  +0x3C DS_BASE  +0x40 ES_BASE
        ;   +0x44 SS_BASE  +0x48 FS_BASE  +0x4C GS_BASE
        ldiu    r21, #X86ACCEL_BASE

        ld.32   r3,  [r21 + 0x10]      ; EAX
        ld.32   r22, [r21 + 0x14]      ; ECX
        ld.32   r8,  [r21 + 0x18]      ; EDX
        ld.32   r9,  [r21 + 0x1C]      ; EBX
        ld.32   r10, [r21 + 0x34]      ; EFLAGS
        ld.32   r11, [r21 + 0x40]      ; ES_BASE

        ; ── Extract IBM INT register values ───────────────────────────────────
        ; INT 13h / 10h / 16h ABI: AH=(EAX>>8)&FF, AL=EAX&FF,
        ;   CH=(ECX>>8)&FF, CL=ECX&FF, DH=(EDX>>8)&FF, DL=EDX&FF
        ;   ES:BX → ES_BASE + EBX (flat)
        ;
        ; Saffron INT_*_PROC ABI (from storage.asm / video.asm comments):
        ;   r3=AH, r4=AL, r5=CH, r6=CL, r7=DH, r8=DL, r9=flat_buf

        mov     r4, r3
        and     r4, r4, #0xFF           ; AL = EAX & 0xFF
        shr     r3, r3, #8
        and     r3, r3, #0xFF           ; AH = (EAX>>8) & 0xFF

        mov     r5, r22
        shr     r5, r5, #8
        and     r5, r5, #0xFF           ; CH = (ECX>>8) & 0xFF
        and     r6, r22, #0xFF          ; CL = ECX & 0xFF

        mov     r7, r8
        shr     r7, r7, #8
        and     r7, r7, #0xFF           ; DH = (EDX>>8) & 0xFF
        and     r8, r8, #0xFF           ; DL = EDX & 0xFF

        ; flat buffer = ES_BASE + EBX
        and     r9, r9, #0xFFFF         ; EBX low 16
        add     r9, r9, r11             ; + ES_BASE

        ; ── dispatch on vector ────────────────────────────────────────────────
        ldi     r12, #0x10
        cmp     r20, r12
        beq     xbd_int10

        ldi     r12, #0x13
        cmp     r20, r12
        beq     xbd_int13

        ldi     r12, #0x16
        cmp     r20, r12
        beq     xbd_int16

        ; unknown vector — return AH=0x86 (function not supported), CF=1
        ldi     r3, #0x86
        bra     xbd_write_back_err

xbd_int10:
        call    INT_10_PROC
        bra     xbd_write_back_ok

xbd_int13:
        call    INT_13_PROC
        ; r3=AH, r4=AL, r10=CF indicator
        ; We propagate CF into the guest EFLAGS carry bit
        bra     xbd_write_back_with_cf

xbd_int16:
        call    INT_16_PROC
        bra     xbd_write_back_ok

;----------------------------------------------------------------------------;
; Write result registers back to MMIO and restore guest EFLAGS.CF
;----------------------------------------------------------------------------;

xbd_write_back_err:
        ldi     r10, #1                 ; CF = 1
        bra     xbd_write_back_with_cf

xbd_write_back_ok:
        ldi     r10, #0                 ; CF = 0

xbd_write_back_with_cf:
        ; Rebuild EAX = (AH<<8) | AL
        shl     r3, r3, #8
        or      r3, r3, r4
        st.32   [r21 + 0x10], r3       ; EAX ← result

        ; Update EFLAGS.CF (bit 0): reload current guest EFLAGS and patch CF
        ld.32   r12, [r21 + 0x34]      ; EFLAGS
	  ldiu    r22, 0xFFFFFE
	  ldiuh   r22, 0xFF
        and     r12, r12, r22          ; clear CF
        or      r12, r12, r10          ; set CF from r10
        st.32   [r21 + 0x34], r12      ; EFLAGS ← patched

        pop     r22
        pop     r21
        pop     r20
        pop     r1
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

        ; build IBM hard-disk MBR context: DL = 0x80 | drive
        or      r20, r20, #0x80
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
