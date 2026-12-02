# Module 1: Hardware Forensics, ARM64 Boot Chain & Partition Safety

> **Core Question**: *Before writing a single line of kernel code, how do you figure out what hardware is actually inside a sealed smartphone—and how do you guarantee you won't permanently brick its cellular radio or IMEI?*

---

## 1.1 Why You Can't Just "Install Linux" on a Phone

On a standard x86 laptop, the firmware (UEFI/BIOS) and PCIe/ACPI buses automatically tell Linux what hardware is installed: *"Here is your graphics card, here is your Wi-Fi chip, here is your battery."*

A smartphone works completely differently:
1. **No PCIe or ACPI discovery**: Most chips (display, touchscreen, accelerometer, battery gauge, buttons) are soldered onto fixed internal wires (I2C, SPI, MIPI-DSI, GPIOs) that **cannot self-report** their existence to the OS.
2. **Locked-down, multi-stage Qualcomm boot chain**: The CPU doesn't start in Linux. Several vendor-signed binaries run first and stay active in the background.
3. **Shared flash storage with irreplaceable factory data**: On a PC, wiping the SSD just loses your OS. On a smartphone, the single internal eMMC flash chip (`mmcblk0`) holds **48 partitions**—including your device's unique **IMEI**, radio calibration (`efs`, `modemst1`, `modemst2`), and cryptographic bootloaders. If you wipe those without a backup, the phone can become a permanent brick or lose cellular service forever.

Therefore, **Step 1 of any phone port is always reconnaissance and backups—never flashing.**

---

## 1.2 Understanding the Qualcomm MSM8917 Boot Chain

When you press the Power button on the Samsung Galaxy J2 Pro 2018 (`SM-J250Y`), execution flows through ARM's **Exception Levels** (`EL3` = highest privilege, `EL0` = normal user apps):

```
[Power On]
    │
    ▼
1. PBL (Primary Boot Loader)         — Hardcoded in SoC silicon ROM
    │  Verifies signature of SBL1
    ▼
2. SBL1 (Secondary Boot Loader)      — mmcblk0p1 (initializes LPDDR3 RAM & clocks)
    │  Loads TrustZone (tz) and aboot
    ▼
3. TrustZone / QSEE (tz, p7)         — Runs in ARM EL3 (Secure World)
    │  Stays resident in RAM forever; handles SMC security calls & PIL firmware auth
    ▼
4. aboot / Samsung Little Kernel (p5)— Runs in EL1 (32-bit ARM!)
    │  Draws Samsung splash logo, checks button combos (Download / Recovery / Boot)
    │  Loads Android boot.img from `boot` (p23) or `recovery` (p24)
    ▼
5. Our Secondary Bootloader (lk2nd)  — Flashed into `boot` (p23)
    │  Calls TrustZone `scm_elexec_call` to switch CPU from 32-bit → 64-bit AArch64!
    ▼
6. Mainline Linux 7.1.3 (arm64)      — Runs in EL1 (64-bit)
    │
    ▼
7. postmarketOS Userspace (Phosh)    — Runs in EL0 (64-bit)
```

### The Big Mystery We Had to Solve First: Can a 32-Bit Android Phone Boot 64-Bit Linux?

Samsung shipped the `SM-J250Y` with **32-bit Android** (`armhf` / `armeabi-v7a`) to save RAM on a 1.5 GiB device, even though the **Qualcomm MSM8917 (Snapdragon 425)** has four **64-bit ARMv8 Cortex-A53** CPU cores!

To switch a CPU core from 32-bit `aboot` into 64-bit `aarch64` Linux, `lk2nd` asks TrustZone (`tz`) via a Secure Monitor Call (`scm_elexec_call`) to jump into the kernel in 64-bit mode. **This ONLY works if Samsung flashed a 64-bit TrustZone image (`ELF64`) on the phone!** If `tz` were 32-bit (`ELF32`), booting an `arm64` kernel would crash instantly.

#### How We Proved It Live (Without Guessing)
From TWRP recovery over `adb shell`, we read the first 20 bytes (the **ELF header**) directly off the raw bootloader partitions:

```sh
# Inspect ELF class (byte 4: 01 = 32-bit ELF32, 02 = 64-bit ELF64)
# and ELF machine (bytes 18-19: 28 00 = ARM32, b7 00 = AArch64)
dd if=/dev/block/mmcblk0p5 bs=64 count=1 2>/dev/null | hexdump -C   # aboot
dd if=/dev/block/mmcblk0p7 bs=64 count=1 2>/dev/null | hexdump -C   # tz
dd if=/dev/block/mmcblk0p8 bs=64 count=1 2>/dev/null | hexdump -C   # hyp
```

**What we discovered**:
- `aboot` (`p5`): `7f 45 4c 46 01 ... 28 00` → **32-bit `ELF32` (`EM_ARM`)**
- `tz` (`p7`): `7f 45 4c 46 02 ... b7 00` → **64-bit `ELF64` (`EM_AARCH64`)!**
- `hyp` (`p8`): All zeros (empty — no hypervisor, so Linux boots directly into `EL1`, which also explains why `kvm: HYP mode not available` appears harmlessly in `dmesg`).
- `cmnlib` (`p13`): `ELF32`; `cmnlib64` (`p14`): Empty.

**Conclusion**: Because `tz` is 64-bit `ELF64`, our phone **100% supports booting 64-bit `aarch64` mainline Linux!**

---

## 1.3 How We Mapped Every Chip Inside the Phone

We combined **two sources of truth**—live inspection on the real phone and Samsung's published GPL downstream kernel source (`3.18.120`):

### Source A: Live Device Introspection (via TWRP / Android ADB)
1. **Exact Board Revision**: Samsung sells multiple regional hardware revisions of the J2 Pro 2018 (`r00` through `r04`, EUR/MEA/CHN). We checked `/proc/cmdline` and `getprop` on the live phone:
   - Model: `SM-J250Y` (`j2y18lte`), CSC `ITV`, Bootloader `J250YXXU2ASG1`.
   - Hardware revision: **Rev04** (`qcom,board-id = <8 4>`).
2. **Exact RAM & Storage**:
   - `MemTotal`: `1375904 kB` under Android → **1.5 GiB LPDDR3**.
   - eMMC: Samsung `QE66MB`, `30,777,311` sectors × 512 B = **14.67 GiB** (`mmcblk0`), plus microSD slot (`mmcblk1`).
3. **Exact Display Panel**: Even within one model, Samsung sometimes swaps LCD/AMOLED suppliers. Checking `dmesg` / `lk2nd` gave us the exact panel string: `ss_dsi_panel_EA8061S_AMS498QV01_QHD`.

### Source B: Reading Samsung's Downstream Device Tree (`3.18.120`)
Samsung is legally required under the GPLv2 to publish the Linux kernel source for its phones. Inside `j2y18lte-kernel-upstream/arch/arm/boot/dts/samsung/msm8917/`, we traced the exact include chain for our board (`msm8917-sec-j2y18lte-eur-open-r04.dts`):

```
msm8917-sec-j2y18lte-eur-open-r04.dts
 └── msm8917-sec-j2y18lte-mea-open-r04.dtsi
      ├── msm8917-sec-lte-common.dtsi            (reserved memory map!)
      ├── msm8917-pinctrl-sec-j2y18lte-...r04.dtsi (exact GPIO numbers!)
      ├── msm8917-j2y18lte-sm5703.dtsi           (SM5703 PMIC + MUIC + 6 regulators!)
      ├── msm8917-sec-j2y18lte-battery-common.dtsi (SM5703 fuel gauge @ 0x71!)
      └── msm8917-sec-j2y18lte-display-r02.dtsi
           └── dsi_panel_EA8061S_AMS498QV01_qHD_octa_video.dtsi (AMOLED timings & init!)
```

From those files, we compiled our master blueprint: [`docs/HARDWARE-MANIFEST.md`](../docs/HARDWARE-MANIFEST.md). Every single peripheral—chip part number, I2C address, GPIO interrupt pin, power supply rail, and reserved RAM region—was verified against this manifest before touching mainline Linux.

---

## 1.4 The Partition Table & Golden Safety Rules

Using `sgdisk -p /dev/block/mmcblk0` in TWRP, we inspected all 48 GPT partitions:

```
Sector 0       .. 33         : Primary GPT Header & Partition Table
Sector 8192    .. 638975     : mmcblk0p1  .. mmcblk0p44  (312 MiB)  ◄── SACRED! NEVER TOUCH!
                               (sbl1, aboot, tz, efs/IMEI, modemst1/2, fsg, fsc,
                                persist, boot [p23], recovery [p24], dsp [p41],
                                modem [p42], apnhlos [p43], ...)
Sector 638976  .. 30777303   : mmcblk0p45 .. mmcblk0p48  (14.37 GiB) ◄── 100% CONTIGUOUS ANDROID DATA
                               p45 system   :  3352 MiB
                               p46 cache    :   200 MiB
                               p47 hidden   :    60 MiB
                               p48 userdata : 11104 MiB
```

### Mandatory Backups Taken Before Any Modification
1. **Raw Primary GPT** (`dd if=/dev/block/mmcblk0 of=gpt-primary.bin bs=512 count=34`) + full `sgdisk --backup=gpt-sgdisk-original.bin`.
2. **Unique Radio/Identity Partitions** (SHA-256 verified): `efs` (`p22`), `modemst1` (`p19`), `modemst2` (`p20`), `fsg` (`p10`), `fsc` (`p28`), `persist` (`p30`).
3. **Stock Boot/Recovery & Factory Firmware**: `SM-J250Y-boot-stock.img`, `SM-J250Y-recovery-stock.img`, TWRP 3.7.0, and the full Odin factory zip.
4. **Firmware Blobs**:
   - 268 files from `apnhlos` (`p43`: `wcnss.*`, `venus.*`, TZ apps).
   - 37 files from `modem` (`p42`: `modem.*`, `adsp.*`, `mba.mbn`).
   - **Crucial catch later**: Before ever wiping Android `system` (`p45`), we mounted `p45` read-only and archived `/etc/firmware/`—which contained `a300_pfp.fw`, `a300_pm4.fw` (Adreno 308 GPU firmware), and `wlan/prima/WCNSS_qcom_wlan_nv.bin` (Wi-Fi calibration)! Without that backup, erasing Android `system` would have lost our GPU and Wi-Fi NV blobs.

> **Security & Privacy Rule**: Never commit `efs`, `modemst*`, IMEI backups, or proprietary Qualcomm firmware binaries into a public Git repository. Keep them in an excluded local `backup/` directory.

---

## 1.5 Lab 1 & Check-Your-Understanding Questions

### Hands-On Lab 1
1. Open [`docs/HARDWARE-MANIFEST.md`](../docs/HARDWARE-MANIFEST.md) and trace how the **STK3013 proximity sensor** gets both power and communication: which I2C bus is it on, what is its 7-bit address, which GPIO handles its interrupt, and which *two* voltage rails power it?
2. On your own Linux PC, run `readelf -h /bin/ls` and compare the `Class` and `Machine` fields with our raw `ELF32` vs `ELF64` hex inspection of `aboot` and `tz`.

### Review Questions
1. Why is it impossible for Linux to auto-discover the Imagis touchscreen or SM5703 PMIC on an ARM smartphone the way it discovers a USB mouse or PCIe GPU on a PC?
2. Suppose `aboot` is 32-bit and `tz` is also 32-bit on another Qualcomm phone. Could that phone boot a 64-bit `aarch64` kernel? Why or why not?
3. Why did we verify that `p45`–`p48` were **contiguous** sectors before planning our storage merge? What would happen if `modem` (`p42`) sat between `system` and `userdata`?
