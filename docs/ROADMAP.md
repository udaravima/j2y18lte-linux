# Samsung Galaxy J2 Pro 2018 (`j2y18lte`) — Work Tracker & Roadmap

**Last updated:** 2026-12-07  
**Current kernel branch:** [`j2y18lte-7.1.3`](https://github.com/udaravima/linux/tree/j2y18lte-7.1.3) (`dbfe6ef2c`)

---

## Recently Completed
- [x] **Rear Camera 8 MP 4-Lane (`hi846`) + ZC535 VCM Autofocus (`0x0c`) + `libcamera` SoftISP Tuning** — Added full `3264×2448` 4-lane mode (`360 MHz` link freq / `720 Mbps/lane`) and power-on reset timing fix to `hi846.c` (verified live at `30.00 fps`, `9,987,840` bytes/frame RAW10 & `3256×2448` SoftISP RGB); wired ZC535 VCM (`0x0c` on `cci_i2c0`, chip ID `0x53 0x03`, `dw9768` driver + `pm8937_l10` `2.8 V`, verified `focus_absolute` `0..1023` register readback + concurrent capture); added `pmos/libcamera/{hi846.yaml,s5k5e3yx.yaml}` and upgraded `pmos/megapixels/samsung,j2y18lte.conf` with 8 MP mode + rear torch flash.
- [x] **`s2idle` Suspend / Resume Fixed (`imagis.c` upstream NULL deref)** — Found missing `i2c_set_clientdata(i2c, ts)` in upstream `drivers/input/touchscreen/imagis.c` via `console-ramoops-0` (`imagis_suspend+0x1c`). Verified live with `rtcwake -m mem -s 5` (`90 ms` suspend, `185 ms` resume, `pm8xxx_rtc_alarm` wake, `1 s` Wi-Fi reconnect). Exported standalone patch [`patches/imagis-fix-suspend-null-deref.patch`](../patches/imagis-fix-suspend-null-deref.patch).
- [x] **Unpowered USB OTG Host (`sm5703_vbus` 5 V / 0.9 A boost)** — Verified live with a passive micro-USB OTG adapter + USB optical mouse; clean return to `gadget` mode on unplug.
- [x] **Built-in OTG Peripheral Suite** — `usb-storage`, `vfat` + `exfat`, `hid-generic` + Logitech wireless HID, USB Ethernet (`cdc_ether`, `rndis_host`), USB Audio (`snd-usb-audio`), and USB-to-Serial (`ch341`, `cp210x`, `ftdi_sio`).
- [x] **SM5703 Charger Power Supply & 80% Server Mode Battery Protection** — `/sys/class/power_supply/sm5703-charger` + `nCHG` GPIO 129 (`charge_control_limit`), auto-enabled at `80%` (`75%` resume hysteresis) in `server-mode on` and auto-restored on exit.
- [x] **Server Mode Power Button Backlight Fix** — Short-press release trigger + `FB_BLANK_POWERDOWN` guard verified live.
- [x] **EA8061S 62-Step Brightness Merge** — Merged for OEM AMOLED panels (`0..255`); confirmed our test unit uses an aftermarket TFT LCD replacement (`0x400002`, all-zero `0xC8` MTP).
- [x] **GNSS / GPS, Wi-Fi Hotspot & Bluetooth A2DP Stack Verified Live** — Qualcomm GNSS (`qrtr://0` + `modem-gnss` + `ModemManager` + `geoclue`) streams live NMEA (`$GPGGA`, `$GPRMC`, `$GNGNS`) with XTRA A-GPS support; Wi-Fi Hotspot stack ready (`wcn36xx` AP mode + `wpa_supplicant` `CONFIG_AP` + `dnsmasq` + `nf_tables`/`nft_masq`/`nft_nat` modules); Bluetooth A2DP/HFP ready (`bluez` powered on + PulseAudio `module-bluez5-discover`).
- [x] **GitHub CI Lint & Blob Guard** — Added [`.github/workflows/lint.yml`](../.github/workflows/lint.yml).

---

## Pending — Hardware & OS Backlog
- [ ] **Live SIM Card Telephony Verification** *(High — phone readiness)*  
  Insert SIM and test voice calls (`calls` + `q6voiced` + earpiece), SMS (`chatty`), LTE mobile data (`wwan0` + `ModemManager`), and 3.5 mm wired headset mic/jack switching.
- [ ] **Aftermarket TFT LCD Brightness Dimming** *(Paused / Low)*  
  OEM AMOLED dimming is done. Our test unit's third-party TFT LCD bridge ignores OLED AID and 8-bit DCS `0x51`; `12-bit 0x51` and varying `0xCA` gamma remain untested if ever revisited.

---

## Pending — Community & Upstreaming
- [ ] **Submit PR to `youheng7185/linux_j2y18lte`**  
  Branch `pr/youheng-j2y18lte-fixes` (`45e963bf7`) is pushed and compile-tested (`imagis` burst fix, `imagis` suspend NULL-deref fix, vibrator/front flash/accel `mount-matrix`/`ramoops`, `ea8061s` cold-init/unblank recovery).
- [ ] **Upstream Patches & Drivers**
  - `linux-input`: `imagis.c` IST3038H `IST3038H_BURST_ACCESS` fix + `i2c_set_clientdata()` suspend NULL-deref fix
  - `linux-media`: `hi846.c` `pm_runtime_get_if_in_use()` bugfix + `s5k5e3yx.c` front camera driver
  - `msm89x7-mainline/linux`: `msm8917-samsung-j2y18lte.dts`, `ea8061s`, `abov_a96t316`, `sm5703`
  - `postmarketOS/pmaports`: `device-samsung-j2y18lte` packaging

---

## Optional Quick Experiments (Nice-to-Have)
- [x] **GPS (`gnss` / `ModemManager` / `geoclue`) NMEA stack verified** *(outdoor satellite fix check optional)*
- [x] **Wi-Fi Hotspot (`wcn36xx` AP + `nft_masq` + `dnsmasq`) & Bluetooth A2DP (`bluez` + PulseAudio `bluez5`) stack verified** *(live client/headphone pairing optional)*
- [ ] **Visual orientation check** of both front (`s5k5e3yx`) and rear (`hi846`) cameras in GNOME Camera (`snapshot`) & Megapixels
- [ ] **Test USB OTG thumb drive / keyboard / USB-serial dongle** on the built-in drivers
