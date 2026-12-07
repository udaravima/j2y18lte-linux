# Deploying Mainline Linux & postmarketOS to a Fresh SM-J250Y (`j2y18lte`)

This guide takes a stock **Samsung Galaxy J2 Pro 2018 (`SM-J250Y`, EUR Open Rev04)** all the way to a standalone **64-bit mainline Linux `7.1.3` + postmarketOS Edge Phosh** installation on the merged 14.37 GiB eMMC layout.

> **Golden Safety Rule**: **NEVER** touch, format, resize, or erase `mmcblk0p1` through `mmcblk0p44` (`sbl1`..`tz`, `efs`/IMEI, `modemst1/2`, `fsg`, `fsc`, `persist`, `dsp`, `modem`, `apnhlos`). Always keep TWRP on `recovery` (`p24`) as a permanent rescue shell.

---

## 1. Host Prerequisites

On a Linux x86_64 host:
```bash
sudo apt install git bc bison flex libssl-dev make gcc-aarch64-linux-gnu \
  android-sdk-libsparse-utils mkbootimg adb fastboot heimdall-flash cpio gzip
```

Clone this repository:
```bash
git clone git@github.com:udaravima/j2y18lte-linux.git
cd j2y18lte-linux
```

---

## 2. Unlock Bootloader, Flash TWRP (`p24`) & `lk2nd` (`p23`)

1. Enable **OEM Unlocking** in Android Developer Options, boot to Download Mode (`Vol- + Home + Power`), and flash **TWRP 3.7.0 (`j2y18lte`)** to `RECOVERY` (`mmcblk0p24`) via Heimdall or Odin.
2. Build `lk2nd-msm8952` (with `patches/lk2nd-j2y18lte.patch` applied, or from the upstream PR `msm8916-mainline/lk2nd#790`):
   ```bash
   make TOOLCHAIN_PREFIX=arm-none-eabi- lk2nd-msm8952
   ```
3. Boot into TWRP (`Vol+ + Home + Power`), back up stock `boot` (`p23`), and flash `lk2nd.img` to `boot` (`p23`):
   ```bash
   adb shell dd if=/dev/block/mmcblk0p23 of=/tmp/boot-stock.img
   adb pull /tmp/boot-stock.img ./backup/
   adb push build-lk2nd-msm8952/lk2nd.img /tmp/
   adb shell dd if=/tmp/lk2nd.img of=/dev/block/mmcblk0p23
   ```
4. Reboot normally — `lk2nd` should show fastboot mode and detect `samsung,j2y18lte` + `ss_dsi_panel_EA8061S_AMS498QV01_QHD`.

---

## 3. Mandatory Backups (Before Repartitioning!)

Boot into **TWRP** and pull:
1. **Full GPT backup** (for instant restore if ever needed):
   ```bash
   mkdir -p backup/firmware-system
   adb shell sgdisk --backup=/tmp/gpt-original.bin /dev/block/mmcblk0
   adb pull /tmp/gpt-original.bin backup/
   ```
2. **Proprietary GPU & Wi-Fi NV blobs** from stock Android `system` (`p45`) — these are lost once `p45`–`p48` are merged:
   ```bash
   adb shell "mount -o ro /dev/block/mmcblk0p45 /system"
   adb pull /system/etc/firmware/a300_pm4.fw backup/firmware-system/
   adb pull /system/etc/firmware/a300_pfp.fw backup/firmware-system/
   adb pull /system/etc/firmware/wlan/prima/WCNSS_qcom_wlan_nv.bin backup/firmware-system/
   adb shell "umount /system"
   ```
   *(Modem, ADSP, WCNSS, and Venus firmware live safely on `p42` `modem` and `p43` `apnhlos`, which are never modified.)*

---

## 4. Build Mainline Linux `7.1.3` Kernel, DTB & Modules

Clone the kernel fork (or `msm89x7-mainline/linux` + apply `patches/`, `drivers/`, `dts/`):
```bash
git clone -b j2y18lte-7.1.3 https://github.com/udaravima/linux.git ../linux-msm89x7
mkdir -p ../linux-msm89x7-out ../modules-out

# Configure (starting from pmaports config-postmarketos-qcom-msm89x7.aarch64 + config/kernel-j2y18lte.config.fragment)
make -C ../linux-msm89x7 O=../linux-msm89x7-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) \
  Image.gz qcom/msm8917-samsung-j2y18lte.dtb modules

make -C ../linux-msm89x7 O=../linux-msm89x7-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  INSTALL_MOD_PATH=../modules-out INSTALL_MOD_STRIP=1 modules_install
```

---

## 5. Safely Merge `p45`–`p48` into `pmOS_boot` + `pmOS_root`

Boot into **TWRP** and verify that `p44` (`reserved2`) ends at sector `638975` and `p45`–`p48` span `638976`–`30777303`:
```bash
adb shell sgdisk -p /dev/block/mmcblk0 | tail -n 10
```

Only if `p44` ends at `638975`, merge **ONLY `p45`–`p48`**:
```bash
adb shell "sgdisk -d 48 -d 47 -d 46 -d 45 \
  -n 45:638976:1163263 -c 45:pmOS_boot \
  -n 46:1163264:30777303 -c 46:pmOS_root \
  /dev/block/mmcblk0"
adb shell "sgdisk -v /dev/block/mmcblk0"
adb shell "mke2fs -t ext2 -L pmOS_boot /dev/block/mmcblk0p45"
adb shell "mke2fs -t ext4 -L pmOS_root /dev/block/mmcblk0p46"
```

---

## 6. Install postmarketOS Edge Phosh & Apply Device Overlay

1. Boot the Alpine live USB-RNDIS image (`fastboot boot ../boot-alpine-7.1.3.img`), connect over USB (`172.16.42.1:2323`), and mount `p46` → `/mnt/root` and `p45` → `/mnt/root/boot`.
2. Bootstrap Alpine Edge + postmarketOS Edge repositories into `/mnt/root` using `apk.static --root /mnt/root --initdb` and install the core Phosh stack (`postmarketos-base`, `postmarketos-ui-phosh`, `phrog`, `phosh-osk-stevia`, `calls`, `chatty`, `megapixels`, `snapshot`, `pipewire`, `pipewire-openrc`, `pipewire-spa-libcamera`, `wireplumber`, `wireplumber-openrc`, `pulseaudio-wireplumber`, `libcamera-tools`, `libcamera-ipa`, `libcamera-gstreamer`, `v4l-utils`, `networkmanager`, `modemmanager`, `rmtfs`, `q6voiced`, `iio-sensor-proxy`, `alsa-ucm-conf`, `openssh-server-pam`, `sudo`, `zram-init`, etc.).
3. Deploy the kernel, DTB, modules, backed-up firmware, `deviceinfo`, UCM2 audio, Megapixels camera config (`samsung,j2y18lte.conf`, `Rotate: 270;`), `j2y-remoteproc`, `fstab`, `extlinux.conf`, udev rules (including masking `20-imagis-input.rules`), PipeWire/WirePlumber user runlevel links, rootless Podman prerequisites, and `msm-modem-wwan-port` fix using:
   ```bash
   ./scripts/deploy-to-device.sh --root /mnt/root --boot /mnt/root/boot \
     --firmware-dir ../backup/firmware-system
   ```
   *(Make sure `/etc/fstab` UUIDs match `blkid /dev/mmcblk0p45` and `/dev/mmcblk0p46` on the new device!)*
4. Create user `user` (groups `wheel,audio,video,input,netdev,plugdev,feedbackd`), set a PIN/password (replace any demo PIN immediately!), add `greetd` to `input` & `video`, symlink `/lib/firmware -> /usr/lib/firmware` and `/lib/modules -> /usr/lib/modules`, and enable OpenRC services (`j2y-remoteproc`, `cgroups`, `local`, `rmtfs`, `msm-modem-uim-selection`, `msm-modem-wwan-port`, `modemmanager`, `networkmanager`, `bluetooth`, `elogind`, `greetd`, `iio-sensor-proxy`, `q6voiced`, `sshd`, `zram-init`).
5. Unmount cleanly and reboot — `lk2nd` automatically loads `/extlinux/extlinux.conf` from `p45` and boots straight into Phosh!
6. *(Temporary workaround while `s2idle` resume is WIP)* After first login in Phosh, disable automatic battery suspend so the device does not hang after 15 minutes of idle:
   ```bash
   gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type nothing
   ```

---

## 7. Updating an Already-Running Device Over SSH

To push a rebuilt kernel, DTB, UCM2 profile, Megapixels config, Server Mode scripts, or OpenRC scripts directly to a running J2Y over Wi-Fi or USB SSH:
```bash
./scripts/deploy-to-device.sh --ssh user@192.168.11.230
```

---

## 8. Server Mode (Single-Trigger GUI-Off & AMOLED Status Monitor)

`deploy-to-device.sh` installs `server-mode` (`/usr/local/bin/j2y-server-mode`) along with a **Server Mode** launcher icon in Phosh and a passwordless `sudoers` rule (`/etc/sudoers.d/zz-j2y-server-mode`).

- **Enter Server Mode** (stops `greetd`/Phosh + desktop daemons, frees **~550 MiB** of RAM leaving **~900+ MiB available**, keeps SSH/Wi-Fi/USB/firewall/swap intact, and launches a ~2 MiB AMOLED console dashboard on `/dev/tty8` under `elogind-inhibit`):
  - Tap **Server Mode** in the Phosh app grid, or run `server-mode on` (or `server-mode on --blank` to start with the AMOLED screen off).
- **Hardware keys while in Server Mode**:
  - **Power (short press)**: Toggle AMOLED screen ON / OFF (triggers on key release with `FB_BLANK_POWERDOWN` so the VT console does not wake the panel back up; does not power off the phone).
  - **Vol+ / Vol-**: Cycle through **Full** (Overview), **Ports** (dedicated full-screen list of up to 30 listening sockets), and **Minimal** status views.
  - **Hold Home (2 s)**: Exit Server Mode and restore Phosh GUI on `tty7`.
- **CLI triggers** (no `sudo` password prompt):
  ```bash
  server-mode toggle              # Switch GUI <-> Server Mode
  server-mode on [--blank] [--charge-limit 80|--no-charge-limit]
                                  # Stop GUI, free RAM, show dashboard (80% charge protection by default)
  server-mode off                 # Stop dashboard, resume normal charging, restore Phosh GUI
  server-mode screen [on|off|toggle]
  server-mode view [full|ports|minimal]
  server-mode charge-limit [on|off|status|<40-95>]
                                  # Pause charging above limit (5% hysteresis) via SM5703 charger
  server-mode status              # Show current mode, RAM, charge limit, and IPs
  ```

---

## 9. Rootless Podman Containers

Our custom `7.1.3-msm89x7+` kernel enables all required container namespaces (`USER_NS`, `PID_NS`, `NET_NS`, `IPC_NS`, `UTS_NS`, `SECCOMP`), `cgroup2`, native `overlayfs`, `tun`, `veth`, `bridge`, and `nf_tables`. `deploy-to-device.sh` configures the userspace prerequisites automatically:

- Adds `user:100000:65536` to `/etc/subuid` and `/etc/subgid`.
- Adds `tun` and `overlay` to `/etc/modules`.
- Installs `/etc/local.d/10-podman-rshared.start` (`mount --make-rshared /`) and enables `cgroups` + `local` in the `default` runlevel.

Install and verify rootless Podman on the phone:
```bash
sudo apk add podman
podman system migrate
podman run --rm docker.io/library/alpine:latest uname -a
```
*(Combine with `server-mode on` to free ~550 MiB of GUI RAM for running containerized services!)*

---

## 10. Camera Portal (PipeWire) & `apk` Kernel-Safety Rules

- **GNOME Camera (`snapshot`) & PipeWire**: `snapshot` requests the camera via `xdg-desktop-portal` → PipeWire (`pipewire-spa-libcamera`) → WirePlumber → `libcamera`. `deploy-to-device.sh` enables the OpenRC user services `dbus`, `pipewire`, and `wireplumber` in `~/.config/rc/runlevels/default`, and patches two upstream Alpine OpenRC bugs (`/etc/user/init.d/wireplumber` `depends()` → `depend()` + `need pipewire`, and `/etc/user/init.d/pipewire` `want wireplumber` → `before wireplumber`) so OpenRC does not hit a circular dependency and skip `wireplumber` at login. Because `pulseaudio-wireplumber` ships `51-pulseaudio.conf` (`hardware.audio = disabled`), PipeWire handles video/camera streams without conflicting with PulseAudio/QDSP6 audio.
- **Programming Sensors, Camera & Media**: See **[Hardware Sensors, Camera & Media Guide](HARDWARE-API.md)** for Python/Bash examples (`libcamerasrc` + OpenCV, IIO accelerometer/light/proximity, battery, thermals, LEDs, haptics, and `evdev`).

> **Important `apk` Safety Warning**:
> - **NEVER** install `device-qcom-msm89x7` or `linux-postmarketos-*` via `apk` — doing so overwrites `/boot/vmlinuz` with a generic kernel that lacks the `EA8061S` AMOLED display driver, resulting in a black screen on reboot.
> - During `apk fix` / upgrades, `postmarketos-mkinitfs` may print `only one kernel release/flavor is supported, found: []` and exit 1. **This is harmless** (we boot our custom kernel directly via `extlinux.conf` without an Alpine kernel package) and prevents `mkinitfs` from overwriting `/boot`.
