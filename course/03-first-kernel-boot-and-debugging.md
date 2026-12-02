# Module 3: Cross-Compiling Mainline Linux `7.1.3`, Device Trees & USB Shell Bring-up

> **Core Question**: *You have no UART serial cable soldered to the phone's motherboard, and the display doesn't have a driver yet. How do you compile a 64-bit mainline kernel, boot it blind, and get a live interactive root shell over a normal USB cable?*

---

## 3.1 Anatomy of a Minimal Bring-Up Kernel

When bringing up Linux on a new device, **do not try to enable every peripheral on Day 1.** If the kernel hangs with 30 drivers enabled, you will have no idea which one crashed.

Instead, build the **Minimal Viable Boot**:
1. **CPU, GIC Interrupt Controller, Arch Timers, PSCI** (from `msm8917.dtsi`).
2. **Clocks (`gcc-msm8917`) & Pin Controller (`pinctrl-msm8917`)** — without these, literally no peripheral can turn on.
3. **PM8937 Main PMIC (`pm8937.dtsi`) & RPM Regulators** — keeps power rails alive for eMMC, USB, and clocks.
4. **Reserved Memory Map** — tells Linux *"do NOT allocate RAM inside TrustZone, SMEM, or debug carveouts!"* If Linux overwrites TrustZone or SMEM memory, the SoC resets instantly.
5. **USB Peripheral Controller (`&usb`, `&usb_hs_phy`) + USB Gadget RNDIS** — our lifeline! Turns the phone into a USB Ethernet card (`172.16.42.1`) so we can talk to it from our laptop even with a blank screen!
6. **eMMC (`&sdhc_1`) & microSD (`&sdhc_2`)** — lets us verify storage partitions are visible.

---

## 3.2 Building a Tiny Alpine Linux USB-RNDIS Initramfs

Before installing a full 1.4 GiB desktop OS, we needed a **3.7 MiB RAM-only Linux environment** (`initramfs-alpine-usb.cpio.gz`) that boots in under 1 second and opens a remote shell over USB.

We extracted the official **Alpine Linux 3.21 `aarch64` minirootfs** and wrote a 54-line shell script as PID 1 ([`initramfs/init`](../initramfs/init)):

```sh
# 1. Mount virtual kernel filesystems
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t configfs configfs /sys/kernel/config

# 2. Create a USB RNDIS Ethernet gadget via Linux ConfigFS
G=/sys/kernel/config/usb_gadget/g1
mkdir -p "$G/strings/0x409" "$G/configs/c.1/strings/0x409" "$G/functions/rndis.usb0"
echo 0x18d1 > "$G/idVendor"
echo 0xd001 > "$G/idProduct"
echo "02:5a:25:01:00:01" > "$G/functions/rndis.usb0/host_addr"
echo "02:5a:25:01:00:02" > "$G/functions/rndis.usb0/dev_addr"
ln -s "$G/functions/rndis.usb0" "$G/configs/c.1/"
echo "$UDC" > "$G/UDC"

# 3. Assign IP 172.16.42.1 and listen for shell connections on TCP port 2323
ip addr add 172.16.42.1/24 dev usb0
ip link set usb0 up
(while true; do nc -l -p 2323 -e /bin/sh; done) &
```

### Engineering Pro-Tip: Static MAC Addresses + Hands-Free Reboot!
- **Static MACs (`host_addr` / `dev_addr`)**: On our first boot without fixed MACs, Linux generated a random MAC every reboot, forcing host NetworkManager to create `Wired connection 3`, `Wired connection 4`, etc. Setting a fixed MAC (`02:5a:25:01:00:01`) let us configure one permanent host profile (`j2y-usb` = `172.16.42.2/24`) that auto-connects every single boot.
- **Zero-Touch Reboot Loop**: Because `lk2nd` sits on `boot` (`p23`), running `reboot -f` over our USB shell automatically reboots the phone straight back into `lk2nd` Fastboot! That turned our edit-compile-boot-test cycle into a **30-second completely hands-free loop**—never touching a button or pulling the battery!

---

## 3.3 Packing `boot.img` & Memory Offsets Explained

When packing our 64-bit kernel (`Image.gz` + appended `.dtb`) with `mkbootimg`, the physical RAM addresses matter enormously:

```bash
cat Image.gz msm8917-samsung-j2y18lte.dtb > Image.gz-dtb
mkbootimg \
  --kernel Image.gz-dtb \
  --ramdisk initramfs-alpine-usb.cpio.gz \
  --base 0x80000000 \
  --kernel_offset  0x00080000 \
  --tags_offset    0x02200000 \
  --ramdisk_offset 0x02400000 \
  --pagesize 2048 \
  --cmdline "console=tty0 fbcon=nodefer loglevel=7" \
  -o boot-alpine-7.1.3.img
```

**Why `--tags_offset 0x02200000` (34 MiB) and `--ramdisk_offset 0x02400000` (36 MiB)?**
On ARM64, the bootloader decompresses `Image.gz` (~9–11 MiB compressed → **22–27 MiB uncompressed**) starting at `0x80080000`. Android's old default `--ramdisk_offset 0x01000000` (16 MiB) is *smaller than an uncompressed mainline ARM64 kernel*, causing the decompressed kernel to overwrite the DTB and initramfs in RAM! Placing DTB at `+34 MiB` and initramfs at `+36 MiB` leaves safe headroom.

---

## 3.4 Three Real Bring-Up Bugs We Hit & Solved

### Real Bug #3: Silent Hang on `lk2nd` (Missing MSM8917 Core Drivers!)
- **Symptom**: Our very first 64-bit Linux `7.1.3` build froze silently on the `lk2nd` screen—no USB enumeration, no reboot, nothing.
- **Root cause**: We had started from Linux's generic `msm8916_defconfig`! Inspecting `.config` revealed that **`CONFIG_PINCTRL_MSM8917`**, **`CONFIG_MSM_GCC_8917`**, and **`CONFIG_EXTCON_USB_DUMMY`** were all **disabled**! Without the MSM8917 clock controller and pin controller, the kernel couldn't bring up USB, eMMC, or anything else.
- **Fix**: Switched to postmarketOS's official `config-postmarketos-qcom-msm89x7.aarch64` as our base config and built the bring-up essentials **built-in (`=y`)** (since our tiny initramfs didn't carry `/lib/modules` yet).

### Real Bug #4: `libelf.h: No such file or directory` During `resolve_btfids`
- **Symptom**: Kernel build failed at the end when generating BPF Type Format (BTF) debug info.
- **Root cause**: `pmaports` config enables `CONFIG_DEBUG_INFO_BTF=y`, which requires host `libelf-dev` / `pahole`.
- **Fix**: Disabled `DEBUG_INFO_BTF` and `DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT`, enabled `DEBUG_INFO_NONE` (also cut build time and output size dramatically!).

### Real Bug #5: `telnet 172.16.42.1` → `Connection Refused`
- **Symptom**: Our kernel booted! `lsusb` showed `18d1:d001 Samsung-J2Y / J2Y Linux 7.1.3`, and IPv6 link-local ping answered in `0.855 ms`! Yet port 23 returned TCP `RST` (Connection Refused).
- **Root cause**: Alpine 3.21's minimal BusyBox omits the `telnetd` applet—so our `telnetd -l /bin/sh` line in `/init` silently failed, while `nc` (netcat) *was* included.
- **Fix**: Switched to `(while true; do nc -l -p 2323 -e /bin/sh; done) &`. On the next boot, we connected via `nc 172.16.42.1 2323` and captured our very first live `dmesg`!

---

## 3.5 Reading Our First Live `dmesg` (`0.416s` to Userspace!)

Look at the highlights from [`docs/dmesg-first-boot-7.1.3.log`](../docs/dmesg-first-boot-7.1.3.log):

```text
[    0.000000] Linux version 7.1.3-msm89x7+ ... aarch64
[    0.000000] Machine model: Samsung Galaxy J2 Pro 2018 (SM-J250Y)
[    0.000000] psci: PSCIv1.0 detected in firmware.
[    0.010527] smp: Brought up 1 node, 4 CPUs
[    0.012303] Memory: 1449944K/1572864K available
[    0.035920] ramoops: using 0x100000@0x86000000, ecc: 0
[    0.063381] qcom_scm: convention: smc arm 64
[    0.197687] spmi_pmic_arb 200f000.spmi: PMIC arbiter version v2
[    0.376110] s1..l23: 20 PM8937 RPM regulators initialized
[    0.416356] Run /init as init process
[    0.479241] mmc0: new HS400 MMC card at address 0001
[    0.480082] mmcblk0: mmc0:0001 QE66MB 14.7 GiB
[    0.483591]  mmcblk0: p1 p2 ... p48
```

And look at lines 221–222—a clue that immediately solved our next mystery:
```text
[    0.396757] clk: Disabling unused clocks
[    0.397076] PM: genpd: Disabling unused power domains
```
The screen had turned **solid blue/purple** right at boot! Why? Because without a display driver holding references to the MDSS clocks and power domain, Linux dutifully shut them off at `0.396s` to save power—freezing the AMOLED panel mid-refresh! That takes us straight into **Module 4**.

---

## 3.6 Lab 3 & Review Questions

### Hands-On Lab 3
1. Open [`docs/dmesg-first-boot-7.1.3.log`](../docs/dmesg-first-boot-7.1.3.log) and verify:
   - What physical memory address range does `smem` occupy?
   - What speed mode did `mmc0` (internal eMMC) negotiate?
   - Which 3 input devices were already working on the very first boot?
2. Trace [`scripts/build-and-pack.sh`](../scripts/build-and-pack.sh) line by line and compute the maximum uncompressed `Image` size that can safely fit before `--tags_offset 0x02200000`.

### Review Questions
1. What is the difference between setting a kernel option to `=y` (built-in) versus `=m` (loadable module)? Why did we temporarily use `=y` during early bring-up?
2. Why does `extcon-usb-dummy` exist in Linux bring-up, and why is it replaced later by the real `sm5703-muic` extcon driver?
3. Why did Linux turning off "unused clocks" at `0.396s` break the bootloader's splash screen?
