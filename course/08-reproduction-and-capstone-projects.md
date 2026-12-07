# Module 8: End-to-End Reproduction Guide & Student Capstone Projects

> **Core Question**: *How can another student or developer reproduce this exact mainline Linux `7.1.3` + postmarketOS Phosh port on their own Samsung Galaxy J2 Pro 2018 (`SM-J250Y`), and what real open research/engineering projects remain?*

---

## 8.1 Repositories & Branches You Need

All open-source code for this port is published across three clean repositories:

| Repository | Branch / Link | Role |
|---|---|---|
| **`j2y18lte-linux`** (this repo) | `main` — https://github.com/udaravima/j2y18lte-linux | Coursework, hardware manifest, DTS, drivers, patches, postmarketOS configs, build scripts |
| **`lk2nd`** (fork + upstream PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790)) | `j2y18lte` — https://github.com/udaravima/lk2nd/tree/j2y18lte | Secondary bootloader (`lk2nd-msm8952`) with `j2y18lte` board definition |
| **`linux`** (msm89x7 7.1.3 fork) | `j2y18lte-7.1.3` — https://github.com/udaravima/linux/tree/j2y18lte-7.1.3 | Mainline Linux `7.1.3` with full `j2y18lte` support (`imagis.c` burst + suspend fixes, `abov_a96t316`, `sm5703-regulator` + charger + 5 V OTG + rear torch, `sm5703_fg`, `ea8061s` panel, `hi846.c` 4-lane 8 MP + reset fix, `dw9768` ZC535 VCM, and `s5k5e3yx` front camera driver) |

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

# Configure from pmaports msm89x7 config + j2y18lte fragment (includes CONFIG_VIDEO_HI846=m & CONFIG_VIDEO_S5K5E3YX=m)
mkdir -p linux-msm89x7-out
# (Copy base config-postmarketos-qcom-msm89x7.aarch64 → linux-msm89x7-out/.config,
#  merge j2y18lte-linux/config/kernel-j2y18lte.config.fragment)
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
4. Run [`scripts/deploy-to-device.sh`](../scripts/deploy-to-device.sh) (see [`docs/DEPLOY.md`](../docs/DEPLOY.md)) to install `Image.gz` → `/boot/vmlinuz`, `msm8917-samsung-j2y18lte.dtb` → `/boot/dtbs/qcom/`, stripped modules → `/usr/lib/modules/`, backed-up GPU & Wi-Fi NV blobs → `/usr/lib/firmware/`, ALSA UCM2 audio, dual-camera Megapixels config, PipeWire/WirePlumber user services, Server Mode, Rootless Podman prerequisites, and `pmos/` configs (updating the two UUIDs in `fstab` to match your newly formatted partitions!).
5. Reboot! `lk2nd` automatically detects `p45:/extlinux/extlinux.conf` and boots straight into **postmarketOS Edge Phosh**.

---

## 8.3 Open Student Capstone & Research Projects

This port already boots a usable Linux smartphone, which makes it an **ideal platform for undergraduate final-year capstones, OS lab assignments, or open-source kernel contributions**. Here are five concrete, well-scoped projects ranked from beginner to advanced:

### Capstone 1 (Beginner–Intermediate): AMOLED MTP Smart-Dimming, HBM & ACL (`EA8061S`)
- **Current state**: The Super AMOLED panel (`panel-samsung-ea8061s-ams498qv01.c`) supports full cold power-on/unblank recovery and 62-step candela/AID/ELVSS brightness dimming (`0..255`) using the factory 360-nit `0xCA` gamma table (combining our full-init panel sequence with community brightness updates from `youheng7185/linux_j2y18lte`).
- **Open problem**: Read per-panel factory MTP calibration bytes (`0xC8` over MIPI-DSI read) to implement Samsung's per-candela smart-dimming gamma interpolation (replacing the fixed 360-nit curve), plus optional High Brightness Mode (HBM, 500 nit) and Automatic Current Limiting (ACL) sysfs/DRM properties.
- **Deliverable**: Color-accurate low-nit OLED gamma calibration and HBM outdoor mode.

### Capstone 2 (Intermediate): Clean SM5703 MFD Split & Programmable Current Limits
- **Current state**: Our unified `sm5703-regulator.c` already drives all 6 voltage rails, the rear torch LED (`/sys/class/leds/white:torch`), 5 V / 0.9 A USB OTG VBUS boost (`sm5703_vbus`), and `/sys/class/power_supply/sm5703-charger` (`nCHG` GPIO 129 hardware charge pause used by Server Mode's 80% battery protection), alongside `sm5703_fg.c` and `extcon-sm5502`.
- **Open problem**: Refactor the monolithic `sm5703-regulator.c` into an upstream-ready Linux MFD (`drivers/mfd/sm5703.c`) with separate regulator, charger (auto-tuning 500 mA USB SDP vs. 1000 mA wall DCP current limits from MUIC extcon notifications), and flash/torch LED child cells + YAML DT bindings.
- **Deliverable**: Upstream-submittable MFD + regulator + charger + LED driver series.

### Capstone 3 (Intermediate): Deep Power Profiling & Suspend Optimization
- **Current state**: `s2idle` suspend/resume is **working** after we fixed an upstream Linux `7.1.3` NULL-pointer dereference in `imagis.c` (`patches/imagis-fix-suspend-null-deref.patch`), achieving `90 ms` suspend, `185 ms` resume, and automatic Wi-Fi reconnect in `1 s`.
- **Open problem**: Use `sm5703_fg`'s live microamp telemetry (`current_now`) to benchmark active vs. screen-off vs. `s2idle` vs. Server Mode power draw; hunt down any residual wakeup sources or idle power leaks (e.g., add proper runtime-PM regulator handling to upstream `drivers/iio/light/stk3310.c` instead of `regulator-always-on`).
- **Deliverable**: Quantitative mW power benchmark report + upstream `stk3310` regulator/runtime-PM patch.

### Capstone 4 (Advanced): `libcamera` SoftISP Contrast-Detection Autofocus (CDAF) & GPU Debayering
- **Current state**: **Both** cameras stream at full resolution — Rear 8 MP **SK Hynix `HI-846`** (`3264×2448@30fps` over 4 MIPI lanes + **ZC535** VCM autofocus wired on `0x0c` via `dw9768` + `lens-focus`) and Front 5 MP **Samsung `S5K5E3YX`** (`2576×1932@30fps`), with `libcamera` tuning profiles (`hi846.yaml`, `s5k5e3yx.yaml`) and dual-camera Megapixels (see **[Module 9](09-cameras-mipi-csi2-and-v4l2.md)**).
- **Open problem**:
  1. Implement Contrast-Detection Autofocus (CDAF) in `libcamera`'s `softisp` IPA (driving our already-working `dw9768` `V4L2_CID_FOCUS_ABSOLUTE` lens subdev) or build a userspace autofocus helper for Megapixels.
  2. Calibrate per-sensor `hi846` and `s5k5e3yx` Color Correction Matrices (CCM) against a ColorChecker chart and profile GPU vs. CPU debayering throughput on Adreno 308.
- **Deliverable**: Real-time tap-to-focus / continuous autofocus in Linux camera apps + measured color accuracy & FPS report.

### Capstone 5 (Community / Open Source): Full Upstreaming & postmarketOS Packaging
- **Current state**: `lk2nd` PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790) is open; 4-commit PR branch `pr/youheng-j2y18lte-fixes` is pushed; kernel commits are live on GitHub (`udaravima/linux`).
- **Open problem**:
  1. Submit **three real upstream Linux kernel bug fixes** to mailing lists:
     - `imagis.c` **IST3038H burst-access fix** (`patches/imagis-ist3038h-burst-coord.patch`) + **missing `i2c_set_clientdata()` suspend NULL-deref fix** (`patches/imagis-fix-suspend-null-deref.patch`) → `linux-input`.
     - `hi846.c` **`pm_runtime_get_if_in_use()` positive return + 4-lane 8 MP + reset-timing fix** (`patches/hi846-fix-streaming-and-4lane.patch`) & `s5k5e3yx.c` → `linux-media`.
  2. Submit the `j2y18lte` kernel commits to **https://codeberg.org/msm89x7-mainline/linux/** (upstream `msm89x7` kernel).
  3. Open a Merge Request on **https://gitlab.postmarketos.org/postmarketOS/pmaports** adding `device-samsung-j2y18lte` so anyone can install postmarketOS with `pmbootstrap init`!

---

## Final Thought for Students

If you take one lesson away from this entire port, let it be this: **modern operating systems and hardware are never magic.** Every "black box" on a smartphone—from a blue-frozen OLED panel to a touchscreen stuck at `(33, 264)` to a 90 MiB LTE modem co-processor—yields to patient observation, reading the data sheets and logs carefully, forming one testable hypothesis at a time, and backing up before you touch flash.
