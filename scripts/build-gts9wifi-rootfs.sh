#!/bin/bash
# Build the gts9wifi (SM-X710) Ubuntu 24.04 desktop rootfs — stage A.
#
# Stage A is what the first SD boot test needs: stock Ubuntu GNOME (the
# package set of the S9 Ultra port), this tablet's kernel modules and firmware,
# and the X710 device services of the Fedora gts9wifi port.  The Ultra port's
# locally rebuilt packages (autofocus libcamera, sensors, mutter, ...) are
# stage B and are added once this image has booted.
#
# Deliberately conservative for a first boot:
#   - persist is mounted read-only (Fedora mounts it read-write)
#   - gts9wifi-bt-provision is not enabled (it rewrites boot/vendor_boot)
#   - the ADSP sensor chain is not enabled
#
# Needs root (mmdebstrap --mode=root).  Native arm64 host, no emulation.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
root=${GTS9WIFI_ROOT:-$(dirname "$repo")}
fedora=${FEDORA_REF:-$root/fedora-ref}
kernel_out=${KERNEL_OUT_DIR:-$root/build/gts9wifi-kernel/out}
firmware_tar=${FIRMWARE_TARBALL:-$root/backups/firmware/firmware-gts9wifi-from-fedora-sd.tar.gz}
# HexagonFS sensor tree generated on the tablet by gts9wifi-sensor-hexagonfs
# from its own vendor and dsp partitions (not redistributable source).
sensor_tree=${SENSOR_TREE_TARBALL:-$root/backups/firmware/sensor-hexagonfs-gts9wifi.tar.gz}
# libssc, hexagonrpcd (+sscregistrygen) and patched iio-sensor-proxy, built by
# scripts/build-sensor-packages.sh (S9 Ultra port, adapted).
sensor_debs=${SENSOR_DEB_DIR:-$root/build/gts9wifi-ultra/out/packages}
# fingerprint/build-fingerprint-userspace.sh (EL721: libfprint, secure owner,
# binder context manager, bionic shims).
fp_out=${FINGERPRINT_OUT_DIR:-$root/build/gts9wifi-ultra/out/fingerprint}
rootfs=${ROOTFS_DIR:-$root/build/gts9wifi-rootfs}
# chiaki-ng (PS5/PS4 Remote Play) with the tablet's hardware video decoding,
# the bundle of a chiaki-ng-gts9wifi-* release (packaging/chiaki-ng).  Its
# Flatpak runtime comes from Flathub at build time.  GTS9WIFI_CHIAKI=0
# leaves it out.
chiaki=${GTS9WIFI_CHIAKI:-1}
chiaki_bundle=${CHIAKI_BUNDLE:-$root/build/chiaki-ng/chiaki-ng-gts9wifi.flatpak}
# Ubuntu's FFmpeg with the V4L2 M2M patches Firefox needs for hardware video
# (packaging/ffmpeg/build-ffmpeg-debs.sh).
ffmpeg_debs=${FFMPEG_DEB_DIR:-$root/build/gts9wifi-ffmpeg/out}
ffmpeg_ver=${FFMPEG_DEB_VERSION:-6.1.1-3ubuntu5+gts9wifi2}
suite=noble
mirror=${UBUNTU_MIRROR:-http://ports.ubuntu.com/ubuntu-ports}
hostname=gts9wifi
# Release images are English (US keyboard, UTC); a personal build can set
# e.g. GTS9WIFI_LOCALE=ko_KR.UTF-8 GTS9WIFI_KEYMAP=us GTS9WIFI_TZ=Asia/Seoul
# or   GTS9WIFI_LOCALE=tr_TR.UTF-8 GTS9WIFI_KEYMAP=tr GTS9WIFI_TZ=Europe/Istanbul.
locale=${GTS9WIFI_LOCALE:-en_US.UTF-8}
locale_lang=${locale%%_*}
locale_lang=${locale_lang%%.*}
keymap=${GTS9WIFI_KEYMAP:-us}
timezone=${GTS9WIFI_TZ:-Etc/UTC}
user=${GTS9WIFI_USER:-ubuntu}
password=${GTS9WIFI_PW:?set GTS9WIFI_PW to the test user password}

[ "$(id -u)" = 0 ] || { echo 'run as root' >&2; exit 1; }
krel=$(cat "$kernel_out/kernel.release")
for f in "$kernel_out/modules-root/lib/modules/$krel" "$firmware_tar" "$fedora/rootfs/overlay" "$sensor_tree" \
	"$sensor_debs"/libssc_*.deb "$sensor_debs"/hexagonrpcd_*.deb "$sensor_debs"/iio-sensor-proxy_*.deb \
	"$sensor_debs"/libcamera-gts9u_*.deb "$sensor_debs"/libspa-0.2-libcamera-gts9u_*.deb \
	"$sensor_debs"/libfprint-2-2_*+gts9wifi*.deb "$fp_out"/SHA256SUMS \
	"$ffmpeg_debs"/libavcodec60_"$ffmpeg_ver"_arm64.deb "$ffmpeg_debs"/libavutil58_"$ffmpeg_ver"_arm64.deb \
	"$ffmpeg_debs"/libswresample4_"$ffmpeg_ver"_arm64.deb; do
	test -e "$f" || { echo "missing: $f" >&2; exit 1; }
done
[ "$chiaki" != 1 ] || [ -f "$chiaki_bundle" ] || { echo "missing: $chiaki_bundle (or GTS9WIFI_CHIAKI=0)" >&2; exit 1; }
case "$rootfs" in
	"$root"/build/*) ;;
	*) echo "refusing to build outside $root/build: $rootfs" >&2; exit 1 ;;
esac

# Package set of the S9 Ultra port; extra language packs follow GTS9WIFI_LOCALE.
locale_packages="language-pack-en"
if [ "$locale_lang" != en ]; then
	locale_packages="$locale_packages,language-pack-$locale_lang,language-pack-gnome-$locale_lang"
fi
if [ "$locale_lang" = ko ]; then
	locale_packages="$locale_packages,ibus-hangul,fonts-noto-cjk"
fi
packages=$(tr -d ' \n' <<EOF
ubuntu-minimal,ubuntu-standard,
systemd,systemd-sysv,systemd-resolved,systemd-timesyncd,udev,dbus,
initramfs-tools,busybox-initramfs,
e2fsprogs,dosfstools,parted,gdisk,fdisk,dmsetup,
zstd,xz-utils,lz4,
sudo,locales,tzdata,console-setup,keyboard-configuration,
cloud-guest-utils,
apparmor,apparmor-utils,
snapd,squashfs-tools,
netplan.io,network-manager,wpasupplicant,
openssh-server,avahi-daemon,
protection-domain-mapper,qrtr-tools,linux-firmware,
iputils-ping,curl,wget,ca-certificates,
nano,less,htop,rsync,unzip,acl,python3,
usbutils,pciutils,ethtool,evtest,i2c-tools,v4l-utils,iw,
strace,tree,
ubuntu-desktop-minimal,gdm3,gnome-shell,gnome-session,gnome-control-center,
gnome-terminal,nautilus,gnome-text-editor,gvfs-backends,gvfs-fuse,
ibus,ibus-gtk3,ibus-gtk4,gnome-shell-extension-prefs,
gnome-snapshot,gstreamer1.0-gl,
mutter,xdg-desktop-portal-gnome,xdg-user-dirs,
yaru-theme-icon,yaru-theme-gtk,yaru-theme-sound,yaru-theme-gnome-shell,
gnome-keyring,libpam-gnome-keyring,
mesa-utils,mesa-vulkan-drivers,libgl1-mesa-dri,vulkan-tools,
libdrm-tests,edid-decode,
pipewire,pipewire-pulse,pipewire-audio,wireplumber,rtkit,
pulseaudio-utils,
libspa-0.2-bluetooth,bluez,alsa-ucm-conf,alsa-utils,
solaar,
iio-sensor-proxy,upower,power-profiles-daemon,
gstreamer1.0-plugins-good,gstreamer1.0-plugins-bad,totem,
fonts-ubuntu,fonts-noto-color-emoji,
$locale_packages,
gnome-software,gnome-software-plugin-snap
EOF
)

hooks=$(mktemp -d)
trap 'rm -rf "$hooks"' EXIT
cat > "$hooks/configure.sh" <<HOOK
#!/bin/sh
set -eu
t="\$1"
echo '$hostname' > "\$t/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\t$hostname\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' > "\$t/etc/hosts"

printf '%s UTF-8\nen_US.UTF-8 UTF-8\n' '$locale' | sort -u > "\$t/etc/locale.gen"
chroot "\$t" locale-gen >/dev/null
echo 'LANG=$locale' > "\$t/etc/default/locale"
ln -sf "/usr/share/zoneinfo/$timezone" "\$t/etc/localtime"
echo '$timezone' > "\$t/etc/timezone"
printf 'XKBMODEL="pc105"\nXKBLAYOUT="$keymap"\nXKBVARIANT=""\nXKBOPTIONS=""\nBACKSPACE="guess"\n' > "\$t/etc/default/keyboard"

# Labels, never device numbers: SD and UFS enumeration order is not fixed.
printf 'LABEL=GTS9W_ROOT\t/\text4\tdefaults,noatime,errors=remount-ro\t0 1\nLABEL=GTS9W_BOOT\t/boot\text4\tdefaults,noatime\t0 2\n' > "\$t/etc/fstab"

# LZ4 legacy initramfs: Samsung ABL concatenates the generic init_boot ramdisk
# with the vendor_boot fragment and rejects a gzip generic ramdisk.
cat > "\$t/etc/initramfs-tools/initramfs.conf" <<EOF
MODULES=most
BUSYBOX=y
KEYMAP=n
COMPRESS=lz4
COMPRESSLEVEL=9
DEVICE=
NFSROOT=auto
RUNSIZE=10%
EOF

mkdir -p "\$t/etc/netplan"
printf 'network:\n  version: 2\n  renderer: NetworkManager\n' > "\$t/etc/netplan/01-network-manager-all.yaml"
chmod 0600 "\$t/etc/netplan/01-network-manager-all.yaml"

cat > "\$t/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: $mirror
Suites: $suite $suite-updates $suite-backports $suite-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
rm -f "\$t/etc/apt/sources.list"

mkdir -p "\$t/etc/ssh/sshd_config.d"
printf 'PasswordAuthentication yes\nPermitRootLogin no\n' > "\$t/etc/ssh/sshd_config.d/10-gts9wifi.conf"
HOOK
chmod +x "$hooks/configure.sh"

echo "== 1/6 mmdebstrap $suite -> $rootfs"
if [ "${SKIP_BOOTSTRAP:-0}" = 1 ] && [ -x "$rootfs/usr/bin/gnome-shell" ]; then
	echo 'SKIP_BOOTSTRAP=1: reusing the existing package installation'
	# The hook only writes config files: rerun it so locale/keyboard/etc. follow.
	"$hooks/configure.sh" "$rootfs"
else
rm -rf -- "$rootfs"
mmdebstrap --mode=root --variant=apt --arch=arm64 \
	--components=main,restricted,universe,multiverse \
	--include="$packages" \
	--customize-hook="$hooks/configure.sh \"\$1\"" \
	"$suite" "$rootfs" \
	"deb $mirror $suite main restricted universe multiverse" \
	"deb $mirror $suite-updates main restricted universe multiverse" \
	"deb $mirror $suite-security main restricted universe multiverse"
fi

# Generic firmware under the device payload, as the Fedora port does.  Rootfs
# trees bootstrapped before linux-firmware was in the package set get it here.
# Local .debs copied to $rootfs/tmp/gts9wifi-debs, as paths inside the chroot.
# The glob must be expanded against the rootfs, not the host's /tmp.
local_debs() {
	(cd "$rootfs" && for f in tmp/gts9wifi-debs/*.deb; do [ -f "$f" ] && echo "/$f"; done)
}

# Network inside the chroot: /proc, /sys, /dev and the host's DNS, restored after.
rootfs_net_enter() {
	for d in proc sys dev; do mount --bind "/$d" "$rootfs/$d"; done
	saved=0
	if [ -e "$rootfs/etc/resolv.conf" ] || [ -L "$rootfs/etc/resolv.conf" ]; then
		mv "$rootfs/etc/resolv.conf" "$rootfs/etc/resolv.conf.gts9wifi-build"; saved=1
	fi
	cp -L /etc/resolv.conf "$rootfs/etc/resolv.conf"
}

rootfs_net_leave() {
	rm -f "$rootfs/etc/resolv.conf"
	[ "$saved" = 0 ] || mv "$rootfs/etc/resolv.conf.gts9wifi-build" "$rootfs/etc/resolv.conf"
	# Flatpak's helpers can still hold /sys for a moment: detach lazily then.
	for d in dev sys proc; do umount "$rootfs/$d" 2>/dev/null || umount -l "$rootfs/$d"; done
}

apt_in_rootfs() {
	rootfs_net_enter
	chroot "$rootfs" apt-get -o APT::Sandbox::User=root update -qq
	chroot "$rootfs" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@"
	chroot "$rootfs" apt-get clean
	rootfs_net_leave
}

echo "== local packages: sensors (libssc, hexagonrpcd, iio-sensor-proxy), cameras (libcamera + PipeWire SPA)"
mkdir -p "$rootfs/tmp/gts9wifi-debs"
cp "$sensor_debs"/libssc_*.deb "$sensor_debs"/hexagonrpcd_*.deb "$sensor_debs"/iio-sensor-proxy_*.deb \
	"$sensor_debs"/libcamera-gts9u_*.deb "$sensor_debs"/libspa-0.2-libcamera-gts9u_*.deb "$rootfs/tmp/gts9wifi-debs/"
apt_in_rootfs $(local_debs)
rm -rf "$rootfs/tmp/gts9wifi-debs"

echo "== fingerprint (EL721): libfprint, fprintd, secure-start helpers"
mkdir -p "$rootfs/tmp/gts9wifi-debs"
cp "$sensor_debs"/libfprint-2-2_*+gts9wifi*.deb "$rootfs/tmp/gts9wifi-debs/"
apt_in_rootfs $(local_debs) fprintd libpam-fprintd
rm -rf "$rootfs/tmp/gts9wifi-debs"
# Fingerprint as an alternative to the password (sudo, polkit, unlock).
# pam_fprintd falls through to the password after a timeout or a mismatch,
# and does nothing for users with no enrolled finger.
chroot "$rootfs" pam-auth-update --enable fprintd
(cd "$fp_out" && sha256sum -c --quiet SHA256SUMS)
install -m0755 "$fp_out/gts9wifi-fingerprint-secure-owner" "$fp_out/gts9wifi-binder-ctxmgr" \
	"$rootfs/usr/libexec/"
install -d -m0755 "$rootfs/usr/lib/gts9wifi/fingerprint"
install -m0644 "$fp_out/liblog_capture.so" "$fp_out/libvmmem_shim.so" \
	"$fp_out/libwakelock_shim.so" "$rootfs/usr/lib/gts9wifi/fingerprint/"
# The overlay's frame-presented bridge (matched to Mutter 14).
install -m0644 "$fp_out/libgts9wifi-presented.so" "$rootfs/usr/lib/aarch64-linux-gnu/"
install -D -m0644 "$fp_out/Gts9wifiPresented-1.0.typelib" \
	"$rootfs/usr/lib/aarch64-linux-gnu/girepository-1.0/Gts9wifiPresented-1.0.typelib"

if ! chroot "$rootfs" dpkg -s linux-firmware >/dev/null 2>&1; then
	echo "== installing linux-firmware into the existing rootfs"
	for d in proc sys dev; do mount --bind "/$d" "$rootfs/$d"; done
	saved=0
	if [ -e "$rootfs/etc/resolv.conf" ] || [ -L "$rootfs/etc/resolv.conf" ]; then
		mv "$rootfs/etc/resolv.conf" "$rootfs/etc/resolv.conf.gts9wifi-build"; saved=1
	fi
	cp -L /etc/resolv.conf "$rootfs/etc/resolv.conf"
	chroot "$rootfs" apt-get -o APT::Sandbox::User=root update -qq
	chroot "$rootfs" env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends linux-firmware
	chroot "$rootfs" apt-get clean
	rm -f "$rootfs/etc/resolv.conf"
	[ "$saved" = 0 ] || mv "$rootfs/etc/resolv.conf.gts9wifi-build" "$rootfs/etc/resolv.conf"
	for d in dev sys proc; do umount "$rootfs/$d"; done
fi

echo "== 2/6 kernel modules ($krel) and device firmware"
install -d -m 0755 "$rootfs/usr/lib/modules"
rm -rf -- "$rootfs/usr/lib/modules/$krel"
cp -a --no-preserve=ownership "$kernel_out/modules-root/lib/modules/$krel" "$rootfs/usr/lib/modules/$krel"
test -f "$rootfs/usr/lib/modules/$krel/modules.dep" || { echo 'modules not in place' >&2; exit 1; }
chroot "$rootfs" depmod -a "$krel"
# Device payload goes last so it wins over linux-firmware's generic blobs.
tar -xzf "$firmware_tar" -C "$rootfs/usr/lib/firmware" --no-same-owner
install -d "$rootfs/boot/dtbs"
cp "$kernel_out/sm8550-samsung-gts9wifi.dtb" "$rootfs/boot/dtbs/"
cp "$kernel_out/Image.gz" "$rootfs/boot/vmlinuz-$krel"
cp "$kernel_out/config" "$rootfs/boot/config-$krel"

# 5 GHz RX: this tablet's WCN6855 reports qmi-chip-id=2, so ath11k picks the
# chip-id=2 exact-ABI slot of board-2.bin, which holds a generic payload (5 GHz
# RX ~40 dB weak: a phone hotspot 1 m away at -83 dBm).  The Fedora port put the
# device-tuned NTM_TW220 payload only into the chip-id=18 slot, which this unit
# never uses.  Copy it into the chip-id=2 slot as well (bdftool also updates
# that slot's variants, none of which this DTS selects).  Measured after the
# fix: the same hotspot at -41..-50 dBm, seven 5 GHz networks visible.
bdf=$rootfs/usr/lib/firmware/ath11k/WCN6855/hw2.1/board-2.bin
abi='bus=pci,vendor=17cb,device=1103,subsystem-vendor=17cb,subsystem-device=0108'
bdftool=$fedora/tools/bdftool.py
tuned_md5=6d42746b861fc52380a19dfdfaa702f1
slot_md5() { python3 -I "$bdftool" md5s "$bdf" | awk -v n="$abi,$1" '$3 == n {print $2}'; }
if [ "$(slot_md5 qmi-chip-id=2,qmi-board-id=255)" != "$tuned_md5" ]; then
	t=$(mktemp -d)
	python3 -I "$bdftool" dump "$bdf" "$abi,qmi-chip-id=18,qmi-board-id=255,variant=NTM_TW220" "$t/tuned.bin" >/dev/null
	[ "$(sha256sum "$t/tuned.bin" | cut -d' ' -f1)" = 77b1b9ef636ce8492723aa7c2ff2c42c2e5e81a43967d7f32bfdef93a31bf8c4 ] || {
		echo 'tuned WCN6855 payload not found in board-2.bin' >&2; exit 1; }
	python3 -I "$bdftool" swap "$bdf" "$t/fixed.bin" "$abi,qmi-chip-id=2,qmi-board-id=255" "$t/tuned.bin" >/dev/null
	install -m 0644 "$t/fixed.bin" "$bdf"
	rm -rf "$t"
fi
[ "$(slot_md5 qmi-chip-id=2,qmi-board-id=255)" = "$tuned_md5" ] || { echo 'board-2.bin chip-id=2 slot not tuned' >&2; exit 1; }

# The GPU probes before the root filesystem is mounted, so its firmware has to
# be inside the initramfs.
cat > "$rootfs/etc/initramfs-tools/hooks/gts9wifi-gpu-firmware" <<'EOF'
#!/bin/sh
[ "$1" = prereqs ] && exit 0
. /usr/share/initramfs-tools/hook-functions
for f in qcom/a740_sqe.fw qcom/gmu_gen70200.bin qcom/a740_zap.mdt \
	qcom/a740_zap.b00 qcom/a740_zap.b01 qcom/a740_zap.b02; do
	[ -f "/usr/lib/firmware/$f" ] && copy_file firmware "/usr/lib/firmware/$f"
done
exit 0
EOF
chmod 0755 "$rootfs/etc/initramfs-tools/hooks/gts9wifi-gpu-firmware"

echo "== 3/6 X710 device services (Fedora gts9wifi overlay)"
ov=$fedora/rootfs/overlay
cp -a "$ov/usr/libexec/." "$rootfs/usr/libexec/"
cp -a "$ov/usr/lib/udev/rules.d/." "$rootfs/usr/lib/udev/rules.d/"
cp -a "$ov/usr/lib/systemd/system-sleep/." "$rootfs/usr/lib/systemd/system-sleep/"
cp -a "$ov/usr/share/alsa/ucm2/." "$rootfs/usr/share/alsa/ucm2/"
cp -a "$ov/etc/systemd/logind.conf.d" "$ov/etc/systemd/journald.conf.d" "$rootfs/etc/systemd/"
for u in "$ov"/usr/lib/systemd/system/*; do
	case "${u##*/}" in
		gts9wifi-chronyd.service) continue ;;   # Ubuntu uses timesyncd
	esac
	cp -a "$u" "$rootfs/usr/lib/systemd/system/"
done
cp -a "$ov/etc/systemd/system/." "$rootfs/etc/systemd/system/"
# This port's own device files (on top of the Fedora overlay).
# --remove-destination: the Fedora overlay masks some units (vendor.mount ->
# /dev/null) that this port ships for real; a plain copy writes through the link.
cp -a --remove-destination --no-preserve=ownership "$repo/device/." "$rootfs/"
# First boot: never write to the Android persist partition.
sed -i 's/^Options=rw,/Options=ro,/' "$rootfs/usr/lib/systemd/system/mnt-vendor-persist.mount"
# A read-only ext4 mount still replays a dirty journal, i.e. writes to the
# Android partition.  noload stops that for dsp and persist.
sed -i 's/^Options=ro,nosuid/Options=ro,noload,nosuid/' "$rootfs/usr/lib/systemd/system/mnt-vendor-persist.mount"
sed -i 's/^Options=ro$/Options=ro,noload/' "$rootfs/usr/lib/systemd/system/vendor-dsp.mount"
grep -q noload "$rootfs/usr/lib/systemd/system/mnt-vendor-persist.mount" && \
	grep -q noload "$rootfs/usr/lib/systemd/system/vendor-dsp.mount" || { echo 'noload not applied' >&2; exit 1; }
sed -i 's/fedora-gts9wifi/ubuntu-gts9wifi/' "$rootfs/usr/libexec/gts9wifi-usb-gadget"
mkdir -p "$rootfs/vendor/dsp" "$rootfs/vendor/firmware_mnt" "$rootfs/mnt/vendor/persist"

# Sensor HexagonFS tree, owned by the unprivileged fastrpc user the DSP writes
# its registry cache as (gts9wifi-sensor-registry repeats this at boot).
install -d "$rootfs/usr/share/qcom/sm8550/Samsung"
rm -rf "$rootfs/usr/share/qcom/sm8550/Samsung/gts9wifi"
tar -xzf "$sensor_tree" -C "$rootfs/usr/share/qcom/sm8550/Samsung" --no-same-owner
chroot "$rootfs" chown -R fastrpc:fastrpc /usr/share/qcom/sm8550/Samsung/gts9wifi

# Ubuntu -> Android switch.  The Android boot set is per tablet (it must match
# that tablet's Android build), so a release image carries none: the
# installer zip saves the tablet's own set to GTS9W_BACK/android-restore.zip
# and ubuntu-to-android reads it from there.  ANDROID_BACKUP_DIR embeds a
# set here, as a fallback, for a personal image only.
db=$rootfs/usr/share/gts9wifi-dualboot/android
rm -rf "$db"
install -d -m 0700 "$db"
if [ -n "${ANDROID_BACKUP_DIR:-}" ]; then
	android=$ANDROID_BACKUP_DIR
	for n in boot init_boot vendor_boot dtbo; do
		install -m 0600 "$android/$n.img" "$db/$n.img"
	done
	(cd "$db" && sha256sum boot.img init_boot.img vendor_boot.img dtbo.img > SHA256SUMS)
	diff <(grep -E ' (boot|init_boot|vendor_boot|dtbo)\.img$' "$android/SHA256SUMS" | sort) \
		<(sort "$db/SHA256SUMS") >/dev/null || { echo 'Android boot set differs from the backup' >&2; exit 1; }
	echo "  embedded Android boot set from $android (personal image)"
fi
install -m 0755 "$repo/dualboot/ubuntu-to-android" "$rootfs/usr/local/sbin/ubuntu-to-android"
printf '%%sudo ALL=(root) NOPASSWD: /usr/local/sbin/ubuntu-to-android\n' > "$rootfs/etc/sudoers.d/gts9wifi-android"
chmod 0440 "$rootfs/etc/sudoers.d/gts9wifi-android"
# One tap from the app grid / dock: no terminal, no password, no confirmation.
install -m 0755 "$repo/dualboot/gts9wifi-to-android" "$rootfs/usr/local/bin/gts9wifi-to-android"
install -m 0644 "$repo/dualboot/gts9wifi-android.desktop" "$rootfs/usr/share/applications/gts9wifi-android.desktop"
install -m 0644 "$repo/dualboot/99-gts9wifi-android.gschema.override" "$rootfs/usr/share/glib-2.0/schemas/"
chroot "$rootfs" glib-compile-schemas /usr/share/glib-2.0/schemas/
# GDM keyfiles in /usr/share/gdm/dconf (fingerprint overlay in the greeter).
[ -x "$rootfs/usr/share/gdm/generate-config" ] && chroot "$rootfs" /usr/share/gdm/generate-config

for unit in gts9wifi-usb-net.service gts9wifi-device-control.service \
	gts9wifi-panel-coldboot-recover.service gts9wifi-grow-rootfs.service \
	gts9wifi-wifi-recover.service \
	gts9wifi-x11-dir-fix.path vendor-dsp.mount vendor-firmware_mnt.mount \
	mnt-vendor-persist.mount vendor.mount gts9wifi-adsp-boot.service pd-mapper.service \
	gts9wifi-sensor-registry.service hexagonrpcd-adsp-sensorspd.service \
	gts9wifi-rtc-restore.service gts9wifi-rtc-save.path gts9wifi-import-backup.service \
	gts9wifi-wifi-address.service gts9wifi-wifi-unbind.service gts9wifi-boot-animation.service \
	gts9wifi-fingerprint-runtime.service gts9wifi-fingerprint-secure.service \
	gts9wifi-fingerprint-ui.service gts9wifi-zram.service \
	gts9wifi-power-profile.service \
	ssh.service NetworkManager.service; do
	chroot "$rootfs" systemctl enable "$unit" >/dev/null 2>&1 || echo "  ! could not enable $unit"
done

# mmdebstrap leaves a copy of the build host's resolv.conf behind (here a
# Tailscale one pointing at 100.100.100.100): with it, a fresh card has no DNS
# and so no time sync. Point it at systemd-resolved, as on a stock install.
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$rootfs/etc/resolv.conf"

echo "== boot animation (branding/boot-animation)"
bash "$repo/branding/boot-animation/make-boot-video.sh" "$rootfs"

if [ "$chiaki" = 1 ]; then
	echo "== chiaki-ng (Remote Play, iris hardware decoding) from $(basename "$chiaki_bundle")"
	# Its settings and the network tuning it needs (UDP buffers, Wi-Fi power
	# save) are device files: etc/sysctl.d, etc/NetworkManager/conf.d.
	apt_in_rootfs flatpak
	install -m 0644 "$chiaki_bundle" "$rootfs/tmp/chiaki-ng-gts9wifi.flatpak"
	rootfs_net_enter
	chroot "$rootfs" flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	# Limit Flatpak runtime translations to English (+ GTS9WIFI_LOCALE language):
	# all languages took 900 MB and pushed the installer zip past GitHub's 2 GiB limit.
	flatpak_langs=$([ "$locale_lang" = en ] && echo en || echo "en;$locale_lang")
	chroot "$rootfs" flatpak config --system --set languages "$flatpak_langs"
	# bwrap cannot run Flatpak's triggers in a chroot ("Failed to make /
	# slave"); they only refresh caches, which the first boot redoes.
	# A rebuild (SKIP_BOOTSTRAP=1) replaces the app; its runtime stays.
	chroot "$rootfs" flatpak uninstall --system -y --noninteractive io.github.streetpea.Chiaki4deck >/dev/null 2>&1 || true
	chroot "$rootfs" flatpak install --system -y --noninteractive /tmp/chiaki-ng-gts9wifi.flatpak
	rootfs_net_leave
	rm -f "$rootfs/tmp/chiaki-ng-gts9wifi.flatpak"
	test -d "$rootfs/var/lib/flatpak/app/io.github.streetpea.Chiaki4deck/current" || {
		echo 'chiaki-ng not installed' >&2; exit 1; }
	# The zero-copy path (patch 0004) aborts in libplacebo on the iris NV12
	# frame (one DRM layer for two planes); until FFmpeg exports one layer
	# per plane, keep the copy path, as on the tablet.
	mkdir -p "$rootfs/var/lib/flatpak/overrides"
	printf '[Environment]\nCHIAKI_V4L2M2M_COPY=1\n' \
		> "$rootfs/var/lib/flatpak/overrides/io.github.streetpea.Chiaki4deck"
fi

echo "== Waydroid (Android apps; the Android image is downloaded on first launch)"
# Waydroid's own repository (repo.waydro.id, key fingerprint
# 7CE0331F71E0A238BB1002D70E406D181DCEE19C).  Only the package goes into
# the image: the first launch asks Vanilla or GApps and downloads ~1 GB
# (~3 GB unpacked).  This tablet's part: binder.devices in the cmdline
# (anbox-* nodes, apart from the fingerprint stack's vndbinder) and
# etc/systemd/system/waydroid-container.service.d (hides the host /vendor;
# hides the OMX HAL the vendor image declares but does not ship,
# usr/libexec/gts9wifi-waydroid-omx-fix).
rootfs_net_enter
curl -fsSL https://repo.waydro.id/waydroid.gpg -o "$rootfs/usr/share/keyrings/waydroid.gpg"
gpg --show-keys --with-colons "$rootfs/usr/share/keyrings/waydroid.gpg" | \
	grep -q '^fpr:::::::::7CE0331F71E0A238BB1002D70E406D181DCEE19C:' || { echo 'unexpected Waydroid key' >&2; exit 1; }
echo "deb [signed-by=/usr/share/keyrings/waydroid.gpg] https://repo.waydro.id/ $suite main" \
	> "$rootfs/etc/apt/sources.list.d/waydroid.list"
rootfs_net_leave
apt_in_rootfs waydroid
# WAYDROID_GAPPS=1: the GApps images go into the image (no download, but
# ~3 GB more and an installer zip over GitHub's 2 GiB file limit).
if [ "${WAYDROID_GAPPS:-0}" = 1 ]; then
	"$repo/scripts/add-waydroid-images.sh" "$rootfs"
fi
# WAYDROID_MAGISK=1: Magisk (Delta) inside Waydroid (scripts/add-waydroid-magisk.sh).
if [ "${WAYDROID_MAGISK:-0}" = 1 ]; then
	"$repo/scripts/add-waydroid-magisk.sh" "$rootfs"
fi

echo "== Firefox (Mozilla's .deb) with hardware video through the patched FFmpeg"
# Ubuntu's firefox package only installs the snap, which brings its own
# FFmpeg; Mozilla's .deb (packages.mozilla.org, key fingerprint
# 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3, pinned over Ubuntu's) decodes
# H.264/HEVC with the system libavcodec.  That one is Ubuntu's 6.1.1 with
# packaging/ffmpeg/patches (DRM PRIME frames from the V4L2 M2M decoders,
# timestamps without a time base), pinned so an Ubuntu update of ffmpeg does
# not silently replace it; rebuild against the new version then.
# etc/firefox/policies turns hardware decoding on for every profile.
mkdir -p "$rootfs/tmp/gts9wifi-debs"
for p in libavcodec60 libavutil58 libswresample4; do
	cp "$ffmpeg_debs/${p}_${ffmpeg_ver}_arm64.deb" "$rootfs/tmp/gts9wifi-debs/"
done
printf '%s\n' '# packaging/ffmpeg: V4L2 M2M patches for Firefox hardware video.' \
	'Package: libavcodec60 libavutil58 libswresample4' "Pin: version 7:$ffmpeg_ver" 'Pin-Priority: 1001' \
	> "$rootfs/etc/apt/preferences.d/gts9wifi-ffmpeg"
apt_in_rootfs $(local_debs)
rm -rf "$rootfs/tmp/gts9wifi-debs"
rootfs_net_enter
install -d -m 755 "$rootfs/etc/apt/keyrings"
curl -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg -o "$rootfs/etc/apt/keyrings/packages.mozilla.org.asc"
gpg --show-keys --with-colons "$rootfs/etc/apt/keyrings/packages.mozilla.org.asc" | \
	grep -q '^fpr:::::::::35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3:' || { echo 'unexpected Mozilla key' >&2; exit 1; }
echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" \
	> "$rootfs/etc/apt/sources.list.d/mozilla.list"
printf '%s\n' 'Package: *' 'Pin: origin packages.mozilla.org' 'Pin-Priority: 1000' \
	> "$rootfs/etc/apt/preferences.d/mozilla"
rootfs_net_leave
apt_in_rootfs firefox
chroot "$rootfs" dpkg-query -W -f='${Version}\n' firefox | grep -qv snap || { echo 'got the firefox snap package' >&2; exit 1; }

echo "== drop firmware this tablet can never load (~260 MB)"
# NVIDIA GPUs and Mellanox/Marvell switch ASICs are PCIe parts (no PCIe slot
# here, and no eGPU on arm64).  Removing them also removes the
# linux-firmware metapackage; the other linux-firmware-* packages are marked
# manually installed first, or autoremove takes them all with it (it did:
# Qualcomm GPU, Wi-Fi, Bluetooth and Cirrus firmware gone from the image).
# Then autoremove drops what only Ubuntu's own libcamera and Plymouth pulled
# in.
chroot "$rootfs" sh -c "dpkg-query -W -f='\${Package}\n' 'linux-firmware*' | xargs apt-mark manual" >/dev/null
chroot "$rootfs" env DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq \
	linux-firmware-nvidia-graphics linux-firmware-mellanox-spectrum linux-firmware-marvell-prestera
chroot "$rootfs" env DEBIAN_FRONTEND=noninteractive apt-get autoremove -y -qq
for p in linux-firmware-qualcomm-graphics linux-firmware-qualcomm-wireless linux-firmware-qualcomm-misc \
	linux-firmware-misc linux-firmware-realtek; do
	chroot "$rootfs" dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q 'install ok installed' || {
		echo "firmware package removed: $p" >&2; exit 1; }
done

echo "== 4/6 test user '$user'"
if ! chroot "$rootfs" id "$user" >/dev/null 2>&1; then
	chroot "$rootfs" useradd -m -s /bin/bash -G sudo,video,audio,input,render,netdev "$user" 2>/dev/null || \
		chroot "$rootfs" useradd -m -s /bin/bash -G sudo,video,audio,input "$user"
fi
echo "$user:$password" | chroot "$rootfs" chpasswd
if [ "${GTS9WIFI_GALAXYDECK:-1}" = 1 ]; then
	# GalaxyDeck (console-style login, Steam, gamescope, Game Manager). It
	# logs in automatically, so the password is not expired here; a
	# notification asks the user to change it.
	"$repo/scripts/add-galaxydeck.sh" "$rootfs" "$user"
else
	chroot "$rootfs" passwd -e "$user" >/dev/null   # change the test password on first login
fi

echo "== 5/6 initramfs for $krel"
for d in proc sys dev; do mount --bind "/$d" "$rootfs/$d"; done
trap 'for d in dev sys proc; do umount "$rootfs/$d" 2>/dev/null || true; done; rm -rf "$hooks"' EXIT
chroot "$rootfs" update-initramfs -c -k "$krel"
for d in dev sys proc; do umount "$rootfs/$d"; done
lsinitramfs "$rootfs/boot/initrd.img-$krel" | grep -cE 'a740_sqe|gmu_gen70200|a740_zap' | \
	awk '{ if ($1 < 6) { print "GPU firmware missing from initramfs" > "/dev/stderr"; exit 1 } }'

echo "== 6/6 summary"
du -shx "$rootfs"
printf 'kernel=%s\ninitramfs=%s\n' "$krel" "$rootfs/boot/initrd.img-$krel"
