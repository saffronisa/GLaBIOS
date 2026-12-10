;----------------------------------------------------------------------------;
; post.asm — GLaBIOS Saffron Edition
; Power-On Self Test (POST) sequence
;
; Entry point: POST_CPU_TEST (jumped to from reset vector in glabios.asm)
; Mirrors the original GLABIOS.ASM numbered POST steps [1]–[40].
;
; Register conventions throughout POST:
;   r14 = PLATFORM_BASE (0x00F00000) — invariant
;   r2  = sp (stack pointer)
;   r1  = ra (return address, written by CALL)
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; POST Entry Point
;----------------------------------------------------------------------------;
        align   5               ; bundle boundary (code after data)
POST_CPU_TEST:

;----------------------------------------------------------------------------;
; [1] Test and clear all CPU Registers
;----------------------------------------------------------------------------;
; Walk a known pattern through all general-purpose registers r3–r31 in a
; telephone-chain fashion. Then repeat with 0 to zero them all.
;
; On failure: 2 short, 1 long beep then halt
;----------------------------------------------------------------------------;
        ldi     r3, #0xAA55             ; start with a recognisable test value
cpu_reg_test_loop:
        mov     r4,  r3
        mov     r5,  r4
        mov     r6,  r5
        mov     r7,  r6
        mov     r8,  r7
        mov     r9,  r8
        mov     r10, r9
        mov     r11, r10
        mov     r12, r11
        mov     r15, r12
        mov     r16, r15
        mov     r17, r16
        mov     r18, r17
        mov     r19, r18
        mov     r20, r19
        mov     r21, r20
        mov     r22, r21
        mov     r23, r22
        mov     r24, r23
        mov     r25, r24
        mov     r26, r25
        mov     r27, r26
        mov     r28, r27
        mov     r29, r28
        mov     r30, r29
        mov     r31, r30
        cmp     r31, r3
        bne     cpu_reg_fail  ; did the value survive?
        cmp     r3, r0
        beq     cpu_reg_pass  ; if second pass (r3=0), done
        mov     r3,  r0                 ; second pass: zero all registers
        bra     cpu_reg_test_loop
cpu_reg_fail:
        ldi     r5, #0x21               ; beep code: 2 short, 1 long
        call    halt_beep
cpu_reg_pass:


;----------------------------------------------------------------------------;
; [2] Disable NMIs via RTC port 0x70 bit 7 (NMI mask on IBM AT)
;----------------------------------------------------------------------------;
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x80              ; bit7=1 masks NMI on MC146818
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [3] Init DMA channel 0 base address (zero-page equivalent)
;----------------------------------------------------------------------------;
; DMASTART with zero length — parks channel 0 src/dst at 0, count 0.
; On Saffron this is a no-op in terms of data movement but initialises the
; DMA unit's internal channel state.
;----------------------------------------------------------------------------;
        dmastart r3, r0, r0, #0         ; ch0 zero-init (r3 = completion flag)

;----------------------------------------------------------------------------;
; [4] Video: nothing to switch off — the VGA powers up in text mode 3 and
;     bios_vid_init (below) programs it before anything is drawn.
;----------------------------------------------------------------------------;
INIT_VIDEO:

;----------------------------------------------------------------------------;
; [4B] Set PLATFORM_BASE into r14 (invariant from here on)
;----------------------------------------------------------------------------;
        ldiu    r14, #PLATFORM_BASE

;----------------------------------------------------------------------------;
; [4C] Stack pointer init
;----------------------------------------------------------------------------;
; Set sp (r2) to top of conventional RAM scratch area
;----------------------------------------------------------------------------;
        ldi     r2, #0xFFFC             ; sp just below 64 KB scratch ceiling

;----------------------------------------------------------------------------;
; [5] 8255 PPI initialisation
;----------------------------------------------------------------------------;
; Saffron SuperIO emulates the AT-compatible subset:
;   port 0x62 — System Port C / NMI Status (I/O-check, Timer 2 output)
;   port 0x63 — 8255 control register (write ignored; read returns 0xFF)
; Ports 0x60 (8042 data) and 0x61 (System Port B / speaker) are owned by
; PS2Controller and PCSpeaker respectively and require no init here.
; Nothing to program — the emulated 8255 powers up with safe defaults.
;----------------------------------------------------------------------------;


;----------------------------------------------------------------------------;
; [9] Reset/disable DMA channels (master reset equivalent)
;----------------------------------------------------------------------------;
; No explicit DMA_RESET register on Saffron; zeroing all channels suffices.
;----------------------------------------------------------------------------;
        mov     r3, r0
        dmastart r3, r0, r0, #0        ; reset channel 0


;----------------------------------------------------------------------------;
; [13] Set DMA channel 0 for memory refresh (auto-init, DRAM refresh rate)
;----------------------------------------------------------------------------;
; On Saffron, DRAM refresh is managed by the emulator; we kick channel 0 with
; a periodic 64 KB sweep so the BDA tick handler can re-arm it.
;----------------------------------------------------------------------------;
        ;ldiu    r15, #0x000000          ; source = address 0
        ;ldi     r16, #0xFFFF           ; refresh sweep length
        ;dmastart r3, r15, r0, #0xFFFF  ; channel 0 background refresh
        ; do not DMAWAIT here — runs in background

;----------------------------------------------------------------------------;
; [13B] Timer channel 0 — set ~18.2 Hz via RTC periodic interrupt rate
;----------------------------------------------------------------------------;
        ldi     r10, #RTC_ADDR
        add     r10, r14, r10
        ldi     r11, #0x0B              ; Status Register B
        st.8    [r10], r11
        ldi     r10, #RTC_DATA
        add     r10, r14, r10
        ; Register B is written whole: keep bit1 (24-hour mode) and DM=0 (BCD),
        ; or INT 1Ah returns 12-hour hours with the PM flag in bit 7.
        ldi     r11, #0x42              ; PIE=1, 24/12=1 (24-hour), DM=0 (BCD)
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [13C/D] All IRQs already masked in 8259A (OCW1=0xFF set during PIC init)
;----------------------------------------------------------------------------;
; The 8259A master and slave PICs are initialized at [19] with IMR=0xFF,
; so no additional masking is needed here.

;----------------------------------------------------------------------------;
; [14] No 5161 expansion chassis on Saffron — detect EQUIP_FLAGS instead
;----------------------------------------------------------------------------;
; Write minimal equipment flags: CGA 80-col, 1 HD, no FPU, no floppy
;----------------------------------------------------------------------------;
        ldiu    r10, #BDA_EQUIP_FLAGS
        ldi     r11, #0x002C            ; bit5-4=10 (CGA 80col), bit1=0 (no FPU)
        st.16   [r10], r11

;----------------------------------------------------------------------------;
; [15] Test and zero first 16 KB of RAM (0x0000–0x3FFF)
;----------------------------------------------------------------------------;
; Write rolling test pattern, verify, then zero.
; On failure: 1 short, 3 long beeps
;----------------------------------------------------------------------------;
BASE_RAM_TEST:
        ldi     r15, #0x0000            ; start address
        ldi     r16, #0x4000            ; 16 KB
        ldi     r17, #0xA55A           ; test pattern (word)
        ldi     r12, #0
base_ram_write:
        st.16   [r15], r17
        add     r15, r15, #2
        add     r12, r12, #2
        cmp     r12, r16
        blt     base_ram_write
        ; verify pass
        ldi     r15, #0x0000
        ldi     r12, #0
base_ram_verify:
        ld.16   r18, [r15]
        cmp     r18, r17
        bne     base_ram_fail
        add     r15, r15, #2
        add     r12, r12, #2
        cmp     r12, r16
        blt     base_ram_verify
        ; zero pass
        ldi     r15, #0x0000
        ldi     r12, #0
base_ram_zero:
        st.16   [r15], r0
        add     r15, r15, #2
        add     r12, r12, #2
        cmp     r12, r16
        blt     base_ram_zero
        bra     base_ram_ok
base_ram_fail:
        ldi     r5, #0x13               ; beep: 1 short, 3 long
        call    halt_beep
base_ram_ok:

;----------------------------------------------------------------------------;
; YAY! First 16 KB of RAM is clean. BDA and stack are now usable.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; [18] Stack setup — set sp to conventional RAM scratch
;----------------------------------------------------------------------------;
        ldi     r2, #STACK_TOP          ; stack at top of 32 KB scratch
        ldi     r3, #0x0000             ; save warm-boot flag offset
        ld.16   r19, [r3]               ; save current warm-boot word

;----------------------------------------------------------------------------;
; [18B] Zero BDA (0x400–0x4FF) and POST scratch (0x500–0x50F)
;----------------------------------------------------------------------------;
        ldiu    r15, #BDA_BASE
        ldi     r12, #0
        ldi     r16, #0x110             ; 272 bytes (BDA + scratch)
bda_zero:
        st.8    [r15], r0
        add     r15, r15, #1
        add     r12, r12, #1
        cmp     r12, r16
        blt     bda_zero

        ; restore warm-boot flag
        ldiu    r15, #BDA_WARM_FLAG
        st.16   [r15], r19

        ; init KB buffer pointers
        ldiu    r10, #BDA_KB_BUF_ST
        ldi     r11, #(BDA_KB_BUF - BDA_BASE)   ; offsets from 0040h, as on a PC (1Eh)
        st.16   [r10], r11
        ldiu    r10, #BDA_KB_BUF_EN
        ldi     r11, #(BDA_KB_BUF_END - BDA_BASE) ; 3Eh (was 43Eh: the ring sat at 81Eh)
        st.16   [r10], r11
        ldi     r11, #(BDA_KB_BUF - BDA_BASE)   ; head = tail = start (was end: 0040:003E)
        ldiu    r10, #BDA_KB_BUF_HD
        st.16   [r10], r11
        ldiu    r10, #BDA_KB_BUF_TL
        st.16   [r10], r11

        ; motor shutoff counter = 1 (turns off on first timer tick)
        ldiu    r10, #BDA_FD_MOTOR_CT
        ldi     r11, #1
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [19] 8259A PIC Initialization
;----------------------------------------------------------------------------;
; IBM 8259A PIC ICW1–ICW4 sequence (master then slave).
;   Master at PLATFORM+0x20/0x21, slave at PLATFORM+0xA0/0xA1.
;   Vector base: master IRQ0→vector 0x20, slave IRQ8→vector 0x28.
;----------------------------------------------------------------------------;
INIT_PIC:
        ; ── 8259A master PIC init ─────────────────────────────────────────────
        ldi     r11, #PIC_ICW1_INIT
        add     r10, r14, #PIC_MASTER_CMD
        st.8    [r10], r11              ; ICW1: edge, cascade, ICW4
        ldi     r11, #PIC_MASTER_BASE
        add     r10, r14, #PIC_MASTER_DATA
        st.8    [r10], r11              ; ICW2: vector base 0x20 (IRQ0→INT 0x20)
        ldi     r11, #0x04
        st.8    [r10], r11              ; ICW3: cascade on IRQ2
        ldi     r11, #PIC_ICW4_8086
        st.8    [r10], r11              ; ICW4: 8086 mode
        ldi     r11, #0xFF
        st.8    [r10], r11              ; OCW1: mask all IRQs (enabled selectively later)

        ; ── 8259A slave PIC init ──────────────────────────────────────────────
        ldi     r11, #PIC_ICW1_INIT
        add     r10, r14, #PIC_SLAVE_CMD
        st.8    [r10], r11              ; ICW1
        ldi     r11, #PIC_SLAVE_BASE
        add     r10, r14, #PIC_SLAVE_DATA
        st.8    [r10], r11              ; ICW2: vector base 0x28 (IRQ8→INT 0x28)
        ldi     r11, #0x02
        st.8    [r10], r11              ; ICW3: slave ID = 2 (cascade line)
        ldi     r11, #PIC_ICW4_8086
        st.8    [r10], r11              ; ICW4: 8086 mode
        ldi     r11, #0xFF
        st.8    [r10], r11              ; OCW1: mask all

        ; 8259A PICs are now the sole IRQ routing mechanism (no native IRQC).


;----------------------------------------------------------------------------;
; [23] Set timer IRQ rate: PIT channel 0 (18.2 Hz) + RTC periodic rate
;----------------------------------------------------------------------------;
; PIT channel 0: divisor 0 (= 65536) → 1193182/65536 ≈ 18.2 Hz.
;   Control word 0x36: SC=00 (ch0), RW=11 (lo/hi), Mode=011, BCD=0.
; RTC Status Register A: rate select RS=0110 → 976.5625 µs periodic IRQ.
;----------------------------------------------------------------------------;
        ; PIT channel 0 — system timer at 18.2 Hz
        ldi     r11, #PIT_CH0_SQW       ; 0x36: ch0, lo/hi latch, mode 3, binary
        add     r10, r14, #PIT_CTL
        st.8    [r10], r11
        add     r10, r14, #PIT_CH0
        st.8    [r10], r0               ; divisor low byte = 0 (→ 65536)
        st.8    [r10], r0               ; divisor high byte = 0

        ; RTC periodic rate — 976 µs
        ldi     r10, #RTC_ADDR
        add     r10, r14, r10
        ldi     r11, #0x0A
        st.8    [r10], r11              ; select Status Reg A
        ldi     r10, #RTC_DATA
        add     r10, r14, r10
        ldi     r11, #0x26              ; DV=010 (normal), RS=0110 (976 µs)
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [25] Set up default BIOS interrupt vector table (Saffron 256×8-byte table)
;----------------------------------------------------------------------------;
; Fill all 256 vectors with a pointer to fatal_exception (defined in
; bios_services.asm). Real handlers will be installed by bios_services.asm
; after POST completes.
;----------------------------------------------------------------------------;
INIT_SW_INT_VECTORS:
        ldiu    r15, #VECTOR_TABLE
        ldi     r12, #0
        ldi     r16, #256
        ldiu    r17, #fatal_exception   ; default handler for all vectors
ivt_fill_loop:
        st.64   [r15], r17
        add     r15, r15, #8
        add     r12, r12, #1
        cmp     r12, r16
        blt     ivt_fill_loop

;----------------------------------------------------------------------------;
; IRQ0 (timer) stays masked until real IVT is installed at [25B].
; Unmasking here would allow the timer ISR (currently fatal_exception) to
; fire during POST_RAM_TEST and corrupt the stack area that overlaps the
; test range, causing a spurious RAM failure.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; [18] Setup DS/ES equivalent — init BDA fields now that RAM is stable
;----------------------------------------------------------------------------;
        ; video memory segment
        ldiu    r10, #BDA_VID_MEM_SEG
        ldi     r11, #0xB800
        st.16   [r10], r11
        ; screen columns
        ldiu    r10, #BDA_VID_COLS
        ldi     r11, #80
        st.16   [r10], r11
        ; video mode
        ldiu    r10, #BDA_VID_MODE
        ldi     r11, #VID_MODE_TEXT80
        st.8    [r10], r11
        ; COM timeouts
        ldiu    r10, #BDA_COM_TIME
        ldi     r11, #COM_TO
        st.8    [r10], r11
        ; LPT timeouts
        ldiu    r10, #BDA_LPT_TIME
        ldi     r11, #LPT_TO
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [14B] Read equipment flags / detect FPU via ILL_OPCODE exception
;----------------------------------------------------------------------------;
; Saffron 2026.6.2 adds IEEE-754 FP extensions (fadd/fsub/fmul/fdiv/fcmp/fcvt).
; To test without crashing on hardware without FP: install a temporary
; VEC_ILL_OPCODE handler, execute a benign FP instruction, check the flag.
;----------------------------------------------------------------------------;
;----------------------------------------------------------------------------;
; [21] First video option ROM scan pass (before video init)
;----------------------------------------------------------------------------;
; Delegate to boot.asm optrom_scan_early (defined there); scans for video
; ROMs at 0xC0000–0xC7FFF and calls base+3 if found.
; NOTE: optrom_scan_early is called but can only print after video init.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; POST Phase 2: Video Initialisation
;----------------------------------------------------------------------------;
; Now that BDA is ready, bring up CGA 80×25 and draw the POST screen.
;----------------------------------------------------------------------------;
POST_VIDEO_INIT:
        call    bios_vid_init           ; CGA CRTC program, cursor at (0,0)
        call    bios_vid_cls_post       ; clear VRAM

        ; row 0: BIOS header
        ldiu    r13, #VRAM_BASE
        ldi     r7, #ATTR_BANNER
        ldiu    r5, #str_post_header
        call    print_str

;----------------------------------------------------------------------------;
; [17] Conventional RAM detect and test (0–640 KB)
;----------------------------------------------------------------------------;
; Rolling 64-bit pattern test. Counts in KB, stores in POST_RAM_KB and BDA.
; The sweep starts at BIOS_SCRATCH_END: everything below it (BDA, buffers,
; x86 context, and the live stack at STACK_TOP) is in use by POST itself, so a
; destructive pattern test there would corrupt it.  Step [15] covers the first
; 16 KB; 0x4000–0x7FFF (stack/x86 context) is not pattern-tested.
; On failure: 1 short, 3 long beeps
;----------------------------------------------------------------------------;
POST_RAM_TEST:
        ldiu    r15, #BIOS_SCRATCH_END
        ldiu    r16, #RAMTEST_END
        ; 48-bit alternating pattern (ldiu/ldiuh each hold 24 bits)
        ldiu    r11, #0xA5A5A5
        ldiuh   r11, #0xA5A5A5          ; r11 = 0x0000_A5A5_A5A5_A5A5
ram_test_write:
        st.64   [r15], r11
        add     r15, r15, #8
        cmp     r15, r16
        blt     ram_test_write
        ldiu    r15, #BIOS_SCRATCH_END
ram_test_verify:
        ld.64   r12, [r15]
        cmp     r12, r11
        bne     ram_test_fail
        add     r15, r15, #8
        cmp     r15, r16
        blt     ram_test_verify
        ; zero the tested region
        ldiu    r15, #BIOS_SCRATCH_END
        dmastart r3, r0, r15, #(RAMTEST_END-BIOS_SCRATCH_END)
        dmawait  r3
        ; count = 640 KB
        ldi     r17, #(RAMTEST_END/1024)
        bra     ram_test_ok
ram_test_fail:
        ; r15 = failing address → KB of good RAM below it
        shr     r17, r15, #10
        ldi     r5, #0x13              ; beep: 1 short, 3 long
        call    halt_beep              ; fatal on base RAM failure
ram_test_ok:
        ; store KB count
        ldiu    r10, #POST_RAM_KB
        st.16   [r10], r17
        ldiu    r10, #BDA_MEM_SZ_KB
        st.16   [r10], r17

;----------------------------------------------------------------------------;
; POST screen — RAM row
;----------------------------------------------------------------------------;
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW*1)
        add     r13, r13, r10
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_lbl_ram
        call    print_str
        ldiu    r10, #POST_RAM_KB
        ld.16   r9, [r10]
        call    print_decimal
        ldiu    r5, #str_kb_ok
        call    print_str

;----------------------------------------------------------------------------;
; HI RAM detect (above 1 MB, reported in MB)
;----------------------------------------------------------------------------;
POST_HIRAM_TEST:
        ; Probe each megabyte above 1 MiB near its end (k MiB + 0xF0000): the
        ; BIOS ROM runs past 1 MiB (0xF0000-0x10Cxxx), so probing at k MiB
        ; itself would hit ROM for k = 1 and report no extended RAM at all.
        ; r17 = megabytes found above 1 MiB (RAM ends below the MMIO window).
        ldi     r11, #0xA5              ; probe pattern
        ldiu    r18, #0x100000          ; 1 MiB
        ldiu    r16, #0x00F00000        ; MMIO window: stop
        ldi     r17, #0
hiram_scan:
        add     r10, r17, #1            ; k = found + 1
        mul     r15, r10, r18
        add     r15, r15, #0xF0000      ; probe address k MiB + 0xF0000
        cmp     r15, r16
        bge     hiram_done
        st.64   [r15], r11
        ld.64   r12, [r15]
        cmp     r12, r11
        bne     hiram_done
        add     r17, r17, #1
        bra     hiram_scan
hiram_done:
        bra     hiram_store
post_hiram_none:
        ldi     r17, #0
hiram_store:
        ldiu    r10, #POST_HIRAM_MB
        st.16   [r10], r17

;----------------------------------------------------------------------------;
; MMU probe — read MMU_CTRL; not all-ones → MMU register is accessible
; A stuck/absent bus returns 0xFFFF…FF; 0 is a valid "present but disabled"
; state and must not be treated as absent.
;----------------------------------------------------------------------------;
        ldiu    r10, #MMU_BASE
        ld.64   r11, [r10]              ; read MMU_CTRL (bit0=enable, bit1=wp)
        ldi     r12, #1
        ldiu    r10, #POST_MMU_OK
        ldi     r3, #-1                 ; all-ones = bus not responding
        cmp     r11, r3
        beq     mmu_probe_done          ; all-ones: MMU absent/not accessible
        st.8    [r10], r12              ; any other value: register readable → present
mmu_probe_done:

;----------------------------------------------------------------------------;
; POST screen — HI RAM row
;----------------------------------------------------------------------------;
        ldiu    r13, #VRAM_BASE
        ldi     r10, #(VRAM_ROW*2)
        add     r13, r13, r10
        ldi     r7, #ATTR_TXT
        ldiu    r5, #str_lbl_hiram
        call    print_str
        ldiu    r10, #POST_HIRAM_MB
        ld.16   r9, [r10]
        call    print_decimal
        ldiu    r5, #str_mb_ok
        call    print_str


;----------------------------------------------------------------------------;
; [25B] Install IVT entries from bios_services.asm
;----------------------------------------------------------------------------;
        call    bios_ivt_init
        ; time of day from the RTC into the BDA tick count (DOS reads it)
        call    rtc_init_ticks

        ; real timer ISR is now wired — safe to unmask IRQ0
        ldi     r11, #0xFE              ; clear bit 0 = unmask IRQ0 (timer)
        add     r10, r14, #PIC_MASTER_DATA
        st.8    [r10], r11
        ; enable CPU interrupt flag
        rflags  r11
        ldiu    r10, #30                ; SAFFRON_FLAG_IE = bit 30
        bts     r11, r11, r10
        wflags  r11

;----------------------------------------------------------------------------;
; [28] Option ROM scan pass
;----------------------------------------------------------------------------;
        call    optrom_scan             ; defined in boot.asm

;----------------------------------------------------------------------------;
; [29] PS/2 keyboard reset + unmask IRQ 1 and IRQ 8 (RTC)
;----------------------------------------------------------------------------;
; POST_KB_RESET polls OBF directly (no IRQ needed), so IRQ 1 is unmasked
; afterwards — not before — so that IRQ 1 only fires into a live handler.
; IRQ 8 (RTC periodic) is unmasked here too; irq_do_rtc shadows INT_08_PROC.
;----------------------------------------------------------------------------;
        call    POST_KB_RESET

        ; Unmask KBD (IRQ1) in 8259A master PIC: clear bit 1 of IMR
        add     r10, r14, #PIC_MASTER_DATA
        ld.8    r11, [r10]
        and     r11, r11, #0xFD         ; clear bit 1 (IRQ1 = KBD)
        st.8    [r10], r11
        ; Unmask RTC (IRQ8) and ATA (IRQ14) in 8259A slave PIC: clear bits 0
        ; and 6 of slave IMR.  The firmware's own disk I/O runs with nIEN set;
        ; IRQ14 is for an x86 guest's ATAPI driver (irq_ide_handler forwards it).
        add     r10, r14, #PIC_SLAVE_DATA
        ld.8    r11, [r10]
        and     r11, r11, #0xBE         ; clear bits 0 (IRQ8 = RTC), 6 (IRQ14 = ATA)
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; [30] FDC init + floppy probe
;----------------------------------------------------------------------------;
        if      FDC_ENABLE
        call    fdc_init
        call    floppy_probe_drive
        endif

;----------------------------------------------------------------------------;
; [31] ATA drive detect
;----------------------------------------------------------------------------;
        if      POST_HD_COUNT
        call    ata_probe_drive
        endif

;----------------------------------------------------------------------------;
; [39] Enable NMIs — clear bit7 of RTC port 0x70 (IBM AT NMI enable)
;----------------------------------------------------------------------------;
        add     r10, r14, #RTC_ADDR
        ldi     r11, #0x00              ; bit7=0 enables NMI on MC146818
        st.8    [r10], r11

;----------------------------------------------------------------------------;
; POST COMPLETE — flush POST screen footer
;----------------------------------------------------------------------------;
POST_DONE:
        call    meep                    ; single short beep: POST OK

;----------------------------------------------------------------------------;
; Page allocator + MMU on (paging.asm).  Needs the RAM size and MMU probe.
;----------------------------------------------------------------------------;
        call    page_init
        call    mmu_setup

;----------------------------------------------------------------------------;
; BIOS service table init (23 × 8-byte pointers at 0x510)
;----------------------------------------------------------------------------;
        call    bios_svctbl_init

;----------------------------------------------------------------------------;
; Firmware settings from CMOS (cmos.asm) -> the x86 card
;----------------------------------------------------------------------------;
        call    cfg_load
        call    cfg_apply_card

;----------------------------------------------------------------------------;
; [40] BOOTSTRAP — INT 19h
;----------------------------------------------------------------------------;
; Draw boot menu; if Esc/no-selection (r5=0xFF) skip straight to BASIC.
; Otherwise attempt bootstrap from the selected (and subsequent) devices.
; Falls through to INT 18h (ROM BASIC) if no device boots.
;----------------------------------------------------------------------------;
post_boot_menu:
        call    draw_split_menu         ; boot menu; r5 = selection, FFh BASIC, FEh Setup
        ldi     r10, #0xFE
        cmp     r5, r10
        bne     post_not_setup
        call    setup_main              ; r5 = 2: settings saved
        ldi     r10, #2
        cmp     r5, r10
        bne     post_boot_menu
        jmp     bios_warm_reboot        ; every setting takes effect from POST
post_not_setup:
        ldi     r10, #0xFF
        cmp     r5, r10
        beq     post_go_basic           ; Esc pressed → go directly to BASIC
        call    boot_from_entry         ; bootstrap from the chosen entry (boot.asm)

;----------------------------------------------------------------------------;
; If INT_19_PROC returns (no boot device) or Esc was pressed, go to BASIC
;----------------------------------------------------------------------------;
post_go_basic:
        call    INT_18_PROC

;----------------------------------------------------------------------------;
; Should never reach here
;----------------------------------------------------------------------------;
post_halt_forever:
        bra     post_halt_forever

;----------------------------------------------------------------------------;
; halt_beep — halt system with beep error code
;----------------------------------------------------------------------------;
; Input: r5 = beep code: high nibble = short count, low nibble = long count
; Uses: meep (ps2.asm) for speaker output
; Does not return.
;----------------------------------------------------------------------------;
halt_beep:
        push    r1
        push    r5
        ldiu    r10, #BDA_INT_LAST
        st.8    [r10], r5
        call    meep
halt_beep_wait:
        bra     halt_beep_wait

;----------------------------------------------------------------------------;
; bios_vid_cls_post — clear VRAM with banner attribute for POST
;----------------------------------------------------------------------------;
bios_vid_cls_post:
        push    r1
        ldi     r7, #ATTR_BANNER
        call    bios_vid_cls
        pop     r1
        ret

;----------------------------------------------------------------------------;
; POST screen string constants
;----------------------------------------------------------------------------;
str_post_header:
        asciiz  "GLaBIOS Saffron 2026.12.0 -- POST"
str_lbl_ram:
        asciiz  "RAM: "
str_lbl_hiram:
        asciiz  "EXT: "
str_kb_ok:
        asciiz  " KB OK"
str_mb_ok:
        asciiz  " MB"
str_lbl_rom:
        asciiz  "ROM: "
