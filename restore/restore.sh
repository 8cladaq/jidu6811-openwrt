#!/bin/sh
# Restore the original Jio stock firmware from the RAM recovery system.
# Run this ONLY from the recovery initramfs, not from installed OpenWrt.
#
# Usage:
#   wget -O /tmp/restore.sh http://LAPTOP:8000/restore.sh
#   SERVER=LAPTOP:8000 STOCK_MD5=<md5> sh /tmp/restore.sh
# or:
#   sh /tmp/restore.sh LAPTOP:8000
#
# If STOCK_MD5 is omitted, the script downloads stock.img.md5 from the same
# server. The hash is checked before anything is erased.

set -u

SERVER="${1:-${SERVER:-192.168.1.123:8000}}"
URL="http://${SERVER}/stock.img"
EXPECT="${STOCK_MD5:-}"
MTD="/dev/mtd23"
SIZE_EXPECT="235929600"
STOCK_BOOTARGS="${STOCK_BOOTARGS:-console=ttyMSM0,115200n8 cnss2.bdf_pci1=0xb7 cnss2.bdf_integrated=0x30}"

fail() {
    echo ""
    echo "ERROR: $*"
    echo "Do NOT reboot. Fix the problem and run this restore again."
    exit 1
}

echo "=== Jio stock restore ==="
echo "Server: ${SERVER}"
echo ""

[ -e "$MTD" ] || fail "$MTD not found"

SIZE=$(cat /sys/class/mtd/mtd23/size 2>/dev/null || echo 0)
[ "$SIZE" = "$SIZE_EXPECT" ] || fail "$MTD is $SIZE bytes, expected $SIZE_EXPECT (merged 225 MiB ubi)"

if grep -q 'root=/dev/ubiblock' /proc/cmdline 2>/dev/null; then
    fail "this is installed OpenWrt; boot the recovery system first"
fi

# fw_setenv must talk to APPSBLENV, not another partition.
ENV_MTD=$(grep '"0:APPSBLENV"' /proc/mtd | cut -d: -f1)
[ -n "$ENV_MTD" ] || fail "cannot find 0:APPSBLENV in /proc/mtd"
echo "/dev/$ENV_MTD 0x0 0x40000 0x20000" > /etc/fw_env.config

if [ -z "$EXPECT" ]; then
    echo "No STOCK_MD5 supplied; fetching stock.img.md5 ..."
    EXPECT=$(wget -qO- "${URL}.md5" 2>/dev/null | awk '{print $1}')
fi
[ -n "$EXPECT" ] || fail "no expected MD5; set STOCK_MD5 or serve stock.img.md5"
case "$EXPECT" in
    *[!0-9a-f]*) fail "expected MD5 is not lowercase hex: $EXPECT" ;;
esac
[ "${#EXPECT}" -eq 32 ] || fail "expected MD5 is not 32 characters: $EXPECT"

echo "Step 1/4: checking the stock image over the network..."
GOT=$(wget -O - "$URL" 2>/dev/null | md5sum | cut -d' ' -f1)
[ "$GOT" = "$EXPECT" ] || fail "image MD5 mismatch: got $GOT, expected $EXPECT"
echo "  image OK ($EXPECT)"
echo ""

echo "Step 2/4: writing 225 MiB to $MTD ..."
echo "  (do not power off; this takes a few minutes)"
wget -O - "$URL" | mtd -f write - "$MTD" || fail "mtd write failed"
sync
echo "  write finished"
echo ""

echo "Step 3/4: reading back and verifying ..."
GOT=$(dd if="$MTD" bs=1048576 count=225 2>/dev/null | md5sum | cut -d' ' -f1)
[ "$GOT" = "$EXPECT" ] || fail "flash verify mismatch: got $GOT, expected $EXPECT"
echo "  flash OK ($EXPECT)"
echo ""

echo "Step 4/4: restoring the stock U-Boot environment ..."
# Some fw_setenv builds (including this router) do not support -u. Deleting a
# variable is done by passing only its name, so try -u first and fall back.
del_env() {
    fw_setenv -u "$1" 2>/dev/null || fw_setenv "$1" 2>/dev/null || true
}

fw_setenv bootcmd bootipq || fail "could not set bootcmd"
fw_setenv bootargs "$STOCK_BOOTARGS" || fail "could not set bootargs"
del_env mtdids
del_env mtdparts
del_env rootfs_data_max
del_env openwrt_bootcmd
del_env openwrt_bootargs
del_env recovery
sync

echo ""
echo "STOCK_RESTORE_OK"
echo "Stock restore complete. Rebooting to stock ..."
echo "Stock will come up at 192.168.31.1."
sleep 2
reboot
