#!/bin/sh
# Build stock.img from a JIDU6811 backup.
#
# Usage:
#   tools/build-stock-image.sh [BACKUP_DIR] [OUTPUT]
#
# Defaults:
#   BACKUP_DIR = <repo>/backup
#   OUTPUT     = <repo>/restore/stock.img
#
# The three source files must be the raw dumps of mtd23, mtd24, and mtd25
# from the same unit. Do not mix files from different routers.

set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BACKUP_DIR=${1:-"$HERE/../backup"}
OUT=${2:-"$HERE/../restore/stock.img"}

SIZE_23=83886080
SIZE_24=83886080
SIZE_25=68157440
SIZE_TOTAL=235929600

check_size() {
    file=$1
    want=$2
    [ -f "$file" ] || { echo "ERROR: missing $file" >&2; exit 1; }
    got=$(wc -c < "$file" | tr -d ' ')
    [ "$got" = "$want" ] || {
        echo "ERROR: $file is $got bytes, expected $want" >&2
        exit 1
    }
}

check_size "$BACKUP_DIR/mtd23_rootfs.bin" "$SIZE_23"
check_size "$BACKUP_DIR/mtd24_rootfs_1.bin" "$SIZE_24"
check_size "$BACKUP_DIR/mtd25_customfs.bin" "$SIZE_25"

echo "Building $OUT ..."
cat "$BACKUP_DIR/mtd23_rootfs.bin" \
    "$BACKUP_DIR/mtd24_rootfs_1.bin" \
    "$BACKUP_DIR/mtd25_customfs.bin" > "$OUT"

got=$(wc -c < "$OUT" | tr -d ' ')
[ "$got" = "$SIZE_TOTAL" ] || {
    echo "ERROR: $OUT is $got bytes, expected $SIZE_TOTAL" >&2
    exit 1
}

if command -v md5sum >/dev/null 2>&1; then
    md5=$(md5sum "$OUT" | awk '{print $1}' | tr -d '\\')
elif command -v md5 >/dev/null 2>&1; then
    md5=$(md5 -r "$OUT" | awk '{print $1}' | tr -d '\\')
else
    echo "ERROR: neither md5sum nor md5 is available" >&2
    exit 1
fi

printf '%s  stock.img\n' "$md5" > "$OUT.md5"
echo "OK: $OUT"
echo "size: $SIZE_TOTAL bytes"
echo "md5:  $md5"
echo "hash file: $OUT.md5"
