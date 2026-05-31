// Flash layout and scan ranges for RTL8196E bootloader
#ifndef _FLASH_LAYOUT_H_
#define _FLASH_LAYOUT_H_

#ifdef CHAIN_LAYOUT
/*
 * Chain bootloader (boot-chain) flash layout
 *
 * The first bootloader (mtd0, 0x000000–0x01FFFF) loads boot-chain from the
 * chain partition (mtd1, 0x020000–0x03FFFF) and jumps to it at
 * 0x80A00000.  boot-chain then scans for the real Linux kernel starting at
 * 0x040000 (mtd2).
 *
 * mtd0  boot+cfg  0x000000  128 KB   [first bootloader, untouched]
 * mtd1  chain     0x020000  128 KB   [this binary, boot-chain]
 * mtd2  linux     0x040000  1.75 MB  [real kernel, scanned below]
 * mtd3  rootfs    0x200000  2 MB
 * mtd4  jffs2-fs  0x400000  12 MB
 */

// Primary kernel slots (flash offsets) — kernel lives after 128 KB chain partition
#define CODE_IMAGE_OFFSET  0x040000
#define CODE_IMAGE_OFFSET2 0x050000
#define CODE_IMAGE_OFFSET3 0x060000
#define CODE_IMAGE_OFFSET4 0x040000

// Root filesystem offsets
#define ROOT_FS_OFFSET     0x200000
#define ROOT_FS_OFFSET_OP1 0x040000
#define ROOT_FS_OFFSET_OP2 0x080000

// Scan ranges for kernel images
#define CONFIG_LINUX_IMAGE_OFFSET_START 0x00040000
#define CONFIG_LINUX_IMAGE_OFFSET_END   0x01000000
#define CONFIG_LINUX_IMAGE_OFFSET_STEP  0x00010000

// Scan ranges for rootfs images
#define CONFIG_ROOT_IMAGE_OFFSET_START  0x00200000
#define CONFIG_ROOT_IMAGE_OFFSET_END    0x01000000
#define CONFIG_ROOT_IMAGE_OFFSET_STEP   0x00010000

// Skip rootfs scan (Linux will locate rootfs via MTD)
#define SKIP_ROOTFS_SCAN 1

#else /* Original single-bootloader layout */

/*
 * Standard layout (boot.bin in mtd0 loads kernel from mtd1 at 0x020000):
 *
 * mtd0  boot+cfg  0x000000  128 KB
 * mtd1  linux     0x020000  1.875 MB
 * mtd2  rootfs    0x200000  2 MB
 * mtd3  jffs2-fs  0x400000  12 MB
 */

// Primary kernel image slots (flash offsets)
#define CODE_IMAGE_OFFSET  (64 * 1024)   // 0x10000
#define CODE_IMAGE_OFFSET2 (128 * 1024)  // 0x20000
#define CODE_IMAGE_OFFSET3 (192 * 1024)  // 0x30000
#define CODE_IMAGE_OFFSET4 (0x8000)

// Root filesystem offsets
#define ROOT_FS_OFFSET     (0xE0000)
#define ROOT_FS_OFFSET_OP1 (0x10000)
#define ROOT_FS_OFFSET_OP2 (0x40000)

// Scan ranges for kernel images
#define CONFIG_LINUX_IMAGE_OFFSET_START 0x00020000
#define CONFIG_LINUX_IMAGE_OFFSET_END   0x01000000
#define CONFIG_LINUX_IMAGE_OFFSET_STEP  0x00010000

// Scan ranges for rootfs images
#define CONFIG_ROOT_IMAGE_OFFSET_START  0x00200000
#define CONFIG_ROOT_IMAGE_OFFSET_END    0x01000000
#define CONFIG_ROOT_IMAGE_OFFSET_STEP   0x00010000

// Skip rootfs scan (Linux will locate rootfs via MTD)
#define SKIP_ROOTFS_SCAN 1

#endif /* CHAIN_LAYOUT */

#endif /* _FLASH_LAYOUT_H_ */
