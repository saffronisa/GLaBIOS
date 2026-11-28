;----------------------------------------------------------------------------;
; paging.asm — physical page allocator and MMU setup (docs/memory-map.md,
; "BIOS Virtual Address Space"; page-table format: docs/isa.md §5.4).
;
; Pages are 64 KiB.  The allocator manages RAM below the MMIO window
; (0x00F0_0000), one byte per page at PG_MAP (0 = free, 1 = in use).
; Reserved forever: page 0 (BIOS scratch/BDA/stack), 0x0A–0x10 (video
; aperture, option-ROM space, BIOS ROM up to 0x10FFFF).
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

        ; free pages 0x01–0x09 (conventional RAM above the BIOS scratch page)
        ldi     r12, #0x01
pgi_free_low:
        ldiu    r10, #PG_MAP
        add     r10, r10, r12
        st.8    [r10], r0
        add     r12, r12, #1
        ldi     r10, #0x0A
        cmp     r12, r10
        blt     pgi_free_low

        ; free pages 0x11 .. npages-1 (expansion RAM above the BIOS ROM)
        ldi     r12, #0x11
pgi_free_high:
        cmp     r12, r11
        bge     pgi_done
        ldiu    r10, #PG_MAP
        add     r10, r10, r12
        st.8    [r10], r0
        add     r12, r12, #1
        bra     pgi_free_high
pgi_done:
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
        ; zero it: 8192 × 8 bytes
        mov     r10, r5
        ldiu    r11, #PG_SIZE
        add     r11, r11, r5            ; end
pga_zero:
        st.64   [r10], r0
        add     r10, r10, #8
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

        ; L2[i] = (i << 16) | flags for i = 0 .. 0xFF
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
        ldi     r5, #0x100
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
