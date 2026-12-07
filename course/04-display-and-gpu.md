# Module 4: Display Pipelines, MIPI-DSI & Writing a DRM Panel Driver

> **Core Question**: *Our phone booted Linux `7.1.3`, but the screen turned solid blue/purple. How do pixels travel from Linux to an AMOLED display, and how do we write a real Linux DRM panel driver from scratch using only Samsung's downstream DTSI?*

---

## 4.1 How a Smartphone Display Pipeline Works

On a Qualcomm MSM8917 SoC, getting an image onto the glass requires four hardware blocks working in strict lockstep:

```
  Userspace (Phosh/Wayland or fbcon)
               │  Draws RGBA framebuffers into RAM (Adreno 308 GPU accelerates compositing)
               ▼
  1. MDP5 Display Controller (1a01000) — Reads pixels from RAM via IOMMU at 60 FPS
               │
               ▼
  2. MIPI-DSI Host Controller (1a94000) — Packetizes pixels + DCS commands into DSI frames
               │
               ▼
  3. 28nm DSI PHY & PLL (1a94a00)      — Generates the ~500 MHz high-speed serial bit clock
               │                         (2 differential data lanes + 1 clock lane)
               ▼
  4. Samsung EA8061S Panel IC          — AMOLED driver chip bonded to the glass (540×960)
     (powered by GPIO 64 3.0V + L6 1.8V, reset by GPIO 60)
```

Linux's **DRM/KMS (`drivers/gpu/drm/msm`)** driver already knows how to drive blocks 1, 2, and 3 on MSM8917. The only missing piece was block 4: a **DRM Panel Driver** that tells Linux the exact power sequence, reset pulse, initialization commands, timing porches, and brightness control for our **Samsung `EA8061S_AMS498QV01`** Super AMOLED panel!

---

## 4.2 Why `lmdpdg` Didn't Auto-Generate Our Driver

Normally, mainliners run `linux-mdss-dsi-panel-driver-generator` (`lmdpdg`) on a vendor panel DTSI. When we ran `lmdpdg` on Samsung's `dsi_panel_EA8061S_AMS498QV01_qHD_octa_video.dtsi`, it failed for two reasons:
1. Samsung's DTSI is a DTS fragment (`&mdss_mdp { ... }`), not a standalone compiled DTB.
2. Samsung moves critical commands—including **`0x29` (Display On)**, **gamma (`0xCA`)**, **ELVSS (`0xB6`)**, and **AID brightness (`0xB2`)**—into proprietary `samsung,*` properties instead of standard Qualcomm `qcom,mdss-dsi-on-command`!

So we read Samsung's DTSI and `ss_dsi_panel_EA8061S_AMS498QV01.c` directly, and wrote a clean native Linux `7.1.3` driver: [`drivers/panel-samsung-ea8061s-ams498qv01.c`](../drivers/panel-samsung-ea8061s-ams498qv01.c).

---

## 4.3 Decoding the Panel Math & Init Sequence

### 1. Timing Porches & Pixel Clock Verification
Video-mode MIPI-DSI panels act like tiny digital monitors with invisible blanking margins ("porches") around the visible 540×960 pixels:

| Parameter | Value from Samsung DTSI | Meaning |
|---|---|---|
| Active pixels | `540 × 960` (24 bpp RGB888) | Visible screen (`62 mm × 110 mm`) |
| Horizontal porches | `hfp=126`, `hpw=1`, `hbp=43` | `htotal = 540 + 126 + 1 + 43 = 710` |
| Vertical porches | `vfp=4`, `vpw=1`, `vbp=11` | `vtotal = 960 + 4 + 1 + 11 = 976` |
| Pixel clock @ 60 Hz | `710 × 976 × 60 / 1000` | **`41,577 kHz`** (`41.58 MHz`) |

**Sanity check**: With **2 DSI data lanes** (`data-lanes = <0 1>`) at 24 bits/pixel:
$$\text{DSI bit clock} = \frac{41.5776\text{ MHz} \times 24}{2} = 498.93\text{ MHz}$$
Samsung's downstream DTSI specifies `qcom,mdss-dsi-panel-clockrate = <500000000>` (500 MHz)! Matching within 0.2% confirms our timings and lane count are 100% exact.

### 2. Power & Reset Sequencing
From `msm8917-sec-j2y18lte-display-r02.dtsi`:
- **3.0 V panel rail (`vdd3`)**: Fixed GPIO regulator on **GPIO 64** (`enable-active-high`, `regulator-boot-on`).
- **1.8 V I/O rail (`vddio`)**: `pm8937_l6`.
- **LP11 before reset**: `ctx->panel.prepare_prev_first = true` ensures the DSI PHY enters the electrical LP11 idle state *before* we pulse reset.
- **Reset pulse (`GPIO 60`, active-low)**: High 20 ms → Low (reset asserted) 20 ms → High (released) 150 ms.

### 3. Translating Hex Command Packets to Linux MIPI-DSI Calls
Samsung's DTSI stores raw DSI packets like:
```dts
39 01 00 00 00 00 03 F0 5A 5A   /* 0x39 = DCS Long Write, len=3: cmd 0xF0, args 0x5A 0x5A */
05 01 00 00 14 00 02 11 00      /* 0x05 = DCS Short Write, delay=0x14 (20ms): Sleep Out (0x11) */
```
In Linux `7.1.3`, these translate cleanly into `mipi_dsi_dcs_write_seq_multi()`:
1. `0xF0, 0x5A, 0x5A` — Unlock Samsung Level-1 manufacturer registers ("Test Key Enable").
2. `0xBA, 0xC4` — Source slew rate.
3. `0xCA, ...` (33 bytes) — Default 360 nit Gamma 2.2 curve.
4. `0xB2, 0x00, 0x00, 0x00, 0x0A` — AID (AMOLED Impulse Driving) duty cycle.
5. `0xB6, 0xCC, 0x87` — ELVSS negative OLED cathode voltage for 360 nit.
6. `0xF7, 0x03` — Latch gamma & AID update.
7. `0xB8, 0x19, 0x00` — A-swire setting.
8. `0x11` (`Exit Sleep Mode`) → `msleep(20)` → `0xF0, 0xA5, 0xA5` (Lock Test Key) → `msleep(120)`.
9. `0x29` (`Set Display On`) — **Critical!** Samsung's downstream driver sends this separately; omitting it leaves the AMOLED permanently black!

> **Important DSI Detail**: Samsung's DTSI specifies `dsi_hs_mode` for both on and off commands, so we intentionally do **not** set `MIPI_DSI_MODE_LPM`.

### 4. OLED Brightness Control via AID (No PWM Backlight!)
Unlike LCD screens (which have a white LED backlight behind liquid crystals), AMOLED pixels emit their own light. Samsung dims this panel by shortening how long each row stays lit during a 16.6 ms frame (**AID — AMOLED Impulse Driving**).

We extracted all **45 calibrated AID values** (`0x03B3` = dimmest 5 nit down to `0x000A` = brightest 360 nit) into `ea8061s_aid_table[]` and registered a standard Linux backlight device (`/sys/class/backlight/1a94000.dsi.0`, brightness `0..44`).

> **Small C Compiler Bug Caught Immediately**: `mipi_dsi_dcs_write_seq_multi()` is a C macro that expands into `static const u8 d[] = { ... };`, which requires compile-time constants. Passing runtime `aid >> 8` failed to compile! Replacing it with a local stack array + `mipi_dsi_dcs_write_buffer_multi()` fixed it cleanly.

---

## 4.4 Wiring MDSS, DSI PHY & Adreno 308 GPU in the Device Tree

In [`dts/msm8917-samsung-j2y18lte.dts`](../dts/msm8917-samsung-j2y18lte.dts):
- `&mdss { status = "okay"; };` enables the display subsystem.
- `&mdss_dsi0` gets `vdda-supply = <&pm8937_l2>` (1.2 V) and `vddio-supply = <&pm8937_l6>` (1.8 V), with `panel@0` wired via an OF Graph endpoint to `&mdss_dsi0_out` (`data-lanes = <0 1>`).
- `&mdss_dsi0_phy` gets `qcom,dsi-phy-regulator-ldo-mode;` (required on MSM8917).
- `&gpu { status = "okay"; };` enables **Adreno 308** (`/dev/dri/renderD128`), which loads `qcom/a300_pm4.fw` and `qcom/a300_pfp.fw` (backed up from Android `p45/etc/firmware/`) for full OpenGL ES / Wayland hardware acceleration!

### Result on First Boot
From [`docs/dmesg-display-bringup-7.1.3.log`](../docs/dmesg-display-bringup-7.1.3.log):
```text
msm_dpu 1a01000.display-controller: bound 1a94000.dsi
msm_dpu 1a01000.display-controller: bound 1c00000.gpu
[drm] Initialized msm 1.13.0 for 1a01000.display-controller on minor 0
Console: switching to colour frame buffer device 67x60
msm_dpu 1a01000.display-controller: [drm] fb0: msmdrmfb frame buffer device
```
On the very first boot with our driver, **4 full-color Tux penguins and crisp Linux kernel boot logs appeared on the 540×960 Super AMOLED screen!**

> **Real-World Hardware Note — OEM AMOLED vs. Aftermarket TFT Replacement Screens**:
> When debugging why Samsung's 62-step AID/ELVSS/Gamma brightness dimming worked on community OEM `EA8061S` AMOLED phones (`youheng7185/linux_j2y18lte`) but did not visibly dim our test unit, we read the panel's live MIPI-DSI registers (`0x04 = 40 00 02`, `0x0A = 9C`) and compared them with stock Android's bootlog (`0xC8[33] = 00 ... 00`, all-zero factory OLED MTP calibration) — plus noticed a glowing white backlight behind blank black pixels. That revealed our test phone had a **third-party TFT LCD replacement** whose flex bridge spoofs the `EA8061S` ID (`0x400002`) so stock Android accepts it, while ignoring OLED AID dimming commands (powering off cleanly when `unprepare()` cuts `vdd_lcd_3p0` GPIO 64). Always verify whether a secondhand test phone still has its original factory panel before assuming a driver bug!

---

## 4.5 Lab 4 & Review Questions

### Hands-On Lab 4
1. Open [`drivers/panel-samsung-ea8061s-ams498qv01.c`](../drivers/panel-samsung-ea8061s-ams498qv01.c) and locate `ea8061s_ams498qv01_bl_update_status()`. Why do we check `if (!ctx->prepared) return 0;` before writing DSI commands?
2. Read [`pmos/90-j2y-backlight.rules`](../pmos/90-j2y-backlight.rules). Why is this `udev` rule needed so the non-root Phosh desktop user can drag the brightness slider?

### Review Questions
1. Why did `CONFIG_DRM_MSM` have to be changed from `=m` to `=y` when testing display output inside our minimal Alpine initramfs?
2. Explain the difference between LCD PWM backlight dimming and Samsung AMOLED AID dimming.
3. Why did `mipi_dsi_dcs_write_seq_multi()` refuse `aid >> 8` at compile time, while `mipi_dsi_dcs_write_buffer_multi()` accepted it?
