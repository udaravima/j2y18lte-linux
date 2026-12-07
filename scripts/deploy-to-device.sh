#!/usr/bin/env bash
# Deploy kernel, DTB, modules, UCM2 audio, and OpenRC/pmOS configs for SM-J250Y (j2y18lte).
#
# Usage:
#   # Update a live postmarketOS phone over SSH (Wi-Fi or USB):
#   ./scripts/deploy-to-device.sh --ssh user@192.168.11.230
#
#   # Populate a freshly mounted rootfs + boot partition (e.g. during initial install):
#   ./scripts/deploy-to-device.sh --root /mnt/root --boot /mnt/root/boot --firmware-dir ../backup/firmware-system
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
ROOT="$(cd "$REPO/.." && pwd)"
KOUT="${KOUT:-$ROOT/linux-msm89x7-out}"
MODOUT="${MODOUT:-$ROOT/modules-out}"
FWDIR=""
SSH_TARGET=""
TARGET_ROOT=""
TARGET_BOOT=""
REBOOT=0

while [ $# -gt 0 ]; do
    case "$1" in
        --ssh) SSH_TARGET="$2"; shift 2 ;;
        --root) TARGET_ROOT="$2"; shift 2 ;;
        --boot) TARGET_BOOT="$2"; shift 2 ;;
        --firmware-dir) FWDIR="$2"; shift 2 ;;
        --reboot) REBOOT=1; shift ;;
        *) echo "Unknown arg: $1" >&2; exit 1 ;;
    esac
done

IMAGE="$KOUT/arch/arm64/boot/Image.gz"
DTB="$KOUT/arch/arm64/boot/dts/qcom/msm8917-samsung-j2y18lte.dtb"
[ -f "$IMAGE" ] || { echo "Missing $IMAGE — build kernel first." >&2; exit 1; }
[ -f "$DTB" ] || { echo "Missing $DTB — build DTB first." >&2; exit 1; }

if [ -n "$SSH_TARGET" ]; then
    SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    echo "[1/3] Uploading Image.gz, DTB, and pmOS/UCM2 configs to $SSH_TARGET..."
    scp -q $SSH_OPTS "$IMAGE" "$SSH_TARGET:/tmp/j2y-vmlinuz"
    scp -q $SSH_OPTS "$DTB" "$SSH_TARGET:/tmp/j2y.dtb"
    tar -C "$REPO/pmos" -cf - \
        extlinux.conf deviceinfo j2y-remoteproc 90-j2y-backlight.rules 05-j2y-firmware.start 10-podman-rshared.start ucm2 megapixels server-mode \
        | ssh $SSH_OPTS "$SSH_TARGET" 'cat > /tmp/j2y-pmos.tar'

    echo "[2/3] Installing onto /boot and / (requires sudo password on device)..."
    ssh -t $SSH_OPTS "$SSH_TARGET" 'sudo sh -c "
        set -e
        cp /boot/vmlinuz /boot/vmlinuz.bak 2>/dev/null || true
        cp /boot/dtbs/qcom/msm8917-samsung-j2y18lte.dtb /boot/dtbs/qcom/msm8917-samsung-j2y18lte.dtb.bak 2>/dev/null || true
        mkdir -p /boot/dtbs/qcom /boot/extlinux /mnt/modem /mnt/apnhlos /usr/share/deviceinfo /usr/share/megapixels/config /usr/share/libcamera/ipa/softisp /usr/local/bin /usr/local/libexec /etc/sudoers.d /usr/share/applications
        cp /tmp/j2y-vmlinuz /boot/vmlinuz
        cp /tmp/j2y.dtb /boot/dtbs/qcom/msm8917-samsung-j2y18lte.dtb
        mkdir -p /tmp/j2y-pmos && tar -xf /tmp/j2y-pmos.tar -C /tmp/j2y-pmos
        cp /tmp/j2y-pmos/extlinux.conf /boot/extlinux/extlinux.conf
        cp /tmp/j2y-pmos/deviceinfo /etc/deviceinfo
        cp /tmp/j2y-pmos/deviceinfo /usr/share/deviceinfo/deviceinfo
        cp /tmp/j2y-pmos/j2y-remoteproc /etc/init.d/j2y-remoteproc && chmod +x /etc/init.d/j2y-remoteproc
        cp /tmp/j2y-pmos/90-j2y-backlight.rules /etc/udev/rules.d/
        ln -sf /dev/null /etc/udev/rules.d/20-imagis-input.rules
        cp /tmp/j2y-pmos/05-j2y-firmware.start /etc/local.d/ && chmod +x /etc/local.d/05-j2y-firmware.start
        cp /tmp/j2y-pmos/10-podman-rshared.start /etc/local.d/ && chmod +x /etc/local.d/10-podman-rshared.start
        cp -a /tmp/j2y-pmos/ucm2/* /usr/share/alsa/ucm2/
        cp -a /tmp/j2y-pmos/megapixels/* /usr/share/megapixels/config/
        cp -a /tmp/j2y-pmos/libcamera/* /usr/share/libcamera/ipa/softisp/
        install -m 0755 /tmp/j2y-pmos/server-mode/j2y-server-mode /usr/local/bin/j2y-server-mode
        ln -sf /usr/local/bin/j2y-server-mode /usr/local/bin/server-mode
        install -m 0755 /tmp/j2y-pmos/server-mode/j2y-status-monitor /usr/local/libexec/j2y-status-monitor
        install -m 0755 /tmp/j2y-pmos/server-mode/j2y-key-listener /usr/local/libexec/j2y-key-listener
        install -m 0644 /tmp/j2y-pmos/server-mode/j2y-server-mode.desktop /usr/share/applications/j2y-server-mode.desktop
        install -m 0440 /tmp/j2y-pmos/server-mode/j2y-server-mode.sudoers /etc/sudoers.d/zz-j2y-server-mode
        ln -sf samsung-j2y18lte.conf /usr/share/alsa/ucm2/conf.d/samsung-j2y18lt/samsung-j2y18lt.conf
        if [ -f /etc/init.d/msm-modem-wwan-port ]; then
            sed -i \"s|/usr/libexec/msm-modem-uim-selection|/usr/libexec/msm-modem-wwan-port|g\" /etc/init.d/msm-modem-wwan-port
        fi
        # Alpine Edge clapper-0.10.0-r1 packaging workaround (missing RPATH for libgstclapper.so)
        if [ -f /usr/lib/gstreamer-1.0/libgstclapper.so ]; then
            ln -sf gstreamer-1.0/libgstclapper.so /usr/lib/libgstclapper.so
        fi
        # Rootless Podman prerequisites (subuid/subgid, modules, shared root mount, cgroups/local)
        touch /etc/subuid /etc/subgid /etc/modules
        grep -q \"^user:\" /etc/subuid || echo \"user:100000:65536\" >> /etc/subuid
        grep -q \"^user:\" /etc/subgid || echo \"user:100000:65536\" >> /etc/subgid
        for m in tun overlay; do
            modprobe \$m 2>/dev/null || true
            grep -qx \"\$m\" /etc/modules || echo \"\$m\" >> /etc/modules
        done
        mount --make-rshared / 2>/dev/null || true
        rc-update add j2y-remoteproc default 2>/dev/null || true
        rc-update add cgroups default 2>/dev/null || true
        rc-update add local default 2>/dev/null || true
        # Enable PipeWire + WirePlumber user services so GNOME Camera (snapshot) sees libcamera
        if [ -f /etc/user/init.d/pipewire ]; then
            sed -i \"s/want wireplumber/before wireplumber/\" /etc/user/init.d/pipewire
        fi
        if [ -f /etc/user/init.d/wireplumber ]; then
            sed -i \"s/^depends()/depend()/\" /etc/user/init.d/wireplumber
            grep -q \"need pipewire\" /etc/user/init.d/wireplumber || sed -i \"s/^[[:space:]]*use dbus/\tneed pipewire\n\tuse dbus/\" /etc/user/init.d/wireplumber
        fi
        if [ -d /home/user ] && [ -x /etc/user/init.d/pipewire ]; then
            mkdir -p /home/user/.config/rc/runlevels/default
            for svc in dbus pipewire wireplumber; do
                [ -x /etc/user/init.d/\$svc ] && ln -sf /etc/user/init.d/\$svc /home/user/.config/rc/runlevels/default/\$svc
            done
            chown -R user:users /home/user/.config/rc
        fi
        rm -rf /tmp/j2y-vmlinuz /tmp/j2y.dtb /tmp/j2y-pmos.tar /tmp/j2y-pmos
        sync
    "'
    echo "[3/3] Done!"
    if [ "$REBOOT" -eq 1 ]; then
        ssh -t $SSH_OPTS "$SSH_TARGET" 'sudo reboot'
    fi
elif [ -n "$TARGET_ROOT" ] && [ -n "$TARGET_BOOT" ]; then
    echo "[1/4] Installing kernel, DTB, and extlinux.conf into $TARGET_BOOT..."
    mkdir -p "$TARGET_BOOT/dtbs/qcom" "$TARGET_BOOT/extlinux"
    cp "$IMAGE" "$TARGET_BOOT/vmlinuz"
    cp "$DTB" "$TARGET_BOOT/dtbs/qcom/msm8917-samsung-j2y18lte.dtb"
    cp "$REPO/pmos/extlinux.conf" "$TARGET_BOOT/extlinux/extlinux.conf"

    echo "[2/4] Installing pmOS configs, UCM2 audio, and OpenRC scripts into $TARGET_ROOT..."
    mkdir -p "$TARGET_ROOT/mnt/modem" "$TARGET_ROOT/mnt/apnhlos" \
             "$TARGET_ROOT/etc/init.d" "$TARGET_ROOT/etc/local.d" \
             "$TARGET_ROOT/etc/udev/rules.d" "$TARGET_ROOT/usr/share/deviceinfo" \
             "$TARGET_ROOT/usr/share/alsa/ucm2" \
             "$TARGET_ROOT/usr/share/megapixels/config" \
             "$TARGET_ROOT/usr/share/libcamera/ipa/softisp" \
             "$TARGET_ROOT/usr/local/bin" "$TARGET_ROOT/usr/local/libexec" \
             "$TARGET_ROOT/etc/sudoers.d" "$TARGET_ROOT/usr/share/applications" \
             "$TARGET_ROOT/usr/lib/firmware/qcom" "$TARGET_ROOT/usr/lib/firmware/wlan/prima"
    cp "$REPO/pmos/j2y-remoteproc" "$TARGET_ROOT/etc/init.d/j2y-remoteproc"
    chmod +x "$TARGET_ROOT/etc/init.d/j2y-remoteproc"
    cp "$REPO/pmos/05-j2y-firmware.start" "$TARGET_ROOT/etc/local.d/"
    chmod +x "$TARGET_ROOT/etc/local.d/05-j2y-firmware.start"
    cp "$REPO/pmos/10-podman-rshared.start" "$TARGET_ROOT/etc/local.d/"
    chmod +x "$TARGET_ROOT/etc/local.d/10-podman-rshared.start"
    cp "$REPO/pmos/90-j2y-backlight.rules" "$TARGET_ROOT/etc/udev/rules.d/"
    ln -sf /dev/null "$TARGET_ROOT/etc/udev/rules.d/20-imagis-input.rules"
    cp "$REPO/pmos/deviceinfo" "$TARGET_ROOT/etc/deviceinfo"
    cp "$REPO/pmos/deviceinfo" "$TARGET_ROOT/usr/share/deviceinfo/deviceinfo"
    cp -a "$REPO/pmos/ucm2/"* "$TARGET_ROOT/usr/share/alsa/ucm2/"
    cp -a "$REPO/pmos/megapixels/"* "$TARGET_ROOT/usr/share/megapixels/config/"
    cp -a "$REPO/pmos/libcamera/"* "$TARGET_ROOT/usr/share/libcamera/ipa/softisp/"
    install -m 0755 "$REPO/pmos/server-mode/j2y-server-mode" "$TARGET_ROOT/usr/local/bin/j2y-server-mode"
    ln -sf /usr/local/bin/j2y-server-mode "$TARGET_ROOT/usr/local/bin/server-mode"
    install -m 0755 "$REPO/pmos/server-mode/j2y-status-monitor" "$TARGET_ROOT/usr/local/libexec/j2y-status-monitor"
    install -m 0755 "$REPO/pmos/server-mode/j2y-key-listener" "$TARGET_ROOT/usr/local/libexec/j2y-key-listener"
    install -m 0644 "$REPO/pmos/server-mode/j2y-server-mode.desktop" "$TARGET_ROOT/usr/share/applications/j2y-server-mode.desktop"
    install -m 0440 "$REPO/pmos/server-mode/j2y-server-mode.sudoers" "$TARGET_ROOT/etc/sudoers.d/zz-j2y-server-mode"
    ln -sf samsung-j2y18lte.conf "$TARGET_ROOT/usr/share/alsa/ucm2/conf.d/samsung-j2y18lt/samsung-j2y18lt.conf"
    if [ -f "$TARGET_ROOT/usr/lib/gstreamer-1.0/libgstclapper.so" ]; then
        ln -sf gstreamer-1.0/libgstclapper.so "$TARGET_ROOT/usr/lib/libgstclapper.so"
    fi
    touch "$TARGET_ROOT/etc/subuid" "$TARGET_ROOT/etc/subgid" "$TARGET_ROOT/etc/modules"
    grep -q "^user:" "$TARGET_ROOT/etc/subuid" || echo "user:100000:65536" >> "$TARGET_ROOT/etc/subuid"
    grep -q "^user:" "$TARGET_ROOT/etc/subgid" || echo "user:100000:65536" >> "$TARGET_ROOT/etc/subgid"
    for m in tun overlay; do
        grep -qx "$m" "$TARGET_ROOT/etc/modules" || echo "$m" >> "$TARGET_ROOT/etc/modules"
    done
    if [ -f "$TARGET_ROOT/etc/user/init.d/pipewire" ]; then
        sed -i 's/want wireplumber/before wireplumber/' "$TARGET_ROOT/etc/user/init.d/pipewire"
    fi
    if [ -f "$TARGET_ROOT/etc/user/init.d/wireplumber" ]; then
        sed -i 's/^depends()/depend()/' "$TARGET_ROOT/etc/user/init.d/wireplumber"
        grep -q "need pipewire" "$TARGET_ROOT/etc/user/init.d/wireplumber" || sed -i 's/^[[:space:]]*use dbus/\tneed pipewire\n\tuse dbus/' "$TARGET_ROOT/etc/user/init.d/wireplumber"
    fi
    if [ -d "$TARGET_ROOT/home/user" ]; then
        mkdir -p "$TARGET_ROOT/home/user/.config/rc/runlevels/default"
        for svc in dbus pipewire wireplumber; do
            ln -sf "/etc/user/init.d/$svc" "$TARGET_ROOT/home/user/.config/rc/runlevels/default/$svc"
        done
    fi

    if [ -d "$MODOUT/lib/modules" ]; then
        echo "[3/4] Copying kernel modules..."
        mkdir -p "$TARGET_ROOT/usr/lib/modules"
        cp -a "$MODOUT/lib/modules/"* "$TARGET_ROOT/usr/lib/modules/"
    fi

    if [ -n "$FWDIR" ] && [ -d "$FWDIR" ]; then
        echo "[4/4] Copying backed-up GPU & Wi-Fi NV firmware from $FWDIR..."
        cp "$FWDIR/a300_pm4.fw" "$FWDIR/a300_pfp.fw" "$TARGET_ROOT/usr/lib/firmware/qcom/"
        cp "$FWDIR/WCNSS_qcom_wlan_nv.bin" "$TARGET_ROOT/usr/lib/firmware/wlan/prima/"
    fi
    echo "Fresh rootfs overlay complete! Remember to update UUIDs in $TARGET_ROOT/etc/fstab."
else
    echo "Specify either --ssh user@host OR --root /mnt/root --boot /mnt/boot" >&2
    exit 1
fi
