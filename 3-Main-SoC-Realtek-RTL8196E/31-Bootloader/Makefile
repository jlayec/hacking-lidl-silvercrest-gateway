# Top-level Makefile -- RTL8196E bootloader
#
# Two-stage build: first compiles the stage-2 bootloader (boot/) into a
# raw binary (boot.img), then wraps it with the stage-1 LZMA loader
# (btcode/) to produce the final flash image.
#
# Two variants are built by default:
#   - boot:    production flash image (stays in download mode after boot TFTP)
#   - ramtest: RAM-test image with read-back verification of BSS clears
#
# boot/ must be cleaned between variants because the Makefiles do not
# track CFLAGS changes.
#
# Outputs:
#   boot.bin                     - flash image  (first bootloader, goes to mtd0)
#   boot-chain.bin               - chain image  (second bootloader, goes to mtd1/chain)
#   btcode/build/test.bin        - RAM-loadable image for RAM testing
#   btcode/build/test-chain.bin  - chain RAM-loadable image (raw, no header)
#
# Targets:
#   all   - build both variants (default)
#   chain - build second bootloader (boot-chain.bin) only
#   clean - remove all build outputs
#
# Variables:
#   JUMP_ADDR  - kernel entry point passed to stage-2 (default 0x80500000)
#   XTOOLS_DIR - path to the Lexra cross-toolchain sysroot
#   CROSS      - toolchain prefix (default mips-lexra-linux-musl-)

JUMP_ADDR    ?= 0x80500000
XTOOLS_DIR   ?= $(HOME)/hacking-lidl-silvercrest-gateway/x-tools/mips-lexra-linux-musl
CROSS        ?= mips-lexra-linux-musl-
PATH         := $(XTOOLS_DIR)/bin:$(PATH)

# Chain bootloader is loaded to 0x80A00000 (above first boot/ at 0x80400000
# and kernel at 0x80500000).  The cvimg burn address is 0x020000 (flash
# offset of the chain partition, mtd1).
CHAIN_LOAD_ADDR ?= 0x80A00000
CHAIN_BURN_ADDR ?= 0x00020000

export PATH CROSS

.PHONY: all chain clean

all:
	# --- boot image (first bootloader, mtd0) ---
	$(MAKE) -C boot clean
	$(MAKE) -C boot boot JUMP_ADDR=$(JUMP_ADDR)
	$(MAKE) -C btcode clean
	$(MAKE) -C btcode
	cp -f btcode/build/boot.bin boot.bin
	# --- ramtest variant (btcode CFLAGS change -> clean btcode) ---
	$(MAKE) -C boot clean
	$(MAKE) -C boot boot JUMP_ADDR=$(JUMP_ADDR) RAMTEST_TRACE=1
	$(MAKE) -C btcode clean
	$(MAKE) -C btcode RAMTEST_TRACE=1

# Build the chain bootloader (boot-chain.bin + btcode/build/test-chain.bin).
# boot-chain is a plain boot/ binary re-linked at $(CHAIN_LOAD_ADDR) with the
# chain flash layout.  It is packaged with a Realtek image header via cvimg
# so the first bootloader can load and jump to it directly — no btcode/LZMA
# wrapper needed because the first boot/ copies it raw into DRAM.
# test-chain.bin is a separate build with RAMTEST_TRACE=1 (skips kernel boot).
chain:
	$(MAKE) -C boot clean
	$(MAKE) -C boot boot JUMP_ADDR=$(JUMP_ADDR) CHAIN_LAYOUT=1
	$(MAKE) -C btcode boot-chain-img \
	    CHAIN_LOAD_ADDR=$(CHAIN_LOAD_ADDR) \
	    CHAIN_BURN_ADDR=$(CHAIN_BURN_ADDR)
	# --- chain ramtest variant ---
	$(MAKE) -C boot clean
	$(MAKE) -C boot boot JUMP_ADDR=$(JUMP_ADDR) CHAIN_LAYOUT=1 RAMTEST_TRACE=1
	$(MAKE) -C btcode boot-chain-test-img \
	    CHAIN_LOAD_ADDR=$(CHAIN_LOAD_ADDR)

clean:
	$(MAKE) -C boot clean
	$(MAKE) -C btcode clean
	rm -f boot.bin boot-chain.bin
