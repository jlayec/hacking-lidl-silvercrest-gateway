# RTL8196E Chain Bootloader Testing Guide

See also: [`TESTING.md`](TESTING.md) for the standard (custom) layout workflow.

## Overview

The chain layout adds a second-stage bootloader between the first bootloader and
the kernel.  Two binaries are involved:

| File                          | Description                                        | Build flag                    |
|-------------------------------|----------------------------------------------------|-------------------------------|
| `boot-chain.bin`              | Flash image — chain second-stage (mtd1, 0x020000)  | `CHAIN_LAYOUT`                |
| `btcode/build/test-chain.bin` | RAM-testable chain second-stage (raw, no header)   | `CHAIN_LAYOUT + RAMTEST_TRACE`|

Build both with:

```bash
./build_bootloader.sh --layout=chain
```

`test-chain.bin` is compiled with `CHAIN_LAYOUT=1` **and** `RAMTEST_TRACE=1`:
it runs at `0x80A00000`, skips kernel boot, and enters the `<RealTek>` download
prompt directly — identical behaviour to `test.bin` for the standard layout.

---

## Prerequisites

- Serial console: 38400 8N1
- Ethernet cable between PC and board (any port)
- PC network interface configured to `192.168.1.x` (e.g. `192.168.1.1`)
- TFTP client installed (`sudo apt install tftp-hpa`)
- Board at the `<RealTek>` prompt (ESC at boot, or via `boothold`)

---

## Memory map

```
0x80000000 - 0x80000200   MIPS exception vectors (DO NOT OVERWRITE)
0x80400000 - 0x80421600   First bootloader code/data/BSS (DO NOT OVERWRITE)
0x80500000 - ...          Default TFTP load address (AUTOBURN images)
0x80A00000 - ...          Chain second-stage load/link address
```

Flash offsets (chain layout):

```
0x000000 - 0x01FFFF   mtd0  boot+cfg  (first bootloader)
0x020000 - 0x03FFFF   mtd1  chain     (boot-chain.bin burns here)
0x040000 - 0x1FFFFF   mtd2  linux     (kernel, chain second-stage reads here)
0x200000 - 0x3FFFFF   mtd3  rootfs
0x400000 - 0xFFFFFF   mtd4  jffs2
```

---

## 1. Loading test-chain.bin into RAM

Same workflow as `test.bin` (see `TESTING.md §1`) but the load address is
`0x80A00000` (chain link address) instead of `0x80100000`.

DDR is already initialized at the `<RealTek>` prompt, so no btcode/LZMA
wrapper is needed — `test-chain.bin` is the raw `boot.out` binary.

### Step 1 — Enter download mode

Power on or reset the board, press **ESC** within 3 seconds:

```
Booting...
Realtek RTL8196E  CPU: 380MHz  RAM: 32MB  Flash: GD25Q128
Bootloader: v2.x - ...
---Escape booting by user
P0phymode=01, embedded phy

---Ethernet init Okay!
<RealTek>
```

### Step 2 — Upload test-chain.bin

```
<RealTek>AUTOBURN 0
AutoBurning=0
<RealTek>LOADADDR 80A00000
Set TFTP Load Addr 0x80A00000
```

From the PC:

```bash
cd /path/to/31-Bootloader/btcode/build
tftp -m binary 192.168.1.6 -c put test-chain.bin
```

Expected output on serial console:

```
**TFTP Client Upload, File Name: test-chain.bin
**TFTP Client Upload File Size = XXXX Bytes at 80A00000

Success!
<RealTek>
```

### Step 3 — Execute test-chain.bin

```
<RealTek>J 80A00000
---Jump to address=80A00000
Realtek RTL8196E  CPU: 380MHz  RAM: 32MB  Flash: GD25Q128
Bootloader: v2.x-chain - 2026.xx.xx-...
---RAMTEST mode: skipping kernel boot

---Escape booting by user
P0phymode=01, embedded phy

---Ethernet init Okay!
<RealTek>
```

Verify:
- Version string contains `-chain`
- `RAMTEST mode: skipping kernel boot` is displayed (confirms `RAMTEST_TRACE` was set)
- Board enters `<RealTek>` prompt without attempting to scan flash for a kernel

### Step 4 — Run tests

You are now running the chain second-stage from RAM.  All commands are
available.  See `TESTING.md §4` (Command validation checklist) for the full
test procedure — it applies identically here.

---

## 2. Flashing boot-chain.bin

Once `test-chain.bin` is validated, flash the production chain image.

### From the flash bootloader (ESC at boot)

```
<RealTek>AUTOBURN 1
AutoBurning=1
```

From the PC:

```bash
tftp -m binary 192.168.1.6 -c put boot-chain.bin
```

Expected output:

```
**TFTP Client Upload, File Name: boot-chain.bin
**TFTP Client Upload File Size = XXXX Bytes at 80500000
Success!

Boot code upgrade.
checksum Ok !
Flash write: dst=0x20000 src=0x80500010 len=... (N bytes)
Flash Write Succeeded!
<RealTek>
```

`dst=0x20000` — the cvimg header embeds the chain burn address (mtd1).
The board stays at the prompt; reboot manually:

```
<RealTek>J BFC00000
```

### From test-chain.bin (running in RAM)

The same procedure works when `test-chain.bin` is running.  The flash
bootloader (mtd0) is untouched — only mtd1 is written.

---

## 3. AUTOBURN signature reference

| Image            | Signature | Burn address | Reboots |
|------------------|-----------|--------------|---------|
| `boot.bin`       | `boot`    | 0x000000     | no      |
| `boot-chain.bin` | `cs6c`    | 0x020000     | no      |
| kernel image     | `cs6c`    | 0x040000     | yes     |

`boot-chain.bin` and kernel images share the `cs6c` signature; the burn
address is embedded in the cvimg header and is what distinguishes them.

---

## 4. Troubleshooting

### J 80A00000 hangs or reboots

- Verify `LOADADDR 80A00000` was set **before** the TFTP upload
- Verify `test-chain.bin` was built with `RAMTEST_TRACE` (check build summary)
- Check that 0x80A00000 does not overlap with the first bootloader BSS
  (`0x80400000`–`0x80421600`); the chain address is intentionally above that range

### No `-chain` in version string

- You may have uploaded `test.bin` instead of `test-chain.bin` — check the
  file name in the TFTP upload output

### Flash write goes to wrong offset

- Only `boot-chain.bin` (cvimg, `CHAIN_BURN_ADDR=0x020000`) should go to mtd1
- If `dst=0x0` appears, you uploaded `boot.bin` instead

---

## 5. Quick reference

```bash
# === Load and run test-chain.bin ===
# On serial console:
AUTOBURN 0
LOADADDR 80A00000
# On PC:
cd /path/to/31-Bootloader/btcode/build
tftp -m binary 192.168.1.6 -c put test-chain.bin
# On serial console:
J 80A00000

# === Flash boot-chain.bin ===
# On serial console:
AUTOBURN 1
# On PC:
tftp -m binary 192.168.1.6 -c put boot-chain.bin
# On serial console (after "Flash Write Succeeded!"):
J BFC00000
```
