# Samsung Galaxy J2 Pro 2018 (`SM-J250Y` / `j2y18lte`) — Mainline Linux & postmarketOS

Porting **64-bit mainline Linux (`7.1.3` via `msm89x7-mainline`)** and **postmarketOS** to the Samsung Galaxy J2 Pro 2018 (`SM-J250Y`, Qualcomm Snapdragon 425 / MSM8917, EUR Open Rev04), reclaiming Android's `system`+`cache`+`hidden`+`userdata` partitions into a single **14.37 GiB** Linux root partition while preserving all radio/IMEI/modem/bootloader partitions (`mmcblk0p1`–`p44`).

## Current Status

| Milestone | Status | Notes |
|---|---|---|
| Hardware & GPT Audit | **Done** | Verified Rev04 (`qcom,board-id = <8 4>`), 64-bit `ELF64` TrustZone (`tz`), 1.5 GiB LPDDR3, 14.67 GiB eMMC (`p45`–`p48` contiguous = 14.37 GiB). |
| `lk2nd-msm8952` Bootloader | **Done** | Flashed on `boot` (`p23`), TWRP 3.7.0 kept on `recovery` (`p24`). Live match: `samsung,j2y18lte` + `ss_dsi_panel_EA8061S_AMS498QV01_QHD`. |
| Mainline Linux `7.1.3` (`arm64`) | **Working!** | Built from `msm89x7-mainline/linux` (`msm89x7/7.1.3`). 4× Cortex-A53 SMP, 1443 MiB RAM, PM8937, all 48 eMMC GPT partitions, microSD. |
| USB RNDIS & SM5703 MUIC | **Working!** | Real `siliconmitus,sm5703-muic` cable/OTG detection + static MAC `02:5a:25:01:00:01` (`172.16.42.1`, `nc` shell port `2323`). |
| Display (`EA8061S_AMS498QV01`) | **Working!** | Native DRM panel driver `panel-samsung-ea8061s-ams498qv01.c` (540×960 Super AMOLED, 2 DSI lanes, AID backlight 0–44). Full-color `fbcon` verified live! |
| Touchscreen & Touchkeys | **Working!** | Upstream `imagis,ist3038h` (`0x50`) + custom `abov_a96t316.c` (`0x20`, Recents/Back) + all 4 physical keys (Power, Vol±, Home). |
| SM5703 PMIC, Battery & Vibrator | **Working!** | Custom `sm5703-regulator.c` (6 rails) + `sm5703_fg.c` (live SOC%, V, mA, °C, Charging) + `regulator-haptic` vibration motor. |
| Sensors & Front Flash | **Working!** | `st,lis2hh12` 3-axis accel, `sensortek,stk3013` proximity + ambient light, `kinetic,ktd2692` front LED flash. |
| Wi-Fi, BT, Audio, GPU & Modem | **Working!** | `wlan0` (`wcn36xx`), `hci0` (`btqcomsmd`), Adreno 308 GPU (`a300_pm4/pfp`), QDSP6 + WCD ALSA sound card (`samsung-j2y18lte`), and Hexagon LTE modem (`remoteproc0/1/2` all `running`). |
| Full postmarketOS + `p45`–`p48` Merge | **Working!** | Standalone **postmarketOS Edge Phosh** (`895` packages) installed on merged `p45` (`pmOS_boot`, 256 MiB `ext2`) + `p46` (`pmOS_root`, 14.12 GiB `ext4`, `11.7 GiB` free). `p1`–`p44` 100% untouched. Boots directly via `lk2nd` `extlinux.conf`. |

## Repository Structure

- `docs/HARDWARE-MANIFEST.md` — Verified hardware inventory, GPIOs, I2C addresses, regulators, reserved memory map, and GPT layout.
- `docs/BRINGUP-LOG.md` — Chronological bring-up notes, bugs solved, and safety rules.
- `dts/msm8917-samsung-j2y18lte.dts` — Mainline Linux `7.1.3` Device Tree for `SM-J250Y`.
- `patches/` — Minimal patches against `msm8916-mainline/lk2nd` and `msm89x7-mainline/linux`.
- `config/` — Kernel Kconfig fragment (on top of `pmaports` `config-postmarketos-qcom-msm89x7.aarch64`) and persisted `pmbootstrap.cfg`.
- `initramfs/init` — Live Alpine 3.21 `aarch64` USB-RNDIS (`172.16.42.1`) + `nc` shell (`port 2323`) init script.
- `scripts/build-and-pack.sh` — Reproducible kernel + DTB + initramfs + `boot-alpine-7.1.3.img` build script.

## Quick Build & Test Boot

```bash
./scripts/build-and-pack.sh
fastboot boot ../boot-alpine-7.1.3.img
# On host (enx* interface set to 172.16.42.2/24):
nc 172.16.42.1 2323
```

> **Safety**: Never touch `mmcblk0p1`–`p44` (`efs`, `modemst1/2`, `fsg`, `fsc`, `persist`, `modem`, `apnhlos`, `sbl1`..`tz`). Keep TWRP on `recovery` (`p24`) as a permanent rescue shell.
