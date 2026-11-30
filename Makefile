
#----------------------------------------------------------------------------#
# BIOS
# Build with: make
# Requires vasmsaffron_oldstyle at ../../vasm/vasmsaffron_oldstyle
#             (or override: make VASM=/path/to/vasmsaffron_oldstyle)
#----------------------------------------------------------------------------#

VASM      ?= ../../vasm/vasmsaffron_oldstyle
VASMFLAGS  = -Fbin -ldots -x
SRC        = src/bios.asm
OUT        = bios.bin
LST        = bios.lst

SRCS = src/bios.asm \
       src/post.asm \
       src/video.asm \
       src/ps2.asm \
       src/serial.asm \
       src/storage.asm \
       src/boot.asm \
       src/basic.asm \
       src/x86accel.asm \
       src/paging.asm \
       src/services.asm \
       src/cmos.asm \
       src/setup.asm \
       src/bootmenu.asm

all: $(OUT)

$(OUT): $(SRCS)
	$(VASM) $(VASMFLAGS) -L $(LST) -o $(OUT) $(SRC)

clean:
	rm -f $(OUT) $(LST)

.PHONY: all clean
