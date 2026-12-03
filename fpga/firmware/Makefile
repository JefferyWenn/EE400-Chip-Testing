# make          -> firmware.hex
# make install  -> also copies it to ../driver/
# make dis      -> disassembly
# make hello    -> hello.hex (prints HI forever), copied to ../driver/
#
# Needs the RISC-V compiler on your PATH, e.g.
#   export PATH=~/tools/xpack-riscv-none-elf-gcc-13.2.0-2/bin:$PATH

CROSS   ?= riscv-none-elf
CC       = $(CROSS)-gcc
OBJCOPY  = $(CROSS)-objcopy
OBJDUMP  = $(CROSS)-objdump
SIZE     = $(CROSS)-size

# -Os because the instruction RAM is only 1 KB
CFLAGS   = -march=rv32i -mabi=ilp32 -Os -std=c11 -nostdlib -ffreestanding -Wall
LDFLAGS  = -march=rv32i -mabi=ilp32 -nostdlib -T link.ld

all: firmware.hex

firmware.elf: crt0.S firmware.c dla_blob.h link.ld
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ crt0.S firmware.c
	$(SIZE) $@

firmware.bin: firmware.elf
	$(OBJCOPY) -O binary $< $@

firmware.hex: firmware.bin
	python3 bin2hex.py $< $@

install: firmware.hex
	cp firmware.hex ../driver/firmware.hex

hello: hello.S link.ld
	$(CC) $(LDFLAGS) -o hello.elf hello.S
	$(OBJCOPY) -O binary hello.elf hello.bin
	python3 bin2hex.py hello.bin hello.hex
	cp hello.hex ../driver/hello.hex

dis: firmware.elf
	$(OBJDUMP) -d $< > firmware.dis

clean:
	rm -f firmware.elf firmware.bin firmware.hex firmware.dis hello.elf hello.bin hello.hex

.PHONY: all install hello dis clean
