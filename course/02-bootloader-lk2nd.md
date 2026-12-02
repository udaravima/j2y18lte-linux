# Module 2: Secondary Bootloaders (`lk2nd`) & Safe Chainloading

> **Core Question**: *Samsung's stock bootloader (`aboot`) only speaks Odin and Android `boot.img`. How do we get standard Fastboot, 64-bit kernel booting, Device Tree selection, and Linux `/boot/extlinux/extlinux.conf` support—without replacing the signed `aboot`?*

---

## 2.1 What Is `lk2nd` and Why Do We Need It?

Samsung's stock `aboot` (`mmcblk0p5`) is cryptographically signed by Samsung/Qualcomm—you cannot modify it without triggering Secure Boot failure. Even worse:
- Samsung `aboot` **does not support standard Fastboot** (only Samsung Odin Download Mode).
- Samsung `aboot` expects a 32-bit Android kernel (`zImage`) and proprietary `QCDT` device-tree format, **not** a 64-bit mainline `aarch64` kernel.
- Samsung `aboot` cannot read Linux `ext2`/`ext4` partitions or parse a boot menu like `extlinux.conf`.

**The clever solution: Chainloading with [`lk2nd`](https://github.com/msm8916-mainline/lk2nd).**

`lk2nd` ("Little Kernel 2nd-stage") is an open-source bootloader packaged to *disguise itself as an Android `boot.img`*. To Samsung's `aboot`, `lk2nd.img` looks like a normal 32-bit Android kernel (`339 KB` with a `QCDT` table and Samsung's `SEANDROIDENFORCE` trailer). `aboot` happily loads and jumps into `lk2nd`—and then `lk2nd` takes over the phone:

1. **Reads what `aboot` already set up**: `lk2nd` inspects the ATAGs/DTB passed by `aboot` to learn the exact bootloader string (`J250YXXU2ASG1`), display panel (`ss_dsi_panel_EA8061S_AMS498QV01_QHD`), RAM layout, and active framebuffer.
2. **Matches our board**: Using its built-in device database, it identifies `samsung,j2y18lte`.
3. **Provides real USB Fastboot**: Lets us run `fastboot boot test.img` to test kernels in RAM in ~1 second—zero eMMC wear and instant recovery if a kernel crashes!
4. **Scans eMMC for Linux**: On normal power-on, `lk2nd` (`lk2nd/boot/boot.c`) scans every leaf partition `>= 16 MiB`, tries mounting it as `ext2`, and looks for `/extlinux/extlinux.conf`.
5. **Switches 32-bit → 64-bit**: When booting our `aarch64` kernel, `lk2nd` invokes TrustZone (`scm_elexec_call`) to jump into Linux in 64-bit `EL1` mode!

---

## 2.2 Adding `j2y18lte` Support to `lk2nd`

Inside `lk2nd`, Qualcomm MSM8917 MTP-based boards live in `lk2nd/device/dts/msm8952/msm8917-mtp.dts`. Notice how the file matches `qcom,msm-id = <QCOM_ID_MSM8917 0>` and `qcom,board-id = <QCOM_BOARD_ID_MTP 0..6>`—which already includes our Rev04 (`<8 4>`)!

Right next to `j3popltespr` (a cousin Samsung MSM8917 phone), we added our 22-line device node (see [`patches/lk2nd-j2y18lte.patch`](../patches/lk2nd-j2y18lte.patch) and upstream PR [#790](https://github.com/msm8916-mainline/lk2nd/pull/790)):

```dts
	j2y18lte {
		model = "Samsung Galaxy J2 Pro 2018 (SM-J250Y)";
		compatible = "samsung,j2y18lte";
		lk2nd,match-bootloader = "J250*";

		lk2nd,dtb-files = "msm8917-samsung-j2y18lte";

		gpio-keys {
			compatible = "gpio-keys";

			volume-up {
				lk2nd,code = <KEY_VOLUMEUP>;
				gpios = <&tlmm 127 (GPIO_ACTIVE_LOW | GPIO_PULL_UP)>;
			};

			home {
				lk2nd,code = <KEY_HOME>;
				gpios = <&tlmm 128 (GPIO_ACTIVE_LOW | GPIO_PULL_UP)>;
			};
		};
	};
```

### Why Every Single Property Matters
- `lk2nd,match-bootloader = "J250*"`: Matches the `androidboot.bootloader=J250YXXU2ASG1` string passed by Samsung `aboot` (also covers sister variants `J250F`, `J250G`, `J250M`).
- `lk2nd,dtb-files = "msm8917-samsung-j2y18lte"`: Tells `lk2nd` which `.dtb` to choose if a boot image bundles multiple DTBs.
- `gpio-keys`: Maps Volume Up (GPIO 127) and Home (GPIO 128) so you can navigate the `lk2nd` boot menu on-screen (Volume Down is wired to PM8937 `PON` resin, handled automatically).

### Building & Verifying `lk2nd`
Because `aboot` is 32-bit ARM, `lk2nd` itself must be compiled with a **32-bit ARM cross-compiler** (`arm-linux-gnueabi-`):

```bash
make -C lk2nd TOOLCHAIN_PREFIX=arm-linux-gnueabi- lk2nd-msm8952 -j8
# Output: lk2nd/build-lk2nd-msm8952/lk2nd.img (339,984 bytes, includes QCDT + SEANDROIDENFORCE)
```

Once flashed and booted, we verified live hardware detection from our host PC:

```bash
$ fastboot getvar lk2nd:compatible
lk2nd:compatible: samsung,j2y18lte
$ fastboot getvar lk2nd:panel
lk2nd:panel: ss_dsi_panel_EA8061S_AMS498QV01_QHD
$ fastboot getvar lk2nd:bootloader
lk2nd:bootloader: J250YXXU2ASG1
```

---

## 2.3 Two Real Hardware Bugs We Hit on `lk2nd` (And How We Solved Them)

### Real Bug #1: The Recovery Boot Loop
- **What happened**: Initially, to avoid touching Android's `boot` partition, we flashed `lk2nd.img` onto `recovery` (`mmcblk0p24`) and ran `adb reboot recovery`. The phone booted `lk2nd`—and then *every* subsequent reboot kept returning to `recovery`!
- **Root cause**: Running `adb reboot recovery` writes a persistent `boot-recovery` flag into Samsung's `misc`/`param` storage. Stock recovery and TWRP clear that flag when they boot; `lk2nd` does not.
- **Fix & Permanent Partition Architecture**:
  - Flash **TWRP 3.7.0** permanently onto **`recovery` (`mmcblk0p24`)** — it clears `boot-recovery` AND gives us an unbreakable rescue shell (Vol Up + Home + Power) with ADB + full filesystem access if we ever misconfigure Linux.
  - Flash **`lk2nd.img`** permanently onto **`boot` (`mmcblk0p23`)** — normal power-on now runs `lk2nd` → boots postmarketOS!

### Real Bug #2: `fastboot oem ramoops` Crashes/Reboots on 1.5 GiB RAM
- **What happened**: Early in debugging, we tried `fastboot oem ramoops` (a tool to inspect crash logs in RAM after a kernel panic). `lk2nd` immediately froze and rebooted!
- **Root cause**: `lk2nd`'s default `ramoops` scratch-address math (`scratch + 0x1ff00000 = 0xaff00000`) lands in an unmapped/protected region on a **1.5 GiB** memory map, triggering an ARM data abort!
- **Fix**: Never invoke `fastboot oem ramoops` or `lk2nd.pass-ramoops` on `j2y18lte`. Instead, we configure `ramoops@86000000` (Samsung's exact 1 MiB reserved region) directly in our Linux Device Tree (`pstore`), which works safely and cleanly.

---

## 2.4 Lab 2 & Review Questions

### Hands-On Lab 2
1. Read `lk2nd/lk2nd/boot/boot.c` (only 83 lines!). Trace the exact function call chain from `lk2nd_boot()` to `lk2nd_try_extlinux()`.
2. Explain why line 45 of `lk2nd/boot/boot.c` skips partitions smaller than `16 MiB` (`LK2ND_BOOT_MIN_SIZE`).

### Review Questions
1. Why must `lk2nd` be compiled with `arm-linux-gnueabi-` (32-bit) even though our goal is to boot a 64-bit `aarch64` Linux kernel?
2. Why is keeping TWRP on `recovery` (`p24`) while putting `lk2nd` on `boot` (`p23`) a much safer engineering pattern than putting `lk2nd` on `recovery`?
3. What is the difference between `fastboot boot foo.img` and `fastboot flash boot foo.img`? Which one should you always use when testing an experimental kernel?
