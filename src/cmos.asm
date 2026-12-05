;----------------------------------------------------------------------------;
; cmos.asm -- GLaBIOS Saffron Edition
; Firmware settings in CMOS RAM (docs/bios.md, "CMOS settings"), kept by
; Yardland in an NVRAM file between runs, and the x86 card configuration
; they drive (docs/x86accel.md s.15).
;
;   cmos_rd / cmos_wr        one CMOS byte through ports 70h/71h
;   cfg_load                 CMOS 40h-4Fh -> CFG_RAM (defaults if invalid)
;   cfg_save                 CFG_RAM -> CMOS (new checksum)
;   cfg_defaults             CFG_RAM = factory settings
;   cfg_apply_card           CFG_RAM -> the x86 card's CFG_CPU / CFG_FEAT / CFG_SPEED
;   cfg_guest_pages          guest pages the memory setting allows
;   cmos_mem_size            AT memory-size bytes (15h-18h, 30h-31h, 2Eh-2Fh)
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; cmos_rd -- r5 = CMOS index -> r5 = byte (interrupts masked meanwhile, as
; storage.asm's cmos_read).  Clobbers: r10, r11
;----------------------------------------------------------------------------;
        align   5
cmos_rd:
        push    r12
        rflags  r12
        ldi     r11, #1
        shl     r11, r11, #30           ; SAFFRON_FLAG_IE
        or      r10, r12, r11
        xor     r10, r10, r11
        wflags  r10
        add     r10, r14, #RTC_ADDR
        and     r5, r5, #0x7F           ; bit 7 = 0: NMI stays enabled
        st.8    [r10], r5
        add     r10, r14, #RTC_DATA
        ld.8    r5, [r10]
        wflags  r12
        pop     r12
        ret

;----------------------------------------------------------------------------;
; cmos_wr -- CMOS[r5] = r6 (interrupts masked meanwhile).  Clobbers: r10, r11
;----------------------------------------------------------------------------;
cmos_wr:
        push    r12
        rflags  r12
        ldi     r11, #1
        shl     r11, r11, #30
        or      r10, r12, r11
        xor     r10, r10, r11
        wflags  r10
        add     r10, r14, #RTC_ADDR
        and     r11, r5, #0x7F
        st.8    [r10], r11
        add     r10, r14, #RTC_DATA
        st.8    [r10], r6
        wflags  r12
        pop     r12
        ret

;----------------------------------------------------------------------------;
; cfg_defaults -- factory settings into CFG_RAM
; cfg_defaults_at -- factory settings into the 16-byte block at r10
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
cfg_defaults:
        ldiu    r10, #CFG_RAM
cfg_defaults_at:
        st.64   [r10], r0
        st.64   [r10 + 8], r0
        ldi     r11, #CMOS_SIG_VAL
        st.8    [r10 + CFG_SIG], r11
        ldi     r11, #CFG_FEAT_DEFAULT
        st.8    [r10 + CFG_FEAT], r11
        ldi     r11, #CFG_FLAG_VGABIOS
        st.8    [r10 + CFG_FLAGS], r11
        ret

;----------------------------------------------------------------------------;
; cfg_load -- read the settings block from CMOS; factory settings when the
; signature or checksum is wrong (new NVRAM file, older firmware) or a field
; is out of range.  Also probes the x86 card (CARD_INFO).
; Out: r5 = 0 settings valid, 1 defaults loaded.  Clobbers: r5-r7, r10-r12
;----------------------------------------------------------------------------;
cfg_load:
        push    r1
        call    card_probe
        ldi     r7, #0                  ; index 0..15
        ldi     r12, #0                 ; sum
cfgl_loop:
        add     r5, r7, #CMOS_CFG_BASE
        call    cmos_rd
        ldiu    r10, #CFG_RAM
        add     r10, r10, r7
        st.8    [r10], r5
        add     r12, r12, r5
        add     r7, r7, #1
        ldi     r10, #16
        cmp     r7, r10
        blt     cfgl_loop
        and     r12, r12, #0xFF
        cmp     r12, r0
        bne     cfgl_bad
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_SIG]
        ldi     r12, #CMOS_SIG_VAL
        cmp     r11, r12
        bne     cfgl_bad
        ld.8    r11, [r10 + CFG_CPU]
        ldi     r12, #CFG_CPU_COUNT
        cmp     r11, r12
        bge     cfgl_bad
        ld.8    r11, [r10 + CFG_CPUID_LIM]
        ldi     r12, #4
        cmp     r11, r12
        bge     cfgl_bad
        ld.8    r11, [r10 + CFG_MEM_MB]
        ldi     r12, #(X86_GUEST_PAGES_MAX / 16 + 1)
        cmp     r11, r12
        bge     cfgl_bad
        ld.8    r11, [r10 + CFG_SPEED]
        ldi     r12, #100
        cmp     r11, r12
        bge     cfgl_bad
        ldi     r5, #0
        bra     cfgl_done
cfgl_bad:
        call    cfg_defaults
        ldi     r5, #1
cfgl_done:
        pop     r1
        ret

;----------------------------------------------------------------------------;
; cfg_save -- write CFG_RAM to CMOS with a fresh checksum (byte 4Fh makes the
; block sum to 0).  Clobbers: r5-r7, r10-r12
;----------------------------------------------------------------------------;
cfg_save:
        push    r1
        ldiu    r10, #CFG_RAM
        ldi     r11, #CMOS_SIG_VAL
        st.8    [r10 + CFG_SIG], r11
        ldi     r7, #0
        ldi     r12, #0
cfgs_sum:
        ldiu    r10, #CFG_RAM
        add     r10, r10, r7
        ld.8    r11, [r10]
        add     r12, r12, r11
        add     r7, r7, #1
        ldi     r10, #15
        cmp     r7, r10
        blt     cfgs_sum
        sub     r12, r0, r12
        and     r12, r12, #0xFF
        ldiu    r10, #CFG_RAM
        st.8    [r10 + CFG_CSUM], r12
        ldi     r7, #0
cfgs_write:
        ldiu    r10, #CFG_RAM
        add     r10, r10, r7
        ld.8    r6, [r10]
        add     r5, r7, #CMOS_CFG_BASE
        call    cmos_wr
        add     r7, r7, #1
        ldi     r10, #16
        cmp     r7, r10
        blt     cfgs_write
        pop     r1
        ret

;----------------------------------------------------------------------------;
; cmos_mem_size -- the AT memory-size bytes, for x86 guests that read CMOS
; through ports 70h/71h (x86accel CFG_FEAT bit 1): 15h/16h base memory KB
; (640), 17h/18h and 30h/31h extended memory KB ((X86_NPAGES - 17) * 64,
; as INT 15h AH=88h), and the checksum of 10h-2Dh at 2Eh (high byte)/2Fh.
; Windows 95 Setup's hardware detection takes the extended memory size from
; 17h/18h; with a fresh NVRAM (all zero) it reported "Your computer has 0
; bytes of memory (RAM)".  Page-list mode only (x86_guest_setup).
; Clobbers: r5, r10-r12
;----------------------------------------------------------------------------;
cmos_mem_size:
        push    r1
        push    r6
        push    r7
        push    r8
        ldi     r5, #0x15
        ldi     r6, #0x80               ; 640 KiB = 0280h
        call    cmos_wr
        ldi     r5, #0x16
        ldi     r6, #0x02
        call    cmos_wr
        ldiu    r10, #X86_NPAGES
        ld.16   r7, [r10]
        ldi     r10, #X86_GUEST_PAGES
        sub     r7, r7, r10
        shl     r7, r7, #6              ; r7 = extended KB
        ldi     r5, #0x17
        and     r6, r7, #0xFF
        call    cmos_wr
        ldi     r5, #0x18
        shr     r6, r7, #8
        call    cmos_wr
        ldi     r5, #0x30
        and     r6, r7, #0xFF
        call    cmos_wr
        ldi     r5, #0x31
        shr     r6, r7, #8
        call    cmos_wr
        ldi     r7, #0                  ; sum
        ldi     r8, #0x10
cms_sum:
        mov     r5, r8
        call    cmos_rd
        add     r7, r7, r5
        add     r8, r8, #1
        ldi     r10, #0x2E
        cmp     r8, r10
        blt     cms_sum
        ldi     r5, #0x2E
        shr     r6, r7, #8
        and     r6, r6, #0xFF
        call    cmos_wr
        ldi     r5, #0x2F
        and     r6, r7, #0xFF
        call    cmos_wr
        pop     r8
        pop     r7
        pop     r6
        pop     r1
        ret

;----------------------------------------------------------------------------;
; card_probe -- CARD_INFO = the x86 card's CFG_INFO when the card has the
; configuration registers (revision 2+), else 0.  Clobbers: r10-r12
;----------------------------------------------------------------------------;
card_probe:
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_CFG_INFO)
        ld.32   r11, [r10]
        shr     r12, r11, #8
        and     r12, r12, #0xFF
        cmp     r12, r0
        beq     cprb_none
        ldi     r10, #0xFF
        cmp     r12, r10
        beq     cprb_none               ; floating bus
        ldi     r10, #2
        cmp     r12, r10
        blt     cprb_none
        bra     cprb_store
cprb_none:
        ldi     r11, #0
cprb_store:
        ldiu    r10, #CARD_INFO
        st.32   [r10], r11
        ret

;----------------------------------------------------------------------------;
; cfg_apply_card -- program the x86 card from CFG_RAM (takes effect at the
; next guest RUN; a CPU change makes the card rebuild its vCPU).
; Clobbers: r10-r12
;----------------------------------------------------------------------------;
cfg_apply_card:
        ldiu    r10, #CARD_INFO
        ld.32   r11, [r10]
        cmp     r11, r0
        beq     cfga_done
        ldiu    r10, #CFG_RAM
        ld.8    r11, [r10 + CFG_CPU]
        ld.8    r12, [r10 + CFG_CPUID_LIM]
        shl     r12, r12, #8
        or      r11, r11, r12
        ldiu    r12, #(X86ACCEL_BASE + X86ACCEL_CFG_CPU)
        st.32   [r12], r11
        ld.8    r11, [r10 + CFG_FEAT]
        ldiu    r12, #(X86ACCEL_BASE + X86ACCEL_CFG_FEAT)
        st.32   [r12], r11
        ld.8    r11, [r10 + CFG_SPEED]  ; revision 2 cards ignore the write
        ldiu    r12, #(X86ACCEL_BASE + X86ACCEL_CFG_SPEED)
        st.32   [r12], r11
cfga_done:
        ret

;----------------------------------------------------------------------------;
; cfg_guest_pages -- r5 = guest pages to set up: memory setting x 16 (at
; least the first MiB + HMA), 0 = all (X86_GUEST_PAGES_MAX).  Clobbers: r10
;----------------------------------------------------------------------------;
cfg_guest_pages:
        ldiu    r10, #CFG_RAM
        ld.8    r5, [r10 + CFG_MEM_MB]
        cmp     r5, r0
        beq     cfgp_max
        shl     r5, r5, #4
        ldi     r10, #X86_GUEST_PAGES
        cmp     r5, r10
        bge     cfgp_lo_ok
        mov     r5, r10
cfgp_lo_ok:
        ldi     r10, #X86_GUEST_PAGES_MAX
        cmp     r5, r10
        blt     cfgp_done
cfgp_max:
        ldi     r5, #X86_GUEST_PAGES_MAX
cfgp_done:
        ret
