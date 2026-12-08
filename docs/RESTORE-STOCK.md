# Restore Jio stock firmware after a permanent OpenWrt install

The permanent install replaces the stock Jio slots with one 225 MiB UBI.
Stock can only be written back from a system that is **not running from that
UBI**. This repository solves that with a `recovery` UBI volume (156
eraseblocks, 18.9 MiB) that holds an OpenWrt initramfs. The recovery system runs from RAM, so it can
erase and rewrite the UBI that contains it.

The flow is:

```text
installed OpenWrt
  └─ restore-stock            (sets bootcmd to the recovery volume, reboots)
       └─ recovery initramfs  (RAM, 192.168.1.1)
            └─ restore.sh     (downloads stock.img, writes /dev/mtd23,
                               verifies, resets U-Boot env, reboots)
                 └─ stock Jio
```

![JIDU6811 UBI and recovery layout](images/recovery-layout.png)

> **Warning**
> The first `mtd` write erases the recovery volume itself. The running
> recovery system stays in RAM and can finish the restore, but if power is
> lost after that point, only UART/TFTP can recover the router.

## 1. Build `stock.img` from your own backup

`stock.img` is the three stock partitions concatenated in the exact order the
stock firmware expects:

```text
offset 0          mtd23_rootfs.bin       83,886,080 bytes
offset 80 MiB     mtd24_rootfs_1.bin     83,886,080 bytes
offset 160 MiB    mtd25_customfs.bin     68,157,440 bytes
                  ---------------------------------------
                  235,929,600 bytes (225 MiB)
```

Linux/macOS:

```sh
tools/build-stock-image.sh /path/to/backup restore/stock.img
```

Windows PowerShell:

```powershell
cd restore
.\serve-stock.cmd   # builds stock.img on first run, then serves it
```

Or build it manually:

```sh
cat mtd23_rootfs.bin mtd24_rootfs_1.bin mtd25_customfs.bin > stock.img
stat -c %s stock.img        # 235929600
md5sum stock.img > stock.img.md5
```

On Windows:

```powershell
$out = [IO.File]::Create("stock.img")
foreach ($f in "mtd23_rootfs.bin","mtd24_rootfs_1.bin","mtd25_customfs.bin") {
    $in = [IO.File]::OpenRead($f); $in.CopyTo($out); $in.Close()
}
$out.Close()
(Get-FileHash -Algorithm MD5 stock.img).Hash.ToLower() + "  stock.img" |
    Set-Content stock.img.md5
```

**Do not use another unit's `stock.img`.** The partition contents include
device-specific calibration and identity data. Build the image from your own
backup and verify the three source sizes before writing anything.

## 2. Put the image and scripts on one laptop

The restore folder should contain:

```text
stock.img
stock.img.md5
restore.sh
restore-stock
setup-recovery.sh
common.ps1
restore-auto.ps1
serve-stock.ps1
RESTORE.cmd
serve-stock.cmd
```

`stock.img` and `recovery.itb` are intentionally not committed to the public
repository. Build the stock image from your backup and extract the recovery
image from your factory UBI; see [`INSTALL.md`](INSTALL.md).

## 3. Easy method (Windows, one double-click)

1. Connect the laptop Ethernet to a router LAN port.
2. Double-click **`RESTORE.cmd`**.
3. Type **`RESTORE`** when asked.
4. Wait. The script:
   - builds and verifies `stock.img` if needed;
   - finds installed OpenWrt at `192.168.31.1` (or a default install at
     `192.168.1.1`), or an already-running recovery system at `192.168.1.1`;
   - starts an HTTP server on port 8000;
   - tells the router to reboot into recovery;
   - waits for recovery SSH;
   - waits for the PC to move to a `192.168.1.x` address;
   - downloads and writes `stock.img`;
   - verifies the flash by MD5;
   - resets the U-Boot environment;
   - reboots to stock.
5. Stock comes back at `http://192.168.31.1` with the original Jio SSID.

The laptop gets a `192.168.31.x` address after the stock reboot.

## 4. Manual method (any OS)

### 4.1 Start the HTTP server

Linux/macOS:

```sh
cd restore
python3 -m http.server 8000 --bind 0.0.0.0
```

Windows:

```text
double-click serve-stock.cmd
```

The server must serve `stock.img`, `stock.img.md5`, and `restore.sh` from the
same directory. Note the laptop IP, for example `192.168.1.123:8000`.

### 4.2 Enter recovery from installed OpenWrt

Use the installed OpenWrt LAN address. This unit uses `192.168.31.1`; a
default install may still be at `192.168.1.1`.

```sh
ssh root@192.168.31.1 restore-stock
```

`restore-stock` verifies the recovery volume, saves the normal OpenWrt boot
settings, sets the recovery boot command, and reboots.

### 4.3 Run the restore in recovery

Wait for SSH at `192.168.1.1`, then:

```sh
wget -O /tmp/restore.sh http://192.168.1.123:8000/restore.sh
SERVER=192.168.1.123:8000 sh /tmp/restore.sh
```

If you do not pass `STOCK_MD5`, `restore.sh` downloads `stock.img.md5` from
the same server and uses that hash. To pass it explicitly:

```sh
SERVER=192.168.1.123:8000 \
STOCK_MD5="$(cut -d' ' -f1 stock.img.md5)" \
sh /tmp/restore.sh
```

The script prints `STOCK_RESTORE_OK` before rebooting. If it prints an error,
do **not** power off; fix the problem and run it again.

## 5. What the restore script does

1. Checks that `/dev/mtd23` is the merged 225 MiB `ubi` partition.
2. Refuses to run from installed OpenWrt; it must run from RAM recovery.
3. Downloads the image once and verifies its MD5 **before erasing anything**.
4. Streams the image into `/dev/mtd23` with `mtd -f write -`.
5. Reads the whole partition back and compares the MD5.
6. Restores the stock U-Boot environment:
   - `bootcmd=bootipq`
   - stock `bootargs`
   - removes `mtdids`, `mtdparts`, `rootfs_data_max`,
     `openwrt_bootcmd`, `openwrt_bootargs`, and `recovery`. Some `fw_setenv`
     builds have no `-u`; the script falls back to `fw_setenv NAME`, which is
     how this build deletes a variable
7. Reboots.

## 6. Cancel a recovery boot

If you ran `restore-stock` but changed your mind, boot into recovery and run:

```sh
fw_setenv bootcmd "$(fw_printenv -n openwrt_bootcmd)"
fw_setenv bootargs "$(fw_printenv -n openwrt_bootargs)"
reboot
```

This returns to installed OpenWrt without writing anything. Do this once
after the initial install to prove the cancel path works.

## 7. Test the recovery boot without writing stock

This is the recommended test after creating the recovery volume:

```sh
ssh root@192.168.31.1 restore-stock
```

Use the router's installed LAN address if it is not `192.168.31.1`.

Confirm:

- SSH at `192.168.1.1` works.
- `cat /proc/cmdline` has no `root=/dev/ubiblock`.
- `cat /sys/class/mtd/mtd23/size` prints `235929600`.

Then use the cancel commands above. No stock data is touched.

## 8. Warnings and failure modes

- **Do not power off** during the write or the read-back verification.
- If the MD5 check fails, the script stops and does not reboot. The router is
  still in recovery; fix the server or network and run the restore again.
- The first `mtd` write erases the recovery volume. The current restore can
  finish from RAM, but an interruption after that point requires UART/TFTP.
- The recovery path needs installed OpenWrt to boot far enough to run
  `restore-stock`. If OpenWrt does not boot, use UART/TFTP.
- Do not use OpenWrt's LuCI “Backup / Flash Firmware” page for `stock.img`.
  It is a raw NAND image, not a sysupgrade file.
- Do not flash a stock image from a different JIDU6811 unit.
- Keep a copy of the backup, `stock.img`, `recovery.itb`, and this folder on
  a USB drive, not only on the router or one laptop.
