#!/bin/bash
# split_flash.sh — Split a full 16 MB flash backup into individual partitions
#
# Usage: ./split_flash.sh <flash_full.bin> [layout]
#   flash_full.bin - Full flash image (must be exactly 16 MiB)
#   layout         - "custom" (4 partitions, default), "lidl" (5 partitions),
#                    or "chain" (5 partitions with second bootloader)
#
# Output files are created next to the input file:
#   mtd0_boot+cfg.bin, mtd1_kernel.bin, mtd2_rootfs.bin, ...
#
# Layouts:
#
#   custom (default) — original 4-partition layout, kernel at 0x020000
#     mtd0  boot+cfg  0x000000  128 KB
#     mtd1  linux     0x020000  1.875 MB
#     mtd2  rootfs    0x200000  2 MB
#     mtd3  userdata  0x400000  12 MB
#
#   lidl — original Lidl/Tuya 5-partition layout
#     mtd0  boot+cfg    0x000000  128 KB
#     mtd1  linux       0x020000  1.875 MB
#     mtd2  rootfs      0x200000  2 MB
#     mtd3  tuya-label  0x400000  128 KB
#     mtd4  jffs2-fs    0x420000  11.875 MB
#
#   chain — 5-partition layout with chained second bootloader
#     mtd0  boot+cfg  0x000000  128 KB   [first bootloader, untouched]
#     mtd1  chain     0x020000  128 KB   [second bootloader / boot-chain.bin]
#     mtd2  linux     0x040000  1.75 MB  [real Linux kernel]
#     mtd3  rootfs    0x200000  2 MB
#     mtd4  userdata  0x400000  12 MB
#
# J. Nilo - March 2026 / May 2026 (chain layout)

set -euo pipefail

IMAGE="${1:-}"
LAYOUT="${2:-custom}"

if [ -z "$IMAGE" ] || [ ! -f "$IMAGE" ]; then
    echo "Usage: $0 <flash_full.bin> [custom|lidl|chain]"
    echo "  custom  4 partitions (default) — kernel at 0x020000"
    echo "  lidl    5 partitions — original Lidl/Tuya"
    echo "  chain   5 partitions — chain bootloader at 0x020000, kernel at 0x0A0000"
    exit 1
fi

SIZE=$(stat -c%s "$IMAGE" 2>/dev/null || stat -f%z "$IMAGE")
EXPECTED=$((16 * 1024 * 1024))

if [ "$SIZE" -ne "$EXPECTED" ]; then
    echo "Error: expected 16 MiB (${EXPECTED} bytes), got ${SIZE} bytes." >&2
    exit 1
fi

OUT_DIR="$(dirname "$IMAGE")"

# Partition definitions: name offset_hex size_hex
case "$LAYOUT" in
    custom)
        PARTS=(
            "mtd0_boot+cfg    00000000 00020000"
            "mtd1_kernel      00020000 001E0000"
            "mtd2_rootfs      00200000 00200000"
            "mtd3_userdata    00400000 00C00000"
        )
        ;;
    lidl)
        PARTS=(
            "mtd0_boot+cfg    00000000 00020000"
            "mtd1_kernel      00020000 001E0000"
            "mtd2_rootfs      00200000 00200000"
            "mtd3_tuya-label  00400000 00020000"
            "mtd4_jffs2-fs    00420000 00BE0000"
        )
        ;;
    chain)
        # Chain layout: second bootloader before the real kernel.
        # The first bootloader (mtd0) loads boot-chain (mtd1) and jumps to it.
        # boot-chain then loads Linux (mtd2). rootfs and userdata are unchanged.
        PARTS=(
            "mtd0_boot+cfg    00000000 00020000"
            "mtd1_chain       00020000 00020000"
            "mtd2_linux       00040000 001C0000"
            "mtd3_rootfs      00200000 00200000"
            "mtd4_userdata    00400000 00C00000"
        )
        ;;
    *)
        echo "Error: unknown layout '$LAYOUT' (use 'custom', 'lidl', or 'chain')." >&2
        exit 1
        ;;
esac

echo "Splitting $(basename "$IMAGE") (${LAYOUT} layout, ${#PARTS[@]} partitions):"
echo ""

for part in "${PARTS[@]}"; do
    read -r name offset_hex size_hex <<< "$part"
    offset=$((16#${offset_hex}))
    size=$((16#${size_hex}))
    outfile="${OUT_DIR}/${name}.bin"

    dd if="$IMAGE" of="$outfile" bs=1 skip="$offset" count="$size" status=none
    printf "  %-20s  %7d bytes  (0x%s + 0x%s)\n" "${name}.bin" "$size" "$offset_hex" "$size_hex"
done

echo ""
echo "Done. Files saved to ${OUT_DIR}/"
