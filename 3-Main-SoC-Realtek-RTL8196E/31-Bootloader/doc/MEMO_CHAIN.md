# RTL8196E Chain Bootloader — Design Memo

## 1. Motivation

The standard ("custom") layout puts the kernel immediately after the first
bootloader at flash offset `0x020000`.  The first bootloader (`boot/`) is a
single binary that does everything: DDR init (via the `btcode` LZMA wrapper),
Ethernet, TFTP, and kernel scan.

The chain layout splits that into **two independent second-stage binaries**:

```
Standard:   [btcode+boot]  →  [linux kernel]  →  [rootfs]  →  [jffs2]
Chain:      [btcode+boot]  →  [boot-chain]  →  [linux kernel]  →  [rootfs]  →  [jffs2]
```

`boot-chain` is a purpose-built intermediate stage that:
- occupies its own 128 KB partition (mtd1)
- runs independently from DRAM at `0x80A00000`
- scans for the kernel starting at `0x040000` (mtd2)
- carries **all our custom features**: BOOTHOLD, configurable TFTP IP, ping, UDP notification

The primary benefit is **safety**: the stock Realtek bootloader in mtd0 is never
touched.  It acts as a permanent hardware recovery net — if boot-chain is ever
corrupted, the stock BL is still there to accept a new TFTP image over serial.
Our entire custom codebase lives in mtd1 and can be replaced without a SPI
programmer.

---

## 2. Flash layout comparison

### Custom (standard) — 4 partitions — `rtl8196e.dts`

```
Offset     Size     mtd     Label      Contents
0x000000   128 KB   mtd0    boot+cfg   stock Realtek bootloader (unmodified)
0x020000   1.875 MB mtd1    linux      Linux kernel (cs6c image)
0x200000   2 MB     mtd2    rootfs     SquashFS root filesystem
0x400000   12 MB    mtd3    jffs2-fs   JFFS2 persistent storage
```

Kernel boots from: `root=/dev/mtdblock2`

### Chain — 5 partitions — `rtl8196e-chain.dts`

```
Offset     Size     mtd     Label      Contents
0x000000   128 KB   mtd0    boot+cfg   stock Realtek bootloader (unmodified)
0x020000   128 KB   mtd1    chain      chain second-stage (boot-chain.bin)
0x040000   1.75 MB  mtd2    linux      Linux kernel (cs6c image)
0x200000   2 MB     mtd3    rootfs     SquashFS root filesystem
0x400000   12 MB    mtd4    jffs2-fs   JFFS2 persistent storage
```

Kernel boots from: `root=/dev/mtdblock3`

---

## 3. Boot flow

### Standard (2-stage)

```
Power-on reset
  └─ btcode executes from flash (MIPS reset vector 0xBFC00000)
       ├─ Initializes DDR (built-in calibration)
       ├─ Decompresses boot/ payload (LZMA) to 0x80400000
       └─ Jumps to 0x80400000
            └─ boot/ (first bootloader)
                 ├─ Scans flash from 0x020000 for cs6c kernel image
                 ├─ Loads kernel to pHeader->startAddr (0x80500000)
                 └─ Jumps to 0x80500000  →  Linux kernel
```

### Chain (3-stage)

```
Power-on reset
  └─ btcode executes from flash
       ├─ Initializes DDR
       ├─ Decompresses boot/ payload to 0x80400000
       └─ Jumps to 0x80400000
            └─ stock Realtek bootloader (mtd0, unmodified, no BOOTHOLD)
                 ├─ Scans flash from 0x020000 for a cs6c image
                 ├─ Finds boot-chain.bin (cs6c signature, startAddr=0x80A00000)
                 ├─ Loads boot-chain to 0x80A00000
                 └─ Jumps to 0x80A00000
                      └─ boot-chain (our code, CHAIN_LAYOUT=1, linked at 0x80A00000)
                           ├─ Checks BOOTHOLD flag → download mode if set
                           ├─ Scans flash from 0x040000 for cs6c kernel image
                           ├─ Loads kernel to 0x80500000
                           └─ Jumps to 0x80500000  →  Linux kernel
```

**Key observation**: the stock Realtek bootloader scans `0x020000` by default
(its own `CODE_IMAGE_OFFSET2`), which is exactly where `boot-chain.bin` sits.
The cvimg header of `boot-chain.bin` carries `startAddr = 0x80A00000`, so the
stock BL loads and jumps to our code automatically — with no modification to
mtd0 whatsoever.

All custom features (BOOTHOLD, configurable IP, ping, UDP notification) live
exclusively in `boot-chain`.  The stock first bootloader knows nothing of them.

---

## 4. RAM map during chain boot

```
Physical    KSEG0       Contents
0x00000000  0x80000000  MIPS exception vectors (written by boot/ init_arch)
0x00100000  0x80100000  btcode: decompressor temporary stack
0x00300000  0x80300000  LZMA state buffer (btcode)
0x00400000  0x80400000  boot/ (first bootloader — 132 KB max)
0x00500000  0x80500000  Linux kernel (loaded by boot-chain)
0x00A00000  0x80A00000  boot-chain (second-stage — 128 KB max)
0x01FFE000  0x81FFE000  boothold page (4 KB, reserved-memory no-map)
0x01FFF000  0x81FFF000  btcode stack (top of DRAM)
```

The three stages do **not** overlap:
- `0x80400000` (boot/) and `0x80A00000` (boot-chain) are 6 MB apart
- The kernel at `0x80500000` is below boot-chain — once boot-chain jumps to the
  kernel, boot-chain's memory is reclaimed by the kernel page allocator

---

## 5. `CHAIN_LAYOUT` build flag — what it changes

`CHAIN_LAYOUT=1` is passed to `make -C boot` and propagates through the build
system.  It affects four source files:

### `boot/Makefile`

```makefile
ifneq ($(CHAIN_LAYOUT),)
CFLAGS  += -DCHAIN_LAYOUT
LDFLAGS += --defsym CHAIN_LAYOUT=1
endif
```

### `boot/ld.script` — link address

```ld
. = DEFINED(CHAIN_LAYOUT) ? 0x80A00000 : 0x80400000;
```

Without `CHAIN_LAYOUT`: binary linked at `0x80400000` (first bootloader).
With `CHAIN_LAYOUT=1`: binary linked at `0x80A00000` (no overlap with boot/
or with the kernel at `0x80500000`).

### `boot/include/flash_layout.h` — kernel scan offsets

```c
#ifdef CHAIN_LAYOUT
#define CODE_IMAGE_OFFSET  0x040000  // kernel sits after the 128 KB chain partition
#define CODE_IMAGE_OFFSET2 0x050000
#define CODE_IMAGE_OFFSET3 0x060000
#define CONFIG_LINUX_IMAGE_OFFSET_START 0x00040000
#else
#define CODE_IMAGE_OFFSET  (64  * 1024)  // 0x010000
#define CODE_IMAGE_OFFSET2 (128 * 1024)  // 0x020000
#define CODE_IMAGE_OFFSET3 (192 * 1024)  // 0x030000
#define CONFIG_LINUX_IMAGE_OFFSET_START 0x00020000
#endif
```

### `boot/include/ver.h` — version string

```c
#ifdef CHAIN_LAYOUT
static char B_VERSION[] = "V2.7-chain";
#else
static char B_VERSION[] = "V2.7";
#endif
```

The `-chain` suffix in the banner is the only run-time-visible difference
between a chain and a standard second-stage.

---

## 6. Image packaging — `boot-chain.bin` vs `boot.bin`

Both images use the Realtek `cvimg` tool to add a 16-byte header.

| Field        | `boot.bin`               | `boot-chain.bin`              |
|--------------|--------------------------|-------------------------------|
| Signature    | `boot`                   | `cs6c`                        |
| Entry addr   | (ignored by first stage) | `0x80A00000`                  |
| Burn addr    | `0x000000`               | `0x020000`                    |
| Alignment    | 4k                       | 4k                            |
| Wrapping     | btcode LZMA wrapper      | raw `boot.out` binary         |

The `cs6c` signature is the same as a Linux kernel image.  The first
bootloader does not distinguish between a kernel and a chain image: it loads
whatever is at the scanned offset to the address in `pHeader->startAddr` and
jumps there.

```makefile
# btcode/Makefile — boot-chain-img target
$(CVIMG) -i boot-chain.raw -o boot-chain.bin \
         -s "cs6c"          \   # same sig as kernel — first BL is agnostic
         -e 0x80A00000      \   # load / entry address
         -b 0x020000        \   # burn address (mtd1)
         -a 4k
```

`boot-chain.raw` is the plain `objcopy -Obinary` output of `boot.out`
(CHAIN_LAYOUT=1).  No LZMA compression: DDR is already initialized by the
first bootloader, so the chain stage can run directly from DRAM.

---

## 7. Kernel impact

### 7.1 Device tree — `rtl8196e-chain.dts`

The chain layout requires a different DTS.  The standard `rtl8196e.dts` has 4
partitions with `root=/dev/mtdblock2`; the chain DTS adds a `chain` partition
and shifts all subsequent partition numbers by one:

```dts
// 32-Kernel/files-6.18/arch/mips/boot/dts/realtek/rtl8196e-chain.dts
chosen {
    bootargs = "console=ttyS0,38400 loglevel=7 root=/dev/mtdblock3 rootfstype=squashfs";
};

partitions {
    compatible = "fixed-partitions";

    partition@0     { label = "boot+cfg"; reg = <0x000000 0x020000>; read-only; };
    partition@20000 { label = "chain";    reg = <0x020000 0x020000>; read-only; };
    partition@40000 { label = "linux";    reg = <0x040000 0x1c0000>; };
    partition@200000{ label = "rootfs";   reg = <0x200000 0x200000>; };
    partition@400000{ label = "jffs2-fs"; reg = <0x400000 0xc00000>; };
};
```

### 7.2 MTD numbering shift

| Partition  | Custom (standard)  | Chain              |
|------------|--------------------|--------------------|
| boot+cfg   | `/dev/mtdblock0`   | `/dev/mtdblock0`   |
| chain      | —                  | `/dev/mtdblock1`   |
| linux      | `/dev/mtdblock1`   | `/dev/mtdblock2`   |
| rootfs     | `/dev/mtdblock2`   | `/dev/mtdblock3`   |
| jffs2-fs   | `/dev/mtdblock3`   | `/dev/mtdblock4`   |

Any userspace script or service that references a fixed MTD number (e.g.
`/dev/mtdblock2` for rootfs) must be updated when switching layouts.
Prefer the MTD label (`/dev/mtd/by-name/rootfs`) for robustness.

### 7.3 Kernel partition size trade-off

Inserting the 128 KB chain partition reduces the kernel partition from
**1.875 MB** to **1.75 MB** (-128 KB = -6.7 %).  The rootfs and jffs2
partitions are unchanged.

### 7.4 `split_flash.sh`

`30-Backup-Restore/split_flash.sh` handles both layouts.  Pass `chain` as
the second argument to extract the 5-partition chain image:

```bash
./split_flash.sh fullflash.bin chain
# Extracts: mtd0_boot.bin  mtd1_chain.bin  mtd2_linux.bin  mtd3_rootfs.bin  mtd4_jffs2.bin
```

### 7.5 BOOTHOLD interaction

The `boothold` mechanism (write `"HOLD"` to `0xA1FFEFFC`, then `reboot`) is
implemented exclusively in **our custom code** — i.e. in `boot-chain`.  The
stock Realtek first bootloader knows nothing of it.

Boot flow with `boothold && reboot`:

```
boothold && reboot
  → stock Realtek BL (mtd0) starts, loads boot-chain to 0x80A00000, jumps
  → boot-chain checks BOOTHOLD_RAM → HOLD detected
  → clears flag, enters goToDownMode()  →  <RealTek>  (V2.7-chain)
```

The TFTP server and `<RealTek>` console you interact with are our custom code.
The banner shows `V2.7-chain`, confirming boot-chain is running.

The optional IP handoff (`boothold <A.B.C.D>`) is also handled by boot-chain:
`g_tftp_server_ip` is read from the DRAM record and used by our TFTP server.

To enter the stock first bootloader's own (very limited) native prompt you
would need to interrupt it via serial **before** it completes its kernel scan
at `0x020000`.  This is almost never necessary: the stock BL has no TFTP
server, no BOOTHOLD, and no configurable IP — it is purely a relay stage.

```bash
# Standard (boot.bin + test.bin)
./build_bootloader.sh

# Chain (boot-chain.bin + test-chain.bin)
./build_bootloader.sh --layout=chain

# Both
./build_bootloader.sh --layout=both
```

The chain build performs **two** compilation passes of `boot/`:

1. `CHAIN_LAYOUT=1` → `boot.out` → `boot-chain.raw` → `boot-chain.bin` (cvimg flash image)
2. `CHAIN_LAYOUT=1 RAMTEST_TRACE=1` → `boot.out` → `boot-chain.raw` → `test-chain.bin` (raw, no header)

Pass 2 adds `RAMTEST_TRACE` so that `test-chain.bin` skips kernel boot and
enters download mode — identical behaviour to `test.bin` for the standard
layout.  See [TESTING_CHAIN.md](TESTING_CHAIN.md) for the RAM-load workflow.

---

## 9. Flashing sequence

Deploying the chain layout does **not** require reflashing mtd0.  The existing
first bootloader already scans `0x020000` (its `CODE_IMAGE_OFFSET2`) and will
load whatever `cs6c` image it finds there — which is exactly where
`boot-chain.bin` sits.  Touching mtd0 would be pointless risk.

```
mtd0  boot.bin        →  DO NOT FLASH  (first bootloader already handles chain)
mtd1  boot-chain.bin  →  flash this    (chain second-stage — the new binary)
mtd2  kernel image    →  flash this    (built with rtl8196e-chain.dts)
mtd3  rootfs image    →  flash this
```

Use `flash_bootloader.sh --layout=chain` for mtd1:

```bash
./flash_bootloader.sh --layout=chain   # sends boot-chain.bin
```

Or `flash_remote.sh` / `flash_install_rtl8196e.sh` for a fully automated
deployment.

---

## 10. Key source files

| File                                          | Role                                      |
|-----------------------------------------------|-------------------------------------------|
| `boot/ld.script`                              | Link address: 0x80400000 or 0x80A00000    |
| `boot/include/flash_layout.h`                 | Kernel scan offsets (0x020000 vs 0x040000)|
| `boot/include/ver.h`                          | Version string (`-chain` suffix)          |
| `boot/Makefile`                               | `-DCHAIN_LAYOUT` / `--defsym CHAIN_LAYOUT=1` |
| `btcode/Makefile`                             | `boot-chain-img` and `boot-chain-test-img` targets |
| `build_bootloader.sh`                         | Top-level build script (`--layout=chain`) |
| `Makefile` (31-Bootloader)                    | `make chain` target                       |
| `flash_bootloader.sh`                         | TFTP flash helper (`--layout=chain`)      |
| `32-Kernel/…/rtl8196e-chain.dts`              | Kernel DTS for chain layout               |
| `30-Backup-Restore/split_flash.sh`            | Flash dump splitter (chain-aware)         |
