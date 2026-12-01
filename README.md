# Samsung Galaxy J2 Pro 2018 (`SM-J250Y` / `j2y18lte`) — Mainline Linux & postmarketOS

Porting **64-bit mainline Linux (`7.1.3` via `msm89x7-mainline`)** and **postmarketOS** to the Samsung Galaxy J2 Pro 2018 (`SM-J250Y`, Qualcomm Snapdragon 425 / MSM8917, EUR Open Rev04), reclaiming Android's `system`+`cache`+`hidden`+`userdata` partitions into a single **14.37 GiB** Linux root partition while preserving all radio/IMEI/modem/bootloader partitions (`mmcblk0p1`–`p44`).

## Current Status

| Milestone | Status | Notes |
|---|---|---|
| Hardware & GPT Audit | **Done** | Verified Rev04 (`qcom,board-id = <8 4>`), 64-bit `ELF64` TrustZone (`tz`), 1.5 GiB LPDDR3, 14.67 GiB eMMC (`p45`–`p48` contiguous = 14.37 GiB). |
| `lk2nd-msm8952` Bootloader | **Done** | Flashed on `boot` (`p23`), TWRP 3.7.0 kept on `recovery` (`p24`). Live match: `samsung,j2y18lte` + `ss_dsi_panel_EA8061S_AMS498QV01_QHD`. |
| Mainline Linux `7.1.3` (`arm64`) | **Booted!** | Built from `msm89x7-mainline/linux` (`msm89x7/7.1.3`). Boots 64-bit `aarch64` via `lk2nd` + `fastboot boot`. |
| USB RNDIS Networking | **Working!** | Enumerates `18d1:d001` (`Samsung-J2Y / J2Y Linux 7.1.3`), `172.16.42.1` live, IPv6 ping `0.855 ms`. Remote `nc` shell on port `2323` packed and ready. |
| Display (`EA8061S_AMS498QV01`) | **In Progress** | Currently solid blue/purple on `simple-framebuffer` (confirms Linux initialized display/clocks; needs native MDSS/DSI DRM panel driver). |
| Touch, Wi-Fi/BT, Audio, Modem | **Next** | Drivers exist in mainline (`imagis`, `sm5703-muic`, `wcn36xx`, `pm8916-wcd`, QRTR/ModemManager); wiring incrementally in DTS. |
| Full postmarketOS + `p45`–`p48` Merge | **Planned** | Merge Android `p45`–`p48` into 14.37 GiB Linux root after peripherals stabilize. `p1`–`p44` remain 100% untouched. |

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
