;----------------------------------------------------------------------------;
; paging.asm — physical page allocator and MMU setup (docs/memory-map.md,
; "BIOS Virtual Address Space"; page-table format: docs/isa.md §5.4).
;
; Pages are 64 KiB.  The allocator manages RAM below the MMIO window
; (0x00F0_0000), one byte per page at PG_MAP (0 = free, 1 = in use).
; Allocatable: expansion RAM only (pages 0x11 .. RAM end).  Conventional
; memory (pages 0x00–0x09), the video aperture, option-ROM space and the BIOS
; ROM (up to 0x10FFFF) are never handed out.
;
; BIOS address space (ASID 0): identity map of 0x0000_0000–0x00FF_FFFF
; (RAM/ROM R W X; MMIO window R W NC).  One L1 and one L2 table.
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; page_init — build the page map from the POST RAM size
;----------------------------------------------------------------------------;
; Uses POST_HIRAM_MB (extended RAM above 1 MiB, probed up to the MMIO window).
; Clobbers: r10–r12
;----------------------------------------------------------------------------;
        align   5                       ; bundle boundary (follows data)
page_init:
        push    r13
        ; npages = (1 MiB + HIRAM MB) >> 16 = 16 + 16*MB, capped at 0xF0
        ldiu    r10, #POST_HIRAM_MB
        ld.16   r11, [r10]
        shl     r11, r11, #4            ; MB → pages
        add     r11, r11, #16           ; + the first 1 MiB
        ldi     r12, #PG_MAX_PAGES
        cmp     r11, r12
        blt     pgi_count_ok
        mov     r11, r12
pgi_count_ok:
        ldiu    r10, #PG_NPAGES
        st.16   [r10], r11

        ; mark every page in use, then free the allocatable ones
        ldi     r12, #0
        ldi     r13, #1
pgi_fill:
        ldiu    r10, #PG_MAP
        add     r10, r10, r12
        st.8    [r10], r13
        add     r12, r12, #1
        ldi     r10, #PG_MAX_PAGES
        cmp     r12, r10
        blt     pgi_fill

        ; Conventional pages 0x01–0x09 are never handed out: real-mode code
        ; (BASIC, boot sectors, option ROMs, test harnesses) assumes it owns
        ; conventional memory.  Only expansion RAM is allocatable.

        ; free pages from the first one above the BIOS ROM image (it runs
        ; past 1 MiB) .. npages-1
        ldiu    r12, #bios_rom_end
        ldiu    r10, #0xFFFF
        add     r12, r12, r10
        shr     r12, r12, #16
        ldi     r10, #0x11
        cmp     r12, r10
        bge     pgi_free_high
        mov     r12, r10
pgi_free_high:
        cmp     r12, r11
        bge     pgi_done
        ldiu    r10, #PG_MAP
        add     r10, r10, r12
        st.8    [r10], r0
        add     r12, r12, #1
        bra     pgi_free_high
pgi_done:
        ; A fresh allocator owns no guest pages: forget an x86 guest set up
        ; before a warm reset (the BIOS scratch RAM survives it, and with
        ; the flag still set x86_guest_setup skipped mapping the window into
        ; the new page tables -> page fault on the next boot).
        ldiu    r10, #X86_GUEST_READY
        st.8    [r10], r0
        ldiu    r10, #KB_BDA_BASE       ; keyboard ring: the BIOS's own BDA
        st.64   [r10], r0
        pop     r13
        ret

;----------------------------------------------------------------------------;
; page_alloc — allocate one zeroed 64 KiB page
;----------------------------------------------------------------------------;
; Out: r5 = physical address of the page, 0 if none is free
; Scans from the top down: expansion RAM is handed out first and conventional
; pages (which DOS, BASIC and other legacy code assume they own) only last.
; Clobbers: r10–r12
;----------------------------------------------------------------------------;
page_alloc:
        ldiu    r10, #PG_NPAGES
        ld.16   r12, [r10]
pga_scan:
        sub     r12, r12, #1
        cmp     r12, r0
        beq     pga_none                ; page 0 is never handed out
        ldiu    r10, #PG_MAP
        add     r10, r10, r12
        ld.8    r5, [r10]
        cmp     r5, r0
        beq     pga_found
        bra     pga_scan
pga_found:
        ldi     r5, #1
        st.8    [r10], r5               ; mark in use
        shl     r5, r12, #16            ; r5 = page PA
        ; zero it: 2048 × 32 bytes
        mov     r10, r5
        ldiu    r11, #PG_SIZE
        add     r11, r11, r5            ; end
pga_zero:
        st.64   [r10], r0
        st.64   [r10 + 8], r0
        st.64   [r10 + 16], r0
        st.64   [r10 + 24], r0
        add     r10, r10, #32
        cmp     r10, r11
        blt     pga_zero
        ret
pga_none:
        ldi     r5, #0
        ret

;----------------------------------------------------------------------------;
; page_free — return a page to the allocator
;----------------------------------------------------------------------------;
; In: r5 = physical address of the page (64 KiB aligned)
; Clobbers: r10, r11
;----------------------------------------------------------------------------;
page_free:
        shr     r11, r5, #16
        ldiu    r10, #PG_NPAGES
        ld.16   r10, [r10]
        cmp     r11, r10
        bge     pgf_done                ; not an allocator page: ignore
        cmp     r11, r0
        beq     pgf_done
        ldiu    r10, #PG_MAP
        add     r10, r10, r11
        st.8    [r10], r0
pgf_done:
        ret

;----------------------------------------------------------------------------;
; mmu_setup — build the BIOS page table and turn translation on
;----------------------------------------------------------------------------;
; Skipped (MMU_L1_PA stays 0) when POST found no MMU.  Identity-maps
; 0x0000_0000–0x00FF_FFFF, so every physical address the BIOS uses keeps
; working; the next bundle is fetched through the new mapping.
; Clobbers: r5, r10–r12
;----------------------------------------------------------------------------;
mmu_setup:
        push    r1
        push    r13
        push    r14
        ldiu    r10, #MMU_L1_PA
        st.64   [r10], r0
        ldiu    r10, #POST_MMU_OK
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     mmus_done               ; no MMU: stay physical

        call    page_alloc              ; L1 table
        cmp     r5, r0
        beq     mmus_done
        mov     r13, r5
        call    page_alloc              ; L2 table for VA 0 – 512 MiB
        cmp     r5, r0
        beq     mmus_done
        mov     r14, r5

        ; L2[i] = (i << 16) | flags for i = 0 .. 0xFF, and 0x100 .. 0x138:
        ; the VESA framebuffer at 16 MiB (Setup's 640x480 screen)
        ldi     r12, #0
mmus_fill:
        shl     r11, r12, #16
        ldi     r10, #PTE_RWX           ; RAM / ROM / video
        ldi     r5, #0xF0
        cmp     r12, r5
        blt     mmus_flags_ok
        ldi     r10, #PTE_MMIO          ; MMIO window: no exec, non-cacheable
mmus_flags_ok:
        or      r11, r11, r10
        shl     r10, r12, #3
        add     r10, r10, r14
        st.64   [r10], r11
        add     r12, r12, #1
        ldi     r5, #0x139
        cmp     r12, r5
        blt     mmus_fill

        ; L1[0] = L2 | V
        or      r11, r14, #PTE_V
        st.64   [r13], r11

        ; PTBASE, ASID 0, enable
        ldiu    r10, #(MMU_BASE + MMU_PTBASE_OFF)
        st.64   [r10], r13
        ldiu    r10, #(MMU_BASE + MMU_ASID_OFF)
        st.64   [r10], r0
        fence
        ldiu    r10, #MMU_L1_PA
        st.64   [r10], r13
        ldiu    r10, #(MMU_BASE + MMU_CTRL_OFF)
        ldi     r11, #1
        st.64   [r10], r11
mmus_done:
        pop     r14
        pop     r13
        pop     r1
        ret

;----------------------------------------------------------------------------;
; x86_guest_setup — give the x86 guest its own pages (docs/x86accel.md §13)
;----------------------------------------------------------------------------;
; First call: allocate a page for each guest page 0x00–0x09 and 0x10, make
; 0x0A–0x0B the VGA card's memory (GPAGE_VGA), 0x0C its option ROM
; (GPAGE_VGAROM, if the card has one), 0x0F the guest ROM page, leave
; 0x0D–0x0E unmapped; map them at
; X86_WINDOW in the BIOS address space and hand the list to x86accel
; (page-list mode).  Every call: (re)initialise the guest BDA from the BIOS
; BDA, with the memory size word at 636 KiB (keeps DOS off the INT stubs at
; guest 0x9F000).
; Out: r5 = 0 → page-list mode active; non-zero → no MMU / out of pages
;      (the caller keeps using legacy copy mode).
; Clobbers: r5, r10–r12
;----------------------------------------------------------------------------;
x86_guest_setup:
        push    r1
        push    r15
        push    r16
        push    r17
        push    r18
        ldiu    r10, #MMU_L1_PA
        ld.64   r15, [r10]              ; r15 = L1 table
        cmp     r15, r0
        beq     xgs_fail                ; MMU off: legacy mode
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        bne     xgs_bda                 ; already set up

        call    page_alloc              ; L2 table for X86_WINDOW
        cmp     r5, r0
        beq     xgs_fail
        mov     r16, r5                 ; r16 = window L2
        or      r11, r16, #PTE_V
        ldi     r10, #(X86_WINDOW_L1IX * 8)
        add     r10, r10, r15
        st.64   [r10], r11              ; L1[window] = L2 | V

        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_GMAP_CTL)
        ldi     r11, #2
        st.32   [r10], r11              ; CLEAR the card's page list

        ldi     r17, #0                 ; guest page index
xgs_page:
        ldi     r10, #0x0A
        cmp     r17, r10
        blt     xgs_alloc
        ldi     r10, #0x0C
        cmp     r17, r10
        blt     xgs_vram                ; 0x0A–0x0B: CGA VRAM
        ldi     r10, #0x0C
        cmp     r17, r10
        beq     xgs_vgarom              ; 0x0C: the VGA card's option ROM
        ldi     r10, #0x0F
        cmp     r17, r10
        beq     xgs_rom                 ; 0x0F: the guest's ROM page
        ldi     r10, #0x10
        cmp     r17, r10
        blt     xgs_unmapped            ; 0x0C–0x0F: ROM space, left empty
xgs_alloc:
        call    page_alloc
        cmp     r5, r0
        bne     xgs_alloc_ok
        ldi     r10, #X86_GUEST_PAGES
        cmp     r17, r10
        bge     xgs_pages_done          ; extended memory: as much as there is
        bra     xgs_fail
xgs_alloc_ok:
        mov     r18, r5
        bra     xgs_map
;  Guest ROM page (F0000h-FFFFFh): an allocated page, zeroed, with what
;  programs look for in an AT BIOS: the reset vector at FFFF0h (mov al,FEh /
;  out 64h,al / hlt: a keyboard-controller reset, which the card reports as
;  RESET_REQ so the BIOS warm-boots), the BIOS date at FFFF5h and model byte
;  FCh (AT) at FFFFEh.  JMP FFFF:0000 reboots; CheckIt no longer says "XT".
xgs_rom:
        call    page_alloc
        cmp     r5, r0
        beq     xgs_fail
        mov     r18, r5
        ldiu    r10, #0xFFF0
        add     r10, r10, r18
        ldi     r11, #0xB0
        st.8    [r10], r11              ; mov al, FEh
        ldi     r11, #0xFE
        st.8    [r10 + 1], r11
        ldi     r11, #0xE6
        st.8    [r10 + 2], r11          ; out 64h, al
        ldi     r11, #0x64
        st.8    [r10 + 3], r11
        ldi     r11, #0xF4
        st.8    [r10 + 4], r11          ; hlt
        ldiu    r11, #REL_DATE          ; "MM/DD/YY" at FFFF5h
        ldi     r12, #0
xgs_rom_date:
        ld.8    r5, [r11]
        st.8    [r10 + 5], r5
        add     r10, r10, #1
        add     r11, r11, #1
        add     r12, r12, #1
        ldi     r5, #8
        cmp     r12, r5
        blt     xgs_rom_date
        ldiu    r10, #0xFFFE
        add     r10, r10, r18
        ldi     r11, #0xFC              ; model: AT
        st.8    [r10], r11
        ; INT 15h AH=C0h system configuration table at F000:E6F5 (IBM
        ; location): length 8, model FCh, submodel 01h, BIOS revision 0,
        ; feature 1 = 70h (second 8259, RTC, INT 09h calls INT 15h AH=4Fh),
        ; features 2-5 = 0
        ldiu    r10, #0xE6F5
        add     r10, r10, r18
        ldi     r11, #8
        st.8    [r10], r11
        st.8    [r10 + 1], r0
        ldi     r11, #0xFC
        st.8    [r10 + 2], r11
        ldi     r11, #0x01
        st.8    [r10 + 3], r11
        st.8    [r10 + 4], r0
        ldi     r11, #0x70
        st.8    [r10 + 5], r11
        st.8    [r10 + 6], r0
        st.8    [r10 + 7], r0
        st.8    [r10 + 8], r0
        st.8    [r10 + 9], r0
        bra     xgs_map

xgs_vram:
        ; The VGA card's memory (card value GPAGE_VGA): the card maps its
        ; linear window — B8000h/B0000h in text and CGA modes, A0000h in mode
        ; 13h — and serves everything else (the planar modes) as MMIO, with
        ; the VGA's write modes and latches.  The BIOS window maps the CPU
        ; view (VGA-WIN, the same physical address).
        shl     r18, r17, #16
        or      r11, r18, #PTE_RW
        shl     r10, r17, #3
        add     r10, r10, r16
        st.64   [r10], r11              ; window PTE -> VGA CPU-view page
        ldiu    r18, #0xFFFFFE
        ldiuh   r18, #0x0000FF          ; 0xFFFF_FFFE = GPAGE_VGA
        bra     xgs_record
xgs_vgarom:
        ; C0000h: the VGA BIOS (option ROM, a writable shadow of it as on a
        ; PC with shadow RAM), if the card has one; the guest runs its init
        ; before the boot sector (x86_ibm_ctx_init).  Else unmapped.
        add     r10, r14, #VGA_EXT_CTL
        ld.8    r11, [r10]
        and     r11, r11, #1
        cmp     r11, r0
        beq     xgs_unmapped
        ldiu    r10, #CFG_RAM           ; Setup: VGA BIOS disabled
        ld.8    r11, [r10 + CFG_FLAGS]
        and     r11, r11, #CFG_FLAG_VGABIOS
        cmp     r11, r0
        beq     xgs_unmapped
        ldiu    r18, #0xF80000          ; VGA_ROM aperture
        or      r11, r18, #PTE_MMIO
        shl     r10, r17, #3
        add     r10, r10, r16
        st.64   [r10], r11              ; window PTE -> ROM shadow (uncached)
        ldiu    r18, #0xFFFFFD
        ldiuh   r18, #0x0000FF          ; 0xFFFF_FFFD = GPAGE_VGAROM
        bra     xgs_record
xgs_map:
        ; window PTE: L2w[i] = PA | V R W
        or      r11, r18, #PTE_RW
        shl     r10, r17, #3
        add     r10, r10, r16
        st.64   [r10], r11
        bra     xgs_record
xgs_unmapped:
        ldiu    r18, #0xFFFFFF
        ldiuh   r18, #0x0000FF          ; 0xFFFF_FFFF = unmapped
xgs_record:
        shl     r10, r17, #2
        ldiu    r11, #X86_GPAGES
        ldi     r12, #X86_GUEST_PAGES
        cmp     r17, r12
        blt     xgs_rec_low
        ldiu    r11, #(X86_GPAGES_EXT - X86_GUEST_PAGES * 4)   ; pages 11h+: second table
xgs_rec_low:
        add     r10, r10, r11
        st.32   [r10], r18
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_GPAGE_IDX)
        st.32   [r10], r17
        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_GPAGE_PA)
        st.32   [r10], r18
        add     r17, r17, #1
        call    cfg_guest_pages         ; r5 = pages the CMOS memory setting allows
        cmp     r17, r5
        blt     xgs_page
xgs_pages_done:
        ldiu    r10, #X86_NPAGES
        st.16   [r10], r17              ; pages set up (INT 15h AH=88h: (n-17) * 64 KiB)

        ldiu    r10, #(X86ACCEL_BASE + X86ACCEL_GMAP_CTL)
        ldi     r11, #1
        st.32   [r10], r11              ; page-list mode on
        tlbi    r0                      ; new window mappings
        ldiu    r10, #X86_GUEST_READY
        ldi     r11, #1
        st.8    [r10], r11

xgs_bda:
        call    cmos_mem_size           ; AT memory-size bytes for the guest
        ; guest BDA = BIOS BDA (0x400–0x4FF), memory size 636 KiB
        ldiu    r10, #BDA_BASE
        ldiu    r11, #BDA_BASE
        ldiuh   r11, #X86_WINDOW_HI     ; r11 = X86_WINDOW + 0x400
        ldi     r12, #256
        add     r12, r12, r10
xgs_bda_copy:
        ld.64   r5, [r10]
        st.64   [r11], r5
        add     r10, r10, #8
        add     r11, r11, #8
        cmp     r10, r12
        blt     xgs_bda_copy
        ldiu    r10, #BDA_MEM_SZ_KB
        ldiuh   r10, #X86_WINDOW_HI
        ldi     r11, #X86_GUEST_MEM_KB
        st.16   [r10], r11
        ; COM1 = 3F8h, one serial port in the equipment word (bits 11:9): the
        ; x86 card's own UART with the serial mouse (x86accel.md §14) — the
        ; host's COM ports are not passed to the guest.
        ldiu    r10, #BDA_BASE
        ldiuh   r10, #X86_WINDOW_HI
        ldiu    r11, #0x3F8
        st.16   [r10], r11              ; 0040:0000 COM1 base
        ldiu    r10, #BDA_EQUIP_FLAGS
        ldiuh   r10, #X86_WINDOW_HI
        ld.16   r11, [r10]
        ldiu    r12, #0xF1FF
        and     r11, r11, r12
        ldiu    r12, #0x0200
        or      r11, r11, r12
        st.16   [r10], r11
        ldi     r5, #0
        bra     xgs_done
xgs_fail:
        ldi     r5, #1
xgs_done:
        pop     r18
        pop     r17
        pop     r16
        pop     r15
        pop     r1
        ret

;----------------------------------------------------------------------------;
; x86_guest_load_boot — copy the 512-byte boot sector at MBR_PHYS into the guest
;----------------------------------------------------------------------------;
; Page-list mode only (X86_GUEST_READY): guest 0x7C00 = X86_WINDOW + 0x7C00.
; Legacy mode needs nothing (the card copies Saffron RAM from address 0).
; Clobbers: r10–r12
;----------------------------------------------------------------------------;
x86_guest_load_boot:
        push    r1
        ldiu    r10, #X86_GUEST_READY
        ld.8    r11, [r10]
        cmp     r11, r0
        beq     xglb_done
        ldiu    r10, #MBR_PHYS
        ldiu    r11, #MBR_PHYS
        ldiuh   r11, #X86_WINDOW_HI
        call    fdc_copy_sector
xglb_done:
        pop     r1
        ret
