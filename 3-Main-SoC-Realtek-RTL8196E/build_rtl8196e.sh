#!/bin/bash
# build_rtl8196e.sh — Build system components for RTL8196E
#
# Works both in Docker container and native Ubuntu 22.04 / WSL2.
#
# Prerequisites:
#   - Toolchain built: ../1-Build-Environment/10-lexra-toolchain/
#   - Tools built: ../1-Build-Environment/11-realtek-tools/
#
# Usage:
#   ./build_rtl8196e.sh                  # Build all (default)
#   ./build_rtl8196e.sh all              # Build all
#   ./build_rtl8196e.sh bootloader       # Build bootloader only
#   ./build_rtl8196e.sh kernel           # Build kernel only
#   ./build_rtl8196e.sh rootfs           # Build rootfs only
#   ./build_rtl8196e.sh userdata         # Build userdata only
#   ./build_rtl8196e.sh rootfs userdata  # Build rootfs + userdata
#   ./build_rtl8196e.sh kernel rootfs    # Build kernel + rootfs
#
# J. Nilo - December 2025

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TOOLCHAIN_DIR="${PROJECT_ROOT}/x-tools/mips-lexra-linux-musl"

# Add toolchain to PATH only if not already available (avoids GLIBC mismatch in Docker)
if ! command -v mips-lexra-linux-musl-gcc >/dev/null 2>&1; then
    if [ -d "${TOOLCHAIN_DIR}/bin" ]; then
        export PATH="${TOOLCHAIN_DIR}/bin:$PATH"
    fi
fi

# Parse arguments
BUILD_BOOTLOADER=0
BUILD_KERNEL=0
BUILD_ROOTFS=0
BUILD_USERDATA=0
LAYOUT="${LAYOUT:-custom}"

if [ $# -eq 0 ] || [ "$1" = "all" ]; then
    BUILD_BOOTLOADER=1
    BUILD_KERNEL=1
    BUILD_ROOTFS=1
    BUILD_USERDATA=1
else
    for arg in "$@"; do
        case "$arg" in
            bootloader)
                BUILD_BOOTLOADER=1
                ;;
            kernel)
                BUILD_KERNEL=1
                ;;
            rootfs)
                BUILD_ROOTFS=1
                ;;
            userdata)
                BUILD_USERDATA=1
                ;;
            --layout=chain)   LAYOUT="chain" ;;
            --layout=custom)  LAYOUT="custom" ;;
            --layout=both)    LAYOUT="both" ;;
            --layout=*)
                echo "Error: unknown layout '${arg#*=}' (use 'custom', 'chain' or 'both'; omit for default)." >&2
                exit 1
                ;;
            --help|-h)
                echo "Usage: $0 [target...] [--layout=chain]"
                echo ""
                echo "Targets:"
                echo "  all        Build everything (default)"
                echo "  bootloader Build bootloader"
                echo "  kernel     Build Linux kernel"
                echo "  rootfs     Build rootfs components (BusyBox, Dropbear)"
                echo "  userdata   Build userdata components (boothold, nano, otbr-agent+ot-ctl)"
                echo ""
                echo "Options:"
                echo "  --layout=custom  Custom 4-partition layout — kernel at 0x020000 (default)"
                echo "  --layout=chain   Chain 5-partition layout — boot-chain at 0x020000, kernel at 0x040000"
                echo "  --layout=both    Build for both layouts (incremental on second kernel pass ≈ 30 s extra)"
                echo ""
                echo "Examples:"
                echo "  $0                             # Build all (custom layout)"
                echo "  $0 --layout=chain              # Build all with chain layout"
                echo "  $0 kernel --layout=chain       # Build kernel for chain layout"
                echo "  $0 rootfs userdata             # Build rootfs + userdata"
                exit 0
                ;;
            *)
                echo "Unknown target: $arg"
                echo "Use --help for usage information"
                exit 1
                ;;
        esac
    done
fi

# If only --layout=* options were passed (no explicit targets), default to all
if [ $BUILD_BOOTLOADER -eq 0 ] && [ $BUILD_KERNEL -eq 0 ] && \
   [ $BUILD_ROOTFS -eq 0 ]   && [ $BUILD_USERDATA -eq 0 ]; then
    BUILD_BOOTLOADER=1
    BUILD_KERNEL=1
    BUILD_ROOTFS=1
    BUILD_USERDATA=1
fi

export LAYOUT

echo "========================================="
echo "  BUILDING LIDL GATEWAY SYSTEM"
echo "========================================="
echo ""

# Show what will be built
echo "Targets:"
[ $BUILD_BOOTLOADER -eq 1 ] && echo "  • bootloader"
[ $BUILD_KERNEL -eq 1 ] && echo "  • kernel"
[ $BUILD_ROOTFS -eq 1 ] && echo "  • rootfs"
[ $BUILD_USERDATA -eq 1 ] && echo "  • userdata"
echo ""

# Check toolchain
if ! command -v mips-lexra-linux-musl-gcc >/dev/null 2>&1; then
    echo "ERROR: Lexra toolchain not found"
    echo ""
    echo "Build it first:"
    echo "  cd ../1-Build-Environment && sudo ./install_deps.sh"
    echo ""
    echo "Expected location: ${TOOLCHAIN_DIR}"
    exit 1
fi

echo "✅ Toolchain: $(mips-lexra-linux-musl-gcc --version | head -1)"
echo ""

# Track step number
# Builds components only — rootfs.bin and userdata.bin are built on the fly
# by the flash scripts (flash_install, flash_remote, flash_rootfs, flash_userdata)

# Layout passes: 'both' runs bootloader + kernel twice (custom then chain);
# rootfs and userdata are layout-independent and always built once.
if [ "$LAYOUT" = "both" ]; then
    _LAYOUT_PASSES=("custom" "chain")
else
    _LAYOUT_PASSES=("$LAYOUT")
fi
_N_PASSES=${#_LAYOUT_PASSES[@]}

STEP=0
TOTAL=$(( (BUILD_BOOTLOADER + BUILD_KERNEL) * _N_PASSES ))
[ $BUILD_ROOTFS -eq 1 ]   && TOTAL=$((TOTAL + 2))
[ $BUILD_USERDATA -eq 1 ] && TOTAL=$((TOTAL + 1))

# ── Layout-independent builds (single pass) ────────────────────────────────────

if [ $BUILD_ROOTFS -eq 1 ]; then
    STEP=$((STEP + 1))
    echo "========================================="
    echo "  ${STEP}/${TOTAL} BUILDING BUSYBOX"
    echo "========================================="
    cd "${SCRIPT_DIR}/33-Rootfs/busybox" && ./build_busybox.sh

    STEP=$((STEP + 1))
    echo ""
    echo "========================================="
    echo "  ${STEP}/${TOTAL} BUILDING DROPBEAR"
    echo "========================================="
    cd "${SCRIPT_DIR}/33-Rootfs/dropbear" && ./build_dropbear.sh
fi

if [ $BUILD_USERDATA -eq 1 ]; then
    STEP=$((STEP + 1))
    echo ""
    echo "========================================="
    echo "  ${STEP}/${TOTAL} BUILDING USERDATA COMPONENTS"
    echo "========================================="
    cd "${SCRIPT_DIR}/34-Userdata" && ./build_userdata.sh --components-only
fi

# ── Layout-dependent builds (one or two passes) ─────────────────────────────

_FIRST_PASS=true
for _layout in "${_LAYOUT_PASSES[@]}"; do
    if [ "$_N_PASSES" -gt 1 ]; then
        echo ""
        echo "========================================="
        echo "  LAYOUT PASS: $_layout"
        echo "========================================="
    fi

    if [ $BUILD_BOOTLOADER -eq 1 ]; then
        STEP=$((STEP + 1))
        echo "========================================="
        echo "  ${STEP}/${TOTAL} BUILDING BOOTLOADER ($_layout)"
        echo "========================================="
        cd "${SCRIPT_DIR}/31-Bootloader" && ./build_bootloader.sh --layout="$_layout"
    fi

    if [ $BUILD_KERNEL -eq 1 ]; then
        STEP=$((STEP + 1))
        echo ""
        echo "========================================="
        echo "  ${STEP}/${TOTAL} BUILDING KERNEL ($_layout)"
        echo "========================================="
        # Pass `clean` only on the first pass so the kernel is fully rebuilt
        # against the current toolchain. Subsequent passes are incremental:
        # only the DTS changes between layouts (≈ 30 seconds for the DTB + vmlinuz re-link).
        if [ "$_FIRST_PASS" = "true" ]; then
            cd "${SCRIPT_DIR}/32-Kernel" && ./build_kernel.sh clean --layout="$_layout"
        else
            cd "${SCRIPT_DIR}/32-Kernel" && ./build_kernel.sh --layout="$_layout"
        fi
    fi

    _FIRST_PASS=false
done

echo ""
echo "========================================="
echo "  ✅ BUILD COMPLETE"
echo "========================================="
echo ""
echo "Built:"
[ $BUILD_BOOTLOADER -eq 1 ] && ls -lh "${SCRIPT_DIR}/31-Bootloader/boot.bin" 2>/dev/null || true
[ $BUILD_BOOTLOADER -eq 1 ] && ls -lh "${SCRIPT_DIR}/31-Bootloader/boot-chain.bin" 2>/dev/null || true
[ $BUILD_KERNEL -eq 1 ] && ls -lh "${SCRIPT_DIR}/32-Kernel/kernel-6.18.img" 2>/dev/null || true
[ $BUILD_KERNEL -eq 1 ] && ls -lh "${SCRIPT_DIR}/32-Kernel/kernel-6.18-chain.img" 2>/dev/null || true
[ $BUILD_ROOTFS -eq 1 ] && echo "  rootfs components: busybox, dropbear → skeleton/bin/"
[ $BUILD_USERDATA -eq 1 ] && echo "  userdata components: boothold, nano, otbr-agent, ot-ctl → skeleton/usr/bin/"
cd "$PROJECT_ROOT"
echo ""
echo "rootfs.bin and userdata.bin are built on the fly by the flash scripts."
echo "To flash: ./flash_install_rtl8196e.sh  (or flash_remote.sh for single partitions)"
echo ""
