# Module 6: Heterogeneous SoCs — Remoteproc, TrustZone PIL, Wi-Fi, BT, Audio & LTE Modem

> **Core Question**: *A smartphone SoC isn't one CPU—it's four separate computers sharing a single piece of silicon and a single RAM chip. How does Linux boot the Wi-Fi, Audio, and LTE Modem processors safely without them trampling Linux's memory?*

---

## 6.1 A Smartphone SoC Is a Distributed System on One Chip

Inside the Qualcomm MSM8917, our 4× ARM Cortex-A53 cores running Linux are only the **Application Processor (APSS)**. Three other independent processors run their own real-time operating systems (RTOS) right beside Linux:

```
┌──────────────────────────────────────────────────────────────────────┐
│                    Qualcomm MSM8917 SoC (1.5 GiB Shared RAM)         │
│                                                                      │
│  ┌──────────────────────┐   SMD / RPMSG    ┌──────────────────────┐  │
│  │  APSS (4× Cortex-A53)│◄────────────────►│  WCNSS (Pronto v3)   │  │
│  │  Mainline Linux 7.1.3│                  │  Wi-Fi (wlan0) + BT  │  │
│  │  (EL1)               │   APR / QDSP6    ├──────────────────────┤  │
│  │                      │◄────────────────►│  ADSP (Hexagon DSP)  │  │
│  │                      │                  │  Audio mixer & voice │  │
│  │                      │   QRTR / BAM-DMUX├──────────────────────┤  │
│  │                      │◄────────────────►│  MPSS (Hexagon DSP)  │  │
│  └──────────┬───────────┘                  │  4G LTE Cellular     │  │
│             │ SMC calls (PIL auth)         └──────────────────────┘  │
│             ▼                                                        │
│  ┌────────────────────────────────────────────────────────────────┐  │
│  │              TrustZone / QSEE (EL3 Secure World)               │  │
│  │   Cryptographically verifies firmware & locks RAM boundaries   │  │
│  └────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────────┘
```

### How Linux Boots a Co-Processor (Remoteproc + PIL)
Linux cannot simply copy firmware bytes into RAM and start a co-processor. Qualcomm enforces **Peripheral Image Loading (PIL)** via TrustZone:
1. Linux's `remoteproc` driver reads the signed metadata header (`wcnss.mdt`, `adsp.mdt`, or `modem.mdt` + `mba.mbn`) and segments (`*.b00`, `*.b01`, ...) from `/lib/firmware/`.
2. Linux copies those segments into a dedicated **`no-map` reserved physical RAM region** that the Linux memory allocator is forbidden from touching.
3. Linux makes an ARM **Secure Monitor Call (`SMC`)** to TrustZone (`EL3`).
4. TrustZone verifies Samsung/Qualcomm's RSA signature on the firmware, locks hardware memory firewalls (`XPU`) so the co-processor can only access its own memory region, and releases the co-processor from reset!
5. Once running, Linux talks to the co-processor over shared-memory IPC channels:
   - **WCNSS (`remoteproc1`)** → `SMD` + `wcnss_ctrl` → `wcn36xx` (`wlan0`) + `btqcomsmd` (`hci0`).
   - **ADSP (`remoteproc0`)** → `SMD` + `APR` → QDSP6 audio drivers + PM8937 WCD codec → ALSA card `0 [samsungj2y18lte]`.
   - **Modem (`remoteproc2`)** → `QRTR` (Qualcomm IPC Router) + `BAM-DMUX` → ModemManager (`qrtr://0`).

---

## 6.2 Memory Map Engineering: Why One Wrong Size Crashes TrustZone PIL

One of the most subtle traps in smartphone mainlining is **reserved-memory sizing**. Every device variant ships firmware of slightly different sizes!

Comparing upstream `msm8917.dtsi` against Samsung's `msm8917-sec-lte-common.dtsi` caught a critical mismatch **before we ever crashed**:

| Region | Upstream `msm8917.dtsi` Default | Samsung SM-J250Y Actual Size | What Happens If Wrong |
|---|---|---|---|
| `mpss_mem` | `0` (must specify) | `0x86800000`, **`0x5a00000` (90 MiB)** | Modem fails PIL load / OOM |
| `adsp_mem` | `0x1100000` (17 MiB) | **`0x1800000` (24 MiB)** | `adsp.mdt` overflows buffer → PIL fails! |
| `wcnss_mem` | `0x700000` (7 MiB) | `0x700000` (7 MiB) | Matches! |
| `venus_mem` | `0x400000` (4 MiB) | `0x400000` (4 MiB, `alloc-ranges` at `0x8e800000`) | Avoids exhausting the `0x86800000..0x8e800000` pool! |
| `mba_mem` + `gps_mem` | `1 MiB` + `2 MiB` | `1 MiB` + `2 MiB` | Fits inside `0x86800000..0x8e800000` |

**Check the arithmetic!**
The default `alloc-ranges` window in `msm8917.dtsi` is `0x86800000` + `0x8000000` (**128 MiB**).
- `mpss_mem` (`90 MiB`) + `adsp_mem` (`24 MiB`) + `wcnss_mem` (`7 MiB`) + `gps_mem` (`2 MiB`) + `mba_mem` (`1 MiB`) = **`124 MiB`** ≤ `128 MiB`!
- Moving `venus_mem` (`4 MiB`) into `0x8e800000..0x90000000` guarantees zero overlap with zero wasted RAM.

---

## 6.3 Where the Firmware Blobs Live (And a Real Partition-Number Bug!)

Where do `wcnss.mdt`, `adsp.mdt`, `modem.mdt`, `mba.mbn`, and `venus.mdt` come from? They are **already stored right inside the phone's own factory partitions**—signed specifically for this board!

- **`/dev/mmcblk0p42` (`modem`, FAT32)** → `image/adsp.*`, `image/modem.*`, `image/mba.mbn`
- **`/dev/mmcblk0p43` (`apnhlos`, FAT32)** → `image/wcnss.*`, `image/venus.*`
- **Backed up from Android `p45` (`/etc/firmware/`)** → `qcom/a300_pfp.fw`, `qcom/a300_pm4.fw`, `wlan/prima/WCNSS_qcom_wlan_nv.bin`

### Real Mistake & Quick Fix
During our first live radio test, our `/init` script tried mounting `/dev/mmcblk0p2` and `/dev/mmcblk0p1` (guessing common Qualcomm numbers), which failed with `Invalid argument` and caused `Direct firmware load for adsp.mdt failed with error -2` (`ENOENT`).

Checking `/sys/block/mmcblk0/mmcblk0p*/uevent` immediately showed Samsung's actual `PARTNAME`s:
```text
mmcblk0p42: PARTNAME=modem
mmcblk0p43: PARTNAME=apnhlos
```
Mounting `p42` and `p43` **read-only** (`mount -t vfat -o ro`), symlinking their files into `/usr/lib/firmware/` (see [`pmos/05-j2y-firmware.start`](../pmos/05-j2y-firmware.start)), and writing `start` to `/sys/class/remoteproc/remoteproc*/state` brought **all three processors up on the very first try**!

---

## 6.4 Live Verification (`docs/dmesg-full-hardware-7.1.3.log`)

```text
remoteproc0 (adsp)                 : running  → 0 [samsungj2y18lte] ALSA card + Headset Jack
remoteproc1 (a204000.remoteproc)   : running  → wcn36xx wlan0 (02:00:ae:3c:cc:e2) + Bluetooth hci0
remoteproc2 (4080000.remoteproc)   : running  → MBA booted, MPSS LTE modem up (qrtr://0)
msm_dpu / adreno 1c00000.gpu       : loaded qcom/a300_pm4.fw + qcom/a300_pfp.fw
```

Look at what `adsp` booting did automatically:
- Before `adsp` booted, `c051000.sound-card` waited in **`deferred probe`** (`error getting cpu dai name`), because the audio DAI endpoints (`MultiMedia1..4`, `PRIMARY_MI2S_RX`) are provided *by the ADSP over APR*!
- The millisecond `adsp` came online (`95.88s`), APR registered its audio services (`aprsvc:service:4:3..b`), `pm8916-wcd` analog/digital codecs bound, and ALSA card `0 [samsungj2y18lte]` appeared automatically!

---

## 6.5 GNSS / GPS, Wi-Fi Hotspot & Bluetooth Audio Stacks

Once the three co-processors (`adsp`, `wcnss`, `mpss`) are running, several higher-level smartphone features ride directly on top of the same IPC channels without any extra kernel drivers:

1. **Qualcomm GNSS / GPS (`MPSS` → `QRTR` → `ModemManager` → `GeoClue`)**:
   - The MSM8917's GPS/GLONASS receiver runs inside the **MPSS modem DSP** (using the 2 MiB `gps_mem` reserved region) and speaks Qualcomm's **QMI LOC** protocol over `qrtr://0`.
   - At boot, the `modem-gnss` OpenRC service unlocks mobile-terminated GNSS and enables all NMEA sentence types (`qmicli -d qrtr://0 --loc-set-nmea-types=all`).
   - **ModemManager** exposes `gps-raw`, `gps-nmea`, `agps-msa`, `agps-msb`, and **Qualcomm XTRA A-GPS** ephemeris injection (`xtrapath1..3.izatcloud.net/xtra3grc.bin`) for fast cold fixes, while **GeoClue** (`/etc/geoclue/geoclue.conf` with `[modem-gps] enable=true`) automatically powers GNSS on demand when GUI map apps (`gnome-maps`, `pure-maps`) request location.
2. **Wi-Fi Hotspot (`wcn36xx` AP Mode + `nftables` NAT)**:
   - `wcn36xx` advertises `managed`, `AP`, `AP/VLAN`, `IBSS`, and `monitor` interface modes (`iw list`).
   - Combined with `wpa_supplicant` (`CONFIG_AP`), `dnsmasq` (DHCP/DNS), and kernel `nf_tables` / `nft_nat` / `nft_masq` modules, NetworkManager's hotspot feature turns `wlan0` into a standard Wi-Fi access point with IPv4 masquerading.
3. **Bluetooth A2DP / HFP Audio (`btqcomsmd` + BlueZ + PulseAudio)**:
   - Bluetooth runs over WCNSS SMD (`hci0`, `btqcomsmd`), managed by `bluez` and routed into PulseAudio 17 via `module-bluetooth-policy`, `module-bluetooth-discover`, and `module-bluez5-discover` for wireless headphones and speakers.

---

## 6.6 Lab 6 & Review Questions

### Hands-On Lab 6
1. Open [`docs/dmesg-full-hardware-7.1.3.log`](../docs/dmesg-full-hardware-7.1.3.log) and inspect the `OF: reserved mem:` lines at timestamp `0.000000`. Draw a memory map diagram from `0x84300000` to `0xa8300000` and confirm that no two regions overlap.
2. Inspect [`pmos/05-j2y-firmware.start`](../pmos/05-j2y-firmware.start). Why do we mount `/dev/mmcblk0p42` and `/dev/mmcblk0p43` with `-o ro` (read-only)?

### Review Questions
1. Why can't Linux just load `modem.mdt` from a different Samsung phone model (e.g., Galaxy S8) onto our SM-J250Y?
2. What is Linux's **deferred probe (`-EPROBE_DEFER`)** mechanism, and how did it allow our sound card to initialize automatically *95 seconds after boot* once `adsp` came online?
3. Why does the Wi-Fi driver (`wcn36xx`) need *both* `wcnss.mdt/b*` (from `p43`) and `WCNSS_qcom_wlan_nv.bin` (from Android `p45`)?
