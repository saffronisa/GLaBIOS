;----------------------------------------------------------------------------;
; GLaBIOS (General Libraries and Basic Input Output System)
; Saffron Edition
;
; A scratch-built, open-source Saffron ISA PC/clone BIOS.
; Translated from the original 8088 GLaBIOS for the Saffron 2026.6.1 ISA and
; Yardland emulator.
;
; Copyright (c) 2022-2026, 640KB and contributors
;
;----------------------------------------------------------------------------;
;
; This program is free software: you can redistribute it and/or modify it
; under the terms of the GNU General Public License as published by the Free
; Software Foundation, either version 3 of the License, or (at your option)
; any later version.
;
; This program is distributed in the hope that it will be useful, but WITHOUT
; ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
; FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
; more details.
;
; You should have received a copy of the GNU General Public License along with
; this program.  If not, see <https://www.gnu.org/licenses/>.
;
;----------------------------------------------------------------------------;
; References, Credits and Inspiration:
;
;  https://stanislavs.org/helppc/
;  http://www.minuszerodegrees.net/
;  https://www.felixcloutier.com/x86/
;
;  "Programmer's Guide to the IBM(R) PC", Peter Norton
;  "System BIOS for IBM(R) PC/XT(TM)/AT(R) Computers and Compatibles",
;       Phoenix Technologies Ltd.
;  "Programmer's Guide to PC Video Systems", Second Edition, Wilton
;
;  @Raffzahn, Contributor and Meckerhut.
;
;  "Every byte is sacred, every byte is great,
;  when a byte is wasted, God gets quite irate..."
;  - David W. Plummer
;----------------------------------------------------------------------------;
; Build: make
; Run:   yardland --rom type=firmware,file=GLaBIOS/bios.bin,addr=0xf0000
;----------------------------------------------------------------------------;
; POST Error Beep messages:
;
; Short  Long
;       2       1       CPU register test failure
;       3       1       CPU instruction test failed
;       1       3       Base RAM (0-640KB) read/write error
;       2       2       System BIOS ROM checksum error
;       3       2       IRQ controller test failed
;       4       2       DMA register test failed
;       3       3       Error loading video adapter ROM
;
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; Build Target Architecture
;----------------------------------------------------------------------------;
ARCH_SAFFRON            equ     'S'     ; Saffron ISA 2026.6.1 / Yardland

;----------------------------------------------------------------------------;
; CPU Instruction Set Target (single target for Saffron)
;----------------------------------------------------------------------------;
CPU_SAFFRON             equ     'S'

;----------------------------------------------------------------------------;
; BIOS Product Info  (vasm oldstyle does not support string equ — strings are
; embedded inline in db directives below; these are documentation only)
;   VER_NAME  = "GLaBIOS"
;   VER_NUM   = "0.4.3"     ; upstream GLaBIOS release this edition forked from
;   SAFFRON   = "2026.12.0" ; Saffron Edition version (CalVer YYYY.M.MINOR)
;   VER_DATE  = "04/10/26"     ; MM/DD/YY
;   COPY_YEAR = "2022-26"
;----------------------------------------------------------------------------;

;----------------------------------------------------------------------------;
; Build options
;----------------------------------------------------------------------------;
ARCH_TYPE               equ     ARCH_SAFFRON
BASIC_ROM               equ     1       ; ROM BASIC enabled (INT 18h)
POST_BEEP               equ     1       ; beep after POST
FDC_ENABLE              equ     1       ; FDC 8272A via platform device
POST_HD_COUNT           equ     1       ; probe and report ATA drives
POST_FD_COUNT           equ     1       ; probe floppy drive A:
KB_HLT_WAIT             equ     0       ; HLT during keyboard poll wait

;----------------------------------------------------------------------------;
; PC Text Colors (IBM CGA attribute byte low nibble)
;----------------------------------------------------------------------------;
BLACK           equ     0
DARKBLUE        equ     1
DARKGREEN       equ     2
CYAN            equ     3
DARKRED         equ     4
DARKMAGENTA     equ     5
BROWN           equ     6
GRAY            equ     7
DARKGRAY        equ     8
BLUE            equ     9
GREEN           equ     10
LIGHTCYAN       equ     11
RED             equ     12
MAGENTA         equ     13
YELLOW          equ     14
WHITE           equ     15

;----------------------------------------------------------------------------;
; POST screen column layout
;----------------------------------------------------------------------------;
POST_TAB_COL    equ     32      ; horizontal tab width for second column
POST_COL_LBL_W  equ     7       ; column label width
POST_COL_PAD    equ     4       ; padding space between cols
POST_COL_W      equ     POST_COL_LBL_W-1
POST_COL_VT     equ     POST_COL_LBL_W+2        ; label + " [ "

;----------------------------------------------------------------------------;
; CP-437 Control and Box-Drawing Characters
;----------------------------------------------------------------------------;
CR              equ     0x0D    ; carriage return
LF              equ     0x0A    ; line feed
BS              equ     0x08    ; backspace
TAB             equ     0x09    ; tab
BELL            equ     0x07    ; BEL
HEART           equ     0x03    ; ♥ faithful companion
VL              equ     0xB3    ; │ vertical line
HL              equ     0xC4    ; ─ horizontal line
BOX_TL          equ     0xC9    ; ╔
BOX_TR          equ     0xBB    ; ╗
BOX_BL          equ     0xC8    ; ╚
BOX_BR          equ     0xBC    ; ╝
BOX_H           equ     0xCD    ; ═
BOX_V           equ     0xBA    ; ║
BOX_LT          equ     0xCC    ; ╠
BOX_RT          equ     0xB9    ; ╣
HALF            equ     0xAB    ; ½
QUARTER         equ     0xAC    ; ¼
BULL            equ     0xF9    ; ·
DOT             equ     0xFA    ; ·
SQUARE          equ     0xFE    ; ■

;----------------------------------------------------------------------------;
; POST display color attributes (CGA attribute byte format)
;----------------------------------------------------------------------------;
ATTR_BANNER     equ     0x07        ; white on black
ATTR_TXT        equ     0x07        ; white on black
ATTR_VAL1       equ     0x07        ; white on black
ATTR_VAL2       equ     0x07        ; white on black
ATTR_ERR        equ     0x0C        ; bright red — errors and halt messages
ATTR_SEL        equ     0x70        ; black on white — boot menu selection bar

;----------------------------------------------------------------------------;
; PS/2 scancode constants for yes/no prompts
;----------------------------------------------------------------------------;
PS2_KEY_Y       equ     0x15        ; 'Y' key make code (Set 1)
PS2_KEY_N       equ     0x31        ; 'N' key make code (Set 1)
PS2_KEY_ENTER   equ     0x1C        ; Enter
PS2_KEY_ESC     equ     0x01        ; Escape
PS2_KEY_UP      equ     0x48        ; ↑ up arrow
PS2_KEY_DOWN    equ     0x50        ; ↓ down arrow
COL2_OFF        equ     64          ; column 2 X offset for dual-column POST layout


;----------------------------------------------------------------------------;
; Beep tone PIT divisors (1193182 / freq)
;----------------------------------------------------------------------------;
BEEP_C4         equ     4561    ; Middle C4  (261.6 Hz)
BEEP_A4         equ     2712    ; A4          (440.0 Hz)
BEEP_C5         equ     2280    ; C5          (523.3 Hz)
BEEP_E5         equ     1810    ; E5          (659.3 Hz)
BEEP_A5         equ     1356    ; A5          (880.0 Hz)
BEEP_DEFAULT    equ     BEEP_A5
BEEP_ERR_HIGH   equ     1708    ; F5
BEEP_ERR_LOW    equ     2280    ; C5

;----------------------------------------------------------------------------;
; Saffron PLATFORM_BASE (r14 = 0x00F00000)
;----------------------------------------------------------------------------;
PLATFORM_BASE   equ     0x00F00000

;----------------------------------------------------------------------------;
; MMIO offsets from PLATFORM_BASE (r14)
; These replace the x86 ISA I/O port addresses from the original
;----------------------------------------------------------------------------;

; CGA 6845 CRTC (same offsets as IBM CGA card)
CGA_IDX         equ     0x3D4   ; CRTC address register
CGA_DATA        equ     0x3D5   ; CRTC data register
CGA_CTRL        equ     0x3D8   ; CGA mode control register
CGA_COLOR       equ     0x3D9   ; CGA color select register
CGA_STAT        equ     0x3DA   ; CGA status register (R)

; PS/2 keyboard (i8042 compatible)
PS2_DATA        equ     0x60    ; output buffer (read scancode)
PS2_STAT        equ     0x64    ; status: bit0=OBF (data ready), bit1=IBF

; 8253/8254 PIT (programmable interval timer)
PIT_CH0         equ     0x40    ; channel 0 (system timer ~18.2 Hz)
PIT_CH1         equ     0x41    ; channel 1 (DRAM refresh)
PIT_CH2         equ     0x42    ; channel 2 (speaker tone)
PIT_CTL         equ     0x43    ; control word
PIT_CH0_SQW     equ     0x36    ; ch0: rw=lo/hi, mode 3, binary
PIT_CH2_SQW     equ     0xB6    ; ch2: rw=lo/hi, mode 3, binary

; PC Speaker via system port B
SPK_PORT_B      equ     0x61    ; bit0=PIT gate, bit1=speaker enable

; RTC (MC146818A compatible) — for bios_delay_ticks
RTC_ADDR        equ     0x70    ; CMOS address + NMI mask
RTC_DATA        equ     0x71    ; CMOS data

; UART COM1 — IBM 8250/16550 compatible at PLATFORM_BASE+0x3F8
UART_DATA       equ     0x3F8   ; RBR (read) / THR (write) — data register
UART_IER        equ     0x3F9   ; interrupt enable
UART_LSR        equ     0x3FD   ; line status register
UART_STAT       equ     0x3FD   ; alias for LSR (used by bios_ser_* routines)
UART_TDR_EMPTY  equ     0x20    ; LSR bit 5: Transmit Holding Register Empty
UART_RDR_FULL   equ     0x01    ; LSR bit 0: Data Ready (receive buffer full)

;----------------------------------------------------------------------------;
; 8259A PIC — sole IRQ routing mechanism (no native IRQC).
; Ports are PLATFORM_BASE offsets (matching IBM x86 port numbers directly).
;----------------------------------------------------------------------------;
PIC_MASTER_CMD  equ     0x20    ; master PIC command port (ICW/OCW2)
PIC_MASTER_DATA equ     0x21    ; master PIC data port (ICW2–4 / OCW1 mask)
PIC_SLAVE_CMD   equ     0xA0    ; slave PIC command port
PIC_SLAVE_DATA  equ     0xA1    ; slave PIC data port
PIC_EOI         equ     0x20    ; non-specific end-of-interrupt command
PIC_ICW1_INIT   equ     0x11    ; ICW1: cascade, edge-triggered, ICW4 needed
PIC_MASTER_BASE equ     0x20    ; ICW2: master IRQ0 → vector 0x20
PIC_SLAVE_BASE  equ     0x28    ; ICW2: slave  IRQ8 → vector 0x28
PIC_ICW4_8086   equ     0x01    ; ICW4: 8086/8088 mode

;----------------------------------------------------------------------------;
;----------------------------------------------------------------------------;
; FDC 8272A — NEC µPD765A compatible, PLATFORM_BASE offsets
; IRQ 6, DMA channel 2.  Matches fdc_8272a.hpp port layout.
;----------------------------------------------------------------------------;
FDC_SRA         equ     0x3F0   ; Status Register A (r)
FDC_SRB         equ     0x3F1   ; Status Register B (r)
FDC_DOR         equ     0x3F2   ; Digital Output Register (w): motor/drive/reset
FDC_MSR         equ     0x3F4   ; Main Status Register (r)
FDC_DATA        equ     0x3F5   ; Data FIFO (r/w): command/parameter/result bytes
FDC_DIR         equ     0x3F7   ; Digital Input Register (r) / CCR (w)

; MSR bits
FDC_MSR_RQM    equ     0x80    ; data register ready for transfer
FDC_MSR_DIO    equ     0x40    ; 1=FDC→CPU (result), 0=CPU→FDC (command)
FDC_MSR_CB     equ     0x10    ; FDC busy (command in progress)

; DOR bits
FDC_DOR_RESET  equ     0x00    ; assert reset (hold low)
FDC_DOR_NRESET equ     0x0C    ; release reset + DMA enable (bit2=1, bit3=1)
FDC_DOR_MOTORA equ     0x10    ; motor A on
FDC_DOR_MOTORB equ     0x20    ; motor B on

; FDC command bytes
FDC_CMD_SPECIFY     equ     0x03    ; SPECIFY (timing parameters)
FDC_CMD_SENSE_DRV   equ     0x04    ; SENSE DRIVE STATUS
FDC_CMD_WRITE       equ     0xC5    ; WRITE DATA (MFM, multi-track)
FDC_CMD_READ        equ     0xE6    ; READ DATA (MFM, skip, multi-track)
FDC_CMD_RECAL       equ     0x07    ; RECALIBRATE (seek to track 0)
FDC_CMD_SENSE_INT   equ     0x08    ; SENSE INTERRUPT STATUS
FDC_CMD_SEEK        equ     0x0F    ; SEEK

; Geometry for 1.44 MB (80 tracks × 2 heads × 18 spt)
FDC_GEOM_TRACKS equ     80      ; cylinders 0–79
FDC_GEOM_HEADS  equ     2       ; heads 0–1
FDC_GEOM_SPT    equ     18      ; sectors per track 1–18
FDC_GEOM_N      equ     2       ; sector size code (2 = 512 bytes)
FDC_GEOM_GPL    equ     0x1B    ; gap length for 1.44 MB reads
FDC_GEOM_DTL    equ     0xFF    ; data length (ignored when N>0)

; BDA: GLaBIOS private byte — set to 1 by IRQ 6 handler on FDC command done
BDA_FDC_IRQ_FLAG equ   BDA_BASE + 0x7E   ; free byte in GLaBIOS extended BDA

;----------------------------------------------------------------------------;
; 8237A DMA controller — channel 2 (FDC), PLATFORM_BASE offsets
;----------------------------------------------------------------------------;
DMA2_ADDR       equ     0x04    ; channel 2 base address (w: lo then hi, 16-bit)
DMA2_COUNT      equ     0x05    ; channel 2 count - 1   (w: lo then hi, 16-bit)
DMA2_PAGE       equ     0x81    ; channel 2 page register (bits 23:16)
DMA_FLIP_FLOP   equ     0x0C    ; clear byte flip-flop (write any value)
DMA2_MODE_READ  equ     0x46    ; mode: ch2, single, read (FDC→RAM), no auto-init
DMA2_MODE_WRITE equ     0x4A    ; mode: ch2, single, write (RAM→FDC)
DMA2_MASK_PORT  equ     0x0A    ; single-channel mask register
DMA2_UNMASK     equ     0x02    ; unmask channel 2 (bit2=0, bits1:0=10)
DMA2_MASK       equ     0x06    ; mask channel 2   (bit2=1, bits1:0=10)

;----------------------------------------------------------------------------;
; ATA/IDE storage controller — IBM-compatible primary channel
; Replaces old AtaMmioDevice (was at 0x00F05000 with 64-bit DMA registers).
; New AtaIdeDevice uses byte-at-a-time PIO at PLATFORM_BASE offsets.
; IRQ line 14 (primary ATA); suppress with nIEN during PIO transfers.
;----------------------------------------------------------------------------;
IDE_DATA        equ     0x1F0   ; data register: byte stream, ld.64/st.64 move 8 bytes
IDE_ERR         equ     0x1F1   ; error register (read) / features (write)
IDE_COUNT       equ     0x1F2   ; sector count (0 = 256)
IDE_LBA0        equ     0x1F3   ; LBA bits [7:0]
IDE_LBA1        equ     0x1F4   ; LBA bits [15:8]
IDE_LBA2        equ     0x1F5   ; LBA bits [23:16]
IDE_DRVHD       equ     0x1F6   ; drive/head: 0xE0|(slave<<4)|LBA[27:24]
IDE_STATUS      equ     0x1F7   ; status (r): bit7=BSY bit6=DRDY bit3=DRQ bit0=ERR
IDE_CMD         equ     0x1F7   ; command register (w)
IDE_DEVCTL      equ     0x3F6   ; device control (w): bit2=SRST bit1=nIEN

IDE_BSY         equ     0x80    ; status: busy
IDE_DRDY        equ     0x40    ; status: drive ready
IDE_DRQ         equ     0x08    ; status: data request
IDE_ERR_BIT     equ     0x01    ; status: error

IDE_CMD_READ    equ     0x20    ; READ SECTORS (LBA28)
IDE_CMD_WRITE   equ     0x30    ; WRITE SECTORS (LBA28)
IDE_CMD_VERIFY  equ     0x40    ; READ VERIFY SECTORS (LBA28, no data)
IDE_CMD_IDENT   equ     0xEC    ; IDENTIFY DEVICE

IDE_DRVHD_BASE  equ     0xE0    ; Drive/Head base: LBA mode + always-1 bits
IDE_SLAVE_BIT   equ     0x10    ; Drive/Head bit 4 = slave

;----------------------------------------------------------------------------;
; x86 Acceleration Card (USER_DEV aperture)
;----------------------------------------------------------------------------;
X86ACCEL_BASE   equ     0x00FF0000  ; MMIO register bank base

X86ACCEL_CTL    equ     0x00        ; W: bit0=RUN bit1=RESET bit2=CONTINUE
X86ACCEL_STATUS equ     0x04        ; R: bit0=RUNNING bit1=HALTED bit2-5=FAULT_* bit6=INT_PENDING
X86ACCEL_FVEC   equ     0x08        ; R: intercepted INT vector number (during INT_PENDING)
X86ACCEL_FPORT  equ     0x0C        ; R: FAULT_IO port number

; CTL bit masks
X86ACCEL_CTL_RUN      equ   0x01    ; start guest execution
X86ACCEL_CTL_RESET    equ   0x02    ; hard-reset card
X86ACCEL_CTL_CONTINUE equ   0x04    ; resume guest after INT_PENDING

; STATUS bit masks
X86ACCEL_ST_RUNNING   equ   0x01
X86ACCEL_ST_HALTED    equ   0x02
X86ACCEL_ST_FAULT     equ   0x3C    ; any fault bit (bits 2-5)
X86ACCEL_ST_INT       equ   0x40    ; INT_PENDING: guest paused at software INT
X86ACCEL_ST_DONE      equ   0x3E    ; HALTED or any fault (poll mask)
X86ACCEL_ST_RESET     equ   0x80    ; RESET_REQ: the guest asked for a machine reset

; X86GuestCtx: 64-byte struct in RAM at X86CTX_ADDR
X86CTX_ADDR     equ     0x00004000  ; flat RAM addr (clear of BAS/stack/MBR)
CTX_EAX         equ     0x00
CTX_ECX         equ     0x04
CTX_EDX         equ     0x08
CTX_EBX         equ     0x0C
CTX_ESP         equ     0x10
CTX_EBP         equ     0x14
CTX_ESI         equ     0x18
CTX_EDI         equ     0x1C
CTX_EIP         equ     0x20
CTX_EFLAGS      equ     0x24
CTX_CS_BASE     equ     0x28
CTX_DS_BASE     equ     0x2C
CTX_ES_BASE     equ     0x30
CTX_SS_BASE     equ     0x34
CTX_FS_BASE     equ     0x38
CTX_GS_BASE     equ     0x3C
CTX_SIZE        equ     0x40        ; 64 bytes total

MBR_PHYS        equ     0x00007C00  ; standard MBR/bootsector load address

;----------------------------------------------------------------------------;
; MMU register block
;----------------------------------------------------------------------------;
MMU_BASE        equ     0x00F01000
MMU_CTRL_OFF    equ     0x00        ; bit0 = enable translation
MMU_ASID_OFF    equ     0x08
MMU_PTBASE_OFF  equ     0x10        ; L1 page-table PA (docs/isa.md �5.4)

;----------------------------------------------------------------------------;
; Page allocator / page tables (paging.asm, docs/memory-map.md)
;----------------------------------------------------------------------------;
PG_SIZE         equ     0x10000     ; 64 KiB pages
PG_MAX_PAGES    equ     0xF0        ; RAM below the MMIO window (0x00F0_0000)
MMU_L1_PA       equ     0x000040F0  ; u64: L1 table PA (0 = MMU off)
PG_NPAGES       equ     0x000040F8  ; u16: pages of RAM managed
PG_MAP          equ     0x00004100  ; PG_MAX_PAGES bytes: 0 free, 1 in use
X86_GPAGES      equ     0x00004200  ; 17 x u32: Saffron PA backing each x86 guest page
X86_GUEST_READY equ     0x00004248  ; u8: 1 once the guest page list is set up
ATA_HD_MAP      equ     0x00004250  ; 2 x u8: IDE slot of BIOS disk 80h / 81h (POST)
ATA_CD_SLOT     equ     0x00004252  ; u8: IDE slot of the ATAPI CD-ROM, FFh = none
KB_BDA_BASE     equ     0x00004258  ; u64: base added to the BDA keyboard ring (0, or the x86 guest's window)
FDC_BOUNCE      equ     0x00004600  ; 512 B physical DMA bounce buffer (floppy)
X86_WINDOW_HI   equ     0x001000    ; X86_WINDOW = 0x10_0000_0000 (bits 47:24, for ldiuh)
X86_WINDOW_L1IX equ     0x80        ; L1 index of X86_WINDOW (VA >> 29)
X86_GUEST_PAGES equ     17          ; guest 0x00000-0x10FFFF (first MiB + HMA)
X86_GUEST_PAGES_MAX equ 0xE0        ; with extended memory: up to 14 MiB of guest RAM (CMOS setting)
X86_GPAGES_EXT  equ     0x00004800  ; (MAX-17) x u32: Saffron PA of guest pages 11h and up
X86_NPAGES      equ     0x00004260  ; u16: guest pages set up (17 + extended); ext KB = (n-17)*64
X86_GUEST_MEM_KB equ    636         ; guest BDA memory size (INT 12h)
X86ACCEL_GPAGE_IDX equ  0x50        ; x86accel page-list registers (x86accel.md 13)
X86ACCEL_GPAGE_PA  equ  0x54
X86ACCEL_GMAP_CTL  equ  0x58
X86ACCEL_IRQ_RAISE equ  0x5C        ; W: bit n raises guest ISA IRQ n (docs/x86accel.md �14)
X86ACCEL_KBD_DATA  equ  0x60        ; W: keyboard byte for the guest: IRQ1 + port 60h (x86accel.md s.14)
X86ACCEL_IRQ_EOI   equ  0x68        ; W: bit 8 = the guest waits for a key (INT 16h, empty buffer)
X86ACCEL_CFG_CPU   equ  0x6C        ; RW: bits 0-3 CPU profile, bits 8-15 CPUID max-leaf limit (x86accel.md s.15)
X86ACCEL_CFG_FEAT  equ  0x70        ; RW: guest devices (bit 0 COM1 mouse, 1 CMOS, 2 IDE, 3 PIT IRQ0)
X86ACCEL_CFG_INFO  equ  0x74        ; R: bit 0 KVM usable, bits 8-15 revision, bits 16-31 guest pages
X86ACCEL_CFG_SPEED equ  0x78        ; RW: vCPU duty cycle in percent, 0 = uncapped (revision 3+)

;----------------------------------------------------------------------------;
; Firmware settings (cmos.asm, setup.asm; docs/bios.md "CMOS settings")
; CMOS 40h-4Fh, mirrored in RAM at CFG_RAM; Yardland keeps CMOS in an NVRAM file.
;----------------------------------------------------------------------------;
CMOS_CFG_BASE   equ     0x40
CMOS_SIG_VAL    equ     0x5A
CFG_SIG         equ     0x0         ; offsets in the block / CFG_RAM
CFG_CPU         equ     0x1         ; x86 CPU profile: 0 host, 1 Pentium II, 2 Pentium MMX, 3 486DX4
CFG_CPUID_LIM   equ     0x2         ; CPUID max-leaf limit: 0 off, 1-3
CFG_FEAT        equ     0x3         ; x86 card devices (X86ACCEL_CFG_FEAT bits)
CFG_MEM_MB      equ     0x4         ; x86 guest memory in MiB, 0 = all available
CFG_FLAGS       equ     0x5         ; bit 0: run the VGA BIOS for x86 guests
CFG_BOOT_PREF   equ     0x6         ; boot menu default: 0 first found, 1 floppy, 2 hard disk, 3 ROM BASIC
CFG_BOOT_WAIT   equ     0x7         ; boot menu auto-boot seconds, 0 = wait for a key
CFG_SPEED       equ     0x8         ; x86 CPU speed cap: vCPU duty cycle in percent, 0 = full speed
CFG_CSUM        equ     0xF         ; block sums to 0
CFG_CPU_COUNT   equ     4
CFG_FEAT_DEFAULT equ    0x0F
CFG_FLAG_VGABIOS equ    0x01
CFG_RAM         equ     0x00005000  ; 16 B: settings in use
CFG_EDIT        equ     0x00005010  ; 16 B: Setup's working copy
CARD_INFO       equ     0x00005020  ; u32: x86 card CFG_INFO, 0 = no configurable card
; PS/2 mouse (ps2.asm)
MS_IDX          equ     0x00005040  ; u8: byte of the packet expected next
MS_PKT          equ     0x00005041  ; 2 B: packet bytes 0-1
MS_ON           equ     0x00005043  ; u8: 1 while the BIOS uses the mouse
MS_BTN          equ     0x00005044  ; u8: buttons (bit 0 left, 1 right, 2 middle)
MS_EVT          equ     0x00005045  ; u8: set by every packet
MS_X            equ     0x00005048  ; u32: pointer x (0 .. MS_XMAX)
MS_Y            equ     0x0000504C  ; u32: pointer y (0 .. MS_YMAX)
MS_XMAX         equ     639
MS_YMAX         equ     479
; Setup (setup.asm)
SU_BASE         equ     0x00005060  ; Setup state (setup.asm SU_* offsets)
SU_SAVE         equ     0x00005200  ; 16x16 px under the pointer
VESA_FB         equ     0x01000000  ; Saffron VESA framebuffer (640x480x16 bpp in mode 40h)
VESA_STRIDE     equ     1280
VGA_FONT16      equ     0x00F60000  ; VGA plane 2: 8x16 font, 32 B per glyph
PTE_V           equ     0x01
PTE_RWX         equ     0x0F        ; V | R | W | X
PTE_RW          equ     0x07        ; V | R | W
PTE_MMIO        equ     0x27        ; V | R | W | NC

;----------------------------------------------------------------------------;
; VGA / Blitter — PLATFORM_BASE offsets
;----------------------------------------------------------------------------;
VGA_MODE_SEL    equ     0x3D0
VGA_DAC_WIDX    equ     0x3C8
VGA_DAC_DATA    equ     0x3C9
BLIT_SRC        equ     0x100
BLIT_DST        equ     0x108
BLIT_W          equ     0x110
BLIT_H          equ     0x118
BLIT_CMD        equ     0x120
BLIT_FILL       equ     0x130
VGA_MODE_CGA    equ     0x03
VGA_MODE_VESA   equ     0x40
; IBM VGA (yardland/src/devices/vga.hpp, docs/devices.md 4)
VGA_EXT_CTL     equ     0x3D1       ; Saffron: read bit 0 = option ROM present; write 1 = reload it
VGA_ATC         equ     0x3C0       ; attribute controller index/data
VGA_STAT1       equ     0x3DA       ; input status 1 (read resets the 3C0h flip-flop)
VGA_BOOT_STUB   equ     0x9F500     ; guest: runs the VGA BIOS's init, then the boot sector


;----------------------------------------------------------------------------;
; Exception / Interrupt vector table
;----------------------------------------------------------------------------;
VECTOR_TABLE    equ     0x00FFE000  ; 256-entry × 8-byte table
TRAP_FRAME      equ     0x00FFF000  ; extended trap frame
VEC_DIV_ZERO    equ     0
VEC_ILL_OPCODE  equ     1
VEC_PAGE_FAULT  equ     14
VEC_NMI         equ     255
; Hardware IRQ vectors (8259A): master=0x20-0x27, slave=0x28-0x2F
VEC_SYSCALL     equ     0x80        ; SYSCALL vector

;----------------------------------------------------------------------------;
; Option ROM scan parameters
;----------------------------------------------------------------------------;
OPTROM_START    equ     0x0C0000
OPTROM_END      equ     0x0F0000
OPTROM_STEP     equ     0x0800      ; 2 KB granularity
OPTROM_SIG0     equ     0x55
OPTROM_SIG1     equ     0xAA

;----------------------------------------------------------------------------;
; CGA VRAM layout
;----------------------------------------------------------------------------;
VRAM_BASE       equ     0xB8000
VRAM_CELLS      equ     2000        ; 80 × 25 cells
VRAM_ROW        equ     160         ; bytes per row (80 × 2)
VRAM_SIZE       equ     0x8000      ; 32 KB (pages 0–3 of CGA 80-col)
CGA_MEM_FLD     equ     0x2000      ; 8 KB per field

;----------------------------------------------------------------------------;
; BDA — BIOS Data Area (0x400–0x4FF)
; Flat absolute addresses replacing the x86 segmented BDA AT 40H
;----------------------------------------------------------------------------;
BDA_BASE        equ     0x00000400

; COM/LPT port addresses stored in BDA
BDA_COM1        equ     BDA_BASE + 0x00 ; COM1 base addr (word)
BDA_COM2        equ     BDA_BASE + 0x02
BDA_COM3        equ     BDA_BASE + 0x04
BDA_COM4        equ     BDA_BASE + 0x06
BDA_LPT1        equ     BDA_BASE + 0x08 ; LPT1 base addr (word)
BDA_LPT2        equ     BDA_BASE + 0x0A
BDA_LPT3        equ     BDA_BASE + 0x0C
; 0x0E: extended BIOS data area segment (unused on Saffron)
BDA_EQUIP_FLAGS equ     BDA_BASE + 0x10 ; equipment flags (word)
BDA_GB_FLAGS    equ     BDA_BASE + 0x12 ; GLaBIOS custom flags (word)
BDA_MEM_SZ_KB   equ     BDA_BASE + 0x13 ; memory size in KB (word)
; keyboard state
BDA_KB_FLAGS    equ     BDA_BASE + 0x17 ; KB flags 1+2 (word)
BDA_KB_FLAGS1   equ     BDA_BASE + 0x17 ; KB flags byte 1
BDA_KB_FLAGS2   equ     BDA_BASE + 0x18 ; KB flags byte 2
BDA_KB_ALT      equ     BDA_BASE + 0x19 ; alt-keypad entry byte
BDA_KB_BUF_HD   equ     BDA_BASE + 0x1A ; KB buffer head ptr (word)
BDA_KB_BUF_TL   equ     BDA_BASE + 0x1C ; KB buffer tail ptr (word)
BDA_KB_BUF      equ     BDA_BASE + 0x1E ; KB ring buffer (32 bytes, 16 words)
BDA_KB_BUF_END  equ     BDA_BASE + 0x3E ; end of KB buffer
; floppy
BDA_FD_CAL_ST   equ     BDA_BASE + 0x3E ; FD recalibration status
BDA_FD_MOTOR_ST equ     BDA_BASE + 0x3F ; FD motor status
BDA_FD_MOTOR_CT equ     BDA_BASE + 0x40 ; FD motor shutoff counter
BDA_FD_LAST_OP  equ     BDA_BASE + 0x41 ; last FD operation status
BDA_FDC_LAST_ST equ     BDA_BASE + 0x42 ; FDC command status (7 bytes)
; video
BDA_VID_MODE    equ     BDA_BASE + 0x49 ; current video mode
BDA_VID_COLS    equ     BDA_BASE + 0x4A ; screen columns (word)
BDA_VID_BUF_SZ  equ     BDA_BASE + 0x4C ; video regen buffer size (word)
BDA_VID_SEG     equ     BDA_BASE + 0x4E ; video regen buffer offset (word)
BDA_VID_CURS_POS equ    BDA_BASE + 0x50 ; cursor pos pages 0-7 (8 words)
BDA_VID_CURS_TYPE equ   BDA_BASE + 0x60 ; cursor scan lines (word)
BDA_VID_PAGE    equ     BDA_BASE + 0x62 ; active display page
BDA_VID_PORT    equ     BDA_BASE + 0x63 ; 6845 base port addr (word)
BDA_VID_MODE_REG equ    BDA_BASE + 0x65 ; CGA mode control register value
BDA_VID_COLOR   equ     BDA_BASE + 0x66 ; CGA color palette setting
; system
BDA_INT_LAST    equ     BDA_BASE + 0x6B ; last interrupt flag
BDA_TIMER       equ     BDA_BASE + 0x6C ; timer counter (dword)
BDA_MIDNIGHT    equ     BDA_BASE + 0x70 ; INT 1Ah midnight rollover flag (byte)
BDA_BIOS_BREAK  equ     BDA_BASE + 0x71 ; BIOS break flag
BDA_WARM_FLAG   equ     BDA_BASE + 0x72 ; warm boot flag (word; 1234h=warm)
; hard disk
BDA_HD_LAST_ST  equ     BDA_BASE + 0x74 ; last HD operation status
BDA_HD_COUNT    equ     BDA_BASE + 0x75 ; number of hard disks
BDA_HD_CTRL     equ     BDA_BASE + 0x76 ; HD control byte
; timeouts
BDA_LPT_TIME    equ     BDA_BASE + 0x78 ; LPT1-4 timeouts (4 bytes)
BDA_COM_TIME    equ     BDA_BASE + 0x7C ; COM1-4 timeouts (4 bytes)
BDA_KB_BUF_ST   equ     BDA_BASE + 0x80 ; KB buffer start ptr
BDA_KB_BUF_EN   equ     BDA_BASE + 0x82 ; KB buffer end ptr
; extended keyboard flags
BDA_EKB_FLAGS1  equ     BDA_BASE + 0x96 ; enhanced KB mode/type
BDA_EKB_FLAGS2  equ     BDA_BASE + 0x97 ; enhanced KB LED flags
; custom GLaBIOS fields
BDA_VID_MEM_SEG equ     BDA_BASE + 0xEA ; video mem segment (0xB800 CGA)

; Warm boot magic value
WARM_BOOT       equ     0x1234

; Default LPT/COM timeouts
LPT_TO          equ     20
COM_TO          equ     1

;----------------------------------------------------------------------------;
; BIOS/DOS Data Area (0x500–0x5FF)
; POST results scratch and BIOS service table
;----------------------------------------------------------------------------;
BDA_VID_ROW     equ     0x00000500  ; cursor row (byte 0–24)
BDA_VID_COL     equ     0x00000501  ; cursor col (byte 0–79)
BDA_VID_ATTR    equ     0x00000502  ; text attr (default GRAY)
POST_RAM_KB     equ     0x00000503  ; u16: conventional RAM KB
POST_HIRAM_MB   equ     0x00000505  ; u16: extended RAM MB
POST_MMU_OK     equ     0x00000507  ; u8:  1=MMU accessible
POST_FPU_OK     equ     0x00000508  ; u8:  1=FPU present
POST_ROM_CNT    equ     0x00000509  ; u8:  option ROMs found
POST_ATA_CNT    equ     0x0000050A  ; u8:  ATA drives found
BDA_TIMER_TICKS equ     0x0000050C  ; u32: IRQ0 tick count

;----------------------------------------------------------------------------;
; BIOS Service Table (23 × 8-byte function pointers at 0x510)
;----------------------------------------------------------------------------;
BIOS_SVCTBL          equ     0x00000510
BIOS_SVC_VID_PUTCHAR equ     0
BIOS_SVC_VID_PUTS    equ     1
BIOS_SVC_VID_CLS     equ     2
BIOS_SVC_VID_SETPOS  equ     3
BIOS_SVC_VID_GETPOS  equ     4
BIOS_SVC_VID_SCROLL  equ     5
BIOS_SVC_SER_PUTCHAR equ     6
BIOS_SVC_SER_PUTS    equ     7
BIOS_SVC_SER_GETCHAR equ     8
BIOS_SVC_SER_POLL    equ     9
BIOS_SVC_CON_PUTCHAR equ     10
BIOS_SVC_CON_GETCHAR equ     11
BIOS_SVC_PS2_GETKEY  equ     12
BIOS_SVC_PS2_POLL    equ     13
BIOS_SVC_VID_SETMODE equ     14
BIOS_SVC_VID_GETMODE equ     15
BIOS_SVC_BLIT_FILL   equ     16
BIOS_SVC_BLIT_COPY   equ     17
BIOS_SVC_DAC_SET     equ     18
BIOS_SVC_ATA_READ    equ     19
BIOS_SVC_ATA_WRITE   equ     20
BIOS_SVC_ATA_IDENT   equ     21
BIOS_SVC_ATA_STATUS  equ     22
BIOS_SVC_COUNT       equ     23

;----------------------------------------------------------------------------;
; Boot detection table (0x6F0–0x9FF)
;----------------------------------------------------------------------------;
BOOT_ENT_CNT    equ     0x000006F0
BOOT_ENT_BASE   equ     0x00000700  ; up to 10 entries × 16 bytes
BOOT_ENT_SIZE   equ     16
BOOT_ENT_MAX    equ     10
BOOT_TYPE_ROM   equ     1
BOOT_TYPE_MBR   equ     2
BOOT_TYPE_GPT   equ     3
BOOT_TYPE_FDD   equ     4               ; floppy drive boot (drive A: or B:)
BOOT_TYPE_ATA   equ     BOOT_TYPE_MBR   ; ATA/HDD boot = MBR boot type
BOOT_ENT_SZ     equ     BOOT_ENT_SIZE   ; alias used in boot.asm
ATA_SCRATCH     equ     0x00000800  ; 512-byte MBR read buffer

;----------------------------------------------------------------------------;
; RAM test parameters
;----------------------------------------------------------------------------;
RAMTEST_START   equ     0x0000
BIOS_SCRATCH_END equ    0x8000      ; 0x0000–0x7FFF: IVT/BDA/buffers/x86 ctx/stack
STACK_TOP       equ     0x7FFC      ; initial r2; grows down inside the scratch area
RAMTEST_END     equ     0xA0000     ; 640 KB conventional
RAMTEST_STEP    equ     0x0400      ; 1 KB stride
RAMTEST_PAT     equ     0x55        ; write/verify pattern
HIRAMTEST_START equ     0x100000    ; 1 MB and beyond
HIRAMTEST_STEP  equ     0x100000    ; 1 MB stride

;----------------------------------------------------------------------------;
; Keyboard BIOS Flags (bitfield bit positions and masks)
; Translated from original MASM RECORD definitions
;
; KBFLAGS1 (BDA_KB_FLAGS1): keyboard state
;----------------------------------------------------------------------------;
KBF1_K1RS_BIT   equ     0       ; right shift depressed
KBF1_K1LS_BIT   equ     1       ; left shift depressed
KBF1_K1CT_BIT   equ     2       ; CTRL depressed
KBF1_K1AL_BIT   equ     3       ; ALT depressed
KBF1_K1SL_BIT   equ     4       ; scroll lock active
KBF1_K1NL_BIT   equ     5       ; num lock active
KBF1_K1CL_BIT   equ     6       ; caps lock active
KBF1_K1IN_BIT   equ     7       ; insert active
KBF1_K1RS       equ     (1<<KBF1_K1RS_BIT)
KBF1_K1LS       equ     (1<<KBF1_K1LS_BIT)
KBF1_K1CT       equ     (1<<KBF1_K1CT_BIT)
KBF1_K1AL       equ     (1<<KBF1_K1AL_BIT)
KBF1_K1SL       equ     (1<<KBF1_K1SL_BIT)
KBF1_K1NL       equ     (1<<KBF1_K1NL_BIT)
KBF1_K1CL       equ     (1<<KBF1_K1CL_BIT)
KBF1_K1IN       equ     (1<<KBF1_K1IN_BIT)

; KBFLAGS2 (BDA_KB_FLAGS2): keyboard key state
KBF2_K2LC_BIT   equ     0       ; left CTRL depressed
KBF2_K2LA_BIT   equ     1       ; left ALT depressed
KBF2_K2SY_BIT   equ     2       ; system key depressed
KBF2_K2PA_BIT   equ     3       ; pause (Ctrl-NumLock) active
KBF2_K2SL_BIT   equ     4       ; scroll lock key depressed
KBF2_K2NL_BIT   equ     5       ; num lock key depressed
KBF2_K2CL_BIT   equ     6       ; caps lock key depressed
KBF2_K2IN_BIT   equ     7       ; insert key depressed
KBF2_K2LC       equ     (1<<KBF2_K2LC_BIT)
KBF2_K2LA       equ     (1<<KBF2_K2LA_BIT)
KBF2_K2SY       equ     (1<<KBF2_K2SY_BIT)
KBF2_K2PA       equ     (1<<KBF2_K2PA_BIT)
KBF2_K2SL       equ     (1<<KBF2_K2SL_BIT)
KBF2_K2NL       equ     (1<<KBF2_K2NL_BIT)
KBF2_K2CL       equ     (1<<KBF2_K2CL_BIT)
KBF2_K2IN       equ     (1<<KBF2_K2IN_BIT)

; KBFLAGS3 (BDA_EKB_FLAGS1): enhanced keyboard mode
KBF3_KEE1_BIT   equ     0       ; last code was E1 hidden
KBF3_KEE0_BIT   equ     1       ; last code was E0 hidden
KBF3_KERC_BIT   equ     2       ; right CTRL depressed
KBF3_KERA_BIT   equ     3       ; right ALT depressed
KBF3_KEEN_BIT   equ     4       ; 101/102 enhanced keyboard installed
KBF3_KENL_BIT   equ     5       ; force num-lock
KBF3_KEFI_BIT   equ     6       ; last char was first ID char
KBF3_KERD_BIT   equ     7       ; read ID in process
KBF3_KEE1       equ     (1<<KBF3_KEE1_BIT)
KBF3_KEE0       equ     (1<<KBF3_KEE0_BIT)
KBF3_KERC       equ     (1<<KBF3_KERC_BIT)
KBF3_KERA       equ     (1<<KBF3_KERA_BIT)
KBF3_KEEN       equ     (1<<KBF3_KEEN_BIT)

; KBFLAGS4 (BDA_EKB_FLAGS2): enhanced keyboard LED flags
KBF4_KLSL_BIT   equ     0       ; scroll lock indicator
KBF4_KLNL_BIT   equ     1       ; num lock indicator
KBF4_KLCL_BIT   equ     2       ; caps lock indicator
KBF4_KLCI_BIT   equ     3       ; circus system indicator
KBF4_KLAK_BIT   equ     4       ; ACK received
KBF4_KLRF_BIT   equ     5       ; re-send received
KBF4_KLMU_BIT   equ     6       ; mode indicator update
KBF4_KLTE_BIT   equ     7       ; keyboard transmit error
KBF4_KLSL       equ     (1<<KBF4_KLSL_BIT)
KBF4_KLNL       equ     (1<<KBF4_KLNL_BIT)
KBF4_KLCL       equ     (1<<KBF4_KLCL_BIT)
KBF4_KLMU       equ     (1<<KBF4_KLMU_BIT)
KBF4_KLTE       equ     (1<<KBF4_KLTE_BIT)

;----------------------------------------------------------------------------;
; Equipment Flags (BDA_EQUIP_FLAGS) bit positions
; Translated from EQFLAGS RECORD
;----------------------------------------------------------------------------;
EQUIP_IPL_BIT   equ     0       ; floppy drive installed (always 0 on Saffron)
EQUIP_FPU_BIT   equ     1       ; FPU installed
EQUIP_MBRAM_BIT equ     2       ; motherboard RAM bits [3:2] (11=256K+)
EQUIP_VID_BIT   equ     4       ; video mode bits [5:4]
EQUIP_FLP_BIT   equ     6       ; floppy drives present bits [7:6]
EQUIP_DMA_BIT   equ     8       ; DMA (0 = present)
EQUIP_COM_BIT   equ     9       ; COM ports [11:9]
EQUIP_GAM_BIT   equ     12      ; game port present
EQUIP_LPT_BIT   equ     14      ; LPT ports [15:14]
VID_ROM         equ     0x00    ; EGA/VGA/Option ROM
VID_CGA40       equ     0x01    ; CGA 40 col
VID_CGA80       equ     0x02    ; equipment-flags video code: CGA 80×25 colour
VID_MODE_TEXT80 equ     0x03    ; BDA video mode 3: 80×25 colour text (IBM numbering)
VID_MDA         equ     0x03    ; MDA

; Default equipment flags for Saffron (CGA 80-col, 256K+ RAM, no FPU, no FDC)
EQUIP_DEFAULT   equ     ((0x03<<EQUIP_MBRAM_BIT) | (VID_CGA80<<EQUIP_VID_BIT))

;----------------------------------------------------------------------------;
; POST status flags (stored in a GP register during POST, r28 convention)
;----------------------------------------------------------------------------;
PFLAGS_WARM     equ     (1<<15) ; warm boot
PFLAGS_PKI      equ     (1<<14) ; POST keyboard interrupt received
PFLAGS_PKEY     equ     (1<<13) ; keyboard key stuck
PFLAGS_PFDC     equ     (1<<12) ; FDC init failure
PFLAGS_PFSK     equ     (1<<11) ; FDC seek test failure
PFLAGS_PDMA     equ     (1<<10) ; DMA error
PFLAGS_PMEM     equ     (1<<9)  ; memory error

;----------------------------------------------------------------------------;
; FDC BDA status flag bit positions (stubs only — no FDC on Saffron)
;----------------------------------------------------------------------------;
FDC_FWIF_BIT    equ     7       ; working interrupt flag
FDC_FCAL0_BIT   equ     0       ; recalibrate drive 0

;----------------------------------------------------------------------------;
; CGA CRTC register indices
;----------------------------------------------------------------------------;
CRTC_H_TOTAL    equ     0
CRTC_H_DISP     equ     1
CRTC_H_SYNC     equ     2
CRTC_H_SW       equ     3
CRTC_V_TOTAL    equ     4
CRTC_V_ADJ      equ     5
CRTC_V_DISP     equ     6
CRTC_V_SYNC     equ     7
CRTC_IL         equ     8
CRTC_MAX_SL     equ     9
CRTC_CUR_ST     equ     10      ; cursor start
CRTC_CUR_END    equ     11      ; cursor end
CRTC_SA_H       equ     12      ; start address MSB
CRTC_SA_L       equ     13      ; start address LSB
CRTC_CA_H       equ     14      ; cursor address MSB
CRTC_CA_L       equ     15      ; cursor address LSB

; Default CRTC values for 80x25 text mode (Yardland CGA)
CRTC_80_H_TOTAL equ     0x71
CRTC_80_H_DISP  equ     0x50
CRTC_80_H_SYNC  equ     0x5A
CRTC_80_H_SW    equ     0x0A
CRTC_80_V_TOTAL equ     0x1F
CRTC_80_V_ADJ   equ     0x06
CRTC_80_V_DISP  equ     0x19
CRTC_80_V_SYNC  equ     0x1C
CRTC_80_IL      equ     0x02
CRTC_80_MAX_SL  equ     0x07
CRTC_80_CUR_ST  equ     0x06
CRTC_80_CUR_END equ     0x07

; Default CRTC values for 40x25 text mode
CRTC_40_H_TOTAL equ     0x38
CRTC_40_H_DISP  equ     0x28
CRTC_40_H_SYNC  equ     0x2D
CRTC_40_H_SW    equ     0x0A
CRTC_40_V_TOTAL equ     0x1F
CRTC_40_V_ADJ   equ     0x06
CRTC_40_V_DISP  equ     0x19
CRTC_40_V_SYNC  equ     0x1C
CRTC_40_IL      equ     0x02
CRTC_40_MAX_SL  equ     0x07
CRTC_40_CUR_ST  equ     0x06
CRTC_40_CUR_END equ     0x07

; CGA mode control register values
VID_MODE_40_TEXT equ    0x08    ; 40-col text: video enable
VID_MODE_80_TEXT equ    0x09    ; 80-col text + blink enable
VID_MODE_GFX_LO  equ    0x0A    ; 320x200 4-colour graphics
VID_MODE_GFX_HI  equ    0x0E    ; 640x200 mono graphics + video en

; Default video parameters for Saffron (80-col CGA text, page 0)
VID_DEF_COLS    equ     80
VID_DEF_MODE    equ     3       ; CGA 80-col 16-colour text (mode 3)
VID_DEF_PAGE    equ     0

;----------------------------------------------------------------------------;
; BIOS product strings and taglines
; (stored at end of ROM, before reset vector)
;----------------------------------------------------------------------------;

;============================================================================;
;
;                          * * *  R E S E T  * * *
;
;============================================================================;

;----------------------------------------------------------------------------;
; Saffron CPU begins code execution at 0x0F0000 on reset.
; Welcome to the party!
;----------------------------------------------------------------------------;
        org     0x0F0000

POWER_ON:
        jmp     POST_CPU_TEST           ; jump to POST cold init

        ; Saffron VLIW bundles are 32 bytes; fixed BIOS offsets (0x6, 0xF)
        ; from the IBM BIOS ROM header don't apply. Place metadata after the jump.
REL_DATE:
        db    "04/10/26"              ; release date string (MM/DD/YY)
        db    0
ISA_TYPE:
        db    'S'                     ; architecture identifier (ARCH_SAFFRON)

;============================================================================;
;
;                        * * *  M O D U L E S  * * *
;
;============================================================================;
;
; Module include order mirrors the original's section ordering:
;   POST → video (needed by POST screen output) → keyboard → serial
;   → storage → boot → ROM BASIC → BIOS services + IVT
;
;----------------------------------------------------------------------------;

        include "post.asm"
        include "video.asm"
        include "ps2.asm"
        include "serial.asm"
        include "storage.asm"
        include "boot.asm"
        include "basic.asm"
        include "x86accel.asm"
        include "paging.asm"
        include "services.asm"
        include "cmos.asm"
        include "setup.asm"
        include "bootmenu.asm"

        align   5
bios_rom_end:                           ; first byte after the ROM image (page_init)
