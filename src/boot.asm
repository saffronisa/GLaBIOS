;----------------------------------------------------------------------------;
; boot.asm — GLaBIOS Saffron Edition
; Option ROM scan, INT 19h bootstrap loader, INT 18h ROM BASIC entry,
; and halt routines.
;
; Called from post.asm:
;   optrom_scan    — full option ROM scan pass (0xC0000–0xEFFFF)
;   INT_19_PROC    — INT 19h: attempt boot from each registered device
;   INT_18_PROC    — INT 18h: ROM BASIC entry
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; optrom_scan — Scan option ROM space for 55 AA headers
;----------------------------------------------------------------------------;
; Scans 0xC0000–0xEFFFF in 2 KB steps. For each slot:
;   byte[0] = 0x55 and byte[1] = 0xAA → valid ROM header
;   byte[2] = size in 512-byte blocks
;   checksum of all bytes (size×512) must sum to 0 (8-bit)
; On valid ROM: call base+3
;
; Output: POST_ROM_CNT updated with count of ROMs found.
; VRAM log row (r13 left from post.asm POST_OPT_ROM block) updated per ROM.
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
optrom_scan:
        push    r1
        push    r28                     ; save VRAM row pointer
        push    r29                     ; save boot entry count

        ; POST_ROM_CNT = 0
        ldiu    r10, #POST_ROM_CNT
        st.8    [r10], r0

        ldiu    r15, #OPTROM_START      ; probe address
        ldiu    r16, #OPTROM_END        ; end address
        ldi     r28, #0                 ; ROM count

optrom_scan_loop:
        cmp     r15, r16
        bge     optrom_scan_done

        ; check first byte == 0x55
        ld.8    r17, [r15]
        ldi     r18, #OPTROM_SIG0
        cmp     r17, r18
        bne     optrom_next

        ; check second byte == 0xAA
        add     r10, r15, #1
        ld.8    r17, [r10]
        ldi     r18, #OPTROM_SIG1
        cmp     r17, r18
        bne     optrom_next

        ; read size byte (byte[2]): size in 512-byte blocks
        add     r10, r15, #2
        ld.8    r19, [r10]              ; r19 = block count
        ldi     r18, #512
        mul     r19, r19, r18           ; r19 = total ROM bytes

        ; 8-bit checksum of entire ROM
        ldi     r20, #0                 ; running sum
        ldi     r12, #0
optrom_chksum_loop:
        add     r10, r15, r12
        ld.8    r21, [r10]
        add     r20, r20, r21
        add     r12, r12, #1
        cmp     r12, r19
        blt     optrom_chksum_loop
        ldi     r21, #0xFF
        and     r20, r20, r21           ; keep 8 bits
        cmp     r20, r0
        bne     optrom_bad_chksum

        ; call ROM initialisation entry point (base + 3)
        add     r10, r15, #3
        ; save return address across far call
        push    r1
        call    r10                     ; call base+3
        pop     r1

        ; increment found count
        add     r28, r28, #1
        bra     optrom_next_ok

optrom_bad_chksum:
optrom_next_ok:
optrom_next:
        add     r15, r15, #OPTROM_STEP
        bra     optrom_scan_loop

optrom_scan_done:
        ; store ROM count
        ldiu    r10, #POST_ROM_CNT
        st.8    [r10], r28

        pop     r29
        pop     r28
        pop     r1
        ret


;----------------------------------------------------------------------------;
; INT_19_PROC — INT 19h Bootstrap Loader
;----------------------------------------------------------------------------;
; Attempt to boot from each registered boot device in order.
; For ATA devices: load sector 0 of drive, verify 0x55AA signature, jump.
; If no boot device succeeds, return to caller (post.asm falls to INT 18h).
;----------------------------------------------------------------------------;
INT_19_PROC:
        ldi     r5, #0                  ; INT 19h: from the first entry
;----------------------------------------------------------------------------;
; boot_from_entry -- bootstrap starting at boot entry r5 (the boot menu's
; choice), then the entries after it.  (Until 2026-11-28 POST called
; INT_19_PROC, which always started at entry 0: choosing the hard disk
; booted the floppy whenever one was in A:.)
;----------------------------------------------------------------------------;
boot_from_entry:
        push    r1
        push    r28
        push    r29

        ldiu    r10, #BOOT_ENT_CNT
        ld.8    r28, [r10]              ; r28 = number of boot entries
        cmp     r28, r0
        beq     boot_no_target

        mov     r29, r5                 ; first entry to try
boot_try_next:
        cmp     r29, r28
        bge     boot_no_target

        ; load entry
        ldi     r18, #BOOT_ENT_SZ
        mul     r19, r29, r18
        ldiu    r20, #BOOT_ENT_BASE
        add     r20, r20, r19
        ld.8    r5, [r20]               ; boot type
        add     r21, r20, #1
        ld.8    r6, [r21]               ; device index

        ldi     r18, #BOOT_TYPE_FDD
        cmp     r5, r18
        bne     boot_try_ata

        ; Floppy boot via x86accel_invoke_bios + IBM INT intercept
        if      FDC_ENABLE
        push    r1
        push    r28
        push    r29
        mov     r5, r6                  ; drive index from boot entry (0 or 1)
        call    x86_ibm_boot_fdd        ; r5 = 0 on HALT, 0xFF if no boot sector
        pop     r29
        pop     r28
        pop     r1
        ; x86_ibm_boot_fdd only returns on failure or clean guest HLT
        endif
        bra     boot_try_next_inc

boot_try_ata:
        ldi     r18, #BOOT_TYPE_ATA
        cmp     r5, r18
        bne     boot_try_rom

        ; ATA/IDE boot via x86accel_invoke_bios (IBM INT intercept enabled)
        push    r1
        push    r28
        push    r29
        mov     r5, r6                  ; drive index from boot entry
        call    x86_ibm_boot_hdd        ; r5 = 0 on HALT, 0xFF if no MBR
        pop     r29
        pop     r28
        pop     r1
        ; x86_ibm_boot_hdd only returns on failure or clean guest HLT
        bra     boot_try_next_inc

boot_try_rom:
        ldi     r18, #BOOT_TYPE_ROM
        cmp     r5, r18
        bne     boot_try_next_inc
        ; ROM type entry: call entry+3 directly (already scanned, just retry)
        ldi     r18, #OPTROM_STEP
        mul     r19, r6, r18
        ldiu    r20, #OPTROM_START
        add     r20, r20, r19
        add     r20, r20, #3
        call    r20
        bra     boot_try_next_inc

boot_try_next_inc:
        add     r29, r29, #1
        bra     boot_try_next

boot_no_target:
        ; draw "No boot target." message
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW*20)
        add     r13, r13, r10
        ldi     r7, #ATTR_ERR
        ldiu    r5, #str_no_boot
        call    print_str

        pop     r29
        pop     r28
        pop     r1
        ret

;----------------------------------------------------------------------------;
; INT_18_PROC — INT 18h: ROM BASIC Entry
;----------------------------------------------------------------------------;
        if      BASIC_ROM
INT_18_PROC:
        push    r1
        call    bas_entry               ; defined in basic.asm
        pop     r1
        ret
        else
INT_18_PROC:
        ; No ROM BASIC: print message and halt
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW*21)
        add     r13, r13, r10
        ldi     r7, #ATTR_ERR
        ldiu    r5, #str_no_basic
        call    print_str
halt_loop:
        bra     halt_loop
        endif

;----------------------------------------------------------------------------;
; fatal_halt — unrecoverable error halt
;----------------------------------------------------------------------------;
; Prints halt message to both CGA and UART, then loops forever.
;----------------------------------------------------------------------------;
fatal_halt:
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW*23)
        add     r13, r13, r10
        ldi     r7, #ATTR_ERR
        ldiu    r5, #str_fatal_halt
        call    print_str
fatal_halt_loop:
        bra     fatal_halt_loop

;----------------------------------------------------------------------------;
; Boot string constants
;----------------------------------------------------------------------------;
str_no_boot:
        asciiz  "No boot target. Press any key for ROM BASIC."
str_no_basic:
        asciiz  "ROM BASIC not available."
str_fatal_halt:
        asciiz  "FATAL: System halted."
