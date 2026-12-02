# Module 7: Safe GPT Repartitioning & Standalone postmarketOS Edge Phosh

> **Core Question**: *Android wastes 3.6 GiB on empty `system`, `cache`, and `hidden` partitions. How do we safely merge `p45`–`p48` into a clean 14.37 GiB Linux boot+root layout without touching `p1`–`p44`, install full postmarketOS Phosh natively, and make `lk2nd` boot it automatically on power-on?*

---

## 7.1 Designing a Clean Native GPT Layout for `lk2nd`

In Module 2 we read `lk2nd/lk2nd/boot/boot.c` and discovered a huge architectural win: `lk2nd` scans every leaf eMMC partition `>= 16 MiB`, mounts it as `ext2`, and looks for `/extlinux/extlinux.conf`.

That means we **don't** need a fragile nested MBR partition table inside Android's `userdata`! Instead, we replace Android's four contiguous user-area partitions (`p45`–`p48`, sectors `638976`..`30777303`, **14.37 GiB**) with **two native GPT partitions**:

```
BEFORE (Stock Android GPT, 48 partitions):
┌──────────────────────────────┬───────────┬───────┬────────┬───────────────────────┐
│ p1 .. p44 (312 MiB)          │ p45       │ p46   │ p47    │ p48                   │
│ Boot chain, EFS, Modem, etc. │ system    │ cache │ hidden │ userdata              │
│ Sectors 8192 .. 638975       │ 3352 MiB  │ 200M  │ 60M    │ 11104 MiB             │
└──────────────────────────────┴───────────┴───────┴────────┴───────────────────────┘

AFTER (postmarketOS Linux GPT, 46 partitions):
┌──────────────────────────────┬───────────────────┬────────────────────────────────┐
│ p1 .. p44 (312 MiB)          │ p45 (pmOS_boot)   │ p46 (pmOS_root)                │
│ 100% UNTOUCHED!              │ 256 MiB (ext2)    │ 14.12 GiB (ext4)               │
│ Sectors 8192 .. 638975       │ 638976 .. 1163263 │ 1163264 .. 30777303            │
└──────────────────────────────┴───────────────────┴────────────────────────────────┘
```

### Why `ext2` for `/boot` (`p45`) and `ext4` for `/` (`p46`)?
- `lk2nd`'s tiny embedded filesystem driver (`fs_mount(..., "ext2", ...)`) reads **`ext2`** reliably without needing full `ext4` journal replay or 64-bit metadata checksums.
- Linux mounts `/dev/mmcblk0p46` as **`ext4`** (`defaults,noatime`), giving us full journaling, crash recovery, and fast flash I/O across **14.12 GiB**.

### How We Repartitioned Safely (Zero Risk to `p1`–`p44`)
1. Verified we had BOTH `backup/gpt-primary.bin` (raw 34-sector dump) AND a complete `sgdisk --backup=backup/gpt-sgdisk-original.bin` + archived `/etc/firmware/` from `p45`.
2. Deleted *only* `p45`, `p46`, `p47`, `p48` with `sgdisk -d 48 -d 47 -d 46 -d 45`.
3. Created:
   - `p45` (`pmOS_boot`): sectors `638976`..`1163263` (256 MiB, type `8300` Linux filesystem).
   - `p46` (`pmOS_root`): sectors `1163264`..`30777303` (14.12 GiB, type `8300` Linux filesystem).
4. Ran **`sgdisk -v`** (GPT CRC & overlap verification) and **`sgdisk -p`** to prove `p1`–`p44` had identical start/end sectors and UUIDs!
5. Formatted `p45` with `mkfs.ext2 -L pmOS_boot` and `p46` with `mkfs.ext4 -L pmOS_root`.

---

## 7.2 Installing Full postmarketOS Edge Phosh Natively

Because postmarketOS is built directly on **Alpine Linux (`aarch64`)** plus the postmarketOS package repository (`mirror.postmarketos.org/postmarketos/master`), we installed the full **Phosh** mobile desktop (**895 packages**, `1.4 GiB` used, **`11.7 GiB` free!**) directly onto `/dev/mmcblk0p46`:

1. **Base OS + Mobile UI**: `postmarketos-base`, `postmarketos-ui-phosh` (`phoc` Wayland compositor, `phosh` shell, `phrog` lock screen, `squeekboard` on-screen keyboard, GNOME mobile apps).
2. **Qualcomm MSM89x7 SoC Integration (`soc-qcom-msm89x7`)**:
   - **Adreno 308 GPU Mesa quirks** (`a3xx-quirks.sh`, `adreno-quirks.sh`) for smooth Wayland rendering.
   - **Audio stack**: PipeWire + WirePlumber (`51-qcom.conf`) + `alsa-ucm-conf` + `q6voiced`.
   - **Cellular modem stack**: `rmtfs`, `qrtr-ns`, `tqftpserv`, `pd-mapper`, `ModemManager`, `NetworkManager`.
   - **Memory management**: **ZRAM** (`zstd` compressed RAM swap, `1966 MiB`) — critical on a 1.5 GiB RAM smartphone so Phosh + browser never hit OOM!
3. **Our Custom Kernel & Modules**:
   - Installed our compiled `7.1.3-msm89x7+` kernel (`/boot/vmlinuz`), Device Tree (`/boot/dtbs/qcom/msm8917-samsung-j2y18lte.dtb`), and all stripped loadable kernel modules (`13 MiB` ZSTD-compressed in `/usr/lib/modules/7.1.3-msm89x7+`, symlinked from `/lib/modules`).
   - Copied backed-up GPU (`qcom/a300_*.fw`) and Wi-Fi NV (`wlan/prima/WCNSS_qcom_wlan_nv.bin`) firmware into `/usr/lib/firmware/` (symlinked from `/lib/firmware`).
4. **Device Boot & Config Files** (all versioned in [`pmos/`](../pmos/)):
   - [`pmos/extlinux.conf`](../pmos/extlinux.conf) → tells `lk2nd` to load `/vmlinuz` + `/dtbs/qcom/msm8917-samsung-j2y18lte.dtb` with `root=/dev/mmcblk0p46 rw rootwait console=tty0`.
   - [`pmos/fstab`](../pmos/fstab) → mounts `/` (`ext4`) and `/boot` (`ext2`) by UUID.
   - [`pmos/deviceinfo`](../pmos/deviceinfo) → postmarketOS hardware metadata (`samsung-j2y18lte`).
   - [`pmos/05-j2y-firmware.start`](../pmos/05-j2y-firmware.start) → OpenRC local boot hook that mounts `p42`/`p43` read-only, symlinks `adsp`/`modem`/`venus` firmware, boots offline `remoteproc`s, and guarantees USB networking (`172.16.42.1`) stays reachable!
   - [`pmos/90-j2y-backlight.rules`](../pmos/90-j2y-backlight.rules) → lets the `video` group adjust OLED AID brightness from Phosh's Quick Settings slider.

---

## 7.3 What Happens Now When You Press Power

Disconnect the USB cable and press the Power button:

1. Samsung `aboot` → chainloads **`lk2nd`** from `boot` (`p23`).
2. `lk2nd` mounts `p45` (`pmOS_boot`, `ext2`), parses **`/extlinux/extlinux.conf`**, switches the Cortex-A53 cores to **64-bit AArch64**, and boots **Linux `7.1.3-msm89x7+`**.
3. Our **EA8061S** DRM driver initializes the 540×960 Super AMOLED display; **Adreno 308** accelerates the **`phoc`** Wayland compositor.
4. OpenRC starts `05-j2y-firmware.start` → mounts `p42`/`p43` read-only → starts **ADSP** (audio), **WCNSS** (`wlan0` + `hci0`), and **MPSS** (LTE modem `qrtr://0`).
5. **`phrog` / Phosh** appears on the AMOLED screen. Tapping PIN `147147` via our patched **IST3038H** touchscreen driver unlocks into a full 64-bit mobile Linux desktop with **11.7 GiB free space**!

---

## 7.4 Lab 7 & Review Questions

### Hands-On Lab 7
1. Read [`pmos/extlinux.conf`](../pmos/extlinux.conf) and [`pmos/fstab`](../pmos/fstab). Explain why `extlinux.conf` passes `root=/dev/mmcblk0p46 rw rootwait`, while `fstab` uses `UUID=...`.
2. Notice `extlinux.conf` does **not** specify an `INITRD` line! Why is our Linux `7.1.3` kernel able to mount `/dev/mmcblk0p46` directly without an initramfs? (Hint: check which storage and filesystem drivers we built as `=y`!)

### Review Questions
1. Why is **ZRAM** (`zstd` compressed swap in RAM) much better than a swap file on eMMC flash for a 1.5 GiB smartphone?
2. Why did we format `p45` (`/boot`) as `ext2` instead of `ext4`?
3. If a bad kernel update ever prevents `p45` from booting, how can you recover the phone in 30 seconds without losing any data on `p46`?
