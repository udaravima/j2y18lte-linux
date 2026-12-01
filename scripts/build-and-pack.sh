#!/usr/bin/env bash
set -euo pipefail

ROOT="/home/fire310w/Documents/Hobbies/Samsung-J2Y"
REPO="$ROOT/j2y18lte-linux"
KSRC="$ROOT/linux-msm89x7"
KOUT="$ROOT/linux-msm89x7-out"

echo "[1/3] Syncing DTS and building Linux 7.1.3 Image.gz + DTB..."
cp "$REPO/dts/msm8917-samsung-j2y18lte.dts" "$KSRC/arch/arm64/boot/dts/qcom/"
make -C "$KSRC" O="$KOUT" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j8 \
    Image.gz qcom/msm8917-samsung-j2y18lte.dtb

echo "[2/3] Repacking Alpine live USB-RNDIS initramfs..."
cp "$REPO/initramfs/init" "$ROOT/alpine-minirootfs/root/init"
chmod +x "$ROOT/alpine-minirootfs/root/init"
(cd "$ROOT/alpine-minirootfs/root" && find . | cpio -o -H newc --quiet | gzip -1 > "$ROOT/initramfs-alpine-usb.cpio.gz")

echo "[3/3] Packaging boot-alpine-7.1.3.img..."
cat "$KOUT/arch/arm64/boot/Image.gz" \
    "$KOUT/arch/arm64/boot/dts/qcom/msm8917-samsung-j2y18lte.dtb" \
    > "$ROOT/Image.gz-dtb"

mkbootimg \
    --kernel "$ROOT/Image.gz-dtb" \
    --ramdisk "$ROOT/initramfs-alpine-usb.cpio.gz" \
    --base 0x80000000 \
    --kernel_offset 0x00080000 \
    --tags_offset 0x02200000 \
    --ramdisk_offset 0x02400000 \
    --pagesize 2048 \
    --cmdline "console=tty0 fbcon=nodefer loglevel=7" \
    -o "$ROOT/boot-alpine-7.1.3.img"

ls -lh "$ROOT/boot-alpine-7.1.3.img"
echo "Done! Boot with: fastboot boot $ROOT/boot-alpine-7.1.3.img"
