# Bring-up Log — Samsung SM-J250Y (`j2y18lte`)

## 2026-12-01 — Phase 1–3: `lk2nd` + First 64-bit Mainline Linux `7.1.3` Boot

1. **Backups**:
   - Dumped raw primary GPT (34 sectors) to `../backup/gpt-primary.bin`.
   - Backed up 268 files from `/firmware/image` (`apnhlos`) and 37 files from `/firmware-modem/image` (`modem`).
2. **`lk2nd-msm8952` bring-up**:
   - Added `j2y18lte` board entry to `lk2nd/device/dts/msm8952/msm8917-mtp.dts` (next to `j3popltespr`, same `<QCOM_BOARD_ID_MTP 4>` and GPIO 127/128 keys).
   - Built with `TOOLCHAIN_PREFIX=arm-linux-gnueabi-`.
   - Verified live match via `fastboot getvar`: `samsung,j2y18lte`, panel `ss_dsi_panel_EA8061S_AMS498QV01_QHD`.
   - **Quirk learned**: Flashing `lk2nd` to `recovery` after `adb reboot recovery` loops into recovery because `lk2nd` doesn't clear Samsung's `boot-recovery` flag. Solution: keep **TWRP permanently on `recovery` (`p24`)** and flash **`lk2nd` to `boot` (`p23`)**.
   - **Quirk learned**: Do **not** run `fastboot oem ramoops` or pass `lk2nd.pass-ramoops` — `lk2nd`'s default scratch top (`0xaff00000`) causes a data abort on 1.5 GiB RAM.
3. **64-bit TrustZone verification**:
   - Inspected raw ELF headers of `p5`/`p7`/`p8`/`p13`/`p14` from TWRP: `tz` (`p7`) is confirmed **64-bit `ELF64` (`EM_AARCH64`)**, `hyp` (`p8`) is empty.
4. **Mainline Linux `7.1.3` (`msm89x7/7.1.3`) boot**:
   - Initial build with `msm8916_defconfig` hung silently because `CONFIG_PINCTRL_MSM8917`, `CONFIG_MSM_GCC_8917`, and `CONFIG_EXTCON_USB_DUMMY` were disabled!
   - Switched to official `pmaports` `config-postmarketos-qcom-msm89x7.aarch64` (disabled `DEBUG_INFO_BTF`, built-in `PINCTRL_MSM8917`, `MSM_GCC_8917`, `EXTCON_USB_DUMMY`, `USB_CONFIGFS_RNDIS`, `DRM_SIMPLEDRM`, `PSTORE_RAM`).
   - Packed `Image.gz-dtb` + Alpine 3.21 `aarch64` USB-RNDIS initramfs (`--tags_offset 0x02200000 --ramdisk_offset 0x02400000`).
   - **SUCCESS**: `fastboot boot boot-alpine-7.1.3.img` booted **64-bit Linux `7.1.3`**!
     - USB enumerated `18d1:d001` (`Samsung-J2Y / J2Y Linux 7.1.3 / j2y18lte`).
     - USB RNDIS interface up (`172.16.42.1`), IPv6 ping `0.855 ms`.
     - Screen turned solid blue/purple (proving Linux initialized display/clocks; `simple-framebuffer` pixel format/stride or unused MDSS clock gating — will be resolved cleanly by native `EA8061S_AMS498QV01` DRM panel driver).
   - Replaced missing `telnetd` with `nc -l -p 2323 -e /bin/sh` in `initramfs/init` and repacked `boot-alpine-7.1.3.img` for next boot.
