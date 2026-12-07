# Hardware Manifest — Samsung SM-J250Y (`j2y18lte`, EUR Open Rev04)

Audited from live device (`dmesg`, `last_kmsg`, `getprop`, raw GPT, raw partition ELF headers) and vendor 3.18.120 EUR Rev04 DTS.

## 1. Core Platform
- **Model / Codename**: `SM-J250Y` / `j2y18lte` / `j2y18ltexx`, CSC `ITV`, Bootloader `J250YXXU2ASG1`
- **Board Revision**: **Rev04** (`qcom,board-id = <8 4>`)
- **SoC**: Qualcomm **MSM8917** (Snapdragon 425, 4× ARMv8 Cortex-A53, `qcom,msm-id = <303 0>`)
- **RAM**: 1.5 GiB LPDDR3 (`MemTotal: 1375904 kB` under stock Android)
- **TrustZone / Bootloader ELF Audit**:
  - `aboot` (`p5`): 32-bit `ELF32` (`EM_ARM`)
  - `tz` (`p7`): **64-bit `ELF64` (`EM_AARCH64`)** — supports `lk2nd` `scm_elexec_call` 32→64-bit switch!
  - `hyp` (`p8`): Empty (all zeros; Linux runs in EL1)
  - `cmnlib` (`p13`): `ELF32`; `cmnlib64` (`p14`): Empty

## 2. Peripherals & Mainline Driver Mapping

| Subsystem | Chip / Details | Bus / GPIOs / Supplies | Mainline Driver |
|---|---|---|---|
| **Main PMIC** | Qualcomm **PM8937** (no PMI8937) | SPMI + RPM regulators | `qcom-spmi-pmic`, `qcom-smd-rpm` |
| **External PMIC/MFD** | **Silicon Mitus SM5703** | `i2c-gpio` SDA=18 SCL=19 @ `0x49`, IRQ=35, MRSTB=125, `nCHG`=129 (active-low) | `drivers/sm5703-regulator.c` (6 rails + `sm5703_vbus` 5 V OTG + `sm5703-charger` w/ 80% hold + rear torch `white:torch` — working) |
| **MUIC** | **SM5703 MUIC** | `i2c-gpio` SDA=16 SCL=17 @ `0x25`, IRQ=28 | `extcon-sm5502` (`siliconmitus,sm5703-muic`) — working |
| **Fuel Gauge** | **SM5703 FG** | `i2c-gpio` SDA=6 SCL=7 @ `0x71`, BAT_INT=45, FUEL_INT=63 | `drivers/sm5703_fg.c` (`siliconmitus,sm5703-fg`) — working |
| **Display Panel** | **Samsung `EA8061S_AMS498QV01`** (540×960 qHD Super AMOLED, 2 DSI lanes, video mode, 62-step AID backlight) | Reset=GPIO 60, 3.0V EN=GPIO 64, EL_DET=GPIO 85; DSI `l2`/`l6`; `cont_splash` `0xA8000000` (3 MiB) | `drivers/panel-samsung-ea8061s-ams498qv01.c` — working |
| **GPU** | **Adreno 308** | Integrated (`a300_pm4.fw` + `a300_pfp.fw` from `p45`, devfreq `19.2–598 MHz`) | `msm` DRM / Freedreno — working |
| **Touchscreen** | **Imagis IST3038H** | `blsp1_i2c3` (`78b7000.i2c`, GPIO 10/11) @ `0x50`, IRQ=65, PWR=91 | `imagis` + `patches/imagis-ist3038h-burst-coord.patch` + `patches/imagis-fix-suspend-null-deref.patch` — working |
| **Touchkeys** | **ABOV A96T316AU** | `i2c-gpio` SDA=20 SCL=21 @ `0x20`, IRQ=124, PWR=95 | `drivers/abov_a96t316.c` (`abov,a96t316`) — working |
| **Wi-Fi / BT** | **Qualcomm Pronto v3 WCNSS (`WCN3610V1`)** | GPIOs 76–80; `l5`/`l7`/`l9`/`l19`; blobs in `/firmware/image/wcnss.*` | `qcom_wcnss_pil` + `wcn36xx` (STA + AP hotspot w/ `nft_masq`) + `btqcomsmd` (PulseAudio A2DP) — working |
| **Modem / ADSP / GNSS** | **MSM8917 Hexagon QDSP6 + GNSS** | Blobs in `/firmware-modem/image/modem.*`, `adsp.*`, `mba.mbn`; `gps_mem` 2 MiB | `qcom_q6v5_mss` + QRTR + ModemManager + `modem-gnss` + GeoClue — working |
| **Audio** | **PM8937 Cajon / MSM8x16 WCD** | Earjack DET=61, KEY=93, VADC MPP2 (internal MBHC) | `pm8916-wcd` + `alsa-ucm-conf` (`pmos/ucm2/`) — working |
| **Sensors** | **STMicro K2HH** accel (`0x1D`, IRQ=42) + **STK3013** prox (`0x48`, IRQ=43) | `blsp2` (`7af6000.i2c`, GPIO 22/23) | `st_accel` (`st,lis2hh12` w/ `mount-matrix`), `stk3310` — working |
| **Keys & Haptics** | Home=128, Vol+=127, Vol-/Pwr=PM8937 PON; ERM motor on SM5703 LDO2 (3.3V) | TLMM + SPMI | `gpio-keys`, `pm8941-pwrkey`, `regulator-haptic` — working |
| **Storage** | **14.67 GiB Samsung eMMC `QE66MB`** (`7824900.sdhci`) + **microSD** (`7864900.sdhci`, CD=GPIO 67) | eMMC `l8`/`l5`; SD `l11`/`l12` | `sdhci-msm` — working |
| **Cameras & AF** | Rear **SK Hynix HI-846** 8 MP 4-lane (`0x20`, ID `08 46`) + **Zinitix ZC535** VCM AF (`0x0c`, ID `53 03`) & EEPROM (`0x58` `Y08QFKA00QM`); Front **Samsung S5K5E3YX** 5 MP 2-lane (`0x10`, ID `5e30`); SM5703/KTD2692 flash | `cci_i2c0` (GPIO 29/30) / `cci_i2c1` (GPIO 31/32), `MCLK0`=GPIO 26 / `MCLK1`=GPIO 27, `RESET0`=GPIO 36 / `RESET1`=GPIO 38, `VIO`=GPIO 39, `VDIG`=GPIO 92, `VANA`=`pm8937_l22`, `VAF`=`pm8937_l10`, `CSIPHY0` 4-lane / `CSIPHY1` 2-lane | `qcom-camss` + `hi846` (`patches/hi846-fix-streaming-and-4lane.patch`) + `dw9768` (`lens-focus`) + `drivers/s5k5e3yx.c` + `pmos/libcamera/` & `pmos/megapixels/` — **All working** |

## 3. Reserved Memory Map (Rev04)
- `tzapp_mem`: `0x84300000` (`0x00d00000`, 13 MiB)
- `sec_debug_mem`: `0x85000000` (`0x01000000`, 16 MiB, covers `secdbg`/`klog`/`ss_plog`)
- `ramoops`: `0x86000000` (`0x00100000`, 1 MiB)
- `smem`: `0x86300000` (`0x00100000`, 1 MiB)
- `mpss_mem`: `0x86800000` (`0x05a00000`, 90 MiB)
- `adsp_fw_mem`: `0x8c200000` (`0x01800000`, 24 MiB)
- `wcnss_fw_mem`: `0x8da00000` (`0x00700000`, 7 MiB)
- `venus_mem`: `0x8fc00000` (`0x00400000`, 4 MiB)
- `modem_shared_mem`: `0x93000000` (`0x06000000`, 96 MiB)
- `cont_splash_mem`: `0xa8000000` (`0x00300000`, 3 MiB)

## 4. GPT Partition Layout Summary (`mmcblk0`, 30,777,311 sectors = 15,028 MiB)
- **`p1`–`p44`** (sectors `8192`–`638975`, **312 MiB**): Boot chain, `efs` (p22), `modemst1/2` (p19/p20), `fsg` (p10), `fsc` (p28), `persist` (p30), `boot` (p23, 32 MiB), `recovery` (p24, 32 MiB), `dsp` (p41), `modem` (p42, 91.6 MiB), `apnhlos` (p43, 28 MiB). **NEVER MODIFY.**
- **`p45`–`p48` (Original Android, sectors `638976`–`30777303`, 14.37 GiB, 100% contiguous)**:
  - `p45` `system`: 3352 MiB
  - `p46` `cache`: 200 MiB
  - `p47` `hidden`: 60 MiB
  - `p48` `userdata`: 11103.98 MiB
- **Reclaimed postmarketOS GPT Layout (leaving `p1`–`p44` 100% untouched)**:
  - `p45` `pmOS_boot`: sectors `638976`–`1163263` (**256 MiB**, `ext2`, scanned automatically by `lk2nd` for `/extlinux/extlinux.conf`)
  - `p46` `pmOS_root`: sectors `1163264`–`30777303` (**14.12 GiB**, `ext4`, postmarketOS Edge Phosh root filesystem)
