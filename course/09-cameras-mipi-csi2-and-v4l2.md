# Module 9: Camera Subsystems, MIPI-CSI2, V4L2 Media Pipelines & Upstream Kernel Bug Hunting

> **Core Question**: *How does light hitting a tiny silicon image sensor travel into a Linux camera app—and how do you isolate a silent "no frames" timeout across five hardware blocks and catch a real upstream Linux `7.1.3` sensor driver bug?*

---

## 9.1 Why Smartphone Cameras Aren't Like USB Webcams

Plug a USB webcam into a laptop and a single `/dev/video0` node immediately streams ready-to-display JPEG or YUV frames. On an embedded ARM smartphone, camera hardware is split into **a pipeline of separate blocks** that Linux exposes through the **V4L2 (Video4Linux2) Media Controller** framework:

```text
  [ Image Sensor ]   MIPI-CSI2    [ CSIPHY ] ──► [ CSID ] ──► [ ISPIF ] ──► [ VFE ] ──► /dev/video0
   SK Hynix HI-846  (high-speed)  (analog RX)  (decoder)   (router)    (DMA engine)   (raw Bayer RAM)
        ▲
        │  CCI (Camera Control I2C, 400 kHz)
        │  MCLK0 (24 MHz clock) + RESET + VANA/VDIG/VIO rails
```

Every block has a specific job:
1. **Image Sensor (`hi846` @ `0x20`, `s5k5e3yx` @ `0x10`)**: Captures photons onto a pixel grid covered by a **Bayer color filter array** (alternating Green, Blue, Red pixels — `SGBRG10` on rear `HI-846`, `SGRBG10` on front `S5K5E3YX`, 10 bits per pixel) and blasts raw pixel streams over high-speed differential **MIPI-CSI2** lanes.
2. **CCI (Camera Control Interface, `cci@1b0c000`)**: A dedicated dual-master I2C controller inside Qualcomm's camera block (`cci_i2c0` on GPIOs 29/30 for rear, `cci_i2c1` on GPIOs 31/32 for front) used to configure sensor registers, read calibration EEPROMs, and drive autofocus motors.
3. **VCM Autofocus Actuator (`ZC535` @ `0x0c` on `cci_i2c0`)**: A Voice Coil Motor driver IC with a 10-bit DAC (`0..1023`) that varies coil current to physically slide the rear camera lens barrel along the optical axis for near/far focus.
4. **CSIPHY (`msm_csiphy0/1`)**: Analog physical receiver that locks onto the sensor's MIPI-CSI2 clock and data lanes (`4` data lanes on `csiphy0` for 8 MP rear, `2` data lanes on `csiphy1` for 5 MP front).
5. **CSID (`msm_csid0/1/2`)**: CSI Decoder — unpacks MIPI-CSI2 packets, checks checksums, and includes a built-in **Test Pattern Generator (TPG)**!
6. **ISPIF (`msm_ispif0`)**: Routes decoded streams from any CSID to any VFE input.
7. **VFE (`msm_vfe0/1`, Video Front End)**: Writes incoming lines into RAM via DMA (`IOMMU`) and fires `SOF` (Start of Frame) and `EOF` (End of Frame) interrupts so `/dev/video0` hands completed buffers to userspace.
8. **Userspace ISP (`libcamera` SoftISP or Megapixels GPU shaders)**: Converts raw 10-bit Bayer data (`SGBRG10P`/`SGRBG10P`) into full-color RGB images (**debayering**), running Auto Exposure (AE), Auto White Balance (AWB), Black Level subtraction, and Color Correction Matrices (CCM).

### Complete Camera Hardware Mapping (`SM-J250Y` / `j2y18lte`)

| Component | I2C Bus & 7-bit Addr | Clocks & GPIOs | Power Rails | MIPI-CSI2 Lanes & Link Freq | Mainline Linux Driver / Entity |
|---|---|---|---|---|---|
| **Rear 8 MP Sensor** (`SK Hynix HI-846`, ID `0x0846`) | `cci_i2c0` (GPIO 29/30) @ `0x20` | `MCLK0` = GPIO 26 (`24 MHz`), `RESET0` = GPIO 36 (active-low) | `vdda` = `pm8937_l22` (2.8 V), `vddd` = `reg_cam_vdig` (GPIO 92, 1.2 V), `vddio` = `reg_cam_vio` (GPIO 39, 1.8 V) | `CSIPHY0`: `clock-lanes=<7>`, `data-lanes=<0 1 2 3>` (4-lane); `200`/`360 MHz` (`720 Mbps/lane` @ 8 MP 30 fps) | `hi846.ko` (`hi846 6-0020`, `SGBRG10_1X10`, `rotation=270`) |
| **Rear Autofocus VCM** (`Zinitix ZC535`, ID `0x53 0x03`) | `cci_i2c0` (GPIO 29/30) @ `0x0c` (8-bit `0x18`) | None (I2C controlled) | `vdd` = `pm8937_l10` (2.8 V VAF), `vin` = `reg_cam_vio` (GPIO 39, 1.8 V) | Linked to `hi846` via DT `lens-focus = <&rear_cam_vcm>` | `dw9768.ko` (`dw9768 6-000c`, `MEDIA_ENT_F_LENS`, `V4L2_CID_FOCUS_ABSOLUTE` `0..1023`) |
| **Rear Module EEPROM** (`ZC535` embedded eFlash) | `cci_i2c0` (GPIO 29/30) @ `0x58` (8-bit `0xB0`) | None (8-byte max CCI read chunks) | `pm8937_l10` + `reg_cam_vio` | — | Factory calibration / module ID (`Y08QFKA00QM`) |
| **Front 5 MP Sensor** (`Samsung S5K5E3YX`, ID `0x5e30`) | `cci_i2c1` (GPIO 31/32) @ `0x10` | `MCLK1` = GPIO 27 (`24 MHz`), `RESET1` = GPIO 38 (active-low) | `vdda` = `pm8937_l22`, `vddd` = `reg_cam_vdig`, `vddio` = `reg_cam_vio` | `CSIPHY1`: `clock-lanes=<7>`, `data-lanes=<0 1>` (2-lane); `448 MHz` (`179.2 Mpix/s`) | `s5k5e3yx.ko` (`s5k5e3yx 7-0010`, `SGRBG10_1X10`, `rotation=270`) |
| **Rear / Front Flash LEDs** | SM5703 (`0x49`) / KTD2692 (GPIO 40) | Single-wire pulse on GPIO 40 (front) | Battery / SM5703 boost | — | `/sys/class/leds/white:torch` (rear) & `/sys/class/leds/led` (front) |

---

## 9.2 Hardware Forensics: Identifying an Unknown Rear Sensor Live

Samsung's downstream `3.18.120` Device Tree named the front camera (`lsi_s5k5e3yx`), **but the rear camera node (`qcom,camera@0`) only listed power rails, GPIOs, and the autofocus/EEPROM chip (`zc535`) — not the sensor model!** (OEMs often multi-source sensors per batch and detect them at runtime.)

Here is how we identified the exact rear camera chip on live hardware:
1. **Enabled `&camss` and `&cci`** in [`dts/msm8917-samsung-j2y18lte.dts`](../dts/msm8917-samsung-j2y18lte.dts) — `/dev/media0`, `/dev/video0`–`5`, `/dev/i2c-6` (`cci_i2c0`), and `/dev/i2c-7` (`cci_i2c1`) probed immediately.
2. **Powered `CAM_VIO` (GPIO 39, 1.8 V)** and probed `/dev/i2c-6`:
   - `0x0c` responded → **ZC535** autofocus VCM actuator (`0x18 >> 1`).
   - `0x58` responded → **ZC535** camera module EEPROM (`0xB0 >> 1`).
3. **Caught a Qualcomm CCI hardware quirk**: Reading 64 bytes at once from EEPROM `0x58` failed with `Errno 95 (EOPNOTSUPP)`. Checking `drivers/i2c/busses/i2c-qcom-cci.c` revealed that Qualcomm's CCI hardware FIFO caps single I2C reads at **12 bytes**. Reading in **8-byte chunks** immediately dumped the module header ASCII string:
   ```text
   Y08QFKA00QM
   ```
   That Samsung module ID corresponds to an **8 MP SK Hynix `HI-846`** sensor at I2C address `0x20`!
4. **Confirmed the silicon ID live**: Wired `reg_cam_vio` (GPIO 39), `reg_cam_vdig` (GPIO 92), `pm8937_l22` (2.8 V VANA), `GCC_CAMSS_MCLK0_CLK` (24 MHz on GPIO 26), and `reset-gpios` (GPIO 36, active-low), enabled `CONFIG_VIDEO_HI846=m`, and loaded `hi846.ko`:
   ```text
   hi846 6-0020: chip id 08 46 using 2 mipi lanes
   ```
   Chip ID **`0x0846`** confirmed directly from silicon!

---

## 9.3 Divide-and-Conquer Debugging: Isolating `VFE sof timeout`

With `hi846` probing cleanly and `libcamera` detecting `Internal back camera`, our first live capture attempt failed silently:

```text
qcom-camss 1b34000.camss: VFE sof timeout
```

When a 6-stage pipeline produces zero frames, **never guess blindly** — bisect the pipeline in half!

### Step 1: Test the SoC Half in Isolation (`CSID0 TPG`)
Qualcomm's `msm_csid0` has a built-in hardware **Test Pattern Generator**. We linked `msm_csid0 -> msm_ispif0 -> msm_vfe0_rdi0 -> /dev/video0` (completely bypassing the external sensor and CSIPHY) and ran:
```bash
v4l2-ctl -d /dev/v4l-subdev2 --set-ctrl test_pattern=1
v4l2-ctl -d /dev/video0 --stream-mmap --stream-count=3
```
Result: **`<<<` — 3 frames captured instantly**, with `vfe0` and `ispif` interrupts incrementing cleanly! That single 5-second test proved **100% of CSID0, ISPIF0, VFE0, clocks, GDSC power domains, and IOMMU DMA worked**. The bug *had* to be in `hi846` or `CSIPHY0`.

### Step 2: Turn on Kernel Dynamic Debug (`dyndbg`)
Instead of rebuilding the kernel with `printk()`s, Linux's `dynamic_debug` lets you enable `dev_dbg()` lines at runtime:
```bash
echo "file camss* +p" > /sys/kernel/debug/dynamic_debug/control
echo "file hi846* +p" > /sys/kernel/debug/dynamic_debug/control
```
Running a 640×480 capture immediately exposed **two smoking guns** in `dmesg`:
1. `hi846_set_video_mode` ran, **but `hi846_start_streaming: started streaming successfully` NEVER printed!**
2. On stream stop, the V4L2 core printed a kernel warning:
   ```text
   WARNING: drivers/media/v4l2-core/v4l2-subdev.c:484 at call_s_stream
   ```
   Checking `v4l2-subdev.c:484` revealed `WARN_ON(sd->s_stream_enabled == !!enable)` — meaning V4L2 believed `hi846` had **never started streaming**, even though `qcom-camss` thought `s_stream(1)` had succeeded!

---

## 9.4 Real Bug #10: Catching a Second Upstream Linux `7.1.3` Bug (`hi846.c`!)

How could `hi846_start_streaming()` abort early *and* make `qcom-camss` think it succeeded? Reading `drivers/media/i2c/hi846.c` revealed a **textbook C return-value bug** in upstream Linux:

```c
// drivers/media/i2c/hi846.c — hi846_set_ctrl()
ret = pm_runtime_get_if_in_use(&client->dev);
if (!ret || ret == -EAGAIN)
    return 0;
// BUG! When the sensor IS powered on, pm_runtime_get_if_in_use() returns +1!
// ret was NEVER reset to 0 before the switch statement!

switch (ctrl->id) {
case V4L2_CID_EXPOSURE:
    ...
    hi846_write_reg_16(hi846, HI846_REG_FLL, frame_len, &ret);
    hi846_write_reg_16(hi846, HI846_REG_EXPOSURE, shutter, &ret);
    break;
case V4L2_CID_VBLANK:
    hi846_write_reg_16(hi846, HI846_REG_FLL, ..., &ret);
    break;
}
pm_runtime_put(&client->dev);
return ret;   // Returns +1 on success!
```

Trace the domino effect across four functions:
1. `hi846_write_reg_16(..., &ret)` only modifies `*err` on an I2C error — so on success, **`ret` stayed `+1`**.
2. `__v4l2_ctrl_handler_setup()` checks `if (ret)` (non-zero!) → aborts and returns **`+1`** to `hi846_start_streaming()`.
3. `hi846_start_streaming()` checks `if (ret) return ret;` → returns **`+1` BEFORE writing `HI846_REG_MODE_SELECT = 0x01`** (the stream-on register!), and `hi846_set_stream()` immediately calls `hi846_stop_streaming()` and powers the sensor OFF!
4. Back in `drivers/media/platform/qcom/camss/camss-video.c`:
   ```c
   ret = v4l2_subdev_call(subdev, video, s_stream, 1);
   if (ret < 0 && ret != -ENOIOCTLCMD)
       goto error;
   ```
   Because **`+1` is not `< 0`**, `qcom-camss` treated `+1` as success and sat waiting forever for frames from a powered-off sensor!

*(We also caught a second upstream bug in `hi846.c`: in 4-lane mode, `hi846_probe()` initialized `cur_mode` to `640x480` — which has zero 4-lane register tables — causing `hi846_set_format()` to reject every format request with `-EINVAL` before picking a valid mode.)*

### The Fix ([`patches/hi846-fix-streaming-and-4lane.patch`](../patches/hi846-fix-streaming-and-4lane.patch))
Reset `ret = 0` immediately after verifying `pm_runtime_get_if_in_use()` succeeded (and handle negative errors cleanly):
```c
	ret = pm_runtime_get_if_in_use(&client->dev);
	if (!ret || ret == -EAGAIN)
		return 0;
	if (ret < 0)
		return ret;

	ret = 0;
```

### Verification: From Silence to 30 / 88 FPS on the First Run!
After hot-swapping the rebuilt `hi846.ko` (`rmmod hi846 && modprobe hi846`, no reboot needed!):
- **V4L2 raw capture (`1632×1224`, `SGBRG10P`)**: **`<<<<<` — 5 frames at 30.0 fps** (33.3 ms between SOF interrupts).
- **Sensor built-in SMPTE Color Bars (`test_pattern=2`)**: Unpacking the 10-bit MIPI-packed raw bytes (`5 bytes = 4 pixels`) produced crisp White / Yellow / Cyan / Green / Magenta / Red / Blue / Black bars — confirming exact stride (`2040` bytes/line) and exact `GBRG` Bayer order.
- **`libcamera` v0.8.0 + Mesa Adreno 308 OpenGL ES 3.0 GPU debayering**:
  - `1632×1224` input → **30.00 fps** sustained.
  - `1280×720` input → **88.18 fps** sustained.
- **Userspace Camera Apps**: Added [`pmos/megapixels/samsung,j2y18lte.conf`](../pmos/megapixels/samsung,j2y18lte.conf) (verified with `megapixels-findconfig` and `megapixels-getframe`) and GNOME Camera (`snapshot` + `libcamera-gstreamer`).

### Userspace Portal Stack & Sensor Rotation (`270°`)
Two practical integration details show how Device Tree metadata flows all the way up to desktop apps:
1. **Why GNOME Camera (`snapshot`) needed PipeWire**: Unlike Megapixels (which opens `/dev/media0` and `/dev/video0` directly), sandbox-friendly GTK4/GNOME apps request camera streams through **`xdg-desktop-portal` → PipeWire (`pipewire-spa-libcamera`) → WirePlumber → `libcamera`**. Enabling the OpenRC user services `dbus`, `pipewire`, and `wireplumber` (while `pulseaudio-wireplumber` keeps WirePlumber video-only so PulseAudio/QDSP6 audio stays untouched) immediately exposed `Built-in Back Camera` (`hi846`) to `snapshot`.
2. **Fixing an upside-down preview (`rotation = <270>`)**: On initial visual testing, the rear preview was rotated 180° (upside down) with `rotation = <90>`. Changing `rotation = <270>;` in the Device Tree (`hi846@20`) propagates through `v4l2_fwnode_device_parse()` → `V4L2_CID_CAMERA_SENSOR_ROTATION` → `libcamera` → PipeWire (`api.libcamera.rotation = "270"`), while updating `Rotate: 270;` in `samsung,j2y18lte.conf` aligns Megapixels.
3. **Python / Computer Vision Access**: Because raw `/dev/video0` requires Media Controller configuration and outputs packed 10-bit Bayer, Python applications should capture debayered frames via GStreamer `libcamerasrc` (or `pipewiresrc`) with OpenCV or `gst-launch-1.0`. See [`docs/HARDWARE-API.md`](../docs/HARDWARE-API.md) for runnable Python & Bash examples.
4. **Front 5 MP Camera (`Samsung S5K5E3YX`) — Writing a Mainline V4L2/CCI Sensor Driver**: Unlike the rear `HI-846`, mainline Linux `7.1.3` has no upstream driver for `S5K5E3YX`. We authored [`drivers/s5k5e3yx.c`](../drivers/s5k5e3yx.c) using the modern `v4l2-cci` regmap API (`CCI_REG8`/`CCI_REG16`), wiring it to `cci_i2c1` (`0x10`, chip ID `0x5e30`), `MCLK1` (GPIO 27, 24 MHz), `RESET1` (GPIO 38), shared rails (`pm8937_l22`, `reg_cam_vdig`, `reg_cam_vio`), and `camss` `port@1` (`CSIPHY1`, 2 lanes, `448 MHz` link freq = `179.2 Mpix/s`). All 3 modes (`2576×1932@30`, `2560×1440@30`, `640×480@120`, `SGRBG10`) streamed on the first boot at 30.00 fps in `libcamera`, PipeWire (`Built-in Front Camera`), GNOME Camera, and Megapixels! *(We also fixed two upstream Alpine OpenRC bugs so `wireplumber` starts reliably after `pipewire` on login: the `depends()` typo in `/etc/user/init.d/wireplumber` and changing `want wireplumber` to `before wireplumber` in `/etc/user/init.d/pipewire` to break a circular dependency that caused OpenRC to skip `wireplumber` entirely.)*

---

## 9.5 Full 8 MP 4-Lane Capture, ZC535 Autofocus & `libcamera` SoftISP Internals

Getting 2-lane `1632×1224` streaming was milestone one; unlocking the rear camera's full hardware capabilities taught three more classic embedded Linux lessons:

### 1. Upgrading `HI-846` from 2-Lane to Full 8 MP (`3264×2448 @ 30 fps`) 4-Lane
- **Bandwidth Math**: A full 8 MP frame has `LLP = 3800` pixels/line × `FLL = 2526` lines/frame × `30 fps` ≈ **`288 Mpix/s`**. At `10 bits/pixel`, that is **`2,880 Mbps`** total — far above 2-lane MIPI-CSI2 capacity, so it requires all **4 data lanes** (`data-lanes = <0 1 2 3>` on `csiphy0`, `720 Mbps/lane` = **`360 MHz` DDR link frequency**).
- **Hidden Driver Traps We Fixed in `hi846.c`** ([`patches/hi846-fix-streaming-and-4lane.patch`](../patches/hi846-fix-streaming-and-4lane.patch)):
  1. Upstream `hi846.c` already had `hi846_init_4lane[]` containing the exact `3264×2448` register block (`0x0cc0 × 0x0990`, `0x0f2a = 0x4124`), but never added a `3264×2448` entry to `supported_modes[]` or `360 MHz` to `hi846_link_freqs[]`.
  2. `hi846_init_controls()` initialized `V4L2_CID_PIXEL_RATE`'s maximum to the initial mode's rate (`160 Mpix/s`), which would silently clamp `3264×2448`'s `288 Mpix/s`! Widening the max to the highest link frequency fixed it.
  3. **Shared-Rail Reset Timing Bug (`-ENXIO`)**: Once `dw9768` shared `reg_cam_vio` (`1.8 V`, GPIO 39) with `hi846`, back-to-back captures hit `i2c_master_send != 4: -6` (`-ENXIO`) because upstream `hi846_power_on()` only waited **`30–60 µs`** after releasing `reset`! Explicitly asserting `rst_gpio`, waiting `2 ms` after enabling rails + MCLK, releasing `rst_gpio`, and waiting `5 ms` fixed back-to-back captures 100% (`30.00` / `30.01 fps`, exact `9,987,840` bytes/frame).

### 2. Wiring & Proving the ZC535 VCM Autofocus Actuator (`0x0c`)
- **Live Silicon Verification**: With `dw9768.ko` bound to `actuator@c` (`vdd-supply = <&pm8937_l10>` 2.8 V, `vin-supply = <&reg_cam_vio>` 1.8 V) and linked to `hi846` via `lens-focus = <&rear_cam_vcm>`, direct I2C readback of registers `0x00..0x07` on `/dev/i2c-6` (`0x0c`) revealed:
  - `0x00 = 0x53`, `0x01 = 0x03` → **Zinitix `ZC533`/`ZC535` Silicon ID!**
  - `0x02` = Power-down/Active control (`0x00` = active, `0x01` = power-down).
  - `0x03` / `0x04` = 10-bit DAC position MSB/LSB (`focus_absolute=100` → `0x00 0x64`, `700` → `0x02 0xbc`, `0` → `0x00 0x00`), verified with zero I2C errors across 6 concurrent `hi846` captures.
- **Why Linux Camera Apps Don't Auto-Focus Yet**: Even though the kernel exposes `/dev/v4l-subdev*` (`MEDIA_ENT_F_LENS`, `V4L2_CID_FOCUS_ABSOLUTE`) and links it to `hi846`, **`libcamera v0.8.0`'s `simple` pipeline + `softisp` IPA does not implement Contrast-Detection Autofocus (CDAF) yet**. Manual focus works today via `v4l2-ctl`, and automatic CDAF will activate automatically once upstream `libcamera` SoftISP AF lands.

### 3. `libcamera` SoftISP Tuning (`hi846.yaml` / `s5k5e3yx.yaml`) & Why Preview Speed Differs Between Apps
- **Fixing a `640×2448` Distortion Bug**: Upstream `libcamera`'s shipped `hi846.yaml` set `options: max_output_width: 640 / max_output_height: 480`, which clamped width to `640` while leaving height at `2448` (`640×2448`!). Adding clean tuning profiles in [`pmos/libcamera/hi846.yaml`](../pmos/libcamera/hi846.yaml) and [`pmos/libcamera/s5k5e3yx.yaml`](../pmos/libcamera/s5k5e3yx.yaml) (with `BlackLevel: 4096`, `Awb`, `Ccm`, `Adjust`, `Agc`) restored proper 4:3 full-resolution `3256×2448` (rear) and `2568×1932` (front) RGB output.
- **CPU SoftISP (`snapshot`) vs. GPU Shaders (`megapixels`)**: Because MSM8917 has no mainline Qualcomm hardware ISP, `libcamera`'s SoftISP runs debayering + CCM on the 4× 1.4 GHz Cortex-A53 CPUs, so GNOME Camera (`snapshot`) feels heavier at high preview resolutions; **Megapixels** (configured in [`pmos/megapixels/samsung,j2y18lte.conf`](../pmos/megapixels/samsung,j2y18lte.conf) with `3264×2448` 8 MP mode + rear torch `FlashPath`) debayers live viewfinder frames on the **Adreno 308 GPU** via OpenGL ES shaders and stays smooth.

---

## 9.6 Lab 9 & Review Questions

### Hands-On Lab 9
1. **MIPI RAW10 Packing Math**: Each row of `1632` pixels in `SGBRG10P` (`pGAA`) packs 4 10-bit pixels into 5 bytes (the 4 MSBs in bytes 0–3, and the 4 pairs of 2 LSBs in byte 4). Verify by hand why the stride is `2040` bytes/line and one `1632×1224` raw frame is `2,496,960` bytes (~2.38 MiB).
2. **Dynamic Debug Trace**: On a running J2Y, enable `file hi846* +p` in `/sys/kernel/debug/dynamic_debug/control`, capture 3 frames with `megapixels-getframe -v -n 3 -o /tmp/test.raw`, and inspect the exact frame-length and link-frequency values logged in `dmesg`.
3. **Tuning File Inspection**: Inspect `/usr/share/libcamera/ipa/softisp/hi846.yaml` on the phone. Why did `cam -c 1 -I` initially cap processed output width to `640` pixels even though `hi846` streamed `1632×1224` raw frames into `SoftwareIsp`?
4. **Python Computer Vision Capture**: Using `libcamerasrc` + OpenCV (from [`docs/HARDWARE-API.md`](../docs/HARDWARE-API.md)), capture a 10-frame sequence at `640×480` and `1280×720`, save one JPEG, and measure the end-to-end frame rate and CPU utilization (`top`/`mpstat`).

### Review Questions
1. Why was testing `msm_csid0`'s internal Test Pattern Generator (`TPG`) such a powerful diagnostic step when debugging `VFE sof timeout`? Which hardware blocks did it prove working, and which did it isolate as suspect?
2. Compare **Real Bug #6** (`sm5703_fg.c`, negative physical value confused with `-errno`) and **Real Bug #10** (`hi846.c`, positive `pm_runtime_get_if_in_use()` status leaked to callers expecting `0` or `-errno`). What general C API design rule prevents both bugs?
3. Why did `libcamera`'s `SimplePipeline` offload Bayer debayering to the Adreno 308 GPU (`DebayerEGL`) instead of doing it on the Cortex-A53 CPU cores?
