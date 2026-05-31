#!/bin/bash
# build_bootloader.sh — Build the RTL8196E bootloader
#
# Original bootloader sources and build flow:
#   Copyright (C) Realtek Semiconductor Corp.
#
# Adapted and simplified for RTL8196E-only builds:
#   J. Nilo - November 2025
#
# Uses the Lexra/musl toolchain from the project x-tools directory.
#
# Two variants are built:
#   - boot:    production flash image (stays in download mode after boot TFTP)
#   - ramtest: RAM-test image with read-back verification of BSS clears
#
# Outputs:
#   boot.bin               - flash image
#   btcode/build/test.bin  - RAM-loadable image for RAM testing
#   boot-chain.bin              - chain flash image (cvimg header, burn addr 0x020000)
#   btcode/build/test-chain.bin - chain RAM-loadable image (raw, no header, load at 0x80A00000)
#
# Usage:
#   ./build_bootloader.sh          # build all variants
#   ./build_bootloader.sh clean    # clean all build outputs

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# Project root is 2 levels up: 31-Bootloader -> 3-Main-SoC -> project root
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

JUMP_ADDR="${JUMP_ADDR:-0x80500000}"
CROSS_PREFIX="mips-lexra-linux-musl-"

# Toolchain - check project root first, then walk up the repo tree
find_toolchain() {
    # Check in the project root directory (~/hacking-lidl-silvercrest-gateway)
    if [ -d "$PROJECT_ROOT/x-tools/mips-lexra-linux-musl/bin" ]; then
        echo "$PROJECT_ROOT/x-tools/mips-lexra-linux-musl"
        return 0
    fi
    # Fallback: walk up from script directory
    local dir="$SCRIPT_DIR"
    while [ "$dir" != "/" ]; do
        if [ -d "$dir/x-tools/mips-lexra-linux-musl/bin" ]; then
            echo "$dir/x-tools/mips-lexra-linux-musl"
            return 0
        fi
        dir="$(cd "$dir/.." && pwd)"
    done
    return 1
}

TOOLCHAIN_DIR="$(find_toolchain || true)"

# Add toolchain to PATH only if not already available (avoids GLIBC mismatch in Docker)
if ! command -v ${CROSS_PREFIX}gcc >/dev/null 2>&1 && [ -n "$TOOLCHAIN_DIR" ]; then
    export PATH="${TOOLCHAIN_DIR}/bin:$PATH"
fi
export CROSS="${CROSS_PREFIX}"

# --- Locate Realtek tools (cvimg, lzma) ------------------------------------

REALTEK_TOOLS=""
for dir in \
    "/home/builder/realtek-tools/bin" \
    "${PROJECT_ROOT}/1-Build-Environment/11-realtek-tools/bin"; do
    if [ -x "${dir}/cvimg" ] && [ -x "${dir}/lzma" ]; then
        REALTEK_TOOLS="$dir"
        break
    fi
done

# --- Checks ----------------------------------------------------------------

if [ -z "$TOOLCHAIN_DIR" ]; then
    echo "Toolchain not found in parent directories (expected x-tools/mips-lexra-linux-musl)"
    echo ""
    echo "Build the toolchain first:"
    echo "  cd ${PROJECT_ROOT}/1-Build-Environment/10-lexra-toolchain"
    echo "  ./build_toolchain.sh"
    exit 1
fi

if ! command -v "${CROSS_PREFIX}gcc" >/dev/null 2>&1; then
    echo "Compiler not found: ${CROSS_PREFIX}gcc"
    exit 1
fi

# --- Clean target -----------------------------------------------------------

do_clean() {
    echo "Cleaning all build outputs..."
    make -C "$SCRIPT_DIR/boot"   CROSS="$CROSS_PREFIX" clean 2>/dev/null || true
    make -C "$SCRIPT_DIR/btcode" CROSS="$CROSS_PREFIX" clean 2>/dev/null || true
    rm -f "$SCRIPT_DIR/boot.bin" "$SCRIPT_DIR/boot-chain.bin"
    echo "Done."
}

if [ "${1:-}" = "clean" ]; then
    do_clean
    exit 0
fi

# --- Build ------------------------------------------------------------------

# Layout selection.
# Usage: ./build_bootloader.sh --layout=chain
#        LAYOUT=chain ./build_bootloader.sh    (env var)
BUILD_CHAIN=0
[ "${LAYOUT:-}" = "chain" ] && BUILD_CHAIN=1
for _arg in "$@"; do
    case "$_arg" in
        --layout=chain)  BUILD_CHAIN=1 ;;
        --layout=custom) : ;;  # default — no-op
        --layout=*)
            echo "Error: unknown layout '${_arg#*=}' (use 'chain' or 'custom'; omit for default)." >&2
            exit 1
            ;;
    esac
done

echo "========================================="
echo "  BUILDING RTL8196E BOOTLOADER"
echo "========================================="
echo ""
echo "Toolchain: $TOOLCHAIN_DIR"
echo "Compiler:  $(${CROSS_PREFIX}gcc --version | head -1)"
echo "Jump addr: $JUMP_ADDR"
if [ -n "$REALTEK_TOOLS" ]; then
    echo "Realtek:   $REALTEK_TOOLS"
else
    echo "ERROR: Realtek tools (cvimg, lzma) not found"
    echo "  Build them: cd ${PROJECT_ROOT}/1-Build-Environment/11-realtek-tools && ./build_tools.sh"
    exit 1
fi
echo ""

# Pass tool paths to btcode Makefile (overrides hardcoded defaults)
BTCODE_VARS="CROSS=${CROSS_PREFIX} CVIMG=${REALTEK_TOOLS}/cvimg LZMA=${REALTEK_TOOLS}/lzma"

# Chain bootloader addresses (must match chain flash layout):
#   CHAIN_LOAD_ADDR: where the first boot/ loads boot-chain into DRAM
#   CHAIN_BURN_ADDR: flash offset of the chain partition (mtd1)
CHAIN_LOAD_ADDR="${CHAIN_LOAD_ADDR:-0x80A00000}"
CHAIN_BURN_ADDR="${CHAIN_BURN_ADDR:-0x00020000}"

# boot/ must be cleaned between variants because the Makefiles do not
# track CFLAGS changes.

if [ "$BUILD_CHAIN" = "1" ]; then
    # ------------------------------------------------------------------
    # Chain bootloader (boot-chain.bin)
    # ------------------------------------------------------------------
    echo "--- Building chain bootloader (boot-chain.bin) ---"
    echo "    Load address : $CHAIN_LOAD_ADDR"
    echo "    Burn address : $CHAIN_BURN_ADDR"
    echo ""
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" clean
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" boot \
        JUMP_ADDR="$JUMP_ADDR" CHAIN_LAYOUT=1
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS boot-chain-img \
        CHAIN_LOAD_ADDR="$CHAIN_LOAD_ADDR" \
        CHAIN_BURN_ADDR="$CHAIN_BURN_ADDR"

    # ------------------------------------------------------------------
    # Chain ramtest variant (test-chain.bin)  CHAIN_LAYOUT=1 + RAMTEST_TRACE=1
    # ------------------------------------------------------------------
    echo ""
    echo "--- Building chain ramtest variant (btcode/build/test-chain.bin) ---"
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" clean
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" boot \
        JUMP_ADDR="$JUMP_ADDR" CHAIN_LAYOUT=1 RAMTEST_TRACE=1
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS boot-chain-test-img \
        CHAIN_LOAD_ADDR="$CHAIN_LOAD_ADDR"
else
    # ------------------------------------------------------------------
    # Standard boot image (boot.bin) + ramtest variant
    # ------------------------------------------------------------------

    # --- boot variant ---
    echo "--- Building boot image ---"
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" clean
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" boot JUMP_ADDR="$JUMP_ADDR"
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS clean
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS
    cp -f "$SCRIPT_DIR/btcode/build/boot.bin" "$SCRIPT_DIR/boot.bin"

    # --- ramtest variant (btcode CFLAGS change -> clean btcode too) ---
    echo ""
    echo "--- Building ramtest variant ---"
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" clean
    make -C "$SCRIPT_DIR/boot" CROSS="$CROSS_PREFIX" boot JUMP_ADDR="$JUMP_ADDR" RAMTEST_TRACE=1
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS clean
    make -C "$SCRIPT_DIR/btcode" $BTCODE_VARS RAMTEST_TRACE=1
fi

# --- Summary ----------------------------------------------------------------

echo ""
echo "========================================="
echo "  BUILD SUMMARY"
echo "========================================="
echo ""
[ -f "$SCRIPT_DIR/boot.bin" ]                       && ls -lh "$SCRIPT_DIR/boot.bin"
[ -f "$SCRIPT_DIR/btcode/build/test.bin" ]           && ls -lh "$SCRIPT_DIR/btcode/build/test.bin"
[ -f "$SCRIPT_DIR/boot-chain.bin" ]                 && ls -lh "$SCRIPT_DIR/boot-chain.bin"
[ -f "$SCRIPT_DIR/btcode/build/test-chain.bin" ]    && ls -lh "$SCRIPT_DIR/btcode/build/test-chain.bin"
echo ""
echo "Done."
