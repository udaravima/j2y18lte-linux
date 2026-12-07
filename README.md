# Samsung Galaxy J2 Pro 2018 (`SM-J250Y` / `j2y18lte`) — Mainline Linux & postmarketOS

Porting **64-bit mainline Linux (`7.1.3` via `msm89x7-mainline`)** and **postmarketOS** to the Samsung Galaxy J2 Pro 2018 (`SM-J250Y`, Qualcomm Snapdragon 425 / MSM8917, EUR Open Rev04), reclaiming Android's `system`+`cache`+`hidden`+`userdata` partitions into a single **14.37 GiB** Linux root partition while preserving all radio/IMEI/modem/bootloader partitions (`mmcblk0p1`–`p44`).

## Current Status

| Milestone | Status | Notes |
|---|---|---|
| Hardware & GPT Audit | **Done** | Verified Rev04 (`qcom,board-id = <8 4>`), 64-bit `ELF64` TrustZone (`tz`), 1.5 GiB LPDDR3, 14.67 GiB eMMC (`p45`–`p48` contiguous = 14.37 GiB). |
| `lk2nd-msm8952` Bootloader | **Done** | Flashed on `boot` (`p23`), TWRP 3.7.0 kept on `recovery` (`p24`). Live match: `samsung,j2y18lte` + `ss_dsi_panel_EA8061S_AMS498QV01_QHD`. Upstream PR: [msm8916-mainline/lk2nd#790](https://github.com/msm8916-mainline/lk2nd/pull/790). |
| Mainline Linux `7.1.3` (`arm64`) | **Working!** | Built from `msm89x7-mainline/linux` ([fork branch `j2y18lte-7.1.3`](https://github.com/udaravima/linux/tree/j2y18lte-7.1.3)). 4× Cortex-A53 SMP, 1443 MiB RAM, PM8937, eMMC HS400, microSD, **and working `s2idle` suspend/resume** (185 ms resume + RTC/Power/Home wake). |
| USB RNDIS, OTG Host & SM5703 MUIC | **Working!** | Real `siliconmitus,sm5703-muic` cable/OTG detection, static MAC `02:5a:25:01:00:01` (`172.16.42.1`) in gadget mode, and **unpowered USB OTG Host** (`sm5703_vbus` 5 V boost + EHCI + built-in `hid-generic`, Logitech HID, `usb-storage`, `exfat`, USB Ethernet, USB Audio, and `ch341`/`cp210x`/`ftdi_sio` USB serial). |
| Display (`EA8061S_AMS498QV01`) | **Working!** | Native DRM panel driver `panel-samsung-ea8061s-ams498qv01.c` (540×960, 2 DSI lanes). Full-color `fbcon` & Wayland (`phoc`), cold power-on/unblank recovery, and 62-step AID/ELVSS/Gamma brightness control (`0..255`, verified on OEM AMOLED; aftermarket TFT LCD replacements stay fixed-brightness but still power off cleanly via GPIO 64). |
| Touchscreen & Touchkeys | **Working!** | Upstream `imagis,ist3038h` (`0x50`) fixed with `IST3038H_BURST_ACCESS` (`patches/imagis-ist3038h-burst-coord.patch`) and missing `i2c_set_clientdata()` suspend crash fix (`patches/imagis-fix-suspend-null-deref.patch`) + custom `abov_a96t316.c` (`0x20`, `fw=0x0b`, separate I2C write+STOP+read, Recents/Back verified) + all 4 physical keys (Home/Vol+/Vol-/Power). |
| SM5703 PMIC, Charger, Battery & Vibrator | **Working!** | Custom `sm5703-regulator.c` (6 rails + 5 V OTG `vbus` boost + rear torch LED `/sys/class/leds/white:torch` + `sm5703-charger` power supply with `charge_control_limit` & `nCHG` GPIO 129) + `sm5703_fg.c` (live SOC%, V, mA, °C, Charging) + `regulator-haptic` vibration motor. |
| Sensors & Both Flashlights | **Working!** | `st,lis2hh12` 3-axis accel (verified portrait & landscape rotation), `sensortek,stk3013` proximity + ambient light, `kinetic,ktd2692` front selfie LED (`/sys/class/leds/led`), and `SM5703` rear flashlight (`/sys/class/leds/white:torch`, integrated with Phosh Torch toggle & slider). |
| Cameras (`CAMSS` + `CCI` + AF) | **Both Working!** | Rear 8 MP 4-lane **SK Hynix `HI-846`** (`0x20`, `CSIPHY0`, `3264×2448@30fps` RAW10 & `3256×2448` SoftISP RGB) + **Zinitix `ZC535`** VCM autofocus (`0x0c`, `dw9768` + `pm8937_l10`) + Front 5 MP **Samsung `S5K5E3YX`** (`0x10`, `CSIPHY1`, `drivers/s5k5e3yx.c`, `2576×1932@30fps`). Verified in V4L2, `libcamera` (`pmos/libcamera/`), PipeWire/GNOME Camera (`snapshot`), and Megapixels (`pmos/megapixels/samsung,j2y18lte.conf`). |
| Wi-Fi, Hotspot, BT, Audio, GPU, Modem & GPS | **Working!** | `wlan0` (`wcn36xx`, STA + AP hotspot w/ `nft_masq`/`dnsmasq`), `hci0` (`btqcomsmd` + PulseAudio A2DP), Adreno 308 GPU (`a300_pm4/pfp`), QDSP6 + WCD ALSA UCM2 audio, Qualcomm LTE modem (`qrtr0` + `wwan0` + `ModemManager` + `q6voiced`), GNSS/GPS (`modem-gnss` + GeoClue + XTRA A-GPS), plus `calls` & `chatty`. |
| Full postmarketOS + `p45`–`p48` Merge | **Working!** | Standalone **postmarketOS Edge Phosh** installed on merged `p45` (`pmOS_boot`, 256 MiB `ext2`) + `p46` (`pmOS_root`, 14.12 GiB `ext4`, `11.7 GiB` free). `p1`–`p44` 100% untouched. Boots directly via `lk2nd` `extlinux.conf`. See **[Fresh Device Deployment Guide](docs/DEPLOY.md)**. |
| Server Mode & Rootless Podman | **Working!** | Single-trigger `server-mode` (`pmos/server-mode/`) stops Phosh GUI to free **~550 MiB RAM** (**~900+ MiB available**) with an AMOLED console monitor on `tty8`, automatic **80% battery charge protection** (`server-mode charge-limit`), and full **rootless Podman** (`overlayfs` + `cgroup2` + `netavark`/`pasta`). See **[DEPLOY.md §8–9](docs/DEPLOY.md)** and **[Hardware API Guide](docs/HARDWARE-API.md)**. |

## Undergraduate Computer Science Coursework (`course/`)

Want to learn *how* we investigated this phone, wrote five Linux kernel drivers, hunted down real hardware/kernel bugs (including three upstream Linux `7.1.3` bugs!), and built a standalone Linux smartphone OS? Start with our plain-English, 9-module university coursework:

- **[Course Syllabus & Glossary](course/README.md)**
- **[Module 1](course/01-hardware-discovery-and-safety.md)** — Hardware Forensics, ARM64 Boot Chain & Partition Safety
- **[Module 2](course/02-bootloader-lk2nd.md)** — Secondary Bootloaders (`lk2nd`) & Safe Chainloading
- **[Module 3](course/03-first-kernel-boot-and-debugging.md)** — Cross-Compiling Linux `7.1.3`, Device Trees & USB Shell Bring-up
- **[Module 4](course/04-display-and-gpu.md)** — Display Pipelines, MIPI-DSI & Writing a DRM Panel Driver
- **[Module 5](course/05-i2c-pmic-input-and-kernel-debugging.md)** — I2C Buses, PMIC/Torch/Battery/Touch Drivers & Real Kernel Bug Hunting
- **[Module 6](course/06-heterogeneous-socs-remoteproc-and-radios.md)** — Heterogeneous SoCs: Remoteproc, TrustZone PIL, Wi-Fi, BT, Audio & Modem
- **[Module 7](course/07-storage-and-postmarketos-install.md)** — Safe GPT Repartitioning & Standalone postmarketOS Edge Phosh
- **[Module 8](course/08-reproduction-and-capstone-projects.md)** — End-to-End Reproduction Guide & Open Student Capstone Projects
- **[Module 9](course/09-cameras-mipi-csi2-and-v4l2.md)** — Camera Subsystems, MIPI-CSI2, V4L2 Pipelines & Upstream Bug Hunting

## Repository Structure

- `course/` — 9-module undergraduate Computer Science coursework covering every discovery, driver, bug fix, and reproduction step in plain English.
- `docs/DEPLOY.md` — End-to-end **Fresh Device Deployment Guide** (backups, `lk2nd`, kernel build, safe `p45`–`p48` merge, postmarketOS Edge Phosh install, Server Mode, rootless Podman, and SSH updates).
- `docs/HARDWARE-API.md` — Bash & Python programming guide for the camera (`libcamerasrc`/OpenCV/PipeWire), video players, IIO sensors, battery, thermals, LEDs, haptics, and input buttons.
- `docs/HARDWARE-MANIFEST.md` — Verified hardware inventory, GPIOs, I2C addresses, regulators, reserved memory map, and GPT layout.
- `docs/BRINGUP-LOG.md` — Chronological bring-up notes, bugs solved, and safety rules (+ full boot `dmesg` logs).
- `docs/ROADMAP.md` — Work tracker covering recently completed milestones, remaining hardware backlog, upstreaming checklist, and optional experiments.
- `drivers/` — Authored mainline Linux `7.1.3` drivers (`panel-samsung-ea8061s-ams498qv01.c`, `sm5703-regulator.c`, `sm5703_fg.c`, `abov_a96t316.c`, `s5k5e3yx.c`).
- `dts/msm8917-samsung-j2y18lte.dts` — Mainline Linux `7.1.3` Device Tree for `SM-J250Y`.
- `patches/` — Minimal patches against `msm8916-mainline/lk2nd` and `msm89x7-mainline/linux` (including `imagis-ist3038h-burst-coord.patch`, `imagis-fix-suspend-null-deref.patch`, and `hi846-fix-streaming-and-4lane.patch`).
- `pmos/` — Standalone postmarketOS Edge Phosh configs (`extlinux.conf`, `fstab`, `j2y-remoteproc`, `ucm2/`, `libcamera/`, `megapixels/`, `server-mode/`, `deviceinfo`, `05-j2y-firmware.start`, `10-podman-rshared.start`, `90-j2y-backlight.rules`).
- `config/` — Kernel Kconfig fragment (on top of `pmaports` `config-postmarketos-qcom-msm89x7.aarch64`) and persisted `pmbootstrap.cfg`.
- `initramfs/init` — Live Alpine 3.21 `aarch64` USB-RNDIS (`172.16.42.1`) + `nc` shell (`port 2323`) init script.
- `scripts/build-and-pack.sh` — Reproducible kernel + DTB + initramfs + `boot-alpine-7.1.3.img` build script.
- `scripts/deploy-to-device.sh` — Deploy kernel, DTB, modules, UCM2 audio, PipeWire/Podman configs, Server Mode, and OpenRC/pmOS configs to a fresh rootfs or live device over SSH.

## Quick Build & Test Boot

```bash
./scripts/build-and-pack.sh
fastboot boot ../boot-alpine-7.1.3.img
# On host (enx* interface set to 172.16.42.2/24):
nc 172.16.42.1 2323
```

## Contributing & License

Contributions from students, instructors, and Linux mobile developers are welcome! Please read **[CONTRIBUTING.md](CONTRIBUTING.md)** and our **[Code of Conduct](CODE_OF_CONDUCT.md)** before opening an issue or pull request.

- **Code, Kernel Drivers, Device Trees, Patches & Scripts**: Licensed under **GPL-2.0-only** (see [LICENSE](LICENSE)).
- **Coursework (`course/`) & Documentation (`docs/`)**: Licensed under **GPL-2.0-only** and additionally available under **CC-BY-SA-4.0** for university teaching and adaptation with attribution.

> **Safety**: Never touch `mmcblk0p1`–`p44` (`efs`, `modemst1/2`, `fsg`, `fsc`, `persist`, `modem`, `apnhlos`, `sbl1`..`tz`). Keep TWRP on `recovery` (`p24`) as a permanent rescue shell. Never commit device-unique dumps or proprietary firmware blobs.
