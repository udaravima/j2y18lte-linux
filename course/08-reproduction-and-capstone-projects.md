# Module 8: End-to-End Reproduction Guide & Student Capstone Projects

> **Core Question**: *How can another student or developer reproduce this exact mainline Linux `7.1.3` + postmarketOS Phosh port on their own Samsung Galaxy J2 Pro 2018 (`SM-J250Y`), and what real open research/engineering projects remain?*

---

## 8.1 Repositories & Branches You Need

All open-source code for this port is published across three clean repositories:

| Repository | Branch / Link | Role |
|---|---|---|
| **`j2y18lte-linux`** (this repo) | `main` — https://github.com/udaravima/j2y18lte-linux | Coursework, hardware manifest, DTS, drivers, patches, postmarketOS configs, build scripts |
| **`lk2nd`** (fork + upstream PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790)) | `j2y18lte` — https://github.com/udaravima/lk2nd/tree/j2y18lte | Secondary bootloader (`lk2nd-msm8952`) with `j2y18lte` board definition |
| **`linux`** (msm89x7 7.1.3 fork) | `j2y18lte-7.1.3` — https://github.com/udaravima/linux/tree/j2y18lte-7.1.3 | Mainline Linux `7.1.3` with 5 signed-off atomic commits (apply `patches/imagis-ist3038h-burst-coord.patch` + `mount-matrix` from `dts/msm8917-samsung-j2y18lte.dts`) |

---

## 8.2 Step-by-Step Reproduction Cookbook

### Prerequisites (Ubuntu / Debian Host PC)
```bash
sudo apt install gcc-aarch64-linux-gnu gcc-arm-linux-gnueabi \
    bc bison flex libssl-dev device-tree-compiler android-sdk-libsparse-utils \
    mkbootimg adb fastboot git cpio gzip gdisk
```

### Phase A: Safety Backups (From TWRP Recovery — DO NOT SKIP!)
1. Unlock OEM & flash **TWRP 3.7.0** to `recovery` (`mmcblk0p24`) via Odin/Heimdall.
2. Boot TWRP (`Vol Up + Home + Power`) and back up to your PC via `adb pull` / `adb shell`:
   - Raw GPT: `dd if=/dev/block/mmcblk0 bs=512 count=34` + `sgdisk --backup=gpt-sgdisk-original.bin /dev/block/mmcblk0`
   - Factory radio/identity partitions: `efs` (`p22`), `modemst1` (`p19`), `modemst2` (`p20`), `fsg` (`p10`), `fsc` (`p28`), `persist` (`p30`)
   - Stock `boot` (`p23`) and `recovery` (`p24`)
   - Firmware blobs:
     - `/dev/block/mmcblk0p42` (`modem`) → `image/*` (`adsp.*`, `modem.*`, `mba.mbn`)
     - `/dev/block/mmcblk0p43` (`apnhlos`) → `image/*` (`wcnss.*`, `venus.*`)
     - `/dev/block/mmcblk0p45` (`system`) → `/etc/firmware/` (**especially `a300_pfp.fw`, `a300_pm4.fw`, and `wlan/prima/WCNSS_qcom_wlan_nv.bin`!**)
3. Verify `tz` (`p7`) is `ELF64` (`02` at byte 4, `b7 00` at bytes 18–19) before proceeding.

### Phase B: Build & Flash `lk2nd` to `boot` (`p23`)
```bash
git clone -b j2y18lte https://github.com/udaravima/lk2nd.git
make -C lk2nd TOOLCHAIN_PREFIX=arm-linux-gnueabi- lk2nd-msm8952 -j$(nproc)
```
Flash `lk2nd/build-lk2nd-msm8952/lk2nd.img` to `boot` (`mmcblk0p23`) from TWRP (`dd`), keeping TWRP on `recovery` (`p24`). Reboot normally → you should land in `lk2nd` Fastboot and see:
```bash
fastboot getvar lk2nd:compatible   # samsung,j2y18lte
fastboot getvar lk2nd:panel        # ss_dsi_panel_EA8061S_AMS498QV01_QHD
```

### Phase C: Build Mainline Linux `7.1.3` (`arm64`)
```bash
git clone -b j2y18lte-7.1.3 https://github.com/udaravima/linux.git linux-msm89x7
git clone https://github.com/udaravima/j2y18lte-linux.git

# Apply latest touchscreen burst-coord fix & accelerometer mount-matrix
git -C linux-msm89x7 apply ../j2y18lte-linux/patches/imagis-ist3038h-burst-coord.patch
cp j2y18lte-linux/dts/msm8917-samsung-j2y18lte.dts linux-msm89x7/arch/arm64/boot/dts/qcom/

# Configure from pmaports msm89x7 config + j2y18lte fragment
mkdir -p linux-msm89x7-out
# (Copy base config-postmarketos-qcom-msm89x7.aarch64 → linux-msm89x7-out/.config,
#  merge j2y18lte-linux/config/kernel-j2y18lte.config.fragment, disable DEBUG_INFO_BTF)
make -C linux-msm89x7 O=../linux-msm89x7-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -C linux-msm89x7 O=../linux-msm89x7-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) \
    Image.gz modules qcom/msm8917-samsung-j2y18lte.dtb
```

### Phase D: Test-Boot via USB RNDIS Initramfs
1. Extract Alpine 3.21 `aarch64` minirootfs into `alpine-minirootfs/root/`, copy `j2y18lte-linux/initramfs/init`, and place `a300_*.fw` + `wcnss.*` + `WCNSS_qcom_wlan_nv.bin` in `lib/firmware/`.
2. Pack and RAM-boot with [`scripts/build-and-pack.sh`](../scripts/build-and-pack.sh):
   ```bash
   fastboot boot boot-alpine-7.1.3.img
   ```
3. Configure your host USB interface (`enx025a25010001`) to static `172.16.42.2/24`, then connect:
   ```bash
   nc 172.16.42.1 2323
   ```
4. Verify display, touchscreen (`evtest`), battery (`/sys/class/power_supply/sm5703-battery/uevent`), Wi-Fi (`wlan0`), Bluetooth (`hci0`), audio (`/proc/asound/cards`), and modem (`remoteproc2`).

### Phase E: Merge `p45`–`p48` & Install Standalone postmarketOS Phosh
1. From TWRP or the live RAM-booted Linux shell (with `p45`–`p48` unmounted):
   - Delete `p45`–`p48` only; create `p45` (`pmOS_boot`, 256 MiB, `ext2`) and `p46` (`pmOS_root`, remaining 14.12 GiB, `ext4`).
   - Run `sgdisk -v /dev/mmcblk0` and double-check `p1`–`p44` are untouched!
2. Mount `p46` at `/mnt/root` and `p45` at `/mnt/root/boot`.
3. Bootstrap Alpine Edge + postmarketOS Edge (`postmarketos-base`, `postmarketos-ui-phosh`, `soc-qcom-msm89x7`, `openssh`, `zram-init`).
4. Install `Image.gz` → `/boot/vmlinuz`, `msm8917-samsung-j2y18lte.dtb` → `/boot/dtbs/qcom/`, stripped modules → `/usr/lib/modules/`, backed-up GPU & Wi-Fi NV blobs → `/usr/lib/firmware/`, and copy the 5 config files from [`pmos/`](../pmos/) (updating the two UUIDs in `fstab` to match your newly formatted partitions!).
5. Reboot! `lk2nd` automatically detects `p45:/extlinux/extlinux.conf` and boots straight into **postmarketOS Edge Phosh**.

---

## 8.3 Open Student Capstone & Research Projects

This port already boots a usable Linux smartphone, which makes it an **ideal platform for undergraduate final-year capstones, OS lab assignments, or open-source kernel contributions**. Here are five concrete, well-scoped projects ranked from beginner to advanced:

### Capstone 1 (Beginner–Intermediate): ALSA UCM2 Audio Profile Tuning
- **Current state**: QDSP6 `adsp` and PM8937 WCD codec bind cleanly (`card 0 [samsungj2y18lte]`), and headset jack detection works (`input6`).
- **Open problem**: Speaker, earpiece, headphones, and internal/headset microphones need calibrated ALSA mixer paths (`UCM2` config) and voice-call routing (`q6voiced`).
- **Deliverable**: Test mixer controls with `alsamixer` / `amixer` / `aplay`, author a `samsung-j2y18lte` UCM2 profile, and submit a PR to `msm89x7-mainline/alsa-ucm-conf`.

### Capstone 2 (Intermediate): SM5703 Charger & Rear Flash LED Drivers
- **Current state**: Our `sm5703-regulator.c` controls all 6 voltage rails and `sm5703_fg.c` reads live battery telemetry, while `extcon-sm5502` detects USB/charger plug events.
- **Open problem**: Add charging current control (500 mA USB SDP vs. 1000 mA wall DCP, charge termination, OTG 5 V boost mode) and rear camera LED torch/flash support (`SM5703_FLED` on GPIOs 33/34), refactoring `sm5703` into a clean Linux MFD (`drivers/mfd/sm5703.c`) with child regulator, charger, and LED cells.
- **Deliverable**: Unified MFD + regulator + charger + LED driver series aligned with upstream Linux DT bindings.

### Capstone 3 (Intermediate): Power Management & Deep Suspend Profiling
- **Current state**: Device boots and runs Phosh smoothly, and `sm5703_fg` exposes live microamp discharge current (`current_now`).
- **Open problem**: Measure active vs. screen-off vs. deep-suspend (`mem`) current draw, identify wakeup blockers or non-gating regulators (e.g., can `sm5703_ldo1` and `pm8937_l17` be dynamically powered by `stk3310` instead of `regulator-always-on`?), and add regulator support to upstream `drivers/iio/light/stk3310.c`!
- **Deliverable**: Quantitative power benchmark report (mW per subsystem) + upstream patch adding optional regulator handling to `stk3310.c`.

### Capstone 4 (Advanced): Camera Subsystem Bring-Up (`qcom-camss` + `S5K5E3YX`)
- **Current state**: Hardware manifest identifies front sensor `S5K5E3YX` (5 MP) and rear autofocus actuator `ZC535` on Qualcomm CCI I2C + MIPI-CSI2.
- **Open problem**: Wire Qualcomm's `camss` pipeline, CCI bus, sensor power/clocks/reset GPIOs, and test raw capture via V4L2 (`media-ctl`, `v4l2-ctl`) and `libcamera` / Megapixels.
- **Deliverable**: Working front/rear camera preview in Linux + DT bindings & sensor driver patches.

### Capstone 5 (Community / Open Source): Full Upstreaming & postmarketOS Packaging
- **Current state**: `lk2nd` PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790) is open; kernel commits are signed off on GitHub (`udaravima/linux`).
- **Open problem**:
  1. Submit the `imagis.c` **IST3038H burst-access bug fix** (`patches/imagis-ist3038h-burst-coord.patch`) directly to the upstream Linux kernel `linux-input` mailing list—fixing IST3038H touchscreens for *every* Linux user worldwide!
  2. Submit the `j2y18lte` kernel commits to **https://codeberg.org/msm89x7-mainline/linux/** (upstream `msm89x7` kernel).
  3. Open a Merge Request on **https://gitlab.postmarketos.org/postmarketOS/pmaports** adding `device-samsung-j2y18lte` so anyone can install postmarketOS with `pmbootstrap init`!

---

## Final Thought for Students

If you take one lesson away from this entire port, let it be this: **modern operating systems and hardware are never magic.** Every "black box" on a smartphone—from a blue-frozen OLED panel to a touchscreen stuck at `(33, 264)` to a 90 MiB LTE modem co-processor—yields to patient observation, reading the data sheets and logs carefully, forming one testable hypothesis at a time, and backing up before you touch flash.
