#!/system/bin/sh
# gts9wifi Magisk module: Android side of the Android <-> Ubuntu switch.
#
#   gts9w.sh status       key=value lines (the WebUI reads them)
#   gts9w.sh backup       keep GTS9W_BACK/android-restore.zip equal to the boot
#                         images this Android runs on (any Android version,
#                         Magisk's own patches included)
#   gts9w.sh fingerprint  copy the sensor calibration to GTS9W_BACK/fingerprint
#   gts9w.sh ubuntu       backup, then to-ubuntu.sh: write the Ubuntu boot
#                         images from GTS9W_BACK/ubuntu-boot.zip, reboot
#
# Everything lives on the microSD's FAT partition GTS9W_BACK, the same
# switch zips a recovery flashes.  Only boot, init_boot, vendor_boot and
# dtbo are ever written (by to-ubuntu.sh); here they are only read.
MODDIR=${0%/*}
TOOL=$MODDIR/bin/gts9w-tool
BB=/dev/block/by-name
W=/data/local/tmp/gts9w-module
BACK_MNT=$W/back
BACK=""
BACK_MOUNTED=0
FP_SRC=/data/vendor/biometrics/meta

die() { echo "ERROR: $*"; close_back; rm -rf $W/set; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
want() { grep " $1\$" "$2" | cut -d' ' -f1; }
size_of() {
	case $1 in
		boot|vendor_boot) echo 100663296 ;;
		init_boot) echo 8388608 ;;
		dtbo) echo 16777216 ;;
	esac
}

# Locate the microSD block device dynamically (mmcblk0 on some Samsung stock
# kernels, mmcblk1 on mainline/LineageOS/recovery; never internal UFS sd*).
find_sd_name() {
	for _d in /sys/block/mmcblk[0-9] /sys/block/mmcblk[0-9][0-9]; do
		[ -f "$_d/device/type" ] || continue
		if [ "$(cat "$_d/device/type" 2>/dev/null)" = SD ]; then
			_name=${_d##*/}
			[ -b "/dev/block/$_name" ] && { echo "$_name"; return 0; }
		fi
	done
	return 1
}

find_sd_part() {
	_sd=$(find_sd_name) || return 1
	_label=$1
	for _p in /dev/block/${_sd}p[0-9]*; do
		[ -b "$_p" ] || continue
		if blkid "$_p" 2>/dev/null | grep -Eq "^$_p:.*(LABEL|LABEL_FATBOOT)=\"$_label\""; then
			echo "$_p"
			return 0
		fi
	done
	# Fallback if Android toybox blkid omits the label on a mounted FAT32 volume.
	for _p in /dev/block/${_sd}p[0-9]*; do
		[ -b "$_p" ] || continue
		case "$_label" in
			GTS9W_BACK)
				if head -c 87 "$_p" 2>/dev/null | tail -c 16 | grep -a -q '^GTS9W_BACK *FAT32'; then
					echo "$_p"
					return 0
				fi
				;;
		esac
	done
	return 1
}

dev_maj_min() {
	_base=${1##*/}
	if [ -r "/sys/class/block/$_base/dev" ]; then
		cat "/sys/class/block/$_base/dev" 2>/dev/null
		return
	fi
	_hex=$(stat -L -c '%t %T' "$1" 2>/dev/null) || return 1
	set -- $_hex
	[ $# = 2 ] && printf '%d:%d\n' $((0x$1)) $((0x$2))
}

# Match an existing kernel mount of $1 (including Android vold's
# /dev/block/vold/public:<maj>,<min> at /mnt/media_rw/<UUID>) in mounts file $2.
# Prints "<mountpoint> <fstype>" when found.
find_mount_entry() {
	_dev=$1
	_mfile=$2
	_need_rw=${3:-1}
	[ -r "$_mfile" ] || return 1
	_mm=$(dev_maj_min "$_dev" 2>/dev/null)
	_vdev=""
	[ -n "$_mm" ] && _vdev="/dev/block/vold/public:${_mm%%:*},${_mm##*:}"
	while read -r _mdev _mdir _mfs _mopts _; do
		if [ "$_mdev" != "$_dev" ] && { [ -z "$_vdev" ] || [ "$_mdev" != "$_vdev" ]; }; then
			continue
		fi
		case "$_mfs" in
			fuse|fuse.*|sdcardfs) continue ;;
		esac
		if [ "$_need_rw" = 1 ]; then
			case ",$_mopts," in
				*,rw,*) ;;
				*) continue ;;
			esac
		fi
		echo "$_mdir $_mfs"
		return 0
	done < "$_mfile"
	return 1
}

# Samsung stock ROM mounts microSD FAT via sdfat on /dev/block/vold/public:M,m
# at /mnt/media_rw/<UUID>, and often lacks vfat or rejects a second vfat mount
# with EBUSY/ENODEV. Reuse vold's live mount directly when visible; otherwise
# mount with the active fstype (sdfat, then vfat, then auto).
open_back() {
	_need_rw=1
	[ "${1:-rw}" = ro ] && _need_rw=0
	[ -n "$BACK" ] && [ -d "$BACK" ] && return 0
	_dev=$(find_sd_part GTS9W_BACK) || return 1
	_entry=$(find_mount_entry "$_dev" /proc/mounts "$_need_rw")
	if [ -n "$_entry" ]; then
		_mdir=${_entry% *}
		if [ -d "$_mdir" ]; then
			BACK=$_mdir
			BACK_MOUNTED=0
			return 0
		fi
	fi
	_pid1_fs=""
	_p1=$(find_mount_entry "$_dev" /proc/1/mounts 0)
	[ -n "$_p1" ] && _pid1_fs=${_p1##* }
	_mm=$(dev_maj_min "$_dev" 2>/dev/null)
	_vdev=""
	[ -n "$_mm" ] && _vdev="/dev/block/vold/public:${_mm%%:*},${_mm##*:}"
	mkdir -p "$BACK_MNT"
	_srcs="$_dev"
	[ -n "$_vdev" ] && [ -b "$_vdev" ] && _srcs="$_dev $_vdev"
	for _src in $_srcs; do
		for _fs in $_pid1_fs sdfat vfat; do
			[ -n "$_fs" ] || continue
			if mount -t "$_fs" "$_src" "$BACK_MNT" 2>/dev/null; then
				BACK=$BACK_MNT
				BACK_MOUNTED=1
				return 0
			fi
		done
		if mount "$_src" "$BACK_MNT" 2>/dev/null; then
			BACK=$BACK_MNT
			BACK_MOUNTED=1
			return 0
		fi
	done
	rmdir "$BACK_MNT" 2>/dev/null
	echo "open_back: found $_dev (mm=${_mm:-none}, pid1_fs=${_pid1_fs:-none}) but mount failed" >&2
	return 1
}
close_back() {
	if [ "$BACK_MOUNTED" = 1 ] && grep -q " $BACK_MNT " /proc/mounts; then
		umount "$BACK_MNT"
	fi
	BACK=""
	BACK_MOUNTED=0
	rmdir "$BACK_MNT" "$W" 2>/dev/null
}
# The Ubuntu boot set carries root=LABEL=GTS9W_ROOT in vendor_boot.
parts_are_ubuntu() { head -c 4096 $BB/vendor_boot | grep -a -q GTS9W_ROOT; }
zip_info() { $TOOL extract "$1" "$2/info.txt" $W/info.txt 2>/dev/null && head -n "${3:-1}" $W/info.txt | tail -n 1; }

status() {
	mkdir -p $W
	if ! find_sd_name >/dev/null; then echo card=none; return; fi
	if ! open_back ro; then echo card=other; return; fi
	echo card=gts9wifi
	parts_are_ubuntu && echo partitions=ubuntu || echo partitions=android
	[ -f $BACK/ubuntu-boot.zip ] && echo "ubuntu=$(zip_info $BACK/ubuntu-boot.zip ubuntu)"
	if [ -f $BACK/android-restore.zip ]; then
		echo "android=$(zip_info $BACK/android-restore.zip android)"
		echo "android_build=$(zip_info $BACK/android-restore.zip android 4 | sed 's/.*build: //')"
	fi
	[ -f $BACK/fingerprint/calib.dat ] && echo fingerprint=card || echo fingerprint=none
	[ -f $MODDIR/service.log ] && echo "last_check=$(tail -n 1 $MODDIR/service.log)"
	close_back
	rm -rf $W
}

backup() {
	[ "$(getprop sys.boot_completed)" = 1 ] || die "Android has not finished booting"
	parts_are_ubuntu && die "the boot partitions hold Ubuntu, not Android"
	open_back || die "no gts9wifi microSD (GTS9W_BACK)"
	rm -rf $W/set
	mkdir -p $W/set
	for n in boot init_boot vendor_boot dtbo; do
		head -c $(size_of $n) $BB/$n > $W/set/$n.img
		[ "$(stat -c %s $W/set/$n.img)" = "$(size_of $n)" ] || die "could not read $n"
	done
	(cd $W/set && sha256sum boot.img init_boot.img vendor_boot.img dtbo.img > SHA256SUMS)
	if [ -f $BACK/android-restore.zip ] &&
		$TOOL extract $BACK/android-restore.zip android/SHA256SUMS $W/old.sums 2>/dev/null &&
		cmp -s $W/old.sums $W/set/SHA256SUMS; then
		echo "OK: android-restore.zip is up to date"
		rm -rf $W/set $W/old.sums; close_back; return 0
	fi
	{
		echo "Android boot images of this tablet, saved $(date -u +%Y-%m-%dT%H:%MZ)"
		echo "by the gts9wifi Magisk module ($(cat $MODDIR/version.txt))."
		echo "source: running Android"
		echo "device: $(getprop ro.product.device)  build: $(getprop ro.build.fingerprint)"
	} > $W/set/info.txt
	printf '# gts9wifi android boot set: see android/restore.sh (run by update-binary)\n' > $W/set/updater-script
	$TOOL zip -0 $W/set/android-restore.zip \
		META-INF/com/google/android/update-binary=$MODDIR/update-binary \
		META-INF/com/google/android/updater-script=$W/set/updater-script \
		android/restore.sh=$MODDIR/restore.sh \
		android/boot.img=$W/set/boot.img \
		android/init_boot.img=$W/set/init_boot.img \
		android/vendor_boot.img=$W/set/vendor_boot.img \
		android/dtbo.img=$W/set/dtbo.img \
		android/SHA256SUMS=$W/set/SHA256SUMS \
		android/info.txt=$W/set/info.txt || die "could not build android-restore.zip"
	for n in boot init_boot vendor_boot dtbo; do
		$TOOL extract $W/set/android-restore.zip android/$n.img $W/check.img &&
		[ "$(sha $W/check.img)" = "$(want $n.img $W/set/SHA256SUMS)" ] || die "new zip did not verify ($n)"
	done
	rm -f $W/check.img
	# Older cards also kept the images unpacked in android/; only those files
	# go (on FAT that folder is Android's own "Android/" for apps' data).
	for f in boot.img init_boot.img vendor_boot.img dtbo.img SHA256SUMS info.txt; do
		rm -f $BACK/android/$f
	done
	rmdir $BACK/android 2>/dev/null
	rm -f $BACK/android-restore.zip.new
	cp $W/set/android-restore.zip $BACK/android-restore.zip.new && sync &&
	[ "$(sha $BACK/android-restore.zip.new)" = "$(sha $W/set/android-restore.zip)" ] &&
	mv $BACK/android-restore.zip.new $BACK/android-restore.zip ||
		{ rm -f $BACK/android-restore.zip.new; die "could not write android-restore.zip to the card"; }
	sync
	echo "OK: android-restore.zip updated ($(getprop ro.build.fingerprint))"
	rm -rf $W/set $W/old.sums
	close_back
}

fingerprint() {
	[ -f $FP_SRC/calib.dat ] && [ -f $FP_SRC/egoptbds.dat ] || { echo "no calibration in $FP_SRC"; return 0; }
	open_back || die "no gts9wifi microSD (GTS9W_BACK)"
	mkdir -p $W
	(cd $FP_SRC && sha256sum calib.dat egoptbds.dat) > $W/fp.sums
	if cmp -s $W/fp.sums $BACK/fingerprint/SHA256SUMS; then
		echo "OK: fingerprint calibration already on the card"
	else
		mkdir -p $BACK/fingerprint
		for f in calib.dat egoptbds.dat; do
			cp $FP_SRC/$f $BACK/fingerprint/.$f.new && mv $BACK/fingerprint/.$f.new $BACK/fingerprint/$f ||
				die "could not copy $f"
		done
		cp $W/fp.sums $BACK/fingerprint/SHA256SUMS
		sync
		(cd $BACK/fingerprint && sha256sum calib.dat egoptbds.dat) | cmp -s - $W/fp.sums ||
			die "fingerprint calibration did not verify on the card"
		echo "OK: fingerprint calibration copied to the card"
	fi
	rm -f $W/fp.sums
	close_back
}

case "${1:-}" in
	status) status ;;
	backup) backup ;;
	fingerprint) fingerprint ;;
	ubuntu)
		backup || exit 1
		GTS9W_TOOL=$TOOL sh $MODDIR/to-ubuntu.sh --yes
		;;
	*) echo "usage: $0 status|backup|fingerprint|ubuntu"; exit 2 ;;
esac
