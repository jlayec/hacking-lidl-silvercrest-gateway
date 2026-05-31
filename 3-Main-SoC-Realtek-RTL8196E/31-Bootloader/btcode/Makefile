# Stage-1 bootloader Makefile (btcode)
#
# Builds the first code that runs from flash on the RTL8196E.  start.S
# performs minimal CPU init (cache flush, BSS clear, stack setup) then
# jumps to the LZMA decompressor (bootload.c + LzmaDecode.c) which
# unpacks the stage-2 bootloader into RAM and transfers control to it.
#
# Build pipeline:
#
#   boot.out  (ELF from boot/)
#     |  objcopy to raw binary + LZMA compress
#     v
#   boot.img.gz  +  piggy.S  +  bootload.o  +  LzmaDecode.o
#     |  link with piggy.script
#     v
#   piggy.elf  ->  piggy.bin  (raw stage-2 payload)
#     |  embed in start.o via .initrd section
#     v
#   start.o  +  start_c.o
#     |  link with ld.script
#     v
#   boot.elf  ->  boot  (raw binary)
#     |  cvimg (add Realtek flash header)
#     v
#   boot.bin        (final flash image)
#
# When RAMTEST_TRACE=1, piggy.bin is copied as test.bin (in build/)
# instead of wrapping boot.bin for flash.  The top-level Makefile
# builds both variants automatically.
#
# Targets:
#   bootload - build boot.bin or test.bin (default)
#   clean    - remove build outputs
#
# Variables:
#   RAMTEST_TRACE - set to 1 for the RAM-test image variant
#   CVIMG         - path to the Realtek cvimg header tool
#   CVIMG_FLAGS   - flags for cvimg (image type, addresses)
#   LZMA          - path to the LZMA compression tool

CROSS   ?= mips-lexra-linux-musl-
CC       = $(CROSS)gcc
LD       = $(CROSS)ld
OBJCOPY  = $(CROSS)objcopy
OBJDUMP  = $(CROSS)objdump
NM       = $(CROSS)nm

CVIMG       ?= $(HOME)/hacking-lidl-silvercrest-gateway/1-Build-Environment/11-realtek-tools/bin/cvimg
CVIMG_FLAGS ?= -t boot -c any -e 0x0 -b 0x0
LZMA        ?= $(HOME)/hacking-lidl-silvercrest-gateway/1-Build-Environment/11-realtek-tools/bin/lzma

OUTDIR = build

# --- Compiler flags ---------------------------------------------------------

CFLAGS = -Os -g -G 0 \
         -fomit-frame-pointer -fno-pic -mno-abicalls \
         -ffreestanding -fno-common -D__KERNEL__

ifeq ($(RAMTEST_TRACE),1)
CFLAGS += -DRAMTEST_TRACE
endif

BOOT_OUT = ../boot/build/boot.out

# --- Build rules ------------------------------------------------------------

.PHONY: bootload clean

bootload: $(OUTDIR)/boot.bin

# Stage-2 payload: extract raw binary, LZMA compress, wrap in piggy.elf
# Depends on BOOT_OUT to force recompile when stage-2 changes,
# so the subsequent --add-section in piggy.elf starts with a fresh .o.
$(OUTDIR)/piggy.o: piggy.S $(BOOT_OUT) | $(OUTDIR)
	$(CC) $(CFLAGS) -I../boot/include -O2 -c $< -o $@

$(OUTDIR)/boot.img.gz: $(BOOT_OUT) | $(OUTDIR)
	$(OBJCOPY) -g -Obinary -R .MIPS.abiflags $< $(OUTDIR)/boot.img
	$(LZMA) e $(OUTDIR)/boot.img $@
	rm -f $(OUTDIR)/boot.img

$(OUTDIR)/bootload.o: bootload.c | $(OUTDIR)
	$(CC) $(CFLAGS) -nostdinc -c $< -o $@

$(OUTDIR)/LzmaDecode.o: LzmaDecode.c | $(OUTDIR)
	$(CC) $(CFLAGS) -I../boot/include -fno-inline -O2 -c $< -o $@

$(OUTDIR)/piggy.elf: $(OUTDIR)/piggy.o $(OUTDIR)/bootload.o $(OUTDIR)/LzmaDecode.o $(OUTDIR)/boot.img.gz
	$(OBJCOPY) --add-section .initrd=$(OUTDIR)/boot.img.gz $(OUTDIR)/piggy.o
	$(LD) -X -nostdlib -Tpiggy.script --static $(OUTDIR)/piggy.o $(OUTDIR)/bootload.o $(OUTDIR)/LzmaDecode.o -o $@

$(OUTDIR)/piggy.bin: $(OUTDIR)/piggy.elf
	$(OBJCOPY) -Obinary -R .MIPS.abiflags $< $@
	$(OBJDUMP) -h -S $< > $(OUTDIR)/piggy.elf.txt

# Stage-1 wrapper: start.S + piggy.bin -> final boot image
$(OUTDIR)/start.o: start.S $(OUTDIR)/piggy.bin | $(OUTDIR)
	$(CC) $(CFLAGS) -I../boot/include -O2 -c start.S -o $@
	$(OBJCOPY) --add-section .initrd=$(OUTDIR)/piggy.bin $@

$(OUTDIR)/start_c.o: start_c.c | $(OUTDIR)
	$(CC) $(CFLAGS) -nostdinc -c $< -o $@

$(OUTDIR)/boot.elf: $(OUTDIR)/start.o $(OUTDIR)/start_c.o
	$(LD) -X -nostdlib -Tld.script $< -o $@

$(OUTDIR)/boot: $(OUTDIR)/boot.elf
	$(OBJCOPY) -Obinary -R .MIPS.abiflags $< $@
	$(OBJDUMP) -h -S $(OUTDIR)/boot.elf > $(OUTDIR)/boot.elf.txt
	$(NM) $(OUTDIR)/boot.elf | sort > $(OUTDIR)/system.map

$(OUTDIR)/boot.bin: $(OUTDIR)/boot
	$(CVIMG) -i $< -o $@ $(CVIMG_FLAGS)
ifeq ($(RAMTEST_TRACE),1)
	cp -f $(OUTDIR)/piggy.bin $(OUTDIR)/test.bin
endif

# boot-chain-img — package the chain bootloader (boot-chain.bin)
#
# boot-chain is boot/ compiled with CHAIN_LAYOUT=1, linked at CHAIN_LOAD_ADDR
# (0x80A00000).  Unlike boot.bin it does NOT go through the btcode LZMA
# wrapper: the first bootloader copies the raw binary straight into DRAM
# and jumps to it.  We only need cvimg to add the Realtek image header.
#
# CHAIN_LOAD_ADDR and CHAIN_BURN_ADDR are passed by the top-level Makefile.
CHAIN_LOAD_ADDR ?= 0x80A00000
CHAIN_BURN_ADDR ?= 0x00020000
BOOT_CHAIN_ELF = ../boot/build/boot.out


# boot-chain-img — flash image only (CHAIN_LAYOUT=1, no RAMTEST_TRACE)
# boot-chain-test-img — RAM-testable image (CHAIN_LAYOUT=1 + RAMTEST_TRACE=1)
# These two targets require separate boot/ build passes (CFLAGS differ).

.PHONY: boot-chain-img
boot-chain-img: $(OUTDIR)/boot-chain.bin
	cp -f $(OUTDIR)/boot-chain.bin ../boot-chain.bin
	@echo "Chain bootloader ready: boot-chain.bin  (flash at $(CHAIN_BURN_ADDR))"
	@$(NM) $(BOOT_CHAIN_ELF) | sort > $(OUTDIR)/boot-chain.nm

# boot-chain-test-img — called after a separate boot/ build with RAMTEST_TRACE=1.
# boot-chain.raw at this point is the RAMTEST variant; rename to test-chain.bin.
.PHONY: boot-chain-test-img
boot-chain-test-img: $(OUTDIR)/boot-chain.raw
	cp -f $(OUTDIR)/boot-chain.raw $(OUTDIR)/test-chain.bin
	@echo "Chain test image ready: btcode/build/test-chain.bin  (load at $(CHAIN_LOAD_ADDR), no header)"
	@$(NM) $(BOOT_CHAIN_ELF) | sort > $(OUTDIR)/boot-chain-test.nm

$(OUTDIR)/boot-chain.raw: $(BOOT_CHAIN_ELF) | $(OUTDIR)
	$(OBJCOPY) -Obinary -R .MIPS.abiflags $< $@

$(OUTDIR)/boot-chain.bin: $(OUTDIR)/boot-chain.raw
	$(CVIMG) \
	    -i $< \
	    -o $@ \
	    -s "cs6c" \
	    -e $(CHAIN_LOAD_ADDR) \
	    -b $(CHAIN_BURN_ADDR) \
	    -a 4k

$(OUTDIR):
	@mkdir -p $@

clean:
	rm -rf $(OUTDIR)
