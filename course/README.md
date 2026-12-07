# Porting Mainline Linux to an Android Smartphone
### A Practical Undergraduate Computer Science Course (Case Study: Samsung Galaxy J2 Pro 2018 / `SM-J250Y`)

Welcome! This coursework documents—in plain English, backed by real code, real kernel logs, and real bugs—how we took an old 2018 Android smartphone (**Samsung Galaxy J2 Pro 2018**, model `SM-J250Y`, codename `j2y18lte`) that shipped with a frozen 32-bit Android Linux `3.18.120` kernel and ported it from scratch to **64-bit mainline Linux `7.1.3` (`aarch64`)** running **postmarketOS Edge (Phosh)**.

Everything in these chapters comes directly from hands-on bring-up work preserved in this repository. Nothing is hand-waved: every GPIO number, I2C register, memory address, compiler error, and kernel bug described here was encountered and solved on real hardware.

---

## Who This Course Is For

- **Target audience**: 2nd–4th year Computer Science, Computer Engineering, or Embedded Systems undergraduates.
- **Prerequisites**:
  - Comfort reading and writing basic **C** (pointers, structs, bitmasks).
  - Basic **Linux command-line** usage (`ssh`, `mount`, `git`, `make`).
  - Introductory **Operating Systems** and **Computer Architecture** (processes, virtual vs. physical memory, interrupts, filesystems).
- **No prior kernel or phone-porting experience is required.** Every hardware term is explained in plain English before we show the C code or Device Tree behind it.

---

## What You Will Learn

By working through this course, you will understand how modern mobile computers actually work beneath the Android layer:

1. **Boot chains & privilege levels**: How an ARM64 System-on-Chip (SoC) boots from ROM through TrustZone (`EL3`) to Linux (`EL1`), and how to verify whether a "32-bit Android phone" can actually run a 64-bit OS.
2. **Hardware description without BIOS/ACPI**: How ARM Linux uses **Device Trees (`.dts`)** to describe buses, clocks, power rails, and pins.
3. **Writing real Linux kernel drivers**: How to translate vendor datasheets and register maps into clean Linux drivers across five subsystems—**DRM/MIPI-DSI** (display), **Regulator/LED** (power rails & rear torch), **Power Supply** (battery fuel gauge), **Input** (capacitive keys & touch), and **V4L2/Media** (front camera sensor).
4. **Systematic hardware debugging**: How to diagnose silent kernel hangs, clock-gating display freezes, signed-return-value bugs, and an actual upstream Linux `7.1.3` touchscreen register bug.
5. **Heterogeneous SoCs**: How Linux boots and communicates with three separate co-processors inside the phone (Wi-Fi/BT, Audio DSP, and Cellular LTE Modem) using reserved memory and TrustZone firmware authentication.
6. **Storage engineering & Linux distribution bring-up**: How to safely repartition eMMC GPT tables without destroying radio calibration/IMEI data, and boot a full standalone Wayland desktop (`Phosh`).

---

## Where the Project Stands Today

| Subsystem | Status | Implementation in This Repo |
|---|---|---|
| **Bootloader (`lk2nd`)** | Working (PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790)) | [`patches/lk2nd-j2y18lte.patch`](../patches/lk2nd-j2y18lte.patch) |
| **CPU, RAM, eMMC, microSD** | Working | 4× Cortex-A53 (`aarch64`), 1443 MiB RAM, HS400 eMMC, microSD (`dts/msm8917-samsung-j2y18lte.dts`) |
| **Display** | Working | [`drivers/panel-samsung-ea8061s-ams498qv01.c`](../drivers/panel-samsung-ea8061s-ams498qv01.c) (540×960 Super AMOLED, full cold-init + 62-step AID/ELVSS/Gamma dimming) |
| **GPU (Adreno 308)** | Working | `msm` DRM + Freedreno (`a300_pm4.fw` / `a300_pfp.fw`), accelerates Wayland (`phoc`) & `libcamera` debayering |
| **Touchscreen (`IST3038H`)** | Working (2 upstream fixes!) | [`patches/imagis-ist3038h-burst-coord.patch`](../patches/imagis-ist3038h-burst-coord.patch) & [`patches/imagis-fix-suspend-null-deref.patch`](../patches/imagis-fix-suspend-null-deref.patch) |
| **Capacitive Touchkeys** | Working | [`drivers/abov_a96t316.c`](../drivers/abov_a96t316.c) (`fw=0x0b`, Recents & Back keys) |
| **Physical Keys & Haptics** | Working | Power, Vol±, Home + `regulator-haptic` vibration motor |
| **SM5703 PMIC, Charger, OTG & Torch** | Working | [`drivers/sm5703-regulator.c`](../drivers/sm5703-regulator.c) (6 rails + `sm5703_vbus` 5 V OTG + `sm5703-charger` 80% limit + `white:torch`), [`drivers/sm5703_fg.c`](../drivers/sm5703_fg.c), upstream `sm5703-muic` |
| **Sensors & Front Flash** | Working | `st,lis2hh12` accelerometer (with `mount-matrix`), `sensortek,stk3013` prox/light, `kinetic,ktd2692` front selfie LED |
| **Cameras (`HI-846` 8 MP + `ZC535` AF + `S5K5E3YX` 5 MP)** | **All Working!** | Rear 4-lane 8 MP `hi846` ([`patches/hi846-fix-streaming-and-4lane.patch`](../patches/hi846-fix-streaming-and-4lane.patch)) + `ZC535` VCM autofocus (`dw9768` @ `0x0c`) + Front 5 MP `s5k5e3yx` ([`drivers/s5k5e3yx.c`](../drivers/s5k5e3yx.c)) + `pmos/libcamera/` SoftISP tuning & Megapixels |
| **Wi-Fi, Hotspot & Bluetooth** | Working | `wcn36xx` (`wlan0`, STA + AP hotspot w/ `nft_masq`/`dnsmasq`) + `btqcomsmd` (`hci0`, PulseAudio A2DP) via `remoteproc1` |
| **Audio, Cellular Modem & GPS** | Working | QDSP6 `adsp` ALSA UCM2 audio (`pmos/ucm2/`) + Hexagon LTE modem (`qrtr0` / `wwan0` / `ModemManager` / `q6voiced`) + GNSS/GPS (`modem-gnss` + GeoClue + XTRA A-GPS) |
| **Suspend / Resume (`s2idle`)** | Working | Fixed upstream `imagis.c` NULL-deref (`90 ms` suspend, `185 ms` resume, RTC & Power wake) |
| **Standalone OS, Server Mode & Podman** | Working | postmarketOS Edge Phosh on `p45` (256 MiB `/boot`) + `p46` (14.12 GiB `/`), Server Mode (`80%` battery hold), Rootless Podman |
| **Open Student Projects** | Open | MTP smart-dimming / HBM, SM5703 MFD split, power profiling, `libcamera` SoftISP CDAF autofocus, upstreaming |

---

## Course Syllabus (9 Modules)

| Module | Topic | Key Artifacts & Logs |
|---|---|---|
| **[Module 1](01-hardware-discovery-and-safety.md)** | Hardware Forensics, ARM64 Boot Chain & Partition Safety | [`docs/HARDWARE-MANIFEST.md`](../docs/HARDWARE-MANIFEST.md) |
| **[Module 2](02-bootloader-lk2nd.md)** | Secondary Bootloaders (`lk2nd`) & Safe Chainloading | [`patches/lk2nd-j2y18lte.patch`](../patches/lk2nd-j2y18lte.patch) |
| **[Module 3](03-first-kernel-boot-and-debugging.md)** | Cross-Compiling Linux `7.1.3`, Device Trees & USB Shell Bring-up | [`initramfs/init`](../initramfs/init), [`docs/dmesg-first-boot-7.1.3.log`](../docs/dmesg-first-boot-7.1.3.log) |
| **[Module 4](04-display-and-gpu.md)** | Display Pipelines, MIPI-DSI & Writing a DRM Panel Driver | [`drivers/panel-samsung-ea8061s-ams498qv01.c`](../drivers/panel-samsung-ea8061s-ams498qv01.c), [`docs/dmesg-display-bringup-7.1.3.log`](../docs/dmesg-display-bringup-7.1.3.log) |
| **[Module 5](05-i2c-pmic-input-and-kernel-debugging.md)** | I2C Buses, PMIC/Torch/Battery/Touch Drivers & Real Kernel Bug Hunting | [`drivers/sm5703-regulator.c`](../drivers/sm5703-regulator.c), [`drivers/sm5703_fg.c`](../drivers/sm5703_fg.c), [`drivers/abov_a96t316.c`](../drivers/abov_a96t316.c), [`patches/imagis-ist3038h-burst-coord.patch`](../patches/imagis-ist3038h-burst-coord.patch) |
| **[Module 6](06-heterogeneous-socs-remoteproc-and-radios.md)** | Heterogeneous SoCs: Remoteproc, TrustZone PIL, Wi-Fi, BT, Audio & Modem | [`dts/msm8917-samsung-j2y18lte.dts`](../dts/msm8917-samsung-j2y18lte.dts), [`docs/dmesg-full-hardware-7.1.3.log`](../docs/dmesg-full-hardware-7.1.3.log) |
| **[Module 7](07-storage-and-postmarketos-install.md)** | Safe GPT Repartitioning & Standalone postmarketOS Edge Phosh | [`pmos/`](../pmos/) |
| **[Module 8](08-reproduction-and-capstone-projects.md)** | Complete Reproduction Cookbook & Student Capstone Projects | [`scripts/build-and-pack.sh`](../scripts/build-and-pack.sh), [`scripts/deploy-to-device.sh`](../scripts/deploy-to-device.sh) |
| **[Module 9](09-cameras-mipi-csi2-and-v4l2.md)** | Camera Subsystems, MIPI-CSI2, V4L2 Pipelines, PipeWire Portal & Upstream Bug Hunting | [`patches/hi846-fix-streaming-and-4lane.patch`](../patches/hi846-fix-streaming-and-4lane.patch), [`pmos/megapixels/samsung,j2y18lte.conf`](../pmos/megapixels/samsung,j2y18lte.conf), [`docs/HARDWARE-API.md`](../docs/HARDWARE-API.md) |

---

## Companion Practical References

- **[Fresh Device Deployment Guide (`docs/DEPLOY.md`)](../docs/DEPLOY.md)** — Full step-by-step installation, Server Mode, and rootless Podman container setup.
- **[Hardware Sensors, Camera & Media Programming Guide (`docs/HARDWARE-API.md`)](../docs/HARDWARE-API.md)** — Copy-pasteable Bash & Python recipes for the camera (`libcamerasrc`/OpenCV), accelerometer, light/proximity sensors, battery, thermals, LEDs, haptics, and buttons.
- **[Contributing & Student Capstones (`CONTRIBUTING.md`)](../CONTRIBUTING.md)** — How to ask questions, fix typos, submit lab extensions, or claim an open kernel driver capstone project.

---

## Plain-English Glossary (Keep Handy While Reading)

- **Downstream vs. Mainline Linux**: Phone vendors fork an old Linux kernel (here `3.18.120` from 2014), bolt on hundreds of proprietary patches, and never update it—that is *downstream*. *Mainline* is the current upstream Linux kernel (`7.1.3`) maintained by the global community with modern security, drivers, and Wayland/Mesa support.
- **SoC (System on a Chip)**: A single silicon chip (**Qualcomm MSM8917 / Snapdragon 425**) containing the 4 CPU cores, Adreno 308 GPU, display controller, memory controller, USB, eMMC, Wi-Fi/BT processor, Audio DSP, and Cellular LTE modem.
- **PMIC (Power Management IC)**: Dedicated power-supply chips that convert battery voltage (~3.7–4.3 V) into dozens of precise voltage rails (1.2 V, 1.8 V, 2.8 V, 3.0 V, 3.3 V). This phone has two: Qualcomm **PM8937** (main) and Silicon Mitus **SM5703** (auxiliary charger, MUIC, fuel gauge, and 6 extra rails).
- **Device Tree (`.dts` / `.dtb`)**: A structured hardware blueprint file passed to the Linux kernel at boot. It tells Linux *"there is an Imagis IST3038H touchscreen on I2C bus 3 at address `0x50`, its interrupt wire is GPIO 65, and its power switch is GPIO 91."*
- **GPIO (General-Purpose Input/Output)**: Individual programmable electrical pins on the SoC used for reset lines, button presses, interrupts, and turning power rails on/off.
- **I2C (Inter-Integrated Circuit)**: A simple two-wire serial bus (`SDA` data + `SCL` clock) used to talk to small chips like touchscreens, sensors, fuel gauges, and PMICs. Each chip on the bus has a 7-bit address (e.g., `0x50`).
- **MIPI-DSI**: High-speed serial interface connecting the SoC's display controller to the smartphone screen.
- **DRM / KMS**: Linux's **Direct Rendering Manager / Kernel Mode Setting** subsystem—manages displays, framebuffers, and GPU rendering.
- **TrustZone (`EL3`)**: ARM's highest-privilege security world. On Qualcomm phones, TrustZone firmware (`tz`) stays resident in RAM and enforces hardware security rules—including verifying cryptographic signatures before starting the Wi-Fi, Audio, or Modem co-processors.
- **Remoteproc & PIL**: Linux's **Remote Processor** framework, which loads firmware blobs into co-processors (DSP/modem/Wi-Fi) and asks TrustZone's **Peripheral Image Loader (PIL)** to authenticate and release them from reset.
- **GPT (GUID Partition Table)**: The table at the start (and backup at the end) of flash storage describing where every partition begins and ends in 512-byte sectors.
- **Initramfs**: A tiny compressed root filesystem loaded into RAM alongside the kernel so Linux can mount real disks or bring up a rescue shell before touching internal storage.
- **MIPI-CSI2 & CAMSS**: High-speed serial interface carrying raw pixel frames from a camera sensor into Qualcomm's **Camera Subsystem (`CAMSS`)** (`CSIPHY -> CSID -> ISPIF -> VFE`).
- **CCI (Camera Control Interface)**: Dedicated Qualcomm I2C controller inside the camera block used to talk to camera sensors, EEPROMs, and autofocus actuators.
- **V4L2 & Media Controller**: Linux's **Video4Linux2** subsystem for cameras; Media Controller exposes the graph of hardware subdevices (`/dev/media0`, `/dev/v4l-subdev*`) feeding a capture node (`/dev/video0`).
- **Bayer Pattern & Debayering**: Camera sensors record one color channel per pixel (e.g., `GBRG` 10-bit raw); **debayering** (performed here by `libcamera` on the Adreno 308 GPU or by Megapixels) reconstructs full RGB pixels.
