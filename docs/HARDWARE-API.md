# Hardware Sensors, Camera & Media Programming Guide (`j2y18lte`)

A practical Bash & Python reference for accessing every working hardware peripheral on the Samsung Galaxy J2 Pro 2018 (`SM-J250Y`) running mainline Linux `7.1.3` + postmarketOS Edge.

---

## 1. Camera in Python & CLI (`libcamera` / GStreamer / PipeWire)

### Why not read `/dev/video0` directly?
Unlike a USB UVC webcam that sends ready-to-display JPEG/YUYV frames, Qualcomm's `qcom-camss` `/dev/video0` node outputs **raw 10-bit MIPI-packed Bayer** frames (`GBRG10P` from the rear `hi846` or `GRBG10P` from the front `s5k5e3yx`)—and only after Media Controller links (`msm_csiphy0/1 -> msm_csid0 -> msm_ispif0 -> msm_vfe0_rdi0`) and sensor formats are configured via `media-ctl`.

For standard RGB/BGR frames with automatic exposure (AE), auto white balance (AWB), and Adreno 308 GPU debayering, go through **`libcamera`** (`libcamerasrc`) or **PipeWire** (`pipewiresrc`):

```sh
sudo apk add py3-opencv gst-tools
```

### Option A — Python + OpenCV (`libcamerasrc`)
```python
import cv2

pipe = (
    "libcamerasrc ! "
    "video/x-raw,width=1280,height=720,format=BGR ! "
    "appsink drop=true max-buffers=1"
)
cap = cv2.VideoCapture(pipe, cv2.CAP_GSTREAMER)
ret, frame = cap.read()
if ret:
    cv2.imwrite("shot.jpg", frame)
cap.release()
```
- Swap `libcamerasrc` for `pipewiresrc` if you want to share the camera concurrently while PipeWire holds the device.
- To choose explicitly between the **Rear (`hi846`)** and **Front (`s5k5e3yx`)** camera, run `cam -l` to get each camera's ID string and pass `libcamerasrc camera-name="<id>"` (e.g., `...hi846...` or `...s5k5e3yx...`).
- Sensor orientation is declared in the Device Tree (`rotation = <270>` on both sensors) and read by `libcamera` via `V4L2_CID_CAMERA_SENSOR_ROTATION`. If an OpenCV pipeline needs explicit pixel rotation, add `! videoflip video-direction=auto !` (or `90r` / `90l` / `180`).

### Option B — Zero-Dependency Python (`gst-launch-1.0` pipe)
```python
import subprocess
import numpy as np

w, h = 640, 480
cmd = [
    "gst-launch-1.0", "-q",
    "libcamerasrc", "num-buffers=1", "!",
    f"video/x-raw,width={w},height={h},format=RGB", "!",
    "fdsink", "fd=1",
]
raw = subprocess.check_output(cmd)
img = np.frombuffer(raw, dtype=np.uint8).reshape((h, w, 3))
```

### Option C — Quick CLI Capture (`cam`) & Manual Rear Focus (`ZC535` VCM)
```sh
cam -l                                                      # List cameras (1=Front s5k5e3yx, 2=Back hi846)
cam -c 2 --capture=5 -s role=still -F/tmp/rear8mp-#.ppm     # Full 8 MP rear still (3256x2448 RGB)
cam -c 2 --capture=5 -s role=raw,width=3264,height=2448     # Full 8 MP rear raw10 (30 fps)
cam -c 1 --capture=5 -s role=still -F/tmp/front5mp-#.ppm    # Full 5 MP front still (2568x1932 RGB)

# Manual Rear Lens Focus (ZC535 VCM @ 0x0c via dw9768, 0=infinity .. 1023=macro)
v4l2-ctl -d "$(media-ctl -e 'dw9768 6-000c')" --set-ctrl focus_absolute=450
```
*(Note: `libcamera v0.8.0`'s `simple`/`softisp` IPA does not implement automatic Contrast-Detection Autofocus yet, so the kernel VCM subdev is controlled manually via `v4l2-ctl` until upstream SoftISP AF lands.)*

### Desktop Camera Apps
- **Megapixels (`megapixels`)** *(Recommended for smooth live preview)*: Drives `qcom-camss` directly using Adreno 308 OpenGL ES GPU shaders for debayering, supporting Rear 8 MP (`hi846`, `3264×2448`, `Rotate: 270;`, rear torch `FlashPath: "/sys/class/leds/white:torch"`) and Front 5 MP (`s5k5e3yx`, `2576×1932`, `Rotate: 270;`, `Mirror: true;`) via `/usr/share/megapixels/config/samsung,j2y18lte.conf`.
- **GNOME Camera (`snapshot`)**: Connects via `xdg-desktop-portal` → PipeWire (`pipewire-spa-libcamera`) → WirePlumber → `libcamera` using `/usr/share/libcamera/ipa/softisp/{hi846,s5k5e3yx}.yaml`. Because SoftISP debayers on the Cortex-A53 CPU cores, high-res live preview is heavier than Megapixels. Requires OpenRC user services `dbus`, `pipewire`, and `wireplumber` (configured automatically by `scripts/deploy-to-device.sh`).

---

## 2. Video & Media Players

| Player | Install | Notes |
|---|---|---|
| **VLC** | `sudo apk add vlc` | Full-featured player & streaming tool. |
| **Clapper** | `sudo apk add clapper` | Touch-friendly GTK4/Wayland player, ideal for Phosh. |
| **mpv** | `sudo apk add mpv` | Lightweight CLI/Wayland player (`mpv --vo=gpu video.mp4`). |

> **Alpine Edge `clapper-0.10.0-r1` Workaround**: If Clapper reports `Configured videosink glsinkbin0 is not working`, its GL importer plugins are missing an `RPATH` for `/usr/lib/gstreamer-1.0/libgstclapper.so`. Fix it with one symlink (also applied automatically by `scripts/deploy-to-device.sh`):
> ```sh
> sudo ln -sf gstreamer-1.0/libgstclapper.so /usr/lib/libgstclapper.so
> ```

---

## 3. Hardware Sensor & Actuator Map

> **Tip**: Always resolve `/sys/bus/iio/devices/iio:device*`, `/sys/class/hwmon/hwmon*`, and `/dev/input/event*` by their `name` file rather than hardcoding numeric indices, since probe order can change across reboots.

| Peripheral | Linux Subsystem / Lookup Name | Key Attributes / Controls |
|---|---|---|
| **3-Axis Accelerometer** (`ST LIS2HH12`) | IIO (`name=lis2hh12`) | `in_accel_{x,y,z}_raw` × `in_accel_x_scale` (`0.000598` -> m/s²) |
| **Ambient Light** (`Sensortek STK3013`) | IIO (`name=stk3310`) | `in_illuminance_raw` × `in_illuminance_scale` (`0.1` -> lux) |
| **Proximity** (`Sensortek STK3013`) | IIO (`name=stk3310`) | `in_proximity_raw` (higher = closer) |
| **PMIC ADC** (`PM8937 VADC`) | IIO (`name=200f000.spmi:pmic@0:adc@3100`) | `in_temp8_input`, `in_voltage*_input` |
| **Battery / Fuel Gauge** (`SM5703 FG`) | `/sys/class/power_supply/sm5703-battery/` | `capacity` (%), `status`, `voltage_now` (µV), `current_now` (µA), `temp` (0.1 °C) |
| **Charger & Charge Limit** (`SM5703`) | `/sys/class/power_supply/sm5703-charger/` | `online`, `status`, `charge_control_limit` (`0`=charge / `1`=pause), `current_max`, `constant_charge_current_max`, `constant_charge_voltage_max` |
| **Thermal Zones** | `/sys/class/hwmon/hwmon*` (`cpu0_thermal`..`cpu3_thermal`, `gpu_thermal`, `pm8937_thermal`, `camera_thermal`, `sm5703_battery`) | `temp1_input` (m°C -> ÷ 1000) |
| **Rear Torch / Flashlight** (`SM5703`) | `/sys/class/leds/white:torch/brightness` | Integer `0` (off) .. `12` (max) |
| **Front Selfie LED** (`KTD2692`) | `/sys/class/leds/led/brightness` | Integer `0` (off) .. `8` (max) |
| **Vibration Motor** (`regulator-haptic`) | Input FF (`name=regulator-haptic`) | Linux Force-Feedback (`evdev` `FF_RUMBLE` / `fbcli`) |
| **Buttons, Touchkeys & Headset Jack** | Input (`pm8941_pwrkey`, `pm8941_resin`, `GPIO Buttons`, `ABOV A96T316 Touchkeys`, `samsung-j2y18lte Headset Jack`) | Standard Linux `evdev` key/switch events |
| **Rear Autofocus VCM** (`Zinitix ZC535`) | V4L2 Lens (`media-ctl -e 'dw9768 6-000c'`) | `V4L2_CID_FOCUS_ABSOLUTE` (`0` = infinity .. `1023` = macro, `pm8937_l10` `2.8 V`) |
| **GNSS / GPS** (`Qualcomm MPSS LOC`) | `ModemManager` (`qrtr://0`) + `GeoClue` | `mmcli -m 0 --location-enable-gps-nmea --location-enable-gps-raw`, XTRA A-GPS (`xtra3grc.bin`) |
| **USB OTG Host (`5 V` VBUS)** | `/sys/class/extcon/extcon0/state`, `/sys/devices/platform/soc@0/78db000.usb/ci_hdrc.0/role`, `sm5703_vbus` regulator | Automatic `USB-HOST=1` + 5 V (`0.9 A`) VBUS boost on unpowered OTG adapters (USB mice, keyboards, storage, audio, serial) |

---

## 4. Bash Examples

```bash
# Helper: resolve IIO sysfs directory by sensor name
iio_by_name() {
    grep -rl "^$1$" /sys/bus/iio/devices/iio:device*/name | sed 's|/name$||'
}

# 1. Accelerometer (m/s^2)
ACC=$(iio_by_name lis2hh12)
awk -v x="$(cat "$ACC/in_accel_x_raw")" \
    -v y="$(cat "$ACC/in_accel_y_raw")" \
    -v z="$(cat "$ACC/in_accel_z_raw")" \
    -v s="$(cat "$ACC/in_accel_x_scale")" \
    'BEGIN { printf "Accel: X=%.2f Y=%.2f Z=%.2f m/s^2\n", x*s, y*s, z*s }'

# 2. Ambient light (lux) and proximity
STK=$(iio_by_name stk3310)
awk -v l="$(cat "$STK/in_illuminance_raw")" \
    -v s="$(cat "$STK/in_illuminance_scale")" \
    -v p="$(cat "$STK/in_proximity_raw")" \
    'BEGIN { printf "Light: %.1f lux | Prox: %d\n", l*s, p }'

# 3. Battery status
BAT=/sys/class/power_supply/sm5703-battery
echo "Battery: $(cat "$BAT/capacity")% ($(cat "$BAT/status")), \
$(awk '{printf "%.2fV", $1/1e6}' "$BAT/voltage_now"), \
$(awk '{printf "%.0fmA", $1/1e3}' "$BAT/current_now"), \
$(awk '{printf "%.1fC", $1/10}' "$BAT/temp")"

# 4. Thermal sensors
for h in /sys/class/hwmon/hwmon*; do
    [ -r "$h/temp1_input" ] && awk -v n="$(cat "$h/name")" \
        '{printf "%-18s %.1fC\n", n, $1/1000}' "$h/temp1_input"
done

# 5. Rear flashlight (0..12) and front selfie LED (0..8)
echo 6 | sudo tee /sys/class/leds/white:torch/brightness
sleep 1
echo 0 | sudo tee /sys/class/leds/white:torch/brightness

echo 4 | sudo tee /sys/class/leds/led/brightness
sleep 1
echo 0 | sudo tee /sys/class/leds/led/brightness

# 6. Trigger haptic buzz (via feedbackd)
fbcli -E message-new-instant

# 7. GPS / GNSS (stand outdoors or near a window; turn off afterward to save battery)
sudo mmcli -m 0 --location-enable-gps-raw --location-enable-gps-nmea
sudo mmcli -m 0 --location-set-gps-refresh-rate=1
sudo mmcli -m 0 --location-get
sudo mmcli -m 0 --location-disable-gps-raw --location-disable-gps-nmea
```

---

## 5. Python Examples

### Reading Sysfs Sensors (Python Standard Library — Zero Extra Packages)
```python
from pathlib import Path


def find_iio(name: str) -> Path:
    for dev in Path("/sys/bus/iio/devices").glob("iio:device*"):
        name_file = dev / "name"
        if name_file.exists() and name_file.read_text().strip() == name:
            return dev
    raise FileNotFoundError(f"IIO device not found: {name}")


# Accelerometer (m/s^2)
acc = find_iio("lis2hh12")
scale = float((acc / "in_accel_x_scale").read_text())
ax, ay, az = [int((acc / f"in_accel_{axis}_raw").read_text()) * scale for axis in "xyz"]
print(f"Accel: x={ax:.2f}, y={ay:.2f}, z={az:.2f} m/s^2")

# Light (lux) & Proximity
stk = find_iio("stk3310")
lux = int((stk / "in_illuminance_raw").read_text()) * float((stk / "in_illuminance_scale").read_text())
prox = int((stk / "in_proximity_raw").read_text())
print(f"Light: {lux:.1f} lux | Proximity: {prox}")

# Battery
bat = Path("/sys/class/power_supply/sm5703-battery")
print(
    f"Battery: {(bat / 'capacity').read_text().strip()}% "
    f"({(bat / 'status').read_text().strip()}) "
    f"{int((bat / 'voltage_now').read_text()) / 1e6:.2f}V "
    f"{int((bat / 'current_now').read_text()) / 1e3:.0f}mA "
    f"{int((bat / 'temp').read_text()) / 10:.1f}C"
)

# Thermal zones
for h in sorted(Path("/sys/class/hwmon").glob("hwmon*")):
    t = h / "temp1_input"
    if t.exists():
        print(f"{(h / 'name').read_text().strip():18s}: {int(t.read_text()) / 1000:.1f}C")
```

### Vibrator & Hardware Buttons (`evdev`)
```sh
sudo apk add py3-evdev
```

```python
import time
from evdev import InputDevice, list_devices, ecodes, ff


def find_input(name: str) -> InputDevice:
    for path in list_devices():
        dev = InputDevice(path)
        if dev.name == name:
            return dev
    raise FileNotFoundError(f"Input device not found: {name}")


# Buzz the vibrator for 250 ms
vib = find_input("regulator-haptic")
rumble = ff.Rumble(strong_magnitude=0xFFFF, weak_magnitude=0xFFFF)
effect = ff.Effect(
    ecodes.FF_RUMBLE,
    -1,
    0,
    ff.Trigger(0, 0),
    ff.Replay(250, 0),
    ff.EffectType(ff_rumble_effect=rumble),
)
eid = vib.upload_effect(effect)
vib.write(ecodes.EV_FF, eid, 1)
time.sleep(0.3)
vib.erase_effect(eid)

# Listen to Home / Vol+ presses
btns = find_input("GPIO Buttons")
for ev in btns.read_loop():
    if ev.type == ecodes.EV_KEY:
        print(ecodes.KEY[ev.code], "DOWN" if ev.value else "UP")
```

---

## 6. Ideas for Undergraduate Lab Projects
1. **Motion-Triggered Security Cam**: Poll `lis2hh12` or `stk3310` proximity in Python; on trigger, capture a `1280×720` frame via `libcamerasrc`, blink the rear torch, and serve snapshots over HTTP in **Server Mode**.
2. **Containerized Sensor Telemetry API**: Package a Python Flask/FastAPI endpoint in a **rootless Podman** container exposing `/metrics` (battery, thermals, lux, acceleration) for Prometheus/Grafana while running in Server Mode.
3. **Tilt-Controlled Flashlight**: Map accelerometer roll/pitch angle to `/sys/class/leds/white:torch/brightness` (`0..12`) with a proximity safety cutoff.
