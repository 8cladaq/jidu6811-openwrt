#!/bin/sh
# Create the built-in recovery volume on installed OpenWrt.
# Copy recovery.itb to /tmp/recovery.itb first, then run this as root.
#
# Optional:
#   RECOVERY_MD5=<md5> sh setup-recovery.sh
# or put the expected hash in /tmp/recovery.itb.md5 (md5sum format).

set -e

if ! grep -q 'root=/dev/ubiblock' /proc/cmdline 2>/dev/null; then
    echo "ERROR: run this from installed OpenWrt, not from the recovery system"
    exit 1
fi

if [ ! -f /tmp/recovery.itb ]; then
    echo "ERROR: /tmp/recovery.itb not found"
    exit 1
fi

EXPECT="${RECOVERY_MD5:-}"
if [ -z "$EXPECT" ] && [ -f /tmp/recovery.itb.md5 ]; then
    EXPECT=$(awk '{print $1}' /tmp/recovery.itb.md5)
fi

GOT=$(md5sum /tmp/recovery.itb | cut -d' ' -f1)
if [ -n "$EXPECT" ]; then
    [ "$GOT" = "$EXPECT" ] || {
        echo "ERROR: recovery.itb MD5 mismatch: got $GOT, expected $EXPECT"
        exit 1
    }
else
    EXPECT="$GOT"
    echo "WARNING: no expected MD5 supplied; using the hash of the local file."
    echo "         Verify it against the release checksum before relying on it."
fi

# Make sure fw_setenv in restore-stock uses the right partition.
ENV_MTD=$(grep '"0:APPSBLENV"' /proc/mtd | cut -d: -f1)
[ -n "$ENV_MTD" ] || {
    echo "ERROR: cannot find the 0:APPSBLENV partition in /proc/mtd"
    exit 1
}
echo "/dev/$ENV_MTD 0x0 0x40000 0x20000" > /etc/fw_env.config

# /dev is a tmpfs on this image; make sure the UBI device node exists.
if [ ! -e /dev/ubi0 ]; then
    DEVID=$(cat /sys/class/ubi/ubi0/dev 2>/dev/null) || {
        echo "ERROR: /sys/class/ubi/ubi0/dev not found"
        exit 1
    }
    mknod /dev/ubi0 c "${DEVID%%:*}" "${DEVID##*:}"
fi

if ubinfo /dev/ubi0 -N recovery >/dev/null 2>&1; then
    echo "recovery volume already exists; updating it"
else
    ubimkvol /dev/ubi0 -N recovery -s 20MiB
fi

VOL=$(ubinfo /dev/ubi0 -N recovery | awk '/Volume ID:/ {print $3}')
[ -n "$VOL" ] || {
    echo "ERROR: cannot determine recovery volume ID"
    exit 1
}

if [ ! -e /dev/ubi0_$VOL ]; then
    DEVID=$(cat /sys/class/ubi/ubi0_$VOL/dev 2>/dev/null) || {
        echo "ERROR: cannot find the device number for the recovery volume"
        exit 1
    }
    mknod /dev/ubi0_$VOL c "${DEVID%%:*}" "${DEVID##*:}"
fi

ubiupdatevol /dev/ubi0_$VOL -t
ubiupdatevol /dev/ubi0_$VOL /tmp/recovery.itb
sync

GOT=$(md5sum /dev/ubi0_$VOL | cut -d' ' -f1)
[ "$GOT" = "$EXPECT" ] || {
    echo "ERROR: recovery volume read-back MD5 mismatch: got $GOT, expected $EXPECT"
    exit 1
}

echo "$EXPECT  recovery.itb" > /etc/recovery.md5
echo "recovery volume /dev/ubi0_$VOL written and verified"
echo "expected MD5: $EXPECT"
