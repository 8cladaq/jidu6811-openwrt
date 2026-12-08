# Install OpenWrt on the JIDU6811

This is the install sequence used on a JIDU6811 with the community build
`openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-*` from
[themayankraut/JIO-AX6000-6J11-OpenWRT-SSH](https://github.com/themayankraut/JIO-AX6000-6J11-OpenWRT-SSH).

There are two stages:

1. **Stage 1 — RAM initramfs.** Boot OpenWrt from RAM without touching the
   stock rootfs. Test SSH, IPv6, and IPv4. A power cycle returns to stock.
2. **Stage 2 — permanent install.** Erase the stock slots and create one
   225 MiB UBI. This is the point of no return without UART/TFTP.

Do not start stage 2 until stage 1 works and you have a complete backup.

## 0. Before you start

You need:

- A JIDU6811 with root SSH access, or the upstream SSH unlock path.
- The three community images (factory UBI, sysupgrade, UART initramfs) and
  their SHA-256 values from [`CHECKSUMS.md`](CHECKSUMS.md).
- A full dump of every stock MTD partition, stored off the router.
- A laptop on the same LAN as the router.
- Optional but strongly recommended: a 3.3 V UART adapter and the UART
  header location for the JIDU6811, tested before flashing.

Verify the images on the laptop:

```sh
sha256sum -c checksums/community-build.sha256
```

On Windows PowerShell:

```powershell
Get-FileHash -Algorithm SHA256 .\openwrt-*.ubi, .\openwrt-*.bin
```

### Back up the stock firmware

The exact backup commands depend on the root method. At minimum capture every
raw partition listed in `/proc/mtd`, plus the gluebi volumes. The
`idu-unlock` project has model-specific backup tooling and notes. Keep the
backup in two places; the restore path in this repository needs:

```text
mtd23_rootfs.bin       83886080 bytes
mtd24_rootfs_1.bin     83886080 bytes
mtd25_customfs.bin     68157440 bytes
```

The sizes are fixed for this model. Do not continue if they differ.

## 1. Boot the RAM initramfs (stage 1)

Follow the upstream SSH method to place the **factory UBI** in the idle
`rootfs_1` slot and boot it. The community build uses the `rootfs_1` slot for
the temporary initramfs and leaves the stock `rootfs` slot untouched.

After the reboot:

- The laptop gets a `192.168.1.x` address.
- OpenWrt answers at `192.168.1.1`.
- `cat /proc/cmdline` has **no** `root=/dev/ubiblock` line.

Confirm you are in RAM:

```sh
cat /proc/cmdline
# console=ttyMSM0,115200n8 cnss2.bdf_pci1=0xb7 cnss2.bdf_integrated=0x30

cat /sys/class/mtd/mtd23/size
# 235929600
```

The stock `mtd23` is still intact at this point.

## 2. Prove the WAN before flashing

Copy the WAN test scripts to the router:

```sh
scp -O wan/ram-test-tayga.sh wan/tayga-clat.sh root@192.168.1.1:/tmp/
```

Find the ODU-facing port and its MAC. The community image calls the blue
2.5G port `wan`. Use the **stock WAN MAC** captured from the Jio config or
printed on the unit; Jio binds the DHCPv6 session to it.

```sh
ssh root@192.168.1.1 'ip -br link; ethtool wan | grep -E "Link|Speed"'
```

Run the test with your MAC:

```sh
ssh root@192.168.1.1 \
  'WAN_MAC=xx:xx:xx:xx:xx:xx sh /tmp/ram-test-tayga.sh wan'
```

If `WAN_MAC` is omitted, the script uses the current `wan` interface MAC and
prints a warning. That is only correct if the OpenWrt interface already has
the stock MAC.

Expected result:

```text
ping -4 -c3 1.1.1.1      # replies
ping -6 -c2 2606:4700:4700::1111   # replies
wget http://1.1.1.1      # OK
```

Nothing is written to flash. If IPv4 or IPv6 fails, fix it before stage 2.
See [`JIO-WAN.md`](JIO-WAN.md) for the two known gotchas.

## 3. Install permanently (stage 2)

> **Point of no return**
> `sysupgrade -n` erases the stock slots and creates the merged UBI. A power
> loss during the write can leave the router unbootable. Use a stable power
> source and do not interrupt it.

On the RAM initramfs (use SSH, not LuCI's “Flash image…” page):

```sh
# 64 MiB rootfs_data, leaving room for the ~19 MiB recovery volume
fw_setenv rootfs_data_max 0x4000000

# copy the sysupgrade image first
# scp -O openwrt-...-squashfs-sysupgrade.bin root@192.168.1.1:/tmp/sysupgrade.bin

sysupgrade -n /tmp/sysupgrade.bin
```

`-n` means “do not keep configuration”. The install creates:

```text
225 MiB ubi
├── kernel
├── rootfs (squashfs)
├── rootfs_data (64 MiB max)
└── free space (used later for the ~19 MiB recovery volume)
```

The router reboots into installed OpenWrt at `192.168.1.1`. Confirm:

```sh
cat /proc/cmdline
# ... ubi.mtd=ubi root=/dev/ubiblock0_1 rootfstype=squashfs

ubinfo -a
```

## 4. Create the recovery volume

The recovery volume contains the same initramfs kernel that stage 1 used. It
runs entirely from RAM, so it can erase and rewrite the UBI it is stored in.

### Extract `recovery.itb`

From the community **factory UBI**:

```sh
pip install ubi_reader
ubireader_extract_images -o extracted openwrt-...-initramfs-factory.ubi
```

Find the extracted kernel volume. It is a FIT image:

- size **19,808,256 bytes**
- first four bytes `d0 0d fe ed`
- MD5 `646b17b7e07c8230966b8aa911a27cbe` for the pinned build

Rename it to `recovery.itb`. If your build differs, record its MD5 and use it
in the next step.

### Write the volume

```sh
scp -O recovery.itb root@192.168.1.1:/tmp/recovery.itb
scp -O restore/setup-recovery.sh root@192.168.1.1:/tmp/setup-recovery.sh

ssh root@192.168.1.1 'sh /tmp/setup-recovery.sh'
```

The script:

- refuses to run outside installed OpenWrt;
- writes the correct `/etc/fw_env.config`;
- creates a UBI volume named `recovery`, sized exactly to the image
  (156 eraseblocks, 19,808,256 bytes);
- writes `recovery.itb` and reads it back;
- stores the verified MD5 in `/etc/recovery.md5`.

The volume size must equal the image size. A larger volume reads back with
`0xFF` padding, which breaks the MD5 check and makes U-Boot copy padding
bytes into RAM.

If you have the expected MD5, pass it explicitly:

```sh
ssh root@192.168.1.1 \
  'RECOVERY_MD5=646b17b7e07c8230966b8aa911a27cbe sh /tmp/setup-recovery.sh'
```

Verify:

```sh
ubinfo /dev/ubi0 -N recovery
cat /etc/recovery.md5
```

### Install the restore command

```sh
scp -O restore/restore-stock root@192.168.1.1:/usr/sbin/restore-stock
ssh root@192.168.1.1 'chmod 755 /usr/sbin/restore-stock'
```

## 5. Test the recovery boot — do not write stock yet

This only boots the recovery kernel. It does not touch the stock image or
write NAND.

```sh
ssh root@192.168.1.1 restore-stock
```

`restore-stock` saves the normal OpenWrt boot command and bootargs in
`openwrt_bootcmd` / `openwrt_bootargs`, then reboots into the recovery volume.

Wait for SSH at `192.168.1.1`, then confirm:

```sh
cat /proc/cmdline
# no root=/dev/ubiblock

cat /sys/class/mtd/mtd23/size
# 235929600
```

Cancel back to OpenWrt without writing anything:

```sh
fw_setenv bootcmd "$(fw_printenv -n openwrt_bootcmd)"
fw_setenv bootargs "$(fw_printenv -n openwrt_bootargs)"
reboot
```

Only after this test passes should you rely on the restore path. The full
restore is in [`RESTORE-STOCK.md`](RESTORE-STOCK.md).

## 6. Post-install configuration

### Wi-Fi

The stock SSID and password are not stored in this repository. Recreate your
own network:

```sh
uci set wireless.radio0.disabled='0'
uci set wireless.radio1.disabled='0'
uci set wireless.default_radio0.ssid='YOUR_SSID'
uci set wireless.default_radio0.encryption='sae-mixed'
uci set wireless.default_radio0.key='YOUR_PASSWORD'
uci set wireless.default_radio1.ssid='YOUR_SSID'
uci set wireless.default_radio1.encryption='sae-mixed'
uci set wireless.default_radio1.key='YOUR_PASSWORD'
uci commit wireless
wifi reload
```

Use `psk2` instead of `sae-mixed` if your clients do not support WPA3.

### Jio WAN

```sh
scp -O wan/install-tayga-clat.sh wan/tayga-clat.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/install-tayga-clat.sh'
```

Then apply the WAN interface configuration from [`JIO-WAN.md`](JIO-WAN.md).
The stock WAN MAC is required; it is not published here.

### Firewall

The Jio WAN uses IPv6-only transport. The CLAT zone and `masq6` rule are
installed by `install-tayga-clat.sh`. Review the caveat about NAT66 before
exposing LAN IPv6 services.

## 7. If something goes wrong

| Symptom | What to do |
|---|---|
| Stage 1 boots but no WAN | Fix `WAN_MAC`, VLAN 1015, or DHCPv6 before flashing |
| `sysupgrade` fails before writing | Do not reboot into a half-written system; retry or use UART |
| OpenWrt boots but recovery missing | Re-run `setup-recovery.sh`; the restore path is not ready |
| OpenWrt does not boot | UART/TFTP with the initramfs-uImage; see upstream |
| Restore interrupted after erase | UART/TFTP only; the recovery volume was erased by the write |

Keep the stock backup and a copy of the restore folder on a USB drive, not
only on the router or one laptop.
