# Contributing to `j2y18lte-linux`

Welcome! This repository serves two purposes:
1. A real **mainline Linux (`7.1.3`) + postmarketOS** port for the Samsung Galaxy J2 Pro 2018 (`SM-J250Y` / `j2y18lte`).
2. An open **undergraduate Computer Science coursework** (`course/`) teaching hardware bring-up, kernel driver development, and embedded Linux systems engineering.

Contributions from students, instructors, and Linux mobile developers are warmly welcomed!

---

## Mandatory Hardware & Legal Safety Rules

Before contributing code, logs, or documentation, please follow these non-negotiable rules:

1. **NEVER commit proprietary firmware blobs or device-unique partitions**:
   - No `efs`, `modemst1`, `modemst2`, `fsg`, `fsc`, `persist`, `modem`, `apnhlos`, `*.fw`, `*.mbn`, `*.mdt`, `*.b00`, `WCNSS_qcom_wlan_nv.bin`, or IMEI/serial/MAC dumps.
   - Redact personal IMEIs, phone numbers, Wi-Fi passwords, and public IPs from any `dmesg` or `mmcli` logs before opening an issue or PR.
2. **NEVER add scripts or instructions that modify `mmcblk0p1`–`mmcblk0p44`**:
   - Those partitions hold factory bootloaders, TrustZone, and irreplaceable radio/IMEI calibration. All OS work lives strictly in `p45` (`pmOS_boot`) and `p46` (`pmOS_root`), with TWRP preserved on `recovery` (`p24`).
3. **NEVER replace `/boot/vmlinuz` with stock `linux-postmarketos-*` packages**:
   - Keep custom kernel + DTB deployment going through `scripts/deploy-to-device.sh`.

---

## Great Ways to Contribute (Especially for Undergrads!)

### Documentation & Coursework (`course/`, `docs/`)
- Clarify confusing explanations, fix typos, or add diagrams/glossary terms in `course/01`–`09`.
- Contribute tested Python/Bash sensor or camera lab examples to `docs/HARDWARE-API.md`.
- Report broken links or missing steps when reproducing `docs/DEPLOY.md` on a fresh phone.

### Open Hardware & Capstone Projects (see `course/08-reproduction-and-capstone-projects.md`)
- **Front 5 MP Camera (`Samsung S5K5E3YX`)**: Probe `0x10` on `cci_i2c1` (`CSIPHY1`), write a clean V4L2 subdev driver `s5k5e3yx.c`, and add `Front:` to `pmos/megapixels/samsung,j2y18lte.conf`.
- **AMOLED Brightness Dimming (`EA8061S`)**: Test `bl_lpm` / `bl_long_f7` / ELVSS tables in `drivers/panel-samsung-ea8061s-ams498qv01.c`.
- **Suspend / Resume (`s2idle`)**: Debug why resume hangs after 15 minutes of idle (hint: `no_console_suspend`, `pm_test`, `qcom-camss` / `ea8061s` / `wcn36xx` runtime PM).
- **8 MP Full-Res Rear Camera & ZC535 Autofocus**: Verify 4-lane MIPI mode and V4L2 lens subdev at `0x0c`.
- **SM5703 Unified MFD & Charger Driver**: Consolidate `sm5703-regulator.c`, `sm5703_fg.c`, and charger status for upstream Linux submission.
- **Upstreaming**: Format and submit `j2y18lte` DTS, `hi846` fix, and `ist3038h` fix upstream to `msm89x7-mainline` / `linux-media` / `linux-input`.

---

## Pull Request Workflow

1. **Fork** this repository on GitHub and clone your fork locally.
2. **Create a focused feature branch**:
   ```bash
   git checkout -b fix/module9-typo
   # or: git checkout -b feat/front-camera-s5k5e3yx
   ```
3. **Follow style & verification checks**:
   - **Kernel C drivers / DTS / patches (`drivers/`, `dts/`, `patches/`)**:
     - Follow Linux kernel coding style (`scripts/checkpatch.pl` in your kernel tree).
     - Include `SPDX-License-Identifier: GPL-2.0-only` on new kernel source files.
     - Keep `dts/msm8917-samsung-j2y18lte.dts` synced with the matching kernel branch (`j2y18lte-7.1.3`).
   - **Shell scripts (`scripts/`, `pmos/`)**:
     - Run `bash -n` (for Bash scripts) or `sh -n` (for POSIX `/bin/sh` scripts in `pmos/`).
   - **Coursework & Docs (`course/`, `docs/`)**:
     - Write in clear, plain English suitable for 2nd–4th year CS undergrads.
     - Keep hardware claims backed by real commands, register values, or `dmesg` logs tested on device.
4. **Commit with clear messages** (imperative subject line, e.g. `docs: clarify libcamera rotation flow in Module 9` or `drivers: s5k5e3yx: add initial V4L2 probe`).
   - For kernel patches/drivers intended for upstreaming, add a `Signed-off-by: Your Name <you@example.com>` trailer (`git commit -s`).
5. **Open a Pull Request** against `main` and fill out the PR checklist.

---

## Asking Questions

- Stuck on a lab exercise or concept in Modules 1–9? Open a **Coursework Question** issue (or post in GitHub Discussions if enabled).
- Found a bug on your phone? Open a **Bug Report** issue with your `SM-J250*` model variant, board revision (`qcom,board-id`), `uname -a`, and relevant `dmesg` lines.
