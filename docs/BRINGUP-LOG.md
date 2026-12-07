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


## 2026-12-02 — Full Hardware Bring-up on Mainline Linux `7.1.3` (`arm64`)

1. **First Live Shell & `dmesg` (`docs/dmesg-first-boot-7.1.3.log`)**:
   - Connected over USB RNDIS (`172.16.42.1:2323`). Verified 4× Cortex-A53 (`0x410fd034`), 1443 MiB RAM, PM8937 SPMI + 20 RPM regulators, eMMC HS400 (`QE66MB 14.7 GiB`, `p1`–`p48`), microSD slot, `ramoops@86000000`.
   - Added static USB gadget MAC (`02:5a:25:01:00:01` / `02:5a:25:01:00:02`) + permanent host NetworkManager profile `j2y-usb`. Verified hands-free reboot from Linux back into `lk2nd` Fastboot.
2. **Native Display & Adreno 308 GPU (`drivers/panel-samsung-ea8061s-ams498qv01.c`, `docs/dmesg-display-bringup-7.1.3.log`)**:
   - Authored native DRM panel driver for Samsung `EA8061S_AMS498QV01` (540×960 Super AMOLED, 2 DSI lanes, HS-mode init + `0x29` Display ON, 45-step AID backlight table, reset GPIO 60, `vdd_lcd_3p0` GPIO 64).
   - Wired `&mdss`, `&mdss_dsi0`, `&mdss_dsi0_phy` (LDO mode), and `&gpu` (Adreno 308).
   - Verified live on screen: crisp full-color Tux penguins + 67×60 Linux console on `540x960` Super AMOLED with zero DSI errors.
3. **Touch, Touchkeys, SM5703 PMIC/MUIC/Fuel Gauge, Vibrator, Sensors & Front Flash**:
   - Wired upstream `imagis,ist3038h` touchscreen (`78b7000.i2c` @ `0x50`, IRQ 65, PWR GPIO 91) -> `/dev/input/event4`.
   - Wired upstream `siliconmitus,sm5703-muic` (`i2c-gpio` 16/17 @ `0x25`, IRQ 28) -> real `USB=1/SDP=1` cable detection; switched `&usb` and `&usb_hs_phy` off dummy extcon onto `&muic`.
   - Authored `drivers/sm5703-regulator.c` (`0x49`, id `0x01`, 6 rails), `drivers/sm5703_fg.c` (`0x71`, id `0x000a`, live `capacity=70%`, `4.250V`, `current_now`, `temp`, `Charging`), and `drivers/abov_a96t316.c` (`0x20`, Recents/Back touchkeys).
   - Wired `regulator-haptic` vibration motor (`sm5703_ldo2`), `st,lis2hh12` 3-axis accelerometer (`7af6000.i2c` @ `0x1d`), `sensortek,stk3013` proximity + ambient light (`0x48`, powered by `sm5703_ldo1` + `pm8937_l17`), and `kinetic,ktd2692` front LED flash (GPIO 40).
4. **Wi-Fi, Bluetooth, QDSP6 Audio, GPU Firmware & LTE Modem (`docs/dmesg-full-hardware-7.1.3.log`)**:
   - Backed up `/etc/firmware/` from `/dev/mmcblk0p45` (`a300_pfp.fw`, `a300_pm4.fw`, `WCNSS_qcom_wlan_nv.bin`) to `../backup/firmware-system/` prior to any future partition changes.
   - Wired `msm8937-qdsp6.dtsi`, `&wcnss`/`&wcnss_iris` (`qcom,wcn3620`), `&wcd_codec`/`&sound`, `&adsp` (`adsp_mem` `0x1800000`), `&modem` (`mpss_mem` `0x5a00000`), `&bam_dmux`, and `&venus`.
   - Mounted `/dev/mmcblk0p42` (`modem`) and `/dev/mmcblk0p43` (`apnhlos`) read-only -> **ALL THREE Qualcomm remoteprocs running** (`adsp`, `wcnss`, `modem`):
     - Adreno 308 GPU (`a300_pm4.fw` + `a300_pfp.fw` loaded)
     - Wi-Fi `wlan0` (`wcn36xx`, MAC `02:00:ae:3c:cc:e2`)
     - Bluetooth `hci0` (`btqcomsmd`)
     - ALSA sound card `0 [samsungj2y18lte]` + Headset Jack (`input6`)
     - Hexagon QDSP6 LTE Modem (`4080000.remoteproc` running)
5. **Safe eMMC Merge & Standalone postmarketOS Edge Phosh Installation**:
   - Saved full `sgdisk` GPT backup to `../backup/gpt-sgdisk-original.bin`.
   - Safely merged Android `p45` (`system`), `p46` (`cache`), `p47` (`hidden`), `p48` (`userdata`) (`638976`..`30777303`, 14.37 GiB) into:
     - `p45` (`pmOS_boot`): `638976`..`1163263` (256 MiB, `ext2`, UUID `4ea2601f-f84b-4052-a268-763eec948743`)
     - `p46` (`pmOS_root`): `1163264`..`30777303` (14.12 GiB, `ext4`, UUID `18896c11-c00d-4349-a9a6-414dafb231d0`)
     - Left `mmcblk0p1`–`p44` 100% untouched (verified with `sgdisk -v` and `sgdisk -p`).
   - Built & stripped all Linux `7.1.3-msm89x7+` modules (13 MiB ZSTD) and installed 895 **postmarketOS Edge Phosh** packages natively on-device (`1.4 GiB` used, `11.7 GiB` free).
   - Configured `/boot/extlinux/extlinux.conf`, `deviceinfo`, `fstab`, `05-j2y-firmware.start`, `90-j2y-backlight.rules`, user `user` (PIN `147147`), and symlinked `/lib/firmware` & `/lib/modules` to `/usr/lib/*`.
   - **Verified standalone boot directly from eMMC via `lk2nd` `extlinux.conf`**:
     - `phoc` Wayland compositor + Adreno 308 GPU (`a300_pm4/pfp`) + `phrog`/Phosh running on `DSI-1` (`540x960`).
     - Wi-Fi scanning live (`wlan0`), Bluetooth (`hci0`), ALSA audio (`samsung-j2y18lte`), QRTR cellular modem (`qrtr://0`), ZRAM zstd swap (1966 MiB), and USB NCM SSH (`172.16.42.1`).

## Touchscreen fix (IST3038H)

Symptom: Phrog keypad visible but taps did nothing. evdev showed BTN_TOUCH down/up and tracking IDs, but no ABS_MT_POSITION_X/Y.

Cause: mainline `imagis.c` read coordinates from plain HIB address `0xB00B0108`, which on IST3038H returns a stale value (`0x81021108`, x=33 y=264). The Samsung driver reads it with the burst-access bit (BIT 27, `0xB80B0108`).

Fix: `patches/imagis-ist3038h-burst-coord.patch` (adds `IST3038H_BURST_ACCESS`, sets `protocol_b`). Verified: PIN unlock works on Phrog.

## Accelerometer orientation & Modem/Remoteproc boot fix

- Added `mount-matrix = "-1", "0", "0", "0", "-1", "0", "0", "0", "-1"` to `st,lis2hh12` in `msm8917-samsung-j2y18lte.dts` (matching downstream `k2hh` `axis_map=0,1,2`, `negate_z=1` vs `iio-sensor-proxy`). Verified portrait and landscape auto-rotation.
- Added `/dev/mmcblk0p42` (`/mnt/modem`) and `/dev/mmcblk0p43` (`/mnt/apnhlos`) read-only mounts to `/etc/fstab`, added `j2y-remoteproc` OpenRC service before `rmtfs`/`msm-modem-*`/`modemmanager`, and fixed `/etc/init.d/msm-modem-wwan-port` to invoke `/usr/libexec/msm-modem-wwan-port`.
- Verified clean boot with `j2y-remoteproc`, `rmtfs`, `msm-modem-uim-selection`, `msm-modem-wwan-port`, `modemmanager`, `wwan0`, and `mmcli -L` detecting Qualcomm LTE modem.


## Phase 10: Touchkeys, Both Flashlights, & Rear Camera (`HI-846`) Bring-up
- **Capacitive Touchkeys (`ABOV A96T316`, `0x20`)**: Fixed `abov_a96t316.c` boot delay (`60 ms -> 150 ms`) and replaced SMBus repeated-START reads with separate 1-message write+STOP and read+STOP `i2c_transfer`s matching downstream `abov_tk_t316.c`. Probed live as `fw=0x0b` with Recents/Back IRQs verified.
- **Rear Flashlight (`SM5703` FLED @ `0x49`) & Front Selfie LED (`KTD2692`)**: Wired SM5703 FLED into `sm5703-regulator.c` as `/sys/class/leds/white:torch` (`0..12`, battery `FLASH_BOOST` vs USB `CHARGING_ON`), auto-owned by `feedbackd` for Phosh Torch toggle & brightness slider. Verified both rear torch and front `ktd2692` flash live.
- **Rear 8 MP Camera (`SK Hynix HI-846` over `CAMSS` + `CCI`)**:
  - Enabled `&camss` (`qcom,msm8917-camss`, `vdda-supply = <&pm8937_l2>`) and `&cci` (`cci_i2c0` / `cci_i2c1`) in `msm8917-samsung-j2y18lte.dts`. Verified `CSID0 TPG -> ISPIF0 -> VFE0_RDI0 -> /dev/video0` captures frames cleanly.
  - Identified rear camera via EEPROM (`0x58`, `Y08QFKA00QM`) + sensor silicon ID (`08 46` at `0x20`) + ZC535 AF actuator (`0x0c`). Enabled `CONFIG_VIDEO_HI846=m`.
  - **Upstream Kernel Bug Found & Fixed (`patches/hi846-fix-streaming-and-4lane.patch`)**: In `drivers/media/i2c/hi846.c`, `hi846_set_ctrl()` called `ret = pm_runtime_get_if_in_use()` (which returns `+1` when active) and never reset `ret = 0` before `V4L2_CID_EXPOSURE`/`V4L2_CID_VBLANK` wrote registers. That caused `__v4l2_ctrl_handler_setup()` -> `hi846_start_streaming()` to abort before writing `HI846_REG_MODE_SELECT` and return `+1`, which `qcom-camss` treated as success (`ret >= 0`), leading to `VFE sof timeout` on an idle sensor. Also fixed 4-lane mode enumeration/selection.
  - Verified live streaming at `1632x1224@30.0fps` (`SGBRG10P`, SMPTE color bars pixel-perfect) and `1280x720@88.18fps` via `v4l2-ctl`, `libcamera` (`v0.8.0` with Mesa Adreno 308 OpenGL ES 3.0 GPU debayering), and `megapixels-getframe` using `pmos/megapixels/samsung,j2y18lte.conf`. Installed `megapixels` and GNOME `snapshot`.
- **Phase 11 (2026-12-06–07): Front 5 MP Camera (`S5K5E3YX`), PipeWire/WirePlumber, Server Mode, Podman & EA8061S Dimming**:
  - **Front 5 MP Camera (`Samsung S5K5E3YX`)**: Authored mainline V4L2/CCI driver (`drivers/s5k5e3yx.c`, `CONFIG_VIDEO_S5K5E3YX=m`, `v4l2-cci`), wired to `cci_i2c1` (`0x10`, chip ID `0x5e30`), `MCLK1` (GPIO 27, 24 MHz), `RESET1` (GPIO 38), shared rails (`pm8937_l22`, `reg_cam_vdig`, `reg_cam_vio`), and `camss` `port@1` (`CSIPHY1`, 2 lanes, `448 MHz`). Verified live at `30.00 fps` in `libcamera` (Adreno 308 GPU debayering), PipeWire (`Built-in Front Camera`), GNOME Camera (`snapshot`), and dual-camera Megapixels (`pmos/megapixels/samsung,j2y18lte.conf`, `2576×1932`).
  - **Camera Orientation & PipeWire Portal**: Updated rear `hi846` rotation (`90° -> 270°`), enabled OpenRC user services `dbus`, `pipewire`, `wireplumber` (keeping PulseAudio/QDSP6 audio via `pulseaudio-wireplumber`), and fixed two upstream Alpine OpenRC bugs: `/etc/user/init.d/wireplumber` (`depends()` typo -> `depend()` + `need pipewire`) and `/etc/user/init.d/pipewire` (`want wireplumber` -> `before wireplumber`) to break the circular dependency that caused GNOME Camera to report "no camera" on login.
  - **Media, Containers & Server Mode**: Added Clapper `libgstclapper.so` RPATH symlink workaround, verified rootless **Podman** (`overlayfs` + `cgroup2` + `netavark`, `subuid`/`subgid`, `10-podman-rshared.start`), and added single-trigger **Server Mode** (`pmos/server-mode/`) freeing ~550 MiB RAM with AMOLED `tty8` monitor + hardware keys (**verified live**: Power-release trigger + `FB_BLANK_POWERDOWN` guard prevents VT `poke_blanked_console()` from re-waking the panel/backlight).
  - **Display Brightness (`EA8061S`) & Aftermarket TFT LCD Discovery**: Merged full 62-step candela/AID/ELVSS + `0xCA` 33-byte Gamma + `0x53`/`0xB5`/`0x55` brightness update sequence (from `youheng7185/linux_j2y18lte`) into our cold-init `panel-samsung-ea8061s-ams498qv01.c` driver (preserving full screen blank/unblank recovery). Live MIPI-DSI ID probing on our test phone read `0x04 = 40 00 02` (`DA/DB/DC = 40/00/02`, `0A = 9c`) alongside stock Android's all-zero MTP `0xC8[33]`, confirming our test unit has an **aftermarket TFT LCD replacement** spoofing `EA8061S` (which ignores OLED AID dimming and standard DCS `0x51`, though `unprepare()` cleanly cuts its backlight via `vdd_lcd_3p0` GPIO 64; OEM AMOLED units dim via AID/ELVSS/Gamma).
  - **Community Collaboration**: Prepared & pushed 3-commit PR branch `pr/youheng-j2y18lte-fixes` against `youheng7185/linux_j2y18lte` (`imagis` IST3038H burst fix, vibrator/front flash/accel `mount-matrix`/`ramoops`, and `EA8061S` cold-init/unblank recovery).
  - **USB OTG Host & SM5703 5 V VBUS Boost**: Added `sm5703_vbus` (`5.0 V`, `0.9 A` limit, `SM5703_OPMODE_USB_OTG = 0x07`, `BSTOUT = 5.0 V`) to `drivers/regulator/sm5703-regulator.c` with shared mutex coordination against `white:torch`, wired `vbus-supply = <&sm5703_vbus>` on `&usb`, and built in `HID_GENERIC`, Logitech HID, `USB_STORAGE`, `EXFAT_FS`, `USB_NET_CDCETHER`/`RNDIS_HOST`, `SND_USB_AUDIO`, and `USB_SERIAL` (`CH341`/`CP210X`/`FTDI_SIO`). Verified live with an unpowered micro-USB OTG adapter + USB Optical Mouse (`ci_hdrc` EHCI host enumeration, `hid-generic`, clean disconnect back to `gadget`).
  - **SM5703 Charger Power Supply, 80% Server Mode Battery Protection & CI Lint**: Added `sm5703-charger` (`POWER_SUPPLY_TYPE_USB`) and `charge-enable-gpios` (GPIO 129 active-low `nCHG`) to `sm5703-regulator.c` with unified `sm5703_update_opmode_locked()` coordinating charging, 5 V OTG boost, and rear torch LED. Exposes `online`, `status`, `charge_control_limit` (`0`=charge / `1`=pause), `current_max`, `constant_charge_current_max`, and `constant_charge_voltage_max` (`4.35 V` verified live). Added automatic 80% charge-limit protection (5% hysteresis, auto-restored on exit) to `j2y-server-mode` / `j2y-status-monitor` and added `.github/workflows/lint.yml` (`bash -n`/`sh -n` + blob guard).
  - **`s2idle` Suspend / Resume Fixed — Third Upstream Linux `7.1.3` Bug (`patches/imagis-fix-suspend-null-deref.patch`)**: Diagnosed the `s2idle` hang via `console-ramoops-0` (`console_suspend=N`): `imagis_suspend+0x1c/0x80` triggered a kernel NULL pointer dereference at `0x10` because upstream `drivers/input/touchscreen/imagis.c` `imagis_probe()` never called `i2c_set_clientdata(i2c, ts)`. Adding that one missing line fixed `s2idle` completely: verified live with `rtcwake -m mem -s 5` under default `pm_async=1` (`90 ms` device suspend, `1.6 ms` noirq resume, `185 ms` device resume, `pm8xxx_rtc_alarm` wake, automatic Wi-Fi reconnect in `1.08 s`).
  - **GNSS / GPS, Wi-Fi Hotspot & Bluetooth A2DP Verified Live**: Confirmed Qualcomm GNSS (`qrtr://0` + `modem-gnss` + `ModemManager` + `geoclue`) streams live NMEA (`$GPGGA`, `$GPRMC`, `$GNGNS`) with XTRA A-GPS support; verified `wcn36xx` AP mode + `wpa_supplicant` `CONFIG_AP` + `dnsmasq` + `nf_tables`/`nft_masq`/`nft_nat` modules for Wi-Fi Hotspot; verified BlueZ + PulseAudio `module-bluez5-discover` for BT A2DP/HFP audio.
  - **Rear 8 MP 4-Lane (`hi846`), ZC535 VCM Autofocus (`0x0c`) & `libcamera` SoftISP Tuning**: Switched `csiphy0` / `hi846` to 4 MIPI lanes (`<0 1 2 3>`), added `3264×2448 @ 30 fps` (`360 MHz` link freq = `720 Mbps/lane` = `288 Mpix/s`) plus `pixel_rate` max fix and `hi846_power_on()` reset timing fix (`30 µs -> 2 ms + 5 ms`) to `hi846.c` — verified live at `30.00 / 30.01 fps` (`9,987,840` bytes/frame RAW10 & `3256×2448` SoftISP RGB). Enabled `CONFIG_VIDEO_DW9768=m` and wired ZC535 VCM (`0x0c` on `cci_i2c0`, chip ID `0x53 0x03`, `pm8937_l10` `2.8 V` + `reg_cam_vio` `1.8 V`, linked via `lens-focus`), verified `focus_absolute` (`0..1023`) register readback and 6/6 concurrent `hi846` captures. Added `pmos/libcamera/{hi846.yaml,s5k5e3yx.yaml}` (removing the distorted `640×2448` clamp) and upgraded `pmos/megapixels/samsung,j2y18lte.conf` with 8 MP mode + rear torch flash.
- **Remaining / Open**: Live SIM card call/SMS/LTE data & 3.5 mm headset test, upstream PRs (`youheng7185`, `linux-input`, `linux-media`, `msm89x7-mainline`, `pmaports`).
