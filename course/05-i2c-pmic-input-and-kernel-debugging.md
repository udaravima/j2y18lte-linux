# Module 5: I2C Buses, PMIC/Battery/Touch Drivers & Real Kernel Bug Hunting

> **Core Question**: *How do you connect a smartphone's dozen tiny peripheral chips (touchscreen, touchkeys, power rails, battery gauge, USB detector, accelerometer, proximity sensor, vibration motor, flash LED)—and how do you hunt down subtle kernel bugs when a chip probes cleanly yet refuses to work?*

---

## 5.1 Hardware I2C vs. Bit-Banged `i2c-gpio`

Almost every low-speed peripheral in a smartphone sits on an **I2C** two-wire bus (`SDA` data + `SCL` clock). On the SM-J250Y, Samsung uses **6 separate I2C buses**:

| Bus in Linux | Type | Pins (SDA/SCL) | Connected Chips (7-bit I2C Addr) |
|---|---|---|---|
| `i2c-0` (`i2c-muic`) | Bit-banged `i2c-gpio` | GPIO 16 / 17 | **SM5703 MUIC** (`0x25`, IRQ 28) |
| `i2c-1` (`i2c-sm5703`) | Bit-banged `i2c-gpio` | GPIO 18 / 19 | **SM5703 PMIC Regulators** (`0x49`) |
| `i2c-2` (`i2c-fg`) | Bit-banged `i2c-gpio` | GPIO 6 / 7 | **SM5703 Fuel Gauge** (`0x71`) |
| `i2c-3` (`i2c-tkey`) | Bit-banged `i2c-gpio` | GPIO 20 / 21 | **ABOV A96T316AU Touchkeys** (`0x20`, IRQ 124) |
| `i2c-4` (`blsp1_i2c3`) | Hardware QUP I2C (`78b7000`) | GPIO 10 / 11 | **Imagis IST3038H Touchscreen** (`0x50`, IRQ 65) |
| `i2c-5` (`blsp2_i2c2`) | Hardware QUP I2C (`7af6000`) | GPIO 22 / 23 | **STMicro LIS2HH12** accel (`0x1D`, IRQ 42) + **STK3013** prox/light (`0x48`, IRQ 43) |

**Why did Samsung bit-bang 4 buses with `i2c-gpio`?**
The MSM8917 only has a limited number of hardware BLSP/QUP serial engines, and some are reserved for UART, SPI, or secure peripherals. Linux's `i2c-gpio` driver toggles two ordinary open-drain GPIO pins in software to speak standard I2C—plenty fast for a battery gauge or touchkey controller!

*(Bonus catch: upstream `msm8917.dtsi` only defined `blsp2_spi2: spi@7af6000`, not `blsp2_i2c2`! Because Qualcomm QUP blocks can run in SPI *or* I2C mode depending on pinctrl `blsp_i2c6`, we added `blsp2_i2c2: i2c@7af6000` directly in our board DTS.)*

---

## 5.2 Leveraging Upstream Drivers First (Smart Engineering!)

Before writing new C code, always check what mainline Linux `7.1.3` **already has**:
1. **SM5703 MUIC (`siliconmitus,sm5703-muic`)**: Already supported in `drivers/extcon/extcon-sm5502.c`!
   - **Safety technique**: On our first test boot, we kept `extcon-usb-dummy` on `&usb` while probing `&muic` separately, so our USB shell could never be lost. Once `/sys/class/extcon/extcon0/state` reported `USB=1 / SDP=1`, we safely switched `&usb` and `&usb_hs_phy` over to `&muic`!
2. **Imagis IST3038H Touchscreen (`imagis,ist3038h`)**: Already in `drivers/input/touchscreen/imagis.c`—though we later discovered a real upstream bug in it (see Section 5.4!).
3. **STMicro K2HH Accelerometer (`st,lis2hh12`)**: Already in `drivers/iio/accel/st_accel_i2c.c`.
4. **Sensortek STK3013 Proximity & Light Sensor (`sensortek,stk3013`)**: Already in `drivers/iio/light/stk3310.c`.
5. **Front Flash LED (`kinetic,ktd2692`)**: Already in `drivers/leds/flash/leds-ktd2692.c` (single-wire pulse protocol on GPIO 40).
6. **ERM Vibration Motor (`regulator-haptic`)**: Already in `drivers/input/misc/regulator-haptic.c` — just needed the 3.3 V `sm5703_ldo2` regulator!

---

## 5.3 Writing Three Clean Kernel Drivers From Vendor Register Maps

Three chips had **no driver in `linux-msm89x7`**, so we audited their registers in Samsung's `3.18.120` source and wrote clean, minimal mainline-style drivers:

### Driver 1: SM5703 PMIC — Unified Regulators, Charger, 5 V OTG Boost & Rear Torch ([`drivers/sm5703-regulator.c`](../drivers/sm5703-regulator.c))
- **Address**: `0x49` on `i2c-sm5703` (plus hardware charge-enable pin `nCHG` on **GPIO 129**, active-low).
- **Voltage Rails**: Device ID at `0x1E` (reads `0x01`); `USBLDO1/2` fixed 4.8 V enable bits in `0x0C` (bits 6 & 7); `LDO1` (`0x1A`), `LDO2` (`0x1B`), `LDO3` (`0x1C`) each use bit 3 for enable and bits `[2:0]` to index `[1.5, 1.8, 2.6, 2.8, 3.0, 3.3, 3.3, 3.3] V`; `BUCK` (`0x1D`) uses bit 6 for enable and bits `[4:0]` for `1.0..3.0 V`.
- **Unified Operation Mode State Machine (`SM5703_REG_CNTL` = `0x0c`, `sm5703_update_opmode_locked()`)**: One critical PMIC engineering lesson is that the SM5703 shares a **single internal boost/buck switching stage** across three mutually interacting features—charging, 5 V USB OTG host power, and the rear flash LED—controlled by bits `[2:0]` of `0x0c`:
  - `0x04` (`CHARGING_OFF`): USB VBUS still powers the phone's `VSYS` rail, while battery charging is paused (paired with `nCHG` GPIO 129 deasserted HIGH).
  - `0x05` (`CHARGING_ON`): Normal battery charging from USB/wall input (also powers rear torch when `VBUSOK` is present).
  - `0x06` (`FLASH_BOOST`, 4.5 V): Boosts battery voltage to drive the rear torch LED when unplugged.
  - `0x07` (`USB_OTG`, 5.0 V / 0.9 A current limit, `BSTOUT = 5.0 V`): Boosts battery voltage onto USB VBUS to power unpowered OTG peripherals (mice, keyboards, flash drives, USB-serial dongles) *and* can simultaneously power the rear torch!
- **Three Linux Abstractions from One Driver**:
  1. **Regulators (`regulator_ops`)**: 6 LDO/Buck rails + `sm5703_vbus` (wired as `vbus-supply = <&sm5703_vbus>` on `&usb`, so plugging a passive micro-USB OTG adapter automatically switches `ci_hdrc` to host mode and turns on 5 V VBUS!).
  2. **Rear Flashlight (`devm_led_classdev_register`)**: `/sys/class/leds/white:torch` (`0..12` = 20–130 mA via `FLED_CNTL1`/`FLED_CNTL3`), picked up automatically by `feedbackd` and Phosh's Torch quick-setting toggle.
  3. **Charger Power Supply (`devm_power_supply_register`, `POWER_SUPPLY_TYPE_USB`)**: `/sys/class/power_supply/sm5703-charger/` exposing `online`, `status`, `current_max`, `constant_charge_current_max`, `constant_charge_voltage_max` (`4.35 V`), and `charge_control_limit` (`0` = normal charging, `1` = hardware charge pause). **Server Mode** (`pmos/server-mode/`) uses this to cap 24/7 plugged-in battery charge at **80%** (with 75% resume hysteresis) to prevent battery swelling!
- **Payoff**: Turning on `sm5703_ldo1` (`2.8 V`) immediately brought up **STK3013** proximity/light; `sm5703_ldo2` (`3.3 V`) enabled the **vibration motor**; `white:torch` enabled the **rear flashlight**; `sm5703_vbus` unlocked **unpowered USB OTG**; and `sm5703-charger` unlocked **hardware 80% battery protection**!

### Driver 2: SM5703 Battery Fuel Gauge ([`drivers/sm5703_fg.c`](../drivers/sm5703_fg.c))
- **Address**: `0x71` on `i2c-fg`.
- **Fixed-Point 8.8 Register Encoding**: Embedded fuel gauges avoid floating-point hardware by storing values in 16-bit little-endian fixed-point words (high byte = integer part, low byte = fraction in units of $1/256$):
  - `0x00`: Device ID (`0x000a`)
  - `0x05`: State of Charge (SOC %) — `(raw & 0xff00) >> 8`
  - `0x06` / `0x07`: OCV / Live Voltage — `(((raw & 0x0700) >> 8) * 1000 + ((raw & 0xff) * 1000) / 256)` mV
  - `0x08`: Signed Current (bit 15 = sign) — same 3.8 fixed-point in mA (negative = discharging, positive = charging)
  - `0x09`: Signed Temperature (bit 15 = sign) — tenths of °C
- **Linux abstraction**: Registers a `POWER_SUPPLY_TYPE_BATTERY` device (`sm5703-battery`), which feeds directly into `upower` and Phosh's top-bar battery percentage & charging icon!

### Driver 3: ABOV A96T316AU Capacitive Touchkeys ([`drivers/abov_a96t316.c`](../drivers/abov_a96t316.c))
- **Address**: `0x20` on `i2c-tkey`, powered by a fixed GPIO 95 regulator (`reg_vdd_tkey`), interrupt on GPIO 124 (falling edge).
- **Protocol**: On every touch/release interrupt, read 1 byte from register `0x07` (`ABOV_REG_BTNSTATUS_NEW`):
  - Bits `[1:0]` = Recents key (`menu_data`), bits `[3:2]` = Back key (`back_data`).
  - `0` = no change, `1` = released, `2` = pressed (`pressed = !(data % 2)`).
  - Emits standard Linux `KEY_APPSELECT` and `KEY_BACK` input events!

---

## 5.4 Five Classic Systems Bugs We Caught & Fixed

These five real bugs are textbook Computer Science lessons—worth studying carefully!

### Real Bug #6: Negative Return Value Confused with `-errno` (`sm5703_fg.c`)
- **Symptom in `dmesg`**:
  ```text
  power_supply sm5703-battery: driver failed to report `current_now' property: -441000
  ```
- **What went wrong**: Our first version of `sm5703_fg_get_current_ua()` returned an `int` carrying *either* a negative Linux error code (`-EIO`) *or* the battery current in microamps. When the battery was discharging at **−441 mA (`-441000 µA`)**, the caller wrote:
  ```c
  ret = sm5703_fg_get_current_ua(fg->client);
  if (ret < 0)
      return ret;   // BUG! Treated -441000 uA as an error code!
  ```
- **Lesson & Fix**: In C kernel APIs, **never multiplex signed physical values (current, temperature) with negative `-errno` return codes.** Return `0` / `-errno` as the function status, and pass an explicit output pointer `int *ua`:
  ```c
  static int sm5703_fg_get_current_ua(struct i2c_client *client, int *ua);
  ```

### Real Bug #7: Hunting Down a Real Upstream Linux `7.1.3` Bug (`imagis.c` IST3038H!)
- **Symptom**: Once postmarketOS Phosh booted, the lock-screen PIN pad appeared crisp and beautiful—**but tapping the numbers did nothing!**
- **Investigation**: We ran `evtest` on `/dev/input/event4` (`Imagis capacitive touchscreen`) and tapped the screen:
  - `BTN_TOUCH` (down/up) and `ABS_MT_TRACKING_ID` *were* firing—so the IRQ and I2C interrupt-status read (`0xB00B0104`) worked!
  - **Yet `ABS_MT_POSITION_X` and `ABS_MT_POSITION_Y` never moved** (stuck forever at `x=33, y=264`, raw register word `0x81021108`)!
- **Root Cause Analysis**: We compared upstream `drivers/input/touchscreen/imagis.c` against Samsung's downstream `ist30xxc` driver:
  - Mainline Linux read touch coordinates from plain HIB address `0xB00B0108` (`IST3038C_REG_TOUCH_COORD`).
  - On **IST3038H**, the firmware only updates the HIB coordinate buffer when the register address has the **burst-access bit (`BIT(27)`)** set (`0xB80B0108` — matching downstream `ist30xx_burst_read(..., bit_en=true)`) AND uses multi-finger offset indexing (`protocol_b = true`)!
- **The 5-Line Fix** ([`patches/imagis-ist3038h-burst-coord.patch`](../patches/imagis-ist3038h-burst-coord.patch)):
  ```c
  #define IST3038H_BURST_ACCESS BIT(27)

  static const struct imagis_properties imagis_3038h_data = {
      .interrupt_msg_cmd = IST3038C_REG_INTR_MESSAGE,
      .touch_coord_cmd   = IST3038C_REG_TOUCH_COORD | IST3038H_BURST_ACCESS,
      .whoami_cmd        = IST3038C_REG_CHIPID,
      .whoami_val        = IST3038H_WHOAMI,
      .protocol_b        = true,
  };
  ```
- **Verification**: Rebuilt the kernel, booted Phosh, typed PIN `147147` on the glass—**instant, smooth multi-touch unlock!**

### Real Bug #8: Hidden Power Dependencies & Upside-Down Accelerometer Axes
1. **STK3013 didn't show up at all on first attempt**: Checking `drivers/iio/light/stk3310.c` showed the upstream driver doesn't call `regulator_get()` at all. Setting `regulator-boot-on; regulator-always-on;` on `sm5703_ldo1` (2.8 V sensor VDD) and `pm8937_l17` (2.8 V IR LED) powered the chip before `stk3310_probe()` ran.
2. **Accelerometer orientation (`mount-matrix`)**: Downstream `k2hh` negated Z, and `st_accel` raw axes were inverted relative to `iio-sensor-proxy`. Adding a standard 3×3 `mount-matrix` (`-1, 0, 0 / 0, -1, 0 / 0, 0, -1`) in the Device Tree fixed screen auto-rotation cleanly without touching driver code.

### Real Bug #9: I2C Repeated-START vs. Separate STOP Transactions (`abov_a96t316.c`)
- **Symptom**: `abov_a96t316` probed with `fw=0x00` and fired **0 interrupts** when tapping the capacitive Back and Recents keys.
- **Root Cause Analysis**: Comparing our driver against Samsung's downstream `abov_tk_t316.c` exposed two subtle hardware requirements of the ABOV 8051 microcontroller:
  1. **Boot time**: After enabling its 2.8 V rail (`GPIO 95`), the MCU takes **~150 ms** to boot its firmware — our initial 60 ms delay queried it while it was still in reset!
  2. **I2C framing**: Standard `i2c_smbus_read_byte_data()` sends `[START | addr+W | reg | REPEATED-START | addr+R | byte | STOP]`. The ABOV firmware only responds reliably to **two separate single-message transactions** with an explicit `STOP` in between: first `i2c_transfer(write reg + STOP)`, then `i2c_transfer(read byte + STOP)`.
- **Verification**: Updating `ABOV_RESET_DELAY_MS` to `150` and splitting the I2C read immediately returned **`fw=0x0b`** and fired live `KEY_BACK` / `KEY_APPSELECT` interrupts on every tap!

### Real Bug #10: Upstream Linux `7.1.3` `s2idle` Suspend NULL-Pointer Crash (`imagis.c`)
- **Symptom**: Entering `s2idle` sleep (`rtcwake -m mem -s 5` or Phosh battery auto-suspend) froze the phone hard and required a forced reboot.
- **Debugging Methodology (`pstore` / `console-ramoops-0`)**: Because the screen turns off and USB drops before the crash, there is nowhere to print a stack trace—*unless* the kernel logs into reserved physical RAM (`ramoops` at `0x9ff00000`) that survives a warm reset! We booted with `console_suspend=N` (keeping console logging alive during suspend) and `CONFIG_PM_SLEEP_DEBUG=y`, triggered `rtcwake -m mem -s 5`, forced a reboot, and immediately read `/sys/fs/pstore/console-ramoops-0`.
- **The Smoking Gun**:
  ```text
  Unable to handle kernel NULL pointer dereference at virtual address 0000000000000010
  pc : imagis_suspend+0x1c/0x80
  ```
- **Root Cause Analysis**: In upstream `drivers/input/touchscreen/imagis.c`, `imagis_suspend()` retrieves the driver's private struct via `struct imagis_ts *ts = i2c_get_clientdata(client);` and immediately dereferences `ts->input_dev` (at offset `0x10`). **Yet `imagis_probe()` never called `i2c_set_clientdata(i2c, ts)`!** So `i2c_get_clientdata(client)` returned `NULL` on every suspend.
- **The 1-Line Fix** ([`patches/imagis-fix-suspend-null-deref.patch`](../patches/imagis-fix-suspend-null-deref.patch)):
  ```c
  i2c_set_clientdata(i2c, ts);
  ```
- **Verification**: With that single line in `imagis_probe()`, `rtcwake -m mem -s 5` completed cleanly in both synchronous (`pm_async=0`) and default asynchronous (`pm_async=1`) modes: **90 ms** device suspend, RTC alarm wake (`pm8xxx_rtc_alarm`), **185 ms** device resume, and automatic Wi-Fi reconnect in ~1 s!

---

## 5.5 Lab 5 & Review Questions

### Hands-On Lab 5
1. Inspect [`drivers/sm5703_fg.c`](../drivers/sm5703_fg.c). Suppose `SM5703_FG_REG_VOLTAGE` returns raw 16-bit hex `0x0440`. Calculate the voltage in millivolts by hand, and verify your answer in microvolts.
2. Suppose `SM5703_FG_REG_CURRENT` returns `0x80B4`. Is the battery charging or discharging? What is the magnitude in mA?
3. Inspect [`patches/imagis-ist3038h-burst-coord.patch`](../patches/imagis-ist3038h-burst-coord.patch) and compute the exact 32-bit hex value of `IST3038C_REG_TOUCH_COORD | IST3038H_BURST_ACCESS`.

### Review Questions
1. Why did we test `sm5703-muic` on a separate boot *before* switching `&usb` away from `extcon-usb-dummy`?
2. Explain why `evtest` showing `BTN_TOUCH` events without `ABS_MT_POSITION_X/Y` immediately ruled out an IRQ or power-supply problem and pointed straight to coordinate register reads.
3. Why is a Device Tree `mount-matrix` better than hardcoding axis negation inside the `st_accel` C driver?
